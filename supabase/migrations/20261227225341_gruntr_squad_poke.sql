-- LIVE since Dec 27, 2026 (Benz approved). Applied as migration 20261227225341 gruntr_squad_poke.
-- Poke Back calls community_poke like any other poke and uses the same daily limit.

alter table public.client_community_preferences
  add column pokes_enabled boolean not null default true;

create table community_private.client_community_pokes (
  sender_id uuid not null references auth.users(id) on delete cascade,
  receiver_id uuid not null references auth.users(id) on delete cascade,
  poke_date date not null,
  created_at timestamptz not null default now(),
  constraint client_community_pokes_not_self check (sender_id <> receiver_id),
  constraint client_community_pokes_one_per_day primary key (sender_id, receiver_id, poke_date)
);
create index client_community_pokes_received
  on community_private.client_community_pokes (receiver_id, sender_id, created_at desc);
create index client_community_pokes_sent_at
  on community_private.client_community_pokes (sender_id, receiver_id, created_at desc);
alter table community_private.client_community_pokes enable row level security;
revoke all on table community_private.client_community_pokes from public, anon, authenticated;

-- Validate by converting a timestamp. pg_timezone_names is an expensive view
-- and is deliberately never read by this feature.
create function community_private.poke_timezone(p_member_id uuid)
returns text language plpgsql stable security definer set search_path = '' as $$
declare saved_zone text;
begin
  select nullif(btrim(s.timezone), '') into saved_zone
    from public.fwb_notification_settings s where s.user_id = p_member_id;
  if saved_zone is null then return 'America/Los_Angeles'; end if;
  begin
    perform now() at time zone saved_zone;
    return saved_zone;
  exception when invalid_parameter_value then
    return 'America/Los_Angeles';
  end;
end $$;

-- Accepting a timestamp keeps local-midnight tests deterministic.
create function community_private.poke_day(p_member_id uuid, p_at timestamptz)
returns date language sql stable security definer set search_path = '' as $$
  select (p_at at time zone community_private.poke_timezone(p_member_id))::date;
$$;

create function community_private.poke_send(p_receiver_id uuid)
returns text language plpgsql volatile security definer set search_path = '' as $$
declare
  actor uuid := auth.uid();
  day_key date;
  sender_zone text;
  sender_name text;
  notification_key text;
begin
  if actor is null or p_receiver_id is null or actor = p_receiver_id then
    return 'unavailable';
  end if;

  -- Recheck authorization on every call. The pair uses the canonical user_a/user_b
  -- order; the connection ID is intentionally absent from the daily key.
  if not exists (
    select 1
      from public.client_community_connections c
      join auth.users sender on sender.id = actor
      join auth.users receiver on receiver.id = p_receiver_id
      join public.client_community_profiles sender_profile on sender_profile.user_id = actor
      join public.client_community_profiles receiver_profile on receiver_profile.user_id = p_receiver_id
      left join public.client_community_preferences pref on pref.user_id = p_receiver_id
     where c.user_a = least(actor, p_receiver_id)
       and c.user_b = greatest(actor, p_receiver_id)
       and c.status = 'accepted'
       and sender.deleted_at is null and receiver.deleted_at is null
       and sender.email_confirmed_at is not null and receiver.email_confirmed_at is not null
       and not coalesce(sender.is_anonymous, false) and not coalesce(receiver.is_anonymous, false)
       and (sender.banned_until is null or sender.banned_until <= now())
       and (receiver.banned_until is null or receiver.banned_until <= now())
       and coalesce(pref.pokes_enabled, true)
       and not community_private.actors_are_blocked(actor, p_receiver_id)
       and community_private.viewer_can_see_member(p_receiver_id)
  ) then
    return 'unavailable';
  end if;

  -- Serialize this sender/recipient pair, including simultaneous requests
  -- made with different saved time zones.
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('squad-poke:v1:' || actor::text || ':' || p_receiver_id::text, 0));
  sender_zone := community_private.poke_timezone(actor);
  day_key := (now() at time zone sender_zone)::date;
  if exists (
    select 1 from community_private.client_community_pokes previous
     where previous.sender_id = actor and previous.receiver_id = p_receiver_id
       and (previous.poke_date >= day_key
         or (previous.created_at at time zone sender_zone)::date = day_key)
  ) then
    return 'already_poked';
  end if;
  insert into community_private.client_community_pokes
    (sender_id, receiver_id, poke_date)
  values (actor, p_receiver_id, day_key)
  on conflict (sender_id, receiver_id, poke_date) do nothing;
  if not found then return 'already_poked'; end if;

  -- A failure to enqueue either push is contained to this subtransaction;
  -- the poke remains saved and still consumes today's allowance.
  begin
    select case
      when nullif(btrim(profile.display_name), '') is null
        or position('@' in profile.display_name) > 0
        then 'GRUNTR Member'
      else left(btrim(profile.display_name), 60)
      end
      into sender_name
      from public.client_community_profiles profile
     where profile.user_id = actor;
    sender_name := coalesce(sender_name, 'GRUNTR Member');
    notification_key := 'squad-poke:v1:' || actor::text || ':' || day_key::text;
    insert into public.client_notifications
      (user_id, kind, title, body, web_category, web_url, web_dedupe_key)
    values
      (p_receiver_id, 'general', sender_name || ' Poked You',
       'Time to work out?', 'general',
       '/client-dashboard.html?tab=community&poke=1', notification_key)
    on conflict (user_id, web_dedupe_key) where web_dedupe_key is not null do nothing;
  exception when others then
    -- The inbox and push triggers are best effort. Never surface their error
    -- or disclose recipient state to the sender.
    null;
  end;
  return 'sent';
