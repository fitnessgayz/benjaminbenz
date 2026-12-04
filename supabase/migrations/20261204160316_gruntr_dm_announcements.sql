-- A receipt and its private DMs commit together. Retrying the same request
-- returns the original counts without sending any additional messages.
create table messaging_private.announcements (
  sender_user_id uuid not null references auth.users(id) on delete cascade,
  request_id uuid not null,
  payload_hash bytea not null,
  delivered integer not null default 0,
  skipped integer not null default 0,
  created_at timestamptz not null default clock_timestamp(),
  primary key (sender_user_id, request_id)
);
alter table messaging_private.announcements enable row level security;
revoke all on messaging_private.announcements from public, anon, authenticated;

create function messaging_private.send_announcement(
  p_body text, p_request_id uuid, p_all_active boolean, p_client_emails text[]
)
returns table (delivered integer, skipped integer)
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_actor record;
  v_prefix constant text := E'Announcement\n\n';
  v_body text := btrim(p_body, E' \t\n\r\f\v' || U&'\0085\00A0\1680\2000\2001\2002\2003\2004\2005\2006\2007\2008\2009\200A\2028\2029\202F\205F\3000\FEFF');
  v_emails text[];
  v_hash bytea;
  v_recipients jsonb;
  v_requested integer;
  v_delivered integer;
  v_receipt messaging_private.announcements%rowtype;
begin
  select * into strict v_actor from messaging_private.actor();
  if not v_actor.is_coach then
    raise exception 'Only an admin can send announcements.' using errcode = '42501';
  end if;
  if p_request_id is null or v_body is null or char_length(v_body) not between 1 and 3986
     or p_all_active is null or p_client_emails is null then
    raise exception 'Enter announcement text and choose recipients.' using errcode = '22023';
  end if;
  select coalesce(array_agg(email order by email), '{}'::text[]) into v_emails
  from (select distinct lower(btrim(value)) as email
        from unnest(p_client_emails) value where nullif(btrim(value), '') is not null) canonical;
  if (p_all_active and cardinality(v_emails) <> 0) or
     (not p_all_active and cardinality(v_emails) = 0) then
    raise exception 'Choose selected members or all active members.' using errcode = '22023';
  end if;

  v_hash := sha256(convert_to(jsonb_build_array(p_all_active, v_emails, v_body)::text, 'UTF8'));
  insert into messaging_private.announcements (sender_user_id, request_id, payload_hash)
    values (v_actor.user_id, p_request_id, v_hash)
    on conflict on constraint announcements_pkey do nothing
    returning * into v_receipt;
  if not found then
    select a.* into strict v_receipt from messaging_private.announcements a
      where a.sender_user_id = v_actor.user_id and a.request_id = p_request_id;
    if v_receipt.payload_hash is distinct from v_hash then
      raise exception 'This announcement has already been sent.' using errcode = '22023';
    end if;
    return query select v_receipt.delivered, v_receipt.skipped;
    return;
  end if;

  -- Resolve the approved roster server-side and snapshot it once for this send.
  select coalesce(jsonb_agg(to_jsonb(recipient)), '[]'::jsonb) into v_recipients
  from (
    select distinct on (u.id) u.id, lower(btrim(u.email)) as email,
      coalesce(nullif(btrim(cp.client_name), ''), lower(btrim(u.email))) as name
    from public.client_programs cp
    join auth.users u on lower(btrim(u.email)) = lower(btrim(cp.client_email))
    where cp.active and not cp.client_archived
      and u.id <> v_actor.user_id and u.email_confirmed_at is not null
      and u.deleted_at is null and not coalesce(u.is_anonymous, false)
      and (u.banned_until is null or u.banned_until <= now())
      and (p_all_active or lower(btrim(u.email)) = any(v_emails))
    order by u.id, cp.updated_at desc
  ) recipient;
  v_requested := case when p_all_active then jsonb_array_length(v_recipients) else cardinality(v_emails) end;

  insert into messaging_private.conversations (client_user_id, client_email, client_name)
    select r.id, r.email, r.name from jsonb_to_recordset(v_recipients) r(id uuid, email text, name text)
    order by r.id on conflict do nothing;

  -- Take the same conversation lock as an ordinary send before allocating IDs.
  -- Consistent lock order also lets announcements overlap safely.
  perform c.id from messaging_private.conversations c
    join jsonb_to_recordset(v_recipients) r(id uuid, email text) on c.client_user_id = r.id and c.client_email = r.email
    order by c.id for update of c;
  insert into messaging_private.messages (conversation_id, sender_user_id, sender_role, body, request_id)
    select c.id, v_actor.user_id, 'coach', v_prefix || v_body, gen_random_uuid()
    from messaging_private.conversations c
    join jsonb_to_recordset(v_recipients) r(id uuid, email text) on c.client_user_id = r.id and c.client_email = r.email
    order by c.id;
  get diagnostics v_delivered = row_count;

  update messaging_private.announcements a
    set delivered = v_delivered, skipped = v_requested - v_delivered
    where a.sender_user_id = v_actor.user_id and a.request_id = p_request_id
    returning * into v_receipt;
  return query select v_receipt.delivered, v_receipt.skipped;
end;
$$;

create function public.messaging_send_announcement(
  p_body text, p_request_id uuid, p_all_active boolean, p_client_emails text[]
)
returns table (delivered integer, skipped integer)
language sql volatile security invoker set search_path = ''
as $$ select * from messaging_private.send_announcement(p_body, p_request_id, p_all_active, p_client_emails); $$;

revoke all on function messaging_private.send_announcement(text, uuid, boolean, text[]),
  public.messaging_send_announcement(text, uuid, boolean, text[]) from public, anon, authenticated;
grant execute on function messaging_private.send_announcement(text, uuid, boolean, text[]),
  public.messaging_send_announcement(text, uuid, boolean, text[]) to authenticated;
