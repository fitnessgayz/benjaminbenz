create table spotter_private.club_post_mentions (
    post_id uuid not null references spotter_private.local_club_posts(id) on delete cascade,
    member_id uuid not null references spotter_private.profiles(user_id) on delete cascade,
    label text not null check (char_length(label) between 1 and 60),
    primary key (post_id, member_id)
);

create index spotter_club_mentions_by_member on spotter_private.club_post_mentions (member_id);
alter table spotter_private.club_post_mentions enable row level security;
revoke all on spotter_private.club_post_mentions from public, anon, authenticated;

-- Board members get only the approved portrait permitted by existing Spotter photo policy.
create function spotter_private.club_member_card(p_viewer uuid, p_member spotter_private.profiles)
returns jsonb language sql stable set search_path = '' as $$
    select jsonb_build_object('id', p_member.user_id, 'name', coalesce(nullif(p_member.preferences ->> 'name', ''), 'Member'),
        'portrait_path', (
            select photo.path
            from spotter_private.profile_photos photo
            join storage.objects object on object.bucket_id = 'spotter-profile-photos'
                and object.name = photo.path and object.owner_id = photo.member_id::text
            where photo.member_id = p_member.user_id and photo.slot = 0 and photo.status = 'approved'
                and ((p_viewer = photo.member_id and community_private.viewer_can_see_content('spotter_photo', photo.upload_id::text))
                    or spotter_private.photo_is_public_to_member(p_viewer, photo))
        ));
$$;

create function spotter_private.list_club_members(p_club text, p_city_id text, p_query text, p_offset integer)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
    actor uuid := spotter_private.club_account();
    query text := lower(left(btrim(coalesce(p_query, '')), 60));
    area record;
begin
    select * into area from spotter_private.club_area(actor, p_city_id);
    perform spotter_private.require_club_membership(actor, p_club, area.city_id, area.legacy_zip);
    return coalesce((
        select jsonb_agg(card.data order by candidate.prefix desc, candidate.name, candidate.member_id)
        from (
            select profile, profile.user_id as member_id, lower(label.name) as name,
                starts_with(lower(label.name), query) as prefix
            from spotter_private.current_club_memberships(area.city_id, area.legacy_zip, null, p_club) membership
            join spotter_private.profiles profile on profile.user_id = membership.member_id
            cross join lateral (select coalesce(nullif(profile.preferences ->> 'name', ''), 'Member') as name) label
            where not community_private.actors_are_blocked(actor, profile.user_id)
                and (query = '' or strpos(lower(label.name), query) > 0)
            order by prefix desc, name, member_id
            limit 25 offset greatest(p_offset, 0)
        ) candidate
        cross join lateral (select spotter_private.club_member_card(actor, candidate.profile) as data) card
    ), '[]'::jsonb);
end;
$$;

create function public.spotter_club_members(
    p_club text, p_city_id text default null, p_query text default '', p_offset integer default 0
) returns jsonb language sql stable set search_path = '' as $$
    select spotter_private.list_club_members(p_club, p_city_id, p_query, p_offset);
$$;

create function spotter_private.post_to_club_with_mentions(
    p_club text, p_post_id uuid, p_body text, p_mentions jsonb, p_city_id text
) returns boolean language plpgsql security definer set search_path = '' as $$
declare
    actor uuid := spotter_private.club_account();
    area record;
    is_retry boolean;
    inserted_mentions integer;
    body text := spotter_private.clean_text(p_body, 1000);
