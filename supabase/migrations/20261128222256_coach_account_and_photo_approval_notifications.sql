-- Use the existing notification inbox and device queues for coach review requests.
create function spotter_private.enqueue_coach_approval_notice(p_category text, p_request_id uuid)
returns void
language plpgsql
set search_path = ''
as $$
declare
    coach_id uuid;
    alert_title text;
    alert_body text;
    alert_url text;
    dedupe_key text;
begin
    case p_category
        when 'account_approval' then
            alert_title := 'Account request needs approval';
            alert_body := 'Open Coach to review the sign-up request.';
            alert_url := '/coach-admin.html?tab=clients&section=approvals';
            dedupe_key := 'coach-account-approval:' || p_request_id::text;
        when 'spotter_photo_approval' then
            alert_title := 'Spotter photo needs approval';
            alert_body := 'Open Coach to review the pending Spotter photo.';
            alert_url := '/gruntr-admin.html?tab=approvals';
            dedupe_key := 'spotter-photo-approval:' || p_request_id::text;
        else
            return;
    end case;

    select account.id into coach_id
    from auth.users account
    where lower(btrim(account.email)) = 'benjaminbenz.fit@gmail.com'
        and account.email_confirmed_at is not null
        and account.deleted_at is null
        and not coalesce(account.is_anonymous, false)
        and coalesce(account.banned_until <= now(), true)
    order by account.created_at, account.id
    limit 1;
    if coach_id is null then return; end if;

    if exists (
        select 1 from information_schema.columns
        where table_schema = 'public' and table_name = 'client_notifications' and column_name = 'web_dedupe_key'
    ) then
        insert into public.client_notifications
            (user_id, kind, title, body, web_category, web_url, web_dedupe_key)
        values (coach_id, 'general', alert_title, alert_body, p_category, alert_url, dedupe_key)
        on conflict (user_id, web_dedupe_key) where web_dedupe_key is not null do nothing;
    else
        perform private.fwb_queue_notification_for_user(
            coach_id, 'coach', 'general', alert_title, alert_body, alert_url, dedupe_key
        );
    end if;
exception when others then
    -- A delivery problem must not discard the underlying request.
    raise warning 'Coach approval notification failed (SQLSTATE %).', sqlstate;
end;
$$;

create function spotter_private.notify_coach_account_request()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
    perform spotter_private.enqueue_coach_approval_notice('account_approval', new.id);
    return new;
end;
$$;

create or replace function spotter_private.notify_coach_photo_submission()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
    if (select auth.uid()) = new.member_id then
        perform spotter_private.enqueue_coach_approval_notice('spotter_photo_approval', new.upload_id);
    end if;
    return new;
end;
$$;

revoke all on function spotter_private.enqueue_coach_approval_notice(text, uuid),
    spotter_private.notify_coach_account_request(), spotter_private.notify_coach_photo_submission()
    from public, anon, authenticated, service_role;

create trigger coach_notify_account_request
after insert on public.client_access_requests
for each row when (new.status = 'pending')
execute function spotter_private.notify_coach_account_request();

-- Existing in-app photo alerts can point directly at the review queue.
do $$
begin
    if exists (
        select 1 from information_schema.columns
        where table_schema = 'public' and table_name = 'client_notifications' and column_name = 'web_dedupe_key'
    ) then
        update public.client_notifications
        set web_url = '/gruntr-admin.html?tab=approvals', web_category = 'spotter_photo_approval'
        where web_url = '/coach-admin.html?tab=approvals' and web_dedupe_key like 'spotter-photo-approval:%';
    else
        update public.client_notifications
        set action_url = '/gruntr-admin.html?tab=approvals'
        where action_url = '/coach-admin.html?tab=approvals' and dedupe_key like 'spotter-photo-approval:%';
    end if;
end;
$$;
