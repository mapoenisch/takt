#!/bin/zsh
set -euo pipefail

root="${0:A:h:h}"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/takt-deadline-checks.XXXXXX")"
trap 'rm -rf -- "$scratch"' EXIT

sdk="${TAKT_SDK:-$(/usr/bin/xcrun --show-sdk-path)}"
compat="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
if [[ -z "${TAKT_SDK:-}" && "$sdk" == /Library/Developer/CommandLineTools/* && -d "$compat" ]]; then
    sdk="$compat"
fi

mkdir "$scratch/sources"
for source in "$root"/Sources/*.swift; do
    if [[ "${source:t}" != App.swift ]]; then
        cp "$source" "$scratch/sources/"
    fi
done
cp "$root/Tests/DeadlineChecks.swift" "$scratch/sources/"
/usr/bin/swiftc -target "$(/usr/bin/uname -m)-apple-macosx14.0" -sdk "$sdk" \
    -module-cache-path "$root/.build/module-cache" -enable-bare-slash-regex -module-name TaktDeadlineChecks \
    -o "$scratch/checks" "$scratch"/sources/*.swift
TAKT_TEST_DIRECTORY="$scratch/plan" "$scratch/checks"
