# TestFlight and Sentry setup

The iOS workflow tests pull requests and pushes to `main`. After tests pass on `main`, it automatically signs and uploads a TestFlight build and enables email notification for external testers after Apple approves the build. A manual **Run workflow** action on `main` can also start a release. It uploads the matching dSYM files to Sentry. Signing credentials and the Sentry upload token live in GitHub **repository secrets**. This setup works with GitHub Free and does not use a GitHub deployment environment.

This guide prepares the new client app. Its Apple app entry is **FWB Training Client**, app ID **6818409888**. The legacy app ID **6804362327** and `com.benjaminbenz.fwbcoach` are reserved for the coach app released from `fitnessgayz/benjaminbenz`.

## Bundle cutover status (October 1, 2026)

The new iPhone bundle and Apple app entry are registered. The old client repository workflow is temporarily disabled to prevent further uploads to the coach app. Keep it disabled until all of the following are verified:

- The Watch and Widgets IDs and App Group are registered; the App Group is assigned to the new iPhone and Widgets IDs.
- All three profiles are generated with the existing distribution identity: **FWB Client iPhone App Store 2026**, **FWB Client Watch App Store 2026**, and **FWB Client Widgets App Store 2026** (expiry August 23, 2027). The owner downloaded them; all three exact bundle/capability/certificate checks passed, and the private repository's three profile secrets were replaced on October 1, 2026. The public coach signing secrets were not changed.
- The owner-created dedicated **App Manager Team API key** is validated and installed only in the private client repository. The previous Developer key remains unchanged for the paused coach workflow.
- The empty automatic internal prerequisite group **FWB Client Build Processing** and external **FWB Client Beta** group are created. Public links remain disabled; no testers are silently migrated or invited. The original review contact and existing client demo login were copied into the new client app with explicit owner approval, and required beta review fields are complete. Private contact and credential values are not recorded in the repository.
- The shared backend's APNs bundle allowlist for `com.benjaminbenz.fwb` is deployed and recorded in the web/coach repository (PR #3); ownership and private function privileges were verified unchanged.
- Re-enable the private workflow, dispatch one release, and verify processing, beta review, and group assignment. Old coach-app testers are not automatically migrated or invited.

| App setting | Value |
| --- | --- |
| Bundle identifier | `com.benjaminbenz.fwb` |
| Marketing version | `100.33.1` (current external beta version; subsequent uploads increase the build number) |
| Apple Watch bundle identifier | `com.benjaminbenz.fwb.watchkitapp` |
| Widgets bundle identifier | `com.benjaminbenz.fwb.widgets` |
| Shared App Group | `group.com.benjaminbenz.fwb` |
| Authoritative Xcode version / baseline build | `100.33.1` / `1172.1.0` |
| Apple Developer team | `5Q4FU299QH` |
| Xcode project / scheme | `FWB-iOS-App/FWBCoach.xcodeproj` / `FWBCoach` |
| Release workflow | `.github/workflows/ios.yml` |
| Release branch | `main` |
| Sentry environment in CI | `testflight` |

You need a private GitHub repository with a `main` branch and admin access, an active Apple Developer membership with access to this app, and a Sentry organization/project. GitHub Free supports this repository-secret setup. Private-repository runs still use the account's included Actions minutes and storage; review the existing usage/budget before running macOS builds. See [GitHub Actions billing](https://docs.github.com/en/billing/concepts/product-billing/github-actions).

Choose the intended **private** repository and verify its visibility in GitHub **before any push**. The existing `fitnessgayz/benjaminbenz` repository is public and hosts the website; do not change its visibility or use it as the release destination without the owner's decision. A standalone private iOS repository must retain `FWB-iOS-App/`, `scripts/ios/`, and `.github/workflows/ios.yml` at those same paths.

