# Takt · Abnahme der Design- und Bedienbefunde

Geprüft wurde der Arbeitsstand auf `main` ab `276c223`. Die Kennungen beziehen sich auf die Audits und Kritiken vom 14. Dezember 2026 um 01:15, 01:17 und 03:02 UTC. Die Berichte vom 8. und 13. Dezember und die ergänzenden Hinweise aus dem Auftrag sind einbezogen. Der frühere Zusatzbericht lag im Checkout nicht mehr vor.

## Native App

Das separat gebaute Demo-Bundle besitzt eine eigene Bundle-ID, eine getrennte Automationsbrücke und ein isoliertes Testverzeichnis. Nach Prüfung der Signatur meldete macOS den vollständigen Start mit `--demo`. Der Testprozess wurde anschließend beendet. Das Rendering lief mit SwiftUI und AppKit in einem separaten Prüffenster mit Beispielplan. Bei 840 × 642 pt wurden zwölf Kombinationen aus Ansicht, Schrift und Farbschema geprüft.

| Befund | Ergebnis und Prüfung |
|---|---|
| A1, F1 · Seitenleiste | Kopf, scrollende Liste und Fuß „Quellen & Check“ haben eigene Flächen. Mit 18 zusätzlichen Projekten enthielt die Liste 32 Zeilen. Nach dem Scrollen erfasste der sichtbare Bereich in allen zwölf Durchläufen die komplette letzte Zeile. Bei 200 % im Ziel-Canvas endete die Zeile bei 1.165 pt und der sichtbare Ausschnitt bei 1.175 pt. Beide Werte sind Koordinaten innerhalb der gescrollten Liste. Auch der Titel blieb nach dem Scrollen frei. |
| A2, F2 · Kontrast | Beide Erscheinungsbilder der Vorschlagsfilter gerendert. Der aktive Filter meldet den Auswahlstatus auch an Bedienungshilfen. Berechneter sRGB-Kontrast für den aktiven Filter in Hell und Dunkel 16,0 und 13,1 zu 1. Weißer Text auf der primären Aktionsfarbe erreicht 8,99 und 4,79 zu 1. Die Werte beziehen sich auf Text und Füllung im Normalzustand. Die native Speicheraktion verwendet die globale Aktionsfarbe. |
| A3, A4 · Schrift und Zeilen | Heute, Kalender, Canvas und Vorschläge mit 100 bis 200 % geprüft. Bei 140 % blieben drei Zeilen Aufgabentitel, Fälligkeit, Priorität und Projekt sichtbar. Uhrzeiten bleiben zusammen. Aufgabenmetadaten und Vorschlagstyp mit Datum können untereinander stehen. Der Kalender wechselt bei knappem Platz in eine zweizeilige Werkzeugleiste. Die Projektliste erlaubt zwei Zeilen. Hilfe und Canvas-Inspektor zeigen lange Namen vollständig. |
| F3, F9 · Heute | Das kompakte Kalenderblatt zeigt den obersten Vorschlag samt Anzahl und einen direkten Sprung zum Aufgabenabschnitt, wenn Aufgaben anstehen. Der Kopf wird auch bei geringer Höhe kleiner. Bei 140 und 200 % sind der Vorschlag und der Sprung direkt sichtbar. Lange Tageslisten bleiben scrollbar. |
| A5, F7 · Canvas bedienen | Vier Richtungstasten im Inspektor, Kontextmenü, Ziehgriff und benannte Bedienungshilfeaktionen. Im Prüffenster verschoben Rechts und Abwärts einen fokussierten Knoten von (126, 58) nach (150, 58) und (150, 82). Die gespeicherten Blattkoordinaten bleiben bei einer Schriftänderung stabil. |
| F8 · Canvas verstehen | Das Beispiel „Umzug abschließen“ erklärt, worin sich Zielzugehörigkeit und Reihenfolge unterscheiden. Der Einstieg benennt die erste Aktion. Die leere Fläche bietet Verknüpfen erst ab zwei vorhandenen Aufgaben an. Bei 200 % scrollt der Inhalt innerhalb des verfügbaren Blatts. |
| A6, F4 · Kalender | Die 48 leeren Halbstunden je Tag sind Klick- und Ablageflächen. Im Tageskopf gibt es ein Erstellen-Ziel je Datum. Im Prüffenster wählte ↑ ab 08:00 die Zeit 08:30, Enter löste genau eine Erstellung aus. Das Raster überspringt ungültige Ortszeiten. Die Wochenansicht zeigt die seitliche Fortsetzung und öffnet direkt die Tagesansicht. Bei geringer Höhe fasst die Überlaufanzeige Ganztagstermine zusammen. Kalender bei 100, 140 und 200 % gerendert. |
| A7 · Bewegung und Befehle | Codepfade für eigene Druck- und Hovereffekte, Seitenleiste, Abriss und Rückholen kontrolliert. Die Systemoption unterdrückt Bewegung. Die Befehle für Seitenleiste und Navigation wechseln direkt. Abriss und Rückholen prüfen den Animationszustand. |
| A8 · Suche | Projektauflösung über ein Verzeichnis nach ID. Der Index entsteht bei Bedarf. Suchläufe starten nach 120 ms Eingabepause außerhalb des UI-Threads. Bei neuer Eingabe wird der vorige Lauf abgebrochen. Tests für Projekt, mehrere Wörter, Großschreibung, Vorschlagsgrund, Datei und leere Treffer. Suche im Beispielplan gerendert und mit großem Bestand gemessen. |
| A9, F5 · Schnellerfassung | Ungültige Datumsangaben zeigen gültige Beispiele und „Datum eingeben …“. Automatische, manuelle und undatierte Eingaben werden getrennt verarbeitet. Der Test für die Schnellerfassung prüft unter anderem ungültige Daten und den Jahreswechsel. |
| F6 · Vorschläge | Die Tastenhilfe erscheint über „Tastaturaktionen“ oder bei Kartenfokus. Filter und Kartenaktionen passen sich der Breite an. Hell und dunkel mit Beispielvorschlägen gerendert. |
| A10 · Quellen | Lokale Laufzeit und CPU-Profil mit großem Bestand geprüft. Die Quellenaktivierung vermeidet vollständige Projektfilter. Beim Abgleich werden offene Ziel-IDs und gültige Projekte einmal erfasst. Die Sortierung berechnet die Priorität je Vorschlag einmal und nutzt das Ergebnis bis zur nächsten Änderung oder zum nächsten Tag. Regressionstests decken inaktive Quellen, doppelte Vorschläge, geschlossene Ziele, entfernte Projekte und die Sortierreihenfolge ab. |

