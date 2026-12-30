#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
# Use one persistent signing identity for every release on this Mac.
# Store the certificate SHA-1 fingerprint (public identifier, never the key)
# in .signing-identity, or override it with EDGEPAD_SIGN_IDENTITY.
identity="${EDGEPAD_SIGN_IDENTITY:-}"
if [[ -z "$identity" && -f .signing-identity ]]; then
    identity="$(tr -d '[:space:]' < .signing-identity)"
fi
if [[ -n "$identity" && "$identity" != "-" ]]; then
    if [[ ! "$identity" =~ ^[[:xdigit:]]{40}$ ]]; then
        echo "EDGEPAD_SIGN_IDENTITY must be the full 40-character certificate fingerprint." >&2
        exit 1
    fi
    if ! security find-identity -v -p codesigning | grep -iq "$identity"; then
        echo "Configured EdgePad signing identity is not available. Refusing an ad-hoc fallback." >&2
        exit 1
    fi
else
    # Ad-hoc remains useful for local initial development, but never silently
    # replace a previously certificate-signed installation with it.
    if [[ -d /Applications/EdgePad.app ]] &&
       codesign -dv /Applications/EdgePad.app 2>&1 | grep -q '^Authority='; then
        echo "Installed EdgePad uses a certificate. Configure its signing identity before rebuilding." >&2
        exit 1
    fi
    echo "Warning: ad-hoc signing can require macOS permissions again after updates." >&2
    identity="-"
fi
out="${1:-$PWD/build}"
temp="${EDGEPAD_TEMP:-$out/temp}"
stage="$(mktemp -d /tmp/EdgePad.XXXXXXXX)"
trap 'rm -rf "$stage"' EXIT
app="$stage/EdgePad.app"
mkdir -p "$out"
mkdir -p "$temp/modules" "$app/Contents/MacOS" "$app/Contents/Resources"
# Default local builds contain checksum-verified model resources. Public
# binary releases omit the restricted weights and require a signed channel.
release="${EDGEPAD_RELEASE:-0}"
sparkle_dir="${EDGEPAD_SPARKLE_DIR:-}"
if [[ -z "$sparkle_dir" && -f .sparkle-sdk-path ]]; then
    sparkle_dir="$(cat .sparkle-sdk-path)"
fi
update_key="${EDGEPAD_SPARKLE_PUBLIC_KEY:-}"
if [[ -z "$update_key" && -f Updates/PublicKey.txt ]]; then
    update_key="$(tr -d '[:space:]' < Updates/PublicKey.txt)"
fi
sparkle_enabled=0
swift_flags=()
sign_flags=(--force --sign "$identity" --timestamp=none)
if [[ "$release" == 1 ]]; then
    [[ "$identity" != "-" ]] && security find-identity -v -p codesigning | grep -i "$identity" | grep -q 'Developer ID Application:' || {
        echo "Distribution requires a Developer ID Application certificate." >&2; exit 1;
    }
    sign_flags=(--force --sign "$identity" --options runtime --timestamp)
