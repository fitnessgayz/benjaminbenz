-- Run after the Spotter mutual connection migration in a test database.
begin;

insert into auth.users (id, email, email_confirmed_at) values
    ('00000000-0000-4000-8000-000000000151', 'mutual-a@example.invalid', now()),
    ('00000000-0000-4000-8000-000000000152', 'mutual-b@example.invalid', now()),
    ('00000000-0000-4000-8000-000000000153', 'mutual-c@example.invalid', now());

insert into spotter_private.profiles (user_id, preferences, zip, gender, waiver_version) values
    ('00000000-0000-4000-8000-000000000151', '{"name":"A","goals":["Build strength"],"about":"Match-only bio","preferences":["Accountability"],"availability":["Weekday evenings"],"gym":"Match-only gym","frequency":"Three sessions","level":"Advanced"}', '94103', 'man', 'spotter-waiver-v1'),
    ('00000000-0000-4000-8000-000000000152', '{"name":"B","goals":["Build strength"]}', '94103', 'woman', 'spotter-waiver-v1'),
    ('00000000-0000-4000-8000-000000000153', '{"name":"C","goals":["Build strength"]}', '94103', 'man', 'spotter-waiver-v1');

insert into spotter_private.local_club_memberships (member_id, club_id, city_id)
values ('00000000-0000-4000-8000-000000000151', 'volleyball', 'us-place-0667000');

insert into spotter_private.local_club_waivers (member_id, club_id, version)
values ('00000000-0000-4000-8000-000000000151', 'volleyball', 'spotter-club-waiver-v1');

insert into spotter_private.profile_photos (upload_id, member_id, slot, status) values
    ('00000000-0000-4000-8000-000000000161', '00000000-0000-4000-8000-000000000151', 0, 'approved'),
    ('00000000-0000-4000-8000-000000000162', '00000000-0000-4000-8000-000000000151', 1, 'approved'),
    ('00000000-0000-4000-8000-000000000163', '00000000-0000-4000-8000-000000000151', 2, 'pending');

insert into storage.objects (bucket_id, name, owner_id)
select 'spotter-profile-photos', path, member_id::text
from spotter_private.profile_photos
where member_id = '00000000-0000-4000-8000-000000000151';

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000151","role":"authenticated"}', true);

do $$
declare
    partner constant uuid := '00000000-0000-4000-8000-000000000152';
    connection_id uuid;
