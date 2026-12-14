# Takt

Takt ist eine native macOS-App für Aufgaben, Termine, Projekte und Fundstellen aus einem täglichen Codex-Quellencheck. Beim ersten Start ist eine gekennzeichnete Beispielansicht geöffnet. Mit **Mein Plan** wechselst du zu deinen Daten.

![Startansicht von Takt: Heute mit Vorschlägen, Terminen, Aufgaben und Quellenstatus](docs/screenshots/startseite.png)

Die Abbildung zeigt die gekennzeichnete Beispielansicht der Startseite **Heute**.

## Aufgaben erfassen und einplanen

Öffne **Aufgabe** oder drücke **⌘N**. Solange Takt läuft, öffnet **⌃⇧N** die Erfassung auch aus anderen Apps, sofern der Kurzbefehl frei ist. Gib zum Beispiel „Jobcenter-Unterlagen morgen um 10 Uhr“ ein. Takt zeigt Titel und Fälligkeit vor dem Speichern an. Aufgaben ohne Datum und Projekt landen im **Eingang**.

Im Kalender öffnest du **Aufgaben einplanen** und ziehst eine Aufgabe auf eine Uhrzeit. Alternativ öffnest du die Aufgabe in dieser Leiste per Tastatur oder Klick. Die Arbeitszeit ist ein eigener Kalenderblock. Im Aufgabendetail legst du Frist, Erinnerungen und Wiedervorlage fest. Die Filter in der Seitenleiste zeigen offene Jobcenter-Aufgaben, Wiedervorlagen und Fristen der nächsten sieben Tage.

## Quellen einrichten

1. Öffne **Quellen & Check** und aktiviere **Apple Mail**. Dein E-Mail-Konto muss in Apple Mail eingerichtet sein. Das kann auch ein Gmail-Konto sein.
2. Wähle bei Bedarf deinen **Obsidian-Ordner** oder einen **Projektordner** aus.
3. Klicke **Jetzt prüfen**. macOS fragt beim ersten Mail-Zugriff nach der Automationsfreigabe. Unter **Vorschläge** siehst du die Fundstellen und entscheidest, welche du übernehmen willst.

Takt vergleicht Posteingang und Gesendet der letzten 21 Tage anhand von Antwort-Headern. Ein Gespräch mit eigener Antwort und anschließender Rückantwort erhält mehr Gewicht. Werbung, Serienmails und generische LinkedIn-Einladungen werden herausgefiltert. Unter **Projektfokus** kannst du Jobsuche, Wohnungssuche und Prüfungsvorbereitung einzeln ein- oder ausschalten. Projekte im Plan fließen ebenfalls ein. Thematisch passende offizielle Einladungen können auch ohne vorherige Antwort wichtig sein.

Aktiviere für **Jobcenter / BA-Portal** die E-Mail-Benachrichtigungen im BA-Konto und die passende Quelle in Takt. Erkannte Mitteilungen erscheinen mit Verweis auf das offizielle Portal. Nachricht und Bescheid öffnest du dort. Lade benötigte Schreiben gezielt als PDF in Takt oder füge den relevanten Text ein. **Heute** zeigt den Stand der Quellen und offene Portalhinweise.

Unter **Quellen & Check → Apple-Quellen** kannst du ausgewählte macOS-Kalender zusätzlich einblenden. Sie dienen als schreibgeschützte Belegung. Für unterwegs kannst du auf dem iPhone eine iCloud-Erinnerungsliste verwenden und die offenen Einträge in Takt übernehmen. Beide Zugriffe brauchen die jeweilige macOS-Freigabe.

## Projekte und Symbole

Mit **+** neben **Projekte** wählst du einen vorhandenen Dateiordner, ein GitHub-Repository, ein KI-Projekt oder ein freies Projekt. Für GitHub kannst du aus den Repositories deines angemeldeten GitHub-CLI-Kontos wählen oder Besitzer/Repository beziehungsweise einen Repository-Link eingeben. Ein KI-Projekt kann einen Anbieter, einen HTTPS-Projektlink und einen Arbeitsordner erhalten.

Für Projekte mit Ordner oder Repository lässt sich der Quellencheck einzeln aktivieren. Takt liest daraus Markdown- und Textdateien beziehungsweise ausgewählte offene GitHub-Issues. Im Projekt kannst du den verknüpften Ordner oder Link öffnen. Die **Symbolbibliothek** lässt sich nach Namen und Kategorien durchsuchen. Gewählte Symbole erscheinen in der Seitenleiste.

