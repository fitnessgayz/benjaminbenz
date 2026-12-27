-- Private health questionnaire links for personal training and online coaching.
-- The coach makes one link per client. A link can send answers once and can
-- never read them back; only the coach, after two-step sign-in, can read them.
create schema if not exists coaching_private;
revoke all on schema coaching_private from public, anon, authenticated;

create table coaching_private.questionnaire_links (
  id uuid primary key default gen_random_uuid(),
  token text not null unique
    default encode(extensions.gen_random_bytes(32), 'hex') check (token ~ '^[0-9a-f]{64}$'),
  client_name text not null check (char_length(client_name) between 1 and 120),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '14 days',
  completed_at timestamptz,
  answers jsonb,
  check ((completed_at is null) = (answers is null)),
  check (answers is null or jsonb_typeof(answers) = 'object')
);
create index questionnaire_links_created_idx
  on coaching_private.questionnaire_links (created_at desc);

alter table coaching_private.questionnaire_links enable row level security;
revoke all on coaching_private.questionnaire_links from public, anon, authenticated, service_role;

create function coaching_private.require_coach() returns void
language plpgsql stable set search_path = '' as $$
begin
  -- Tokens issued to connected apps carry client_id and must not read health answers.
  if not public.is_coach_admin()
     or (auth.jwt()->>'aal') is distinct from 'aal2'
     or auth.jwt()->>'client_id' is not null then
    raise exception 'Two-step coach verification is required.' using errcode = '42501';
  end if;
end;
$$;

create function public.coach_questionnaire_create(p_client_name text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_name text := btrim(coalesce(p_client_name, ''));
  v_link coaching_private.questionnaire_links;
begin
  perform coaching_private.require_coach();
  if char_length(v_name) not between 1 and 120 then
    raise exception 'Enter the client''s name.' using errcode = '22023';
  end if;
  insert into coaching_private.questionnaire_links (client_name) values (v_name) returning * into v_link;
  return jsonb_build_object('id', v_link.id, 'token', v_link.token, 'expires_at', v_link.expires_at);
end;
$$;

create function public.coach_questionnaire_list() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform coaching_private.require_coach();
  return (
    select coalesce(jsonb_agg(jsonb_build_object(
      'id', l.id,
      'client_name', l.client_name,
      'created_at', l.created_at,
      'expires_at', l.expires_at,
      'completed_at', l.completed_at,
      'state', case when l.completed_at is not null then 'answered'
        when l.expires_at <= now() then 'expired' else 'waiting' end,
      'token', case when l.completed_at is null and l.expires_at > now() then l.token end
    ) order by l.created_at desc, l.id), '[]'::jsonb)
    from coaching_private.questionnaire_links l
  );
end;
$$;

create function public.coach_questionnaire_answers(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_answers jsonb;
begin
  perform coaching_private.require_coach();
  select l.answers into v_answers from coaching_private.questionnaire_links l where l.id = p_id;
  if v_answers is null then
    raise exception 'These answers are not available.' using errcode = 'P0002';
  end if;
  return v_answers;
end;
$$;

-- Turns off an unanswered link, or permanently deletes a client's answers.
create function public.coach_questionnaire_delete(p_id uuid) returns boolean
language plpgsql security definer set search_path = '' as $$
begin
  perform coaching_private.require_coach();
  delete from coaching_private.questionnaire_links where id = p_id;
  return found;
end;
$$;

create function public.coaching_questionnaire_state(p_token text) returns text
language sql stable security definer set search_path = '' as $$
  select coalesce((
    select case when l.completed_at is not null then 'sent'
      when l.expires_at > now() then 'open' end
    from coaching_private.questionnaire_links l where l.token = p_token
  ), 'unavailable');
$$;

create function public.coaching_questionnaire_submit(p_token text, p_answers jsonb, p_consent boolean)
returns text
language plpgsql security definer set search_path = '' as $$
declare
  v_state text := public.coaching_questionnaire_state(p_token);
begin
  if v_state <> 'open' then
    return v_state;
  end if;
  if p_consent is not true then
    raise exception 'Agree to share your answers first.' using errcode = '22023';
  end if;
  update coaching_private.questionnaire_links
    set answers = trainer_workspace_private.validate_parq_answers(p_answers), completed_at = now()
    where token = p_token and completed_at is null and expires_at > now();
  -- When two sends race, the first one is kept.
  return public.coaching_questionnaire_state(p_token);
end;
$$;

revoke all on function
  coaching_private.require_coach(),
  public.coach_questionnaire_create(text),
  public.coach_questionnaire_list(),
  public.coach_questionnaire_answers(uuid),
  public.coach_questionnaire_delete(uuid),
  public.coaching_questionnaire_state(text),
  public.coaching_questionnaire_submit(text, jsonb, boolean)
from public, anon, authenticated, service_role;
grant execute on function
  public.coach_questionnaire_create(text),
  public.coach_questionnaire_list(),
  public.coach_questionnaire_answers(uuid),
  public.coach_questionnaire_delete(uuid)
to authenticated;
grant execute on function
  public.coaching_questionnaire_state(text),
  public.coaching_questionnaire_submit(text, jsonb, boolean)
to anon, authenticated;
