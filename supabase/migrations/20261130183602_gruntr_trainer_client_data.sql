-- Keep delegated access out of the owner workspace and its general table policies.
-- Every entry point verifies the current assignment before touching client data.

create table trainer_workspace_private.workout_receipts (
  client_id uuid not null references auth.users(id) on delete cascade,
  session_id uuid not null,
  trainer_id uuid references auth.users(id) on delete set null,
  trainer_name text not null,
  fingerprint text not null,
  result jsonb not null,
  primary key (client_id, session_id)
);

create index trainer_workout_receipts_trainer_idx
  on trainer_workspace_private.workout_receipts (trainer_id)
  where trainer_id is not null;

alter table trainer_workspace_private.workout_receipts enable row level security;
revoke all on trainer_workspace_private.workout_receipts
  from public, anon, authenticated, service_role;

create function trainer_workspace_private.program_view(p_program public.client_programs)
returns jsonb language sql stable set search_path = '' as $$
  select studio_program_private.snapshot(p_program)
    || jsonb_build_object('revision', studio_program_private.revision(p_program));
$$;

create function trainer_workspace_private.client_detail(p_client_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  email_key text := trainer_workspace_private.require_assigned_client(p_client_id);
  assignment_start timestamptz;
  program public.client_programs;
  recent_workouts jsonb;
  progress jsonb;
  check_ins jsonb;
begin
  select a.assigned_at into strict assignment_start
  from trainer_workspace_private.assignments a
  where a.client_id = p_client_id and a.trainer_id = (select auth.uid()) and a.ended_at is null;

  select p.* into program
  from public.client_programs p
  where lower(btrim(p.client_email)) = email_key and p.active and p.client_archived is not true
  order by p.updated_at desc nulls last, p.id
  limit 1;
  if not found then
    raise exception 'This client is unavailable.' using errcode = '42501';
  end if;

  -- Older workout sets may predate the UUID columns. Group those only
  -- within the same client, workout title, and calendar date.
  with completed as (
    select l.id, l.entry_date, l.workout_title, l.completed_at, l.exercise_code,
      l.exercise_name, l.exercise_order, l.set_number, l.weight_used, l.reps,
      coalesce(l.session_id, l.workout_session_id) as session_key
    from public.client_workout_logs l
    where lower(btrim(l.client_email)) = email_key and l.completed_at is not null
  ), latest as (
    select l.session_key, l.entry_date, l.workout_title, max(l.completed_at) as completed_at
    from completed l
    group by l.session_key, l.entry_date, l.workout_title
    order by max(l.completed_at) desc, l.entry_date desc, l.workout_title, l.session_key
    limit 30
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'session_id', w.session_key, 'date', w.entry_date, 'title', w.workout_title,
    'logged_by', receipt.trainer_name,
    'sets', (select jsonb_agg(jsonb_build_object(
      'exercise', l.exercise_name, 'weight', l.weight_used, 'reps', l.reps,
      'set_number', l.set_number
    ) order by l.exercise_order nulls last, l.exercise_code, l.set_number, l.id)
      from completed l
      where l.session_key is not distinct from w.session_key
        and l.entry_date = w.entry_date and l.workout_title = w.workout_title)
  ) order by w.completed_at desc, w.entry_date desc, w.workout_title, w.session_key), '[]'::jsonb)
  into recent_workouts
  from latest w
  left join trainer_workspace_private.workout_receipts receipt
    on receipt.client_id = p_client_id and receipt.session_id = w.session_key;

  select coalesce(jsonb_agg(jsonb_build_object(
    'date', p.entry_date, 'bodyweight', p.bodyweight, 'bodyfat', p.bodyfat
  ) order by p.entry_date desc, p.id), '[]'::jsonb) into progress
  from (
    select p.id, p.entry_date, p.bodyweight, p.bodyfat from public.client_progress p
    where lower(btrim(p.client_email)) = email_key and (p.bodyweight is not null or p.bodyfat is not null)
    order by p.entry_date desc, p.id
    limit 30
  ) p;

  -- A client may have originally directed older check-ins to a different coach.
  select coalesce(jsonb_agg(jsonb_build_object(
    'date', c.occurred_on, 'energy', c.energy, 'sleep_hours', c.sleep_hours,
    'stress', c.stress, 'soreness', c.soreness, 'win', c.win, 'challenge', c.challenge, 'note', c.note
  ) order by c.occurred_on desc, c.created_at desc, c.id), '[]'::jsonb) into check_ins
  from (
    select c.id, c.occurred_on, c.created_at, c.energy, c.sleep_hours, c.stress,
      c.soreness, c.win, c.challenge, c.note
    from public.client_check_ins c
    where lower(btrim(c.client_email)) = email_key and c.created_at >= assignment_start
    order by c.occurred_on desc, c.created_at desc, c.id
    limit 30
  ) c;

  return jsonb_build_object(
    'profile', jsonb_build_object('id', p_client_id,
      'display_name', coalesce(nullif(btrim(program.client_name), ''), 'Client'),
      'fitness_goal', program.fitness_goal),
    'program', trainer_workspace_private.program_view(program),
    'workouts', recent_workouts, 'progress', progress, 'check_ins', check_ins);
