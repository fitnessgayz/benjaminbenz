-- Squad DMs are scoped to the current accepted connection and use GRUNTR's
-- shared block list. Removed connections no longer resolve to a DM thread.
-- The coach inbox uses separate tables and privileges.
create table community_private.squad_messages (
  id bigint generated always as identity primary key,
  connection_id uuid references public.client_community_connections(id) on delete set null,
  sender_user_id uuid not null references auth.users(id) on delete cascade,
  body text not null check (char_length(body) between 1 and 4000 and body ~ '[^[:space:]]'),
  request_id uuid not null,
  created_at timestamptz not null default clock_timestamp(),
  unique (sender_user_id, request_id)
);
create index squad_messages_connection_latest on community_private.squad_messages (connection_id, id desc);
alter table community_private.squad_messages enable row level security;
revoke all on community_private.squad_messages, community_private.squad_messages_id_seq from public, anon, authenticated;

create function community_private.squad_message_inbox()
returns table (connection_id uuid, display_name text, last_message_body text, last_message_at timestamptz)
language sql stable security definer set search_path = ''
as $$
  select c.id, profile.display_name, latest.body, latest.created_at
  from messaging_private.actor() actor
  join public.client_community_connections c
    on actor.user_id in (c.user_a, c.user_b) and c.status = 'accepted'
  join public.client_community_profiles profile
    on profile.user_id = case when actor.user_id = c.user_a then c.user_b else c.user_a end
  left join lateral (
    select m.body, m.created_at from community_private.squad_messages m
    where m.connection_id = c.id order by m.id desc limit 1
  ) latest on true
  where not community_private.actors_are_blocked(c.user_a, c.user_b)
  order by latest.created_at desc nulls last, profile.display_name, c.id;
$$;

create function community_private.squad_message_history(p_connection_id uuid, p_before_id bigint default null)
returns table (id bigint, sender_user_id uuid, body text, created_at timestamptz)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid;
begin
  select actor.user_id into strict v_actor from messaging_private.actor() actor;
  if not exists (
    select 1 from public.client_community_connections c
    where c.id = p_connection_id and c.status = 'accepted' and v_actor in (c.user_a, c.user_b)
      and not community_private.actors_are_blocked(c.user_a, c.user_b)
  ) then
    raise exception 'This conversation is unavailable.' using errcode = '42501';
  end if;
  return query
    select m.id, m.sender_user_id, m.body, m.created_at from community_private.squad_messages m
    where m.connection_id = p_connection_id and (p_before_id is null or m.id < p_before_id)
    order by m.id desc limit 50;
end;
$$;

create function community_private.squad_message_send(p_connection_id uuid, p_body text, p_request_id uuid)
returns table (id bigint, sender_user_id uuid, body text, created_at timestamptz)
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_actor uuid;
  v_connection public.client_community_connections%rowtype;
  v_body text := regexp_replace(p_body, '^[[:space:]]+|[[:space:]]+$', '', 'g');
  v_message community_private.squad_messages%rowtype;
begin
  select actor.user_id into strict v_actor from messaging_private.actor() actor;
  if p_request_id is null or v_body is null or char_length(v_body) not between 1 and 4000 then
    raise exception 'Write a message between 1 and 4,000 characters.' using errcode = '22023';
  end if;
  select c.* into v_connection from public.client_community_connections c
    where c.id = p_connection_id and c.status = 'accepted' and v_actor in (c.user_a, c.user_b) for update;
  if not found or community_private.actors_are_blocked(v_connection.user_a, v_connection.user_b) then
    raise exception 'This conversation is unavailable.' using errcode = '42501';
  end if;
  insert into community_private.squad_messages (connection_id, sender_user_id, body, request_id)
    values (p_connection_id, v_actor, v_body, p_request_id)
    on conflict on constraint squad_messages_sender_user_id_request_id_key do nothing
    returning * into v_message;
  if not found then
    select m.* into strict v_message from community_private.squad_messages m
      where m.sender_user_id = v_actor and m.request_id = p_request_id;
    if v_message.connection_id <> p_connection_id or v_message.body <> v_body then
      raise exception 'This send request was already used.' using errcode = '22023';
    end if;
  end if;
  return query select v_message.id, v_message.sender_user_id, v_message.body, v_message.created_at;
end;
$$;

create function public.squad_message_inbox()
returns table (connection_id uuid, display_name text, last_message_body text, last_message_at timestamptz)
language sql stable security invoker set search_path = ''
as $$ select * from community_private.squad_message_inbox(); $$;

