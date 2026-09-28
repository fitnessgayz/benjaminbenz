# FWB Training for iOS

Native SwiftUI app for Fitness with Benjamin. It connects to the same Supabase project as the existing web app, so iPhone, Android-browser, and desktop users share accounts, programs, and training data.

This is the client-native **FWB Training** app. It currently retains the existing bundle identifier `com.benjaminbenz.fwbcoach` for update continuity; the installed display name is **FWB Training**. Restricted coach-only functionality remains role-gated in this codebase, but client sign-in and client-facing copy do not present FWB Coach or admin language.

## Native milestone

- Native email/password login and password reset using the existing Supabase accounts
- Persistent Supabase session restoration
- Client login with server-verified account access; restricted coach-only surfaces remain protected by the authenticated `is_coach_admin` server policy
- Native dashboard, workout library, exercise logging, history, charts, records, substitutions, reminders, and rest timer
- Offline workout recovery plus automatic workout and readiness synchronization
- Daily readiness check-ins shared through the existing `client_check_ins` data used by the coach website
- First-visit daily mood prompt with Check in / Skip, followed by a planned, shorter, or recovery workout recommendation
- Home gym check-in and weekly attendance shared with the web app through `client_gym_checkins`
- Native coach workspace: client management, program and workout editing, exercise library, food logs and targets, progress, private photos and DEXA reports, shared Apple Health and workout attachments, notes, workout history and analysis, sessions, calendar, and notification preferences
- Client **Home → Message coach** and coach **Inbox**, with shared web/iOS conversation history, unread badges, and safe send retries
- Existing web app remains available at `benjaminbenz.com` for non-iPhone users

The Supabase Swift package is pinned to version `2.55.1`. Only the publishable client key is included in the app. Database authorization remains enforced by the existing Row Level Security policies; no service-role key is present in the iOS project. Sessions use Keychain on real devices and a simulator-only local store in development because unsigned Simulator builds do not receive Keychain entitlements.

## Generated recovery workouts

In **Workouts → Generate today’s workout → Focus**, open **Mobility / flexibility / recovery** and choose **Upper body recovery**, **Lower body recovery**, or **Full body recovery**. Recovery sessions use Easy intensity and approved beginner bodyweight mobility/stretching movements, with at most two sets and short rests. Low-recovery daily check-ins start the generator with full-body recovery selected. Clients can review, swap, and open the generated session in the existing logger; timed holds keep their duration targets.

Exercise library requests opt into the existing recovery catalog with the request-scoped `x-fwb-recovery-catalog: 1` header. Approval and active filters remain in place, and unrelated requests do not receive the header. Strength generation continues to exclude recovery movements.

## Client and coach messages

Clients start a conversation from **Home → Message coach**. Coaches reply from **Inbox** or **Clients → View messages**. The same thread appears on the website, and unread status is tracked separately for each signed-in person. Starting a thread requires an active, nonarchived client program. Coaches reply after the client starts the conversation.

Messages are plain text up to 4,000 Unicode characters. Active conversations refresh every 10 seconds and inbox badges every 15 seconds; background or hidden conversations pause. Read receipts only advance through visible, fetched history. Failed sends keep an immutable request UUID until delivery is confirmed or the user explicitly abandons the retry. Drafts and history are held in account-owned memory and cleared on sign-out; requests use a captured token so an account switch cannot submit another account's draft. New messages create private in-app notifications, and signed physical-device builds register for remote push after the user grants notification permission. Production banners require the Push Notifications capability, a regenerated App Store profile, and the APNs delivery worker described in `DEPLOYMENT.md`. Attachments are not supported.

The web repository owns the shared `20260926064420_add_client_coach_messaging.sql` migration. The four authenticated RPCs are `messaging_inbox`, `messaging_history`, `messaging_send`, and `messaging_mark_read`. Server policies independently verify the live Auth identity and coach access.

DEBUG-only audit routes use an in-memory repository without live writes: `--messaging-audit=client`, `coach`, `client-chat`, `coach-chat`, `client-empty`, or `coach-empty`. `MessagingStoreTests` covers retries, rejected sends, history gaps, pagination, unread boundaries, validation, and sign-out isolation.

## Client badges and levels

Clients can open **Home → Your wins** or **Progress → Your trophy room** to see 24 badges across bronze, silver, gold, and platinum tiers, eight training levels, XP, and progress toward their next badge. The existing workout completion screen celebrates newly earned badges, genuine PR improvements, and level-ups. It respects Reduce Motion and larger Dynamic Type sizes on iPhone 15.

