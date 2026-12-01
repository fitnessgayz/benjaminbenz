-- Conversations and notes belong to a specific accepted assignment. No direct
-- writes or reads are granted, and a new assignment starts a separate thread.
create table trainer_workspace_private.connection_messages (
  id bigint generated always as identity primary key,
  assignment_id uuid not null references trainer_workspace_private.assignments(id) on delete cascade,
  sender_role text not null check (sender_role in ('trainer', 'client')),
  request_id uuid not null,
  body text not null check (char_length(body) between 1 and 4000),
  created_at timestamptz not null default clock_timestamp(),
  unique (assignment_id, sender_role, request_id)
);

create index trainer_connection_messages_history_idx
  on trainer_workspace_private.connection_messages(assignment_id, id desc);

create table trainer_workspace_private.connection_message_cursors (
  assignment_id uuid not null references trainer_workspace_private.assignments(id) on delete cascade,
  viewer_role text not null check (viewer_role in ('trainer', 'client')),
  through_id bigint not null,
  primary key (assignment_id, viewer_role)
);

create table trainer_workspace_private.connection_notes (
  assignment_id uuid primary key references trainer_workspace_private.assignments(id) on delete cascade,
  body text not null check (char_length(body) between 1 and 10000),
  updated_at timestamptz not null default clock_timestamp()
);

alter table trainer_workspace_private.connection_messages enable row level security;
alter table trainer_workspace_private.connection_message_cursors enable row level security;
alter table trainer_workspace_private.connection_notes enable row level security;

revoke all on trainer_workspace_private.connection_messages,
  trainer_workspace_private.connection_message_cursors, trainer_workspace_private.connection_notes
  from public, anon, authenticated;
revoke all on sequence trainer_workspace_private.connection_messages_id_seq from public, anon, authenticated;

create function trainer_workspace_private.connection_message_json(
  p_message trainer_workspace_private.connection_messages
) returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object(
    'id', p_message.id::text, 'sender_role', p_message.sender_role,
    'body', p_message.body, 'created_at', p_message.created_at
  );
$$;

create function trainer_workspace_private.connection_message_history(
  p_assignment_id uuid, p_before_id bigint
) returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform trainer_workspace_private.require_assignment(p_assignment_id);
  return (
    select coalesce(jsonb_agg(trainer_workspace_private.connection_message_json(m) order by m.id desc), '[]'::jsonb)
    from (
      select * from trainer_workspace_private.connection_messages
      where assignment_id = p_assignment_id and (p_before_id is null or id < p_before_id)
      order by id desc limit 50
    ) m
  );
end;
$$;

