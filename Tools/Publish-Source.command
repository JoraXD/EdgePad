#!/bin/bash
# Publish only the source and GitHub's generated source archives, never build/ or model weights.
set -euo pipefail
cd "$(dirname "$0")/.."
gh auth status
username="$(gh api user --jq .login)"
[[ "$username" == JoraXD ]] || { echo "Wrong GitHub account: $username" >&2; exit 1; }
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 1
# Stop rather than accidentally publishing to a different repository.
origin="$(git remote get-url origin 2>/dev/null || true)"
case "$origin" in ''|https://github.com/JoraXD/EdgePad.git|https://github.com/JoraXD/EdgePad|git@github.com:JoraXD/EdgePad.git) ;; *) echo "Unexpected origin: $origin" >&2; exit 1;; esac
echo "Review files before making the GPL source repository PUBLIC:"
git status --short
echo "Model weights, local build products and signing keys must remain ignored."
read -r -p "Publish source to public JoraXD/EdgePad? [y/N] " choice
case "$choice" in y|Y|да|Да) ;; *) exit 0;; esac
git add -A
# Abort on sensitive or generated paths, without publishing them.
if git ls-files | grep -Ei '(^|/)(\.signing-identity|\.sparkle-sdk-path|\.env(\..*)?|.*\.(p12|pfx|pem|key|ed25519|log|pkg|dmg|zip|safetensors|onnx|mlmodel))$|(^|/)build/|\.mlmodelc/|\.mlpackage/|\.app/'; then
    echo "Unexpected tracked private or generated files; remove them from the index before publishing." >&2; exit 1
fi
if ! git diff --cached --quiet; then git commit -m "EdgePad $version: prepare open-source release"; fi
if [[ -z "$origin" ]]; then
    if gh repo view JoraXD/EdgePad >/dev/null 2>&1; then
        echo "Remote repository already exists. Review it and configure origin explicitly before pushing." >&2; exit 1
    fi
    gh repo create JoraXD/EdgePad --public --description "Native macOS trackpad utility with local face unlock" --source=. --remote=origin --push
else
    git push -u origin "$(git branch --show-current)"
fi
# A source-only release lets the app check the latest stable version. No
# appcast or binaries are published until the signed release workflow is ready.
if ! gh release view "v$version" --repo JoraXD/EdgePad >/dev/null 2>&1; then
    gh release create "v$version" --repo JoraXD/EdgePad --target "$(git rev-parse HEAD)" --title "EdgePad $version" --notes "Source release. See README and third-party model terms for local build instructions."
fi
echo "Published source: https://github.com/JoraXD/EdgePad"
