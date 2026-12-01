-- Run only against a disposable local Supabase database.
begin;

insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data) values
  ('57e529a2-c38e-4191-8f62-afeb14339001', 'benjaminbenz.fit@gmail.com', now(), '{}'::jsonb),
  ('57e529a2-c38e-4191-8f62-afeb14339002', 'trainer-parq@example.invalid', now(), '{}'::jsonb),
  ('57e529a2-c38e-4191-8f62-afeb14339003', 'parq-client@example.invalid', now(), '{"full_name":"Client Fixture"}'::jsonb),
  ('57e529a2-c38e-4191-8f62-afeb14339004', 'other-trainer-parq@example.invalid', now(), '{}'::jsonb),
  ('57e529a2-c38e-4191-8f62-afeb14339005', 'other-client-parq@example.invalid', now(), '{}'::jsonb);

create function pg_temp.parq_actor(p_id uuid, p_email text, p_oauth_client text default null) returns void
language sql as $$
  select set_config('request.jwt.claims', jsonb_strip_nulls(jsonb_build_object(
      'sub', p_id, 'email', p_email, 'role', 'authenticated', 'client_id', p_oauth_client
  ))::text, true);
$$;

set local role anon;
do $$
begin
  assert not has_function_privilege(current_user, 'public.gruntr_client_parq_requests()', 'execute');
  assert not has_function_privilege(current_user, 'public.gruntr_client_submit_parq(uuid,jsonb)', 'execute');
  assert not has_function_privilege(current_user, 'public.gruntr_trainer_parq_request(uuid)', 'execute');
end;
$$;
reset role;

set local role authenticated;
do $$
declare
  owner_id constant uuid := '57e529a2-c38e-4191-8f62-afeb14339001';
  trainer_id constant uuid := '57e529a2-c38e-4191-8f62-afeb14339002';
  client_id constant uuid := '57e529a2-c38e-4191-8f62-afeb14339003';
  other_trainer_id constant uuid := '57e529a2-c38e-4191-8f62-afeb14339004';
  other_client_id constant uuid := '57e529a2-c38e-4191-8f62-afeb14339005';
  trainer_email constant text := 'trainer-parq@example.invalid';
  client_email constant text := 'parq-client@example.invalid';
  other_trainer_email constant text := 'other-trainer-parq@example.invalid';
  other_client_email constant text := 'other-client-parq@example.invalid';
  oauth_client constant text := '14edf83c-fdc4-4616-87af-b99295f0bb64';
  answers constant jsonb := '{
    "heart_condition":"No",
    "chest_pain_activity":"No",
    "chest_pain_rest":"No",
    "bone_joint_problem":"Maybe",
    "other_activity_reason":"No",
    "fitness_goals":"  Improve balance.  ",
    "availability_days":["Sunday","Friday"],
    "commitment_level":3
  }'::jsonb;
  bad_answers jsonb;
  invite text;
  other_invite text;
  assignment_id uuid;
  pending_id uuid;
  first_id uuid;
  cancelled_id uuid;
  request jsonb;
  completed jsonb;
