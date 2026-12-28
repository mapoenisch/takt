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

        let project = Project(name: "Müller", connection: ProjectConnection(directory: "/test", scan: true))
        let openTask = Entry(title: "Bericht", project: project.id)
        let closedTask = Entry(title: "Erledigt", completed: .now)
        let plan = Workspace(entries: [openTask, closedTask], projects: [project])
        precondition(SourceKind.folders.isEnabled(in: plan) && !SourceKind.github.isEnabled(in: plan))
        var disabled = plan
        disabled.projects[0].connection?.scan = false
        precondition(!SourceKind.folders.isEnabled(in: disabled))

        var change = Suggestion(id: "change", entry: openTask, reason: "Frist prüfen", targetEntryID: openTask.id)
        let valid = change
        change.id = "closed"
        change.targetEntryID = closedTask.id
        var orphan = Suggestion(id: "orphan", entry: Entry(title: "Neu", project: UUID()), reason: "Postfach")
        let accepted = PlannerStore.newSuggestions([change, valid, orphan, valid], in: plan)
        orphan.entry.project = nil
        precondition(accepted == [valid, orphan])

        let file = ImportedFile(name: "Anlage", storedName: "A", sha256: "", sourceURL: URL(fileURLWithPath: "/test"))
        let index = SearchIndex(entries: plan.entries, proposals: [valid], files: [file], projects: plan.projects)
        func matches(_ text: String) -> SearchIndex.Hits {
            index.results(for: text, entries: plan.entries, suggestions: [valid], files: [file])
        }
        precondition(matches("müller  BERICHT").items == [openTask])
        precondition(matches("Frist\tMüller").proposals == [valid])
        precondition(matches("anlage").documents == [file])
        precondition(matches("Bericht Frist").items.isEmpty)
        precondition(displayDate(.init(timeIntervalSince1970: 0), "HH:mm") == "01:00")

        precondition(displayDate(.init(timeIntervalSince1970: 0), "HH:mm", timeZone: TimeZone(secondsFromGMT: 0)!) == "00:00")
        let planner = PlannerStore()
        planner.leaveDemo()
        planner.changeSettings { $0.daily = false }
        planner.showDemo()
        let demo = planner.current
        let low = Suggestion(id: "low", entry: Entry(title: "Später"), reason: "Test", priorityHint: 1)
        let high = Suggestion(id: "high", entry: Entry(title: "Zuerst"), reason: "Test", priorityHint: 20)
        planner.update { $0.suggestions = [low, high] }
        precondition(planner.suggestions == [high, low])
        planner.update { $0.suggestions[0].priorityHint = 20 }
        precondition(planner.suggestions.map(\.id) == [low.id, high.id])
        planner.update { $0 = demo }

        planner.changeSettings { $0.daily = true }
        precondition(!planner.data.settings.daily)
        planner.leaveDemo()
        precondition(!planner.current.settings.daily)

        let quote = "Am 11. Dezember 2026 bis 16:00 Uhr"
        var source = SourceText(key: "test.md", label: "Projektordner", title: "Test", received: nil,
                                text: quote, link: nil, context: "")
        let deadline = ParsedSlot(date: "2026-12-11", time: "16:00")!.date
        let savedFact = ExtractedFact(kind: .deadline, value: "11. Dezember 2026, 16:00 Uhr", evidence: quote)
        let saved = Entry(title: "Checkliste", due: deadline, timed: true, detail: EntryDetail(facts: [savedFact]))
        var finding = Finding(source: 0, kind: .task, title: saved.title, date: "2026-12-11", time: "16:00",
                              evidence: quote, reason: "Frist ergänzen", relatedEntry: saved.id.uuidString,
                              facts: [FactFinding(source: 0, kind: .deadline, value: "2026-12-11 um 16:00 Uhr", evidence: quote)],
                              issues: [IssueFinding(source: 0, kind: .notice, prompt: "Frist ergänzen?", evidence: quote,
                                                    options: [ReviewOption(title: "Frist eintragen", action: .record,
                                                                           date: "2026-12-11", time: "16:00")], preferred: 0)])
        precondition(Analyzer.proposal(for: finding, from: [source], projects: [], entries: [saved]) == nil)
        finding.time = "15:00"
        finding.evidence = "Am 11. Dezember 2026 bis 15:00 Uhr"
        finding.facts = nil
        finding.issues = nil
        source.text = finding.evidence
        let changed = Analyzer.proposal(for: finding, from: [source], projects: [], entries: [saved])
        precondition(changed?.entry.detail?.pending.first?.options.first?.action == .useSlot)
        precondition(changed?.entry.detail?.pending.first?.options.first?.time == "15:00")

        // Eine beantwortete Verschiebung darf spätere Verschiebungen nicht unterdrücken,
        // dieselbe Verschiebung aber auch nicht erneut abfragen.
        let firstQuestion = changed!.entry.detail!.pending.first!
        var answered = saved
        answered.detail?.answers = [ReviewAnswer(issue: firstQuestion.id, prompt: firstQuestion.prompt,
                                                 text: "Bestehenden Eintrag beibehalten")]
        precondition(Analyzer.proposal(for: finding, from: [source], projects: [], entries: [answered]) == nil)
        finding.time = "14:00"
        finding.evidence = "Am 11. Dezember 2026 bis 14:00 Uhr"
        source.text = finding.evidence
        let rescheduled = Analyzer.proposal(for: finding, from: [source], projects: [], entries: [answered])
        let laterQuestion = rescheduled?.entry.detail?.pending.first
        precondition(laterQuestion?.options.first?.action == .useSlot)
        precondition(laterQuestion?.options.first?.time == "14:00")
        precondition(laterQuestion?.prompt != firstQuestion.prompt)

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

        // Ein erfolgreicher manueller Scan heute zählt als „heute geprüft“, auch wenn der Tagescheck gestern lief.
        let calendar = plannerCalendar
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now)!
        planner.update {
            $0.dailyCheckRun = DailyCheckRun(day: displayDate(yesterday, "yyyy-MM-dd"), outcome: .completed,
                                             status: ScanStatus(date: yesterday, summary: "Gestern", errors: []))
            $0.lastScan = ScanStatus(date: yesterday, summary: "Gestern manuell", errors: [])
        }
        precondition(planner.lastCheckToday == nil)
        planner.update { $0.lastScan = ScanStatus(date: now, summary: "Heute manuell", errors: []) }
        precondition(planner.lastCheckToday.map { calendar.isDate($0, inSameDayAs: now) } == true)
        planner.update { $0.lastScan = ScanStatus(date: now, summary: "Fehler", errors: ["Zugriff verweigert"]) }
        precondition(planner.lastCheckToday == nil)
        planner.update {
            $0.dailyCheckRun = DailyCheckRun(day: displayDate(now, "yyyy-MM-dd"), outcome: .completed,
                                             status: ScanStatus(date: now.addingTimeInterval(-60), summary: "Heute", errors: []))
        }
        precondition(planner.lastCheckToday.map { abs($0.timeIntervalSince(now.addingTimeInterval(-60))) < 0.001 } == true)

        print("Alte Pläne, Prüfhinweise, wiederholte Scans und Tagescheck-Quittierung geprüft.")
    }
}
