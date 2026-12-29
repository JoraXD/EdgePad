#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
out="${1:-$PWD/build}"
temp="${EDGEPAD_TEMP:-$out/temp}"
stage="$(mktemp -d /tmp/EdgePad.XXXXXXXX)"
trap 'rm -rf "$stage"' EXIT
app="$stage/EdgePad.app"
mkdir -p "$out"
mkdir -p "$temp/modules" "$app/Contents/MacOS" "$app/Contents/Resources"
bash Tools/prepare-models.sh
ditto --noextattr --norsrc build/RecognizeMe "$app/Contents/Resources/RecognizeMe"
ditto --noextattr --norsrc ThirdParty/RecognizeMe "$app/Contents/Resources/RecognizeMe/Licenses"
cp Info.plist "$app/Contents/"
mkdir -p "$temp/EdgePad.iconset"
swiftc -module-cache-path "$temp/modules" Tools/Icon.swift -o "$temp/Icon"
"$temp/Icon" "$temp/EdgePad.iconset" "$app/Contents/Resources/EdgePad.icns"
clang -fobjc-arc -mmacosx-version-min=14 -O2 -Wall -c Sources/Hardware.m -o "$temp/Hardware.o"
swiftc -swift-version 5 -O -module-cache-path "$temp/modules" -target "$(uname -m)-apple-macos14.0" -import-objc-header Sources/Hardware.h Sources/*.swift "$temp/Hardware.o" -framework AudioToolbox -framework CoreAudio -o "$app/Contents/MacOS/EdgePad"
xattr -d com.apple.FinderInfo "$app" 2>/dev/null || true
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict --verbose=2 "$app"
ditto --noextattr --norsrc "$app" "$out/EdgePad.app"
codesign --verify "$out/EdgePad.app"
echo "$out/EdgePad.app"
