import Foundation
import CryptoKit

enum CalendarMode: String, CaseIterable, Codable {
    case day, week, month, year, agenda, custom

    var title: String {
        switch self {
        case .day: "Tag"
        case .week: "Woche"
        case .month: "Monat"
        case .year: "Jahr"
        case .agenda: "Terminübersicht"
        case .custom: "Eigener Zeitraum"
        }
    }
}

struct CalendarPreferences: Codable, Equatable {
    var mode: CalendarMode = .week
    var showWeekends = true
    var showWeekNumbers = true
    var showDeclined = false
    var firstWeekday = 2
    var customDays = 4
    var startHour = 8
    var timeZoneID = "Europe/Berlin"
    var alternateCalendar: String?
    var remindersEnabled: Bool?

    var calendar: Calendar {
        var result = Calendar(identifier: .gregorian)
        result.locale = german
        result.timeZone = TimeZone(identifier: timeZoneID) ?? berlin
        result.firstWeekday = (1...7).contains(firstWeekday) ? firstWeekday : 2
        result.minimumDaysInFirstWeek = 4
        return result
    }
}

enum CalendarLayerKind: String, Codable { case local, tasks, holidays, external }

struct CalendarLayer: Identifiable, Codable, Equatable {
    static let mainID = UUID(uuidString: "D7CCB0D5-D903-431F-A254-D0BB9B1C5E01")!
    static let taskID = UUID(uuidString: "D7CCB0D5-D903-431F-A254-D0BB9B1C5E02")!
    static let holidayID = UUID(uuidString: "D7CCB0D5-D903-431F-A254-D0BB9B1C5E03")!
    static let birthdayID = UUID(uuidString: "D7CCB0D5-D903-431F-A254-D0BB9B1C5E04")!
    static let bookingID = UUID(uuidString: "D7CCB0D5-D903-431F-A254-D0BB9B1C5E05")!

    var id = UUID()
    var name: String
    var color = 0
    var visible = true
    var kind: CalendarLayerKind = .local
    var subscriptionURL: String?

    static let defaults: [CalendarLayer] = [
        CalendarLayer(id: mainID, name: "Persönlich"),
        CalendarLayer(id: birthdayID, name: "Geburtstage", color: 2),
        CalendarLayer(id: taskID, name: "Aufgaben", color: 3, kind: .tasks),
        CalendarLayer(id: bookingID, name: "Terminfenster", color: 4),
        CalendarLayer(id: holidayID, name: "Feiertage in Deutschland", color: 1, kind: .holidays)
    ]
    var isBuiltIn: Bool { Self.defaults.contains { $0.id == id } }
    var acceptsEvents: Bool { kind == .local }
}

enum EventStatus: String, Codable, CaseIterable {
    case confirmed, tentative, declined
    var title: String {
        switch self {
        case .confirmed: "Bestätigt"
        case .tentative: "Vorläufig"
        case .declined: "Abgelehnt"
        }
    }
}

enum EventAvailability: String, Codable, CaseIterable {
    case busy, free
    var title: String { self == .busy ? "Beschäftigt" : "Frei" }
}

struct CalendarEventData: Codable, Equatable {
    var end: Date?
    var calendarID: UUID?
    var place: String?
    var guests: [String] = []
    var meetingURL: String?
    var status: EventStatus?
    var availability: EventAvailability?
    var reminderMinutes: Int?
    var repeatUntil: Date?
    var excludedDates: [Date]?
    var externalUID: String?
    var recurrenceSpec: String?
}

extension Entry {
    func effectiveEnd(calendar: Calendar) -> Date? {
        guard let due else { return nil }
        if kind == .task { return due }
        if let end = event?.end, end > due { return end }
        if timed { return calendar.date(byAdding: .minute, value: max(1, duration), to: due) }
        return calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: due))
    }

    var eventPlace: String? { event?.place ?? detail?.facts.first(where: { $0.kind == .place })?.value }
}

struct CalendarOccurrence: Identifiable {
    let id: String
    let entry: Entry
    let start: Date
    let end: Date

    var isWorkBlock = false
    var isDeadline: Bool { entry.kind == .task && !isWorkBlock }
    var isTimed: Bool { isWorkBlock || entry.timed }
}

enum CalendarEngine {
    static func moveDay(_ date: Date, from source: Calendar, to target: Calendar) -> Date {
        let components = source.dateComponents([.year, .month, .day], from: date)
        return target.date(from: DateComponents(year: components.year, month: components.month, day: components.day))
            ?? target.startOfDay(for: date)
    }

    static func layerID(for entry: Entry) -> UUID {
        entry.kind == .task ? CalendarLayer.taskID : entry.event?.calendarID ?? CalendarLayer.mainID
    }

