#!/usr/bin/env bash
set -euo pipefail

ios_dir="$(cd "$(dirname "$0")/.." && pwd)"
version="$(tr -d '[:space:]' < "$ios_dir/../VERSION")"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo 'Invalid root VERSION' >&2; exit 1; }
mode="${1:-device}"
case "$mode" in
  device)
    bash "$ios_dir/scripts/fetch-idevice.sh"
    sdk=iphoneos
    destination='generic/platform=iOS'
    configuration=Release
    ;;
  simulator)
    sdk=iphonesimulator
    destination='generic/platform=iOS Simulator'
    configuration=Debug
    ;;
  *) echo 'Usage: build.sh [device|simulator]' >&2; exit 2 ;;
esac

build_dir="$ios_dir/.build"
mkdir -p "$build_dir"
version_settings="$(mktemp "$build_dir/version.XXXXXX")"
printf 'MARKETING_VERSION = %s\nCURRENT_PROJECT_VERSION = %s\n' "$version" "$version" > "$version_settings"
mv -f "$version_settings" "$build_dir/Version.xcconfig"
xcodebuild -project "$ios_dir/AnyWay.xcodeproj" -scheme AnyWay \
  -sdk "$sdk" -configuration "$configuration" -destination "$destination" \
  -derivedDataPath "$build_dir/DerivedData" CODE_SIGNING_ALLOWED=NO build

app="$build_dir/DerivedData/Build/Products/$configuration-$sdk/AnyWay.app"
if [[ "$mode" == simulator ]]; then
  printf '%s\n' "$app"
  exit 0
fi

stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/Payload"
/usr/bin/ditto --norsrc "$app" "$stage/Payload/AnyWay.app"
mkdir "$stage/Payload/AnyWay.app/licenses"
cp "$ios_dir/../LICENSE" "$ios_dir/../THIRD_PARTY.md" "$ios_dir/ThirdParty/idevice-LICENSE.txt" "$stage/Payload/AnyWay.app/licenses/"
output="$build_dir/AnyWay-$version-iOS-unsigned.ipa"
/usr/bin/ditto -c -k --norsrc --keepParent "$stage/Payload" "$stage/AnyWay.ipa"
mv -f "$stage/AnyWay.ipa" "$output"
printf '%s\n' "$output"