end $$;

create function community_private.poke_summary_rows()
returns table (user_id uuid, poked_today boolean, poked_me_at timestamptz)
language sql stable security definer set search_path = '' as $$
  with viewer_clock as materialized (
    select auth.uid() as viewer_id,
      community_private.poke_timezone(auth.uid()) as time_zone,
      now() as checked_at
  ), viewer_day as materialized (
    select viewer_id, time_zone, checked_at,
      (checked_at at time zone time_zone)::date as day_key
    from viewer_clock
  ), peers as (
    select case when c.user_a = clock.viewer_id then c.user_b else c.user_a end as peer_id,
      clock.viewer_id, clock.time_zone, clock.checked_at, clock.day_key
      from public.client_community_connections c
      cross join viewer_day clock
     where c.status = 'accepted' and clock.viewer_id in (c.user_a, c.user_b)
  )
  select peer.peer_id,
    exists (
      select 1 from community_private.client_community_pokes sent
       where sent.sender_id = peer.viewer_id and sent.receiver_id = peer.peer_id
         and (sent.poke_date >= peer.day_key
           or (sent.created_at at time zone peer.time_zone)::date = peer.day_key)
    ),
    (
      select incoming.created_at
        from community_private.client_community_pokes incoming
       where incoming.sender_id = peer.peer_id and incoming.receiver_id = peer.viewer_id
         and incoming.poke_date = community_private.poke_day(peer.peer_id, peer.checked_at)
         and not exists (
           select 1 from community_private.client_community_pokes reply
            where reply.sender_id = peer.viewer_id and reply.receiver_id = peer.peer_id
              and reply.created_at >= incoming.created_at
         )
       order by incoming.created_at desc limit 1
    )
    from peers peer
    join auth.users viewer on viewer.id = peer.viewer_id
    join auth.users member on member.id = peer.peer_id
    join public.client_community_profiles profile on profile.user_id = peer.peer_id
   where peer.viewer_id is not null
     and viewer.deleted_at is null and viewer.email_confirmed_at is not null
     and not coalesce(viewer.is_anonymous, false)
     and (viewer.banned_until is null or viewer.banned_until <= now())
     and member.deleted_at is null and member.email_confirmed_at is not null
     and not coalesce(member.is_anonymous, false)
     and (member.banned_until is null or member.banned_until <= now())
     and not community_private.actors_are_blocked(peer.viewer_id, peer.peer_id)
     and community_private.viewer_can_see_member(peer.peer_id)
   order by peer.peer_id;
$$;

-- The app role gets only the public wrappers. The private schema/table/helpers
-- are not added to exposed schemas and are not directly callable by app roles.
revoke all on function community_private.poke_timezone(uuid),
  community_private.poke_day(uuid, timestamptz),
  community_private.poke_send(uuid), community_private.poke_summary_rows()
  from public, anon, authenticated;

create function public.community_poke(p_receiver_id uuid)
returns text language sql volatile security definer set search_path = '' as $$
  select community_private.poke_send(p_receiver_id);
$$;
create function public.community_poke_summary()
returns table (user_id uuid, poked_today boolean, poked_me_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select * from community_private.poke_summary_rows();
$$;
revoke all on function public.community_poke(uuid), public.community_poke_summary()
  from public, anon, authenticated;
grant execute on function public.community_poke(uuid), public.community_poke_summary()
  to authenticated;
