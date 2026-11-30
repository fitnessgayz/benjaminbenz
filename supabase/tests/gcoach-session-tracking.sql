begin;

create table if not exists public.training_coach_client_assignments (
    client_email text primary key,
    coach_user_id uuid not null references auth.users(id),
    assigned_at timestamptz not null
);

insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data) values
    ('cc100000-0000-4000-8000-000000000001', 'benjaminbenz.fit@gmail.com', now(), '{}'),
    ('cc100000-0000-4000-8000-000000000002', 'owner-session@example.test', now(), '{}'),
    ('cc100000-0000-4000-8000-000000000003', 'trainer-a-session@example.test', now(), '{}'),
    ('cc100000-0000-4000-8000-000000000004', 'trainer-b-session@example.test', now(), '{}'),
    ('cc100000-0000-4000-8000-000000000005', 'manual-client@example.test', now(), '{}');

insert into public.client_programs (id, client_email, client_name, program_title, membership_type,
    session_count_used, session_count_total, session_dates)
values
    ('cc200000-0000-4000-8000-000000000001', 'owner-session@example.test', 'Owner client', 'Owner program',
        'personal_training', 3, 10, '["2026-11-05"]'),
    ('cc200000-0000-4000-8000-000000000002', 'manual-client@example.test', 'Assigned trainer client', 'Manual program',
        'app_access_only', 0, 0, '[]');

insert into public.training_coach_client_assignments values
    ('owner-session@example.test', 'cc100000-0000-4000-8000-000000000001', now());

insert into trainer_workspace_private.trainers (id, email, display_name) values
    ('cc100000-0000-4000-8000-000000000003', 'trainer-a-session@example.test', 'Trainer A'),
    ('cc100000-0000-4000-8000-000000000004', 'trainer-b-session@example.test', 'Trainer B');

insert into trainer_workspace_private.assignments (id, trainer_id, client_id, client_email) values
    ('cc300000-0000-4000-8000-000000000001', 'cc100000-0000-4000-8000-000000000003',
      'cc100000-0000-4000-8000-000000000005', 'manual-client@example.test');

insert into public.coach_alex_fitness_history (singleton, source_read_at, sessions)
values (true, '2026-11-29T20:00:00Z', '[{"package_number":2,"session_number":1,"session_date":"2026-11-01","start_time":"10:00"}]')
on conflict (singleton) do nothing;
insert into public.coach_fwb_monthly_session_totals (month_start, through_at, completed_count, cancelled_count)
values (date '2026-11-01', '2026-11-29T20:00:00Z', 40, 3)
on conflict (month_start) do nothing;

set local role authenticated;
select set_config('request.jwt.claims',
    '{"sub":"cc100000-0000-4000-8000-000000000001","email":"benjaminbenz.fit@gmail.com"}', true);
do $$
declare
    rows jsonb;
    owner_assignment uuid;
begin
    assert public.gruntr_prepare_owner_gcoach();
    assert exists (select 1 from public.coach_alex_fitness_history);
    assert exists (select 1 from public.coach_fwb_monthly_session_totals);
    rows := public.gruntr_owner_client_session_counts();
    assert jsonb_array_length(rows) = 1 and rows #>> '{0,name}' = 'Owner client';
    assert rows #>> '{0,used}' = '3' and rows #>> '{0,total}' = '10';
    owner_assignment := (rows #>> '{0,assignment_id}')::uuid;
    assert public.gruntr_owner_save_client_session_counts(owner_assignment, 'cc200000-0000-4000-8000-000000000001', 3, 10, 4, 10);
    assert public.gruntr_owner_save_client_session_counts(owner_assignment, 'cc200000-0000-4000-8000-000000000001', 3, 10, 4, 10);
    assert public.gruntr_owner_client_session_counts() #>> '{0,dates,0}' = '2026-11-05';
    begin
        perform public.gruntr_owner_save_client_session_counts(owner_assignment, 'cc200000-0000-4000-8000-000000000001', 3, 10, 5, 10);
        raise exception 'Stale owner count was able to overwrite a newer count';
    exception when serialization_failure then null;
    end;
    begin
        perform public.gruntr_owner_save_client_session_counts(
          'cc300000-0000-4000-8000-000000000001', 'cc200000-0000-4000-8000-000000000002', 0, 0, 5, 10);
        raise exception 'The owner session view escaped the personal-training roster';
    exception when insufficient_privilege then null;
    end;
end;
$$;

select set_config('request.jwt.claims',
    '{"sub":"cc100000-0000-4000-8000-000000000003","email":"trainer-a-session@example.test"}', true);
do $$
declare
    assignment constant uuid := 'cc300000-0000-4000-8000-000000000001';
    session_id constant uuid := 'cc400000-0000-4000-8000-000000000001';
    page jsonb;
begin
    assert public.gruntr_trainer_add_session_log(assignment, session_id, date '2026-11-30', time '09:00', '  Strength  ');
    assert public.gruntr_trainer_add_session_log(assignment, session_id, date '2026-11-30', time '09:00', 'Strength');
    page := public.gruntr_trainer_client_session_logs(assignment);
    assert page->>'count' = '1' and page #>> '{sessions,0,note}' = 'Strength';
    assert page #>> '{sessions,0,start_time}' = '09:00:00';
    assert not exists (select 1 from public.coach_alex_fitness_history);
    assert not exists (select 1 from public.coach_fwb_monthly_session_totals);
    begin
        perform public.gruntr_trainer_add_session_log(assignment, session_id, date '2026-11-29');
        raise exception 'A different entry reused a saved session ID';
    exception when invalid_parameter_value then null;
    end;
    begin
        perform public.gruntr_owner_client_session_counts();
        raise exception 'A regular trainer accessed the owner’s client counts';
    exception when insufficient_privilege then null;
    end;
end;
$$;

select set_config('request.jwt.claims',
    '{"sub":"cc100000-0000-4000-8000-000000000004","email":"trainer-b-session@example.test"}', true);
do $$
declare
    assignment constant uuid := 'cc300000-0000-4000-8000-000000000001';
begin
    begin
        perform public.gruntr_trainer_client_session_logs(assignment);
        raise exception 'Another trainer read private attendance';
    exception when insufficient_privilege then null;
    end;
    begin
        perform public.gruntr_trainer_add_session_log(
          assignment, 'cc400000-0000-4000-8000-000000000002', date '2026-11-30');
        raise exception 'Another trainer wrote private attendance';
    exception when insufficient_privilege then null;
    end;
end;
$$;

reset role;
update trainer_workspace_private.assignments set ended_at = now()
where id = 'cc300000-0000-4000-8000-000000000001';
set local role authenticated;
select set_config('request.jwt.claims',
    '{"sub":"cc100000-0000-4000-8000-000000000003","email":"trainer-a-session@example.test"}', true);
do $$
begin
    begin
        perform public.gruntr_trainer_client_session_logs('cc300000-0000-4000-8000-000000000001');
        raise exception 'An ended relationship still had access to attendance';
    exception when insufficient_privilege then null;
    end;
end;
$$;
rollback;
