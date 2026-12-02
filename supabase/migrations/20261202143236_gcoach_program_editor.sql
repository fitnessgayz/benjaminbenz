-- Edit the assigned workout content without exposing client profile writes.
create function trainer_workspace_private.gcoach_assigned_program(
  p_client_email text, p_expected_revision text, p_title text, p_summary text, p_workouts jsonb, p_new_program_id uuid
)
returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  email_key text := lower(btrim(p_client_email));
  saving boolean := p_expected_revision is not null or p_title is not null
    or p_summary is not null or p_workouts is not null or p_new_program_id is not null;
  linked_client uuid;
  current_program public.client_programs;
  new_program public.client_programs;
  workout jsonb;
  exercise jsonb;
  exercise_code text;
  exercise_codes text[];
  media_key text;
  media_url text;
  title text := btrim(p_title);
  summary text := btrim(coalesce(p_summary, ''));
begin
  perform trainer_workspace_private.require_verified_email();
  if not exists (
    select 1 from trainer_workspace_private.gcoach_session_roster() as roster(email)
    where roster.email = email_key
  ) then
    raise exception 'This client is unavailable.' using errcode = '42501';
  end if;

  if saving then
    if p_expected_revision is null or p_expected_revision !~ '^[0-9a-f]{64}$'
      or title is null or length(title) not between 1 and 120 or title ~ '[[:cntrl:]]'
      or length(summary) > 1500
      or jsonb_typeof(p_workouts) is distinct from 'array' or octet_length(p_workouts::text) > 131072 then
      raise exception 'Enter a valid program title, summary, and workouts.' using errcode = '22023';
    end if;
    if jsonb_array_length(p_workouts) > 30 then
      raise exception 'A program can have up to 30 workouts.' using errcode = '22023';
    end if;

    select a.client_id into linked_client
    from trainer_workspace_private.assignments a
    where a.trainer_id = auth.uid() and a.client_email = email_key and a.ended_at is null;
    if linked_client is not null then
      perform trainer_workspace_private.lock_assigned_client(linked_client);
    elsif to_regclass('public.training_coach_client_assignments') is not null then
      perform 1 from public.training_coach_client_assignments a
      where a.coach_user_id = auth.uid() and a.client_email = email_key for share;
      if not found then raise exception 'This client is unavailable.' using errcode = '42501'; end if;
    else
      raise exception 'This client is unavailable.' using errcode = '42501';
    end if;
  end if;

  select p.* into current_program from public.client_programs p
  where lower(btrim(p.client_email)) = email_key and p.active
    and p.client_archived is not true and p.account_type <> 'beta_tester'
  order by p.updated_at desc nulls last, p.id
  limit 1;
  if not found then raise exception 'This client’s program is unavailable.' using errcode = '42501'; end if;

  if saving then
    select p.* into current_program from public.client_programs p
    where p.id = current_program.id and p.active and p.client_archived is not true and p.account_type <> 'beta_tester'
    for no key update;
    if not found or not exists (
      select 1 from trainer_workspace_private.gcoach_session_roster() as roster(email)
      where roster.email = email_key
    ) then
      raise exception 'This client’s program is unavailable.' using errcode = '42501';
    end if;
    if p_new_program_id = current_program.id
      and (current_program.program_title, current_program.program_summary, current_program.workouts)
        is not distinct from (title, summary, p_workouts) then
      -- A retry after a lost response returns the same already-created program.
      saving := false;
    elsif studio_program_private.revision(current_program) <> p_expected_revision
      or p_new_program_id = current_program.id then
      raise exception 'This program changed. Reload it before saving.' using errcode = '40001';
    end if;
  end if;

  if saving then
    for workout in select value from jsonb_array_elements(p_workouts) loop
      -- Keep unchanged legacy workouts verbatim, including old exercise fields.
      if exists (
        select 1 from jsonb_array_elements(coalesce(current_program.workouts, '[]'::jsonb)) original(value)
        where original.value = workout
      ) then continue; end if;
      if jsonb_typeof(workout) is distinct from 'object'
        or jsonb_typeof(workout->'title') is distinct from 'string'
        or length(btrim(workout->>'title')) not between 1 and 120
        or jsonb_typeof(workout->'exercises') is distinct from 'array' then
        raise exception 'Give every workout a title and an exercise list.' using errcode = '22023';
      end if;
      if jsonb_array_length(workout->'exercises') > 60 then
        raise exception 'Use up to 60 exercises per workout.' using errcode = '22023';
      end if;
      exercise_codes := array[]::text[];
      for exercise in select value from jsonb_array_elements(workout->'exercises') loop
        exercise_code := lower(btrim(exercise->>'code'));
        if jsonb_typeof(exercise) is distinct from 'object'
          or jsonb_typeof(exercise->'name') is distinct from 'string'
          or length(btrim(exercise->>'name')) not between 1 and 160
          or jsonb_typeof(exercise->'code') is distinct from 'string'
          or length(exercise_code) not between 1 and 32
          or exercise_code = any(exercise_codes) then
          raise exception 'Give every exercise a name and a unique code.' using errcode = '22023';
        end if;
        exercise_codes := array_append(exercise_codes, exercise_code);
        foreach media_key in array array['video', 'videoUrl', 'video_url', 'youtube_url'] loop
          media_url := exercise->>media_key;
          if nullif(media_url, '') is not null
            and media_url !~ '^https?://(www\.|m\.)?(youtube\.com|youtube-nocookie\.com|youtu\.be)/'
            and media_url !~ '^https://qukdfjeupjhpthfbaonv\.supabase\.co/storage/v1/object/public/exercise-videos/[a-z0-9/_-]+\.(mp4|mov|m4v|webm)([?].*)?$'
            and not exists (
              select 1 from jsonb_array_elements(coalesce(current_program.workouts, '[]'::jsonb)) w(value)
              cross join lateral jsonb_array_elements(
                case when jsonb_typeof(w.value->'exercises') = 'array' then w.value->'exercises' else '[]'::jsonb end
              ) previous(value)
              where previous.value->>media_key = media_url
            ) then
            raise exception 'Use a YouTube or GRUNTR exercise video link.' using errcode = '22023';
          end if;
        end loop;
      end loop;
    end loop;

    if p_new_program_id is not null then
      -- The client and billing fields come from the server row, never the draft.
      -- Both operations share a transaction and the existing active-program lock.
      new_program := current_program;
      new_program.id := p_new_program_id;
      new_program.program_title := title;
      new_program.program_summary := summary;
      new_program.workouts := p_workouts;
      new_program.client_workout_layout := null;
      new_program.created_at := now();
      new_program.updated_at := now();

      update public.client_programs set active = false where id = current_program.id;
      insert into public.client_programs select (new_program).* returning * into current_program;
    elsif (current_program.program_title, current_program.program_summary, current_program.workouts)
      is distinct from (title, summary, p_workouts) then
      update public.client_programs set program_title = title, program_summary = summary, workouts = p_workouts
      where id = current_program.id returning * into current_program;
    end if;
  end if;

  return jsonb_build_object(
    'id', current_program.id, 'client_email', current_program.client_email, 'client_name', current_program.client_name,
    'active', true, 'program_title', current_program.program_title, 'program_summary', current_program.program_summary,
    'workouts', current_program.workouts, 'revision', studio_program_private.revision(current_program)
  );
end;
$$;

create function public.gcoach_assigned_program(
  p_client_email text, p_expected_revision text default null, p_title text default null,
  p_summary text default null, p_workouts jsonb default null, p_new_program_id uuid default null
)
returns jsonb language sql set search_path = ''
as $$
  select trainer_workspace_private.gcoach_assigned_program(
    p_client_email, p_expected_revision, p_title, p_summary, p_workouts, p_new_program_id
  );
$$;

revoke all on function trainer_workspace_private.gcoach_assigned_program(text,text,text,text,jsonb,uuid),
  public.gcoach_assigned_program(text,text,text,text,jsonb,uuid) from public, anon, authenticated, service_role;
grant execute on function trainer_workspace_private.gcoach_assigned_program(text,text,text,text,jsonb,uuid),
  public.gcoach_assigned_program(text,text,text,text,jsonb,uuid) to authenticated;