create function public.squad_message_history(p_connection_id uuid, p_before_id bigint default null)
returns table (id bigint, sender_user_id uuid, body text, created_at timestamptz)
language sql stable security invoker set search_path = ''
as $$ select * from community_private.squad_message_history(p_connection_id, p_before_id); $$;

create function public.squad_message_send(p_connection_id uuid, p_body text, p_request_id uuid)
returns table (id bigint, sender_user_id uuid, body text, created_at timestamptz)
language sql volatile security invoker set search_path = ''
as $$ select * from community_private.squad_message_send(p_connection_id, p_body, p_request_id); $$;

revoke all on function community_private.squad_message_inbox(), community_private.squad_message_history(uuid, bigint),
  community_private.squad_message_send(uuid, text, uuid), public.squad_message_inbox(),
  public.squad_message_history(uuid, bigint), public.squad_message_send(uuid, text, uuid) from public, anon, authenticated;
grant execute on function community_private.squad_message_inbox(), community_private.squad_message_history(uuid, bigint),
  community_private.squad_message_send(uuid, text, uuid), public.squad_message_inbox(),
  public.squad_message_history(uuid, bigint), public.squad_message_send(uuid, text, uuid) to authenticated;

-- Allow the existing admin identity to start a private coach/member thread.
create or replace function messaging_private.send(p_body text, p_request_id uuid, p_client_email text)
returns table (id bigint, client_email text, sender_user_id uuid,
  sender_role text, body text, created_at timestamptz, request_id uuid)
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_actor record;
  v_email text;
  v_body text := btrim(p_body, E' \t\n\r\f\v' || U&'\0085\00A0\1680\2000\2001\2002\2003\2004\2005\2006\2007\2008\2009\200A\2028\2029\202F\205F\3000\FEFF');
  v_conversation messaging_private.conversations%rowtype;
  v_message messaging_private.messages%rowtype;
  v_name text;
  v_recipient uuid;
begin
  select * into strict v_actor from messaging_private.actor();
  v_email := messaging_private.target_email(p_client_email);
  if p_request_id is null or v_body is null or char_length(v_body) not between 1 and 4000 then
    raise exception 'Write a message between 1 and 4,000 characters.' using errcode = '22023';
  end if;
  v_recipient := v_actor.user_id;
  if v_actor.is_coach then
    select u.id into v_recipient from auth.users u
      where lower(btrim(u.email)) = v_email and u.email_confirmed_at is not null
        and u.deleted_at is null and coalesce(u.is_anonymous, false) = false
        and (u.banned_until is null or u.banned_until <= now());
    if v_recipient is null or v_recipient = v_actor.user_id then
      raise exception 'Choose a verified member account.' using errcode = '42501';
    end if;
  end if;
  select c.* into v_conversation from messaging_private.conversations c
    where c.client_email = v_email for update;
  if not found then
    select cp.client_name into v_name from public.client_programs cp
      where lower(btrim(cp.client_email)) = v_email and cp.active and not cp.client_archived
      order by cp.updated_at desc limit 1;
    if not found then
      raise exception 'An active GRUNTR member account is required.' using errcode = '42501';
    end if;
    insert into messaging_private.conversations (client_user_id, client_email, client_name)
      values (v_recipient, v_email, coalesce(nullif(btrim(v_name), ''), v_email))
      on conflict (client_user_id) do nothing;
    select c.* into strict v_conversation from messaging_private.conversations c
      where c.client_user_id = v_recipient for update;
  end if;
  if v_conversation.client_user_id <> v_recipient then
    raise exception 'This conversation is not available.' using errcode = '42501';
  end if;
  -- The row lock is held until commit. Allocate message IDs only after taking
  -- it, so concurrent sends to this conversation cannot commit out of ID order.
  insert into messaging_private.messages (conversation_id, sender_user_id, sender_role, body, request_id)
    values (v_conversation.id, v_actor.user_id, case when v_actor.is_coach then 'coach' else 'client' end,
      v_body, p_request_id)
    on conflict on constraint messages_sender_user_id_request_id_key do nothing
    returning * into v_message;
  if not found then
    select m.* into strict v_message from messaging_private.messages m
      where m.sender_user_id = v_actor.user_id and m.request_id = p_request_id;
    if v_message.conversation_id <> v_conversation.id or v_message.body <> v_body then
      raise exception 'This send request was already used for a different message.' using errcode = '22023';
    end if;
  end if;
  return query select v_message.id, v_conversation.client_email, v_message.sender_user_id,
    v_message.sender_role, v_message.body, v_message.created_at, v_message.request_id;
end;
$$;
