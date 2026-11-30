-- Run in a disposable database after applying the Studio migration.
begin;

insert into auth.users (id, email, email_confirmed_at)
values
    ('8ed942bf-9c33-4251-90b4-750d8c330001', 'benjaminbenz.fit@gmail.com', now()),
    ('8ed942bf-9c33-4251-90b4-750d8c330002', 'studio-coached@example.invalid', now()),
    ('8ed942bf-9c33-4251-90b4-750d8c330003', 'studio-other-coached@example.invalid', now()),
    ('8ed942bf-9c33-4251-90b4-750d8c330004', 'studio-beta@example.invalid', now()),
    ('8ed942bf-9c33-4251-90b4-750d8c330005', 'studio-unconfirmed@example.invalid', null);

insert into public.client_programs (
    id, client_email, client_name, program_title, program_summary, account_type, membership_type,
    nutrition_plan, session_count_used, session_count_total, client_workout_layout, workouts
) values
    ('8ed942bf-9c33-4251-90b4-750d8c331002', 'studio-coached@example.invalid',
        'Studio fixture', 'Original program', 'Original summary', 'client', 'personal_training',
        '{"calories":"2400"}', 3, 10, '{"version":2}', '[{"title":"Original workout"}]'),
    ('8ed942bf-9c33-4251-90b4-750d8c331003', 'studio-other-coached@example.invalid',
        'Other coaching fixture', 'Independent program', '', 'client', 'online_training', '{}', 0, 0, null, '[]'),
    ('8ed942bf-9c33-4251-90b4-750d8c331004', 'studio-beta@example.invalid',
        'Beta fixture', 'Beta program', '', 'beta_tester', 'app_access_only', '{}', 0, 0, null, '[]'),
    ('8ed942bf-9c33-4251-90b4-750d8c331005', 'studio-unconfirmed@example.invalid',
        'Unconfirmed fixture', 'Unconfirmed program', '', 'client', 'personal_training', '{}', 0, 0, null, '[]');

create temp table studio_fixture(key text primary key, value jsonb);
grant select, insert, update on studio_fixture to authenticated, service_role;
insert into studio_fixture values
    ('original', (select to_jsonb(p) from public.client_programs p
                  where id = '8ed942bf-9c33-4251-90b4-750d8c331002')),
    ('replacement', '{"title":"Studio week 2","summary":"Studio delivery","workouts":[{"title":"Day A","exercises":[{"code":"A","name":"Squat","prescription":"3 × 8–12","rest":"60 sec","instructions":[]}]}]}');

set local role anon;
do $$
begin
    assert not has_function_privilege(current_user, 'public.studio_program_link_candidates()', 'execute');
    assert not has_function_privilege(current_user, 'public.studio_program_transfer_state(text)', 'execute');
    assert not has_schema_privilege(current_user, 'studio_program_private', 'usage');
end;
$$;
reset role;

select set_config('request.jwt.claims',
    '{"sub":"8ed942bf-9c33-4251-90b4-750d8c330002","email":"benjaminbenz.fit@gmail.com"}', true);
set local role authenticated;
do $$
begin
    begin
        perform public.studio_program_link_candidates();
        raise exception 'A forged owner claim could list clients.';
    exception when insufficient_privilege then null;
    end;
    begin
        perform public.create_studio_program_link('8ed942bf-9c33-4251-90b4-750d8c330002', 'Fixture Studio trainer');
        raise exception 'A forged owner claim could create a credential.';
    exception when insufficient_privilege then null;
    end;
    assert not has_table_privilege(current_user, 'studio_program_private.links', 'select');
    assert not has_function_privilege(current_user, 'public.studio_program_transfer_state(text)', 'execute');
    assert not has_function_privilege(current_user, 'public.studio_program_transfer_apply(text,text,text,jsonb)', 'execute');
end;
$$;
reset role;

select set_config('request.jwt.claims',
    '{"sub":"8ed942bf-9c33-4251-90b4-750d8c330001","email":"benjaminbenz.fit@gmail.com"}', true);
set local role authenticated;
do $$
declare
    candidates jsonb := public.studio_program_link_candidates();
    created jsonb;
    links jsonb;
begin
    assert candidates @> '[{"client_id":"8ed942bf-9c33-4251-90b4-750d8c330002","email":"studio-coached@example.invalid"}]';
    assert candidates @> '[{"client_id":"8ed942bf-9c33-4251-90b4-750d8c330003"}]';
    assert not (candidates @> '[{"client_id":"8ed942bf-9c33-4251-90b4-750d8c330004"}]');
    assert not (candidates @> '[{"client_id":"8ed942bf-9c33-4251-90b4-750d8c330005"}]');
    begin
        perform public.create_studio_program_link('8ed942bf-9c33-4251-90b4-750d8c330004', 'Fixture Studio trainer');
        raise exception 'A beta account was allowed a Studio assignment credential.';
    exception when no_data_found then null;
    end;

    created := public.create_studio_program_link('8ed942bf-9c33-4251-90b4-750d8c330002', 'Fixture Studio trainer');
    assert created ->> 'token' ~ '^gr_studio_[0-9a-f]{64}$';
    insert into studio_fixture values ('link', created);
    insert into studio_fixture values ('hash', to_jsonb(encode(sha256(convert_to(created ->> 'token', 'UTF8')), 'hex')));
    links := public.studio_program_links();
    assert links @> jsonb_build_array(jsonb_build_object(
        'id', created ->> 'id', 'client_name', 'Studio fixture', 'trainer_label', 'Fixture Studio trainer', 'revoked_at', null
    ));
    assert strpos(links::text, 'token') = 0;
    assert strpos(links::text, created ->> 'token') = 0;