begin
  perform pg_temp.parq_actor(owner_id, 'benjaminbenz.fit@gmail.com');
  perform public.gruntr_owner_set_trainer(trainer_email, 'Trainer Fixture', null, true);
  perform public.gruntr_owner_set_trainer(other_trainer_email, 'Other Trainer Fixture', null, true);

  perform pg_temp.parq_actor(trainer_id, trainer_email);
  invite := public.gruntr_trainer_create_invite(client_email)->>'token';
  perform pg_temp.parq_actor(other_trainer_id, other_trainer_email);
  other_invite := public.gruntr_trainer_create_invite(client_email)->>'token';
  perform pg_temp.parq_actor(client_id, client_email);
  assignment_id := (public.gruntr_trainer_accept_invite(invite)->>'assignment_id')::uuid;
  assert public.gruntr_client_parq_requests() = '[]'::jsonb;

  perform pg_temp.parq_actor(other_trainer_id, other_trainer_email);
  begin
    perform public.gruntr_trainer_request_parq(client_id);
    raise exception 'An unassigned trainer sent a questionnaire.';
  exception when insufficient_privilege then null; end;

  perform pg_temp.parq_actor(trainer_id, trainer_email);
  request := public.gruntr_trainer_request_parq(client_id);
  first_id := (request->>'id')::uuid;
  assert request->>'state' = 'pending';
  assert request->>'trainer_name' = 'Trainer Fixture';
  assert request->>'client_name' = 'Client Fixture';
  assert request = public.gruntr_trainer_request_parq(client_id);
  assert public.gruntr_trainer_parq_requests(client_id) = jsonb_build_array(request);
  assert public.gruntr_trainer_parq_request(first_id)->'answers' = 'null'::jsonb;
  assert not has_table_privilege(current_user, 'trainer_workspace_private.parq_requests', 'select');

  perform pg_temp.parq_actor(trainer_id, trainer_email, oauth_client);
  begin
    perform public.gruntr_trainer_parq_request(first_id);
    raise exception 'A third-party trainer token accessed a PAR-Q.';
  exception when insufficient_privilege then null; end;

  perform pg_temp.parq_actor(client_id, client_email, oauth_client);
  begin
    perform public.gruntr_client_submit_parq(first_id, answers);
    raise exception 'A third-party client token submitted a PAR-Q.';
  exception when insufficient_privilege then null; end;

  perform pg_temp.parq_actor(other_client_id, other_client_email);
  begin
    perform public.gruntr_client_parq_request(first_id);
    raise exception 'An unrelated client accessed another PAR-Q.';
  exception when insufficient_privilege then null; end;

  perform pg_temp.parq_actor(owner_id, 'benjaminbenz.fit@gmail.com');
  begin
    perform public.gruntr_trainer_parq_request(first_id);
    raise exception 'An owner without a trainer assignment accessed a PAR-Q.';
  exception when insufficient_privilege then null; end;
  perform public.gruntr_owner_set_trainer(trainer_email, 'Updated Trainer Fixture', null, true);

  perform pg_temp.parq_actor(client_id, client_email);
  assert public.gruntr_client_parq_requests() = jsonb_build_array(request);
  assert public.gruntr_client_parq_request(first_id)->'answers' = 'null'::jsonb;

  foreach bad_answers in array array[
    answers - 'chest_pain_rest',
    answers || '{"heart_condition":"Maybe"}'::jsonb,
    answers || '{"availability_days":["Friday","Friday"]}'::jsonb,
    answers || '{"contact_email":"not-a-field@example.invalid"}'::jsonb
  ] loop
    begin
      perform public.gruntr_client_submit_parq(first_id, bad_answers);
      raise exception 'Invalid questionnaire answers were accepted.';
    exception when invalid_parameter_value then null; end;
  end loop;

  completed := public.gruntr_client_submit_parq(first_id, answers);
  assert completed->>'state' = 'completed';
  assert completed->>'trainer_name' = 'Trainer Fixture';
  assert completed->>'client_name' = 'Client Fixture';
  assert completed->'answers'->>'fitness_goals' = 'Improve balance.';
  assert completed->'answers'->'availability_days' = '["Friday","Sunday"]'::jsonb;
  assert completed = public.gruntr_client_submit_parq(first_id, answers);
  begin
    perform public.gruntr_client_submit_parq(first_id, answers || '{"heart_condition":"Yes"}'::jsonb);
    raise exception 'A submitted PAR-Q was overwritten.';
  exception when unique_violation then null; end;

  perform pg_temp.parq_actor(trainer_id, trainer_email);
  assert public.gruntr_trainer_parq_request(first_id) = completed;
  assert not (public.gruntr_trainer_parq_requests(client_id)->0 ? 'answers');
  assert not public.gruntr_trainer_cancel_parq(first_id);
  request := public.gruntr_trainer_request_parq(client_id);
  cancelled_id := (request->>'id')::uuid;
  assert request->>'trainer_name' = 'Updated Trainer Fixture';
  assert public.gruntr_trainer_cancel_parq(cancelled_id);
  assert not public.gruntr_trainer_cancel_parq(cancelled_id);
  assert public.gruntr_trainer_parq_request(cancelled_id)->>'state' = 'cancelled';
  pending_id := (public.gruntr_trainer_request_parq(client_id)->>'id')::uuid;

  perform pg_temp.parq_actor(client_id, client_email);
  begin
    perform public.gruntr_client_submit_parq(cancelled_id, answers);
    raise exception 'A cancelled PAR-Q was submitted.';
  exception when invalid_parameter_value then null; end;
  assert public.gruntr_trainer_end_assignment(assignment_id);
  assert public.gruntr_client_parq_request(first_id) = completed;
  assert jsonb_array_length(public.gruntr_client_parq_requests()) = 1;
  begin
    perform public.gruntr_client_submit_parq(pending_id, answers);
    raise exception 'A disconnected trainer’s pending PAR-Q was submitted.';
  exception when insufficient_privilege then null; end;
  perform public.gruntr_trainer_accept_invite(other_invite);

  perform pg_temp.parq_actor(trainer_id, trainer_email);
  begin
    perform public.gruntr_trainer_parq_request(first_id);
    raise exception 'A former trainer still had access to answers.';
  exception when insufficient_privilege then null; end;

  perform pg_temp.parq_actor(other_trainer_id, other_trainer_email);
  assert public.gruntr_trainer_parq_requests(client_id) = '[]'::jsonb;
  begin
    perform public.gruntr_trainer_parq_request(first_id);
    raise exception 'Reassignment shared former questionnaires with the new trainer.';
  exception when insufficient_privilege then null; end;
  perform set_config('gruntr.parq_test_completed_id', first_id::text, true);
  perform set_config('gruntr.parq_test_pending_id', public.gruntr_trainer_request_parq(client_id)->>'id', true);
