create function spotter_private.notify_incoming_connection()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
    request_url constant text := '/client-spotter.html#requests';
    notice_title constant text := 'New Spotter connection request';
    notice_body constant text := 'Open Spotter to review your connection requests.';
    event_key text := 'spotter-connection-request:' || new.id::text || ':' || extract(epoch from new.created_at)::text;
begin
    if tg_op = 'UPDATE' then
        if old.status <> 'declined' then
            return new;
        end if;
    end if;

    if tg_argv[0] = 'web_url' then
        insert into public.client_notifications (user_id, kind, title, body, web_url, web_dedupe_key)
        values (new.recipient_id, 'general', notice_title, notice_body, request_url, event_key)
        on conflict (user_id, web_dedupe_key) where web_dedupe_key is not null do nothing;
    else
        -- The repository's fresh schema dispatches web push from the notification table.
        insert into public.client_notifications (user_id, kind, title, body, action_url, dedupe_key, push_suppressed_at)
        values (new.recipient_id, 'general', notice_title, notice_body, request_url, event_key, new.created_at)
        on conflict (user_id, dedupe_key) where dedupe_key is not null do nothing;
    end if;
    return new;
end;
$$;

revoke all on function spotter_private.notify_incoming_connection() from public, anon, authenticated, service_role;

do $$
declare
    url_column text;
begin
    select case when exists (
        select 1 from pg_attribute
        where attrelid = 'public.client_notifications'::regclass and attname = 'web_url' and not attisdropped
    ) then 'web_url' else 'action_url' end into url_column;

    -- Production queues both types of push. Keep this route in the bell only.
    if url_column = 'web_url' then
        create or replace trigger fwb_enqueue_push
        after insert on public.client_notifications
        for each row when (new.kind <> 'general' or new.web_url is distinct from '/client-spotter.html#requests')
        execute function fwb_private.enqueue_push();
    end if;

    execute format($trigger$
        create or replace trigger fwb_enqueue_native_push
        after insert on public.client_notifications
        for each row when (new.kind <> 'general' or new.%I is distinct from '/client-spotter.html#requests')
        execute function private.fwb_enqueue_native_push()
    $trigger$, url_column);

    execute format($trigger$
        create trigger spotter_notify_incoming_connection
        after insert or update of status on spotter_private.connections
        for each row when (new.status = 'pending')
        execute function spotter_private.notify_incoming_connection(%L)
    $trigger$, url_column);
end;
$$;
