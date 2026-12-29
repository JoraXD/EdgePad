#!/bin/bash
# Extract only the two runtime models from the verified release. No installer is run.
set -euo pipefail
cd "$(dirname "$0")/.."
dest="$PWD/build/RecognizeMe"
pkg="${RECOGNIZEME_PKG:-$HOME/Downloads/RecognizeMe-1.9.0-arm64.pkg}"
if [[ -d "$dest" ]] && (cd "$dest" && shasum -a 256 -c --quiet ../../ThirdParty/RecognizeMe/SHA256SUMS); then exit 0; fi
# A built EdgePad bundle also carries the pinned resources. Copy only data,
# never executable files, and check all model files before returning.
for source in "../EdgePad.app/Contents/Resources/RecognizeMe" "/Applications/EdgePad.app/Contents/Resources/RecognizeMe"; do
    if [[ -d "$source" ]] && (cd "$source" && shasum -a 256 -c --quiet "$OLDPWD/ThirdParty/RecognizeMe/SHA256SUMS"); then
        mkdir -p "$dest"
        while read -r hash file; do
            mkdir -p "$dest/$(dirname "$file")"
            cp "$source/$file" "$dest/$file"
        done < ThirdParty/RecognizeMe/SHA256SUMS
        (cd "$dest" && shasum -a 256 -c --quiet ../../ThirdParty/RecognizeMe/SHA256SUMS)
        exit 0
    fi
done
if [[ ! -f "$pkg" ]]; then
    echo "Download https://github.com/RyoShiori/RecognizeMe/releases/download/v1.9.0/RecognizeMe-1.9.0-arm64.pkg to Downloads or set RECOGNIZEME_PKG. See ThirdParty/RecognizeMe for non-commercial terms." >&2
    exit 1
fi
expected=819df9101ea1de6b9a2564b801117fd0267f1fafc414f138c4d20402613339a7
[[ "$(shasum -a 256 "$pkg" | cut -d ' ' -f1)" == "$expected" ]] || { echo "Invalid RecognizeMe package" >&2; exit 1; }
mkdir -p build
tmp="$(mktemp -d "$PWD/build/recognize.XXXXXXXX")"
trap 'rm -rf "$tmp"' EXIT
pkgutil --expand-full "$pkg" "$tmp/unpacked"
base="$tmp/unpacked/RecognizeMeApp.pkg/Payload/RecognizeMe.app/Contents/Resources"
mkdir "$tmp/models"
cp -R "$base/Models/FacePrintArcFace.mlmodelc" "$base/AntiSpoofLiveness.mlmodelc" "$base/manifest.json" "$base/Models/calibration_lut.json" "$tmp/models/"
(cd "$tmp/models" && shasum -a 256 -c --quiet "$OLDPWD/ThirdParty/RecognizeMe/SHA256SUMS")
if [[ -e "$dest" ]]; then mv "$dest" "$tmp/old"; fi
mv "$tmp/models" "$dest"
