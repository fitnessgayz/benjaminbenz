-- Scope the package balances and manual logging to the signed-in trainer's roster.
create function trainer_workspace_private.gcoach_session_roster()
returns setof text
language plpgsql stable
set search_path = ''
as $$
begin
  if to_regclass('public.training_coach_programs') is not null then
    return query
      select distinct lower(btrim(p.client_email)) from public.training_coach_programs p
      where p.active and p.client_archived is not true and p.membership_type = 'personal_training'
        and p.account_type <> 'beta_tester';
  end if;

  return query
    select a.client_email
    from trainer_workspace_private.assignments a
    join trainer_workspace_private.trainers t on t.id = a.trainer_id and t.enabled
    where a.trainer_id = auth.uid() and a.ended_at is null
      and t.email = lower(btrim(auth.jwt() ->> 'email'))
      and t.email = trainer_workspace_private.verified_email(t.id)
      and a.client_email = trainer_workspace_private.verified_email(a.client_id);
end;
$$;

create function trainer_workspace_private.gcoach_client_sessions(p_client_email text, p_session_date date)
returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  email_key text := lower(btrim(p_client_email));
  linked_client uuid;
  chosen public.client_programs;
  dates jsonb;
  used integer;
  result jsonb;
begin
  perform trainer_workspace_private.require_verified_email();
  if p_session_date is not null then
    if not isfinite(p_session_date) or p_session_date > (now() at time zone 'Pacific/Kiritimati')::date then
      raise exception 'Choose a completed session date.' using errcode = '22023';
    end if;
    if not exists (select 1 from trainer_workspace_private.gcoach_session_roster() as roster(email) where roster.email = email_key) then
      raise exception 'This client is unavailable.' using errcode = '42501';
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

    perform 1 from public.client_programs p
    where lower(btrim(p.client_email)) = email_key order by p.id for update;
    if not exists (select 1 from trainer_workspace_private.gcoach_session_roster() as roster(email) where roster.email = email_key) then
      raise exception 'This client is unavailable.' using errcode = '42501';
    end if;
    select p.* into chosen from public.client_programs p
    where lower(btrim(p.client_email)) = email_key and p.active
      and p.client_archived is not true and p.account_type <> 'beta_tester'
    order by p.updated_at desc nulls last, p.id limit 1;
    if not found then raise exception 'This client is unavailable.' using errcode = '42501'; end if;

    dates := chosen.session_dates;
    if not (dates @> jsonb_build_array(p_session_date)) then
      used := chosen.session_count_used + 1;
      update public.client_programs p
        set session_dates = dates || jsonb_build_array(p_session_date), session_count_used = used
      where lower(btrim(p.client_email)) = email_key and p.active and p.client_archived is not true;
    end if;
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'email', row.email, 'name', row.client_name, 'used', row.session_count_used,
    'total', row.session_count_total, 'dates', row.session_dates
  ) order by lower(row.client_name), row.email), '[]'::jsonb)
    into result
  from (
    select distinct on (roster.email) roster.email, p.client_name,
      p.session_count_used, p.session_count_total, p.session_dates
    from trainer_workspace_private.gcoach_session_roster() as roster(email)
    join public.client_programs p on lower(btrim(p.client_email)) = roster.email and p.active
      and p.client_archived is not true and p.account_type <> 'beta_tester'
    order by roster.email, p.updated_at desc nulls last, p.id
  ) row;
  return result;
end;
$$;

create function public.gcoach_client_sessions(
  p_client_email text default null, p_session_date date default null
)
returns jsonb language sql set search_path = ''
as $$
  select trainer_workspace_private.gcoach_client_sessions(p_client_email, p_session_date)
$$;

revoke all on function trainer_workspace_private.gcoach_session_roster(),
  trainer_workspace_private.gcoach_client_sessions(text,date),
  public.gcoach_client_sessions(text,date) from public, anon, authenticated;
grant execute on function trainer_workspace_private.gcoach_client_sessions(text,date),
  public.gcoach_client_sessions(text,date) to authenticated;