    static func occurrences(in interval: DateInterval, entries: [Entry], layers: [CalendarLayer],
                            preferences: CalendarPreferences) -> [CalendarOccurrence] {
        let calendar = preferences.calendar
        let visible = Set(layers.filter(\.visible).map(\.id))
        let planned = entries.filter {
            ($0.due != nil || ($0.kind == .task && $0.workBlock != nil)) && visible.contains(layerID(for: $0)) &&
            ($0.kind == .appointment || $0.completed == nil) &&
            ($0.kind == .task || preferences.showDeclined || $0.event?.status != .declined)
        }
        let holidays = visible.contains(CalendarLayer.holidayID) ? holidayEntries(in: interval, calendar: calendar) : []
        return (planned + holidays).flatMap { occurrences(of: $0, in: interval, calendar: calendar) }
            .sorted { ($0.start, $0.entry.title) < ($1.start, $1.entry.title) }
    }

    static func occurrences(of entry: Entry, in interval: DateInterval, calendar: Calendar) -> [CalendarOccurrence] {
        if entry.kind == .task {
            var result: [CalendarOccurrence] = []
            if let block = entry.workBlock, block.end > interval.start, block.start < interval.end {
                result.append(CalendarOccurrence(id: "\(entry.id):work", entry: entry, start: block.start,
                                                 end: block.end, isWorkBlock: true))
            }
            if let due = entry.due {
                let deadline = entry.timed ? due : moveDay(due, from: plannerCalendar, to: calendar)
                if interval.start <= deadline && deadline < interval.end {
                    result.append(CalendarOccurrence(id: "\(entry.id):deadline", entry: entry,
                                                     start: deadline, end: deadline))
                }
            }
            return result
        }
        guard let rawFirst = entry.due, let rawEnd = entry.effectiveEnd(calendar: entry.timed ? calendar : plannerCalendar) else { return [] }
        let allDay = !entry.timed && entry.kind == .appointment
        let first = allDay ? moveDay(rawFirst, from: plannerCalendar, to: calendar) : rawFirst
        let spanDays = allDay
            ? max(1, plannerCalendar.dateComponents([.day], from: plannerCalendar.startOfDay(for: rawFirst),
                                                  to: plannerCalendar.startOfDay(for: rawEnd)).day ?? 1)
            : max(1, calendar.dateComponents([.day], from: calendar.startOfDay(for: first),
                                             to: calendar.startOfDay(for: rawEnd)).day ?? 1)
        let duration = rawEnd.timeIntervalSince(rawFirst)
        let excludedDates = entry.kind == .appointment ? entry.event?.excludedDates ?? [] : []
        let exclusion = excludedDates.map {
            allDay ? moveDay($0, from: plannerCalendar, to: calendar) : $0
        }
        func occurrence(_ start: Date) -> CalendarOccurrence? {
            let end = allDay ? calendar.date(byAdding: .day, value: spanDays, to: start) ?? start : start.addingTimeInterval(duration)
            guard (end > interval.start || (end == start && start >= interval.start)), start < interval.end,
                  !exclusion.contains(where: {
                      allDay ? calendar.isDate($0, inSameDayAs: start) : abs($0.timeIntervalSince(start)) < 60
                  }) else { return nil }
            return CalendarOccurrence(id: "\(entry.id.uuidString):\(start.timeIntervalSinceReferenceDate)",
                                      entry: entry, start: start, end: end)
        }
        guard entry.kind == .appointment, entry.recurrence != .none else {
            return occurrence(first).map { [$0] } ?? []
        }

        let spec = EventRecurrence(specification: entry.event?.recurrenceSpec, rule: entry.recurrence, calendar: calendar)
        let limitDate = [entry.event?.repeatUntil, spec.until].compactMap { $0 }.min()
        let lowerBound = interval.start.addingTimeInterval(-max(duration, Double(spanDays) * 90000))
        var result: [CalendarOccurrence] = []
        var generated = 0
        let count = spec.count
        let beginning = count == nil ? max(first, lowerBound) : first
        var day = calendar.startOfDay(for: beginning)
        let origin = calendar.startOfDay(for: first)
        let clock = calendar.dateComponents([.hour, .minute, .second], from: first)
        while day < interval.end, generated < (count ?? Int.max) {
            let candidate = calendar.date(bySettingHour: clock.hour ?? 0, minute: clock.minute ?? 0,
                                          second: clock.second ?? 0, of: day) ?? day
            if candidate >= first, spec.matches(day, origin: origin, calendar: calendar) {
                if let limitDate, candidate > limitDate { break }
                generated += 1
                if let item = occurrence(candidate) { result.append(item) }
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day), next > day else { break }
            day = next
        }
        return result
    }