create function trainer_workspace_private.send_connection_message(
  p_assignment_id uuid, p_request_id uuid, p_body text
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_assignment trainer_workspace_private.assignments;
  v_message trainer_workspace_private.connection_messages;
  v_role text;
  v_body text := btrim(p_body, E' \t\n\r\f\v');
begin
  v_assignment := trainer_workspace_private.lock_assignment(p_assignment_id);
  v_role := case when v_assignment.trainer_id = (select auth.uid()) then 'trainer' else 'client' end;
  if p_request_id is null or v_body is null or char_length(v_body) not between 1 and 4000
    or v_body !~ '[^[:space:]]' then
    raise exception 'Enter a message with 1–4,000 characters.' using errcode = '22023';
  end if;

  insert into trainer_workspace_private.connection_messages(assignment_id, sender_role, request_id, body)
  values (p_assignment_id, v_role, p_request_id, v_body)
  on conflict (assignment_id, sender_role, request_id) do nothing
  returning * into v_message;
  if not found then
    select * into strict v_message from trainer_workspace_private.connection_messages m
    where m.assignment_id = p_assignment_id and m.sender_role = v_role and m.request_id = p_request_id;
    if v_message.body <> v_body then
      raise exception 'This message has already been sent.' using errcode = '23505';
    end if;
  end if;

  return trainer_workspace_private.connection_message_json(v_message);
end;
$$;

create function trainer_workspace_private.mark_connection_messages_read(
  p_assignment_id uuid, p_through_id bigint
) returns boolean language plpgsql security definer set search_path = '' as $$
declare
  v_assignment trainer_workspace_private.assignments;
  v_role text;
begin
  v_assignment := trainer_workspace_private.lock_assignment(p_assignment_id);
  v_role := case when v_assignment.trainer_id = (select auth.uid()) then 'trainer' else 'client' end;
  if not exists (
    select 1 from trainer_workspace_private.connection_messages
    where assignment_id = p_assignment_id and id = p_through_id
  ) then return false; end if;
  insert into trainer_workspace_private.connection_message_cursors as c(assignment_id, viewer_role, through_id)
  values (p_assignment_id, v_role, p_through_id)
  on conflict (assignment_id, viewer_role) do update set through_id = greatest(c.through_id, excluded.through_id);
  return true;
end;
$$;

create function trainer_workspace_private.connection_message_inbox()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_trainer trainer_workspace_private.trainers;
begin
  v_trainer := trainer_workspace_private.require_trainer();
  return (
    select coalesce(jsonb_agg(jsonb_build_object(
      'assignment_id', a.id, 'unread_count', summary.unread_count, 'latest_at', summary.latest_at
    ) order by summary.latest_at desc nulls last, a.id), '[]'::jsonb)
    from trainer_workspace_private.assignments a
    left join trainer_workspace_private.connection_message_cursors c
      on c.assignment_id = a.id and c.viewer_role = 'trainer'
    cross join lateral (
      select max(m.created_at) as latest_at,
        count(*) filter (where m.sender_role = 'client' and m.id > coalesce(c.through_id, 0)) as unread_count
      from trainer_workspace_private.connection_messages m where m.assignment_id = a.id
    ) summary
    where a.trainer_id = v_trainer.id and a.ended_at is null
      and a.client_email = trainer_workspace_private.verified_email(a.client_id)
      and exists (
        select 1 from public.client_programs p
        where lower(p.client_email) = a.client_email and p.active and p.client_archived is not true
      )
  );
end;
$$;

create function trainer_workspace_private.get_connection_note(p_assignment_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_assignment trainer_workspace_private.assignments;
begin
  v_assignment := trainer_workspace_private.require_assignment(p_assignment_id);
  if v_assignment.trainer_id <> (select auth.uid()) then
    raise exception 'This private note is unavailable.' using errcode = '42501';
  end if;
  return (
    select jsonb_build_object('body', body, 'updated_at', updated_at)
    from trainer_workspace_private.connection_notes where assignment_id = p_assignment_id
  );
end;
$$;

create function trainer_workspace_private.save_connection_note(p_assignment_id uuid, p_body text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_assignment trainer_workspace_private.assignments;
  v_note trainer_workspace_private.connection_notes;
  v_body text := btrim(coalesce(p_body, ''), E' \t\n\r\f\v');
begin
  v_assignment := trainer_workspace_private.lock_assignment(p_assignment_id);
  if v_assignment.trainer_id <> (select auth.uid()) then
    raise exception 'This private note is unavailable.' using errcode = '42501';
  end if;
  if char_length(v_body) > 10000 then
    raise exception 'Private notes can contain up to 10,000 characters.' using errcode = '22023';
  end if;
  if v_body = '' then
    delete from trainer_workspace_private.connection_notes where assignment_id = p_assignment_id;
    return jsonb_build_object('body', '', 'updated_at', null);
  end if;
  insert into trainer_workspace_private.connection_notes(assignment_id, body)
  values (p_assignment_id, v_body)
  on conflict (assignment_id) do update set body = excluded.body, updated_at = clock_timestamp()
  returning * into v_note;
  return jsonb_build_object('body', v_note.body, 'updated_at', v_note.updated_at);
end;
$$;

-- The Data API exposes only invoker wrappers. Private functions check the
-- authenticated actor and the current assignment before touching any records.
create function public.gruntr_trainer_messages(p_assignment_id uuid, p_before_id bigint default null)
returns jsonb language sql stable set search_path = '' as $$
  select trainer_workspace_private.connection_message_history(p_assignment_id, p_before_id);
$$;
create function public.gruntr_trainer_send_message(p_assignment_id uuid, p_request_id uuid, p_body text)
returns jsonb language sql set search_path = '' as $$
  select trainer_workspace_private.send_connection_message(p_assignment_id, p_request_id, p_body);
$$;
create function public.gruntr_trainer_mark_messages_read(p_assignment_id uuid, p_through_id bigint)
returns boolean language sql set search_path = '' as $$
  select trainer_workspace_private.mark_connection_messages_read(p_assignment_id, p_through_id);
$$;
create function public.gruntr_trainer_inbox()
returns jsonb language sql stable set search_path = '' as $$
  select trainer_workspace_private.connection_message_inbox();
$$;
create function public.gruntr_trainer_get_note(p_assignment_id uuid)
returns jsonb language sql stable set search_path = '' as $$
  select trainer_workspace_private.get_connection_note(p_assignment_id);
$$;
create function public.gruntr_trainer_save_note(p_assignment_id uuid, p_body text)
returns jsonb language sql set search_path = '' as $$
  select trainer_workspace_private.save_connection_note(p_assignment_id, p_body);
$$;

revoke all on function trainer_workspace_private.connection_message_json(trainer_workspace_private.connection_messages),
  trainer_workspace_private.connection_message_history(uuid, bigint),
  trainer_workspace_private.send_connection_message(uuid, uuid, text),
  trainer_workspace_private.mark_connection_messages_read(uuid, bigint),
  trainer_workspace_private.connection_message_inbox(),
  trainer_workspace_private.get_connection_note(uuid), trainer_workspace_private.save_connection_note(uuid, text),
  public.gruntr_trainer_messages(uuid, bigint), public.gruntr_trainer_send_message(uuid, uuid, text),
  public.gruntr_trainer_mark_messages_read(uuid, bigint), public.gruntr_trainer_inbox(),
  public.gruntr_trainer_get_note(uuid), public.gruntr_trainer_save_note(uuid, text)
  from public, anon, authenticated;
grant execute on function trainer_workspace_private.connection_message_history(uuid, bigint),
  trainer_workspace_private.send_connection_message(uuid, uuid, text),
  trainer_workspace_private.mark_connection_messages_read(uuid, bigint),
  trainer_workspace_private.connection_message_inbox(),
  trainer_workspace_private.get_connection_note(uuid), trainer_workspace_private.save_connection_note(uuid, text),
  public.gruntr_trainer_messages(uuid, bigint), public.gruntr_trainer_send_message(uuid, uuid, text),
  public.gruntr_trainer_mark_messages_read(uuid, bigint), public.gruntr_trainer_inbox(),
  public.gruntr_trainer_get_note(uuid), public.gruntr_trainer_save_note(uuid, text)
  to authenticated;
