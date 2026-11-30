-- Retain canceled sends for the daily quota and for safe retries of the cancellation.
create table spotter_private.canceled_requests (
    request_id uuid primary key,
    sender_id uuid not null references spotter_private.profiles(user_id) on delete cascade,
    created_at timestamptz not null
);
create index spotter_canceled_requests_sender on spotter_private.canceled_requests (sender_id, created_at desc);
alter table spotter_private.canceled_requests enable row level security;
revoke all on spotter_private.canceled_requests from public, anon, authenticated, service_role;

create function spotter_private.cancel_request(p_connection_id uuid) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
    actor uuid := spotter_private.active_account();
    recipient uuid;
    sent_at timestamptz;
begin
    select recipient_id into recipient
    from spotter_private.connections
    where id = p_connection_id and sender_id = actor;

    if recipient is not null then
        perform spotter_private.lock_pair(actor, recipient);
        delete from spotter_private.connections
        where id = p_connection_id and sender_id = actor and recipient_id = recipient and status = 'pending'
        returning created_at into sent_at;

        if found then
            insert into spotter_private.canceled_requests (request_id, sender_id, created_at)
            values (p_connection_id, actor, sent_at);

            -- Withdraw the bell entry for this request without touching reminders or other notices.
            delete from public.client_notifications as notice
            where notice.user_id = recipient and notice.kind = 'general'
                and coalesce(to_jsonb(notice)->>'web_dedupe_key', to_jsonb(notice)->>'dedupe_key') =
                    'spotter-connection-request:' || p_connection_id::text || ':' || extract(epoch from sent_at)::text;
            return true;
        end if;
    end if;

    if exists (select 1 from spotter_private.canceled_requests where request_id = p_connection_id and sender_id = actor) then
        return true;
    end if;
    raise exception 'This request is unavailable.' using errcode = '42501';
end;
$$;

create function public.spotter_cancel_request(p_connection_id uuid) returns boolean
language sql set search_path = '' as $$
    select spotter_private.cancel_request(p_connection_id);
$$;

revoke execute on function spotter_private.cancel_request(uuid), public.spotter_cancel_request(uuid)
from public, anon, authenticated, service_role;
grant execute on function spotter_private.cancel_request(uuid), public.spotter_cancel_request(uuid)
to authenticated;

create or replace function spotter_private.connect(p_member_id uuid) returns boolean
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
    if found and existing.status <> 'declined' then
        return true;
    end if;
    if existing.updated_at > now() - interval '30 days' then
        raise exception 'This member is unavailable.' using errcode = '42501';
    end if;
    if (select
        (select count(*) from spotter_private.connections
            where sender_id = actor and created_at > now() - interval '1 day')
        + (select count(*) from spotter_private.canceled_requests
            where sender_id = actor and created_at > now() - interval '1 day')
    ) >= 15 then
        raise exception 'Daily Spotter request limit reached.' using errcode = '22023';
    end if;
    if existing.id is null then
        insert into spotter_private.connections (sender_id, recipient_id) values (actor, p_member_id);
    else
        update spotter_private.connections
            set sender_id = actor, recipient_id = p_member_id, status = 'pending',
                created_at = now(), updated_at = now()
            where id = existing.id;
    end if;
    return true;
end;
$$;
