-- Run against a disposable database with the coach approval notification migrations applied.
begin;

insert into auth.users (id, email, email_confirmed_at, created_at)
values ('00000000-0000-4000-8000-000000000421', 'unverified@example.invalid', null, now() - interval '1 day'),
       ('00000000-0000-4000-8000-000000000422', 'benjaminbenz.fit@gmail.com', now(), now()),
       ('00000000-0000-4000-8000-000000000423', 'spotter-photo-tester@example.invalid', now(), now());

insert into public.client_access_requests (id, name, email, phone, goals)
values ('00000000-0000-4000-8000-000000000424', 'Synthetic trainee', 'trainee@example.invalid', '4155550199', 'Private fixture');
insert into public.client_access_requests (id, name, email, status)
values ('00000000-0000-4000-8000-000000000425', 'Closed request', 'closed@example.invalid', 'declined');

insert into spotter_private.profiles (user_id, preferences, zip, gender, waiver_version)
values ('00000000-0000-4000-8000-000000000423', '{"name":"Synthetic photo owner"}', '94103', 'undisclosed', 'spotter-waiver-v1');
insert into spotter_private.profile_photos (upload_id, member_id, slot)
values ('00000000-0000-4000-8000-000000000426', '00000000-0000-4000-8000-000000000423', 0);
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000423","role":"authenticated"}', true);
update spotter_private.profile_photos
set status = 'pending', submitted_at = now()
where upload_id = '00000000-0000-4000-8000-000000000426';

-- Retries of the exact same approval event do not create extra notifications.
select spotter_private.enqueue_coach_approval_notice('account_approval','00000000-0000-4000-8000-000000000424');
select spotter_private.enqueue_coach_approval_notice('spotter_photo_approval','00000000-0000-4000-8000-000000000426');

do $$
declare
    notices jsonb;
begin
    assert not has_function_privilege('authenticated', 'spotter_private.enqueue_coach_approval_notice(text,uuid)', 'execute');
    assert not has_function_privilege('anon', 'spotter_private.notify_coach_account_request()', 'execute');
    select jsonb_agg(to_jsonb(n)) into notices
    from public.client_notifications n
    where user_id = '00000000-0000-4000-8000-000000000422';
    assert jsonb_array_length(notices) = 2;
    assert exists (
        select 1 from jsonb_array_elements(notices) n
        where n->>'title' = 'Account request needs approval'
            and coalesce(n->>'web_url', n->>'action_url') = '/coach-admin.html?tab=clients&section=approvals'
    );
    assert exists (
        select 1 from jsonb_array_elements(notices) n
        where n->>'title' = 'Spotter photo needs approval'
            and coalesce(n->>'web_url', n->>'action_url') = '/gruntr-admin.html?tab=approvals'
    );
    assert notices::text not like '%trainee@example.invalid%' and notices::text not like '%4155550199%'
        and notices::text not like '%Private fixture%' and notices::text not like '%Synthetic photo owner%';
    assert not exists (select 1 from public.client_notifications
        where user_id in ('00000000-0000-4000-8000-000000000421','00000000-0000-4000-8000-000000000423'));
end;
$$;

rollback;
