# FWB Apple integrations

The iPhone app supports iOS 17+, its dedicated Watch app supports watchOS 10+, and its widget extension supports iOS 17+.

## Included

- Dedicated FWB Watch rest timer: persistent deadline, pause/resume/restart/clear, native scheduled background alerts and foreground wrist taps. Local Watch timers work without the phone. Phone-started timers synchronize through WatchConnectivity. The phone suppresses its scheduled alert only after the Watch confirms scheduling that exact timer revision.
- Watch workout companion: current exercise, next working set, editable weight/reps or timed duration, durable queued commands and duplicate-safe receipts. Set logging saves through the existing iPhone offline queue; keep the matching workout open on iPhone for pending Watch sets to finish syncing. Optional live heart rate uses a Watch workout session and discards that measurement session to avoid a duplicate Health workout.
- Lock Screen/Dynamic Island rest countdown, with exercise names hidden by default. Completed/expired timers are cleared. Widget workout titles require explicit opt-in and a selected/opened workout dated today; stale titles expire. No health readings are put in widget storage.
- Siri/App Shortcuts to open workouts and start a rest timer (1–3600 seconds).
- WorkoutKit running/cycling/swimming cardio-plan scheduling where the paired Watch supports the requested activity and goal. Permission, scheduling limits and readback are checked. FWB strength sets stay in the FWB Watch app.
- HealthKit opt-in reads: 30-day workouts, daily steps, sleep, resting heart rate, HRV SDNN and body weight, including charts/history. Missing readings stay missing; FWB-exported workouts are excluded; overlapping sleep samples are merged.
- Separate per-category consent to share selected Health readings with the existing authenticated FWB account service and coach. No category is enabled by default. Revocation deletes only imported values for that category; manual logs, measurements and Apple Health remain unchanged. Account changes invalidate pending results. Tests and previews use fixture readers/repositories and never query/upload real Health data.
- Web client Stats/Settings and coach Progress show consented information with date/source attribution and read-only access. Native coach features can use the same RLS-protected records.

Health refresh runs on app activation, explicit refresh and Health change observations. Settings → Apple Health now includes a default-off **Automatically import workouts** control. It requests HealthKit background delivery for completed workouts and registers observers during app launch for the matching, previously verified client session. Apple controls delivery; locked-device data protection, force-quit, connectivity and system scheduling can delay it. Opening FWB retries pending reads/uploads. Read access and account/coach sharing remain separate choices.

Imported workouts appear in **Logs → Apple Health workouts**, with date/type/source and available duration, active calories, distance and average heart rate. The local list covers the same last 30 days as Health settings; it does not become a manual FWB session or affect sets, PRs, achievements or coaching counts. Re-import uses stable HealthKit IDs and the existing transactional snapshot RPC. Full snapshots reconcile deletions within the window; no schema change is needed.

Concurrent deliveries are coalesced with a follow-up read using a fresh end time. A per-account pending flag contains no Health values and survives an offline read/upload. Observer deliveries finish once, after processing or a 20-second deadline; cancellation leaves the retry flag intact. Sign-out/account changes invalidate in-flight results and disable old background registration. Background activation never prompts for new permissions.

## Backend

Applied migration: `20260926002651_add_opt_in_apple_health_imports.sql` in the web repository. Tables: `client_apple_health_settings`, `client_apple_health_workouts`, `client_apple_health_daily`. RLS is enabled on all three. Direct client writes are revoked. Authenticated transactional RPCs verify expected owner ID and server-authenticated email, lock consent during imports/revocation, bound payloads, and reconcile queried categories only.

The Supabase advisor notes authenticated execution of the two SECURITY DEFINER RPCs. This is intentional: clients need those narrowly scoped functions but cannot directly write tables. Both use an empty search path, explicit identity checks and fixture-tested consent guards. [Advisor documentation](https://supabase.com/docs/guides/database/database-linter?lint=0029_authenticated_security_definer_function_executable).

## Release requirements

1. Register/sign `com.benjaminbenz.fwbcoach.watchkitapp` and `com.benjaminbenz.fwbcoach.widgets` with the existing team.
2. Enable HealthKit for iPhone/Watch, HealthKit Background Delivery for iPhone, and App Group `group.com.benjaminbenz.fwbcoach` for iPhone/widget. Regenerate the iPhone distribution profile to include the App Group and `com.apple.developer.healthkit.background-delivery` entitlement before archiving this version.
3. Keep build/marketing versions matched across all three targets. Update App Store privacy disclosures for the optional Health reading/sharing behavior.
4. Archive a signed build, distribute through TestFlight, and test on a physical paired iPhone/Watch: foreground/background/locked timers, haptics, notification permissions, connection loss/reconnect, account switch/logout, Health permissions and revoke/delete, live heart rate, WorkoutKit scheduling and widget/Live Activity expiration.

The code and unsigned builds do not themselves publish a new TestFlight version. Simulator tests cannot prove wrist haptics, sensor data or real-device delivery timing.

## Validation

- Combined iOS suite: 400 tests passed, including concurrent coach workspace work. A final installed-project run of 24 timer/sharing tests also passed, including the two added restart regression cases.
- Debug iOS/Watch/widget builds and unsigned Release device build pass.
- iPhone fixture UI smoke: read opt-in, explicit sharing confirmation, null metrics, card layout and cardio planner navigation.
- Watch fixture UI smoke: exercise/set display, weight changes, log-set action, prominent countdown, and pause preserving remaining time. Physical delivery/haptics remain release checks.
- PostgreSQL fixture tests cover opt-out rejection, cross-account access, coach read-only access, zero/null values, category-only reconciliation, revocation, stale upload rejection, bounds and invalid snapshots. No real user Health records were accessed or uploaded.

## Workout auto-import validation before release

On a physical iPhone paired with Apple Watch: select Workouts, grant Health read permission, enable automatic import, record an external workout, and confirm it appears once in Logs when Health finishes syncing. Repeat with FWB backgrounded, phone locked/unlocked, offline then foregrounded, rapid consecutive activities, a Health deletion, and an FWB-exported workout (excluded). Exercise sign-out/account switch during a sync and turn automatic import off. Verify coach/web imports occur only with the separate Workouts sharing consent. Simulator fixtures and tests cannot prove background wakeups or sensor delivery. Route permission is not requested. Detection alerts request notification permission only when the client enables the separate alert toggle.

## Optional detection notifications

Settings → Apple Health → **Notify me when a workout is detected** enables local iPhone alerts for newly completed workouts. Initial history is suppressed using the opt-in cutoff and known workout IDs. A single generic notification represents each detected batch and links to the most recent activity. The banner contains no workout measurements or route. Local account-scoped identifiers prevent repeats across refresh/relaunch; failed scheduling retries on a later sync. No APNs service or database change is required.

Notification taps select Logs and present the matching activity details without discarding retained navigation or an unfinished workout. The destination survives initial sign-in restoration, is discarded for another account/coach, and never provides Health data itself. Missing/deleted/unreadable workouts show an unavailable state. Opt-out, disabling workout reading, clearing the preview and account switching remove feature alerts without touching other notifications.

Before release, test notification permission allowed/denied, Focus/Scheduled Summary, a newly completed external workout, no alerts for the initial 30-day import, repeat refresh, background detection, cold-start tap, signed-out tap followed by matching sign-in, wrong-account tap, deleted workout and turning alerts off. The initial alert text is: “Workout detected” / “New activity is available in your FWB Training logs. Tap to view.”
