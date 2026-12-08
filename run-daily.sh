#!/bin/zsh
set -euo pipefail

root="${0:A:h}"
bundle="${1:-$root/build/Takt.app}"
bridge="${2:-$root/.build/schedule}"
bridge="${bridge:A}"
if [[ ! -x "$bundle/Contents/MacOS/Takt" ]]; then
    print -u2 "Takt-Build fehlt unter $bundle. Baue Takt mit $root/build.sh."
    exit 1
fi
configured=$(/usr/bin/plutil -extract TaktScheduleDirectory raw -o - "$bundle/Contents/Info.plist" 2>/dev/null || true)
if [[ "$configured" != "$bridge" ]]; then
    print -u2 "Der Takt-Build verwendet einen anderen Ablaufordner. Erwartet: $bridge."
    exit 1
fi
/bin/mkdir -p "$bridge"
today=$(TZ=Europe/Berlin /bin/date '+%Y-%m-%d')
request="$bridge/daily.request"
receipt="$bridge/daily.status"

# Join an outstanding request so concurrent automation invocations can use the same receipt.
if [[ -f "$request" ]]; then
    request_day=$(TZ=Europe/Berlin /usr/bin/stat -f '%Sm' -t '%Y-%m-%d' "$request" 2>/dev/null || true)
    if [[ "$request_day" != "$today" || ! -s "$request" ]]; then /bin/rm -f "$request"; fi
fi
nonce=$(/usr/bin/uuidgen)
pending=$(/usr/bin/mktemp "$bridge/.request.XXXXXXXX")
trap '/bin/rm -f "$pending"' EXIT
print -r -- "$nonce" > "$pending"
if ! /bin/ln -h "$pending" "$request" 2>/dev/null; then
    current=$(/bin/cat "$request" 2>/dev/null || true)
    if [[ -n "$current" ]]; then
        nonce="$current"
    elif ! /bin/ln -h "$pending" "$request" 2>/dev/null; then
        print -u2 'Die Anfrage für den Tagescheck konnte nicht gespeichert werden.'
        exit 1
    fi
fi

if ! /usr/bin/open -gj -a "$bundle"; then
    print -u2 'Takt konnte von diesem Prozess aus nicht geöffnet werden. Warte auf eine bereits laufende Instanz.'
fi
for attempt in {1..96}; do
    if [[ -f "$receipt" ]]; then
        lines=("${(@f)$(<"$receipt")}")
        if [[ "${lines[3]:-}" == "$nonce" ]]; then
            print -r -- "${lines[1]}" "${lines[4]}" "(${lines[5]})"
            [[ "${lines[2]}" == completed || "${lines[2]}" == skipped ]]
            exit $?
        fi
    fi
    /bin/sleep 5
done
print -u2 'Takt hat den täglichen Check noch nicht bestätigt. Prüfe den App-Start und den Status unter Quellen & Check.'
exit 1
