-- Run against a disposable database with the trainer migrations applied.
begin;

insert into auth.users (id, email, email_confirmed_at) values
  ('0476f4d5-db70-4afe-8ed2-719a92b71c01', 'data-trainer-a@example.invalid', now()),
  ('0476f4d5-db70-4afe-8ed2-719a92b71c02', 'data-trainer-b@example.invalid', now()),
  ('0476f4d5-db70-4afe-8ed2-719a92b71c03', 'data-client-a@example.invalid', now()),
  ('0476f4d5-db70-4afe-8ed2-719a92b71c04', 'data-client-b@example.invalid', now());

insert into trainer_workspace_private.trainers (id, email, display_name) values
  ('0476f4d5-db70-4afe-8ed2-719a92b71c01', 'data-trainer-a@example.invalid', 'Trainer A'),
  ('0476f4d5-db70-4afe-8ed2-719a92b71c02', 'data-trainer-b@example.invalid', 'Trainer B');

insert into trainer_workspace_private.assignments (id, trainer_id, client_id, client_email, assigned_at) values
  ('0476f4d5-db70-4afe-8ed2-719a92b71d01', '0476f4d5-db70-4afe-8ed2-719a92b71c01',
    '0476f4d5-db70-4afe-8ed2-719a92b71c03', 'data-client-a@example.invalid', now() - interval '1 day'),
  ('0476f4d5-db70-4afe-8ed2-719a92b71d02', '0476f4d5-db70-4afe-8ed2-719a92b71c02',
    '0476f4d5-db70-4afe-8ed2-719a92b71c04', 'data-client-b@example.invalid', now() - interval '1 day');

insert into public.client_programs
  (client_email, client_name, program_title, workouts, coach_note_body, fitness_goal, membership_type)
values
  ('data-client-a@example.invalid', 'Client A', 'Original program',
    '[{"title":"Circuit day","format":"circuit","exercises":[{"name":"Squat","code":"A1","prescription":"2 × 8","rest":"90 sec","instructions":["Kept"]}]}]',
    'Owner-private fixture', 'Strength', 'app_access_only'),
  ('data-client-b@example.invalid', 'Client B', 'Other program', '[]', 'Unrelated', '', 'app_access_only');

insert into public.client_progress (client_email, entry_date, bodyweight, goal_note) values
  ('data-client-a@example.invalid', current_date, 160, 'Do not include'),
  ('data-client-b@example.invalid', current_date, 180, 'Unrelated');

insert into public.client_check_ins (client_email, occurred_on, energy, note, created_at) values
  ('data-client-a@example.invalid', current_date, 4, 'Current assignment check-in', now()),
  ('data-client-a@example.invalid', current_date - 2, 2, 'Prior coach check-in', now() - interval '2 days'),
  ('data-client-b@example.invalid', current_date, 3, 'Other check-in', now());

insert into public.client_workout_logs (client_email, entry_date, workout_title, exercise_code,
  exercise_name, set_number, reps, weight_used, completed_at) values
  ('data-client-a@example.invalid', current_date, 'Strength workout', 'E1', 'Squat', 1, 6, 95, now()),
  ('data-client-a@example.invalid', current_date, 'Unfinished workout', 'E1', 'Squat', 1, 6, 95, null),
  ('data-client-b@example.invalid', current_date, 'Unassigned workout', 'E1', 'Squat', 1, 6, 95, now());

set local role anon;
do $$
begin
  assert not has_function_privilege(current_user, 'public.trainer_get_client(uuid)', 'execute');
  assert not has_function_privilege(current_user, 'public.trainer_log_workout(uuid,uuid,text,date,jsonb)', 'execute');
end;
$$;
reset role;

select set_config('request.jwt.claims',
  '{"sub":"0476f4d5-db70-4afe-8ed2-719a92b71c01","email":"data-trainer-a@example.invalid"}', true);
set local role authenticated;
do $$
declare
  client_a uuid := '0476f4d5-db70-4afe-8ed2-719a92b71c03';
  client_b uuid := '0476f4d5-db70-4afe-8ed2-719a92b71c04';
  session_id uuid := '0476f4d5-db70-4afe-8ed2-719a92b71c05';
  sets jsonb := '[{"exercise":"Squat","weight":100,"reps":8.0},{"exercise":"Press","weight":45.5,"reps":6},{"exercise":"squat","weight":110,"reps":7}]';
  details jsonb;
  revision text;
  kept jsonb;
  saved jsonb;
  found_workout jsonb;
