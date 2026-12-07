import Foundation
import CryptoKit

struct CalendarTransfer {
    var entries: [Entry] = []
    var skipped = 0
}

enum CalendarExchange {
    static func decode(_ data: Data, calendarID: UUID, preferences: CalendarPreferences) throws -> CalendarTransfer {
        guard data.count <= 20_000_000,
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) else {
            throw AnalysisProblem.message("Die Kalenderdatei ist zu groß oder nicht lesbar.")
        }
        let trimmed = text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
        if trimmed.uppercased().hasPrefix("BEGIN:VCALENDAR") {
            return readICalendar(trimmed, calendarID: calendarID, preferences: preferences)
        }
        return try readCSV(trimmed, calendarID: calendarID, preferences: preferences)
    }

    private struct Property {
        var name: String
        var parameters: [String: String]
        var raw: String

        init?(_ line: String) {
            guard let separator = line.firstIndex(of: ":") else { return nil }
            let key = line[..<separator].split(separator: ";")
            guard let name = key.first else { return nil }
            self.name = name.uppercased()
            raw = String(line[line.index(after: separator)...])
            parameters = key.dropFirst().reduce(into: [:]) { map, item in
                let field = item.split(separator: "=", maxSplits: 1)
                if field.count == 2 { map[field[0].uppercased()] = field[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
            }
        }

        func date(zone: TimeZone, inclusiveDate: Bool = false) -> Date? {
            let timeZone = parameters["TZID"].flatMap(TimeZone.init(identifier:)) ?? zone
            return CalendarExchange.parseICalendarDate(raw, zone: raw.count == 8 ? berlin : timeZone, inclusiveDate: inclusiveDate)
        }
    }

    private static func readICalendar(_ text: String, calendarID: UUID, preferences: CalendarPreferences) -> CalendarTransfer {
        let cleaned = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var lines: [String] = []
        for line in cleaned.components(separatedBy: "\n") {
            if (line.first == " " || line.first == "\t") && !lines.isEmpty { lines[lines.count - 1] += line.dropFirst() }
            else { lines.append(line) }
        }
        var blocks: [[Property]] = []
        var properties: [Property]?
        var insideAlarm = false
        for line in lines {
            switch line.uppercased() {
            case "BEGIN:VEVENT": properties = []; insideAlarm = false
            case "BEGIN:VALARM": insideAlarm = true
            case "END:VALARM": insideAlarm = false
            case "END:VEVENT":
                if let properties { blocks.append(properties) }
                properties = nil
            default:
                if let property = Property(line), !insideAlarm || property.name == "TRIGGER" { properties?.append(property) }
            }
        }
        var transferred = CalendarTransfer(skipped: max(0, blocks.count - 10000))
        var exceptions: [String: [Date]] = [:]
        let zone = preferences.calendar.timeZone
        for properties in blocks.prefix(10000) {
            func property(_ name: String) -> Property? { properties.first { $0.name == name } }
            func text(_ name: String) -> String? { property(name).map { unescape($0.raw) } }
            let uid = property("UID")?.raw
            let instance = property("RECURRENCE-ID")?.date(zone: zone)
            if let uid, let instance { exceptions[uid, default: []].append(instance) }
            if property("STATUS")?.raw.uppercased() == "CANCELLED" { continue }
            guard let date = property("DTSTART"), let start = date.date(zone: zone) else { transferred.skipped += 1; continue }
            let title = text("SUMMARY")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let timed = date.raw.contains("T")
            let kind: EntryKind = property("X-TAKT-KIND")?.raw.uppercased() == "TASK" ? .task : .appointment
            let end = property("DTEND")?.date(zone: zone) ?? property("DURATION").flatMap { duration($0.raw) }.map {
                start.addingTimeInterval(Double($0) * 60)
            }
            let recurrenceSpec = property("RRULE")?.raw.uppercased()
            let repeatRule = recurrence(from: recurrenceSpec)
            let rawRepeat = instance == nil && repeatRule != .none ? recurrenceSpec : nil
            if recurrenceSpec != nil && repeatRule == .none { transferred.skipped += 1 }
            let exclusions = properties.filter { $0.name == "EXDATE" }.flatMap { item in
                item.raw.split(separator: ",").compactMap {
                    parseICalendarDate(String($0), zone: item.parameters["TZID"].flatMap(TimeZone.init(identifier:)) ?? zone)
                }
            }
            let participants = properties.filter { $0.name == "ATTENDEE" }.map { item in
                item.raw.lowercased().hasPrefix("mailto:") ? String(item.raw.dropFirst(7)) : unescape(item.raw)
            }
            let reminder = property("TRIGGER").flatMap { $0.raw.hasPrefix("-") ? duration(String($0.raw.dropFirst())) : nil }
            let availability: EventAvailability? = property("TRANSP")?.raw.uppercased() == "TRANSPARENT" ? .free : nil
            let eventStatus: EventStatus? = property("X-TAKT-STATUS").flatMap { EventStatus(rawValue: $0.raw.lowercased()) }
                ?? (property("STATUS")?.raw == "TENTATIVE" ? .tentative : nil)
            let externalID = uid.map { value in instance.map { "\(value)@\($0.timeIntervalSince1970)" } ?? value }
                ?? signature([title, date.raw, property("DTEND")?.raw ?? ""])
            let event = CalendarEventData(end: end, calendarID: calendarID, place: text("LOCATION"),
                                          guests: participants, meetingURL: text("URL"), status: eventStatus,
                                          availability: availability, reminderMinutes: reminder,
                                          excludedDates: exclusions, externalUID: externalID, recurrenceSpec: rawRepeat)
            transferred.entries.append(Entry(title: title.isEmpty ? "Termin ohne Titel" : title, notes: text("DESCRIPTION") ?? "",
                                             kind: kind, due: start, timed: timed,
                                             duration: end.map { max(1, Int($0.timeIntervalSince(start) / 60)) } ?? 60,
                                             recurrence: instance == nil ? repeatRule : .none, event: event))
        }
        for index in transferred.entries.indices {
            if let uid = transferred.entries[index].event?.externalUID, let dates = exceptions[uid] {
                let existing = transferred.entries[index].event?.excludedDates ?? []
                transferred.entries[index].event?.excludedDates = existing + dates
            }
        }
        return transferred
    }

    private static func readCSV(_ text: String, calendarID: UUID, preferences: CalendarPreferences) throws -> CalendarTransfer {
        let headerLine = String(text.prefix(while: { !$0.isNewline }))
        let delimiter: Character = headerLine.contains(";") ? ";" : ","
        let records = csvRows(text, delimiter: delimiter)
        guard let names = records.first else { throw AnalysisProblem.message("Die Kalenderdatei enthält keine CSV-Kopfzeile.") }
        let headers = names.map {
            $0.trimmingCharacters(in: .whitespaces).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: german)
        }
        func column(_ names: String...) -> Int? { names.compactMap { headers.firstIndex(of: $0) }.first }
        guard let titleIndex = column("subject", "titel", "betreff", "summary"),
              let startIndex = column("start date", "startdatum", "datum", "start date/time", "beginn") else {
            throw AnalysisProblem.message("CSV benötigt Spalten für Titel und Startdatum, zum Beispiel Subject und Start Date.")
        }
        let startTime = column("start time", "startzeit", "uhrzeit")
        let endDate = column("end date", "enddatum", "ende")
        let endTime = column("end time", "endzeit")
        let allDay = column("all day event", "ganztagig")
        let notes = column("description", "beschreibung", "notizen")
        let place = column("location", "ort")
        var transferred = CalendarTransfer()
        for row in records.dropFirst() {
            func value(_ index: Int?) -> String {
                guard let index, row.indices.contains(index) else { return "" }
                return row[index].trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard row.contains(where: { !$0.isEmpty }) else { continue }
            let title = value(titleIndex)
            let clock = value(startTime)
            let startText = value(startIndex)
            let timed = !["true", "ja", "1", "yes", "wahr"].contains(value(allDay).lowercased()) &&
                (!clock.isEmpty || startText.contains(":"))
            let zone = timed ? preferences.calendar.timeZone : berlin
            guard !title.isEmpty, let start = parseCSVDate(startText, time: clock, zone: zone) else { transferred.skipped += 1; continue }
            let end = parseCSVDate(value(endDate).isEmpty ? startText : value(endDate), time: value(endTime), zone: zone)
            let location = value(place)
            let uid = signature([title, startText, clock, value(endDate), value(endTime)])
            let details = CalendarEventData(end: end.flatMap { $0 > start ? $0 : nil },
                                            calendarID: calendarID, place: location.isEmpty ? nil : location, externalUID: uid)
            transferred.entries.append(Entry(title: title, notes: value(notes), kind: .appointment,
                                             due: start, timed: timed, event: details))
        }
        return transferred
    }

    static func parseICalendarDate(_ text: String, zone: TimeZone, inclusiveDate: Bool = false) -> Date? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let formats: [String]
        if value.hasSuffix("Z") { formats = ["yyyyMMdd'T'HHmmss'Z'", "yyyyMMdd'T'HHmm'Z'"] }
        else { formats = ["yyyyMMdd", "yyyyMMdd'T'HHmmss", "yyyyMMdd'T'HHmm"] }
        let effective = value.hasSuffix("Z") ? TimeZone(secondsFromGMT: 0)! : zone
        guard let date = parse(value, formats: formats, zone: effective) else { return nil }
        if inclusiveDate && value.count == 8 {
            var calendar = plannerCalendar; calendar.timeZone = zone
            return calendar.date(byAdding: .day, value: 1, to: date)?.addingTimeInterval(-1) ?? date
        }
        return date
    }

    private static func parseCSVDate(_ text: String, time: String, zone: TimeZone) -> Date? {
        let combined = time.isEmpty ? text : "\(text) \(time)"
        let dates = ["yyyy-MM-dd", "dd.MM.yyyy", "M/d/yyyy", "M/d/yy"]
        let clocks = ["HH:mm:ss", "HH:mm", "h:mm a", "h:mm:ss a"]
        let formats = dates + dates.flatMap { format in clocks.map { "\(format) \($0)" } }
        if let formatted = parse(combined, formats: formats, zone: zone) { return formatted }
        return ISO8601DateFormatter().date(from: combined)
    }

    private static func parse(_ text: String, formats: [String], zone: TimeZone) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.isLenient = false
        for format in formats {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }

    private static func recurrence(from spec: String?) -> RepeatRule {
        guard let frequency = spec?.split(separator: ";").first(where: { $0.hasPrefix("FREQ=") })?.dropFirst(5) else { return .none }
        switch frequency {
        case "DAILY": return .daily
        case "WEEKLY": return .weekly
        case "MONTHLY": return .monthly
        case "YEARLY": return .yearly
        default: return .none
        }
    }

    private static func duration(_ raw: String) -> Int? {
        guard let match = raw.uppercased().wholeMatch(of: /P(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?)?/) else { return nil }
        let days = match.1.flatMap { Int($0) } ?? 0
        let hours = match.2.flatMap { Int($0) } ?? 0
        let minutes = match.3.flatMap { Int($0) } ?? 0
        return min(days, 365) * 1440 + min(hours, 8760) * 60 + min(minutes, 525600)
    }

    private static func csvRows(_ text: String, delimiter: Character) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            let next = text.index(after: index)
            if character == "\"" {
                if quoted && next < text.endIndex && text[next] == "\"" { field.append("\""); index = text.index(after: next); continue }
                quoted.toggle()
            } else if character == delimiter && !quoted {
                row.append(field); field = ""
            } else if character.isNewline && !quoted {
                row.append(field); rows.append(row); row = []; field = ""
            } else { field.append(character) }
            index = next
        }
        if !row.isEmpty || !field.isEmpty { row.append(field); rows.append(row) }
        return rows
    }

    private static func unescape(_ text: String) -> String {
        var result = ""
        var escaped = false
        for character in text {
            if escaped {
                result.append(character == "n" || character == "N" ? "\n" : character)
                escaped = false
            } else if character == "\\" { escaped = true }
            else { result.append(character) }
        }
        if escaped { result.append("\\") }
        return result
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n").replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: ";", with: "\\;").replacingOccurrences(of: ",", with: "\\,")
    }

    private static func signature(_ values: [String]) -> String {
        SHA256.hash(data: Data(values.joined(separator: "\n").utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func encode(_ entries: [Entry], format: String, preferences: CalendarPreferences) -> Data {
        if format.lowercased() == "csv" { return Data(writeCSV(entries).utf8) }
        let dateFormat = DateFormatter()
        dateFormat.locale = Locale(identifier: "en_US_POSIX")
        let utc = TimeZone(secondsFromGMT: 0)!
        func stamp(_ date: Date, allDay: Bool) -> String {
            dateFormat.dateFormat = allDay ? "yyyyMMdd" : "yyyyMMdd'T'HHmmss'Z'"
            dateFormat.timeZone = allDay ? berlin : utc
            return dateFormat.string(from: date)
        }
        var lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Takt//Kalender//DE", "CALSCALE:GREGORIAN"]
        for entry in entries {
            guard let start = entry.due else { continue }
            let allDay = !entry.timed
            let event = entry.event
            let datePrefix = allDay ? ";VALUE=DATE:" : ":"
            lines += ["BEGIN:VEVENT", "UID:\(escape(event?.externalUID ?? entry.id.uuidString + "@takt.local"))",
                      "DTSTAMP:\(stamp(.now, allDay: false))", "DTSTART\(datePrefix)\(stamp(start, allDay: allDay))",
                      "SUMMARY:\(escape(entry.title))"]
            if let end = entry.effectiveEnd(calendar: plannerCalendar), end > start {
                lines.append("DTEND\(datePrefix)\(stamp(end, allDay: allDay))")
            }
            if entry.kind == .task { lines.append("X-TAKT-KIND:TASK") }
            if !entry.notes.isEmpty { lines.append("DESCRIPTION:\(escape(entry.notes))") }
            if let place = entry.eventPlace { lines.append("LOCATION:\(escape(place))") }
            if let link = event?.meetingURL { lines.append("URL:\(escape(link))") }
            if let status = event?.status {
                lines.append("STATUS:\(status == .tentative ? "TENTATIVE" : "CONFIRMED")")
                lines.append("X-TAKT-STATUS:\(status.rawValue.uppercased())")
            }
            if event?.availability == .free { lines.append("TRANSP:TRANSPARENT") }
            if let rules = event?.recurrenceSpec, !rules.isEmpty { lines.append("RRULE:" + rules) }
            else if entry.kind == .appointment, entry.recurrence != .none {
                let rule = entry.recurrence == .weekdays ? "WEEKLY;BYDAY=MO,TU,WE,TH,FR" : entry.recurrence.rawValue.uppercased()
                let until = event?.repeatUntil.map { ";UNTIL=" + stamp($0, allDay: allDay) } ?? ""
                lines.append("RRULE:FREQ=\(rule)\(until)")
            }
            if let excluded = event?.excludedDates, !excluded.isEmpty {
                lines.append("EXDATE\(datePrefix)" + excluded.map { stamp($0, allDay: allDay) }.joined(separator: ","))
            }
            for guest in event?.guests ?? [] where guest.wholeMatch(of: /[^@\s;:]+@[^@\s;:]+\.[^@\s;:]+/) != nil {
                lines.append("ATTENDEE:mailto:" + guest)
            }
            if let minutes = event?.reminderMinutes, minutes >= 0 {
                lines += ["BEGIN:VALARM", "ACTION:DISPLAY", "TRIGGER:-PT\(minutes)M",
                          "DESCRIPTION:\(escape(entry.title))", "END:VALARM"]
            }
            lines.append("END:VEVENT")
        }
        lines.append("END:VCALENDAR")
        func fold(_ line: String) -> String {
            var result = "", count = 0
            for character in line {
                let width = String(character).utf8.count
                if count + width > 75 { result += "\r\n "; count = 1 }
                result.append(character); count += width
            }
            return result
        }
        return Data((lines.map(fold).joined(separator: "\r\n") + "\r\n").utf8)
    }

    private static func writeCSV(_ entries: [Entry]) -> String {
        let rows = entries.compactMap { entry -> [String]? in
            guard let start = entry.due else { return nil }
            let end = entry.effectiveEnd(calendar: plannerCalendar)
            return [entry.title, displayDate(start, "yyyy-MM-dd"), entry.timed ? displayDate(start, "HH:mm") : "",
                    end.map { displayDate($0, "yyyy-MM-dd") } ?? "", entry.timed ? end.map { displayDate($0, "HH:mm") } ?? "" : "",
                    entry.timed ? "False" : "True", entry.notes, entry.eventPlace ?? ""]
        }
        return ([["Subject", "Start Date", "Start Time", "End Date", "End Time", "All Day Event", "Description", "Location"]] + rows)
            .map { $0.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }.joined(separator: ",") }
            .joined(separator: "\r\n") + "\r\n"
    }
}
