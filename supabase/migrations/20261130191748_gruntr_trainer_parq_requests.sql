-- Trainer-requested PAR-Q submissions are independent of GRUNTR's legacy
-- intake, which may send copies to the account owner or external systems.
create table trainer_workspace_private.parq_requests (
  id uuid primary key default gen_random_uuid(),
  -- Retain the client's own completed answers if the trainer deletes their account.
  assignment_id uuid references trainer_workspace_private.assignments(id) on delete set null,
  trainer_id uuid not null,
  client_id uuid not null references auth.users(id) on delete cascade,
  trainer_name text not null check (char_length(trainer_name) between 1 and 100),
  client_name text not null check (char_length(client_name) between 1 and 120),
  sent_at timestamptz not null default clock_timestamp(),
  completed_at timestamptz,
  cancelled_at timestamptz,
  answers jsonb,
  check (trainer_id <> client_id),
  check (num_nonnulls(completed_at, cancelled_at) <= 1),
  check (completed_at is null or completed_at >= sent_at),
  check (cancelled_at is null or cancelled_at >= sent_at),
  check ((completed_at is null and answers is null)
    or (completed_at is not null and answers is not null and jsonb_typeof(answers) = 'object'))
);

create unique index trainer_parq_pending_per_assignment_idx
  on trainer_workspace_private.parq_requests (assignment_id)
  where completed_at is null and cancelled_at is null;
create index trainer_parq_history_idx
  on trainer_workspace_private.parq_requests (assignment_id, sent_at desc, id);
create index trainer_parq_client_history_idx
  on trainer_workspace_private.parq_requests (client_id, sent_at desc, id);

alter table trainer_workspace_private.parq_requests enable row level security;
revoke all on trainer_workspace_private.parq_requests from public, anon, authenticated, service_role;

create function trainer_workspace_private.require_parq_session() returns uuid
language plpgsql stable set search_path = '' as $$
begin
  if auth.jwt()->>'client_id' is not null then
    raise exception 'Open GRUNTR directly to use this questionnaire.' using errcode = '42501';
  end if;
  perform trainer_workspace_private.require_verified_email();
  return auth.uid();
end;
$$;

create function trainer_workspace_private.parq_assignment(p_client_id uuid) returns uuid
language plpgsql stable set search_path = '' as $$
declare
  v_trainer_id uuid := trainer_workspace_private.require_parq_session();
  v_assignment_id uuid;
begin
  perform trainer_workspace_private.require_trainer();
  select a.id into v_assignment_id
  from trainer_workspace_private.assignments a
  where a.trainer_id = v_trainer_id and a.client_id = p_client_id and a.ended_at is null;
  return v_assignment_id;
end;
$$;

create function trainer_workspace_private.parq_request_json(
  p_request trainer_workspace_private.parq_requests, p_include_answers boolean
) returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object(
    'id', p_request.id,
    'state', case
      when p_request.completed_at is not null then 'completed'
      when p_request.cancelled_at is not null then 'cancelled'
      else 'pending'
    end,
    'trainer_name', p_request.trainer_name,
    'client_name', p_request.client_name,
    'sent_at', p_request.sent_at,
    'completed_at', p_request.completed_at
  ) || case when p_include_answers then jsonb_build_object('answers', p_request.answers) else '{}'::jsonb end;
$$;