begin
    if jsonb_typeof(p_mentions) is distinct from 'array' then
        raise exception 'Choose valid members to mention.' using errcode = '22023';
    end if;
    if jsonb_array_length(p_mentions) not between 1 and 10 then
        raise exception 'A post can mention up to 10 club members.' using errcode = '22023';
    end if;

    -- Serialize the retry check with the normal board write on this actor's profile.
    perform spotter_private.lock_club_actor_zip(actor);
    select exists(select 1 from spotter_private.local_club_posts post where post.id = p_post_id) into is_retry;
    if not spotter_private.post_to_local_club(p_club, p_post_id, p_body, p_city_id) then return false; end if;
    if is_retry then return true; end if;
    select * into area from spotter_private.club_area(actor, p_city_id);

    insert into spotter_private.club_post_mentions (post_id, member_id, label)
    select p_post_id, profile.user_id, target.label
    from jsonb_to_recordset(p_mentions) target(id uuid, label text)
    join spotter_private.profiles profile on profile.user_id = target.id
    where profile.user_id <> actor and not community_private.actors_are_blocked(actor, profile.user_id)
        and exists (select 1 from spotter_private.current_club_memberships(area.city_id, area.legacy_zip, profile.user_id, p_club))
        and target.label = coalesce(nullif(profile.preferences ->> 'name', ''), 'Member')
        and strpos(body, '@' || target.label) > 0
    on conflict (post_id, member_id) do nothing;
    get diagnostics inserted_mentions = row_count;
    if inserted_mentions <> jsonb_array_length(p_mentions) then
        raise exception 'Choose available members and include their names in the post.' using errcode = '22023';
    end if;
    return true;
end;
$$;

create function public.spotter_post_to_club_with_mentions(
    p_club text, p_post_id uuid, p_body text, p_mentions jsonb, p_city_id text default null
) returns boolean language sql set search_path = '' as $$
    select spotter_private.post_to_club_with_mentions(p_club, p_post_id, p_body, p_mentions, p_city_id);
$$;

create or replace function spotter_private.local_club_post_page(
    p_club text, p_city_id text, p_before_at timestamptz, p_before_id uuid
) returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
    actor uuid := spotter_private.club_account();
    area record;
begin
    select * into area from spotter_private.club_area(actor, p_city_id);
    perform spotter_private.require_club_membership(actor, p_club, area.city_id, area.legacy_zip);
    return coalesce((
        select jsonb_agg(jsonb_build_object(
            'id', post.id, 'author_name', post.author_name, 'body', post.body,
            'created_at', post.created_at, 'mine', post.author_id = actor,
            'author', spotter_private.club_member_card(actor, post.author),
            'mentions', coalesce((
                select jsonb_agg(jsonb_build_object('id', mention.member_id, 'name', mention.label) order by mention.member_id)
                from spotter_private.club_post_mentions mention
                where mention.post_id = post.id
                    and not community_private.actors_are_blocked(actor, mention.member_id)
                    and exists (select 1 from spotter_private.current_club_memberships(area.city_id, area.legacy_zip, mention.member_id, p_club))
            ), '[]'::jsonb)
        ) order by post.created_at desc, post.id desc)
        from (
            select candidate.id, candidate.author_id, candidate.body, candidate.created_at,
                author as author, author.preferences ->> 'name' as author_name
            from spotter_private.local_club_posts candidate
            join spotter_private.profiles author on author.user_id = candidate.author_id
            where candidate.club_id = p_club and candidate.deleted_at is null and candidate.hidden_at is null
                and (candidate.city_id = area.city_id or candidate.training_zip = area.legacy_zip)
                and ((p_before_at is null and p_before_id is null) or
                     (candidate.created_at, candidate.id) < (p_before_at, p_before_id))
                and spotter_private.club_post_visible_in_area(actor, candidate, area.city_id, area.legacy_zip)
            order by candidate.created_at desc, candidate.id desc
            limit 40
        ) post
    ), '[]'::jsonb);
end;
$$;

revoke all on function spotter_private.club_member_card(uuid, spotter_private.profiles),
    spotter_private.list_club_members(text, text, text, integer), public.spotter_club_members(text, text, text, integer),
    spotter_private.post_to_club_with_mentions(text, uuid, text, jsonb, text),
    public.spotter_post_to_club_with_mentions(text, uuid, text, jsonb, text) from public, anon, authenticated;
grant execute on function spotter_private.list_club_members(text, text, text, integer),
    public.spotter_club_members(text, text, text, integer), spotter_private.post_to_club_with_mentions(text, uuid, text, jsonb, text),
    public.spotter_post_to_club_with_mentions(text, uuid, text, jsonb, text) to authenticated;