end;
$$;

reset role;
do $$
declare
  row_count integer;
begin
  if to_regclass('public.client_notifications') is not null then
    select count(*) into row_count from public.client_notifications n
    where n.user_id = '57e529a2-c38e-4191-8f62-afeb14339003'::uuid
      and n.kind = 'general' and n.title = 'New request from your trainer'
      and n.body = 'Open GRUNTR to view your request.'
      and coalesce(to_jsonb(n)->>'web_url', to_jsonb(n)->>'action_url') like '/client-parq.html?request=%';
    assert row_count = 4, 'Each new request should create one generic notification for its assigned recipient.';
    assert not exists (
      select 1 from public.client_notifications n
      where coalesce(to_jsonb(n)->>'web_url', to_jsonb(n)->>'action_url') like '/client-parq.html?request=%'
        and (n.user_id in ('57e529a2-c38e-4191-8f62-afeb14339001'::uuid, '57e529a2-c38e-4191-8f62-afeb14339002'::uuid)
          or n.body like '%Improve balance%')
    );
  end if;
end;
$$;

delete from auth.users
where id in ('57e529a2-c38e-4191-8f62-afeb14339002'::uuid, '57e529a2-c38e-4191-8f62-afeb14339004'::uuid);
set local role authenticated;
do $$
declare
  completed_id uuid := current_setting('gruntr.parq_test_completed_id')::uuid;
  pending_id uuid := current_setting('gruntr.parq_test_pending_id')::uuid;
begin
  perform pg_temp.parq_actor('57e529a2-c38e-4191-8f62-afeb14339003'::uuid, 'parq-client@example.invalid');
  assert public.gruntr_client_parq_request(completed_id)->'answers'->>'fitness_goals' = 'Improve balance.';
  assert public.gruntr_client_parq_request(completed_id)->>'trainer_name' = 'Trainer Fixture';
  assert jsonb_array_length(public.gruntr_client_parq_requests()) = 1;
  begin
    perform public.gruntr_client_parq_request(pending_id);
    raise exception 'An orphaned pending PAR-Q was still available.';
  exception when insufficient_privilege then null; end;
end;
$$;

reset role;
delete from auth.users where id = '57e529a2-c38e-4191-8f62-afeb14339003'::uuid;
do $$
begin
  assert not exists (
    select 1 from trainer_workspace_private.parq_requests
    where client_id = '57e529a2-c38e-4191-8f62-afeb14339003'::uuid
  );
end;
$$;
rollback;
