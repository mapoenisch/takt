# Takt · Umsetzungsplan

**Ziel**  
Aufgaben schnell erfassen, kritische Eingänge und Fristen erkennen und Vorschläge mit ihrem Beleg abarbeiten. Anschließend die restlichen Befunde aus Audit und Critique umsetzen.

**Grundlage**  
[Audit](../../../.impeccable/audit/2026-12-08T07-40-40Z__project.md) und [Critique](../../../.impeccable/critique/2026-12-08T07-40-40Z__sources-app-swift.md). SwiftUI und AppKit bleiben die Basis. Neue Eigenschaften alter Pläne müssen optional rekonstruierbar sein. Externe Datenquellen nutzen die vorgesehenen Schnittstellen und Benutzerfreigaben.

## 1. Schnellerfassung

- [ ] `QuickCapture` für die kurze Eingabe mit Tastaturfokus einbauen. `⌘N`, der Toolbar-Knopf und ein globaler macOS-Kurzbefehl sollen dieselbe Erfassung öffnen.
- [x] Deutsche Angaben wie „morgen um 10 Uhr“, Wochentage und eindeutige Datumsangaben lokal erkennen. Titel, Datum und Projekt vor dem Speichern zeigen und einzeln korrigierbar machen. Ohne Datum und Projekt landet ein Eintrag im Eingang.
- [x] Den vollständigen Editor über „Details“ erreichbar halten. Parser mit der Berliner Zeit, leeren Eingaben, ungültigen Uhrzeiten und Datumswechsel am Jahresende prüfen.

## 2. Eingänge, Fristen und Zuverlässigkeit

- [x] In `Analysis.swift`, `Store.swift` und dem Quellenstatus BA-Portalhinweise als eigene Einschaltsource einbinden. Aus einem gültigen Signal entsteht ein belegter Prüfhinweis mit offiziellem Portal-Link. Derselbe Hinweis soll beim nächsten Check keinem zweiten Eintrag entsprechen.
- [x] Im Bereich Heute Status, Laufzeit, konkrete Fehler und offene Prüfhinweise zeigen. Tages- und Wochenautomation sollen denselben Projekt-Build ansprechen. Ein fehlerhafter oder ausgelassener Lauf muss nachvollziehbar sein.
- [x] Frist, Arbeitszeit und Erinnerungen bei Aufgaben trennen. Im Aufgaben-Editor Erinnerungen, Wiedervorlage und „Warte auf Antwort“ abbilden. Bei Benachrichtigungsfehlern einen konkreten Status anzeigen.
- [x] Mit Beispieldaten die Eingangskennung, wiederholte Scans, alte Pläne, abgeschlossene Aufgaben und ausstehende Antworten prüfen.

## 3. Vorschläge prüfen

- [x] In `App.swift` und `ReviewViews.swift` Beleg, Datum, Grund und Aktionen zusammen zeigen. Übernehmen, Öffnen, Zurückstellen und Verwerfen per Tastatur ermöglichen. Rückfragen und Aktualisierungsvorschläge behalten die Detailprüfung.
- [x] Mit Beispieldaten die direkte Übernahme, Rückstellung und erneute Anzeige, Quellensprung und Fehler beim Speichern prüfen.

## 4. Integrationen und Organisationsfunktionen

- [x] Ausgewählte Kalender über EventKit nach Freigabe lesend einbinden. Für mobile Eingabe Apple Erinnerungen als Eingang und für Dokumente einen macOS-Importweg aus anderen Apps anbieten. Offene Vorgänge brauchen einen optionalen Portal-Link.
- [x] Aufgaben per Ziehen und per Tastaturalternative in ein Zeitfenster legen. Terminbelegung aus eingebundenen Kalendern sichtbar machen.
- [x] Gespeicherte Filter für Jobcenter, Wiedervorlagen und Fristen der nächsten sieben Tage anbieten. Mobile Erfassung und plattformübergreifende Synchronisierung sind getrennt zu prüfen. Vollständiger Portalabruf setzt eine unterstützte Zugriffsmöglichkeit voraus.

## 5. Audit und Critique abschließen

- [ ] Formen an kleine Fenster anpassen, Fokus- und Lesereihenfolge prüfen und Bedienelemente eindeutig beschriften. Kalenderzugänge und Hilfetexte auf ihren jeweiligen Zweck prüfen.
- [x] Große Aufgaben-, Import- und Vorschlagslisten verzögert aufbauen und mit hoher Zeilenzahl prüfen. Gedächtnis-Leermeldung korrigieren.
- [ ] Ersten Weg von eingefügtem Text zu einer bestätigten Aufgabe führen. Hell- und Dunkelmodus, Tastatur, Fenstergrößen, App-Start und relevante Altbestände prüfen.
- [ ] Abschließend bauen, den laufenden Build prüfen und Abnahme samt konkreter Restpunkte dokumentieren.

## Abnahme

- Signierter macOS-Build, Swift-Tests für Schnellerfassung, Fristen, Wiedervorlagen, Vorschlagsprüfung und Quellenstatus. Die BA-Mail-Tests verwenden ausschließlich synthetische Nachrichten.
- Im getrennten Testplan mit 1.203 offenen Vorschlägen und 1.200 Importen wurden Quellsprung, direkte Übernahme, Rückstellung und der Kalender-Arbeitsblock geprüft. Die Datumsvorschau zeigte Mittwoch, 9. Dezember, 10 Uhr.
- Die Tastenaktion zum Speichern ist nach einem Laufzeitbefund auf Auswertung beim Auslösen umgestellt. Der korrigierte Build ist signiert. Die Desktop-Verbindung lief beim erneuten Test ab.
- Tages- und Wochenautomation zeigen auf denselben Build. Die eingerichteten Zeitpläne sind weiterhin aktiv.
- Die Farbrollen der Standardflächen erreichen in Hell und Dunkel mindestens 4,5 zu 1. Ein vollständiger VoiceOver-Lauf sowie ein Lastprofil mit Instruments stehen aus.
- Apple Mail, EventKit, iPhone-Übernahme und native Zustellung benötigen reale Systemfreigaben für einen Live-Test. Der persönliche BA-Postfachinhalt bleibt im Portal. Takt verarbeitet das E-Mail-Signal und bewusst übernommene Auszüge oder Dateien.
