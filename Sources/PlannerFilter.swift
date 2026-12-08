import Foundation

enum PlannerFilter: String, CaseIterable, Identifiable {
    case jobcenter, followUps, deadlines

    var id: Self { self }

    var title: String {
        switch self {
        case .jobcenter: "Jobcenter · offen"
        case .followUps: "Wiedervorlagen"
        case .deadlines: "Fristen · nächste 7 Tage"
        }
    }

    var symbol: String {
        switch self {
        case .jobcenter: "building.columns"
        case .followUps: "clock.arrow.circlepath"
        case .deadlines: "calendar.badge.exclamationmark"
        }
    }

    func includes(_ entry: Entry, project: String?, today: Date, calendar: Calendar) -> Bool {
        guard entry.kind == .task, entry.completed == nil else { return false }
        switch self {
        case .jobcenter:
            return [entry.title, entry.origin?.label, entry.origin?.title, project].compactMap { $0 }
                .contains { $0.localizedCaseInsensitiveContains("Jobcenter") }
        case .followUps:
            return entry.followUp != nil
        case .deadlines:
            guard let due = entry.due, let end = calendar.date(byAdding: .day, value: 7, to: today) else { return false }
            return due >= today && due < end
        }
    }
}