## Hinweise vom 8. und 13. Dezember

- Die Schnellerfassung verbindet Titel, Datum und Projekt. Manuelle Auswahl, Datumsvorschau, Eingang und Detailansicht sind vorhanden. In Heute stehen überfällige Aufgaben und neue Hinweise früh auf dem Blatt.
- Tagescheck und Wochenlauf verwenden denselben Standardpfad für das App-Bundle. Beide Startskripte wurden im Quelltext verglichen. Quellenstatus, Zeitpunkt der letzten Prüfung und Fehlerbehandlung stehen zur Verfügung.
- Aufgaben haben eigene Erinnerungsregeln. Die App meldet Fehler beim Planen von Benachrichtigungen. Vorschläge bieten Beleg, Entscheidung, Rückstellung und Rückgängig. Aufgaben-, Import- und Vorschlagslisten laden Zeilen nach Bedarf. Die Leermeldung im Gedächtnis bezieht sich auf eigene Dateien.
- Menübefehle, Suche, native Seitenleiste, Rückgängig, Sperre gegen mehrfaches Abreißen und die Schriftstufen waren schon vorhanden. Wiederholte Datumsbeschriftungen verwenden einen nach Zeitzone und Format getrennten Zwischenspeicher mit höchstens 64 Formatierern.

## Laufzeitmessungen

Drei Vergleichsläufe je Stand. Die Tabelle zeigt den Median in Millisekunden. Optimierte Swift-Binaries, lokaler Beispielplan mit 20.000 Einträgen, 2.000 Projekten, 5.000 Vorschlägen und 5.000 Dateidatensätzen. Die Vorschläge verteilen sich auf 17 Fälligkeitstage. Die Suche prüft Zeichenfolgen mit der lokalisierten Standardsuche. Gemessen wurden Aufbau und Trefferberechnung ohne Darstellung und ohne die Eingabepause. Alle fünf Abfragen ergaben in beiden Ständen jeweils 20.000, 560, 15, 15 und 0 Treffer.

| Messschritt | Vorher (ms) | Nachher (ms) |
|---|---:|---:|
| Suchindex aufbauen | 1 160,12 | 9,35 |
| „Bericht“ | 351,70 | 34,07 |
| „Änderungen 99“ | 430,00 | 103,45 |
| „anfrage 123“ | 348,36 | 34,91 |
| „Datei 123“ | 357,51 | 34,25 |
| „fehlt“ | 343,47 | 31,57 |
| 5.000 Vorschläge beim ersten Zugriff sortieren | 317,24 | 21,17 |
| 5.000 Quellenvorschläge abgleichen | 120,09 | 8,98 |
| 5.000 Datumsbeschriftungen formatieren | 431,52 | 2,86 |
| 100 Durchläufe über die vier Quellenarten | 0,95 | 0,18 |

Die Rangfolge und der Indexaufbau werden getrennt ausgewiesen. Beim Ausgangsstand enthielt der Indexaufbau bereits eine Sortierung. Die beiden Zeilen dürfen für diesen Stand nicht addiert werden. Ein erneuter Abruf der sortierten Vorschläge dauerte nach der Änderung 0,02 ms. Das macOS-Zeitprofil mit `sample` zeigte im Ausgangsstand wiederholte Rangberechnungen und Projektabfragen beim Aufbau des Index. Bei der Quellenprüfung zielten 5.000 Vorschläge auf offene Einträge. Alle 5.000 wurden in beiden Ständen übernommen. Bei den 100 Quellenprüfungen stand der aktive Projektordner am Ende von 2.001 Projekten.

