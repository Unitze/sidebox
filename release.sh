#!/bin/bash
# bash release.sh 1.0.1 2  (use a new version and a strictly increasing build number)
set -euo pipefail
cd "$(dirname "$0")"
export VERSION=${1:-$(plutil -extract CFBundleShortVersionString raw Info.plist)}
export BUILD_NUMBER=${2:-$(plutil -extract CFBundleVersion raw Info.plist)}
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$BUILD_NUMBER" =~ ^[1-9][0-9]*$ ]] || exit 2
out="$PWD/dist/$VERSION"
if [[ -e "$out" ]]; then echo "Release already exists: $out" >&2; exit 1; fi
work=$(mktemp -d "${TMPDIR:-/tmp}/sidebox-release.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
if [[ -z "${SPARKLE_ROOT:-}" ]]; then
  export SPARKLE_ROOT="$work/sparkle"
  mkdir "$SPARKLE_ROOT"
  (
    cd "$SPARKLE_ROOT"
    curl --fail --silent --show-error --location --proto '=https' https://github.com/sparkle-project/Sparkle/releases/download/2.11.0/Sparkle-2.11.0.tar.xz -o Sparkle.tar.xz
    echo '34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e  Sparkle.tar.xz' | shasum -a 256 -c -
    tar -xf Sparkle.tar.xz
  )
fi
bin="$SPARKLE_ROOT/bin"
key=local.sidebox.mac.updates
public=$("$bin/generate_keys" --account "$key" -p)
[[ "$public" == "$(plutil -extract SUPublicEDKey raw Info.plist)" ]] || { echo "Incorrect Sidebox signing key." >&2; exit 1; }
bash build.sh
mkdir "$work/image" "$work/assets"
ditto --noextattr --noqtn Sidebox.app "$work/image/Sidebox.app"
ln -s /Applications "$work/image/Applications"
dmg="$work/assets/Sidebox-$VERSION.dmg"
hdiutil create -quiet -fs HFS+ -volname Sidebox -format UDZO -srcfolder "$work/image" "$dmg"
hdiutil verify -quiet "$dmg"
prefix="https://github.com/unitze/sidebox/releases/download/v$VERSION/"
"$bin/generate_appcast" --account "$key" --maximum-deltas 0 --download-url-prefix "$prefix" "$work/assets"
feed="$work/assets/appcast.xml"
"$bin/sign_update" --account "$key" --verify "$feed"
signature=$(python3 - "$feed" "$dmg" "$prefix" "$BUILD_NUMBER" <<'PY'
import os, sys, xml.etree.ElementTree as xml
feed,dmg,prefix,build=sys.argv[1:]
channel=xml.parse(feed).find('channel')
assert channel.findtext('{*}bundleIdentifier')=='local.sidebox.mac'
item=channel.find('item')
assert item.findtext('{*}version')==build
file=item.find('enclosure')
assert file.get('url')==prefix+os.path.basename(dmg)
assert int(file.get('length'))==os.path.getsize(dmg)
print(next(v for k,v in file.attrib.items() if k.endswith('}edSignature')))
PY
)
"$bin/sign_update" --account "$key" --verify "$dmg" "$signature"
mkdir -p "$out"
mv "$dmg" "$feed" "$out/"
echo "GitHub Release v$VERSION: attach both files in $out"
