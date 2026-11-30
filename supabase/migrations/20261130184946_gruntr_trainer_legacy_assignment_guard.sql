-- The GCoach iOS assignment table is installed in production by its own
-- deployment. Its existing roster stays in place and retains its own access.
-- Serialize both assignment entry points so one email cannot gain two active
-- trainer relationships across the two systems.
create function trainer_workspace_private.guard_legacy_assignment_overlap()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  email_key text := lower(btrim(new.client_email));
begin
  if tg_table_schema = 'trainer_workspace_private' and tg_table_name = 'assignments' then
    if new.ended_at is not null
      or to_regclass('public.training_coach_client_assignments') is null then
      return new;
    end if;

    perform pg_advisory_xact_lock(hashtextextended('gruntr-trainer:' || email_key, 0));
    -- A legacy assignment remains reserved while its trainer registration
    -- is paused. Its release must happen through the legacy owner workflow.
    if exists (
      select 1 from public.training_coach_client_assignments legacy
      where legacy.client_email = email_key
    ) then
      raise exception 'This trainer connection is unavailable. Ask the GRUNTR owner to review it.'
        using errcode = '22023';
    end if;
  elsif tg_table_schema = 'public' and tg_table_name = 'training_coach_client_assignments' then
    perform pg_advisory_xact_lock(hashtextextended('gruntr-trainer:' || email_key, 0));

    if exists (
      select 1 from trainer_workspace_private.assignments assignment
      where assignment.client_email = email_key and assignment.ended_at is null
    ) then
      -- The legacy membership trigger tries to assign the sole GCoach trainer
      -- as a side effect. Keep the membership write and omit that auto-insert.
      if tg_op = 'INSERT' and pg_trigger_depth() > 1 then
        return null;
      end if;
      raise exception 'This trainer connection is unavailable. Ask the GRUNTR owner to review it.'
        using errcode = '22023';
    end if;
  else
    raise exception 'Unexpected trainer relationship table.' using errcode = '39P01';
  end if;
  return new;
end;
$$;

revoke all on function trainer_workspace_private.guard_legacy_assignment_overlap()
  from public, anon, authenticated, service_role;

create trigger gruntr_trainer_guard_legacy_overlap
  before insert on trainer_workspace_private.assignments
  for each row execute function trainer_workspace_private.guard_legacy_assignment_overlap();

do $$
begin
  if to_regclass('public.training_coach_client_assignments') is not null then
    execute 'create trigger gruntr_legacy_trainer_guard_workspace_overlap
      before insert or update of client_email on public.training_coach_client_assignments
      for each row execute function trainer_workspace_private.guard_legacy_assignment_overlap()';
  end if;
end;
$$;
