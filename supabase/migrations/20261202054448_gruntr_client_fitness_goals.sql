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

-- Add in-app rows directly, bypassing push delivery for this prompt.
do $$
begin
  if exists (select 1 from information_schema.columns where table_schema = 'public'
    and table_name = 'client_notifications' and column_name = 'web_url') then
    insert into public.client_notifications (user_id, kind, title, body, web_url, web_dedupe_key)
    select user_id, 'general', 'Your fitness goals',
      'Update your goals for rep and weight suggestions and build a program in GRUNTR Trainer whenever you’re ready.',
      '/client-dashboard.html?tab=profile&fitness_goals=1', 'fitness-goals:introduction:v1'
    from public.client_fitness_goals where not first_login_required
    on conflict do nothing;
  else
    insert into public.client_notifications (user_id, kind, title, body, action_url, dedupe_key, push_suppressed_at)
    select user_id, 'general', 'Your fitness goals',
      'Update your goals for rep and weight suggestions and build a program in GRUNTR Trainer whenever you’re ready.',
      '/client-dashboard.html?tab=profile&fitness_goals=1', 'fitness-goals:introduction:v1', now()
    from public.client_fitness_goals where not first_login_required
    on conflict do nothing;
  end if;
end
$$;
