# gruntr.app pages for Claude and ChatGPT (draft, do not publish yet)

Needs Benz's own yes first. Tested Dec 31 2026 with made-up accounts against a private copy of the live Supabase Auth version (v2.201.0).

New files, same paths on gruntr.app:
- `connect-app.html`, `js/connect-app.js`: the yes or no page. Also handles the two older coaching connections.
- `connected-apps.html`, `js/connected-apps.js`: list with Disconnect. Add a "Connected apps" link in Settings > Privacy & Security, under Connected Sign-In Methods, pointing to `/connected-apps`.
- `css/connect-app.css`
- `ai-help.html`: public help page. Claude's store requires one. Publish it only when members can connect.

One line to add, first script in `<head>` of the dashboard and of coach-admin:
`<script src="/js/connect-return.js?v=1"></script>`
It brings someone who had to sign in back to the yes or no page. It does nothing for anyone else.

Known gap: members who only use Sign in with Apple can't sign in on the web until Apple is set up there, so they can't connect yet unless they set a password.

The full launch order is in `mcp-server/docs/MEMBERS.md` in benjaminbenz.
