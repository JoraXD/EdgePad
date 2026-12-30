#!/bin/bash
# Obtain pinned RecognizeMe model resources only. Never run its installer.
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
dest="$root/build/RecognizeMe"
checksums="$root/ThirdParty/RecognizeMe/SHA256SUMS"
url="https://github.com/RyoShiori/RecognizeMe/releases/download/v1.9.0/RecognizeMe-1.9.0-arm64.pkg"
expected=819df9101ea1de6b9a2564b801117fd0267f1fafc414f138c4d20402613339a7
pkg="${RECOGNIZEME_PKG:-$HOME/Downloads/RecognizeMe-1.9.0-arm64.pkg}"

is_verified() {
    [[ -d "$1" ]] && (cd "$1" && shasum -a 256 -c --quiet "$checksums")
}
if is_verified "$dest"; then
    echo "RecognizeMe: verified local models."
    exit 0
fi

# Reuse only checksum-verified model data from an existing EdgePad app.
for source in "$root/../EdgePad.app/Contents/Resources/RecognizeMe" "/Applications/EdgePad.app/Contents/Resources/RecognizeMe"; do
    if is_verified "$source"; then
        mkdir -p "$dest"
        while read -r hash file; do
            mkdir -p "$dest/$(dirname "$file")"
            cp "$source/$file" "$dest/$file"
        done < "$checksums"
        is_verified "$dest"
        echo "RecognizeMe: reused verified models from EdgePad."
        exit 0
    fi
done

# Model weights have separate terms; GPL applies to source, not these weights.
echo "RecognizeMe models: non-commercial research and personal educational terms."
echo "Read: ThirdParty/RecognizeMe/FacePrintArcFace-NOTICE.md"
echo "      ThirdParty/RecognizeMe/AntiSpoofLiveness-LICENSE.txt"
echo "      ThirdParty/RecognizeMe/LICENSES.md"
echo "Original package: $url"
if [[ "${RECOGNIZEME_ACCEPT_TERMS:-}" != 1 ]]; then
    if [[ ! -t 0 ]]; then
        echo "Model preparation requires acceptance. Read the notices, then run in Terminal or explicitly set RECOGNIZEME_ACCEPT_TERMS=1 if you accept the terms." >&2
        exit 1
    fi
    read -r -p "Accept the model terms and prepare local resources? [y/N] " choice
    case "$choice" in y|Y|yes|YES|да|Да) ;; *) echo "Cancelled; models were not downloaded or extracted." >&2; exit 1;; esac
fi

mkdir -p "$root/build"
tmp="$(mktemp -d "$root/build/recognize.XXXXXXXX")"
trap 'rm -rf "$tmp"' EXIT

if [[ ! -f "$pkg" ]]; then
    if [[ -n "${RECOGNIZEME_PKG:-}" ]]; then
        echo "RECOGNIZEME_PKG does not point to an existing package." >&2
        exit 1
    fi
    pkg="$tmp/RecognizeMe-1.9.0-arm64.pkg"
    echo "Downloading the pinned upstream package (no installation)…"
    curl --fail --location --proto '=https' --proto-redir '=https' \
        --retry 2 --connect-timeout 15 --output "$pkg" "$url"
fi

[[ "$(shasum -a 256 "$pkg" | cut -d ' ' -f1)" == "$expected" ]] || {
    echo "Invalid RecognizeMe package SHA-256. No resources were installed." >&2
    exit 1
}
pkgutil --expand-full "$pkg" "$tmp/unpacked"
base="$tmp/unpacked/RecognizeMeApp.pkg/Payload/RecognizeMe.app/Contents/Resources"
mkdir "$tmp/models"
cp -R "$base/Models/FacePrintArcFace.mlmodelc" "$base/AntiSpoofLiveness.mlmodelc" "$base/manifest.json" "$base/Models/calibration_lut.json" "$tmp/models/"
is_verified "$tmp/models"
if [[ -e "$dest" ]]; then mv "$dest" "$tmp/old"; fi
mv "$tmp/models" "$dest"
echo "RecognizeMe: verified models prepared; no separate application installed."
