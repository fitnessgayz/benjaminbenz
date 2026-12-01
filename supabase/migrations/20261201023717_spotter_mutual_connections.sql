-- A pending connection is only visible to the member who expressed interest.
-- Keep the existing pair, cancellation, and chat records and track the reciprocal tap for quota purposes.
alter table spotter_private.connections add column matched_at timestamptz;
create index spotter_connections_recipient_match_time
    on spotter_private.connections (recipient_id, matched_at desc) where matched_at is not null;

drop trigger if exists spotter_notify_incoming_connection on spotter_private.connections;

create or replace function spotter_private.discover_matches(
    p_gender text, p_photos_only boolean, p_gym text, p_goals text[],
    p_days text[], p_periods text[], p_offset integer
) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
    actor uuid := spotter_private.active_account();
begin
    return coalesce((
        select jsonb_agg(
            spotter_private.profile_payload(result.profile, false)
            order by result.same_zip desc, result.distance_miles asc nulls last, result.user_id
        )
        from (
            select candidate as profile, candidate.user_id,
                own.zip = candidate.zip as same_zip,
                case when origin.zip is not null and destination.zip is not null then
                    3958.8 * acos(greatest(-1.0, least(1.0,
                        sin(radians(origin.latitude)) * sin(radians(destination.latitude))
                        + cos(radians(origin.latitude)) * cos(radians(destination.latitude))
                            * cos(radians(destination.longitude - origin.longitude))
                    )))
                end as distance_miles
            from spotter_private.profiles own
            join spotter_private.profiles candidate on candidate.active and candidate.user_id <> own.user_id
            left join spotter_private.zip_centroids origin on origin.zip = own.zip
            left join spotter_private.zip_centroids destination on destination.zip = candidate.zip
            left join spotter_private.profile_details details on details.member_id = candidate.user_id
                and (p_gym is not null or cardinality(p_days) > 0 or cardinality(p_periods) > 0)
            where own.user_id = actor and (p_gender is null or candidate.gender = p_gender)
                and spotter_private.same_area(own, candidate)
                and spotter_private.profile_is_visible(candidate.user_id)
                and not community_private.actors_are_blocked(actor, candidate.user_id)
                and not exists (
                    select 1 from spotter_private.connections connection
                    where least(connection.sender_id, connection.recipient_id) = least(actor, candidate.user_id)
                      and greatest(connection.sender_id, connection.recipient_id) = greatest(actor, candidate.user_id)
                      and (
                        connection.status = 'accepted'
                        or (connection.status = 'pending' and connection.sender_id = actor)
                        or (connection.status = 'declined' and connection.updated_at > now() - interval '30 days')
                      )
                )
                and (not p_photos_only or spotter_private.profile_payload(candidate, false) ? 'portrait_path')
                and (cardinality(p_goals) = 0 or candidate.preferences -> 'goals' ?| p_goals)
                and (p_gym is null or (details.share_gyms and exists (
                    select 1 from jsonb_array_elements_text(details.gym_names) as gym(name)
                    where lower(btrim(gym.name)) = p_gym
                )))
                and (
                    (cardinality(p_days) = 0 and cardinality(p_periods) = 0)
                    or exists (
                        select 1 from jsonb_array_elements(details.availability_schedule) as schedule(slot)
                        where (cardinality(p_days) = 0 or slot ->> 'day' = any(p_days))
                          and (cardinality(p_periods) = 0 or slot -> 'periods' ?| p_periods)
                    )
                    -- The old weekday/weekend labels imply dayparts, without an exact weekday.
                    or (cardinality(p_days) = 0
                        and coalesce(jsonb_array_length(details.availability_schedule), 0) = 0
                        and exists (
                            select 1 from unnest(p_periods) as daypart(period)
                            where candidate.preferences -> 'availability' ?| array[
                                'Weekday ' || period || 's', 'Weekend ' || period || 's'
                            ]
                        ))
                )
            order by same_zip desc, distance_miles asc nulls last, candidate.user_id
            limit 25 offset greatest(0, least(coalesce(p_offset, 0), 10000))
        ) result
    ), '[]'::jsonb);
end;
$$;

create or replace function spotter_private.list_connections() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
    actor uuid := spotter_private.active_account();
begin
    return coalesce((
        select jsonb_agg(jsonb_build_object(
            'id', connection.id, 'member', spotter_private.profile_payload(member, false),
            'direction', case when connection.sender_id = actor then 'outgoing' else 'incoming' end,
            'status', connection.status, 'updated_at', connection.updated_at
        ) order by connection.updated_at desc)
        from spotter_private.connections connection
        join spotter_private.profiles member on member.user_id =
            case when connection.sender_id = actor then connection.recipient_id else connection.sender_id end
        where (connection.sender_id = actor or connection.recipient_id = actor)
            and member.active
            and (connection.status = 'accepted' or (connection.status = 'pending' and connection.sender_id = actor))
            and spotter_private.profile_is_visible(member.user_id)
            and not community_private.actors_are_blocked(actor, member.user_id)
    ), '[]'::jsonb);
end;
$$;

create or replace function spotter_private.contactable(actor uuid, member_id uuid) returns boolean
language sql stable set search_path = '' as $$
    select not community_private.actors_are_blocked(actor, member_id) and exists (
        select 1
        from spotter_private.profiles own, spotter_private.profiles member
        where own.user_id = actor and own.active and member.user_id = member_id and member.active
            and spotter_private.profile_is_visible(own.user_id)
            and spotter_private.profile_is_visible(member.user_id)
            and (spotter_private.same_area(own, member) or exists (
                select 1 from spotter_private.connections connection
                where least(connection.sender_id, connection.recipient_id) = least(actor, member_id)
                    and greatest(connection.sender_id, connection.recipient_id) = greatest(actor, member_id)
                    and (connection.status = 'accepted' or (connection.status = 'pending' and connection.sender_id = actor))
            ))
    );
