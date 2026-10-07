# FWB Training — Next iOS Update

This file tracks the client-facing scope planned for the next iOS update. The App Store version and build number should be assigned by the normal release workflow when the update is prepared for TestFlight.

## What's New

Clients can now follow a guided, on-screen app tour that explains where everything is and how to complete a workout. The tutorial is shown automatically after each login unless the client selects **Don't show this again**. Choosing **Skip** dismisses it for the current login only. The tutorial can always be replayed from **Settings → How to use the app**.

The workout walkthrough covers:

- Assigned workouts, **Generate today's workout**, **Build custom workout**, and cardio logging.
- How to add exercises and choose the number of exercises in a custom workout.
- The difference between **Straight sets**, **Superset**, and **Circuit** formats.
- How to enter weight, reps, and RIR, then log each set or round.
- How to use **Copy last round** and **Copy PR** when available.
- Why every set or round must be logged before the workout is complete.
- The difference between **Finish Later** and **Save & finish workout**.

The tutorial uses the current workout-card design and visual pointers to identify the exact controls a client should tap.

## App Review Notes

After signing in with the review client account, the tutorial appears automatically unless **Don't show this again** was previously selected for that account. It can also be opened manually from **Settings → How to use the app**. The tutorial is educational and does not require access to Apple Health.

## Release Verification

- Confirm the tutorial appears after every login by default for new and existing client accounts.
- Confirm **Skip** dismisses the tutorial for the current login and it returns after the next login.
- Confirm completing the tutorial dismisses it for the current login and it returns after the next login.
- Confirm **Don't show this again** requires confirmation and prevents future automatic appearances for that account.
- Confirm **Settings → How to use the app** always reopens the tutorial.
- Verify the Workouts walkthrough matches the current native workout cards and controls.
- Verify the Straight sets, Superset, and Circuit explanations are readable on supported iPhone sizes.
- Verify the final tutorial screen returns the client to the app normally.
- Run the Release build and automated tests before starting the TestFlight workflow.

## Preview Asset

The updated 45-second calendar and workout logging walkthrough is stored at `AppStore/Preview/FWB-client-calendar-logging-tutorial.mp4`. It is a captioned, silent illustration using sample data. It covers the six-tab navigation, planning a workout on a date, logging rounds, finishing a workout, finding it in the Saved logs calendar, and correcting a saved set. The reproducible source is in `AppStore/Preview/make-calendar-logging-tutorial.py` and `AppStore/Preview/encode-calendar-logging-tutorial.swift`.

The earlier walkthrough remains at `AppStore/Preview/FWB-client-workout-tutorial.mp4` for reference. Review the new video and the in-app tour together before release.