On your Mac, have Python 3.9 or newer and the [GitHub CLI](https://cli.github.com/) installed and signed in with `gh auth login`. The setup helper does not install tools, create accounts, change repository visibility, or start a release.

Keep the `.p8`, `.p12`, three provisioning profiles, and passwords outside the checkout, with access limited to you. Keep recovery copies in your password manager or another private store. Enter credentials directly in your own Terminal when prompted; do not paste them into chat, issue comments, or a committed configuration file.

## 1. Get the Apple upload key

1. Open App Store Connect → **Users and Access → Integrations → App Store Connect API**. If API access is unavailable, the Account Holder must request it.
2. Under **Team Keys**, have an Account Holder or Admin generate a dedicated key, such as `FWB Client GitHub TestFlight`, with the **App Manager** role. Apple team keys apply across the account's apps; they cannot be restricted to this one app. The owner must approve this access and create/download the key personally.
3. Record the **Key ID** and **Issuer ID**, then download the `.p8` private key. Apple allows the private key download only once. Retain that file privately. Use a team key, not an individual key, for this Issuer ID setup. See Apple's [API access guide](https://developer.apple.com/help/app-store-connect/get-started/app-store-connect-api) and [key creation guide](https://developer.apple.com/documentation/AppStoreConnectAPI/creating-api-keys-for-app-store-connect-api).

A Developer key can upload, but this pipeline also updates beta metadata, assigns the processed build to an external group, and requests beta review. Those steps require App Manager access; Admin is unnecessary. See [Fastlane's role requirements](https://docs.fastlane.tools/actions/pilot/#role-for-app-store-connect-user).

## 2. Export the signing identity and create three profiles

The upload key authenticates to App Store Connect. The signing identity below signs the app; both are needed.

1. In Xcode → **Settings → Accounts**, select your Apple account and team `5Q4FU299QH`, then **Manage Certificates**. Reuse a valid **Apple Distribution** identity if you have its private key. Otherwise create a local Apple Distribution certificate using the `+` control, if your team permissions allow it.
2. Open **Keychain Access → login → My Certificates**. Find the Apple Distribution certificate for this team and expand it to verify that its private key is present. Export the signing identity as a password-protected `.p12`, including the private key. Choose a strong password and retain it privately. A downloaded `.cer` alone, or a cloud-managed certificate without a local private key, is insufficient. See Apple's [signing-certificate export guidance](https://developer.apple.com/documentation/xcode/sharing-your-teams-signing-certificates).
3. In Apple Developer → **Certificates, Identifiers & Profiles**, select team `5Q4FU299QH`. Under **Identifiers**, confirm the three explicit App IDs in the table below. Reuse existing IDs. For either missing companion ID, press `+` → **App IDs** → **App**, enter its description and exact explicit bundle identifier, select its required capabilities, then **Continue → Register**. Do not create another App Store Connect app record. See [Apple's App ID instructions](https://developer.apple.com/help/account/identifiers/register-an-app-id/).
4. Under **Identifiers**, select **App Groups**. Reuse `group.com.benjaminbenz.fwb` if it exists; otherwise press `+` → **App Groups**, enter a description and that exact identifier, then **Continue → Register**. See [Apple's App Group instructions](https://developer.apple.com/help/account/identifiers/register-an-app-group/).
5. Return to **Identifiers → App IDs**. Open the iPhone ID, enable **HealthKit**, **App Groups**, and **Push Notifications**, then use **Configure/Edit** beside App Groups to select `group.com.benjaminbenz.fwb`; save the configuration and App ID. Open the Widgets ID, enable **App Groups**, assign the same group, and save. Open the Watch ID, enable **HealthKit**, and save. The Watch target does not require App Groups; Widgets does not require HealthKit or Push Notifications. See [Apple's capability instructions](https://developer.apple.com/help/account/identifiers/enable-app-capabilities/).

| Target | Explicit App ID | Required capabilities |
| --- | --- | --- |
| iPhone app | `com.benjaminbenz.fwb` | HealthKit; Push Notifications; App Groups → `group.com.benjaminbenz.fwb` |
| Apple Watch app | `com.benjaminbenz.fwb.watchkitapp` | HealthKit |
| Widgets extension | `com.benjaminbenz.fwb.widgets` | App Groups → `group.com.benjaminbenz.fwb` |

6. Under **Profiles**, press `+` and choose **App Store Connect** under Distribution. Choose the iPhone App ID and the **same Apple Distribution certificate exported into your `.p12`**, name the profile (for example, `FWB iPhone App Store`), and **Generate → Download**. Repeat for Watch (`FWB Watch App Store`) and Widgets (`FWB Widgets App Store`), selecting their exact App IDs and the same certificate. Keep all three `.mobileprovision` files outside the repository. Use App Store Connect profiles, not Development, Ad Hoc, or Enterprise. See [Apple's profile instructions](https://developer.apple.com/help/account/provisioning-profiles/create-an-app-store-provisioning-profile).

Regenerate the iPhone profile after enabling Push Notifications or changing App Groups; an older profile cannot sign the current app. The checked-in iPhone entitlements request `aps-environment`, and an App Store Connect profile must include its production push entitlement.

The helper checks each profile's exact app and team, expiry, distribution type, required capabilities, and embedded distribution certificate's team, type, and validity dates. It also requires all three profiles to use the same certificate. These are local metadata checks; the signing job checks that the existing `.p12` password/private key matches that certificate. If a certificate expires or capabilities change, [regenerate the affected profiles](https://developer.apple.com/help/account/provisioning-profiles/edit-download-or-delete-profiles) and replace the corresponding GitHub secrets.

## 3. Prepare the Sentry project

1. In Sentry, select the intended organization and create or choose an **Apple / iOS** project for this app. Record the organization and project **slugs**, not their display names.
2. Open **Project Settings → Client Keys (DSN)** and copy the modern public DSN exactly, including its regional ingest hostname. This is the app's event destination and is embedded in the app; it is different from the private upload token. See [Sentry's DSN guide](https://www.sentry.help/en/articles/13964441-what-is-a-sentry-dsn).
3. In organization **Settings → Auth Tokens**, create a dedicated organization token for CI, such as `FWB iOS symbols`, with the organization CI scope `org:ci`. Retain the token privately. This scope supports CI/deployment uploads; do not grant unrelated administrative permissions. If your installation uses internal integrations instead, an organization Manager/Admin can follow Sentry's [internal token instructions](https://docs.sentry.io/api/guides/create-auth-token/) with the permissions required for debug-information uploads. See [Sentry's scope reference](https://docs.sentry.io/api/permissions/).
4. Keep the service URL at `https://sentry.io` for standard Sentry SaaS. Use your own service base URL only for a different Sentry installation. Do not substitute the DSN's ingest hostname for this URL.
5. In the project's **Security & Privacy** settings, enable **Prevent Storing of IP Addresses**. Under **Data Scrubbing → Additional Sensitive Fields**, add these names, one per line, preserving any existing entries:

   ```text
   city
   subdivision
   region
   country_code
   ip_address
   ```

   Allow **5–15 minutes** for Sentry to apply the change. Scrubbing affects future stored events only; it does not remove location information from events already stored. Review a newly received event during the verification below before sharing the build broadly. See [Sentry's IP geolocation instructions](https://www.sentry.help/en/articles/13964201-can-i-disable-ip-geolocation-for-gdpr-compliance).

Only dSYM files are uploaded by this workflow; source bundles are not included. `SENTRY_AUTH_TOKEN` is available to CI, never embedded in the app.

## 4. Provision repository settings from your Mac

Use GitHub → repository **Settings → Secrets and variables → Actions** for release credentials. The workflow enforces tests, private-repository checks, and the trusted `main` branch directly; no GitHub deployment environment needs to be created.

All commands below run from the repository root. Replace `OWNER/REPO` with the intended private repository. The default/dry-run command is offline, reads no credential files, and lists names only:

```sh
python3 scripts/ios/configure-release-secrets.py --dry-run
python3 scripts/ios/configure-release-secrets.py --check --repo OWNER/REPO
python3 scripts/ios/configure-release-secrets.py --apply --repo OWNER/REPO
```

`--check` verifies repository privacy, admin access, and the `main` branch without changing anything. `--apply` asks for file paths and hidden secret input in your local Terminal, validates everything it can locally, rechecks GitHub access, and uploads the settings below. It does not trigger the workflow.

| Repository secret | Enter locally |
| --- | --- |
| `ASC_KEY_ID` | Team API key's Key ID |
| `ASC_ISSUER_ID` | Team API Issuer ID |
| `ASC_PRIVATE_KEY_P8_BASE64` | Path to the downloaded `.p8`; helper encodes it |
| `IOS_DISTRIBUTION_P12_BASE64` | Path to the exported identity; helper encodes it |
| `IOS_DISTRIBUTION_P12_PASSWORD` | The export password, using hidden input |
| `IOS_PROVISIONING_PROFILE_BASE64` | Path to the iPhone App Store Connect profile, with HealthKit and the App Group; helper encodes it |
| `IOS_WATCH_PROVISIONING_PROFILE_BASE64` | Path to the Watch App Store Connect profile, with HealthKit; helper encodes it |
| `IOS_WIDGETS_PROVISIONING_PROFILE_BASE64` | Path to the Widgets App Store Connect profile, with the App Group; helper encodes it |
| `SENTRY_AUTH_TOKEN` | The dedicated Sentry CI token, using hidden input |

| Repository variable | Enter locally |
| --- | --- |
| `SENTRY_DSN` | The project's public DSN |
| `SENTRY_ORG` | Organization slug |
| `SENTRY_PROJECT` | Project slug |
| `SENTRY_URL` | Optional service URL; defaults to `https://sentry.io` |

These appear in GitHub → repository **Settings → Secrets and variables → Actions** and are read directly by the deployment job. CI fixes the Sentry event label `SENTRY_ENVIRONMENT` to `testflight`; there is no repository variable to configure for it. This Sentry label is independent of GitHub deployment environments.

The helper sends values to [`gh secret set`](https://cli.github.com/manual/gh_secret_set) and [`gh variable set`](https://cli.github.com/manual/gh_variable_set) through standard input. It does not put values in arguments or write a plaintext intermediate file. CLI output is suppressed, and progress displays setting names only. GitHub CLI encrypts secrets before uploading. Base64 is just the binary-file transport format; the helper enforces GitHub's [48 KB secret limit](https://docs.github.com/en/actions/reference/security/secrets) after encoding.

To update only the three profiles, retaining the existing upload key, signing identity, password, and Sentry settings:

```sh
python3 scripts/ios/configure-release-secrets.py --dry-run --component profiles
python3 scripts/ios/configure-release-secrets.py --apply --component profiles --repo OWNER/REPO
```

The profiles component prompts only for the three `.mobileprovision` paths and validates all three before the first upload. Generate them using the distribution certificate already stored in `IOS_DISTRIBUTION_P12_BASE64`; no `.p8`, `.p12`, or password is requested. This operation does not start a release. If the signing identity itself changed, update the entire Apple component instead:

```sh
python3 scripts/ios/configure-release-secrets.py --apply --component apple --repo OWNER/REPO
python3 scripts/ios/configure-release-secrets.py --apply --component sentry --repo OWNER/REPO
```

A failed upload may have updated earlier settings; rerun the selected component once access is fixed. The helper deliberately does not print raw CLI errors containing possible credentials. Use GitHub's settings page to confirm the names and update times; saved secret values cannot be read back.

## 5. Run the release and enable external client distribution

After completing the cutover checklist and re-enabling the workflow, pushes to `main` automatically run unsigned checks and then sign and upload a TestFlight build if tests pass. You can also use GitHub **Actions → iOS TestFlight → Run workflow**, choosing `main`, to start a release manually. Pull requests run unsigned checks only. Signed uploads run only for `fitnessgayz/fwb-ios`'s trusted `main` branch after the release job verifies that the repository is still private. Both release paths enable Apple's email notification for external testers after approval.

Xcode and the release guard share the authoritative baseline `100.33.1 (1172.1.0)` for the iPhone, Watch, and Widgets targets. CI refuses to archive if any target drifts from that pairing. After validation, CI queries App Store Connect and derives a unique higher build number, so the first upload after build `1172.1.0` is at least `1172.1.1`. Build `1172.1.0` was uploaded under `100.33.1` on October 9, 2026. Update the constants in `fastlane/release_support.rb`, every Xcode target, and this table together only when intentionally moving to a new release line. Avoid manually uploading the same build number while CI is running.

In App Store Connect, open the existing app → **TestFlight** and wait for Apple's processing. Address any export-compliance or account-agreement questions there. A successful upload does not itself invite every tester.

Create the external **FWB Client Beta** group on the new client app, not on the legacy coach app. If Apple first requires an internal group, create a client build-processing group without adding testers. Supply beta review contact and dedicated review credentials privately in App Store Connect. The workflow waits up to one hour for processing, assigns the exact build to the external group, requests beta review, and enables Apple's tester email after approval. Apple's approval remains required before external testers can install; this does not publish to the public App Store. See Apple's [TestFlight overview](https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview/).

## 6. Verify diagnostics and update the privacy disclosure

The native integration starts in configured Release builds. With no valid DSN it remains inactive. Debug builds are inactive by default; tests, previews, and UI audit runs never send events. There is no new in-app opt-in switch.

Configured builds report crashes and selected terminal failures using fixed operation names and failure categories. The sanitizer removes raw error messages, user identity, requests, breadcrumbs, arbitrary context/tags, local variables, and source context. Account emails, HealthKit values, readiness/PAR-Q answers, and workout/nutrition contents are not intentionally attached. A 10% sample of app start, automatic screen load, and Settings tap-to-screen traces is enabled, with fixed screen names and stripped span descriptions, tags, and data. Settings transactions measure the interval from tapping a Settings row until its destination appears; they use only a fixed destination code. Network tracing, automatic user interaction tracing, profiling, replay, screenshots, view hierarchy, sessions, logs, metrics, and attachments are disabled. Build identifiers, stack addresses, and selected OS/device metadata remain for diagnosis.

For a controlled local verification:

1. Build Debug with Xcode build settings `SENTRY_DSN` set to the public project DSN and `SENTRY_ENVIRONMENT` set to `development`.
2. In **Edit Scheme → Run → Arguments → Environment Variables**, temporarily add `SENTRY_ENABLE_DEBUG=1` and `SENTRY_SMOKE_TEST=1`.
3. Run the normal app, without the UI audit launch option. It sends one fixed `integration.verification` error; it does not intentionally crash.
4. Confirm the event arrives in the intended Sentry project with the expected environment and release `com.benjaminbenz.fwb@VERSION+BUILD`. Inspect the event data for unexpected personal/health/workout content. Remove both scheme environment variables after the check.
5. For the CI build, confirm the workflow's symbol-upload step succeeded and Sentry shows the corresponding debug files. A smoke event verifies delivery; a real crash stack from that exact build verifies crash collection and symbolication. Do not deliberately crash a tester's active workout.

Before distributing configured diagnostics, review the published privacy policy and App Store Connect **App Privacy** answers for crash data and other diagnostics used for app functionality, including Sentry as a third-party processor. The app manifest declares those categories as not linked to identity and not used for tracking; ensure the actual service settings and disclosures remain consistent. A privacy manifest does not replace the questionnaire or policy. See Apple's [App Privacy instructions](https://developer.apple.com/help/app-store-connect/manage-app-information/manage-app-privacy). TestFlight also has its own [crash-report sharing behavior](https://developer.apple.com/documentation/xcode/acquiring-crash-reports-and-diagnostic-logs), independent of this Sentry integration.

## Troubleshooting and renewal

| Symptom | Check |
| --- | --- |
| Helper cannot verify access | Correct private `OWNER/REPO`, GitHub CLI login, repository admin permission, and existing `main` branch |
| No signing identity / failed import | `.p12` includes the private key, password is correct, and the certificate is valid |
| Provisioning profile mismatch | All three profile secrets exist; each has its exact bundle ID, team, App Store type, capabilities from the table above, and valid expiry; all use the distribution certificate in the stored `.p12` |
| iPhone profile lacks App Groups | Enable and assign the shared group to the iPhone App ID, regenerate its App Store profile, and update the three profiles with `--component profiles` |
| Upload authorization failure | Team API Key ID/Issuer ID pair, original `.p8`, role, active membership, and outstanding Apple agreements |
| Build missing from tester's app | Apple processing/compliance complete, correct internal group/build assignment, and accepted tester invitation |
| Sentry symbol upload fails | Token is valid, organization/project slugs match the DSN project, service URL is correct, and token permits CI uploads |
| No local smoke event | Build has a valid DSN, both temporary Run variables are set, and this is a normal launch rather than a test/UI audit |

Rotate credentials by creating replacements in the owning service, rerunning the relevant helper component, and verifying a build before retiring the previous credentials. For a known compromised credential, revoke it promptly and replace it before the next release. No Apple certificate or key is revoked by the helper.

The helper's offline safety checks can be rerun with:

```sh
python3 scripts/ios/configure-release-secrets.py --self-test
```
