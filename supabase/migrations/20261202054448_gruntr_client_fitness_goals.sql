create table public.client_fitness_goals (
  user_id uuid primary key references auth.users(id) on delete cascade default auth.uid(),
  goal text check (goal in ('strength', 'muscle', 'endurance', 'general')),
  experience text check (experience in ('new', 'regular')),
  first_login_required boolean not null default true,
  check ((goal is null) = (experience is null))
);

alter table public.client_fitness_goals enable row level security;
revoke all on public.client_fitness_goals from public, anon, authenticated;
grant select, insert(goal, experience), update(goal, experience) on public.client_fitness_goals to authenticated;

create policy "Members read their own fitness goals" on public.client_fitness_goals
  for select to authenticated using (user_id = (select auth.uid()));

create policy "Members save their own fitness goals" on public.client_fitness_goals
  for insert to authenticated with check (
    user_id = (select auth.uid()) and goal is not null and experience is not null
  );

create policy "Members update their own fitness goals" on public.client_fitness_goals
  for update to authenticated using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()) and goal is not null and experience is not null);

-- Existing users can opt in from their notification, Profile, or Settings.
insert into public.client_fitness_goals (user_id, first_login_required)
select account.id, false from auth.users account
where account.last_sign_in_at is not null
  and account.email_confirmed_at is not null
  and account.deleted_at is null
  and not coalesce(account.is_anonymous, false)
  and exists (
    select 1 from public.client_programs p
    where lower(btrim(p.client_email)) = lower(btrim(account.email))
      and p.active and p.client_archived is not true
  );

-- GCoach uses the same answers as the member. Verify the relationship on
-- every request before returning or changing any fitness goal.
create function trainer_workspace_private.gcoach_client_fitness_goals(
  p_client_email text, p_goal text, p_experience text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  email_key text := lower(btrim(p_client_email));
  client_id uuid;
  legacy_access boolean := false;
  saving boolean := p_goal is not null or p_experience is not null;
  answers jsonb;
begin
  if auth.uid() is null or email_key is null or length(email_key) not between 3 and 254 then
    raise exception 'This client is unavailable.' using errcode = '42501';
  end if;

  -- This roster predates trainer_workspace_private and is absent on some
  -- clean installations. The view enforces the signed-in coach's assignment.
  if to_regclass('public.training_coach_programs') is not null then
    select exists (
      select 1 from public.training_coach_programs p
      where lower(btrim(p.client_email)) = email_key and p.active
        and p.client_archived is not true and p.membership_type = 'personal_training'
        and p.account_type is distinct from 'beta_tester'
    ) into legacy_access;
  end if;

  begin
    select u.id into strict client_id from auth.users u
    where lower(btrim(u.email)) = email_key
      and u.email_confirmed_at is not null and u.deleted_at is null
      and not coalesce(u.is_anonymous, false);
  exception
    when no_data_found then
      if legacy_access then
        raise exception 'The client needs to verify their GRUNTR account first.' using errcode = 'P0002';
      end if;
      raise exception 'This client is unavailable.' using errcode = '42501';
    when too_many_rows then
      raise exception 'This client is unavailable.' using errcode = '42501';
  end;

  if legacy_access and saving then
    -- Hold the roster relationship and verified account stable through a write.
    perform 1 from public.training_coach_client_assignments a
    where a.coach_user_id = auth.uid() and a.client_email = email_key for share;
    if not found or not exists (
      select 1 from public.training_coach_programs p
      where lower(btrim(p.client_email)) = email_key and p.active
        and p.client_archived is not true and p.membership_type = 'personal_training'
        and p.account_type is distinct from 'beta_tester'
    ) then
      raise exception 'This client is unavailable.' using errcode = '42501';
    end if;
    perform 1 from auth.users u where u.id = client_id
      and lower(btrim(u.email)) = email_key and u.email_confirmed_at is not null
      and u.deleted_at is null and not coalesce(u.is_anonymous, false)
    for share;
    if not found then
      raise exception 'This client is unavailable.' using errcode = '42501';
    end if;
  elsif not legacy_access then
    if saving then
      perform trainer_workspace_private.lock_assigned_client(client_id);
    else
      perform trainer_workspace_private.require_assigned_client(client_id);
    end if;
  end if;

  if saving then
    if p_goal is null or p_experience is null then
      raise exception 'Choose a goal and lifting experience.' using errcode = '22023';
    end if;
    insert into public.client_fitness_goals (user_id, goal, experience, first_login_required)
    values (client_id, p_goal, p_experience, false)
    on conflict (user_id) do update
      set goal = excluded.goal, experience = excluded.experience;
  end if;

  select jsonb_build_object('goal', g.goal, 'experience', g.experience)
    into answers from public.client_fitness_goals g where g.user_id = client_id;
  return coalesce(answers, '{}'::jsonb);
end;
$$;

create function public.gcoach_client_fitness_goals(
  p_client_email text, p_goal text default null, p_experience text default null
)
returns jsonb language sql set search_path = ''
as $$
  select trainer_workspace_private.gcoach_client_fitness_goals(p_client_email, p_goal, p_experience)
$$;

revoke all on function trainer_workspace_private.gcoach_client_fitness_goals(text,text,text),
  public.gcoach_client_fitness_goals(text,text,text) from public, anon, authenticated;
grant execute on function trainer_workspace_private.gcoach_client_fitness_goals(text,text,text),
  public.gcoach_client_fitness_goals(text,text,text) to authenticated;
