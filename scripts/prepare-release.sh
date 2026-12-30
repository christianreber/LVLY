#!/bin/bash
# Prepare an isolated maintainer project. This never signs or uploads anything.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/release-config.sh
[[ -f .release/AppStore.plist && -f .release/TestFlight.plist ]] || fail "Missing local export options in .release/"
[[ "$(property .release/TestFlight.plist teamID)" == "$team" ]] || fail "TestFlight team mismatch"
[[ "$(property .release/TestFlight.plist testFlightInternalTestingOnly)" == true ]] || fail "Expected internal TestFlight export options"

[[ -z $(find App Mac NativeTests MacTests SimulatorTests -type l -print -quit) ]] || fail "Release sources must not contain symlinks"

umask 077
out=$(mktemp -d "${TMPDIR:-/tmp}/LVLY-release.XXXXXXXX")
trap 'rm -rf "$out"' EXIT
lock=PickMyPhotos.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
cp -RX App Mac NativeTests MacTests SimulatorTests "$out/"
cp -X project.yml "$overlay" .release/{AppStore,TestFlight}.plist "$out/"
cp -X "$macInfo" "$out/Mac/Info.plist"
mkdir -p "$out/$(dirname "$lock")"
cp -X "$lock" "$out/$lock"
(
    cd "$out"
    xcodegen generate --spec release.json >&2
    project=PickMyPhotos.xcodeproj/project.pbxproj
    for value in "$team" "$iosID" "$macID"; do
        grep -Fq "= $value;" "$project" || fail "Missing release identity in generated project"
    done
    if grep -Fq 'org.example.' "$project"; then fail "Placeholder identifiers in release project"; fi
)
trap - EXIT
echo "$out"
