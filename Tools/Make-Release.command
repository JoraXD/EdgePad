#!/bin/bash
# Prepare signed, notarized public assets without model weights. Does not publish.
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
sdk="${EDGEPAD_SPARKLE_DIR:-}"
if [[ -z "$sdk" && -f .sparkle-sdk-path ]]; then sdk="$(cat .sparkle-sdk-path)"; fi
[[ -n "$sdk" ]] && [[ -x "$sdk/bin/generate_appcast" && -x "$sdk/bin/generate_keys" ]] || { echo "Run Tools/Configure-Updates.command first." >&2; exit 1; }
[[ -f Updates/PublicKey.txt ]] || { echo "Missing public update key." >&2; exit 1; }
key="$("$sdk/bin/generate_keys" --account "ru.justsurp.EdgePad.updates" -p)"
[[ "$key" == "$(cat Updates/PublicKey.txt)" ]] || { echo "Update signing key mismatch." >&2; exit 1; }
[[ -n "${EDGEPAD_NOTARY_PROFILE:-}" ]] || { echo "Set EDGEPAD_NOTARY_PROFILE to your configured notarytool Keychain profile." >&2; exit 1; }
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Not a stable release version." >&2; exit 1; }
out="$root/build/release-$version"
[[ ! -e "$out" ]] || { echo "Release directory already exists; move it before retrying." >&2; exit 1; }
notes="$(bash Tools/release-notes.sh "$version" stable)"
mkdir -p "$out/assets"
printf '%s\n' "$notes" > "$out/RELEASE_NOTES.md"
EDGEPAD_SPARKLE_DIR="$sdk" EDGEPAD_RELEASE=1 bash build.sh "$out"
app="$out/EdgePad.app"
if find "$app" -type d \( -name '*.mlmodelc' -o -name '*.mlpackage' \) | grep -q .; then
    echo "Refusing to publish model weights." >&2; exit 1
fi
# Notarize the Developer ID-signed bundle and staple the ticket before signing the archive.
ditto -c -k --sequesterRsrc --keepParent "$app" "$out/notary.zip"
xcrun notarytool submit "$out/notary.zip" --keychain-profile "$EDGEPAD_NOTARY_PROFILE" --wait
xcrun stapler staple "$app"
xcrun stapler validate "$app"
archive="$out/assets/EdgePad-$version.zip"
ditto -c -k --sequesterRsrc --keepParent "$app" "$archive"
"$sdk/bin/generate_appcast" --account "ru.justsurp.EdgePad.updates" --download-url-prefix "https://github.com/JoraXD/EdgePad/releases/download/v$version/" --maximum-deltas 0 -o "$out/assets/appcast.xml" "$out/assets"
[[ -s "$out/assets/appcast.xml" ]] || { echo "Appcast generation failed." >&2; exit 1; }
# The DMG is the user-facing installer; the zip is for Sparkle only.
dmg="$out/assets/EdgePad.dmg"
bash Tools/create-dmg.sh "$app" "$dmg"
identity="${EDGEPAD_SIGN_IDENTITY:-}"
if [[ -z "$identity" && -f .signing-identity ]]; then identity="$(tr -d '[:space:]' < .signing-identity)"; fi
codesign --sign "$identity" --timestamp "$dmg"
xcrun notarytool submit "$dmg" --keychain-profile "$EDGEPAD_NOTARY_PROFILE" --wait
xcrun stapler staple "$dmg"
xcrun stapler validate "$dmg"
(cd "$out/assets" && shasum -a 256 EdgePad.dmg > EdgePad.dmg.sha256)
echo "Prepared (not published): $out/assets"
echo "Upload the DMG, checksum, zip and unchanged signed appcast.xml together to the GitHub release v$version."
echo "Use $out/RELEASE_NOTES.md as the release description."
