#!/usr/bin/env bash
set -euo pipefail

ios_dir="$(cd "$(dirname "$0")/.." && pwd)"
directory="$ios_dir/Vendor/IDevice"
version=v0.1.68
archive_digest=c9eccdd1942de756d746a2569d93302774ab0eff1cff314ec8118f768b3d8dc7
library_digest=3dbb27b7f772a6d1d65ec509f05573c9337aa9f7621e8aa1db14f693329ca0cc
header_digest=696286794e8cf1c18a91d4dab5046cef4d9bae352f5e7a1ad33fbc0ba30d7ab4
module_digest=d9f7093c17127841806e2ddffdf540ef1728ed29be75304687952bdb61ae9b82

matches() {
  [[ -f "$1" && "$(shasum -a 256 "$1" | awk '{print $1}')" == "$2" ]]
}

if matches "$directory/libidevice_ffi.a" "$library_digest" &&
   matches "$directory/Headers/idevice.h" "$header_digest" &&
   matches "$directory/Headers/module.modulemap" "$module_digest"; then
  exit 0
fi

stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
archive="$stage/idevice.zip"
curl --fail --location --retry 3 \
  "https://github.com/jkcoxson/idevice/releases/download/$version/idevice-xcframework-$version.zip" \
  --output "$archive"
matches "$archive" "$archive_digest" || { echo 'idevice archive checksum mismatch' >&2; exit 1; }
unzip -q "$archive" 'swift/IDevice.xcframework/ios-arm64/*' -d "$stage"
mkdir -p "$directory/Headers"
cp "$stage/swift/IDevice.xcframework/ios-arm64/libidevice_ffi.a" "$directory/"
cp "$stage/swift/IDevice.xcframework/ios-arm64/Headers/"* "$directory/Headers/"