end;
$$;

create function trainer_workspace_private.recent_activity()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  account trainer_workspace_private.trainers := trainer_workspace_private.require_trainer();
begin
  return (
    with assigned as (
      select a.client_id, a.client_email, a.assigned_at,
        coalesce(nullif(btrim(p.client_name), ''), 'Client') as display_name
      from trainer_workspace_private.assignments a
      join lateral (
        select p.client_name from public.client_programs p
        where lower(btrim(p.client_email)) = a.client_email
          and p.active and p.client_archived is not true
        order by p.updated_at desc nulls last, p.id
        limit 1
      ) p on true
      where a.trainer_id = account.id and a.ended_at is null
        and trainer_workspace_private.verified_email(a.client_id) = a.client_email
    ), events as (
      select a.client_id, a.display_name, 'workout' as kind,
        w.workout_title as title, w.entry_date as item_date, w.logged_at,
        coalesce(w.session_key::text, w.workout_title) as item_key, r.trainer_name as logged_by
      from assigned a
      join lateral (
        select coalesce(l.session_id, l.workout_session_id) as session_key,
          l.workout_title, l.entry_date, max(l.completed_at) as logged_at
        from public.client_workout_logs l
        where lower(btrim(l.client_email)) = a.client_email
          and l.completed_at >= now() - interval '30 days'
        group by coalesce(l.session_id, l.workout_session_id), l.workout_title, l.entry_date
        order by max(l.completed_at) desc, l.entry_date desc, l.workout_title
        limit 20
      ) w on true
      left join trainer_workspace_private.workout_receipts r
        on r.client_id = a.client_id and r.session_id = w.session_key
      union all
      select a.client_id, a.display_name, 'check_in', 'Check-in', c.occurred_on, c.created_at, c.id::text, null
      from assigned a
      join lateral (
        select c.id, c.occurred_on, c.created_at from public.client_check_ins c
        where lower(btrim(c.client_email)) = a.client_email
          and c.created_at >= greatest(a.assigned_at, now() - interval '30 days')
        order by c.created_at desc, c.id
        limit 20
      ) c on true
    )
    select coalesce(jsonb_agg(jsonb_build_object(
      'client_id', e.client_id, 'display_name', e.display_name, 'kind', e.kind,
      'title', e.title, 'date', e.item_date, 'logged_by', e.logged_by
    ) order by e.logged_at desc, e.client_id, e.kind, e.item_key), '[]'::jsonb)
    from (select * from events order by logged_at desc, client_id, kind, item_key limit 20) e
  );
end;
$$;

create function trainer_workspace_private.normalize_program_workouts(p_workouts jsonb, p_existing jsonb)
returns jsonb language plpgsql volatile set search_path = '' as $$
declare
  result jsonb := '[]'::jsonb;
  workout jsonb;
  exercise jsonb;
  exercises jsonb;
  index_in_workout integer;
  planned_sets numeric;
  reps_value text;
  reps_bounds text[];
  reps_low integer;
  reps_high integer;