end;
$$;
reset role;

-- A service call verifies the scoped token, then compares the revision and saves atomically.
select set_config('request.jwt.claims', '{"role":"service_role"}', true);
set local role service_role;
do $$
declare
    token_hash text := (select value #>> '{}' from studio_fixture where key = 'hash');
    old_revision text;
    result jsonb;
    retry jsonb;
    again jsonb;
    new_program jsonb := (select value from studio_fixture where key = 'replacement');
begin
    assert not has_function_privilege(current_user, 'public.create_studio_program_link(uuid,text)', 'execute');
    assert not has_table_privilege(current_user, 'studio_program_private.links', 'select');
    begin
        perform public.studio_program_transfer_state(repeat('0', 64));
        raise exception 'An unknown token authenticated.';
    exception when invalid_authorization_specification then null;
    end;

    old_revision := public.studio_program_transfer_state(token_hash) ->> 'revision';
    assert old_revision ~ '^[0-9a-f]{64}$';
    result := public.studio_program_transfer_apply(token_hash, 'send-week-2', old_revision, new_program);
    assert (result ->> 'assignment_id')::uuid is not null;
    assert result ->> 'revision' <> old_revision;
    assert (result ->> 'replayed')::boolean = false;
    assert public.studio_program_transfer_state(token_hash) ->> 'revision' = result ->> 'revision';

    retry := public.studio_program_transfer_apply(token_hash, 'send-week-2', old_revision, new_program);
    assert retry - 'replayed' = result - 'replayed';
    assert (retry ->> 'replayed')::boolean;
    begin
        perform public.studio_program_transfer_apply(token_hash, 'send-week-2', old_revision,
            new_program || '{"title":"Different program"}');
        raise exception 'A reused key accepted different content.';
    exception when unique_violation then null;
    end;
    begin
        perform public.studio_program_transfer_apply(token_hash, 'stale-week-2', old_revision, new_program);
        raise exception 'A stale revision was accepted.';
    exception when serialization_failure then null;
    end;
    begin
        perform public.studio_program_transfer_apply(token_hash, 'extra-fields', result ->> 'revision',
            new_program || '{"client_email":"studio-other-coached@example.invalid"}');
        raise exception 'Unexpected assignment data was accepted.';
    exception when invalid_parameter_value then null;
    end;

    again := public.studio_program_transfer_apply(token_hash, 'same-plan-new-idempotency-key', result ->> 'revision', new_program);
    assert again ->> 'assignment_id' <> result ->> 'assignment_id';
    assert again ->> 'revision' = result ->> 'revision';
end;
$$;
reset role;

do $$
declare
    original jsonb := (select value from studio_fixture where key = 'original');
    actual jsonb := (select to_jsonb(program) from public.client_programs program
                    where id = '8ed942bf-9c33-4251-90b4-750d8c331002');
    ignored text[] := array['program_title', 'program_summary', 'workouts', 'updated_at'];
    fixture_link_id uuid := (select (value ->> 'id')::uuid from studio_fixture where key = 'link');
begin
    assert actual - ignored = original - ignored, 'Preserve program identity and all client/account fields';
    assert actual ->> 'program_title' = 'Studio week 2';
    assert actual ->> 'program_summary' = 'Studio delivery';
    assert actual -> 'workouts' -> 0 -> 'exercises' -> 0 ->> 'prescription' = '3 × 8–12';
    assert (select program_title = 'Independent program' from public.client_programs
        where id = '8ed942bf-9c33-4251-90b4-750d8c331003');
    assert (select count(*) = 2 from studio_program_private.transfers where link_id = fixture_link_id);
    assert (select previous_program @> '{"title":"Original program","summary":"Original summary","workouts":[{"title":"Original workout"}]}'
       from studio_program_private.transfers where idempotency_key = 'send-week-2');
    assert (select token_hash = (select value #>> '{}' from studio_fixture where key='hash') from studio_program_private.links where id = fixture_link_id);
end;
$$;

update public.client_programs set client_archived = true where id = '8ed942bf-9c33-4251-90b4-750d8c331002';
set local role service_role;
do $$
begin
    begin
        perform public.studio_program_transfer_state((select value #>> '{}' from studio_fixture where key = 'hash'));
        raise exception 'The credential could read a state for an archived client.';
    exception when no_data_found then null;
    end;
end;
$$;
reset role;

select set_config('request.jwt.claims',
    '{"sub":"8ed942bf-9c33-4251-90b4-750d8c330001","email":"benjaminbenz.fit@gmail.com"}', true);
set local role authenticated;
do $$
declare
    link_id uuid := (select (value ->> 'id')::uuid from studio_fixture where key = 'link');
begin
    assert public.revoke_studio_program_link(link_id);
    assert not public.revoke_studio_program_link(link_id);
    assert (public.studio_program_links() -> 0 ->> 'revoked_at') is not null;
end;
$$;
reset role;

set local role service_role;
do $$
begin
    begin
        perform public.studio_program_transfer_state((select value #>> '{}' from studio_fixture where key = 'hash'));
        raise exception 'The revoked credential authenticated.';
    exception when invalid_authorization_specification then null;
    end;
end;
$$;
reset role;

rollback;
