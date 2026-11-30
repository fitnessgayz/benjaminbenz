-- Run on a disposable database after the client profile coach migration.
-- Also exercises legacy coach assignments if those tables are installed.
begin;

insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data) values
  ('64618a0c-4e38-46a9-ae83-05b6c4aa1200', 'profile-coach@example.invalid', now(), '{}'),
  ('64618a0c-4e38-46a9-ae83-05b6c4aa1201', 'profile-client@example.invalid', now(), '{}'),
  ('64618a0c-4e38-46a9-ae83-05b6c4aa1202', 'profile-unassigned@example.invalid', now(), '{}'),
  ('64618a0c-4e38-46a9-ae83-05b6c4aa1203', 'profile-legacy-client@example.invalid', now(), '{}'),
  ('64618a0c-4e38-46a9-ae83-05b6c4aa1204', 'profile-unverified@example.invalid', null, '{}'),
  ('64618a0c-4e38-46a9-ae83-05b6c4aa1205', 'benjaminbenz.fit@gmail.com', now(), '{"full_name":"benjaminbenz.fit@gmail.com"}');

insert into public.client_programs (client_email, client_name, membership_type) values
  ('profile-client@example.invalid', 'Assigned client', 'app_access_only'),
  ('profile-unassigned@example.invalid', 'Unassigned client', 'personal_training'),
  ('profile-legacy-client@example.invalid', 'Legacy client', 'personal_training');

insert into trainer_workspace_private.trainers (id, email, display_name, studio_name) values
  ('64618a0c-4e38-46a9-ae83-05b6c4aa1200', 'profile-coach@example.invalid', 'Coach Jordan', 'Union Studio');
insert into trainer_workspace_private.assignments (trainer_id, client_id, client_email) values
  ('64618a0c-4e38-46a9-ae83-05b6c4aa1200', '64618a0c-4e38-46a9-ae83-05b6c4aa1201', 'profile-client@example.invalid');

-- Disable any legacy automatic assignments from the fixture's program inserts.
do $$
begin
  if to_regclass('public.training_coach_client_assignments') is not null then
    delete from public.training_coach_client_assignments where client_email in
      ('profile-unassigned@example.invalid', 'profile-legacy-client@example.invalid');
  end if;
end;
$$;

select set_config('request.jwt.claims',
  '{"sub":"64618a0c-4e38-46a9-ae83-05b6c4aa1201","email":"profile-client@example.invalid"}', true);
set local role authenticated;
do $$
begin
  assert public.gruntr_client_profile_coach() = '{"coach_name":"Coach Jordan","studio_name":"Union Studio"}'::jsonb;
  assert public.gruntr_trainer_my_assignment() ->> 'trainer_name' = 'Coach Jordan';
  assert not has_function_privilege('anon', 'public.gruntr_client_profile_coach()', 'execute');
end;
$$;

select set_config('request.jwt.claims',
  '{"sub":"64618a0c-4e38-46a9-ae83-05b6c4aa1201","email":"profile-client@example.invalid","client_id":"external-ai"}', true);
do $$
begin
  begin
    perform public.gruntr_client_profile_coach();
    raise exception 'OAuth connection read the client coach profile.';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.gruntr_trainer_my_assignment();
    raise exception 'OAuth connection read the client coach assignment.';
  exception when insufficient_privilege then null;
  end;
end;
$$;

select set_config('request.jwt.claims',
  '{"sub":"64618a0c-4e38-46a9-ae83-05b6c4aa1202","email":"profile-unassigned@example.invalid"}', true);
do $$ begin assert public.gruntr_client_profile_coach() is null; end $$;

select set_config('request.jwt.claims',
  '{"sub":"64618a0c-4e38-46a9-ae83-05b6c4aa1204","email":"profile-unverified@example.invalid"}', true);
do $$
begin
  begin
    perform public.gruntr_client_profile_coach();
    raise exception 'Unverified account read the client coach profile.';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

update trainer_workspace_private.assignments set ended_at = now()
  where client_email = 'profile-client@example.invalid';
select set_config('request.jwt.claims',
  '{"sub":"64618a0c-4e38-46a9-ae83-05b6c4aa1201","email":"profile-client@example.invalid"}', true);
set local role authenticated;
do $$ begin assert public.gruntr_client_profile_coach() is null; end $$;
reset role;

do $$
begin
  if to_regclass('public.training_coach_client_assignments') is not null then
    insert into public.training_coaches (coach_user_id) values ('64618a0c-4e38-46a9-ae83-05b6c4aa1205');
    insert into public.training_coach_client_assignments (client_email, coach_user_id) values
      ('profile-legacy-client@example.invalid', '64618a0c-4e38-46a9-ae83-05b6c4aa1205');
  end if;
end;
$$;
select set_config('request.jwt.claims',
  '{"sub":"64618a0c-4e38-46a9-ae83-05b6c4aa1203","email":"profile-legacy-client@example.invalid"}', true);
set local role authenticated;
do $$
begin
  if to_regclass('public.training_coach_client_assignments') is null then
    assert public.gruntr_client_profile_coach() is null;
  else
    assert public.gruntr_client_profile_coach() = '{"coach_name":"Benjamin"}'::jsonb;
  end if;
end;
$$;
reset role;

update public.client_programs set membership_type = 'app_access_only'
  where client_email = 'profile-legacy-client@example.invalid';
set local role authenticated;
do $$ begin assert public.gruntr_client_profile_coach() is null; end $$;
reset role;

select set_config('request.jwt.claims',
  '{"sub":"64618a0c-4e38-46a9-ae83-05b6c4aa1205","email":"benjaminbenz.fit@gmail.com"}', true);
set local role authenticated;
do $$ begin assert public.gruntr_client_profile_coach() is null; end $$;
reset role;

rollback;
