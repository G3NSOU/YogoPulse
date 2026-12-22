#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
configuration="${1:-debug}"
case "$configuration" in debug|release) ;; *) echo 'Usage: build-app.sh [debug|release]' >&2; exit 2;; esac
if ! swift --version | grep -Eq 'Swift version 6\.4([. ]|$)'; then
  echo 'Apple Swift 6.4 is required.' >&2
  exit 1
fi
swift build --configuration "$configuration" --product YogoPulse
swift build --configuration "$configuration" --product yogopulse-cli
binary_dir="$(swift build --configuration "$configuration" --show-bin-path)"
app="$PWD/build/YogoPulse.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 755 "$binary_dir/YogoPulse" "$app/Contents/MacOS/YogoPulse"
install -m 755 "$binary_dir/yogopulse-cli" "$app/Contents/MacOS/yogopulse-cli"
install -m 644 Resources/Info.plist "$app/Contents/Info.plist"
actool_bin=""
if [[ -x /Applications/Xcode.app/Contents/Developer/usr/bin/actool ]]; then
  actool_bin="/Applications/Xcode.app/Contents/Developer/usr/bin/actool"
elif command -v actool >/dev/null 2>&1; then
  actool_bin="$(command -v actool)"
fi
if [[ -n "$actool_bin" && -d Resources/AppIcon.xcassets ]]; then
  partial_plist="$(mktemp "${TMPDIR:-/tmp}/yogo-actool-XXXXXX.plist")"
  "$actool_bin" Resources/AppIcon.xcassets \
    --compile "$app/Contents/Resources" \
    --app-icon AppIcon \
    --enable-on-demand-resources NO \
    --development-region en \
    --target-device mac \
    --minimum-deployment-target 15.0 \
    --platform macosx \
    --output-partial-info-plist "$partial_plist" >/dev/null
  rm -f "$partial_plist"
elif [[ -f Resources/AppIcon.icns ]]; then
  install -m 644 Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
fi
if [[ -d Resources/KeyboardAssets ]]; then
  rm -rf "$app/Contents/Resources/KeyboardAssets"
  cp -R Resources/KeyboardAssets "$app/Contents/Resources/KeyboardAssets"
fi
plutil -lint "$app/Contents/Info.plist"
sign_identity="${YOGO_SIGN_IDENTITY:-}"
sign_label=""
if [[ -n "$sign_identity" ]]; then
  sign_label="$sign_identity"
else
  detected_line="$(security find-identity -v -p codesigning 2>/dev/null | grep -E '"(YogoPulse|YogoControl) Local Dev"' | head -n 1 || true)"
  if [[ -n "$detected_line" ]]; then
    sign_identity="$(printf '%s\n' "$detected_line" | awk '{print $2}')"
    detected_name="$(printf '%s\n' "$detected_line" | sed -E 's/.*"([^"]+)".*/\1/')"
    sign_label="$detected_name ($sign_identity)"
  else
    echo 'Warning: Local dev signing certificate not found; falling back to ad-hoc signing (-).' >&2
    sign_identity="-"
    sign_label="ad-hoc (-)"
  fi
fi
printf 'Signing with: %s\n' "$sign_label"
codesign --force --sign "$sign_identity" "$app/Contents/MacOS/yogopulse-cli"
codesign --force --sign "$sign_identity" "$app"
codesign --verify --strict "$app/Contents/MacOS/yogopulse-cli"
codesign --verify --strict "$app"
printf 'App: %s\n' "$app"
