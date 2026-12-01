-- Run after the U.S. Spotter matching expansion on a local Supabase database.
begin;

insert into auth.users (id, email, email_confirmed_at) values
    ('00000000-0000-4000-8000-000000000301', 'pilot-clubs@example.invalid', now()),
    ('00000000-0000-4000-8000-000000000302', 'pilot-match@example.invalid', now()),
    ('00000000-0000-4000-8000-000000000303', 'pilot-existing@example.invalid', now()),
    ('00000000-0000-4000-8000-000000000304', 'pilot-wilton-clubs@example.invalid', now());

-- This fixture stands in for an existing matching profile outside the pilot.
insert into spotter_private.profiles (user_id, preferences, zip, gender, waiver_version)
values ('00000000-0000-4000-8000-000000000303', '{"name":"Existing member"}', '94510', 'undisclosed', 'spotter-waiver-v1');

select set_config('app.test_pilot_profile', '{
    "name":"Synthetic member","zip":"94510","gender":"undisclosed",
    "search_area":"radius","radius":50,"goals":["Build strength"],"preferences":["Accountability"],
    "availability":["Weekday mornings"],"level":"Beginner","gym":"Home or outdoors","frequency":"2 sessions",
    "adult":true,"waiver_version":"spotter-waiver-v1"
}', true);

do $$
begin
    assert not has_function_privilege('anon', 'public.spotter_matching_eligibility(text)', 'execute');
    assert not has_function_privilege('anon', 'public.spotter_enable_clubs(text,text,boolean,text)', 'execute');
    assert not has_function_privilege('authenticated', 'spotter_private.matching_zip_status(text)', 'execute');
    assert not has_table_privilege('authenticated', 'spotter_private.profiles', 'update');
end;
$$;

set local role authenticated;
select set_config('request.jwt.claims',
    '{"sub":"00000000-0000-4000-8000-000000000301","role":"authenticated","is_anonymous":true}', true);
do $$
begin
    begin
        perform public.spotter_matching_eligibility('94103');
        raise exception 'An anonymous account could check eligibility.';
    exception when insufficient_privilege then null;
    end;
end;
$$;

select set_config('request.jwt.claims',
    '{"sub":"00000000-0000-4000-8000-000000000301","role":"authenticated"}', true);
do $$
declare
    code text;
    rejection text;
    profile jsonb;
begin
    -- San Francisco, Los Angeles, Chicago, Miami, and all five New York City boroughs.
    foreach code in array array['94103','90012','60601','33130','10001','10451','11201','11101','10301'] loop
        assert public.spotter_matching_eligibility(code) = 'eligible', code;
    end loop;
    assert public.spotter_matching_eligibility(' 94103 ') = 'eligible';
    -- New hubs and adjacent ZIPs, including mapped municipality boundaries and leading zeroes.
    foreach code in array array[
        '90069','94103','94612','92262','92103','98122','97214','80302','86001',
        '33305','33311','33334','33139','33040','32803','30309','70116','77006',
        '20009','07302','07712','02108','02657','02903','19971','55403','48220'
    ] loop
        assert public.spotter_matching_eligibility(code) = 'eligible', code;
    end loop;
    assert public.spotter_matching_eligibility('94510') = 'outside_pilot', 'Benicia retains Clubs access';
    assert public.spotter_matching_eligibility('M4Y 1Y5') = 'invalid_zip', 'Non-U.S. postal codes are still outside signup';
    assert public.spotter_matching_eligibility('99999') = 'invalid_zip';
    assert public.spotter_matching_eligibility('00000') = 'invalid_zip';
    assert public.spotter_matching_eligibility(null) = 'invalid_zip';

    begin
        perform public.spotter_save_profile(current_setting('app.test_pilot_profile')::jsonb);
        raise exception 'Matching signup bypassed the pilot.';
    exception when invalid_parameter_value then
        get stacked diagnostics rejection = pg_exception_detail;
        assert rejection = 'outside_pilot';
    end;
    assert public.spotter_get_profile() is null;
    begin
        perform public.spotter_group_cities('');
        raise exception 'The account had access to Groups without enrollment.';
    exception when insufficient_privilege then null;
    end;
    begin
        perform public.spotter_enable_clubs('94510','Club member',false,'spotter-waiver-v1');
        raise exception 'Club enrollment bypassed age consent.';
    exception when invalid_parameter_value then null;
    end;
    begin
        perform public.spotter_enable_clubs('94510','Club member',true,'old-waiver');
        raise exception 'Club enrollment accepted an obsolete waiver.';
    exception when invalid_parameter_value then null;
    end;
    begin
        perform public.spotter_enable_clubs('99999','Club member',true,'spotter-waiver-v1');
        raise exception 'Club enrollment accepted an unknown ZIP.';
    exception when invalid_parameter_value then
        get stacked diagnostics rejection = pg_exception_detail;
        assert rejection = 'invalid_zip';
    end;
    assert public.spotter_get_profile() is null;
    profile := public.spotter_enable_clubs('94510','Club member',true,'spotter-waiver-v1');
    assert profile @> '{"clubs_only":true,"active":false,"name":"Club member"}';
    assert public.spotter_get_profile() = profile;
    assert public.spotter_enable_clubs('94510','Club member',true,'spotter-waiver-v1') = profile;

    begin
        perform public.spotter_set_active(true);
        raise exception 'A club-only account could make itself discoverable.';
    exception when insufficient_privilege then null;
    end;
    begin
        perform public.spotter_discover();
        raise exception 'A club-only account could start partner discovery.';
    exception when insufficient_privilege then null;
    end;
    begin
        perform public.spotter_save_profile(current_setting('app.test_pilot_profile')::jsonb);
        raise exception 'An outside-pilot club account could convert to matching.';
    exception when invalid_parameter_value then
        get stacked diagnostics rejection = pg_exception_detail;
        assert rejection = 'outside_pilot';
    end;

    assert public.spotter_group_cities('') #>> '{default_city,name}' = 'Benicia';
    begin
        perform public.spotter_set_club_membership('running',true);
        raise exception 'The member joined without the club’s own waiver.';
    exception when insufficient_privilege then null;
    end;
    begin
        perform public.spotter_club_posts('running');
        raise exception 'A nonmember could open the club board.';
    exception when insufficient_privilege then null;
    end;
    assert public.spotter_accept_club_waiver_and_join('running','spotter-club-waiver-v1');
    assert public.spotter_joined_city_clubs() #>> '{0,city,name}' = 'Benicia';
    assert public.spotter_local_clubs() #>> '{0,member_count}' = '1';
    assert public.spotter_post_to_club('running','10000000-0000-4000-8000-000000000301','A club-only post');
    assert public.spotter_club_posts('running') #>> '{0,author_name}' = 'Club member';
