#!/bin/bash
# Package the app, not its source or separately licensed weights.
set -euo pipefail
app="${1:?Usage: create-dmg.sh EdgePad.app output.dmg}"
dmg="${2:?Missing DMG destination}"
[[ -d "$app" && ! -e "$dmg" ]]
codesign --verify --deep --strict "$app"
if find "$app" \( -name '*.mlmodelc' -o -name '*.mlpackage' -o -name '*.mlmodel' \) | grep -q .; then
    echo "Refusing to distribute bundled model weights." >&2; exit 1
fi
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
ditto "$app" "$stage/EdgePad.app"
ln -s /Applications "$stage/Applications"
hdiutil create -volname EdgePad -srcfolder "$stage" -format UDZO "$dmg"
hdiutil verify "$dmg"
