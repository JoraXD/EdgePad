#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
identity="$(tr -d '[:space:]' < .signing-identity)"
[[ "$identity" =~ ^[[:xdigit:]]{40}$ ]] || exit 1
available="$(/usr/bin/security find-identity -v -p codesigning)"
if ! grep -Fiq "$identity" <<< "$available"; then
    ca=/Applications/Xcode.app/Contents/SharedFrameworks/DVTFoundation.framework/Versions/A/Resources/AppleWWDRCA-2030.cer
    expected=dcf21878c77f4198e4b4614f03d696d89c66c66008d4244e1b99161aac91601f
    [[ "$(/usr/bin/shasum -a 256 "$ca" | awk '{print $1}')" == "$expected" ]] || { echo "Файл Apple WWDR G3 не совпадает с проверенным сертификатом."; exit 1; }
    /usr/bin/security verify-cert -c "$ca" -p basic -L
    login="$HOME/Library/Keychains/login.keychain-db"
    known="$(/usr/bin/security find-certificate -a -Z -c 'Apple Worldwide Developer Relations Certification Authority' "$login" || true)"
    if ! grep -Fiq "$expected" <<< "$known"; then
        /usr/bin/security add-certificates -k "$login" "$ca"
    fi
fi
exec /bin/bash ./Update-EdgePad.command
