# Client iOS release baseline

The user reported that the current TestFlight app on 2026-10-04 is **100.31.1 (1047.1.0)**. Treat this as the minimum known deployed build, not a permanent latest-build claim.

Before changing or releasing this app, fetch `origin/main` and check its version and commit against the latest TestFlight build. Do not implement or upload from an older local checkout. Before uploading, verify the exact source commit, marketing version, and build number that the release workflow will use; after uploading, confirm the exact TestFlight build. If the current TestFlight state cannot be checked, ask for it rather than assuming that this recorded number is still current.
