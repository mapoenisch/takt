#!/bin/zsh
set -euo pipefail

root="${0:A:h}"
bundle="${1:-$root/build/Takt.app}"
bridge="${2:-$root/.build/schedule}"
bridge="${bridge:A}"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
mkdir -p "$bridge"
cp "$root/Resources/Info.plist" "$bundle/Contents/Info.plist"
cp "$root/Resources/"{AnalysisSchema.json,Mail.js,Takt.icns} "$bundle/Contents/Resources/"
/usr/bin/plutil -insert TaktScheduleDirectory -string "$bridge" "$bundle/Contents/Info.plist"
sdk="${TAKT_SDK:-$(/usr/bin/xcrun --show-sdk-path)}"
# The Command Line Tools' macOS 27 SDK references SwiftUI macros shipped with full Xcode.
compat="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
if [[ -z "${TAKT_SDK:-}" && "$sdk" == /Library/Developer/CommandLineTools/* && -d "$compat" ]]; then
    sdk="$compat"
fi
arch="$(/usr/bin/uname -m)"
optimization="${TAKT_OPTIMIZATION:--O}"
/usr/bin/swiftc -target "$arch-apple-macosx14.0" -sdk "$sdk" "$optimization" -module-cache-path "$root/.build/module-cache" -enable-bare-slash-regex -module-name Takt \
    -o "$bundle/Contents/MacOS/Takt" "$root"/Sources/*.swift
/usr/bin/codesign --force --sign - --options runtime --entitlements "$root/Resources/Entitlements.plist" "$bundle"
