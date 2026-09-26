#!/usr/bin/env bash
set -euo pipefail

# Fastlane's ensure block handles normal failures. This also runs when GitHub
# cancels a job after credentials have been materialized.
test "${GITHUB_ACTIONS:-}" = true
test -n "${RUNNER_TEMP:?RUNNER_TEMP is required}"
test -n "${GITHUB_WORKSPACE:?GITHUB_WORKSPACE is required}"
signing_directory="$RUNNER_TEMP/fwb-signing"
cleanup_status=0
python3 - "$signing_directory" <<'PY' || cleanup_status=1
import json
import pathlib
import re
import subprocess
import sys

directory = pathlib.Path(sys.argv[1])
errors = []

def manifest(name):
    try:
        value = json.loads((directory / name).read_text())
        if not isinstance(value, list) or not all(isinstance(item, str) for item in value):
            raise ValueError("Invalid manifest")
        return value
    except FileNotFoundError:
        return None
    except (OSError, ValueError):
        errors.append(name)
        return None

keychains = manifest("old-keychains.json")
if keychains is not None:
    try:
        subprocess.run(["security", "list-keychains", "-d", "user", "-s", *keychains], capture_output=True, check=True, timeout=15)
    except (OSError, subprocess.SubprocessError):
        errors.append("restoring the keychain search list")
roots = [pathlib.Path.home() / suffix for suffix in (
    "Library/Developer/Xcode/UserData/Provisioning Profiles", "Library/MobileDevice/Provisioning Profiles")]
for entry in manifest("installed-profiles.json") or []:
    path = pathlib.Path(entry)
    if path.parent in roots and re.fullmatch(r"[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}\.mobileprovision", path.name):
        try:
            path.unlink(missing_ok=True)
        except OSError:
            errors.append("removing an installed profile")
    else:
        errors.append("an invalid installed-profile path")
if errors:
    print("Signing cleanup incomplete: " + ", ".join(errors), file=sys.stderr)
    raise SystemExit(1)
PY
if [[ -f "$signing_directory/release.keychain-db" ]]; then
  if ! security delete-keychain "$signing_directory/release.keychain-db" >/dev/null 2>&1; then
    printf '%s\n' 'Signing cleanup incomplete: deleting the temporary keychain.' >&2
    cleanup_status=1
  fi
fi
if ! rm -rf "$GITHUB_WORKSPACE/FWB-iOS-App/build"; then
  cleanup_status=1
fi
if [[ "$cleanup_status" -eq 0 ]]; then
  if ! rm -rf "$signing_directory"; then
    cleanup_status=1
  fi
else
  printf '%s\n' 'Signing cleanup incomplete: retained cleanup state for retry.' >&2
fi
exit "$cleanup_status"