end;
$$;

reset role;
do $$
begin
    assert exists (
        select 1 from spotter_private.owner_city_memberships('us-place-0605290')
        where club_id = 'running' and member_id = '00000000-0000-4000-8000-000000000301'
    ), 'Club-only members appear in the city club moderation counts';
end;
$$;

set local role authenticated;
select set_config('request.jwt.claims',
    '{"sub":"00000000-0000-4000-8000-000000000304","role":"authenticated"}', true);
do $$
begin
    assert public.spotter_enable_clubs('33305','Wilton club member',true,'spotter-waiver-v1')
        @> '{"clubs_only":true,"active":false,"zip":"33305"}';
    assert public.spotter_save_profile(current_setting('app.test_pilot_profile')::jsonb || '{"zip":"33305"}')
        @> '{"clubs_only":false,"active":true,"zip":"33305"}',
        'A Clubs member in a newly eligible hub can upgrade at their saved ZIP';
end;
$$;

select set_config('request.jwt.claims',
    '{"sub":"00000000-0000-4000-8000-000000000302","role":"authenticated"}', true);
do $$
declare
    profile jsonb := current_setting('app.test_pilot_profile')::jsonb;
    rejection text;
begin
    profile := public.spotter_save_profile(profile || '{"zip":"94103"}');
    assert profile @> '{"clubs_only":false,"active":true,"zip":"94103"}';
    assert not public.spotter_discover() @> '[{"id":"00000000-0000-4000-8000-000000000301"}]',
        'Club-only members are excluded even when within radius';
    begin
        perform public.spotter_connect('00000000-0000-4000-8000-000000000301');
        raise exception 'Direct connection to a club-only account succeeded.';
    exception when insufficient_privilege then null;
    end;
    begin
        perform public.spotter_save_profile(profile || '{"zip":"94510"}');
        raise exception 'A pilot matching account moved outside the pilot.';
    exception when invalid_parameter_value then
        get stacked diagnostics rejection = pg_exception_detail;
        assert rejection = 'outside_pilot';
    end;
end;
$$;

select set_config('request.jwt.claims',
    '{"sub":"00000000-0000-4000-8000-000000000303","role":"authenticated"}', true);
do $$
begin
    assert public.spotter_save_profile(current_setting('app.test_pilot_profile')::jsonb)
        @> '{"clubs_only":false,"active":true,"zip":"94510"}';
    assert public.spotter_discover() @> '[{"id":"00000000-0000-4000-8000-000000000302"}]',
        'Existing matching accounts retain discovery at their saved ZIP';
end;
$$;

select set_config('request.jwt.claims',
    '{"sub":"00000000-0000-4000-8000-000000000301","role":"authenticated"}', true);
do $$
begin
    assert public.spotter_save_profile(current_setting('app.test_pilot_profile')::jsonb || '{"zip":"94103"}')
        @> '{"clubs_only":false,"active":true,"zip":"94103"}';
    assert public.spotter_discover_filtered('{}'::jsonb) @> '[{"id":"00000000-0000-4000-8000-000000000302"}]';
    assert public.spotter_joined_city_clubs() #>> '{0,city,name}' = 'Benicia';
    assert public.spotter_club_posts('running','us-place-0605290') #>> '{0,body}' = 'A club-only post';

    assert public.spotter_set_active(false) @> '{"active":false,"clubs_only":false}';
    assert public.spotter_joined_city_clubs() #>> '{0,city,name}' = 'Benicia';
    assert public.spotter_club_posts('running','us-place-0605290') #>> '{0,body}' = 'A club-only post';
    assert public.spotter_post_to_club('running','10000000-0000-4000-8000-000000000302',
        'Groups are still active','us-place-0605290');
    begin
        perform public.spotter_discover_filtered('{}'::jsonb);
        raise exception 'A member who turned matching off could still use Discover.';
    exception when insufficient_privilege then null;
    end;
    assert public.spotter_set_active(true) @> '{"active":true,"clubs_only":false,"zip":"94103"}';
    assert public.spotter_discover_filtered('{}'::jsonb) @> '[{"id":"00000000-0000-4000-8000-000000000302"}]';
    assert public.spotter_delete_club_post('running','10000000-0000-4000-8000-000000000301','us-place-0605290');
    assert public.spotter_set_club_membership('running',false,'us-place-0605290');
    assert public.spotter_joined_city_clubs() = '[]'::jsonb;
end;
$$;

rollback;
