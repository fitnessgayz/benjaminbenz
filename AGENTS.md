# Client iOS release baseline

The user showed the current TestFlight app on 2026-10-10 as **100.33.1 (1172.1.0)**. Treat this as the latest known build on that date, not a permanent latest-build claim.

Before changing or releasing this app, fetch `origin/main` and check its version and commit against the latest TestFlight build. Do not implement or upload from an older local checkout. Before uploading, verify the exact source commit, marketing version, and build number that the release workflow will use; after uploading, confirm the exact TestFlight build. If the current TestFlight state cannot be checked, ask for it rather than assuming that this recorded number is still current.

# Ask the user for their current version

Before making changes to this app in a future task, ask the user which version they are currently using and wait for their answer. If the version has already been provided in the conversation, use it.
