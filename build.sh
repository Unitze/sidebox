#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
work=$(mktemp -d "${TMPDIR:-/tmp}/sidebox-build.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
app="$work/Sidebox.app"
root="$app/Contents"
mkdir -p "$root/MacOS" "$root/Resources"
cp Scripts/{browser.js,music.js,usage.cjs,claude-link.cjs,Guide.txt} Artwork/Sidebox.icns LICENSE "$root/Resources/"
cp Info.plist "$root/"
flags=(-module-cache-path /private/tmp/sidebox-swift-cache -target arm64-apple-macos14.0 -parse-as-library -module-name Sidebox)
if [[ -n "${SPARKLE_ROOT:-}" ]]; then
  test -f "$SPARKLE_ROOT/Sparkle.framework/Sparkle"
  flags+=(-D DISTRIBUTION -O -whole-module-optimization -F "$SPARKLE_ROOT" -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks)
  framework="$root/Frameworks/Sparkle.framework"
  mkdir -p "$framework"
  rsync -a --exclude=Headers --exclude=PrivateHeaders --exclude=Modules "$SPARKLE_ROOT/Sparkle.framework/" "$framework/"
  cp "$SPARKLE_ROOT/LICENSE" "$root/Resources/Sparkle-LICENSE"
  plutil -replace CFBundleShortVersionString -string "$VERSION" "$root/Info.plist"
  plutil -replace CFBundleVersion -string "$BUILD_NUMBER" "$root/Info.plist"
  codesign --force --sign - "$framework"
else
  mkdir -p chromium-extension
  cp Extension/*.js Extension/*.html chromium-extension/
  python3 - <<'END'
import json
m=json.load(open("Extension/manifest.json"))
m.pop("browser_specific_settings")
m["background"]={"service_worker":"background.js"}
json.dump(m,open("chromium-extension/manifest.json","w"),indent=2)
END
fi
swiftc "${flags[@]}" *.swift -o "$root/MacOS/Sidebox"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
if [[ -d Sidebox.app ]]; then mv Sidebox.app "$work/previous.app"; fi
mv "$app" Sidebox.app || { mv "$work/previous.app" Sidebox.app; exit 1; }