begin
  if jsonb_typeof(p_workouts) is distinct from 'array'
    or octet_length(p_workouts::text) > 131072 then
    raise exception 'Provide a list of workouts under 128 KB.' using errcode = '22023';
  end if;
  if jsonb_array_length(p_workouts) > 30 then
    raise exception 'A program can have up to 30 workouts.' using errcode = '22023';
  end if;

  for workout in select value from jsonb_array_elements(p_workouts) loop
    -- Preserve older circuit, superset, and custom exercise fields exactly.
    if jsonb_typeof(p_existing) = 'array' and exists (
      select 1 from jsonb_array_elements(p_existing) as original(value)
      where original.value = workout
    ) then
      if exists (select 1 from jsonb_array_elements(result) as saved(value) where saved.value = workout) then
        raise exception 'An existing workout can only be included once.' using errcode = '22023';
      end if;
      result := result || jsonb_build_array(workout);
      continue;
    end if;

    if jsonb_typeof(workout) is distinct from 'object'
      or jsonb_typeof(workout->'title') is distinct from 'string'
      or char_length(btrim(workout->>'title')) not between 1 and 100
      or (workout->>'title') ~ '[[:cntrl:]]'
      or jsonb_typeof(workout->'exercises') is distinct from 'array' then
      raise exception 'Give each workout a title and exercises.' using errcode = '22023';
    end if;
    if workout - array['title','exercises'] <> '{}'::jsonb
      or jsonb_array_length(workout->'exercises') not between 1 and 26 then
      raise exception 'A new workout can have 1–26 exercises.' using errcode = '22023';
    end if;

    exercises := '[]'::jsonb;
    index_in_workout := 0;
    for exercise in select value from jsonb_array_elements(workout->'exercises') loop
      if jsonb_typeof(exercise) is distinct from 'object'
        or jsonb_typeof(exercise->'name') is distinct from 'string'
        or char_length(btrim(exercise->>'name')) not between 1 and 120
        or (exercise->>'name') ~ '[[:cntrl:]]'
        or jsonb_typeof(exercise->'sets') is distinct from 'number' then
        raise exception 'Each exercise needs a name, set count, and reps.' using errcode = '22023';
      end if;
      if exercise - array['name','sets','reps'] <> '{}'::jsonb then
        raise exception 'Unsupported fields in a new exercise.' using errcode = '22023';
      end if;

      planned_sets := (exercise->>'sets')::numeric;
      if jsonb_typeof(exercise->'reps') = 'object' then
        if (exercise->'reps') - array['min','max'] <> '{}'::jsonb
          or jsonb_typeof(exercise->'reps'->'min') is distinct from 'number'
          or jsonb_typeof(exercise->'reps'->'max') is distinct from 'number' then
          raise exception 'A rep range needs a minimum and maximum.' using errcode = '22023';
        end if;
        reps_value := (exercise->'reps'->>'min') || '-' || (exercise->'reps'->>'max');
      elsif jsonb_typeof(exercise->'reps') in ('string','number') then
        reps_value := btrim(exercise->>'reps');
      else
        raise exception 'Enter a rep count or a range such as 8–12.' using errcode = '22023';
      end if;

      reps_bounds := regexp_match(reps_value, '^([1-9][0-9]{0,2})([[:space:]]*[-–][[:space:]]*([1-9][0-9]{0,2}))?$');
      if reps_bounds is null or planned_sets <> trunc(planned_sets) or planned_sets not between 1 and 20 then
        raise exception 'Use 1–20 sets and a whole-number rep count or range.' using errcode = '22023';
      end if;
      reps_low := reps_bounds[1]::integer;
      reps_high := coalesce(reps_bounds[3]::integer, reps_low);
      if reps_low > reps_high or reps_high > 200 then
        raise exception 'Reps must be between 1 and 200.' using errcode = '22023';
      end if;

      exercises := exercises || jsonb_build_array(jsonb_build_object(
        'code', chr(65 + index_in_workout) || '1',
        'name', btrim(exercise->>'name'),
        'prescription', planned_sets::integer::text || ' × ' ||
          case when reps_low = reps_high then reps_low::text else reps_low || '–' || reps_high end,
        'rest', '', 'instructions', '[]'::jsonb
      ));
      index_in_workout := index_in_workout + 1;
    end loop;

    result := result || jsonb_build_array(jsonb_build_object(
      'id', gen_random_uuid(), 'title', btrim(workout->>'title'), 'focus', '',
      'format', 'single', 'exercises', exercises
    ));
  end loop;
  return result;
end;
$$;