The collection is calculated from completed, saved workout history using the same definitions as the web app (`js/client-achievements.js`). Finished workouts earn 100 XP, true PR improvements earn 50 XP, and each earned badge adds 100 XP. First exercise results establish a baseline; weight PRs must exceed an earlier positive weight, and bodyweight rep PRs must exceed earlier bodyweight reps. Warm-ups, timed recovery holds, unfinished workouts, and invalid/future dates cannot create PRs. Recovery sessions and cardio still count toward completed-workout milestones. Consistency uses Monday–Sunday weeks with at least one completed workout; it does not require training every day.

There is no new database table or push-notification pipeline. Synced history determines the same badge collection across devices; correcting/deleting a log recalculates its awards and XP. Completion celebration acknowledgements are account- and session-scoped on the device. Queued offline saves or incomplete/legacy history show a saved-workout message and defer awards until history can be refreshed. History pagination includes all pages with a stable row ID ordering and cannot mark legacy schema fallback data as complete for achievements.

Debug launch: `--achievements-audit`, optionally `--achievements-large-text` or `--achievements-empty`, uses local sample data only.

## iPhone compatibility

The iPhone app and widget extension require **iOS 17.0 or later**. This includes the base iPhone 15, iPhone 15 Plus, iPhone 15 Pro, iPhone 15 Pro Max, and later models; an iPhone Pro is not required. Keep this deployment target in both Debug and Release when building with newer Xcode versions. APIs introduced after iOS 17 must have an availability check and an iOS 17 fallback.

Workout generation runs on the device using the approved exercise library and does not require Apple Intelligence. The optional Apple Watch companion requires watchOS 10 or later; clients can use the iPhone app without a Watch. Health, widgets, and Live Activities are optional and do not block normal training when unavailable or disabled.

For compatibility checks, use the base iPhone 15 screen size, including larger Dynamic Type text, and exercise login, the client and coach home screens, workout generation, and the workout logger. Build with the iOS 17 deployment target and run on an iOS 17 device or simulator when available, as well as the current supported iOS runtime. A simulator running a newer OS checks layout and behavior on that runtime; it does not replace validation on iOS 17 or a physical iPhone.

## Open and run

1. Open `FWBCoach.xcodeproj` in Xcode.
2. Select the `FWBCoach` scheme and an iPhone or iPad.
3. Choose a development team for device builds if Xcode requests one.
4. Run.

Clients and coaches use the same credentials as the web app. The login role selector expresses intent; only a successful server role check opens coach tools. Client accounts retain their existing native screens and RLS restrictions. Coach saves use the same authenticated Edge Functions and database policies as the web coach app.

Coach workout drafts use a separate, per-coach local queue. They do not upload to the client remote-draft table or write client workouts to the coach’s Apple Health account. Network failures retain drafts; a resumed queue requires the same signed-in coach and a fresh server access check.

The client daily prompt appears once per account and local calendar day on Home, including restored sign-ins. Skip dismisses it for that day; Home always allows checking in or updating answers. Mood, energy, soreness, and sleep guide the recommendation. Ready clients keep the assigned workout; shorter sessions reduce explicit set counts; recovery uses an assigned recovery/mobility session when available or offers an easy generator setup. Clients review the suggestion and can keep their planned workout. Adjusted sessions have separate daily log identities and never rewrite the coach's program. Mood is stored compatibly in the existing check-in note; no schema migration is required. Gym attendance is an explicit, idempotent check-in and is shown as saved only after server confirmation.

Use `--daily-checkin-audit` for the DEBUG-only popup-to-workout flow, or `--daily-home-audit` for the Home check-in cards. These use sample data without live writes.

The DEBUG-only `--coach-workspace-audit` launch argument opens sample coach data without live account writes. Optional `--coach-audit-tab=clients`, `--coach-audit-tab=exercises`, and `--coach-audit-tab=account` select audit tabs. Coach auth, save contracts, revision conflicts, draft preservation, and preference mappings have automated coverage. Remote APNs delivery still requires the existing Apple push capability and server credentials; in-app alerts and a local test alert are available independently.

## TestFlight releases and error reporting

See [DEPLOYMENT.md](DEPLOYMENT.md) for the private GitHub repository setup, Apple signing credentials, Sentry configuration, and the automatic TestFlight workflow. Release credentials stay in GitHub Actions secrets and are excluded from source control.

The Sentry integration reports crashes and sanitized operation failures from configured release builds. Debug builds, tests, and UI audits disable reporting by default. It excludes user details, workout and health data, request contents, screenshots, and session replays.
