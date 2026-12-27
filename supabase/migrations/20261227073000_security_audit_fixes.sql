-- Only let the consent page approve connections that go back to ChatGPT or
-- Claude AND (when the request names one) to one of FWB's own MCP servers.
-- Anyone can register an OAuth client and pick its display name, so the name
-- alone can't be trusted. Returns only facts about the caller's own pending
-- request.
create function fwb_workout_private.oauth_authorization_trust(p_authorization_id text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce((
    select jsonb_build_object(
      'redirect_host', redirect_host,
      'app', case
        when oauth_request.resource = 'https://mcp.benjaminbenz.com/client/mcp'
          or (oauth_request.resource is null and oauth_request.client_id = 'd255584a-e437-4743-80de-b2ad377c0739')
          then 'gruntr'
        when oauth_request.resource = 'https://mcp.benjaminbenz.com/mcp' then 'coach'
        when oauth_request.resource is null then 'unnamed'
        else null end,
      -- A request that names no server is allowed only for apps registered
      -- before this check existed (all checked Dec 27 2026: ChatGPT and
      -- Claude). A new app must name one of FWB's servers, so a look-alike
      -- that returns to ChatGPT but points at someone else's server is blocked.
      'trusted', coalesce(redirect_host in ('chatgpt.com', 'claude.ai')
        and (oauth_request.resource in ('https://mcp.benjaminbenz.com/mcp', 'https://mcp.benjaminbenz.com/client/mcp')
          or (oauth_request.resource is null and exists (
            select 1 from auth.oauth_clients as known_client
            where known_client.id::text = oauth_request.client_id::text
              and known_client.created_at < '2026-12-27T07:00:00Z'
              and known_client.deleted_at is null))), false)
    )
    from auth.oauth_authorizations as oauth_request,
      lateral (select lower(substring(oauth_request.redirect_uri from '^https://([^/:?#]+)(?:[/?#]|$)')) as redirect_host) as host
    where oauth_request.authorization_id = p_authorization_id
      and oauth_request.user_id = (select auth.uid())
      and oauth_request.status = 'pending'
      and oauth_request.expires_at > now()
  ), jsonb_build_object('trusted', false));
$$;
revoke all on function fwb_workout_private.oauth_authorization_trust(text) from public, anon, authenticated;
grant execute on function fwb_workout_private.oauth_authorization_trust(text) to authenticated;

create function public.oauth_authorization_trust(p_authorization_id text)
returns jsonb language sql stable security invoker set search_path = '' as $$
  select fwb_workout_private.oauth_authorization_trust(p_authorization_id);
$$;
revoke all on function public.oauth_authorization_trust(text) from public, anon, authenticated;
grant execute on function public.oauth_authorization_trust(text) to authenticated;

-- Daily allowances for features that cost money each time they run
-- (DEXA report reading calls OpenAI; the contact form sends email).
-- Only the server functions (service_role) can touch these.
create schema if not exists abuse_private;
revoke all on schema abuse_private from public, anon, authenticated;
grant usage on schema abuse_private to service_role;

create table if not exists abuse_private.daily_usage (
  feature text not null check (feature ~ '^[a-z0-9_-]{1,40}$'),
  subject text not null check (length(subject) between 1 and 128),
  day date not null,
  attempts integer not null default 0,
  primary key (feature, subject, day)
);
alter table abuse_private.daily_usage enable row level security;
revoke all on abuse_private.daily_usage from public, anon, authenticated;
grant select, insert, update, delete on abuse_private.daily_usage to service_role;

-- Returns true and counts one use if the subject is still under its limit today (UTC).
create or replace function public.consume_daily_allowance(p_feature text, p_subject text, p_daily_limit integer)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  v_attempts integer;
begin
  if p_feature is null or p_subject is null or coalesce(p_daily_limit, 0) < 1 then
    return false;
  end if;
  insert into abuse_private.daily_usage as usage (feature, subject, day, attempts)
  values (p_feature, p_subject, (now() at time zone 'utc')::date, 1)
  on conflict (feature, subject, day) do update
    set attempts = usage.attempts + 1
    where usage.attempts < p_daily_limit
  returning attempts into v_attempts;
  -- Old rows are only needed for today; trim anything older than a week now and then.
  if random() < 0.01 then
    delete from abuse_private.daily_usage where day < (now() at time zone 'utc')::date - 7;
  end if;
  return v_attempts is not null;
end;
$$;
revoke all on function public.consume_daily_allowance(text, text, integer) from public, anon, authenticated;
grant execute on function public.consume_daily_allowance(text, text, integer) to service_role;
