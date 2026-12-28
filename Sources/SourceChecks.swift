import Foundation

enum SourceKind: String, CaseIterable {
    case mail, portalMail, folders, github

    var title: String {
        switch self {
        case .mail: "Apple Mail"
        case .portalMail: PortalMailSignal.sourceLabel
        case .folders: "Obsidian und Projektordner"
        case .github: "GitHub-Projekte"
        }
    }

    func isEnabled(in workspace: Workspace) -> Bool {
        switch self {
        case .mail: return workspace.settings.mail
        case .portalMail: return workspace.settings.portalMailEnabled
        case .folders:
            return !workspace.settings.folders.isEmpty || workspace.projects.contains {
                guard let connection = $0.connection else { return false }
                return connection.scan && connection.folderURL != nil
            }
        case .github:
            return workspace.projects.contains {
                guard let connection = $0.connection else { return false }
                return connection.scan && connection.repository != nil
            }
        }
    }
}

struct SourceCheckRun: Codable, Equatable {
    var date: Date
    var errors: [String] = []
}

enum SourceCheckState: Equatable {
    case paused, pending, running, connected, failed

    var title: String {
        switch self {
        case .paused: "Pausiert"
        case .pending: "Wartet auf den ersten Check"
        case .running: "Prüfung läuft"
        case .connected: "Verbunden"
        case .failed: "Fehler"
        }
    }
}

struct SourceCheck: Identifiable {
    var id: String
    var title: String
    var state: SourceCheckState
    var lastRun: Date?
    var errors: [String] = []
    var detail: String? = nil
}

enum DailyCheckOutcome: String, Codable {
    case completed, skipped, failed
}

struct DailyCheckRun: Codable, Equatable {
    var day: String
    var outcome: DailyCheckOutcome
    var status: ScanStatus

    static func skipped(at date: Date = .now, reason: String) -> Self {
        Self(day: displayDate(date, "yyyy-MM-dd"), outcome: .skipped,
             status: ScanStatus(date: date, summary: reason, errors: []))
    }

    func blocksRetry(on day: String) -> Bool {
        self.day == day && outcome != .failed
    }
}

struct DailyCheckRequest {
    let url: URL
    let token: String

    static func read(from bridge: URL?, on day: String) -> Self? {
        guard let url = bridge?.appendingPathComponent("daily.request"),
              let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
              displayDate(date, "yyyy-MM-dd") == day,
              let contents = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let token = contents.trimmingCharacters(in: .whitespacesAndNewlines)
        guard token.isEmpty || UUID(uuidString: token) != nil else { return nil }
        return Self(url: url, token: token)
    }

    func writeReceipt(for run: DailyCheckRun) throws {
        let receipt = url.deletingLastPathComponent().appendingPathComponent("daily.status")
        // The schedule runner sees status and counts. Evidence remains in the app.
        let content = "\(displayDate(run.status.date, "yyyy-MM-dd HH:mm:ss"))\n\(run.outcome.rawValue)\n\(token)\n\(run.status.summary)\n\(run.status.errors.count) Hinweise\n"
        try content.write(to: receipt, atomically: true, encoding: .utf8)
        try? FileManager.default.removeItem(at: url)
    }
}
