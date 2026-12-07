import Foundation
import UserNotifications

@MainActor
final class CalendarAlerts: NSObject, UNUserNotificationCenterDelegate {
    static let delegate = CalendarAlerts()
    private static let prefix = "takt.event."
    private static var pendingUpdate: Task<Void, Never>?

    private static var available: Bool {
        Bundle.main.bundleIdentifier == "de.marcpoenisch.takt" &&
            ProcessInfo.processInfo.environment["TAKT_TEST_DIRECTORY"] == nil
    }

    static func authorize() async -> Bool {
        guard available else { return false }
        let center = UNUserNotificationCenter.current()
        center.delegate = delegate
        return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    static func update(_ workspace: Workspace) {
        guard available else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = delegate
        pendingUpdate?.cancel()
        let previous = pendingUpdate
        pendingUpdate = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            let old = await center.pendingNotificationRequests().filter { $0.identifier.hasPrefix(prefix) }
            guard !Task.isCancelled else { return }
            center.removePendingNotificationRequests(withIdentifiers: old.map(\.identifier))
            guard workspace.calendarOptions.remindersEnabled == true else { return }
            let authorization = await center.notificationSettings().authorizationStatus
            guard [.authorized, .provisional].contains(authorization) else { return }

            let now = Date.now
            let calendar = workspace.calendarOptions.calendar
            let end = calendar.date(byAdding: .day, value: 45, to: now) ?? now
            let window = DateInterval(start: now, end: end)
            let planned = workspace.entries.filter {
                $0.kind == .appointment && $0.event?.status != .declined && $0.event?.reminderMinutes != nil
            }
            let next = planned.flatMap { CalendarEngine.occurrences(of: $0, in: window, calendar: calendar) }
                .compactMap { item -> (CalendarOccurrence, Date)? in
                    guard let minutes = item.entry.event?.reminderMinutes, (0...10080).contains(minutes) else { return nil }
                    let date = item.start.addingTimeInterval(-Double(minutes) * 60)
                    return date > now ? (item, date) : nil
                }
                .sorted { $0.1 < $1.1 }
            for (event, date) in next.prefix(48) {
                guard !Task.isCancelled else { return }
                let content = UNMutableNotificationContent()
                content.title = event.entry.title
                content.body = event.entry.eventPlace ?? "Termin in Takt"
                content.sound = .default
                var parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
                parts.timeZone = calendar.timeZone
                let request = UNNotificationRequest(identifier: prefix + event.id, content: content,
                                                    trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))
                try? await center.add(request)
            }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}

extension PlannerStore {
    func setCalendarReminders(_ enabled: Bool) async -> Bool {
        if enabled {
            guard await CalendarAlerts.authorize() else { return false }
        }
        changeCalendar { $0.remindersEnabled = enabled }
        return true
    }
}
