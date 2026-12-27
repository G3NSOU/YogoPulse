#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

configuration="debug"
restart=0
for arg in "$@"; do
  case "$arg" in
    debug|release) configuration="$arg" ;;
    --restart) restart=1 ;;
    *)
      echo "Usage: install-app.sh [debug|release] [--restart]" >&2
      exit 2
      ;;
  esac
done

destination="/Applications/YogoPulse.app"
process_pattern='/YogoPulse\.app/Contents/MacOS/YogoPulse$'
installed_pattern='^/Applications/YogoPulse\.app/Contents/MacOS/YogoPulse$'

if pgrep -f "$process_pattern" >/dev/null 2>&1; then
  if [[ "$restart" -ne 1 ]]; then
    echo "Quit YogoPulse before updating its installed application (or pass --restart)." >&2
    exit 1
  fi
  echo "Gracefully quitting running YogoPulse instances..."
  osascript -e 'tell application id "local.yogopulse.app" to quit' >/dev/null 2>&1 || true
  for _ in $(seq 1 10); do
    if ! pgrep -f "$process_pattern" >/dev/null 2>&1; then
      break
    fi
    sleep 0.5
  done
  if pgrep -f "$process_pattern" >/dev/null 2>&1; then
    echo "Sending SIGTERM to remaining YogoPulse instances..."
    pkill -TERM -f "$process_pattern" || true
    for _ in $(seq 1 4); do
      if ! pgrep -f "$process_pattern" >/dev/null 2>&1; then
        break
      fi
      sleep 0.5
    done
  fi
  if pgrep -f "$process_pattern" >/dev/null 2>&1; then
    echo "YogoPulse is still running; refusing forced kill or replacement." >&2
    exit 1
  fi
fi

if [[ -e "$destination" ]]; then
  bundle_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$destination/Contents/Info.plist")
  if [[ "$bundle_id" != "local.yogopulse.app" ]]; then
    echo "Unexpected application at $destination; refusing replacement." >&2
    exit 1
  fi
fi

scripts/build-app.sh "$configuration"
rm -rf "$destination"
ditto build/YogoPulse.app "$destination"

# Unregister the intermediate build/YogoPulse.app from LaunchServices so macOS
# Privacy Center / System Settings always resolves the canonical /Applications bundle.
lsregister="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [[ -x "$lsregister" ]]; then
  "$lsregister" -u "$PWD/build/YogoPulse.app" >/dev/null 2>&1 || true
fi

# Force macOS LaunchServices & Finder/Dock/Privacy icon caches to pick up Assets.car & AppIcon.icns.
touch "$destination" "$destination/Contents/Info.plist"
for icon_file in "$destination/Contents/Resources/Assets.car" "$destination/Contents/Resources/AppIcon.icns"; do
  if [[ -f "$icon_file" ]]; then
    touch "$icon_file"
  fi
done
if [[ -x "$lsregister" ]]; then
  "$lsregister" -f "$destination" >/dev/null 2>&1 || true
fi

codesign --verify --strict "$destination"
codesign --verify --strict "$destination/Contents/MacOS/yogopulse-cli"
cli_link_dir="$HOME/.local/bin"
cli_link="$cli_link_dir/yogopulse-cli"
mkdir -p "$cli_link_dir"
ln -sfn "$destination/Contents/MacOS/yogopulse-cli" "$cli_link"
printf 'Installed: %s\n' "$destination"
printf 'Linked CLI: %s\n' "$cli_link"
codesign -dvv "$destination" 2>&1 | grep -E '^(Identifier|Authority|Signature)=' || true

if [[ "$restart" -eq 1 ]]; then
  open "$destination"
  sleep 1
  if ! pgrep -f "$installed_pattern" >/dev/null 2>&1; then
    echo "Failed to confirm launched app at $destination." >&2
    exit 1
  fi
  printf 'Launched: %s\n' "$destination"
fi
