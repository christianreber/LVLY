#!/bin/bash
# Stage exactly one signed release plus the public site. Never serve a checkout.
set -euo pipefail
if [[ $# != 2 || ! -d "$1" || "$2" != /* || -e "$2" || -L "$2" ]]; then
    echo "Usage: scripts/stage-site.sh /path/updates /new/absolute/site-directory" >&2
    exit 2
fi
updates=$(cd "$1" && pwd)
site=$2
cd "$(dirname "$0")/.."
source scripts/release-config.sh
archive=$(grep -Eo 'LVLY-Mac-[0-9.]+-[0-9]+\.zip' website/lvly/index.html)
[[ "$archive" =~ ^LVLY-Mac-[0-9.]+-[0-9]+\.zip$ ]] || fail "Expected one Mac download"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/LVLY-site.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/updates"
cp -X "$updates/"{appcast.xml,"$archive"} "$tmp/updates/"
ditto -x -k "$tmp/updates/$archive" "$tmp/unpacked"
app="$tmp/unpacked/LVLY.app"
info="$app/Contents/Info.plist"
codesign --verify --deep --strict "$app"
xcrun stapler validate "$app"
spctl -a -vv "$app"
signature=$(codesign -dv "$app" 2>&1)
grep -Fxq "TeamIdentifier=$team" <<<"$signature" || fail "Mac signing team mismatch"
grep -Fxq "Identifier=$macID" <<<"$signature" || fail "Mac signing identifier mismatch"
[[ "$(property "$info" CFBundleIdentifier)" == "$macID" ]] || fail "Mac bundle identifier mismatch"
[[ "$(property "$info" SUFeedURL)" == "$feed" ]] || fail "Mac update feed URL mismatch"
[[ "$(property "$info" SUPublicEDKey)" == "$key" ]] || fail "Mac update key mismatch"
node scripts/verify-update.mjs "$app" "$tmp/updates"
mkdir -p "$site/images" "$site/updates"
cp -X website/lvly/{app.js,index.html,style.css,social.jpg,favicon.ico} "$site/"
cp -X website/lvly/images/*.{png,webp,svg,jpg} "$site/images/"
cp -X "$tmp/updates/"{appcast.xml,"$archive"} "$site/updates/"
