import Foundation

@main
struct QuickCaptureProbe {
    static func main() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let now = ISO8601DateFormatter().date(from: "2026-12-08T08:00:00Z")!
        let example = QuickCaptureText("Jobcenter-Unterlagen morgen um 10 Uhr", now: now, calendar: calendar)
        precondition(example.title == "Jobcenter-Unterlagen")
        precondition(example.date.map { calendar.component(.day, from: $0) } == 9)
        precondition(example.date.map { calendar.component(.hour, from: $0) } == 10 && example.timed)
        precondition(QuickCaptureText("Fiktive Unterlagen 31.02.", now: now, calendar: calendar).invalid)
        precondition(QuickCaptureText("Test morgen um 25:30", now: now, calendar: calendar).invalid)
        precondition(QuickCaptureText("Stelle recherchieren", now: now, calendar: calendar).date == nil)
        let yearEnd = ISO8601DateFormatter().date(from: "2026-12-31T14:00:00Z")!
        let january = QuickCaptureText("Check 2.1.", now: yearEnd, calendar: calendar)
        precondition(january.date.map { calendar.component(.year, from: $0) } == 2027)
        precondition(QuickCaptureText("Anrufen am Freitag", now: now, calendar: calendar).date.map { calendar.component(.weekday, from: $0) } == 6)
        precondition(QuickCaptureText("Bewerbung 18.12.2026", now: now, calendar: calendar).date.map { calendar.component(.day, from: $0) } == 18)
        print("Schnellerfassung · Datum, Uhrzeit, Titel, ungültige Daten und Jahreswechsel geprüft.")
    }
}