## Weboberflächen

Die drei HTML-Entwürfe „abreisskalender“, „durchschlag“, „fallblatt“ sind als statische Skizzen gekennzeichnet. Die Navigation ist als Beispielinhalt erkennbar. Tab und Enter erreichten jeweils den Hauptbereich. Überschriften, Tagesplan und Tabellenspalten tragen ihre Bedeutung auch für Hilfstechniken. Chromium prüfte alle drei Skizzen und die Handbibliothek bei 320, 375, 768, 1.024, 1.361, 1.440 und 1.920 CSS-Pixeln. Keine der 28 Kombinationen hatte horizontalen Seitenüberlauf.

Die Handbibliothek liegt unter `../EmSymBibo`. Von den 271 im Checkout entfernten Dateien sind außerhalb alle vorhanden. Geändert wurden dort nur die Oberfläche, der SVG-Generator, dessen Laufzeitcode und das erzeugte Paket.

| Webbefund | Prüfung |
|---|---|
| Überlauf und Feldnamen | Galerie bei 320 px und maximaler Gestengröße, Detaildialog bei 320 × 576 px geprüft. Suchfeld, Farbwähler, Größenwahl und PNG-Größe sind beschriftet. Der Dialog verwendet den Gestennamen. |
| Tastatur und Fokus | Ein Tab-Stopp je Auswahlgruppe. Pfeile, Pos1 und Ende wechseln die Auswahl. Nach dem Wechsel im Dialog behält die neue Farbprobe den Fokus. Escape bringt ihn nach dem Neuaufbau zur gleichen Karte zurück. |
| Status und Kopieren | Trefferzahl und Meldungen werden als Status bereitgestellt. Test mit leerem Ergebnis, simuliertem Schreibfehler und erfolgreichem Kopieren. Der Dialog markiert im Fehlerfall den Code. Die zweite Meldung blieb trotz des ersten Timers sichtbar und verschwand anschließend. |
| Bewegung und Farbe | Chromium mit reduzierter Bewegung geprüft. Farbzustände haben zusätzlich sichtbare Auswahlzeichen, Tastaturfokus und benannte Optionen. Ungültige URL-Parameter lösen eine gültige Voreinstellung aus. |
| SVG-Daten | Das Skript wird verzögert geladen. Eigene Zählgesten nutzen pro Form eine gemeinsame Geometrie. Das lokale Skript sank von 1.987.180 auf 1.410.118 Byte, um 29,0 %. Im Vergleich aller 45 Gesten mit jeweils sieben Farbvarianten und zwei Ausrichtungen waren alle 630 SVG-Ausgaben zeichengetreu gleich. |

## Prüfnachweise

Die lokalen Nachweise liegen im ignorierten Ordner `.build/review`. Ein Bereinigen der Build-Artefakte entfernt auch diese Dateien.

- Die zwölf Fensteraufnahmen heißen `proof-*.png`. Die gemessenen Listengrenzen stehen in `ax-confirm.log`. Das Protokoll `events.log` enthält die Tastenprobe für Kalender und Canvas.
- Die Messreihen stehen in `previous-1.txt` bis `previous-3.txt` und `current-1.txt` bis `current-3.txt`. Die Swift-Prüfprogramme heißen `Baseline.swift` und `Final.swift`. Das CPU-Profil liegt in `original.sample`.
- Die Browser-Ergebnisse stehen in `browser-verified.log`. Für die gemeldeten Kontrastwerte wurden die Farben anhand der relativen Helligkeit der sRGB-Werte aus dem Quellcode berechnet.

## Abschlussprüfungen und Grenzen

- Der optimierte Demo-Build mit eigener Bundle-ID wurde signiert und mit `codesign --verify --deep --strict` geprüft. Der Start mit `--demo` und `TAKT_TEST_DIRECTORY` wurde über die macOS-Prozessverwaltung bestätigt. Für die Ansichtsprüfung wurde derselbe SwiftUI-Code mit AppKit gehostet. Projekte und Langtexte stammten aus Testdaten.
- Erfolgreich liefen über zsh `run-deadline-checks.sh`, `run-proposal-checks.sh`, `run-quick-capture-checks.sh`, `run-source-checks.sh`. Auch `node --test Tests/portal-mail.test.js` bestand. Die zusätzlichen Such- und Quellentests sind in `Tests/SourceCheckTests.swift` enthalten.
- Die Tastaturprobe nutzte direkte macOS-Tastenereignisse im eigenen Prüffenster. Der Prüfaufbau setzte den Startfokus auf den Tageskopf bzw. den Canvas-Knoten. Die vollständige Tab-Reihenfolge mit VoiceOver, Systemanimationen bei aktivierter Bewegungsreduktion und die Webansichten in Safari sind noch manuell zu prüfen.
- Die Messung betrifft die lokale Suche und Verarbeitung synthetischer Vorschläge. Laufzeiten externer Mailkonten, GitHub, Codex, Apple-Kalender und die Zustellung echter Systembenachrichtigungen hängen von Konten, Netz und Berechtigungen ab und sind außerhalb der Demo-Prüfung geblieben.
