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

Health refresh runs on app activation, explicit refresh and change observations while the process is alive. This is not a continuous or terminated-app background sync guarantee.

## Backend

Applied migration: `20260926002651_add_opt_in_apple_health_imports.sql` in the web repository. Tables: `client_apple_health_settings`, `client_apple_health_workouts`, `client_apple_health_daily`. RLS is enabled on all three. Direct client writes are revoked. Authenticated transactional RPCs verify expected owner ID and server-authenticated email, lock consent during imports/revocation, bound payloads, and reconcile queried categories only.

The Supabase advisor notes authenticated execution of the two SECURITY DEFINER RPCs. This is intentional: clients need those narrowly scoped functions but cannot directly write tables. Both use an empty search path, explicit identity checks and fixture-tested consent guards. [Advisor documentation](https://supabase.com/docs/guides/database/database-linter?lint=0029_authenticated_security_definer_function_executable).

## Release requirements

1. Register/sign `com.benjaminbenz.fwbcoach.watchkitapp` and `com.benjaminbenz.fwbcoach.widgets` with the existing team.
2. Enable HealthKit for iPhone/Watch and App Group `group.com.benjaminbenz.fwbcoach` for iPhone/widget. Regenerate the existing manual iPhone distribution profile to include the App Group; the old profile will not include it.
3. Keep build/marketing versions matched across all three targets. Update App Store privacy disclosures for the optional Health reading/sharing behavior.
4. Archive a signed build, distribute through TestFlight, and test on a physical paired iPhone/Watch: foreground/background/locked timers, haptics, notification permissions, connection loss/reconnect, account switch/logout, Health permissions and revoke/delete, live heart rate, WorkoutKit scheduling and widget/Live Activity expiration.

The code and unsigned builds do not themselves publish a new TestFlight version. Simulator tests cannot prove wrist haptics, sensor data or real-device delivery timing.

## Validation

- Combined iOS suite: 400 tests passed, including concurrent coach workspace work. A final installed-project run of 24 timer/sharing tests also passed, including the two added restart regression cases.
- Debug iOS/Watch/widget builds and unsigned Release device build pass.
- iPhone fixture UI smoke: read opt-in, explicit sharing confirmation, null metrics, card layout and cardio planner navigation.
- Watch fixture UI smoke: exercise/set display, weight changes, log-set action, prominent countdown, and pause preserving remaining time. Physical delivery/haptics remain release checks.
- PostgreSQL fixture tests cover opt-out rejection, cross-account access, coach read-only access, zero/null values, category-only reconciliation, revocation, stale upload rejection, bounds and invalid snapshots. No real user Health records were accessed or uploaded.
