-- Run after the Spotter connection request bell migration on a disposable database.
begin;

insert into auth.users (id, email, email_confirmed_at) values
    ('00000000-0000-4000-8000-000000000361', 'spotter-bell-sender@example.invalid', now()),
    ('00000000-0000-4000-8000-000000000362', 'spotter-bell-recipient@example.invalid', now()),
    ('00000000-0000-4000-8000-000000000363', 'spotter-bell-reopened@example.invalid', now());

insert into spotter_private.profiles (user_id, preferences, zip, gender, waiver_version)
select id, '{"name":"Synthetic member", "search_area":"same_zip", "radius":5}',
    '94103', 'undisclosed', 'spotter-waiver-v1'
from auth.users where id in (
    '00000000-0000-4000-8000-000000000361', '00000000-0000-4000-8000-000000000362',
    '00000000-0000-4000-8000-000000000363'
);

insert into spotter_private.connections (sender_id, recipient_id, status, created_at, updated_at)
values ('00000000-0000-4000-8000-000000000361', '00000000-0000-4000-8000-000000000363',
    'declined', now() - interval '31 days', now() - interval '31 days');

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000361","role":"authenticated"}', true);
do $$
begin
    assert public.spotter_connect('00000000-0000-4000-8000-000000000362');
    assert public.spotter_connect('00000000-0000-4000-8000-000000000362');
    assert public.spotter_connect('00000000-0000-4000-8000-000000000363');
    assert not exists (select 1 from public.client_notifications where title = 'New Spotter connection request'),
        'The sender cannot see the recipients’ alerts';
end;
$$;

reset role;
select set_config('app.test_spotter_bell_connection', id::text, true)
from spotter_private.connections
where sender_id = '00000000-0000-4000-8000-000000000361' and recipient_id = '00000000-0000-4000-8000-000000000362';

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000362","role":"authenticated"}', true);
do $$
begin
    assert (select count(*) from public.client_notifications where title = 'New Spotter connection request') = 1,
        'The recipient sees one alert even after a repeated connection request';
    assert exists (
        select 1 from public.client_notifications as notice
        where notice.user_id = '00000000-0000-4000-8000-000000000362' and notice.kind = 'general'
            and notice.title = 'New Spotter connection request'
            and notice.body = 'Open Spotter to review your connection requests.' and notice.read_at is null
            and coalesce(to_jsonb(notice)->>'web_url', to_jsonb(notice)->>'action_url') = '/client-spotter.html#requests'
    ), 'The unread alert links to Spotter Requests and contains no other member’s details';
    assert public.spotter_respond(current_setting('app.test_spotter_bell_connection')::uuid, true);
    assert (select count(*) from public.client_notifications where title = 'New Spotter connection request') = 1,
        'Accepting the request creates no additional alert';
    update public.client_notifications set read_at = now() where title = 'New Spotter connection request';
    assert not exists (select 1 from public.client_notifications where title = 'New Spotter connection request' and read_at is null);
end;
$$;

select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000363","role":"authenticated"}', true);
do $$
begin
    assert (select count(*) from public.client_notifications where title = 'New Spotter connection request') = 1,
        'Reopening a declined request after the waiting period delivers a new alert';
end;
$$;

rollback;
