import Foundation

let berlin = TimeZone(identifier: "Europe/Berlin")!
let german = Locale(identifier: "de_DE")
var plannerCalendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = berlin
    calendar.firstWeekday = 2
    return calendar
}

private let displayFormatters: NSCache<NSString, DateFormatter> = {
    let cache = NSCache<NSString, DateFormatter>()
    cache.countLimit = 64
    return cache
}()

func displayDate(_ date: Date, _ format: String, timeZone: TimeZone = berlin) -> String {
    let key = "\(timeZone.identifier)|\(format)" as NSString
    if let cached = displayFormatters.object(forKey: key) { return cached.string(from: date) }
    let formatter = DateFormatter()
    formatter.locale = german
    formatter.timeZone = timeZone
    formatter.dateFormat = format
    displayFormatters.setObject(formatter, forKey: key)
    return formatter.string(from: date)
}

func parseDay(_ text: String) -> Date? {
    guard text.wholeMatch(of: /[0-9]{4}-[0-9]{2}-[0-9]{2}/) != nil else { return nil }
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy-MM-dd"
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = berlin
    return formatter.date(from: text)
}

enum EntryKind: String, Codable, CaseIterable {
    case task, appointment
    var title: String { self == .task ? "Aufgabe" : "Termin" }
    var symbol: String { self == .task ? "circle" : "calendar" }
}

enum Priority: String, Codable, CaseIterable {
    case normal, high
    var title: String { self == .normal ? "Normal" : "Hoch" }
}

enum RepeatRule: String, Codable, CaseIterable {
    case none, daily, weekdays, weekly, monthly, yearly

    var title: String {
        switch self {
        case .none: "Einmalig"
        case .daily: "Täglich"
        case .weekdays: "Werktags (Mo–Fr)"
        case .weekly: "Wöchentlich"
        case .monthly: "Monatlich"
        case .yearly: "Jährlich"
        }
    }

    var component: Calendar.Component? {
        switch self {
        case .none: nil
        case .daily, .weekdays: .day
        case .weekly: .weekOfYear
        case .monthly: .month
        case .yearly: .year
        }
    }
}

struct Project: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var color: Int = 0
    var symbol: String?
    var connection: ProjectConnection?

    var kind: ProjectKind { connection?.kind ?? .idea }
    var icon: String { symbol ?? kind.icon }
}

struct Origin: Codable, Equatable {
    var label: String
    var title: String
    var link: String?
    var evidence: String
}

struct Entry: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String = ""
    var notes: String = ""
    var kind: EntryKind = .task
    var due: Date?
    var timed = false
    var duration = 60
    var project: UUID?
    var priority: Priority = .normal
    var recurrence: RepeatRule = .none
    var completed: Date?
    var origin: Origin?
    var detail: EntryDetail?
    var event: CalendarEventData?
    var goalID: UUID?
    var workBlock: TaskWorkBlock?
    var taskReminders: [TaskReminder]?
    var followUp: TaskFollowUp?
}

struct Suggestion: Identifiable, Codable, Equatable {
    var id: String
    var entry: Entry
    var reason: String
    var targetEntryID: UUID?
    var priorityHint: Int?
    var sourceSection: String?
    var sourceDate: Date?
    var deferredUntil: Date?

    func isAvailable(at date: Date) -> Bool {
        deferredUntil.map { $0 <= date } ?? true
    }

    var canAcceptDirectly: Bool {
        guard targetEntryID == nil, entry.completed == nil, entry.detail?.pending.isEmpty != false,
              !entry.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let evidence = entry.origin?.evidence,
              !evidence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        if entry.kind == .appointment {
            guard entry.due != nil else { return false }
            return entry.timed || entry.detail?.facts.contains {
                $0.kind == .time && $0.value.localizedCaseInsensitiveContains("ganztägig")
            } == true
        }
        if entry.due == nil, entry.detail?.facts.contains(where: { $0.kind == .deadline }) == true {
            return false
        }
        return !entry.timed || entry.due != nil
    }
}

struct Settings: Codable, Equatable {
    var mail = false
    var portalMail: Bool?
    var portalMailEnabled: Bool { portalMail ?? false }
    var folders: [SourceFolder] = []
    var focus: [SearchFocus]?
    var focusAreas: [SearchFocus] { focus ?? SearchFocus.initial }
    var daily = true
    var hasSources: Bool { mail || portalMailEnabled || !folders.isEmpty }
}

struct SourceFolder: Identifiable, Codable, Equatable {
    var id: String { path }
    var path: String
    var label: String
    var name: String { URL(fileURLWithPath: path).lastPathComponent }
}

struct ScanStatus: Codable, Equatable {
    var date: Date
    var summary: String
    var errors: [String]
}

