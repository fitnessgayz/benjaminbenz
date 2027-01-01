-- Members' look-only connection to Claude and ChatGPT.
-- GRUNTR's own connection server (mcp.gruntr.app) signs in with one registered
-- OAuth client per app, so Claude and ChatGPT never hold a Supabase token.
-- This table says which clients those are. It starts empty, so nothing new can
-- connect until both rows are added on launch day (see mcp-server/docs/MEMBERS.md).
create table fwb_workout_private.member_connected_apps (
  client_id uuid primary key,
  app_name text not null unique check (app_name in ('Claude', 'ChatGPT'))
);
alter table fwb_workout_private.member_connected_apps enable row level security;
revoke all on fwb_workout_private.member_connected_apps from public, anon, authenticated;

-- Same rules as before for the coaching connections, plus the members' apps.
create or replace function fwb_workout_private.oauth_authorization_trust(p_authorization_id text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce((
    select case when member_app.app_name is not null then jsonb_build_object(
      'redirect_host', redirect_host,
      'app', 'member',
      'app_name', member_app.app_name,
      'trusted', oauth_request.redirect_uri = 'https://mcp.gruntr.app/oauth/callback'
    ) else jsonb_build_object(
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
    ) end
    from auth.oauth_authorizations as oauth_request
      cross join lateral (select lower(substring(oauth_request.redirect_uri from '^https://([^/:?#]+)(?:[/?#]|$)')) as redirect_host) as host
      left join fwb_workout_private.member_connected_apps as member_app on member_app.client_id = oauth_request.client_id
    where oauth_request.authorization_id = p_authorization_id
      and oauth_request.user_id = (select auth.uid())
      and oauth_request.status = 'pending'
      and oauth_request.expires_at > now()
  ), jsonb_build_object('trusted', false));
$$;