create function trainer_workspace_private.validate_parq_answers(p_answers jsonb) returns jsonb
language plpgsql immutable set search_path = '' as $$
declare
  v_required constant text[] := array[
    'heart_condition', 'chest_pain_activity', 'chest_pain_rest', 'bone_joint_problem', 'other_activity_reason'
  ];
  v_text_fields constant text[] := array[
    'comfortable_fitness_history', 'fitness_goals', 'goal_timeline', 'why_now', 'goal_plan',
    'daily_nutrition', 'fitness_apps', 'occupation', 'repetitive_movements', 'work_stress',
    'recreational_activities', 'hobbies', 'pain_or_injuries', 'surgeries', 'sleep_schedule',
    'home_equipment', 'availability_times', 'additional_notes'
  ];
  v_days constant text[] := array['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
  v_result jsonb := '{}'::jsonb;
  v_key text;
  v_value jsonb;
  v_text text;
  v_selected_days jsonb;
begin
  if p_answers is null or jsonb_typeof(p_answers) <> 'object' or octet_length(p_answers::text) > 125000
     or not (p_answers ?& v_required) then
    raise exception 'Complete every readiness question.' using errcode = '22023';
  end if;

  for v_key, v_value in select key, value from jsonb_each(p_answers) loop
    if v_key = any (v_required) or v_key = 'ready_for_change' then
      if v_value not in ('"Yes"'::jsonb, '"No"'::jsonb) and
        (v_value <> '"Maybe"'::jsonb or v_key in ('heart_condition', 'chest_pain_activity')) then
        raise exception 'Choose an available questionnaire answer.' using errcode = '22023';
      end if;
    elsif v_key = any (v_text_fields) then
      if jsonb_typeof(v_value) <> 'string' then
        raise exception 'Enter a text answer.' using errcode = '22023';
      end if;
      v_text := btrim(v_value #>> '{}', E' \t\n\r\f\v');
      if char_length(v_text) > 1500 then
        raise exception 'Keep each text answer to 1,500 characters.' using errcode = '22023';
      end if;
      if v_text = '' then continue; end if;
      v_value := to_jsonb(v_text);
    elsif v_key = 'commitment_level' then
      if jsonb_typeof(v_value) <> 'number' or not (v_value = any (array['1', '2', '3', '4', '5']::jsonb[])) then
        raise exception 'Choose a commitment level from 1 to 5.' using errcode = '22023';
      end if;
    elsif v_key = 'availability_days' then
      if jsonb_typeof(v_value) <> 'array' then
        raise exception 'Choose valid training days.' using errcode = '22023';
      end if;
      select jsonb_agg(day.name order by day.position) into v_selected_days
      from unnest(v_days) with ordinality as day(name, position) where v_value ? day.name;
      if coalesce(jsonb_array_length(v_selected_days), 0) <> jsonb_array_length(v_value) then
        raise exception 'Choose each training day at most once.' using errcode = '22023';
      end if;
      if v_selected_days is null then continue; end if;
      v_value := v_selected_days;
    else
      raise exception 'This question is unavailable in the trainer questionnaire.' using errcode = '22023';
    end if;
    v_result := v_result || jsonb_build_object(v_key, v_value);
  end loop;
  return v_result;
end;
$$;

create function trainer_workspace_private.notify_parq_request(p_client_id uuid, p_request_id uuid) returns void
language plpgsql set search_path = '' as $$
declare
  v_title constant text := 'New request from your trainer';
  v_body constant text := 'Open GRUNTR to view your request.';
  v_url text := '/client-parq.html?request=' || p_request_id::text;
  v_key text := 'trainer-parq-request:' || p_request_id::text;
begin
  if to_regclass('public.client_notifications') is null then return; end if;
  if exists (
    select 1 from pg_attribute
    where attrelid = 'public.client_notifications'::regclass and attname = 'web_dedupe_key' and not attisdropped
  ) then
    insert into public.client_notifications (user_id, kind, title, body, web_url, web_dedupe_key)
    values (p_client_id, 'general', v_title, v_body, v_url, v_key)
    on conflict (user_id, web_dedupe_key) where web_dedupe_key is not null do nothing;
  else
    perform private.fwb_queue_notification_for_user(p_client_id, 'client', 'general', v_title, v_body, v_url, v_key);
  end if;
exception when others then
  -- Clients can still open the saved request if notification delivery fails.
  raise warning 'Trainer request notification failed (SQLSTATE %).', sqlstate;
end;
$$;

create function trainer_workspace_private.request_parq(p_client_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_assignment trainer_workspace_private.assignments :=
    trainer_workspace_private.lock_assignment(trainer_workspace_private.parq_assignment(p_client_id));
  v_trainer_name text;
  v_client_name text;
  v_request trainer_workspace_private.parq_requests;
begin
  select t.display_name into strict v_trainer_name
  from trainer_workspace_private.trainers t where t.id = v_assignment.trainer_id;

  select coalesce(nullif(left(btrim(regexp_replace(p.client_name, '[[:cntrl:]]', '', 'g')), 120), ''), 'GRUNTR client')
  into v_client_name
  from public.client_programs p
  where lower(p.client_email) = v_assignment.client_email and p.active and p.client_archived is not true
  order by p.updated_at desc nulls last, p.id limit 1;
  if not found then
    raise exception 'This client connection is unavailable.' using errcode = '42501';
  end if;

  insert into trainer_workspace_private.parq_requests (assignment_id, trainer_id, client_id, trainer_name, client_name)
  values (v_assignment.id, v_assignment.trainer_id, v_assignment.client_id, v_trainer_name, v_client_name)
  on conflict (assignment_id) where completed_at is null and cancelled_at is null do nothing
  returning * into v_request;

  if found then
    perform trainer_workspace_private.notify_parq_request(v_request.client_id, v_request.id);
  else
    select * into v_request from trainer_workspace_private.parq_requests r
    where r.assignment_id = v_assignment.id and r.completed_at is null and r.cancelled_at is null;
    if not found then
      raise exception 'The questionnaire request changed. Please retry.' using errcode = '40001';
    end if;
  end if;

  return trainer_workspace_private.parq_request_json(v_request, false);
end;
$$;

create function trainer_workspace_private.parq_trainer_requests(p_client_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_assignment trainer_workspace_private.assignments :=
    trainer_workspace_private.require_assignment(trainer_workspace_private.parq_assignment(p_client_id));
begin
  return (
    select coalesce(jsonb_agg(trainer_workspace_private.parq_request_json(r, false) order by r.sent_at desc, r.id), '[]'::jsonb)
    from trainer_workspace_private.parq_requests r where r.assignment_id = v_assignment.id
  );
end;
$$;

create function trainer_workspace_private.parq_trainer_detail(p_request_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_actor_id uuid := trainer_workspace_private.require_parq_session();
  v_request trainer_workspace_private.parq_requests;
begin
  select * into v_request from trainer_workspace_private.parq_requests r
  where r.id = p_request_id and r.trainer_id = v_actor_id;
  perform trainer_workspace_private.require_assignment(v_request.assignment_id);
  return trainer_workspace_private.parq_request_json(v_request, true);
end;
$$;

create function trainer_workspace_private.cancel_parq(p_request_id uuid) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  v_actor_id uuid := trainer_workspace_private.require_parq_session();
  v_assignment_id uuid;
begin
  select r.assignment_id into v_assignment_id from trainer_workspace_private.parq_requests r
  where r.id = p_request_id and r.trainer_id = v_actor_id;
  perform trainer_workspace_private.lock_assignment(v_assignment_id);

  update trainer_workspace_private.parq_requests r set cancelled_at = clock_timestamp()
  where r.id = p_request_id and r.completed_at is null and r.cancelled_at is null;
  return found;
end;
$$;

create function trainer_workspace_private.parq_client_requests() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_client_id uuid := trainer_workspace_private.require_parq_session();
  v_assignment_id uuid := (trainer_workspace_private.my_assignment()->>'id')::uuid;
begin
  return (
    select coalesce(jsonb_agg(trainer_workspace_private.parq_request_json(r, false) order by r.sent_at desc, r.id), '[]'::jsonb)
    from trainer_workspace_private.parq_requests r
    where r.client_id = v_client_id and (r.completed_at is not null or r.assignment_id = v_assignment_id)
  );
end;
$$;

create function trainer_workspace_private.parq_client_detail(p_request_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_client_id uuid := trainer_workspace_private.require_parq_session();
  v_request trainer_workspace_private.parq_requests;
begin
  select * into v_request from trainer_workspace_private.parq_requests r
  where r.id = p_request_id and r.client_id = v_client_id;
  if v_request.completed_at is null then
    perform trainer_workspace_private.require_assignment(v_request.assignment_id);
  end if;
  return trainer_workspace_private.parq_request_json(v_request, true);
end;
$$;

create function trainer_workspace_private.submit_parq(p_request_id uuid, p_answers jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_client_id uuid := trainer_workspace_private.require_parq_session();
  v_request trainer_workspace_private.parq_requests;
  v_answers jsonb;
begin
  select * into v_request from trainer_workspace_private.parq_requests r
  where r.id = p_request_id and r.client_id = v_client_id;

  if v_request.completed_at is null then
    -- Lock the connection before the request, in the same order as cancellation.
    perform trainer_workspace_private.lock_assignment(v_request.assignment_id);
    select * into strict v_request from trainer_workspace_private.parq_requests r
    where r.id = p_request_id and r.client_id = v_client_id for update;
  end if;
  if v_request.cancelled_at is not null then
    raise exception 'This questionnaire request was cancelled.' using errcode = '22023';
  end if;

  v_answers := trainer_workspace_private.validate_parq_answers(p_answers);
  if v_request.completed_at is not null then
    if v_request.answers <> v_answers then
      raise exception 'This questionnaire has already been submitted.' using errcode = '23505';
    end if;
  else
    update trainer_workspace_private.parq_requests r
    set answers = v_answers, completed_at = clock_timestamp()
    where r.id = p_request_id returning * into strict v_request;
  end if;
  return trainer_workspace_private.parq_request_json(v_request, true);
end;
$$;

create function public.gruntr_trainer_request_parq(p_client_id uuid) returns jsonb
language sql set search_path = '' as $$
  select trainer_workspace_private.request_parq(p_client_id);
$$;
create function public.gruntr_trainer_parq_requests(p_client_id uuid) returns jsonb
language sql stable set search_path = '' as $$
  select trainer_workspace_private.parq_trainer_requests(p_client_id);
$$;
create function public.gruntr_trainer_parq_request(p_request_id uuid) returns jsonb
language sql stable set search_path = '' as $$
  select trainer_workspace_private.parq_trainer_detail(p_request_id);
$$;
create function public.gruntr_trainer_cancel_parq(p_request_id uuid) returns boolean
language sql set search_path = '' as $$
  select trainer_workspace_private.cancel_parq(p_request_id);
$$;
create function public.gruntr_client_parq_requests() returns jsonb
language sql stable set search_path = '' as $$
  select trainer_workspace_private.parq_client_requests();
$$;
create function public.gruntr_client_parq_request(p_request_id uuid) returns jsonb
language sql stable set search_path = '' as $$
  select trainer_workspace_private.parq_client_detail(p_request_id);
$$;
create function public.gruntr_client_submit_parq(p_request_id uuid, p_answers jsonb) returns jsonb
language sql set search_path = '' as $$
  select trainer_workspace_private.submit_parq(p_request_id, p_answers);
$$;

revoke all on function trainer_workspace_private.require_parq_session(),
  trainer_workspace_private.parq_assignment(uuid),
  trainer_workspace_private.parq_request_json(trainer_workspace_private.parq_requests, boolean),
  trainer_workspace_private.validate_parq_answers(jsonb),
  trainer_workspace_private.notify_parq_request(uuid, uuid),
  trainer_workspace_private.request_parq(uuid),
  trainer_workspace_private.parq_trainer_requests(uuid),
  trainer_workspace_private.parq_trainer_detail(uuid),
  trainer_workspace_private.cancel_parq(uuid),
  trainer_workspace_private.parq_client_requests(),
  trainer_workspace_private.parq_client_detail(uuid),
  trainer_workspace_private.submit_parq(uuid, jsonb),
  public.gruntr_trainer_request_parq(uuid), public.gruntr_trainer_parq_requests(uuid),
  public.gruntr_trainer_parq_request(uuid), public.gruntr_trainer_cancel_parq(uuid),
  public.gruntr_client_parq_requests(), public.gruntr_client_parq_request(uuid),
  public.gruntr_client_submit_parq(uuid, jsonb)
  from public, anon, authenticated, service_role;

grant execute on function trainer_workspace_private.request_parq(uuid),
  trainer_workspace_private.parq_trainer_requests(uuid), trainer_workspace_private.parq_trainer_detail(uuid),
  trainer_workspace_private.cancel_parq(uuid), trainer_workspace_private.parq_client_requests(),
  trainer_workspace_private.parq_client_detail(uuid), trainer_workspace_private.submit_parq(uuid, jsonb),
  public.gruntr_trainer_request_parq(uuid), public.gruntr_trainer_parq_requests(uuid),
  public.gruntr_trainer_parq_request(uuid), public.gruntr_trainer_cancel_parq(uuid),
  public.gruntr_client_parq_requests(), public.gruntr_client_parq_request(uuid),
  public.gruntr_client_submit_parq(uuid, jsonb)
  to authenticated;
