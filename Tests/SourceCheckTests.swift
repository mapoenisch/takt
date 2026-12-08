import Foundation

@main
struct SourceCheckTests {
    @MainActor
    static func main() throws {
        let legacy = Data(#"{"entries":[],"projects":[],"suggestions":[],"reviewed":[],"settings":{"mail":false,"folders":[],"daily":true}}"#.utf8)
        var workspace = try JSONDecoder().decode(Workspace.self, from: legacy)
        precondition(!workspace.hasSources && !workspace.settings.portalMailEnabled)
        precondition(workspace.sourceCheckRuns == nil && workspace.dailyCheckRun == nil)
        workspace.settings.portalMail = true
        precondition(workspace.hasSources && SourceKind.portalMail.isEnabled(in: workspace))
        precondition(!SourceKind.mail.isEnabled(in: workspace))

        var signal = PortalMailSignal(id: "<ONE@service.arbeitsagentur.de>", subject: "Neue Mitteilung", evidence: "Neue Mitteilungen im Portal.", received: "2026-12-08T07:30:00.000Z")
        let first = signal.proposal()
        signal.id = "one@service.arbeitsagentur.de"
        let repeated = signal.proposal()
        signal.id = "two@service.arbeitsagentur.de"
        let different = signal.proposal()
        precondition(PortalMailSignal.isPortal(first) && first.id == repeated.id && first.id != different.id)
        precondition(first.entry.origin?.link == PortalMailSignal.portalURL && first.entry.origin?.evidence == signal.evidence)
        precondition(first.entry.due == nil && first.sourceDate != nil)
        precondition(PlannerStore.newSuggestions([first, repeated, different], in: workspace).map(\.id) == [first.id, different.id])
        workspace.suggestions = [first]
        precondition(PlannerStore.newSuggestions([repeated], in: workspace).isEmpty)
        workspace.suggestions = []
        workspace.reviewed = [first.id]
        workspace.entries = [first.entry]
        workspace.entries[0].completed = .now
        precondition(PlannerStore.newSuggestions([repeated, different], in: workspace).map(\.id) == [different.id])

        let now = Date.now
        let day = displayDate(now, "yyyy-MM-dd")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let marker = folder.appendingPathComponent("daily.request")
        let receipt = folder.appendingPathComponent("daily.status")
        let status = ScanStatus(date: now, summary: "Beispielcheck", errors: ["Beispielzugriff verweigert"])
        let failed = DailyCheckRun(day: day, outcome: .failed, status: status)
        precondition(!failed.blocksRetry(on: day))
        let failedToken = UUID().uuidString
        try failedToken.write(to: marker, atomically: true, encoding: .utf8)
        try DailyCheckRequest.read(from: folder, on: day)!.writeReceipt(for: failed)
        let failure = try String(contentsOf: receipt, encoding: .utf8)
        precondition(failure.contains("\nfailed\n\(failedToken)\n"))
        precondition(!failure.contains(status.errors[0]))
        precondition(!FileManager.default.fileExists(atPath: marker.path))

        let completed = DailyCheckRun(day: day, outcome: .completed, status: ScanStatus(date: now, summary: "Prüfung abgeschlossen", errors: []))
        let completedToken = UUID().uuidString
        try completedToken.write(to: marker, atomically: true, encoding: .utf8)
        try DailyCheckRequest.read(from: folder, on: day)!.writeReceipt(for: completed)
        let success = try String(contentsOf: receipt, encoding: .utf8)
        precondition(success.contains("\ncompleted\n\(completedToken)\n") && !success.contains(failedToken))
        precondition(completed.blocksRetry(on: day) && !completed.blocksRetry(on: "2099-01-01"))
        print("Alte Pläne, Prüfhinweise, wiederholte Scans und Tagescheck-Quittierung geprüft.")
    }
}
