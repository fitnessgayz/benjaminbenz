-- Club-only accounts share the membership identity and waiver records. They never have an active matching profile.
alter table spotter_private.profiles
    add column clubs_only boolean not null default false,
    add constraint spotter_club_only_profiles_are_inactive check (not clubs_only or not active);

-- Use the same private ZIP-to-city crosswalk that drives Groups. NYC boroughs are
-- already assigned to the official New York City ID in that crosswalk.
create function spotter_private.matching_zip_status(p_zip text) returns text
language sql stable set search_path = '' as $$
    select case
        when centroid.zip is null then 'invalid_zip'
        when location.city_id in (
            'us-place-0667000', -- San Francisco, CA
            'us-place-0644000', -- Los Angeles, CA
            'us-place-3651000', -- New York City, NY
            'us-place-1714000', -- Chicago, IL
            'us-place-1245000'  -- Miami, FL
        ) then 'eligible'
        else 'outside_pilot'
    end
    from (select btrim(p_zip) as zip) input
    left join spotter_private.zip_centroids centroid on centroid.zip = input.zip
    left join spotter_private.training_zip_cities location on location.zip = centroid.zip;
$$;

create function spotter_private.matching_eligibility(p_zip text) returns text
language plpgsql stable security definer set search_path = '' as $$
begin
    perform spotter_private.account_id();
    return spotter_private.matching_zip_status(p_zip);
end;
$$;

create function spotter_private.club_account() returns uuid
language plpgsql stable set search_path = '' as $$
declare
    actor uuid := spotter_private.account_id();
begin
    if not exists (
        select 1 from spotter_private.profiles profile
        where profile.user_id = actor and (profile.active or profile.clubs_only)
            and spotter_private.profile_is_visible(actor)
    ) then
        raise exception 'Set up Spotter club access first.' using errcode = '42501';
    end if;
    return actor;
end;
$$;

create or replace function spotter_private.profile_payload(profile spotter_private.profiles, own boolean)
returns jsonb language sql stable set search_path = '' as $$
    select case when own then
        profile.preferences || jsonb_build_object(
            'zip', profile.zip, 'gender', profile.gender, 'active', profile.active, 'clubs_only', profile.clubs_only
        )
    else
        (profile.preferences - array['gym_name', 'other_gym', 'search_area', 'radius'])
            || jsonb_build_object('id', profile.user_id, 'gender', profile.gender)
            || coalesce((
                select jsonb_build_object('portrait_path', photo.path)
                from spotter_private.profile_photos photo
                join storage.objects object on object.bucket_id = 'spotter-profile-photos'
                    and object.name = photo.path and object.owner_id = photo.member_id::text
                where photo.member_id = profile.user_id and photo.slot = 0
                    and spotter_private.photo_is_public_to_member((select auth.uid()), photo)
            ), '{}'::jsonb)
    end;
$$;

