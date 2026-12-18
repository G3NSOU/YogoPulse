#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
configuration="${1:-debug}"
case "$configuration" in debug|release) ;; *) echo 'Usage: build-app.sh [debug|release]' >&2; exit 2;; esac
if ! swift --version | grep -Eq 'Swift version 6\.4([. ]|$)'; then
  echo 'Apple Swift 6.4 is required.' >&2
  exit 1
fi
swift build --configuration "$configuration" --product YogoControl
binary_dir="$(swift build --configuration "$configuration" --show-bin-path)"
app="$PWD/build/YogoControl.app"
mkdir -p "$app/Contents/MacOS"
install -m 755 "$binary_dir/YogoControl" "$app/Contents/MacOS/YogoControl"
install -m 644 Resources/Info.plist "$app/Contents/Info.plist"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
printf 'App: %s\n' "$app"
