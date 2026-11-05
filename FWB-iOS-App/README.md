# FWB Training for iOS

Native SwiftUI app for Fitness with Benjamin. It connects to the same Supabase project as the existing web app, so iPhone, Android-browser, and desktop users share accounts, programs, and training data.

This repository ships only the native client **FWB Training** app, using the new bundle identifier `com.benjaminbenz.fwb` and App Store Connect app **6818409888** (**FWB Training Client**). This is a separate installation, not an update to the legacy coach bundle. Coach accounts cannot enter this app.

The website, client web app, shared backend migrations, and native **FWB Coach** (`com.benjaminbenz.fwbcoach`) belong to `fitnessgayz/benjaminbenz`. That repository publishes to the internal **FWB Coach Beta** group. This private repository publishes to the external **FWB Client Beta** group on its own app entry.

## Native milestone

- Native email/password login and password reset using the existing Supabase accounts
- Persistent Supabase session restoration
- Client login with server-verified account access; restricted coach-only surfaces remain protected by the authenticated `is_coach_admin` server policy
- Native dashboard, workout library, exercise logging, history, charts, records, substitutions, reminders, and rest timer
- Offline workout recovery plus automatic workout and readiness synchronization
- Daily readiness check-ins shared through the existing `client_check_ins` data used by the coach website
- First-visit daily mood prompt with Check in / Skip, followed by a planned, shorter, or recovery workout recommendation
- Home gym check-in and weekly attendance shared with the web app through `client_gym_checkins`
- Client **Home → Message coach**, with shared web/iOS conversation history, unread badges, and safe send retries
- Login app tour with Skip, account-specific Don't show this again, and replay from Settings → How to use the app
- Existing web app remains available at `benjaminbenz.com` for non-iPhone users

The Supabase Swift package is pinned to version `2.55.1`. Only the publishable client key is included in the app. Database authorization remains enforced by the existing Row Level Security policies; no service-role key is present in the iOS project. Sessions use Keychain on real devices and a simulator-only local store in development because unsigned Simulator builds do not receive Keychain entitlements.

## Generated recovery workouts

In **Workouts → Generate Workout → Generate Today’s Workout → Focus**, open **Mobility / flexibility / recovery** and choose **Upper body recovery**, **Lower body recovery**, or **Full body recovery**. Recovery sessions use Easy intensity and approved beginner bodyweight mobility/stretching movements, with at most two sets and short rests. Low-recovery daily check-ins start the generator with full-body recovery selected. Clients can review, swap, and open the generated session in the existing logger; timed holds keep their duration targets.

Exercise library requests opt into the existing recovery catalog with the request-scoped `x-fwb-recovery-catalog: 1` header. Approval and active filters remain in place, and unrelated requests do not receive the header. Strength generation continues to exclude recovery movements.

## Import workout history

In **Logs → Saved training logs → Import workout history CSV**, choose a Hevy or Fitbod export, or a compatible CSV from another workout app. Compatible files need a date column, an exercise name column, and at least one set result such as reps, weight, or duration. The importer previews the workout and set counts before saving, skips unsupported rows, and preserves existing sets on repeat imports. Files must be UTF-8 CSV and under 5 MB.

Weights with an explicit kg or lb header are converted as needed. For a plain `Weight` column, clients must select and confirm the file's weight unit. Imported sets appear in saved training logs; importing does not create gym visits or Community posts. Apple Health workouts appear below saved training logs when the client has enabled workout imports.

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

Clients use the same credentials as the client web app. The production session policy requires a server-verified client role on sign-in, restore, and refresh; coach accounts are signed out and directed to FWB Coach. Shared coach helper files and generic auth regression fixtures are not a shipping coach navigation entry point.

The client daily prompt appears once per account and local calendar day on Home, including restored sign-ins. Skip dismisses it for that day; Home always allows checking in or updating answers. Mood, energy, soreness, and sleep guide the recommendation. Ready clients keep the assigned workout; shorter sessions reduce explicit set counts; recovery uses an assigned recovery/mobility session when available or offers an easy generator setup. Clients review the suggestion and can keep their planned workout. Adjusted sessions have separate daily log identities and never rewrite the coach's program. Mood is stored compatibly in the existing check-in note; no schema migration is required. Gym attendance is an explicit, idempotent check-in and is shown as saved only after server confirmation.

Use `--daily-checkin-audit` for the DEBUG-only popup-to-workout flow, or `--daily-home-audit` for the Home check-in cards. These use sample data without live writes.

The DEBUG-only `--tutorial-audit` route opens the app tour without live writes. Remote APNs delivery requires the new client's Push Notifications capability, distribution profile, and shared backend bundle allowlist described in `DEPLOYMENT.md`.

## TestFlight releases and error reporting

See [DEPLOYMENT.md](DEPLOYMENT.md) for the private GitHub repository setup, Apple signing credentials, Sentry configuration, and the automatic TestFlight workflow. Release credentials stay in GitHub Actions secrets and are excluded from source control.

The Sentry integration reports crashes, Apple MetricKit hang diagnostics, and sanitized operation failures from configured release builds. Debug builds, tests, and UI audits disable reporting by default. It excludes user details, workout and health data, request contents, raw diagnostic attachments, screenshots, and session replays.
