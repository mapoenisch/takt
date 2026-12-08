#!/bin/zsh
set -euo pipefail

root="${0:A:h:h}"
scratch="$(mktemp -d)"
trap '/bin/rm -rf "$scratch"' EXIT
/usr/bin/swiftc -sdk "${TAKT_SDK:-$(/usr/bin/xcrun --show-sdk-path)}" \
    -module-cache-path "$scratch/module-cache" \
    "$root/Sources/QuickCaptureText.swift" "$root/Tests/QuickCaptureChecks.swift" \
    -o "$scratch/checks"
"$scratch/checks"
