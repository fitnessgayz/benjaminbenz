# Members' look-only connection

Lets any GRUNTR member ask Claude or ChatGPT about their own workouts. It is **off** until every `MEMBER_*` setting exists. The coaching connections at `/mcp` and `/client/mcp` don't change.

## Why it has its own sign-in step

A Supabase OAuth token can do whatever the member's own login can, because Supabase has no custom scopes. So Claude and ChatGPT never get one. This server signs in to Supabase itself and hands out sealed (AES-256-GCM) tokens that only it can open and that only work at `/gruntr`. Nothing is stored. Every request checks the sign-in with Supabase, so Disconnect stops access at once.

`/gruntr` has five read-only tools: account, workouts, exercise history, current program, saved routines. Each field that leaves is on an allow-list. Notes, gym names, coach notes, goals, check-ins and body data are not on it.

## Launch order (each live step needs Benz's yes)

1. Publish the approved privacy policy wording on both sites.
2. Publish the gruntr.app pages (`/connect-app`, `/connected-apps`, `/ai-help`) from `../gruntr-app-pages`.
3. Make `benjaminbenz.com/oauth-consent.html` forward to `https://gruntr.app/connect-app` with the same `authorization_id`. Doing this before step 2 would break new coaching connections.
4. Attach `mcp.gruntr.app` to this app on Deno Deploy.
5. In Supabase, register two confidential OAuth clients named `Claude` and `ChatGPT`, both with redirect `https://mcp.gruntr.app/oauth/callback` and `client_secret_basic` (the default).
6. Add both ids to `fwb_workout_private.member_connected_apps`.
7. Set the `MEMBER_*` values from `.env.example`. Changing `MEMBER_TOKEN_KEY` later signs every connected member out.
8. Connect a made-up account from Claude and from ChatGPT, then submit to both stores. Both listings are in `../member-plugin`: `README.md` for ChatGPT, `CLAUDE-LISTING.md` for Claude.

To switch it off, remove the `MEMBER_*` values.

## Try it privately

`sh try-it/build.sh gruntr-try-it.mcpb` packs the real member tools with made-up workouts for the Claude desktop app. It runs on that computer only and needs no account, server or setting. It doesn't test sign-in.
