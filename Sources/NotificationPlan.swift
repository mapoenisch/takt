import Foundation

struct PlannedNotification: Equatable {
    let identifier: String
    let date: Date
    let title: String
    let body: String

    var signature: [String] {
        ["1", String(date.timeIntervalSince1970.rounded(.up)), title, body]
    }
}

enum CalendarNotificationPlan {
    // Leave room for requests owned by other parts of the app.
    static let maximumRequests = 48
    private static let eventPrefix = "takt.event."
    private static let taskPrefix = "takt.task."

    static func manages(_ id: String) -> Bool {
        id.hasPrefix(eventPrefix) || id.hasPrefix(taskPrefix)
    }

    static func make(entries: [Entry], calendar: Calendar, now: Date) -> [PlannedNotification] {
        let horizon = calendar.date(byAdding: .day, value: 45, to: now) ?? now.addingTimeInterval(45 * 86400)
        let reminders = entries.flatMap { entry -> [PlannedNotification] in
            switch entry.kind {
            case .task:
                taskNotifications(entry)
            case .appointment:
                eventNotifications(entry, calendar: calendar, now: now, horizon: horizon)
            }
        }
        return reminders.filter { $0.date > now }
            .sorted { ($0.date, $0.identifier) < ($1.date, $1.identifier) }
    }

    static func reconcile(desired: [PlannedNotification], pending: [String: [String]]) ->
        (removed: Set<String>, updates: [PlannedNotification]) {
        let desiredIDs = Set(desired.map(\.identifier))
        return (Set(pending.keys.filter(manages)).subtracting(desiredIDs),
                desired.filter { pending[$0.identifier] != $0.signature })
    }

    private static func taskNotifications(_ entry: Entry) -> [PlannedNotification] {
        guard entry.completed == nil else { return [] }
        let prefix = taskPrefix + entry.id.uuidString + "."
        var result = (entry.taskReminders ?? []).compactMap { reminder -> PlannedNotification? in
            guard let date = entry.taskReminderDate(reminder) else { return nil }
            return PlannedNotification(identifier: prefix + reminder.id.uuidString, date: date,
                                       title: entry.title, body: reminder.schedule.followsDeadline ? "Frist in Takt" : "Aufgabe in Takt")
        }
        if let followUp = entry.followUp {
            result.append(PlannedNotification(identifier: prefix + "follow-up", date: followUp.date,
                                              title: entry.title, body: followUp.kind.title))
        }
        return result
    }

    private static func eventNotifications(_ entry: Entry, calendar: Calendar,
                                           now: Date, horizon: Date) -> [PlannedNotification] {
        guard entry.event?.status != .declined, let due = entry.due,
              let minutes = entry.event?.reminderMinutes, (0...10080).contains(minutes) else { return [] }
        let lead = Double(minutes) * 60
        let start = now.addingTimeInterval(lead)
        let end = horizon.addingTimeInterval(lead)
        let eventStart = entry.timed ? due : CalendarEngine.moveDay(due, from: plannerCalendar, to: calendar)
        let windowEnd = entry.recurrence == .none ? max(end, eventStart.addingTimeInterval(1)) : end
        var events = CalendarEngine.occurrences(of: entry, in: DateInterval(start: start, end: windowEnd), calendar: calendar)
            .filter { $0.start > start }
        if events.isEmpty, entry.recurrence != .none {
            // Sparse or far-future series must still get their next upcoming notification.
            let later = max(end, eventStart)
            if let stop = calendar.date(byAdding: .year, value: 1, to: later) {
                events = Array(CalendarEngine.occurrences(of: entry, in: DateInterval(start: later, end: stop),
                                                          calendar: calendar).filter { $0.start >= later }.prefix(1))
            }
        }
        return events.map { item in
            PlannedNotification(identifier: eventPrefix + item.id, date: item.start.addingTimeInterval(-lead),
                                title: entry.title, body: entry.eventPlace ?? "Termin in Takt")
        }
    }
}