create function spotter_private.enable_clubs(
    p_zip text, p_display_name text, p_adult boolean, p_waiver_version text
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
    actor uuid := spotter_private.account_id();
    code text := btrim(p_zip);
    display_name text := spotter_private.clean_text(p_display_name, 60);
    existing spotter_private.profiles;
begin
    if p_adult is distinct from true or p_waiver_version is distinct from 'spotter-waiver-v1' then
        raise exception 'Confirm your age and accept the Spotter waiver first.' using errcode = '22023';
    end if;
    if spotter_private.matching_zip_status(code) = 'invalid_zip' then
        raise exception 'Enter a valid U.S. training ZIP.' using errcode = '22023', detail = 'invalid_zip';
    end if;
    if display_name = '' or display_name ~ '[[:cntrl:]]' then
        raise exception 'Enter a display name.' using errcode = '22023';
    end if;
    if not spotter_private.profile_is_visible(actor) then
        raise exception 'Spotter club access is unavailable.' using errcode = '42501';
    end if;

    perform pg_advisory_xact_lock(hashtextextended(actor::text, 713));
    select * into existing from spotter_private.profiles where user_id = actor for update;
    if not found then
        insert into spotter_private.profiles (user_id, preferences, zip, gender, active, waiver_version, clubs_only)
        values (actor, jsonb_build_object(
            'name', display_name, 'about', '', 'gym_name', '', 'other_gym', false,
            'search_area', 'same_zip', 'radius', 5, 'level', '', 'gym', '', 'frequency', '',
            'goals', '[]'::jsonb, 'preferences', '[]'::jsonb, 'availability', '[]'::jsonb
        ), code, 'undisclosed', false, p_waiver_version, true)
        returning * into existing;
    elsif existing.clubs_only and (
        existing.zip is distinct from code or (existing.preferences ->> 'name') is distinct from display_name
    ) then
        update spotter_private.profiles
        set zip = code, preferences = jsonb_set(preferences, '{name}', to_jsonb(display_name)), updated_at = now()
        where user_id = actor returning * into existing;
    elsif not existing.clubs_only and not existing.active then
        raise exception 'Resume your Spotter profile to use city clubs.' using errcode = '42501';
    end if;
    return spotter_private.profile_payload(existing, true);
end;
$$;

create or replace function spotter_private.save_profile(p_profile jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
    actor uuid := spotter_private.account_id();
    code text := btrim(p_profile ->> 'zip');
    gender_choice text := p_profile ->> 'gender';
    name text := spotter_private.clean_text(p_profile ->> 'name', 60);
    about text := spotter_private.clean_text(p_profile ->> 'about', 500);
    gym_name text := spotter_private.clean_text(p_profile ->> 'gym_name', 80);
    coverage text := p_profile ->> 'search_area';
    radius text := p_profile ->> 'radius';
    level_choice text := p_profile ->> 'level';
    gym_choice text := p_profile ->> 'gym';
    frequency_choice text := p_profile ->> 'frequency';
    existing spotter_private.profiles;
    eligibility text;
    saved spotter_private.profiles;
    payload jsonb;
begin
    perform pg_advisory_xact_lock(hashtextextended(actor::text, 713));
    select * into existing from spotter_private.profiles where user_id = actor for update;
    if existing.user_id is null and (
        p_profile -> 'adult' is distinct from 'true'::jsonb
        or p_profile ->> 'waiver_version' is distinct from 'spotter-waiver-v1'
    ) then
        raise exception 'Confirm your age and accept the Spotter waiver first.' using errcode = '22023';
    end if;
    if name = '' or name ~ '[[:cntrl:]]' or gym_name ~ '[[:cntrl:]]'
        or gender_choice is null or gender_choice not in ('woman', 'man', 'nonbinary', 'undisclosed')
        or coverage is null or coverage not in ('same_zip', 'radius')
        or radius is null or radius not in ('5', '10', '25', '50')
        or level_choice is null or level_choice not in ('Beginner', 'Intermediate', 'Advanced')
        or gym_choice is null or gym_choice not in (
            'I have a gym membership', 'I’m open to any gym', 'Home or outdoors'
        )
        or frequency_choice is null or frequency_choice not in (
            '1 session', '2 sessions', '3 sessions', '4 or more sessions'
        ) then
        raise exception 'Finish all required Spotter profile fields.' using errcode = '22023';
    end if;
    if code is null or code !~ '^[0-9]{5}$' or code = '00000' then
        raise exception 'Enter a valid U.S. training ZIP.' using errcode = '22023', detail = 'invalid_zip';
    end if;

    -- Honor profiles established before launch at their existing ZIP.
    if existing.user_id is null or existing.clubs_only or existing.zip is distinct from code then
        eligibility := spotter_private.matching_zip_status(code);
        if eligibility = 'invalid_zip' then
            raise exception 'Enter a valid U.S. training ZIP.' using errcode = '22023', detail = eligibility;
        elsif eligibility = 'outside_pilot' then
            raise exception 'Workout partner matching isn’t available in your area yet. You can still join city clubs.'
                using errcode = '22023', detail = eligibility;
        end if;
    end if;
    if coverage = 'radius' and not exists (
        select 1 from spotter_private.zip_centroids where zip = code
    ) then
        raise exception 'Radius search is unavailable for this ZIP. Choose Same ZIP.' using errcode = '22023';
    end if;

    payload := jsonb_build_object(
        'name', name, 'about', about, 'gym_name', gym_name,
        'other_gym', (p_profile -> 'other_gym' is not distinct from 'true'::jsonb),
        'search_area', coverage, 'radius', radius::integer,
        'level', level_choice, 'gym', gym_choice, 'frequency', frequency_choice,
        'goals', spotter_private.check_choices(p_profile -> 'goals', array[
            'Build strength', 'Gain muscle', 'Improve endurance', 'Stay consistent',
            'Improve overall fitness', 'Manage weight'
        ]),
        'preferences', spotter_private.check_choices(p_profile -> 'preferences', array[
            'Accountability', 'A regular workout buddy', 'Shared motivation', 'Learning from each other'
        ]),
        'availability', spotter_private.check_choices(p_profile -> 'availability', array[
            'Weekday mornings', 'Weekday afternoons', 'Weekday evenings',
            'Weekend mornings', 'Weekend afternoons', 'Weekend evenings'
        ])
    );
    insert into spotter_private.profiles as profile (user_id, preferences, zip, gender, waiver_version)
    values (actor, payload, code, gender_choice, 'spotter-waiver-v1')
    on conflict (user_id) do update set preferences = excluded.preferences, zip = excluded.zip,
        gender = excluded.gender, active = profile.active or profile.clubs_only,
        clubs_only = false, updated_at = now()
    returning * into saved;
    return spotter_private.profile_payload(saved, true);
end;
$$;

create or replace function spotter_private.set_active(p_active boolean) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
    actor uuid := spotter_private.account_id();
    saved spotter_private.profiles;
begin
    if p_active is null then
        raise exception 'Select whether to pause or resume Spotter.' using errcode = '22023';
    end if;
    perform pg_advisory_xact_lock(hashtextextended(actor::text, 713));
    update spotter_private.profiles set active = p_active, updated_at = now()
        where user_id = actor and (not clubs_only or not p_active) returning * into saved;
    if not found then
        raise exception 'Set up a matching profile before changing its visibility.' using errcode = '42501';
    end if;
    return spotter_private.profile_payload(saved, true);
end;
$$;

create or replace function spotter_private.lock_club_actor_zip(p_actor uuid) returns text
language plpgsql set search_path = '' as $$
declare
    area text;
begin
    select zip into area from spotter_private.profiles
    where user_id = p_actor and (active or clubs_only) and spotter_private.profile_is_visible(p_actor) for update;
    if not found then
        raise exception 'Set up Spotter club access first.' using errcode = '42501';
    end if;
    return area;
end;
$$;

create or replace function spotter_private.current_club_memberships(
    p_city_id text, p_legacy_zip text, p_member uuid default null, p_club text default null
) returns setof spotter_private.local_club_memberships
language sql stable set search_path = '' as $$
    select membership.* from spotter_private.local_club_memberships membership
    join spotter_private.profiles profile on profile.user_id = membership.member_id
        and (profile.active or profile.clubs_only)
        and (membership.city_id is not null or profile.zip = membership.training_zip)
    join spotter_private.local_club_waivers waiver on waiver.member_id = membership.member_id
        and waiver.club_id = membership.club_id and waiver.version = spotter_private.current_club_waiver_version()
    where (membership.city_id = p_city_id or (p_city_id is null and membership.training_zip = p_legacy_zip))
        and (p_member is null or membership.member_id = p_member)
        and (p_club is null or membership.club_id = p_club)
        and spotter_private.profile_is_visible(membership.member_id);
$$;

create or replace function spotter_private.group_cities(p_query text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
    actor uuid := spotter_private.club_account();
    query text := spotter_private.city_search_key(left(coalesce(p_query, ''), 100));
    home_city text;
begin
    select area.city_id into home_city from spotter_private.club_area(actor, null) area;
    return jsonb_build_object(
        'default_city', (select spotter_private.city_json(city) from spotter_private.club_cities city where city.id = home_city),
        'cities', coalesce((
            select jsonb_agg(candidate.data order by candidate.position, candidate.name, candidate.region, candidate.id)
            from (
                select spotter_private.city_json(city) as data, city.name, city.region, city.id,
                    case
                        when query = '' and city.id = home_city then 0
                        when spotter_private.city_search_key(city.name) = query then 0
                        when strpos(spotter_private.city_search_key(city.name), query) = 1 then 1
                        else 2
                    end as position
                from spotter_private.club_cities city
                where (query = '' and (
                    city.id = home_city or exists (
                        select 1 from spotter_private.local_club_memberships membership
                        where membership.member_id = actor and membership.city_id = city.id
                    )
                )) or (
                    query <> '' and strpos(spotter_private.city_search_key(city.name || ' ' || city.region || ' ' || city.country), query) > 0
                )
                order by position, city.name, city.region, city.id
                limit 30
            ) candidate
        ), '[]'::jsonb)
    );
end;
$$;

create or replace function spotter_private.get_local_clubs(p_city_id text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
    actor uuid := spotter_private.club_account();
    area record;
begin
    select * into area from spotter_private.club_area(actor, p_city_id);
    return (
        select jsonb_agg(spotter_private.group_club_json(
            club.id, coalesce(members.member_count, 0), coalesce(members.joined, false), waiver.member_id is not null
        ) order by club.position)
        from spotter_private.local_club_catalog club
        left join spotter_private.local_club_waivers waiver on waiver.member_id = actor
            and waiver.club_id = club.id and waiver.version = spotter_private.current_club_waiver_version()
        left join (
            select membership.club_id, count(*)::integer as member_count,
                bool_or(membership.member_id = actor) as joined
            from spotter_private.current_club_memberships(area.city_id, area.legacy_zip) membership
            where not community_private.actors_are_blocked(actor, membership.member_id)
            group by membership.club_id
        ) members on members.club_id = club.id
    );
end;
$$;

create or replace function spotter_private.joined_city_clubs() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
    actor uuid := spotter_private.club_account();
begin
    return coalesce((
        select jsonb_agg(jsonb_build_object('city', spotter_private.city_json(city), 'club',
            spotter_private.group_club_json(club.id, counts.member_count, true, true))
            order by city.name, city.region, city.id, club.position)
        from spotter_private.local_club_memberships own
        join spotter_private.club_cities city on city.id = own.city_id
        join spotter_private.local_club_catalog club on club.id = own.club_id
        cross join lateral (
            select count(*)::integer as member_count, bool_or(membership.member_id = actor) as joined
            from spotter_private.current_club_memberships(own.city_id, null, null, own.club_id) membership
            where not community_private.actors_are_blocked(actor, membership.member_id)
        ) counts
        where own.member_id = actor and counts.joined
    ), '[]'::jsonb);
end;
$$;

create or replace function spotter_private.set_local_club_membership(p_club text, p_joined boolean, p_city_id text) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
    actor uuid := spotter_private.club_account();
    area record;
begin
    if p_joined is null or not exists (select 1 from spotter_private.local_club_catalog where id = p_club) then
        raise exception 'Choose a Spotter club and whether to join.' using errcode = '22023';
    end if;

    perform spotter_private.lock_club_actor_zip(actor);
    select * into area from spotter_private.club_area(actor, p_city_id);
    if p_joined then
        if not exists (select 1 from spotter_private.local_club_waivers where member_id = actor and club_id = p_club
            and version = spotter_private.current_club_waiver_version()) then
            raise exception 'Accept the current waiver before joining this club.' using errcode = '42501';
        end if;
        insert into spotter_private.local_club_memberships (member_id, club_id, city_id, training_zip)
        values (actor, p_club, area.city_id, case when area.city_id is null then area.legacy_zip end)
        on conflict do nothing;
    else
        delete from spotter_private.local_club_memberships membership
        where membership.member_id = actor and membership.club_id = p_club
            and (membership.city_id = area.city_id or (area.city_id is null and membership.training_zip = area.legacy_zip));
    end if;
    return true;
end;
$$;

create or replace function spotter_private.accept_local_club_waiver_and_join(p_club text, p_version text, p_city_id text) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
    actor uuid := spotter_private.club_account();
begin
    if p_version is distinct from spotter_private.current_club_waiver_version()
        or not exists (select 1 from spotter_private.local_club_catalog where id = p_club) then
        raise exception 'Choose a club and accept its current waiver.' using errcode = '22023';
    end if;
    perform spotter_private.lock_club_actor_zip(actor);
    insert into spotter_private.local_club_waivers (member_id, club_id, version)
    values (actor, p_club, p_version) on conflict (member_id, club_id, version) do nothing;
    return spotter_private.set_local_club_membership(p_club, true, p_city_id);
end;
$$;

create or replace function spotter_private.list_local_club_posts(p_club text, p_city_id text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
    actor uuid := spotter_private.club_account();
    area record;
begin
    select * into area from spotter_private.club_area(actor, p_city_id);
    perform spotter_private.require_club_membership(actor, p_club, area.city_id, area.legacy_zip);
    return coalesce((
        select jsonb_agg(jsonb_build_object(
            'id', post.id, 'author_name', post.author_name, 'body', post.body,
            'created_at', post.created_at, 'mine', post.author_id = actor
        ) order by post.created_at desc, post.id desc)
        from (
            select candidate.id, candidate.author_id, candidate.body, candidate.created_at,
                author.preferences ->> 'name' as author_name
            from spotter_private.local_club_posts candidate
            join spotter_private.profiles author on author.user_id = candidate.author_id
            where candidate.club_id = p_club and candidate.deleted_at is null and candidate.hidden_at is null
                and (candidate.city_id = area.city_id or candidate.training_zip = area.legacy_zip)
                and spotter_private.club_post_visible_in_area(actor, candidate, area.city_id, area.legacy_zip)
            order by candidate.created_at desc, candidate.id desc
            limit 40
        ) post
    ), '[]'::jsonb);
end;
$$;

create or replace function spotter_private.post_to_local_club(p_club text, p_post_id uuid, p_body text, p_city_id text) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
    actor uuid := spotter_private.club_account();
    cleaned text := spotter_private.clean_text(p_body, 1000);
    previous spotter_private.local_club_posts;
    area record;
begin
    if p_post_id is null or cleaned = '' then
        raise exception 'Enter a message to post to this club.' using errcode = '22023';
    end if;
    perform spotter_private.lock_club_actor_zip(actor);
    select * into area from spotter_private.club_area(actor, p_city_id);
    perform spotter_private.require_club_membership(actor, p_club, area.city_id, area.legacy_zip);
    select * into previous from spotter_private.local_club_posts where id = p_post_id;
    if found then
        if previous.author_id = actor and previous.club_id = p_club
            and spotter_private.post_in_club_area(previous, area.city_id, area.legacy_zip)
            and (previous.body = cleaned or previous.deleted_at is not null) then
            return true;
        end if;
        raise exception 'This message could not be saved.' using errcode = '22023';
    end if;
    if (select count(*) from spotter_private.local_club_posts
        where author_id = actor and created_at > clock_timestamp() - interval '1 minute') >= 20 then
        raise exception 'Please wait before sending another message.' using errcode = '22023';
    end if;
    insert into spotter_private.local_club_posts (id, author_id, club_id, city_id, training_zip, body)
    values (p_post_id, actor, p_club, area.city_id, case when area.city_id is null then area.legacy_zip end, cleaned)
    on conflict (id) do nothing;
    if not found then raise exception 'This message could not be saved.' using errcode = '22023'; end if;
    return true;
end;
$$;

create or replace function spotter_private.delete_local_club_post(p_club text, p_post_id uuid, p_city_id text) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
    actor uuid := spotter_private.club_account();
    area record;
begin
    perform spotter_private.lock_club_actor_zip(actor);
    select * into area from spotter_private.club_area(actor, p_city_id);
    perform spotter_private.require_club_membership(actor, p_club, area.city_id, area.legacy_zip);
    update spotter_private.local_club_posts post
    set body = null, deleted_at = coalesce(deleted_at, clock_timestamp())
    where id = p_post_id and club_id = p_club and author_id = actor
        and spotter_private.post_in_club_area(post, area.city_id, area.legacy_zip);
    return found;
end;
$$;

create or replace function spotter_private.report_local_club_post(p_club text, p_post_id uuid, p_reason text, p_city_id text) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
    actor uuid := spotter_private.club_account();
    clean_reason text := btrim(coalesce(p_reason, ''), E' \n\r\t');
    post spotter_private.local_club_posts;
    area record;
begin
    if char_length(clean_reason) not between 1 and 500 then
        raise exception 'Enter a report reason.' using errcode = '22023';
    end if;
    perform spotter_private.lock_club_actor_zip(actor);
    select * into area from spotter_private.club_area(actor, p_city_id);
    perform spotter_private.require_club_membership(actor, p_club, area.city_id, area.legacy_zip);
    perform pg_advisory_xact_lock(hashtextextended('community-report:' || actor::text, 0));
    select * into post from spotter_private.local_club_posts candidate
    where candidate.id = p_post_id and candidate.club_id = p_club and candidate.author_id <> actor
        and spotter_private.club_post_visible_in_area(actor, candidate, area.city_id, area.legacy_zip);
    if not found then
        raise exception 'This club message is unavailable.' using errcode = '42501';
    end if;
    if exists (select 1 from community_private.content_reports where reporter_id = actor
        and content_kind = 'spotter_club_post' and content_id = post.id::text) then return true; end if;
    if (select count(*) from community_private.content_reports where reporter_id = actor
        and created_at >= now() - interval '1 day') >= 30 then
        raise exception 'Daily community report limit reached.' using errcode = '22023';
    end if;
    insert into community_private.content_reports (
        reporter_id, member_id, content_kind, content_id, reason, details, content_excerpt
    ) values (actor, post.author_id, 'spotter_club_post', post.id::text, 'other', clean_reason, left(post.body, 500));
    return true;
end;
$$;

create or replace function spotter_private.owner_city_memberships(p_city_id text)
returns table (member_id uuid, club_id text)
language sql stable set search_path = '' as $$
    select membership.member_id, membership.club_id
    from spotter_private.local_club_memberships membership
    join spotter_private.profiles profile on profile.user_id = membership.member_id
        and (profile.active or profile.clubs_only)
    join spotter_private.local_club_waivers waiver on waiver.member_id = membership.member_id
        and waiver.club_id = membership.club_id and waiver.version = spotter_private.current_club_waiver_version()
    where spotter_private.profile_is_visible(profile.user_id)
        and (membership.city_id = p_city_id or (
            p_city_id = 'legacy-unmapped' and membership.city_id is null and profile.zip = membership.training_zip
            and not exists (select 1 from spotter_private.training_zip_cities mapping where mapping.zip = membership.training_zip)
        ));
$$;

-- Keep privileged functions in the private schema and public RPCs as invokers.
create function public.spotter_matching_eligibility(p_zip text) returns text
language sql stable set search_path = '' as $$
    select spotter_private.matching_eligibility(p_zip);
$$;

create function public.spotter_enable_clubs(
    p_zip text, p_display_name text, p_adult boolean, p_waiver_version text
) returns jsonb
language sql set search_path = '' as $$
    select spotter_private.enable_clubs(p_zip, p_display_name, p_adult, p_waiver_version);
$$;

revoke execute on function spotter_private.matching_zip_status(text), spotter_private.matching_eligibility(text),
    spotter_private.club_account(), spotter_private.enable_clubs(text, text, boolean, text),
    public.spotter_matching_eligibility(text), public.spotter_enable_clubs(text, text, boolean, text)
from public, anon, authenticated;

grant execute on function spotter_private.matching_eligibility(text),
    spotter_private.enable_clubs(text, text, boolean, text),
    public.spotter_matching_eligibility(text), public.spotter_enable_clubs(text, text, boolean, text)
to authenticated;
