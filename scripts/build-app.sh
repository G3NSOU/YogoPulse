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
swift build --configuration "$configuration" --product yogoctl
binary_dir="$(swift build --configuration "$configuration" --show-bin-path)"
app="$PWD/build/YogoControl.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 755 "$binary_dir/YogoControl" "$app/Contents/MacOS/YogoControl"
install -m 755 "$binary_dir/yogoctl" "$app/Contents/MacOS/yogoctl"
install -m 644 Resources/Info.plist "$app/Contents/Info.plist"
if [[ -f Resources/AppIcon.icns ]]; then
  install -m 644 Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
fi
plutil -lint "$app/Contents/Info.plist"
sign_identity="${YOGO_SIGN_IDENTITY:-}"
sign_label=""
if [[ -n "$sign_identity" ]]; then
  sign_label="$sign_identity"
else
  detected_line="$(security find-identity -v -p codesigning 2>/dev/null | grep '"YogoControl Local Dev"' | head -n 1 || true)"
  if [[ -n "$detected_line" ]]; then
    sign_identity="$(printf '%s\n' "$detected_line" | awk '{print $2}')"
    sign_label="YogoControl Local Dev ($sign_identity)"
  else
    echo 'Warning: "YogoControl Local Dev" certificate not found; falling back to ad-hoc signing (-).' >&2
    sign_identity="-"
    sign_label="ad-hoc (-)"
  fi
fi
printf 'Signing with: %s\n' "$sign_label"
codesign --force --sign "$sign_identity" "$app/Contents/MacOS/yogoctl"
codesign --force --sign "$sign_identity" "$app"
codesign --verify --strict "$app/Contents/MacOS/yogoctl"
codesign --verify --strict "$app"
printf 'App: %s\n' "$app"