    private static func holidayEntries(in interval: DateInterval, calendar: Calendar) -> [Entry] {
        let first = calendar.component(.year, from: interval.start)
        let last = calendar.component(.year, from: interval.end)
        let storage = plannerCalendar
        return (first...last).flatMap { year -> [Entry] in
            let a = year % 19, b = year / 100, c = year % 100
            let d = b / 4, e = b % 4, f = (b + 8) / 25, g = (b - f + 1) / 3
            let h = (19 * a + b - d - g + 15) % 30
            let i = c / 4, k = c % 4, l = (32 + 2 * e + 2 * i - h - k) % 7
            let m = (a + 11 * h + 22 * l) / 451
            let value = h + l - 7 * m + 114
            let easter = storage.date(from: DateComponents(year: year, month: value / 31, day: value % 31 + 1))
            var days: [(String, Date?)] = [
                ("Neujahr", storage.date(from: DateComponents(year: year, month: 1, day: 1))),
                ("Tag der Arbeit", storage.date(from: DateComponents(year: year, month: 5, day: 1))),
                ("Tag der Deutschen Einheit", storage.date(from: DateComponents(year: year, month: 10, day: 3))),
                ("1. Weihnachtstag", storage.date(from: DateComponents(year: year, month: 12, day: 25))),
                ("2. Weihnachtstag", storage.date(from: DateComponents(year: year, month: 12, day: 26)))
            ]
            if let easter {
                let movable = [("Karfreitag", -2), ("Ostermontag", 1), ("Christi Himmelfahrt", 39), ("Pfingstmontag", 50)]
                days += movable.map { ($0.0, storage.date(byAdding: .day, value: $0.1, to: easter)) }
            }
            return days.compactMap { name, date in
                guard let date else { return nil }
                let digest = Array(SHA256.hash(data: Data("\(year)-\(name)".utf8)))
                let id = UUID(uuid: (digest[0],digest[1],digest[2],digest[3],digest[4],digest[5],digest[6],digest[7],
                                     digest[8],digest[9],digest[10],digest[11],digest[12],digest[13],digest[14],digest[15]))
                return Entry(id: id, title: name, kind: .appointment, due: date,
                             event: CalendarEventData(calendarID: CalendarLayer.holidayID))
            }
        }
    }
}

private struct EventRecurrence {
    let rule: RepeatRule
    let interval: Int
    let count: Int?
    let until: Date?
    let weekdays: [Int]
    let monthDays: [Int]
    let months: [Int]

    init(specification: String?, rule: RepeatRule, calendar: Calendar) {
        let fields = (specification ?? "").split(separator: ";").reduce(into: [String: String]()) { map, field in
            let pair = field.split(separator: "=", maxSplits: 1)
            if pair.count == 2 { map[String(pair[0]).uppercased()] = String(pair[1]).uppercased() }
        }
        self.rule = rule
        interval = max(1, min(366, Int(fields["INTERVAL"] ?? "") ?? 1))
        count = fields["COUNT"].flatMap(Int.init).map { max(1, min(10000, $0)) }
        until = fields["UNTIL"].flatMap { CalendarExchange.parseICalendarDate($0, zone: calendar.timeZone, inclusiveDate: true) }
        let numbers = ["SU": 1, "MO": 2, "TU": 3, "WE": 4, "TH": 5, "FR": 6, "SA": 7]
        weekdays = (fields["BYDAY"] ?? "").split(separator: ",").compactMap { numbers[String($0.suffix(2))] }
        monthDays = (fields["BYMONTHDAY"] ?? "").split(separator: ",").compactMap { Int($0) }
        months = (fields["BYMONTH"] ?? "").split(separator: ",").compactMap { Int($0) }
    }

    func matches(_ day: Date, origin: Date, calendar: Calendar) -> Bool {
        let target = calendar.dateComponents([.weekday, .day, .month, .year], from: day)
        let base = calendar.dateComponents([.weekday, .day, .month, .year], from: origin)
        if !months.isEmpty && !months.contains(target.month ?? 0) { return false }
        let weekday = target.weekday ?? 0
        if !weekdays.isEmpty && !weekdays.contains(weekday) { return false }
        let offset = calendar.dateComponents([.day], from: origin, to: day).day ?? 0
        switch rule {
        case .none: return offset == 0
        case .daily: return offset % interval == 0
        case .weekdays: return (2...6).contains(weekday)
        case .weekly:
            var weekCalendar = calendar
            weekCalendar.firstWeekday = 2
            let start = weekCalendar.dateInterval(of: .weekOfYear, for: origin)?.start ?? origin
            let end = weekCalendar.dateInterval(of: .weekOfYear, for: day)?.start ?? day
            let weeks = (weekCalendar.dateComponents([.day], from: start, to: end).day ?? 0) / 7
            return weeks % interval == 0 && (!weekdays.isEmpty || target.weekday == base.weekday)
        case .monthly, .yearly:
            let monthDelta = ((target.year ?? 0) - (base.year ?? 0)) * 12 + (target.month ?? 0) - (base.month ?? 0)
            let frequency = rule == .yearly
                ? ((target.year ?? 0) - (base.year ?? 0)) % interval == 0 && (!months.isEmpty || target.month == base.month)
                : monthDelta % interval == 0
            let last = calendar.range(of: .day, in: .month, for: day)?.count ?? 31
            let matchesDay = monthDays.isEmpty
                ? (weekdays.isEmpty ? (target.day ?? 0) == min(last, base.day ?? 1) : true)
                : monthDays.contains(target.day ?? 0) || monthDays.contains((target.day ?? 0) - last - 1)
            return frequency && matchesDay
        }
    }
}
