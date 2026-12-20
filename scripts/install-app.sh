#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

destination="/Applications/YogoControl.app"
if pgrep -f '^/Applications/YogoControl.app/Contents/MacOS/YogoControl$' >/dev/null; then
  echo "Quit YogoControl before updating its installed application." >&2
  exit 1
fi
if [[ -e "$destination" ]]; then
  bundle_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$destination/Contents/Info.plist")
  if [[ "$bundle_id" != "local.yogocontrol.dev" ]]; then
    echo "Unexpected application at $destination; refusing replacement." >&2
    exit 1
  fi
fi
scripts/build-app.sh "${1:-debug}"
ditto build/YogoControl.app "$destination"
codesign --verify --strict "$destination"
printf 'Installed: %s\n' "$destination"