create function trainer_workspace_private.save_client_program(
  p_client_id uuid, p_revision text, p_title text, p_summary text, p_workouts jsonb
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  email_key text := trainer_workspace_private.lock_assigned_client(p_client_id);
  program public.client_programs;
  next_title text := btrim(p_title);
  next_summary text := btrim(coalesce(p_summary, ''));
  next_workouts jsonb;
begin
  if p_revision is null or p_revision !~ '^[a-f0-9]{64}$'
    or next_title is null or char_length(next_title) not between 1 and 120
    or next_title ~ '[[:cntrl:]]' or char_length(next_summary) > 1500 then
    raise exception 'Enter a valid program title and summary.' using errcode = '22023';
  end if;

  select p.* into program
  from public.client_programs p
  where lower(btrim(p.client_email)) = email_key and p.active and p.client_archived is not true
  order by p.updated_at desc nulls last, p.id
  limit 1 for update;
  if not found then
    raise exception 'This client is unavailable.' using errcode = '42501';
  end if;
  if studio_program_private.revision(program) <> p_revision then
    raise exception 'This program changed. Reload it before saving.' using errcode = '40001';
  end if;

  next_workouts := case when p_workouts is null or p_workouts = program.workouts then program.workouts
    else trainer_workspace_private.normalize_program_workouts(p_workouts, program.workouts) end;
  if (program.program_title, program.program_summary, program.workouts)
    is distinct from (next_title, next_summary, next_workouts) then
    update public.client_programs set program_title = next_title, program_summary = next_summary,
      workouts = next_workouts
    where id = program.id returning * into program;
  end if;
  return trainer_workspace_private.program_view(program);
end;
$$;

create function trainer_workspace_private.save_client_workout(
  p_client_id uuid, p_session_id uuid, p_title text, p_date date, p_sets jsonb
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  email_key text := trainer_workspace_private.lock_assigned_client(p_client_id);
  account trainer_workspace_private.trainers := trainer_workspace_private.require_trainer();
  receipt trainer_workspace_private.workout_receipts;
  title text := btrim(p_title);
  base_title text := title;
  title_suffix integer := 1;
  set_data jsonb;
  load_lb numeric;
  rep_count numeric;
  fingerprint_key text;
  saved jsonb;
begin
  -- The trainer's local date can be one calendar day ahead of UTC.
  if p_session_id is null or p_date is null or p_date < date '1900-01-01' or p_date > current_date + 1
    or title is null or char_length(title) not between 1 and 120 or title ~ '[[:cntrl:]]'
    or jsonb_typeof(p_sets) is distinct from 'array' or octet_length(p_sets::text) > 32768 then
    raise exception 'Include a valid workout date, title, and sets.' using errcode = '22023';
  end if;
  if jsonb_array_length(p_sets) not between 1 and 200 then
    raise exception 'A workout can have 1–200 sets.' using errcode = '22023';
  end if;
  for set_data in select value from jsonb_array_elements(p_sets) loop
    if jsonb_typeof(set_data) is distinct from 'object'
      or jsonb_typeof(set_data->'exercise') is distinct from 'string'
      or char_length(btrim(set_data->>'exercise')) not between 1 and 120
      or (set_data->>'exercise') ~ '[[:cntrl:]]'
      or jsonb_typeof(set_data->'weight') is distinct from 'number'
      or jsonb_typeof(set_data->'reps') is distinct from 'number' then
      raise exception 'Each set needs an exercise, weight, and rep count.' using errcode = '22023';
    end if;
    load_lb := (set_data->>'weight')::numeric;
    rep_count := (set_data->>'reps')::numeric;
    if set_data - array['exercise','weight','reps'] <> '{}'::jsonb
      or load_lb not between 0 and 2500 or scale(trim_scale(load_lb)) > 3
      or rep_count <> trunc(rep_count) or rep_count not between 1 and 999 then
      raise exception 'Use a whole rep count from 1–999 and weight from 0–2,500 lb.' using errcode = '22023';
    end if;
  end loop;

  -- Serialize saves for this client against each other. The canonical uniqueness
  -- constraint still protects against a concurrent write from another app.
  perform 1 from public.client_programs p
  where lower(btrim(p.client_email)) = email_key and p.active and p.client_archived is not true
  order by p.updated_at desc nulls last, p.id limit 1 for update;
  if not found then
    raise exception 'This client is unavailable.' using errcode = '42501';
  end if;

  fingerprint_key := encode(sha256(convert_to(jsonb_build_array(title, p_date, p_sets)::text, 'UTF8')), 'hex');
  select r.* into receipt from trainer_workspace_private.workout_receipts r
  where r.client_id = p_client_id and r.session_id = p_session_id;
  if found then
    if receipt.trainer_id is distinct from account.id or receipt.fingerprint <> fingerprint_key then
      raise exception 'This workout id has already been used.' using errcode = '23505';
    end if;
    return receipt.result;
  end if;
  if exists (
    select 1 from public.client_workout_logs l
    where lower(btrim(l.client_email)) = email_key and p_session_id in (l.session_id, l.workout_session_id)
  ) then
    raise exception 'This workout id has already been used.' using errcode = '23505';
  end if;

  while exists (
    select 1 from public.client_workout_logs l
    where lower(btrim(l.client_email)) = email_key and l.entry_date = p_date
      and lower(l.workout_title) = lower(title)
  ) loop
    title_suffix := title_suffix + 1;
    title := left(base_title, 110) || ' (' || title_suffix || ')';
  end loop;

  with ordered as (
    select btrim(x.value->>'exercise') as exercise_name,
      (x.value->>'weight')::numeric as weight_lb, (x.value->>'reps')::numeric::integer as reps,
      min(x.ordinality) over (partition by lower(btrim(x.value->>'exercise'))) as first_position,
      row_number() over (partition by lower(btrim(x.value->>'exercise')) order by x.ordinality) as set_number
    from jsonb_array_elements(p_sets) with ordinality x(value, ordinality)
  ), grouped as (
    select *, dense_rank() over (order by first_position)::integer as exercise_number from ordered
  )
  insert into public.client_workout_logs (
    client_email, session_id, workout_session_id, set_id, entry_date, workout_title, exercise_code,
    exercise_name, exercise_order, set_number, weight_used, reps,
    set_type, source, source_version, client_updated_at, completed_at, gruntr_load_unit
  )
  select email_key, p_session_id, p_session_id, gen_random_uuid(), p_date, title, 'E' || s.exercise_number,
    s.exercise_name, s.exercise_number - 1, s.set_number, s.weight_lb, s.reps,
    'working', 'website', 1, now(), now(), 'lb'
  from grouped s order by s.exercise_number, s.set_number;

  saved := jsonb_build_object(
    'session_id', p_session_id, 'title', title, 'date', p_date, 'set_count', jsonb_array_length(p_sets));
  insert into trainer_workspace_private.workout_receipts (
    client_id, session_id, trainer_id, trainer_name, fingerprint, result
  ) values (p_client_id, p_session_id, account.id, account.display_name, fingerprint_key, saved);
  return saved;
end;
$$;

create function public.trainer_get_client(p_client_id uuid)
returns jsonb language sql stable security invoker set search_path = '' as $$
  select trainer_workspace_private.client_detail(p_client_id);
$$;

create function public.trainer_recent_activity()
returns jsonb language sql stable security invoker set search_path = '' as $$
  select trainer_workspace_private.recent_activity();
$$;

create function public.trainer_save_program(
  p_client_id uuid, p_revision text, p_title text, p_summary text, p_workouts jsonb
)
returns jsonb language sql security invoker set search_path = '' as $$
  select trainer_workspace_private.save_client_program(p_client_id, p_revision, p_title, p_summary, p_workouts);
$$;

create function public.trainer_log_workout(
  p_client_id uuid, p_session_id uuid, p_title text, p_date date, p_sets jsonb
)
returns jsonb language sql security invoker set search_path = '' as $$
  select trainer_workspace_private.save_client_workout(p_client_id, p_session_id, p_title, p_date, p_sets);
$$;

revoke all on function
  trainer_workspace_private.program_view(public.client_programs),
  trainer_workspace_private.normalize_program_workouts(jsonb, jsonb),
  trainer_workspace_private.client_detail(uuid),
  trainer_workspace_private.recent_activity(),
  trainer_workspace_private.save_client_program(uuid, text, text, text, jsonb),
  trainer_workspace_private.save_client_workout(uuid, uuid, text, date, jsonb),
  public.trainer_get_client(uuid),
  public.trainer_recent_activity(),
  public.trainer_save_program(uuid, text, text, text, jsonb),
  public.trainer_log_workout(uuid, uuid, text, date, jsonb)
from public, anon, authenticated, service_role;

grant execute on function
  trainer_workspace_private.client_detail(uuid),
  trainer_workspace_private.recent_activity(),
  trainer_workspace_private.save_client_program(uuid, text, text, text, jsonb),
  trainer_workspace_private.save_client_workout(uuid, uuid, text, date, jsonb),
  public.trainer_get_client(uuid),
  public.trainer_recent_activity(),
  public.trainer_save_program(uuid, text, text, text, jsonb),
  public.trainer_log_workout(uuid, uuid, text, date, jsonb)
to authenticated;
