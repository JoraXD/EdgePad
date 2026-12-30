#!/bin/bash
# Run only on the maintainer's Mac. The private key remains in login Keychain.
set -euo pipefail
cd "$(dirname "$0")/.."
sdk="${EDGEPAD_SPARKLE_DIR:-}"
if [[ -z "$sdk" ]]; then
    echo "Download and verify the official Sparkle 2.9+ SDK from https://github.com/sparkle-project/Sparkle/releases"
    echo "Extract it; do not install a separate app."
    read -r -p "Path to extracted Sparkle SDK: " sdk
fi
sdk="${sdk/#\~/$HOME}"
sdk="$(cd "$sdk" && pwd)"
[[ -d "$sdk/Sparkle.framework/Headers" && -d "$sdk/Sparkle.framework/Modules" && -x "$sdk/bin/generate_keys" && -x "$sdk/bin/generate_appcast" ]] || {
    echo "The official SDK must contain Sparkle.framework and the release tools." >&2; exit 1;
}
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$sdk/Sparkle.framework/Resources/Info.plist")"
[[ "$version" =~ ^2\.([0-9]+)\. ]] && (( 10#${BASH_REMATCH[1]} >= 9 )) || {
    echo "Sparkle 2.9+ is required." >&2; exit 1;
}
echo "This creates or reuses the dedicated EdgePad EdDSA signing key in your local login Keychain."
read -r -p "Continue? [y/N] " choice
case "$choice" in y|Y|да|Да) ;; *) exit 0;; esac
"$sdk/bin/generate_keys" --account "ru.justsurp.EdgePad.updates"
key="$("$sdk/bin/generate_keys" --account "ru.justsurp.EdgePad.updates" -p)"
[[ "$key" =~ ^[A-Za-z0-9+/]{43}=$ ]] || { echo "Invalid public key output." >&2; exit 1; }
mkdir -p Updates
if [[ -e Updates/PublicKey.txt && "$(cat Updates/PublicKey.txt)" != "$key" ]]; then
    echo "Existing public key does not match. Refusing to replace a published signing key." >&2
    exit 1
fi
printf '%s\n' "$key" > Updates/PublicKey.txt
printf '%s\n' "$sdk" > .sparkle-sdk-path
echo "Configured. Rebuild with the same application signing certificate. Only Updates/PublicKey.txt may be committed."
