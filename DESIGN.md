# Takt

Eine persönliche Tagesplanung aus Aufgaben, Terminen und Fundstellen.

## Bildwelt: Abreißkalender

Jeder Tag ist ein Blatt eines Abreißkalenders. Die Fensterfläche ist die kobaltblaue Papp-Rückwand, auf ihr liegen Blätter aus dünnem Kalenderpapier mit schwarzem Druck. Am oberen Rand jedes Blatts läuft eine gepunktete Abrisskante, darunter schauen die Kanten der nächsten Blätter hervor. Hell ist das Blatt bei Tageslicht, dunkel ein warmes Papier unter der Lampe.

## Farben (`Sources/Theme.swift`, `Tone`)

| Rolle | Hell | Dunkel |
|---|---|---|
| Rückwand `backing` | #1F3FA8 | #132A6E |
| Rückwand tief `backingDeep` (Auswahl) | #16317F | #0C1C4F |
| Schrift auf Rückwand `onBacking` / `onBackingMuted` | #FFFFFF / #CAD4F3 | #F3F4F7 / #AEBBE3 |
| Blatt `canvas` | #F3F2EE | #262420 |
| Feld `panel` | #EAE8E1 | #2F2D28 |
| Druck `ink` / `muted` | #16171A / #555A63 | #EDECE7 / #AEB1B9 |
| Linie `line` / Abrisskante `perforation` | #D9D7D0 / #B9B6AE | #433F38 / #7A7670 |
| Kobalt-Akzent `blue`, Hauptaktion `action` | #1F3FA8 | #9DB6FF / #3A5BC7 |
| Sonntagsrot `red` (Sonntag, überfällig, hohe Priorität) | #C0231B | #FF7A6E |

Rot steht immer zusammen mit Text oder Position, nie als einziges Signal. Projektfarben: Kobalt, Kiefer, Pflaume, Ocker, Rot.

## Schrift

SF Pro für alles. Nur Tageszahlen nutzen die schmale Variante (`Print.dayNumber`, `.width(.compressed)`, fett): 150 pt im Tageskopf (104 pt bei schmalem Fenster), 58 pt im nächsten Blatt, 30 pt in Kalender-Tagesköpfen, 18–22 pt in Wochenstreifen und Monatszellen. Uhrzeiten mit Tabellenziffern.

Alle übrigen Größen kommen aus `TextSize` (`Sources/Theme.swift`): micro 11, caption 12, small 13, body 13, heading 15, title 20, display 24, page 28, hero 43. Kleiner als 11 pt wird nichts gesetzt. Die Darstellungsoption skaliert alle Stufen bis 2×.

## Radien

`Radius.small` 4 (Etiketten, Felder auf dem Blatt, Tageskästchen), `Radius.control` 5 (Knöpfe, Zeilen, Suchfeld), `Radius.card` 9 (Karten, Canvas-Knoten). Blattkanten bleiben 4/2.

## Bewegung

Eigene Knöpfe antworten beim Drücken mit 0,97-facher Größe und dunklerer Fläche (120 ms ease-out), Zeilen zeigen gedrückt ihre Auswahlfarbe. Das Abreißen läuft als Feder (350 ms, ohne Nachschwingen), kippt 12° und fällt um gut ein Drittel der Fensterhöhe; während der Bewegung ist „Tag abreißen“ gesperrt.

## Bausteine

- `PaperSheet`: Blatt mit Abrisskante, Eckenradius 4/2 pt, weicher Schatten, optional gestapelte Kanten darunter. Jede Hauptansicht liegt über `onSheet` als Blatt auf der Rückwand.
- `Perforation`: gepunktete Abrisskante.
- `Mark`: Programmzeichen als kleines Abreißblatt mit rotem Kopf.
- `ActionStyle` und `RowStyle` haben eine Variante `onBacking` für Steuerelemente auf der Rückwand.

## Ansichten

- **Heute** ist das oberste Blatt: große Tageszahl, Wochentag, Monat und KW, darunter Überfällig, Termine als gedruckte Fahrplanzeilen, Aufgaben, Quellenstatus. Am Fuß „Tag abreißen“: Das Blatt kippt an der linken oberen Ecke weg (ca. 350 ms), das nächste Blatt blendet ein; bei „Bewegung reduzieren“ nur Überblendung. Abgerissen zeigt das Blatt morgen, offene Aufgaben von heute unter „Von … übrig“, mit „Blatt zurückholen“.
- **Rechte Spalte** auf der Rückwand (ab 860 pt Breite): nächstes Blatt mit Tageszahl, Wochenstreifen aus kleinen Blättern (aktiver Tag schwarz), oberster Vorschlag als kleines Blatt mit Zähler. Schmal wandert sie als Feld ans Blattende.
- **Kalender**: Tagesköpfe mit schmalen Tageszahlen, heute als schwarzes Feld, Sonntag rot.
- **Vorschläge**: jeder Vorschlag ein eigenes Blatt; die Quelle steht unter einer Linie auf demselben Blatt.
- **Seitenleiste** auf der Rückwand: native `NavigationSplitView`-Seitenleiste (Pfeiltasten, ein- und ausblendbar mit ⌃⌘S), weiße Schrift, Auswahl in tieferem Kobalt, Projektsymbole auf kleinen Papieretiketten. Sie ist die einzige Navigation; „Kalender“ ist ein Ziel wie die anderen.
- **Quellenstatus** zeigt genau einen Zustand (prüft gerade, fehlgeschlagen, mit Problemen, pausiert, heute ungeprüft, heute geprüft). Während eines Laufs werden alte Fehler ausgeblendet; nach Fehlern stehen „Erneut prüfen“ und „Quellen & Check öffnen“ direkt darunter.
- **Hinzufügen** sieht auf jedem Blatt gleich aus: Plus, blaue Beschriftung, Zeilenhöhe (`addRow`). Nur die Werkzeugleiste hat den hervorgehobenen Knopf „+ Aufgabe“.

## Bedienung

macOS-Steuerelemente für Datumsauswahl und Formulare bleiben nativ. Symbole sind beschriftet, Tageszahlen haben vollständige VoiceOver-Labels.

Menüleiste: Ablage (⌘N, ⇧⌘N, Projekt), Bearbeiten (⌘Z/⇧⌘Z für Planänderungen, ⌘F Suche), Gehe zu (⌘1–⌘8), Tag (⇧⌘D abreißen oder zurückholen, ⌘R Quellen prüfen), Hilfe (⇧⌘K Kurzbefehle, Beispielansicht), Darstellung (⌃⌘S Seitenleiste), ⌘, öffnet Quellen & Check. Rückgängig betrifft nur Einträge, Projekte, Vorschläge, Ziele und Canvas-Positionen, nie Scan-Ergebnisse oder Einstellungen.
