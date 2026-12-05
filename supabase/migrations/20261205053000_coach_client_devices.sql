-- Coach-only phone labels. No token, device identifiers, or signup state are exposed.
create table trainer_workspace_private.coach_client_device_overrides (
  client_email text primary key check (client_email <> '' and client_email = lower(btrim(client_email))),
  device text not null check (device in ('iphone', 'android', 'both', 'unknown'))
);
alter table trainer_workspace_private.coach_client_device_overrides enable row level security;
revoke all on trainer_workspace_private.coach_client_device_overrides from public, anon, authenticated;

create function trainer_workspace_private.coach_client_devices()
returns table (client_email text, device text, device_override text)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if (select auth.uid()) is null or not coalesce((select public.is_coach_admin()), false) then
    raise exception 'Coach administrator required' using errcode = '42501';
  end if;
  return query
  with clients as (
    select distinct lower(btrim(p.client_email)) as email
    from public.client_programs p where nullif(btrim(p.client_email), '') is not null
  ), registered as (
    select c.email,
      bool_or(d.platform = 'ios') as ios,
      bool_or(d.platform = 'android') as android
    from clients c
    join auth.users u on lower(btrim(u.email)) = c.email
    join public.client_notification_devices d on d.user_id = u.id
      and d.is_active and d.platform in ('ios', 'android')
    group by c.email
  )
  select c.email, coalesce(o.device, case
    when r.ios and r.android then 'both'
    when r.ios then 'iphone'
    when r.android then 'android'
    else 'unknown' end), o.device
  from clients c
  left join registered r on r.email = c.email
  left join trainer_workspace_private.coach_client_device_overrides o on o.client_email = c.email;
end;
$$;

create function trainer_workspace_private.coach_set_client_device(p_program_id uuid, p_device text)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  email_key text;
begin
  if (select auth.uid()) is null or not coalesce((select public.is_coach_admin()), false) then
    raise exception 'Coach administrator required' using errcode = '42501';
  end if;
  if p_device is not null and p_device not in ('iphone', 'android', 'both', 'unknown') then
    raise exception 'Invalid phone selection' using errcode = '22023';
  end if;
  select lower(btrim(p.client_email)) into email_key
  from public.client_programs p
  where p.id = p_program_id and p.active and not p.client_archived;
  if nullif(email_key, '') is null then
    raise exception 'Active client not found' using errcode = '22023';
  end if;

  if p_device is null then
    delete from trainer_workspace_private.coach_client_device_overrides where client_email = email_key;
  else
    insert into trainer_workspace_private.coach_client_device_overrides (client_email, device)
    values (email_key, p_device)
    on conflict (client_email) do update set device = excluded.device;
  end if;
end;
$$;

create function public.coach_client_devices()
returns table (client_email text, device text, device_override text)
language sql stable security invoker set search_path = ''
as $$ select * from trainer_workspace_private.coach_client_devices(); $$;

create function public.coach_set_client_device(p_program_id uuid, p_device text)
returns void
language sql security invoker set search_path = ''
as $$ select trainer_workspace_private.coach_set_client_device(p_program_id, p_device); $$;

revoke execute on function trainer_workspace_private.coach_client_devices(),
  trainer_workspace_private.coach_set_client_device(uuid, text),
  public.coach_client_devices(), public.coach_set_client_device(uuid, text)
  from public, anon, authenticated;
grant execute on function trainer_workspace_private.coach_client_devices(),
  trainer_workspace_private.coach_set_client_device(uuid, text),
  public.coach_client_devices(), public.coach_set_client_device(uuid, text)
  to authenticated;
