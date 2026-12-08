import Foundation

struct TaskWorkBlock: Codable, Equatable {
    var start: Date
    var durationMinutes = 60

    var end: Date { start.addingTimeInterval(Double(max(1, durationMinutes)) * 60) }
}

struct TaskReminder: Identifiable, Codable, Equatable {
    enum Schedule: Codable, Equatable {
        case beforeDeadline(minutes: Int)
        case at(Date)

        var followsDeadline: Bool {
            if case .beforeDeadline = self { return true }
            return false
        }
    }

    var id = UUID()
    var schedule: Schedule
}

enum TaskFollowUpKind: String, Codable, CaseIterable {
    case review
    case waitingForReply

    var title: String {
        switch self {
        case .review: "Wiedervorlage"
        case .waitingForReply: "Warte auf Antwort"
        }
    }
}

struct TaskFollowUp: Codable, Equatable {
    var kind: TaskFollowUpKind
    var date: Date
}

extension Entry {
    var suggestedWorkDuration: Int { max(1, workBlock?.durationMinutes ?? duration) }

    func taskReminderDate(_ reminder: TaskReminder) -> Date? {
        guard kind == .task else { return nil }
        switch reminder.schedule {
        case .at(let date):
            return date
        case .beforeDeadline(let minutes):
            guard let due, (0...10080).contains(minutes) else { return nil }
            let calendar = plannerCalendar
            let anchor = timed ? due : calendar.date(bySettingHour: 9, minute: 0, second: 0, of: due)
            guard let anchor, let day = calendar.date(byAdding: .day, value: -(minutes / 1440), to: anchor)
            else { return nil }
            return day.addingTimeInterval(-Double(minutes % 1440) * 60)
        }
    }
}
