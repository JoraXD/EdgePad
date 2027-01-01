#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version="${1:-}"
mode="${2:-stable}"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && ( "$mode" == preview || "$mode" == stable ) ]] || {
    echo "Usage: bash Tools/release-notes.sh X.Y.Z [preview|stable]" >&2
    exit 1
}
awk -v v="$version" '
    { sub(/\r$/, "") }
    /^##[[:space:]]/ {
        active = (NF == 2 && $2 == v)
        if (active) matches++
        next
    }
    active {
        if ($0 ~ /^[-*][[:space:]]+[^[:space:]]/) items++
        body = body $0 "\n"
    }
    END {
        if (matches != 1 || !items) {
            print "CHANGELOG.md must contain exactly one ## " v " section with a bullet list." > "/dev/stderr"
            exit 1
        }
        sub(/^\n+/, "", body)
        sub(/\n+$/, "", body)
        print "## What’s new in EdgePad " v "\n\n" body
    }
' CHANGELOG.md
if [[ "$mode" == preview ]]; then
    cat <<'EOF'

## Installation

On an Apple silicon Mac with macOS 14 or later, open the DMG and drag EdgePad to Applications. Optional face recognition requires macOS 15 or later. Download the models in EdgePad after reviewing their terms.

**Preview build.** This build is ad-hoc signed and has not been notarized by Apple. Gatekeeper may block it. Signed automatic updates are unavailable. The release tag identifies the source code.
EOF
fi
