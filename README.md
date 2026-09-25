# FWB Training for iOS

Native iOS app for Fitness with Benjamin, with Sentry error reporting and an automatic GitHub Actions / fastlane TestFlight workflow.

Open `FWB-iOS-App/FWBCoach.xcodeproj` in Xcode and select the `FWBCoach` scheme.

- [App overview](FWB-iOS-App/README.md)
- [Sentry, signing credentials, and TestFlight setup](FWB-iOS-App/DEPLOYMENT.md)

Keep this repository private. The release workflow runs simulator tests before signing trusted `main` builds, uploading Sentry debug symbols, and uploading the app to TestFlight. It uses GitHub repository secrets and works with GitHub Free; build usage beyond the account's included allowance can incur charges.

Sentry starts only when a valid project DSN is configured. Debug builds and tests disable reporting by default. Signing keys and Sentry upload tokens belong in GitHub secrets and must not be committed.