struct Workspace: Codable, Equatable {
    var entries: [Entry] = []
    var projects: [Project] = []
    var suggestions: [Suggestion] = []
    var reviewed: Set<String> = []
    var settings = Settings()
    var lastScan: ScanStatus?
    var lastScheduledDay: String?
    var sourceCheckRuns: [String: SourceCheckRun]?
    var dailyCheckRun: DailyCheckRun?
    var importedFiles: [ImportedFile]?
    var calendarPreferences: CalendarPreferences?
    var storedCalendarLayers: [CalendarLayer]?
    var workspaceMemory: WorkspaceMemory?
    var storedGoals: [Goal]?
    var taskLinks: [TaskLink]?
    var canvasPositions: [UUID: CanvasPoint]?

    var calendarOptions: CalendarPreferences { calendarPreferences ?? CalendarPreferences() }
    var calendarLayers: [CalendarLayer] { storedCalendarLayers ?? CalendarLayer.defaults }
    var memoryState: WorkspaceMemory { workspaceMemory ?? WorkspaceMemory() }
    var planGoals: [Goal] { storedGoals ?? [] }
    var links: [TaskLink] { taskLinks ?? [] }
    var positions: [UUID: CanvasPoint] { canvasPositions ?? [:] }
    var files: [ImportedFile] { importedFiles ?? [] }
    var hasSources: Bool { settings.hasSources || projects.contains { $0.connection?.activeSource == true } }
}

enum WorkspaceFile {
    static func read(from url: URL) throws -> Workspace {
        guard FileManager.default.fileExists(atPath: url.path) else { return Workspace() }
        return try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: url))
    }

    static func write(_ workspace: Workspace, to url: URL) throws {
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let data = try JSONEncoder().encode(workspace)
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

enum Demo {
    static func workspace(now: Date = .now) -> Workspace {
        let sales = Project(name: "LeadPilot", color: 0)
        let learning = Project(name: "Weiterbildung", color: 1)
        let privateProject = Project(name: "Privat", color: 2)
        let cal = plannerCalendar
        let date: (Int, Int?) -> Date = { offset, hour in
            let day = cal.date(byAdding: .day, value: offset, to: cal.startOfDay(for: now))!
            return cal.date(byAdding: .hour, value: hour ?? 0, to: day)!
        }
        let checklistDeadline = date(3, nil)
        let deadlineWeekday = displayDate(checklistDeadline, "EEEE")
        let mail = Origin(label: "Apple Mail", title: "Unterlagen für den Demo-Termin",
                          evidence: "Kannst du die aktuelle Demo-Checkliste bis \(deadlineWeekday) schicken?")
        let obsidian = Origin(label: "Obsidian", title: "Wochenplanung.md",
                              evidence: "- [ ] Lernfragen zu Opportunity Management sammeln")
        let review = ReviewIssue(kind: .question, prompt: "Ist mit „aktuelle Demo-Checkliste“ die Fassung aus dem Projektordner gemeint?",
                                 evidence: mail.evidence, options: [
            ReviewOption(title: "Versionsstand kurz prüfen", action: .followUp, task: "Version der Demo-Checkliste prüfen"),
            ReviewOption(title: "Aktuelle Projektfassung verwenden", action: .record),
            ReviewOption(title: "Vor dem Versand nachfragen", action: .followUp, task: "Checklistenfassung erfragen")
        ])
        return Workspace(
            entries: [
                Entry(title: "Pitch-Unterlagen gegenlesen", due: date(-1, nil), project: sales.id, priority: .high),
                Entry(title: "CRM-Demo vorbereiten", due: date(0, nil), project: sales.id, priority: .high),
                Entry(title: "Lernnotizen zu Opportunity Management ergänzen", due: date(0, nil), project: learning.id),
                Entry(title: "Rückmeldung zum Ablauf einholen", due: date(0, nil), project: sales.id),
                Entry(title: "Übung zur Discovery-Frage abschließen", due: date(0, nil), project: learning.id, completed: now),
                Entry(title: "Demo-Durchlauf", kind: .appointment, due: date(0, 10), timed: true, duration: 30, project: sales.id),
                Entry(title: "Lernblock Salesforce", kind: .appointment, due: date(0, 14), timed: true, duration: 45, project: learning.id),
                Entry(title: "Projektboard aktualisieren", due: date(1, nil), project: sales.id),
                Entry(title: "Wochenrückblick", kind: .appointment, due: date(3, 10), timed: true, duration: 30),
                Entry(title: "Unterlagen ablegen", project: privateProject.id)
            ],
            projects: [sales, learning, privateProject],
            suggestions: [
                Suggestion(id: "example-mail", entry: Entry(title: "Demo-Checkliste verschicken", due: checklistDeadline,
                           project: sales.id, origin: mail, detail: EntryDetail(pending: [review])), reason: "In der Mail steht eine konkrete Bitte mit Frist."),
                Suggestion(id: "example-note", entry: Entry(title: "Lernfragen sammeln", project: learning.id,
                           origin: obsidian), reason: "Die Wochenplanung enthält einen offenen Punkt.")
            ]
        )
    }
}
