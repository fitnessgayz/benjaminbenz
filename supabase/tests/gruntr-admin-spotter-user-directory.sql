-- Run against a disposable database with the Spotter and directory migrations applied.
begin;

insert into auth.users (id, email, email_confirmed_at)
values ('1a729163-1ae1-4c4d-a235-ae8900000001', 'benjaminbenz.fit@gmail.com', now()),
       ('1a729163-1ae1-4c4d-a235-ae8900000002', 'directory-active@example.invalid', now()),
       ('1a729163-1ae1-4c4d-a235-ae8900000003', 'directory-paused@example.invalid', now()),
       ('1a729163-1ae1-4c4d-a235-ae8900000004', 'directory-clubs@example.invalid', now()),
       ('1a729163-1ae1-4c4d-a235-ae8900000005', 'directory-unmapped@example.invalid', now());

insert into spotter_private.club_cities (id, name, region, country)
values ('directory-test-ca', 'Directory City', 'CA', 'US'),
       ('directory-test-ny', 'Directory City', 'NY', 'US');
insert into spotter_private.training_zip_cities (zip, city_id)
values ('94103', 'directory-test-ca'), ('94110', 'directory-test-ca'), ('10001', 'directory-test-ny')
on conflict (zip) do update set city_id = excluded.city_id;
insert into spotter_private.profiles (user_id, preferences, zip, gender, waiver_version, active, clubs_only)
values ('1a729163-1ae1-4c4d-a235-ae8900000002', '{"name":"Avery","about":"Synthetic private field"}',
        '94103', 'undisclosed', 'spotter-waiver-v1', true, false),
       ('1a729163-1ae1-4c4d-a235-ae8900000003', '{"name":"avery"}', '94110', 'undisclosed',
        'spotter-waiver-v1', false, false),
       ('1a729163-1ae1-4c4d-a235-ae8900000004', '{"name":"Casey"}', '10001', 'undisclosed',
        'spotter-waiver-v1', false, true),
       ('1a729163-1ae1-4c4d-a235-ae8900000005', '{}', '99998', 'undisclosed', 'spotter-waiver-v1', true, false);

set local role anon;
do $$
begin
    begin
        perform public.gruntr_admin_spotter_users();
        raise exception 'An anonymous account could access the directory.';
    exception when insufficient_privilege then null;
    end;
end;
$$;
reset role;

select set_config('request.jwt.claims',
    '{"sub":"1a729163-1ae1-4c4d-a235-ae8900000002","email":"benjaminbenz.fit@gmail.com"}', true);
set local role authenticated;
do $$
begin
    begin
        perform public.gruntr_admin_spotter_users();
        raise exception 'An account with the wrong email could access the directory.';
    exception when insufficient_privilege then null;
    end;
    assert not has_table_privilege('authenticated', 'spotter_private.profiles', 'select');
end;
$$;
reset role;

select set_config('request.jwt.claims',
    '{"sub":"1a729163-1ae1-4c4d-a235-ae8900000001","email":"benjaminbenz.fit@gmail.com"}', true);
set local role authenticated;
do $$
declare
    first_page jsonb := public.gruntr_admin_spotter_users(null, 1);
    cursor jsonb := first_page -> 'next_cursor';
    remaining jsonb;
    results jsonb;
begin
    assert first_page -> 'users' @>
        '[{"id":"1a729163-1ae1-4c4d-a235-ae8900000002","city_id":"directory-test-ca","active":true,"clubs_only":false}]';
    assert jsonb_typeof(cursor) = 'object';
    remaining := public.gruntr_admin_spotter_users(null, 3, cursor ->> 'city', cursor ->> 'name', (cursor ->> 'id')::uuid);
    assert remaining -> 'users' -> 0 @>
        '{"id":"1a729163-1ae1-4c4d-a235-ae8900000003","city_id":"directory-test-ca","active":false,"clubs_only":false}';
    assert remaining -> 'users' -> 1 @>
        '{"id":"1a729163-1ae1-4c4d-a235-ae8900000004","city_id":"directory-test-ny","active":false,"clubs_only":true}';
    assert remaining -> 'users' -> 2 @>
        '{"id":"1a729163-1ae1-4c4d-a235-ae8900000005","city_id":"unassigned","display_name":"Spotter member"}';
    assert remaining -> 'next_cursor' = 'null'::jsonb;

    results := public.gruntr_admin_spotter_users('  Directory City, CA  ');
    assert jsonb_array_length(results -> 'users') = 2;
    assert not (results -> 'users' -> 0 ?| array['zip', 'email', 'phone', 'preferences', 'about']);
    assert strpos(results::text, '94103') = 0 and strpos(results::text, '94110') = 0;
    assert strpos(results::text, 'Synthetic private field') = 0;
    assert public.gruntr_admin_spotter_users('No matching city') -> 'users' = '[]'::jsonb;
    assert public.gruntr_admin_spotter_users('City not available') -> 'users' @> '[{"city_id":"unassigned"}]';
    begin
        perform public.gruntr_admin_spotter_users(p_after_city => 'invalid-incomplete-cursor');
        raise exception 'An incomplete directory cursor was accepted.';
    exception when invalid_parameter_value then null;
    end;
end;
$$;
reset role;

rollback;