begin
    assert public.spotter_save_profile_details_with_activities(
        'mesomorph', 'Creatine', 'Private program', '{"workouts":4}', 70, 180, true,
        '[{"day":"mon","periods":["evening"]}]', '["Private gym"]', true, '  Volleyball, hiking  '
    ) ->> 'activities' = 'Volleyball, hiking';
    assert public.spotter_profile_details() -> 'joined_clubs' = '["San Francisco Volleyball"]';
    assert public.spotter_connect_intent(partner) = 'saved';
    assert public.spotter_connect_intent(partner) = 'saved', 'Retrying a tap cannot create a match';
    assert public.spotter_connections() @> '[{"status":"pending","direction":"outgoing"}]';
    assert not (public.spotter_discover() @> jsonb_build_array(jsonb_build_object('id', partner)));
    connection_id := (public.spotter_connections() #>> '{0,id}')::uuid;
    perform set_config('spotter.test.connection_id', connection_id::text, true);
    begin
        perform public.spotter_messages(connection_id);
        raise exception 'One-sided interest opened a conversation';
    exception when insufficient_privilege then null;
    end;
end;
$$;

reset role;
do $$
begin
    assert not exists (
        select 1 from public.client_notifications
        where user_id in ('00000000-0000-4000-8000-000000000151', '00000000-0000-4000-8000-000000000152')
    ), 'A one-sided Connect sent a notification';
end;
$$;

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000152","role":"authenticated"}', true);
do $$
declare
    partner constant uuid := '00000000-0000-4000-8000-000000000151';
    expected_profile jsonb := jsonb_build_array(jsonb_build_object('id', partner));
    preview jsonb;
    details jsonb;
begin
    assert public.spotter_connections() = '[]', 'Unreciprocated interest was exposed to the recipient';
    assert public.spotter_discover() @> expected_profile;
    assert public.spotter_discover_filtered('{"goals":["Build strength"]}') @> expected_profile;
    assert not has_function_privilege('authenticated', 'public.spotter_respond(uuid, boolean)', 'execute');
    select value into preview from jsonb_array_elements(public.spotter_discover())
    where value @> jsonb_build_object('id', partner);
    assert preview @> '{"about":"","gym":"","frequency":"","goals":["Build strength"],"level":"Advanced","preferences":["Accountability"]}';
    details := public.spotter_profile_details(partner);
    assert details @> '{"body_type":"","supplements":"","current_program":"","activities":"","gym_names":[],"height_inches":null,"weight_lb":null}';
    assert details -> 'joined_clubs' = '["San Francisco Volleyball"]';
    assert details -> 'shared_stats' = '{}';
    assert jsonb_array_length(details -> 'availability_schedule') = 1;
    assert jsonb_array_length(public.spotter_profile_details(partner) -> 'photos') = 1,
        'Only the primary photo is visible before both people connect';
    assert not spotter_private.can_download_photo(partner::text || '/00000000-0000-4000-8000-000000000162.jpg', partner::text);
    assert public.spotter_connect(partner), 'Legacy Connect must still work';
    assert public.spotter_connections() @> '[{"status":"accepted","direction":"incoming"}]';
    assert public.spotter_messages(current_setting('spotter.test.connection_id')::uuid) = '[]';
    assert public.spotter_connections() @> '[{"member":{"about":"Match-only bio","level":"Advanced"}}]';
    assert public.spotter_profile_details(partner) @>
        '{"activities":"Volleyball, hiking","joined_clubs":["San Francisco Volleyball"],"body_type":"mesomorph","current_program":"Private program","gym_names":["Private gym"],"height_inches":70,"weight_lb":180,"shared_stats":{"workouts":4}}';
    assert jsonb_array_length(public.spotter_profile_details(partner) -> 'photos') = 2,
        'Only approved gallery photos are visible after matching';
    assert spotter_private.can_download_photo(partner::text || '/00000000-0000-4000-8000-000000000162.jpg', partner::text);
    assert not spotter_private.can_download_photo(partner::text || '/00000000-0000-4000-8000-000000000163.jpg', partner::text);
    assert public.spotter_connect_intent(partner) = 'matched';
end;
$$;

select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000151","role":"authenticated"}', true);
do $$
declare
    partner constant uuid := '00000000-0000-4000-8000-000000000152';
    other constant uuid := '00000000-0000-4000-8000-000000000153';
    private_interest_id uuid;
begin
    assert public.spotter_connections() @> '[{"status":"accepted","direction":"outgoing"}]';
    assert public.spotter_connect_intent(partner) = 'matched';
    assert not (public.spotter_discover() @> jsonb_build_array(jsonb_build_object('id', partner)));
    assert public.spotter_connect_intent(other) = 'saved';
    select (value->>'id')::uuid into private_interest_id from jsonb_array_elements(public.spotter_connections())
    where value #>> '{member,id}' = other::text;
    assert public.spotter_cancel_request(private_interest_id);
    assert public.spotter_cancel_request(private_interest_id);
end;
$$;

select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000153","role":"authenticated"}', true);
do $$
begin
    assert public.spotter_connect_intent('00000000-0000-4000-8000-000000000151') = 'saved',
        'A canceled interest cannot match';
    assert public.spotter_block('00000000-0000-4000-8000-000000000151');
end;
$$;

select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000151","role":"authenticated"}', true);
do $$
begin
    begin
        perform public.spotter_connect_intent('00000000-0000-4000-8000-000000000153');
        raise exception 'Blocked account could match';
    exception when insufficient_privilege then null;
    end;
end;
$$;

reset role;
do $$
begin
    assert not has_function_privilege('anon', 'public.spotter_connect_intent(uuid)', 'execute');
    assert not has_table_privilege('authenticated', 'spotter_private.connections', 'select');
    assert (select count(*) from spotter_private.connections where matched_at is not null) = 1;
    assert (
        select count(distinct user_id) = 2 and count(*) = 2
        from public.client_notifications notice
        where coalesce(to_jsonb(notice)->>'web_url', to_jsonb(notice)->>'action_url') = '/client-spotter.html#matches'
            and title = 'New Spotter match'
            and user_id in ('00000000-0000-4000-8000-000000000151', '00000000-0000-4000-8000-000000000152',
                            '00000000-0000-4000-8000-000000000153')
    ), 'Each partner must receive exactly one match notification';
    assert not exists (
        select 1 from public.client_notifications where user_id = '00000000-0000-4000-8000-000000000153'
    ), 'Cancellation, blocks, or one-sided interest must not notify the third user';
end;
$$;

rollback;
