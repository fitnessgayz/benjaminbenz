# GRUNTR for members: Claude listing (draft, not submitted)

Answers for the form at https://claude.ai/directory/manage (**Submit new**, then **MCP connector**), in the form's order. Based on [Claude's submission page](https://claude.com/docs/connectors/building/submission), read Dec 31, 2026. Any paid Claude plan can submit.

**1. Connection:** `https://mcp.gruntr.app/gruntr`. Every user connects to the same URL.

**2. Tools:** five, all read-only, filled in by the server. Each has a title and all its hints.

**3. Listing**
- Name: GRUNTR
- One-liner (200 characters at most): Ask about the workouts you logged in GRUNTR: how a lift is going, what you trained, and what's in your program. Look only.
- Description (2,000 at most):

> Connect your free GRUNTR account and ask about the workouts you logged. See how a lift is going, what you trained last week, or what is in your current program and saved routines.
>
> GRUNTR in Claude only looks. It can't log, change or delete anything; you do that in the GRUNTR app.
>
> It reads your exercises, sets, reps, weights, effort ratings and dates, your saved routines, your current program, your display name and a partly hidden email. It never reads body weight, sleep, health data, photos, workout notes, gym names, messages or other members' information. You can disconnect at any time.
>
> GRUNTR accounts are for people 18 or older. This is fitness information, not medical advice.

- Category: the one closest to health and fitness in the form's list.
- Documentation: `https://gruntr.app/ai-help` (draft in `../gruntr-app-pages`). Privacy: `https://gruntr.app/fwb-training-privacy`. Support: support@gruntr.app
- Icon: `assets/gruntr-mark.png`. Page address: `gruntr`. It can't be changed after publishing.

**4. Use cases:** reads data, never writes. Needs a GRUNTR account with an email and password.
- "How has my barbell bench press changed over the last 90 days?"
- "What did I train in the last 30 days?"
- "What's in my current GRUNTR program?"

**5. Company:** Benjamin Benz Ventures LLC, https://gruntr.app. Benz is the contact.

**6. Authentication:** always required, OAuth sign-in. Claude registers itself (dynamic client registration), so no client secret goes in the form.

**7. Data handling:** the API is GRUNTR's own. No sponsored content. **Health data: ask Kristie before answering.** Logged workouts aren't medical records, but some state laws count fitness data as health data.

**8. Test & launch:** the same made-up reviewer account as ChatGPT's, full of workouts. Its password goes only in the form. Steps for the reviewer: connect, sign in with the account, choose Connect, then ask the three questions above plus "Which GRUNTR account is connected?" and "Show my saved routines."

**9. Compliance:** seven statements that Benz reads and accepts.

**Before submitting:** the launch steps in `../docs/MEMBERS.md` are done, and every tool has been run from Claude as a custom connector.

**Known gap:** sign-in works in the Claude apps, not in Claude Code, which returns to an address on the person's own computer. Claude's sign-in guide asks servers to accept both, so a reviewer may raise it.