begin
  details := public.trainer_get_client(client_a);
  assert details #>> '{profile,display_name}' = 'Client A';
  assert details #>> '{profile,fitness_goal}' = 'Strength';
  assert strpos(details::text, 'Owner-private') = 0;
  assert strpos(details::text, 'Do not include') = 0;
  assert details #>> '{progress,0,bodyweight}' = '160';
  assert jsonb_array_length(details->'check_ins') = 1;
  assert details #>> '{check_ins,0,note}' = 'Current assignment check-in';
  assert details #>> '{workouts,0,title}' = 'Strength workout';
  assert jsonb_array_length(details->'workouts') = 1;
  assert not has_table_privilege(current_user, 'trainer_workspace_private.workout_receipts', 'select');

  begin
    perform public.trainer_get_client(client_b);
    raise exception 'Cross-client detail succeeded.';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.trainer_save_program(client_b, repeat('0', 64), 'Wrong client', '', null);
    raise exception 'Cross-client program mutation succeeded.';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.trainer_log_workout(client_b, session_id, 'Wrong client', current_date, sets);
    raise exception 'Cross-client workout mutation succeeded.';
  exception when insufficient_privilege then null;
  end;

  revision := details #>> '{program,revision}';
  kept := details #> '{program,workouts,0}';
  saved := public.trainer_save_program(client_a, revision, 'Updated program', 'New summary',
    jsonb_build_array(kept, '{"title":"Day B","exercises":[{"name":"Dumbbell Press","sets":3,"reps":"8–12"}]}'::jsonb));
  assert saved #> '{workouts,0}' = kept;
  assert saved #>> '{workouts,1,exercises,0,prescription}' = '3 × 8–12';
  begin
    perform public.trainer_save_program(client_a, revision, 'Stale title', '', null);
    raise exception 'An old program revision replaced the latest program.';
  exception when serialization_failure then null;
  end;

  saved := public.trainer_log_workout(client_a, session_id, 'Strength workout', current_date, sets);
  assert saved #>> '{title}' = 'Strength workout (2)';
  assert saved #>> '{set_count}' = '3';
  assert saved = public.trainer_log_workout(client_a, session_id, 'Strength workout', current_date, sets);
  begin
    perform public.trainer_log_workout(client_a, session_id, 'Different title', current_date, sets);
    raise exception 'Same workout id accepted different data.';
  exception when unique_violation then null;
  end;
  begin
    perform public.trainer_log_workout(client_a, gen_random_uuid(), 'Malformed workout', current_date,
      '[{"exercise":"Squat","weight":100,"reps":3.5}]');
    raise exception 'Invalid reps accepted.';
  exception when invalid_parameter_value then null;
  end;

  select item into strict found_workout from jsonb_array_elements(public.trainer_get_client(client_a)->'workouts') f(item)
  where item->>'session_id' = session_id::text;
  assert found_workout->>'logged_by' = 'Trainer A';
  assert found_workout #>> '{sets,1,set_number}' = '2';
  assert public.trainer_recent_activity() @> '[{"kind":"workout","logged_by":"Trainer A"}]';
  assert public.trainer_recent_activity() @> '[{"kind":"check_in","display_name":"Client A"}]';
  assert strpos(public.trainer_recent_activity()::text, 'Client B') = 0;
end;
$$;
reset role;

do $$
begin
  assert (select count(*) from public.client_workout_logs
    where client_email = 'data-client-a@example.invalid'
      and session_id = '0476f4d5-db70-4afe-8ed2-719a92b71c05'
      and completed_at is not null) = 3;
  assert (select coach_note_body from public.client_programs
    where client_email = 'data-client-a@example.invalid') = 'Owner-private fixture';
  assert (select membership_type from public.client_programs
    where client_email = 'data-client-a@example.invalid') = 'app_access_only';
end;
$$;

update trainer_workspace_private.assignments
  set ended_at = clock_timestamp() where id = '0476f4d5-db70-4afe-8ed2-719a92b71d01';
set local role authenticated;
do $$
begin
  assert public.trainer_recent_activity() = '[]'::jsonb;
  begin
    perform public.trainer_get_client('0476f4d5-db70-4afe-8ed2-719a92b71c03');
    raise exception 'Ended assignment still returned client data.';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

rollback;
