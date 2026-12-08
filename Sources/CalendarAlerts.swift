import Foundation
import UserNotifications

enum NotificationStatus: Equatable {
    case disabled
    case checking
    case active(scheduled: Int, deferred: Int)
    case unavailable(String)
    case failed(String)

    static let denied = Self.unavailable("Erlaube Mitteilungen für Takt in den macOS-Systemeinstellungen.")

    var message: String {
        switch self {
        case .disabled: "Erinnerungen sind in Takt ausgeschaltet."
        case .checking: "Takt prüft die Erinnerungen."
        case let .active(scheduled, deferred):
            if deferred > 0 {
                "\(scheduled) Erinnerungen geplant. Takt plant beim nächsten Abgleich bis zu \(deferred) weitere ein."
            } else if scheduled == 0 {
                "Erinnerungen sind aktiv. Keine anstehenden Mitteilungen."
            } else {
                scheduled == 1 ? "Eine Erinnerung ist geplant." : "\(scheduled) Erinnerungen sind geplant."
            }
        case .unavailable(let message), .failed(let message): message
        }
    }

    var isError: Bool {
        switch self {
        case .unavailable, .failed: true
        default: false
        }
    }
}

@MainActor
final class CalendarAlerts: NSObject, UNUserNotificationCenterDelegate {
    static let delegate = CalendarAlerts()
    private static let signatureKey = "takt.reminder.signature"
    private static var pendingUpdate: Task<Void, Never>?

    private static var available: Bool {
        let process = ProcessInfo.processInfo
        return Bundle.main.bundleIdentifier == "de.marcpoenisch.takt" &&
            process.environment["TAKT_TEST_DIRECTORY"] == nil && !process.arguments.contains("--demo")
    }

    static func authorizationProblem() async -> NotificationStatus? {
        guard available else { return .unavailable("Systemmitteilungen stehen in diesem Modus nicht zur Verfügung.") }
        let center = UNUserNotificationCenter.current()
        center.delegate = delegate
        do {
            return try await center.requestAuthorization(options: [.alert, .sound]) ? nil : .denied
        } catch {
            return .failed("macOS konnte die Freigabe für Erinnerungen nicht prüfen. \(error.localizedDescription)")
        }
    }

    static func update(_ workspace: Workspace, report: @escaping (NotificationStatus) -> Void) {
        let enabled = workspace.calendarOptions.remindersEnabled == true
        guard available else {
            report(enabled ? .unavailable("Systemmitteilungen stehen in diesem Modus nicht zur Verfügung.") : .disabled)
            return
        }
        let center = UNUserNotificationCenter.current()
        center.delegate = delegate
        let previous = pendingUpdate
        previous?.cancel()
        pendingUpdate = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            let pending = await center.pendingNotificationRequests().filter { CalendarNotificationPlan.manages($0.identifier) }
            guard !Task.isCancelled else { return }
            let signatures = Dictionary(uniqueKeysWithValues: pending.map {
                ($0.identifier, $0.content.userInfo[signatureKey] as? [String] ?? [])
            })
            if !enabled {
                center.removePendingNotificationRequests(withIdentifiers: Array(signatures.keys))
                report(.disabled)
                return
            }
            let settings = await center.notificationSettings()
            guard !Task.isCancelled else { return }
            guard [.authorized, .provisional].contains(settings.authorizationStatus) else {
                center.removePendingNotificationRequests(withIdentifiers: Array(signatures.keys))
                report(.denied)
                return
            }

            let plan = CalendarNotificationPlan.make(entries: workspace.entries, calendar: workspace.calendarOptions.calendar, now: .now)
            let desired = Array(plan.prefix(CalendarNotificationPlan.maximumRequests))
            let delta = CalendarNotificationPlan.reconcile(desired: desired, pending: signatures)
            if !delta.removed.isEmpty { center.removePendingNotificationRequests(withIdentifiers: Array(delta.removed)) }
            var failures: [String] = []
            for item in delta.updates {
                guard !Task.isCancelled else { return }
                do {
                    try await center.add(request(for: item))
                } catch {
                    // A rejected replacement must not leave the old reminder active.
                    center.removePendingNotificationRequests(withIdentifiers: [item.identifier])
                    failures.append("„\(item.title)“: \(error.localizedDescription)")
                }
            }
            guard !Task.isCancelled else { return }
            if let first = failures.first {
                report(.failed("\(failures.count) von \(desired.count) Erinnerungen konnten nicht geplant werden. \(first)"))
            } else if settings.alertSetting == .disabled {
                report(.unavailable("Mitteilungsbanner für Takt sind in den macOS-Systemeinstellungen deaktiviert."))
            } else {
                report(.active(scheduled: desired.count, deferred: plan.count - desired.count))
            }
        }
    }

    static func request(for item: PlannedNotification) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = item.title
        content.body = item.body
        content.sound = .default
        content.userInfo[signatureKey] = item.signature
        // UTC pins the intended instant even during the repeated hour at the end of DST.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = Date(timeIntervalSince1970: item.date.timeIntervalSince1970.rounded(.up))
        var parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        parts.calendar = calendar
        parts.timeZone = calendar.timeZone
        return UNNotificationRequest(identifier: item.identifier, content: content,
                                     trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}

extension PlannerStore {
    func setCalendarReminders(_ enabled: Bool) async -> Bool {
        if enabled, !isDemo, let problem = await CalendarAlerts.authorizationProblem() {
            notificationStatus = problem
            return false
        }
        changeCalendar { $0.remindersEnabled = enabled }
        return true
    }
}
