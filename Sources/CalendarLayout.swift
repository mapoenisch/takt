import Foundation

struct CalendarDateRange {
    let interval: DateInterval
    let dates: [Date]
    let weeks: [[Date]]

    init(selection: Date, preferences: CalendarPreferences) {
        let calendar = preferences.calendar
        let day = calendar.startOfDay(for: selection)
        var range: DateInterval?
        var dates: [Date] = []
        var weeks: [[Date]] = []
        switch preferences.mode {
        case .day:
            range = calendar.dateInterval(of: .day, for: day)
            dates = [day]
        case .week:
            range = calendar.dateInterval(of: .weekOfYear, for: day)
            dates = Self.days(in: range, calendar: calendar)
                .filter { preferences.showWeekends || !calendar.isDateInWeekend($0) }
        case .month:
            weeks = Self.monthWeeks(for: day, calendar: calendar, showWeekends: preferences.showWeekends)
            if let first = weeks.first?.first, let last = weeks.last?.last {
                range = DateInterval(start: first, end: Self.nextDay(last, calendar: calendar))
            }
        case .year:
            range = calendar.dateInterval(of: .year, for: day)
        case .agenda:
            let end = calendar.date(byAdding: .day, value: 30, to: day) ?? Self.nextDay(day, calendar: calendar)
            range = DateInterval(start: day, end: end)
            dates = Self.days(in: range, calendar: calendar)
                .filter { preferences.showWeekends || !calendar.isDateInWeekend($0) }
        case .custom:
            var candidate = day
            let count = min(max(preferences.customDays, 2), 14)
            while dates.count < count {
                if preferences.showWeekends || !calendar.isDateInWeekend(candidate) { dates.append(candidate) }
                candidate = Self.nextDay(candidate, calendar: calendar)
            }
            range = DateInterval(start: dates.first ?? day, end: candidate)
        }
        self.interval = range ?? DateInterval(start: day, end: Self.nextDay(day, calendar: calendar))
        self.dates = dates
        self.weeks = weeks
    }

    static func nextDay(_ date: Date, calendar: Calendar) -> Date {
        calendar.date(byAdding: .day, value: 1, to: date) ?? date.addingTimeInterval(86_400)
    }

    static func days(in interval: DateInterval?, calendar: Calendar) -> [Date] {
        guard let interval else { return [] }
        var result: [Date] = []
        var date = interval.start
        while date < interval.end {
            result.append(date)
            date = nextDay(date, calendar: calendar)
        }
        return result
    }

    static func monthWeeks(for date: Date, calendar: Calendar, showWeekends: Bool) -> [[Date]] {
        guard let month = calendar.dateInterval(of: .month, for: date),
              let firstWeek = calendar.dateInterval(of: .weekOfYear, for: month.start),
              let lastWeek = calendar.dateInterval(of: .weekOfYear, for: month.end.addingTimeInterval(-1))
        else { return [] }
        let days = Self.days(in: DateInterval(start: firstWeek.start, end: lastWeek.end), calendar: calendar)
        return stride(from: 0, to: days.count, by: 7).map { offset in
            days[offset..<min(offset + 7, days.count)]
                .filter { showWeekends || !calendar.isDateInWeekend($0) }
        }
    }

    static func dayOccurrences(_ occurrences: [CalendarOccurrence], date: Date, calendar: Calendar) -> [CalendarOccurrence] {
        let end = nextDay(date, calendar: calendar)
        return occurrences.filter { intersects($0, start: date, end: end) }
    }

    static func intersects(_ occurrence: CalendarOccurrence, start: Date, end: Date) -> Bool {
        occurrence.start < end && (occurrence.end > start ||
            (occurrence.end == occurrence.start && occurrence.start >= start))
    }

    static func wallMinute(_ date: Date, day: Date, calendar: Calendar) -> Int {
        if date <= day { return 0 }
        if date >= nextDay(day, calendar: calendar) { return 24 * 60 }
        let time = calendar.dateComponents([.hour, .minute], from: date)
        return (time.hour ?? 0) * 60 + (time.minute ?? 0)
    }

    static func date(on day: Date, minute: Int, calendar: Calendar) -> Date? {
        let hour = minute / 60
        guard let date = calendar.date(bySettingHour: hour, minute: minute % 60, second: 0, of: day),
              calendar.isDate(date, inSameDayAs: day),
              calendar.component(.hour, from: date) == hour else { return nil }
        return date
    }
}

struct CalendarDaySpan: Identifiable {
    let occurrence: CalendarOccurrence
    let columns: Range<Int>
    let row: Int
    var id: String { occurrence.id }

    static func place(_ occurrences: [CalendarOccurrence], dates: [Date], calendar: Calendar) -> [CalendarDaySpan] {
        let sorted = occurrences.sorted {
            if $0.start != $1.start { return $0.start < $1.start }
            if $0.end != $1.end { return $0.end > $1.end }
            return $0.id < $1.id
        }
        var rowEnds: [Int] = []
        return sorted.compactMap { occurrence in
            guard let first = dates.firstIndex(where: { CalendarDateRange.intersects(occurrence, start: $0, end: CalendarDateRange.nextDay($0, calendar: calendar)) }),
                  let last = dates.lastIndex(where: { CalendarDateRange.intersects(occurrence, start: $0, end: CalendarDateRange.nextDay($0, calendar: calendar)) })
            else { return nil }
            let columns = first..<(last + 1)
            let row = rowEnds.firstIndex(where: { $0 <= first }) ?? rowEnds.count
            if row == rowEnds.count { rowEnds.append(columns.upperBound) }
            else { rowEnds[row] = columns.upperBound }
            return CalendarDaySpan(occurrence: occurrence, columns: columns, row: row)
        }
    }
}

struct CalendarTimeBlock: Identifiable {
    let occurrence: CalendarOccurrence
    let startMinute: Int
    let endMinute: Int
    let lane: Int
    let laneCount: Int
    var id: String { occurrence.id }

    static func place(_ occurrences: [CalendarOccurrence], date: Date, calendar: Calendar) -> [CalendarTimeBlock] {
        let times = occurrences.map { occurrence in
            let start = CalendarDateRange.wallMinute(occurrence.start, day: date, calendar: calendar)
            let end = CalendarDateRange.wallMinute(occurrence.end, day: date, calendar: calendar)
            return (occurrence, start, max(min(start + 24, 1440), end))
        }.sorted { first, second in
            if first.1 != second.1 { return first.1 < second.1 }
            if first.2 != second.2 { return first.2 > second.2 }
            return first.0.id < second.0.id
        }

        // Grow each connected group to its own maximum number of concurrent columns.
        var blocks: [CalendarTimeBlock] = []
        var group: [(CalendarOccurrence, Int, Int, Int)] = []
        var laneEnds: [Int] = []
        func appendGroup() {
            blocks.append(contentsOf: group.map {
                CalendarTimeBlock(occurrence: $0.0, startMinute: $0.1, endMinute: $0.2,
                                  lane: $0.3, laneCount: laneEnds.count)
            })
        }
        for (occurrence, start, end) in times {
            if start >= (laneEnds.max() ?? 0) {
                appendGroup()
                group.removeAll(keepingCapacity: true)
                laneEnds.removeAll(keepingCapacity: true)
            }
            let lane = laneEnds.firstIndex(where: { $0 <= start }) ?? laneEnds.count
            if lane == laneEnds.count { laneEnds.append(end) }
            else { laneEnds[lane] = end }
            group.append((occurrence, start, end, lane))
        }
        appendGroup()
        return blocks
    }
}
