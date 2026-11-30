-- Run on a disposable database with the legacy GCoach assignment schema and
-- the GRUNTR trainer migrations applied. The fixture rows are rolled back.
begin;

insert into auth.users (id, email, email_confirmed_at) values
  ('42faae65-0923-4799-abf4-274acfdf5701', 'legacy-coach-fixture@example.invalid', now()),
  ('42faae65-0923-4799-abf4-274acfdf5702', 'web-coach-fixture@example.invalid', now()),
  ('42faae65-0923-4799-abf4-274acfdf5703', 'legacy-client-fixture@example.invalid', now()),
  ('42faae65-0923-4799-abf4-274acfdf5704', 'web-client-fixture@example.invalid', now());

insert into public.training_coaches (coach_user_id, is_active) values
  ('42faae65-0923-4799-abf4-274acfdf5701', false);
insert into public.training_coach_client_assignments (client_email, coach_user_id) values
  ('legacy-client-fixture@example.invalid', '42faae65-0923-4799-abf4-274acfdf5701');

insert into trainer_workspace_private.trainers (id, email, display_name) values
  ('42faae65-0923-4799-abf4-274acfdf5702', 'web-coach-fixture@example.invalid', 'Web trainer');

insert into public.client_programs (client_email, client_name, membership_type) values
  ('legacy-client-fixture@example.invalid', 'Legacy trainee', 'app_access_only'),
  ('web-client-fixture@example.invalid', 'Web trainee', 'app_access_only'),
  ('free-client-fixture@example.invalid', 'Unassigned trainee', 'app_access_only');

create temp table trainer_legacy_fixture (key text primary key, value text);
grant select, insert on trainer_legacy_fixture to authenticated;

select set_config('request.jwt.claims',
  '{"sub":"42faae65-0923-4799-abf4-274acfdf5702","email":"web-coach-fixture@example.invalid"}', true);
set local role authenticated;
insert into trainer_legacy_fixture values
  ('legacy-client-token', public.gruntr_trainer_create_invite('legacy-client-fixture@example.invalid')->>'token'),
  ('web-client-token', public.gruntr_trainer_create_invite('web-client-fixture@example.invalid')->>'token');
reset role;

select set_config('request.jwt.claims',
  '{"sub":"42faae65-0923-4799-abf4-274acfdf5703","email":"legacy-client-fixture@example.invalid"}', true);
set local role authenticated;
do $$
begin
  assert not has_function_privilege(current_user,
    'trainer_workspace_private.guard_legacy_assignment_overlap()', 'execute');
  begin
    perform public.gruntr_trainer_accept_invite(
      (select value from trainer_legacy_fixture where key = 'legacy-client-token'));
    raise exception 'An existing legacy assignment was duplicated.';
  exception when invalid_parameter_value then
    assert sqlerrm = 'This trainer connection is unavailable. Ask the GRUNTR owner to review it.';
  end;
  assert public.gruntr_trainer_my_assignment() is null;
end;
$$;
reset role;

select set_config('request.jwt.claims',
  '{"sub":"42faae65-0923-4799-abf4-274acfdf5704","email":"web-client-fixture@example.invalid"}', true);
set local role authenticated;
insert into trainer_legacy_fixture values ('web-client-assignment', public.gruntr_trainer_accept_invite(
  (select value from trainer_legacy_fixture where key = 'web-client-token'))->>'assignment_id');
reset role;

do $$
declare
  legacy_coach uuid := '42faae65-0923-4799-abf4-274acfdf5701';
begin
  begin
    insert into public.training_coach_client_assignments (client_email, coach_user_id)
      values ('web-client-fixture@example.invalid', legacy_coach);
    raise exception 'An existing web assignment was duplicated.';
  exception when invalid_parameter_value then null;
  end;
  begin
    update public.training_coach_client_assignments
      set client_email = 'web-client-fixture@example.invalid'
      where client_email = 'legacy-client-fixture@example.invalid';
    raise exception 'The legacy email update bypassed the assignment guard.';
  exception when invalid_parameter_value then null;
  end;

  -- The real legacy program hook may auto-assign the only active coach.
  -- That nested insert must not roll back the approved membership change.
  update public.training_coaches set is_active = true where coach_user_id = legacy_coach;
  update public.client_programs set membership_type = 'personal_training'
    where client_email = 'web-client-fixture@example.invalid';
  assert (select membership_type from public.client_programs
    where client_email = 'web-client-fixture@example.invalid') = 'personal_training';
  assert not exists (select 1 from public.training_coach_client_assignments
    where client_email = 'web-client-fixture@example.invalid');
  update public.client_programs set membership_type = 'personal_training'
    where client_email = 'free-client-fixture@example.invalid';
  assert exists (select 1 from public.training_coach_client_assignments
    where client_email = 'free-client-fixture@example.invalid' and coach_user_id = legacy_coach);
  assert exists (select 1 from public.training_coach_client_assignments
    where client_email = 'legacy-client-fixture@example.invalid' and coach_user_id = legacy_coach);
end;
$$;

delete from public.training_coach_client_assignments
  where client_email = 'legacy-client-fixture@example.invalid';
select set_config('request.jwt.claims',
  '{"sub":"42faae65-0923-4799-abf4-274acfdf5703","email":"legacy-client-fixture@example.invalid"}', true);
set local role authenticated;
do $$
begin
  assert public.gruntr_trainer_accept_invite(
    (select value from trainer_legacy_fixture where key = 'legacy-client-token'))->>'assignment_id' is not null;
end;
$$;
reset role;

select set_config('request.jwt.claims',
  '{"sub":"42faae65-0923-4799-abf4-274acfdf5704","email":"web-client-fixture@example.invalid"}', true);
set local role authenticated;
do $$
begin
  assert public.gruntr_trainer_end_assignment(
    (select value::uuid from trainer_legacy_fixture where key = 'web-client-assignment'));
end;
$$;
reset role;
insert into public.training_coach_client_assignments (client_email, coach_user_id) values
  ('web-client-fixture@example.invalid', '42faae65-0923-4799-abf4-274acfdf5701');

rollback;