$$;

create function spotter_private.connect_intent(p_member_id uuid) returns text
language plpgsql security definer set search_path = '' as $$
declare
    actor uuid := spotter_private.active_account();
    existing spotter_private.connections;
begin
    if p_member_id is null or p_member_id = actor then
        raise exception 'This member is unavailable.' using errcode = '42501';
    end if;

    perform pg_advisory_xact_lock(hashtextextended(actor::text, 714));
    perform spotter_private.lock_pair(actor, p_member_id);

    if community_private.actors_are_blocked(actor, p_member_id) or not exists (
        select 1
        from spotter_private.profiles own, spotter_private.profiles member
        where own.user_id = actor and own.active and member.user_id = p_member_id
            and member.active and spotter_private.same_area(own, member)
            and spotter_private.profile_is_visible(own.user_id)
            and spotter_private.profile_is_visible(member.user_id)
    ) then
        raise exception 'This member is unavailable.' using errcode = '42501';
    end if;

    select * into existing from spotter_private.connections
    where least(sender_id, recipient_id) = least(actor, p_member_id)
        and greatest(sender_id, recipient_id) = greatest(actor, p_member_id);

    if existing.status = 'accepted' then return 'matched'; end if;
    if existing.status = 'pending' and existing.sender_id = actor then return 'saved'; end if;
    if existing.status = 'declined' and existing.updated_at > now() - interval '30 days' then
        raise exception 'This member is unavailable.' using errcode = '42501';
    end if;

    if (select
        (select count(*) from spotter_private.connections
            where sender_id = actor and created_at > now() - interval '1 day')
        + (select count(*) from spotter_private.connections
            where recipient_id = actor and matched_at > now() - interval '1 day')
        + (select count(*) from spotter_private.canceled_requests
            where sender_id = actor and created_at > now() - interval '1 day')
    ) >= 15 then
        raise exception 'Daily Spotter Connect limit reached.' using errcode = '22023';
    end if;

    if existing.status = 'pending' then
        update spotter_private.connections
        set status = 'accepted', matched_at = now(), updated_at = now()
        where id = existing.id;
        return 'matched';
    end if;

    if existing.id is null then
        insert into spotter_private.connections (sender_id, recipient_id) values (actor, p_member_id);
    else
        update spotter_private.connections
        set sender_id = actor, recipient_id = p_member_id, status = 'pending',
            created_at = now(), updated_at = now(), matched_at = null
        where id = existing.id;
    end if;
    return 'saved';
end;
$$;

-- Keep earlier app builds compatible with the existing boolean Connect RPC.
create or replace function spotter_private.connect(p_member_id uuid) returns boolean
language sql set search_path = '' as $$
    select spotter_private.connect_intent(p_member_id) in ('saved', 'matched');
$$;

create function public.spotter_connect_intent(p_member_id uuid) returns text
language sql set search_path = '' as $$
    select spotter_private.connect_intent(p_member_id);
$$;

revoke execute on function spotter_private.connect_intent(uuid), public.spotter_connect_intent(uuid),
    spotter_private.respond(uuid, boolean), public.spotter_respond(uuid, boolean)
from public, anon, authenticated, service_role;
grant execute on function spotter_private.connect_intent(uuid), public.spotter_connect_intent(uuid) to authenticated;

create function spotter_private.notify_mutual_connection()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
    match_url constant text := '/client-spotter.html#matches';
    notice_title constant text := 'New Spotter match';
    notice_body constant text := 'You both connected. Open Spotter to say hello.';
    event_key text := 'spotter-mutual-match:' || new.id::text;
begin
    if tg_argv[0] = 'web_url' then
        insert into public.client_notifications (user_id, kind, title, body, web_url, web_dedupe_key)
        select participant.id, 'general', notice_title, notice_body, match_url, event_key
        from (values (new.sender_id), (new.recipient_id)) as participant(id)
        on conflict (user_id, web_dedupe_key) where web_dedupe_key is not null do nothing;
    else
        insert into public.client_notifications (user_id, kind, title, body, action_url, dedupe_key)
        select participant.id, 'general', notice_title, notice_body, match_url, event_key
        from (values (new.sender_id), (new.recipient_id)) as participant(id)
        on conflict (user_id, dedupe_key) where dedupe_key is not null do nothing;
    end if;
    return new;
end;
$$;

revoke all on function spotter_private.notify_mutual_connection() from public, anon, authenticated, service_role;

do $migration$
declare
    url_column text;
    dedupe_column text;
begin
    if exists (
        select 1 from pg_attribute
        where attrelid = 'public.client_notifications'::regclass and attname = 'web_url' and not attisdropped
    ) then
        url_column := 'web_url';
        dedupe_column := 'web_dedupe_key';
    else
        url_column := 'action_url';
        dedupe_column := 'dedupe_key';
    end if;

    -- Remove only old bell entries for still-pending, now-private interests.
    execute format($cleanup$
        delete from public.client_notifications notice
        using spotter_private.connections connection
        where connection.status = 'pending'
            and notice.user_id = connection.recipient_id
            and notice.kind = 'general'
            and notice.%I = '/client-spotter.html#requests'
            and notice.%I = 'spotter-connection-request:' || connection.id::text || ':'
                || extract(epoch from connection.created_at)::text
    $cleanup$, url_column, dedupe_column);

    execute format($trigger$
        create trigger spotter_notify_mutual_connection
        after update of status on spotter_private.connections
        for each row when (old.status = 'pending' and new.status = 'accepted' and new.matched_at is not null)
        execute function spotter_private.notify_mutual_connection(%L)
    $trigger$, url_column);
end;
$migration$;
