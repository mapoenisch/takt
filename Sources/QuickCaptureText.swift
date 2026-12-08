import Foundation

struct QuickCaptureText {
    let title: String
    let date: Date?
    let timed: Bool
    let invalid: Bool

    private static let suffix = try! NSRegularExpression(
        pattern: #"\s+(?:(?:am|bis)\s+)?(?:(?<next>nächsten)\s+)?(?<day>heute|morgen|übermorgen|montag|dienstag|mittwoch|donnerstag|freitag|samstag|sonntag|[0-9]{1,2}\.[0-9]{1,2}(?:\.[0-9]{4}|\.)?)(?:\s+(?:um\s+)?(?<hour>[0-9]{1,2})(?::(?<minute>[0-9]{2})(?:\s+uhr)?|\s+uhr))?$"#,
        options: .caseInsensitive
    )

    init(_ input: String, now: Date, calendar: Calendar) {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let match = Self.suffix.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let suffixRange = Range(match.range, in: text) else {
            title = text
            date = nil
            timed = false
            invalid = false
            return
        }

        func capture(_ name: String) -> String? {
            Range(match.range(withName: name), in: text).map { String(text[$0]).lowercased() }
        }

        let day = capture("day") ?? ""
        let today = calendar.startOfDay(for: now)
        let recognizedDay = Self.day(day, on: today, nextWeek: capture("next") != nil, calendar: calendar)
        if let hour = capture("hour").flatMap(Int.init) {
            let minute = capture("minute").flatMap(Int.init) ?? 0
            timed = true
            date = recognizedDay.flatMap {
                guard (0...23).contains(hour), (0...59).contains(minute),
                      let time = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: $0,
                                               matchingPolicy: .strict),
                      calendar.isDate(time, inSameDayAs: $0) else { return nil }
                return time
            }
        } else {
            timed = false
            date = recognizedDay
        }
        invalid = date == nil
        title = String(text[..<suffixRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func day(_ text: String, on today: Date, nextWeek: Bool, calendar: Calendar) -> Date? {
        let relative = ["heute": 0, "morgen": 1, "übermorgen": 2]
        if let distance = relative[text] {
            return calendar.date(byAdding: .day, value: distance, to: today)
        }
        let weekdays = ["sonntag", "montag", "dienstag", "mittwoch", "donnerstag", "freitag", "samstag"]
        if let index = weekdays.firstIndex(of: text) {
            let weekday = index + 1
            let current = calendar.component(.weekday, from: today)
            let distance = (weekday - current + 7) % 7
            return calendar.date(byAdding: .day, value: distance == 0 && nextWeek ? 7 : distance, to: today)
        }

        let values = text.split(separator: ".").compactMap { Int($0) }
        guard values.count == 2 || values.count == 3 else { return nil }
        let year = values.count == 3 ? values[2] : calendar.component(.year, from: today)
        let dateParts = DateComponents(year: year, month: values[1], day: values[0])
        guard let date = calendar.date(from: dateParts),
              calendar.dateComponents([.year, .month, .day], from: date) == dateParts else { return nil }
        if values.count == 2 && date < today {
            let nextYear = DateComponents(year: year + 1, month: values[1], day: values[0])
            guard let next = calendar.date(from: nextYear),
                  calendar.dateComponents([.year, .month, .day], from: next) == nextYear else { return nil }
            return next
        }
        return date
    }
}
