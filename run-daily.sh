#!/bin/zsh
set -euo pipefail

bundle="${1:?Pfad zu Takt.app fehlt}"
bridge="${2:?Pfad zum Ablaufordner fehlt}"
today=$(TZ=Europe/Berlin /bin/date '+%Y-%m-%d')
receipt="$bridge/daily.status"
if [[ -f "$receipt" ]] && [[ "$(<"$receipt")" == "${today}"* ]]; then
    /bin/cat "$receipt"
    exit 0
fi
/usr/bin/touch "$bridge/daily.request"
if ! /usr/bin/open -gj -a "$bundle"; then
    print -u2 'Takt konnte von diesem Prozess aus nicht geöffnet werden. Warte auf eine bereits laufende Instanz.'
fi
for attempt in {1..96}; do
    if [[ -f "$receipt" ]] && [[ "$(<"$receipt")" == "${today}"* ]]; then
        /bin/cat "$receipt"
        exit 0
    fi
    /bin/sleep 5
done
print -u2 'Takt hat den täglichen Check noch nicht bestätigt.'
exit 1
