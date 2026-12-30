# Shared by the two maintainer scripts. Run from the repository root.
fail() { echo "$*" >&2; exit 1; }
property() { plutil -extract "$2" raw -o - "$1" || fail "Missing $2 in $1"; }

overlay=.release/release.json
macInfo=.release/Mac-Info.plist
[[ -f "$overlay" && -f "$macInfo" ]] || fail "Missing local .release/release.json or .release/Mac-Info.plist"
team=$(property "$overlay" settings.base.DEVELOPMENT_TEAM)
macID=$(property "$overlay" targets.LVLYMac.settings.base.PRODUCT_BUNDLE_IDENTIFIER)
iosID=$(property "$overlay" targets.PickMyPhotos.settings.base.PRODUCT_BUNDLE_IDENTIFIER)
feed=$(property "$macInfo" SUFeedURL)
key=$(property "$macInfo" SUPublicEDKey)
[[ "$team" =~ ^[A-Z0-9]{10}$ ]] || fail "Invalid development team"
for appID in "$macID" "$iosID"; do
    [[ "$appID" =~ ^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$ && "$appID" != org.example.* ]] || fail "Invalid release bundle identifier"
done
[[ "$feed" == https://*/updates/appcast.xml && "$key" =~ ^[A-Za-z0-9+/]{43}=$ ]] || fail "Invalid update feed or public key"
for setting in SUVerifyUpdateBeforeExtraction SURequireSignedFeed SURequireFeedBundleIdentifier; do
    [[ "$(property "$macInfo" "$setting")" == true ]] || fail "Missing Sparkle protection: $setting"
done