## Dateien und Entscheidungen

Ziehe Dokumente oder Bilder auf **Dateien** oder wähle sie im Dateidialog aus. Unterstützt sind Markdown, Text, CSV, PDF, DOCX, DOC, RTF, ODT sowie gängige Bildformate wie PNG, JPG und HEIC. Google Docs lassen sich als DOCX- oder PDF-Export importieren. Für Bilder und Scan-PDFs nutzt Takt die Texterkennung von macOS. Bis zu 50 MB pro Datei und 40 PDF-Seiten werden berücksichtigt. Bei umfangreichen Dokumenten zeigt die App Teilimporte an.

Markierten Text kannst du über den macOS-Dienst **Text an Takt senden** in das Textfeld übernehmen. Für unterstützte Dateitypen kannst du im Finder auch **Öffnen mit → Takt** wählen. Die Analyse startet nach deiner Bestätigung. In **Vorschläge** siehst du vor der Übernahme den Beleg und kannst Einträge zur späteren Prüfung zurückstellen.

Die Dateiübersicht führt erkannte Angaben mit Beleg und gegebenenfalls Seite auf. Termine, Aufgaben und Aktualisierungen für bestehende Einträge erscheinen als Vorschläge. Rückfragen, Voraussetzungen und Hinweise zeigen zwei oder drei Optionen. Die empfohlene ist vorausgewählt und wird erst mit **Entscheidung anwenden** übernommen. Unter **Eigene Entscheidung** kannst du einen freien Text festhalten. Je nach Option wird beim Speichern eine Klärungsaufgabe angelegt. Offene Voraussetzungen werden beim Abschließen eines Eintrags nochmals angezeigt.

Codex erhält für die Analyse Textauszüge. Importdateien werden lokal unter `~/Library/Application Support/Takt/Imports` gespeichert. Termine und Aufgaben speichert Takt lokal unter `~/Library/Application Support/Takt/Plan.json`. Der Kalender zeigt die Einträge aus Takt. Der Quellencheck liest und analysiert, er sendet keine E-Mails.

Der tägliche Lauf im zugehörigen Codex-Chat beginnt um 08:30 Uhr Berliner Zeit. Für den Hintergrundstart müssen der Mac und Codex für lokale Ausführung verfügbar sein. Bei verpasstem Start holt Takt den Lauf nach, wenn du die App am selben Tag öffnest. Solange keine Quelle verbunden ist oder der Schalter unter **Quellen & Check** aus ist, überspringt Takt die Analyse. Wenn du das ursprüngliche App-Bundle verschiebst, muss der Pfad des Automationsaufrufs angepasst werden.

## Weitere Ansichten

In der Seitenleiste erreichst du außerdem **Eingang**, **Demnächst**, **Kalender**, **Ziel-Canvas**, **Vorschläge**, **Dateien** und **Erledigt**. Der **Ziel-Canvas** verknüpft deine Aufgaben auf einem Board mit den Zielen deines Plans. Unter **Darstellung › Schriftgröße** (⌘+ und ⌘−) vergrößerst du Texte und Menübefehle stufenweise bis zur doppelten Größe.

## Lokal bauen

Auf einem Mac mit Swift und installiertem macOS-SDK baut `./build.sh` ein lokal signiertes App-Bundle unter `build/Takt.app`. `zsh run-daily.sh` und `zsh run-weekly.sh` öffnen standardmäßig diesen Build. Der Tagescheck umfasst bei einem eigenen Build optional `zsh run-daily.sh <App-Bundle> <Ablaufordner>` mit dem beim Build angegebenen Ablaufordner. Die Codex-CLI muss für den Quellencheck lokal installiert und angemeldet sein.

Die Checks unter `Tests/` laufen lokal mit `zsh Tests/run-deadline-checks.sh`, `zsh Tests/run-proposal-checks.sh`, `zsh Tests/run-quick-capture-checks.sh` und `zsh Tests/run-source-checks.sh`. In GitHub Actions laufen sie zusammen mit der CodeQL-Analyse bei jedem Pull Request und auf `main`.

Sicherheitslücken bitte privat melden und nicht als öffentliches Issue, siehe [SECURITY.md](SECURITY.md).

Die Gestaltung verwendet die Prüfschritte von Impeccable und Unslop von Damir Sokolovsky (@heydamir).