fi
if [[ -n "$sparkle_dir" ]]; then
    [[ "$identity" != "-" && -n "$sparkle_dir" && -n "$update_key" ]] || {
        echo "Signed updates require a certificate, official Sparkle SDK and EdDSA public key." >&2; exit 1;
    }
    [[ "$update_key" =~ ^[A-Za-z0-9+/]{43}=$ ]] || {
        echo "Invalid Sparkle EdDSA public key." >&2; exit 1;
    }
    sparkle_dir="$(cd "$sparkle_dir" && pwd)"
    framework="$sparkle_dir/Sparkle.framework"
    [[ -d "$framework" && -d "$framework/Headers" && -d "$framework/Modules" ]] || {
        echo "Use an official Sparkle distribution with headers and module map." >&2; exit 1;
    }
    sparkle_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$framework/Resources/Info.plist")"
    [[ "$sparkle_version" =~ ^2\.([0-9]+)\. ]] && (( 10#${BASH_REMATCH[1]} >= 9 )) || {
        echo "Sparkle 2.9 or later is required for signed feeds." >&2; exit 1;
    }
    mkdir -p "$app/Contents/Frameworks"
    ditto --noextattr --norsrc "$framework" "$app/Contents/Frameworks/Sparkle.framework"
    embedded="$app/Contents/Frameworks/Sparkle.framework"
    # Sign the nested helpers before the framework itself; never deep-sign
    # a distribution as a substitute for signing each nested code object.
    sparkle_sign=(--force --sign "$identity" --options runtime --timestamp=none)
    if [[ "$release" == 1 ]]; then sparkle_sign=(--force --sign "$identity" --options runtime --timestamp); fi
    while IFS= read -r -d '' helper; do
        if [[ "$helper" == */Downloader.xpc ]]; then
            codesign "${sparkle_sign[@]}" --preserve-metadata=entitlements "$helper"
        else
            codesign "${sparkle_sign[@]}" "$helper"
        fi
    done < <(find "$embedded/Versions/B" -depth -type d \( -name '*.xpc' -o -name '*.app' \) -print0)
    codesign "${sparkle_sign[@]}" "$embedded/Versions/B/Autoupdate"
    codesign "${sparkle_sign[@]}" "$embedded"
    codesign --verify --deep --strict "$embedded"
    swift_flags=(-F "$sparkle_dir" -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks)
    sparkle_enabled=1
fi
if [[ "$release" != 1 && "${EDGEPAD_MODEL_FREE:-0}" != 1 ]]; then
    bash Tools/prepare-models.sh
    ditto --noextattr --norsrc build/RecognizeMe "$app/Contents/Resources/RecognizeMe"
fi
mkdir -p "$app/Contents/Resources/RecognizeMe"
ditto --noextattr --norsrc ThirdParty/RecognizeMe "$app/Contents/Resources/RecognizeMe/Licenses"
cp LICENSE NOTICE.md ThirdParty/Sparkle-LICENSE.txt "$app/Contents/Resources/"
cp Info.plist "$app/Contents/"
if [[ "$sparkle_enabled" == 1 ]]; then
    plist="$app/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Add :SUFeedURL string https://github.com/JoraXD/EdgePad/releases/latest/download/appcast.xml" "$plist"
    /usr/libexec/PlistBuddy -c "Add :SUPublicEDKey string $update_key" "$plist"
    /usr/libexec/PlistBuddy -c "Add :SUVerifyUpdateBeforeExtraction bool true" "$plist"
    /usr/libexec/PlistBuddy -c "Add :SURequireSignedFeed bool true" "$plist"
    /usr/libexec/PlistBuddy -c "Add :SUEnableAutomaticChecks bool true" "$plist"
    /usr/libexec/PlistBuddy -c "Add :SUAutomaticallyUpdate bool false" "$plist"
    /usr/libexec/PlistBuddy -c "Add :SUAllowsAutomaticUpdates bool true" "$plist"
fi
mkdir -p "$temp/EdgePad.iconset"
swiftc -module-cache-path "$temp/modules" Tools/Icon.swift -o "$temp/Icon"
"$temp/Icon" "$temp/EdgePad.iconset" "$app/Contents/Resources/EdgePad.icns"
clang -fobjc-arc -mmacosx-version-min=14 -O2 -Wall -c Sources/Hardware.m -o "$temp/Hardware.o"
swiftc -swift-version 5 -O -module-cache-path "$temp/modules" -target "$(uname -m)-apple-macos14.0" -import-objc-header Sources/Hardware.h Sources/*.swift "$temp/Hardware.o" -framework AudioToolbox -framework CoreAudio -framework IOKit ${swift_flags[@]+"${swift_flags[@]}"} -o "$app/Contents/MacOS/EdgePad"
xattr -d com.apple.FinderInfo "$app" 2>/dev/null || true
codesign "${sign_flags[@]}" "$app"
codesign --verify --deep --strict --verbose=2 "$app"
ditto --noextattr --norsrc "$app" "$out/EdgePad.app"
codesign --verify "$out/EdgePad.app"
echo "$out/EdgePad.app"
