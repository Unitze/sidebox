#!/bin/bash
set -eu
cd "$(dirname "$0")"
base="$HOME/Library/Application Support"
dir="$base/Sidebox"
name=local.sidebox.bridge
case "${1:-firefox}" in
firefox|zen) vendor=Mozilla; bundle=org.mozilla.firefox; app=Firefox; if [ "${1:-}" = zen ];then app=Zen;bundle=app.zen-browser.zen;fi
allow='"allowed_extensions":["sidebox@local.sidebox.mac"]';;
*)
app="$1"
[[ "$app" =~ ^[A-Za-z0-9.\ -]+$ && "${2:-}" =~ ^[a-p]{32}$ ]] || exit 2
bundle=$(plutil -extract CFBundleIdentifier raw "/Applications/$app.app/Contents/Info.plist")
vendor="$app"
case "$app" in
"Google Chrome") vendor=Google/Chrome;;
"Brave Browser") vendor=BraveSoftware/Brave-Browser;;
"Microsoft Edge") vendor=Microsoft\ Edge;;
esac
allow="\"allowed_origins\":[\"chrome-extension://$2/\"]";;
esac
umask 077
target="$base/$vendor/NativeMessagingHosts"
mkdir -p "$dir" "$target"
cp Scripts/host.cjs "$dir/"
host="$dir/bridge-$bundle"
printf '#!/bin/bash\nexec %q %q %q %q "$@"\n' "$(command -v node)" "$dir/host.cjs" "$bundle" "$app" > "$host"
chmod 700 "$host"
printf '{"name":"%s","description":"Sidebox","path":"%s","type":"stdio",%s}\n' "$name" "$host" "$allow" > "$target/$name.json"
