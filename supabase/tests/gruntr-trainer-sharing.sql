-- Run on a disposable database after the trainer sharing migration.
-- Made-up people only; everything rolls back.
begin;
insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data) values
  ('7a000000-0000-4000-8000-000000000001', 'share-trainer@example.invalid', now(), '{}'),
  ('7a000000-0000-4000-8000-000000000002', 'share-client@example.invalid', now(), '{"full_name":"Maya"}'),
  ('7a000000-0000-4000-8000-000000000003', 'share-fwb@example.invalid', now(), '{}'),
  ('7a000000-0000-4000-8000-000000000004', 'share-other@example.invalid', now(), '{}');
insert into public.client_programs (client_email, client_name, program_title, membership_type) values
  ('share-fwb@example.invalid', 'FWB client', 'Plan', 'personal_training');
insert into trainer_workspace_private.trainers (id, email, display_name) values
  ('7a000000-0000-4000-8000-000000000001', 'share-trainer@example.invalid', 'Alex'),
  ('7a000000-0000-4000-8000-000000000004', 'share-other@example.invalid', 'Other');
insert into public.client_workout_logs (client_email, workout_title, exercise_name, reps, weight_used, completed_at)
  values ('share-client@example.invalid', 'Upper Body', 'Bench Press', 8, 95, now());
insert into public.client_progress (client_email, bodyweight) values ('share-client@example.invalid', 140);
set local role authenticated;

create function pg_temp.be(p_n int, p_email text) returns void language sql as $$
  select set_config('request.jwt.claims', jsonb_build_object(
    'sub', '7a000000-0000-4000-8000-00000000000' || p_n, 'email', p_email)::text, true);
$$;
create function pg_temp.denied(p_sql text, p_code text) returns void language plpgsql as $$
begin
  begin execute p_sql; exception when others then
    if sqlstate = p_code then return; end if; raise; end;
  raise exception 'Should have been refused: %', p_sql;
end;
$$;

do $$
declare
  token text; fwb_token text; link uuid; detail jsonb;
  client uuid := '7a000000-0000-4000-8000-000000000002';
begin
  perform pg_temp.be(1, 'share-trainer@example.invalid');
  token := public.gruntr_trainer_create_invite('share-client@example.invalid') ->> 'token';
  fwb_token := public.gruntr_trainer_create_invite('share-fwb@example.invalid') ->> 'token';

  perform pg_temp.be(3, 'share-fwb@example.invalid');
  perform pg_temp.denied(format('select public.gruntr_trainer_accept_invite(%L)', fwb_token), '23505');
  perform pg_temp.denied(format('select trainer_workspace_private.accept_invite(%L)', fwb_token), '42501');

  perform pg_temp.be(2, 'share-client@example.invalid');
  detail := public.gruntr_trainer_accept_invite(token);
  assert detail -> 'sharing' = '{"workouts":true,"body_stats":false,"check_ins":false}'::jsonb;
  link := (detail ->> 'assignment_id')::uuid;

  perform pg_temp.be(1, 'share-trainer@example.invalid');
  detail := public.trainer_get_client(client);
  assert jsonb_array_length(detail -> 'workouts') = 1, 'shared workouts';
  assert detail -> 'progress' = '[]'::jsonb, 'body stats start private';
  assert jsonb_array_length(public.trainer_recent_activity()) = 1;
  perform pg_temp.denied(format('select public.gruntr_client_trainer_sharing(%L, true, true, true)', link), '42501');
  perform pg_temp.denied(format('select trainer_workspace_private.client_detail_unfiltered(%L)', client), '42501');
  perform pg_temp.denied(format('select public.gruntr_trainer_request_parq(%L)', client), '42501');

  perform pg_temp.be(4, 'share-other@example.invalid');
  perform pg_temp.denied(format('select public.trainer_get_client(%L)', client), '42501');
  perform pg_temp.denied(format('select public.gruntr_client_trainer_sharing(%L, true)', link), '42501');

  perform pg_temp.be(2, 'share-client@example.invalid');
  assert public.gruntr_client_trainer_sharing(link, false, true) =
    '{"workouts":false,"body_stats":true,"check_ins":false}'::jsonb;

  perform pg_temp.be(1, 'share-trainer@example.invalid');
  detail := public.trainer_get_client(client);
  assert detail -> 'workouts' = '[]'::jsonb and jsonb_array_length(detail -> 'progress') = 1;
  assert public.trainer_recent_activity() = '[]'::jsonb, 'private workouts leave the activity list';

  perform pg_temp.be(2, 'share-client@example.invalid');
  assert public.gruntr_trainer_end_assignment(link);
  perform pg_temp.denied(format('select public.gruntr_client_trainer_sharing(%L)', link), '42501');
  perform pg_temp.be(1, 'share-trainer@example.invalid');
  perform pg_temp.denied(format('select public.trainer_get_client(%L)', client), '42501');
end;
$$;
rollback;
