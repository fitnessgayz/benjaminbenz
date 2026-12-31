-- Lets a signed-in member merge gyms they typed twice ("Fitness SF Soma" and "Fitness SF (SOMA)").
-- A gym is only a name on the member's own rows, so merging changes that name. No row is deleted,
-- and one member's merge never touches another member. Undo works for 30 days.
create table fwb_workout_private.gym_merges (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  into_name text not null,
  -- [{"name": old name, "ids": [log ids]}] and [{"name": old name, "days": [dates]}]
  logs jsonb not null default '[]',
  check_ins jsonb not null default '[]',
  training_gym text,
  created_at timestamptz not null default now()
);
create index gym_merges_user_idx on fwb_workout_private.gym_merges (user_id);
alter table fwb_workout_private.gym_merges enable row level security;
revoke all on fwb_workout_private.gym_merges from public, anon, authenticated;

-- The app's own rule for "same gym": spaces and capitals don't count.
create function fwb_workout_private.gym_key(p_name text) returns text
language sql immutable set search_path to ''
as $$ select lower(left(btrim(regexp_replace(coalesce(p_name, ''), '\s+', ' ', 'g')), 80)) $$;
revoke all on function fwb_workout_private.gym_key(text) from public, anon, authenticated;

create function public.gruntr_merge_gyms(p_from text[], p_into text) returns jsonb
language plpgsql security definer set search_path to ''
as $$
declare
  v_user uuid := auth.uid();
  v_email text;
  v_into text := left(btrim(regexp_replace(coalesce(p_into, ''), '\s+', ' ', 'g')), 80);
  v_keys text[];
  v_logs jsonb;
  v_days jsonb;
  v_training text;
  v_id uuid;
  v_workouts integer;
begin
  select lower(btrim(u.email)) into v_email from auth.users u where u.id = v_user;
  if v_user is null or coalesce(v_email, '') = '' then
    raise exception 'Sign in to GRUNTR.' using errcode = '42501';
  end if;
  select array_agg(distinct k) into v_keys
    from (select fwb_workout_private.gym_key(n) k from unnest(p_from) n) x
   where k <> '' and k <> fwb_workout_private.gym_key(v_into);
  if v_into = '' or v_keys is null or cardinality(p_from) > 50 then
    raise exception 'Choose two different gyms.' using errcode = '22023';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('gruntr-gyms:' || v_email, 0));
  delete from fwb_workout_private.gym_merges m where m.created_at < now() - interval '30 days';

  select jsonb_agg(jsonb_build_object('name', x.gym_name, 'ids', x.ids)), coalesce(sum(x.sessions), 0)
    into v_logs, v_workouts
    from (select l.gym_name, jsonb_agg(l.id) ids, count(distinct l.session_id) sessions
            from public.client_workout_logs l
           where lower(l.client_email) = v_email and fwb_workout_private.gym_key(l.gym_name) = any (v_keys)
           group by l.gym_name) x;
  select jsonb_agg(jsonb_build_object('name', x.gym_name, 'days', x.days)) into v_days
    from (select c.gym_name, jsonb_agg(c.entry_date) days from public.client_gym_checkins c
           where c.client_email = v_email and fwb_workout_private.gym_key(c.gym_name) = any (v_keys)
           group by c.gym_name) x;
  select g.training_gym into v_training from public.client_fitness_goals g
   where g.user_id = v_user and fwb_workout_private.gym_key(g.training_gym) = any (v_keys);

  insert into fwb_workout_private.gym_merges (user_id, into_name, logs, check_ins, training_gym)
    values (v_user, v_into, coalesce(v_logs, '[]'), coalesce(v_days, '[]'), v_training)
    returning id into v_id;

  update public.client_workout_logs l set gym_name = v_into
   where lower(l.client_email) = v_email and fwb_workout_private.gym_key(l.gym_name) = any (v_keys);
  update public.client_gym_checkins c set gym_name = v_into
   where c.client_email = v_email and fwb_workout_private.gym_key(c.gym_name) = any (v_keys);
  if v_training is not null then
    update public.client_fitness_goals g set training_gym = v_into where g.user_id = v_user;
  end if;

  return jsonb_build_object('merge_id', v_id, 'workouts', v_workouts);
end $$;

-- Puts back exactly the rows that merge moved, unless the member changed their gym since.
create function public.gruntr_undo_gym_merge(p_merge_id uuid) returns boolean
language plpgsql security definer set search_path to ''
as $$
declare
  v_user uuid := auth.uid();
  v_email text;
  m fwb_workout_private.gym_merges%rowtype;
begin
  select lower(btrim(u.email)) into v_email from auth.users u where u.id = v_user;
  if v_user is null or coalesce(v_email, '') = '' then
    raise exception 'Sign in to GRUNTR.' using errcode = '42501';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('gruntr-gyms:' || v_email, 0));
  delete from fwb_workout_private.gym_merges x
   where x.id = p_merge_id and x.user_id = v_user and x.created_at >= now() - interval '30 days'
   returning * into m;
  if not found then return false; end if;

  update public.client_workout_logs l set gym_name = o.name
    from (select e->>'name' name, i::uuid id from jsonb_array_elements(m.logs) e,
                 jsonb_array_elements_text(e->'ids') i) o
   where l.id = o.id and lower(l.client_email) = v_email and l.gym_name = m.into_name;
  update public.client_gym_checkins c set gym_name = o.name
    from (select e->>'name' name, d::date as day from jsonb_array_elements(m.check_ins) e,
                 jsonb_array_elements_text(e->'days') d) o
   where c.client_email = v_email and c.entry_date = o.day and c.gym_name = m.into_name;
  if m.training_gym is not null then
    update public.client_fitness_goals g set training_gym = m.training_gym
     where g.user_id = v_user and g.training_gym = m.into_name;
  end if;
  return true;
end $$;

revoke all on function public.gruntr_merge_gyms(text[], text), public.gruntr_undo_gym_merge(uuid) from public, anon;
grant execute on function public.gruntr_merge_gyms(text[], text), public.gruntr_undo_gym_merge(uuid) to authenticated;
