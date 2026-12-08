#!/bin/zsh
set -euo pipefail

root="${0:A:h}"
bundle="${1:-$root/build/Takt.app}"
plan="$HOME/Library/Application Support/Takt/Plan.json"

memory_value() {
    /usr/bin/plutil -extract "workspaceMemory.$1" raw -o - "$plan" 2>/dev/null || true
}

if [[ "$(memory_value enabled)" != true || -z "$(memory_value weeklyReviewEnabledSince)" ]]; then
    print 'Takt · Freitagsrückblick pausiert.'
    exit 0
fi

if [[ "$(TZ=Europe/Berlin /bin/date +%u)" != 5 ]]; then
    print 'Takt · Der geplante Rückblick läuft freitags.'
    exit 0
fi
today=$(TZ=Europe/Berlin /bin/date +%F)
friday=$(TZ=Europe/Berlin /bin/date -j -f '%Y-%m-%d %H:%M:%S' "$today 17:00:00" +%s)
cutoff=$((friday - 978307200))
completed() {
    local through
    through=$(memory_value weeklyReviewThrough)
    [[ -n "$through" ]] && (( through >= cutoff ))
}

if ! completed; then
    if [[ ! -x "$bundle/Contents/MacOS/Takt" ]]; then
        print -u2 "Takt-Build fehlt unter $bundle. Baue Takt mit $root/build.sh."
        exit 1
    fi
    if ! /usr/bin/open -gj -a "$bundle"; then
        print -u2 'Takt konnte von diesem Prozess aus nicht geöffnet werden. Warte auf eine bereits laufende Instanz.'
    fi
    for attempt in {1..85}; do
        if completed; then break; fi
        /bin/sleep 4
    done
fi
if completed; then
    print 'Takt · Freitagsrückblick im Codex-Gedächtnis gespeichert.'
else
    print -u2 'Takt hat den Freitagsrückblick noch nicht gespeichert. Prüfe den Status unter Quellen & Check → Gedächtnis.'
    exit 1
fi
