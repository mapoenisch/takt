import Foundation

@main
struct ProposalChecks {
    @MainActor
    static func main() throws {
        // Eine übernommene Terminverschiebung behält die Dauer des Termins.
        let meetingStart = ParsedSlot(date: "2026-12-12", time: "10:00")!.date
        var meeting = Entry(title: "Abstimmung", kind: .appointment, due: meetingStart, timed: true,
                            event: CalendarEventData(end: meetingStart.addingTimeInterval(3600)))
        let move = ReviewIssue(kind: .notice, prompt: "Terminzeitpunkt verschieben?", options: [
            ReviewOption(title: "Verschieben", action: .useSlot, date: "2026-12-11", time: "10:00")])
        var noFollowUps: [Entry] = []
        ReviewSelection.choice(0).apply(to: &meeting, question: move, followUps: &noFollowUps)
        let movedStart = ParsedSlot(date: "2026-12-11", time: "10:00")!.date
        precondition(meeting.due == movedStart)
        precondition(meeting.event?.end == movedStart.addingTimeInterval(3600))
        // Ganztägig über die Zeitumstellung: zwei Kalendertage bleiben zwei Kalendertage.
        let tripStart = ParsedSlot(date: "2026-03-28", time: nil)!.date
        var trip = Entry(title: "Reise", kind: .appointment, due: tripStart, timed: false,
                         event: CalendarEventData(end: ParsedSlot(date: "2026-03-30", time: nil)!.date))
        let moveTrip = ReviewIssue(kind: .notice, prompt: "Termin verschieben?", options: [
            ReviewOption(title: "Verschieben", action: .useSlot, date: "2026-04-01", time: nil)])
        ReviewSelection.choice(0).apply(to: &trip, question: moveTrip, followUps: &noFollowUps)
        precondition(trip.due == ParsedSlot(date: "2026-04-01", time: nil)!.date)
        precondition(trip.event?.end == ParsedSlot(date: "2026-04-03", time: nil)!.date)

        guard let directory = ProcessInfo.processInfo.environment["TAKT_TEST_DIRECTORY"] else {
            fatalError("Für den Test ist ein isoliertes Planverzeichnis erforderlich.")
        }
        let home = URL(fileURLWithPath: directory, isDirectory: true)
        let path = home.appendingPathComponent("Plan.json")
        let localDocument = home.appendingPathComponent("Projektabsprache.txt")
        let valid = Suggestion(id: "valid", entry: Entry(title: "Unterlagen prüfen",
                               origin: Origin(label: "Datei", title: localDocument.lastPathComponent,
                                              link: localDocument.absoluteString, evidence: "Bitte die Unterlagen prüfen.")),
                               reason: "Es gibt eine konkrete Bitte.", sourceSection: "Seite 1")
        precondition(valid.reviewSourceURL == localDocument)
        var portal = PortalMailSignal(id: "notice", subject: "Neue Mitteilung", evidence: "Neue Mitteilung im Portal",
                                      received: "2026-12-08T09:00:00Z").proposal()
        precondition(portal.reviewSourceURL?.absoluteString == PortalMailSignal.portalURL)
        portal.entry.origin?.link = "https://example.test/"
        precondition(portal.reviewSourceURL == nil)

        var target = Entry(title: "Auftakt", workBlock: TaskWorkBlock(start: .now, durationMinutes: 45))
        let answered = ReviewIssue.dateMissing(for: "Auftakt")
        target.detail = EntryDetail(answers: [ReviewAnswer(issue: answered.id, prompt: answered.prompt, text: "Geklärt")])
        var older = target
        older.title = "Alter Titel"
        older.workBlock = nil
        let newQuestion = ReviewIssue.dateMissing(for: "Folgetermin")
        older.detail = EntryDetail(facts: [ExtractedFact(kind: .place, value: "Leipzig",
                                                         evidence: "Auftakt in Leipzig", section: "Seite 4")],
                                   pending: [answered, newQuestion])
        let changed = Suggestion(id: "changed", entry: older, reason: "Neue Angaben", targetEntryID: target.id)
        var question = valid
        question.id = "question"
        question.entry.id = UUID()
        question.entry.detail = EntryDetail(pending: [.dateMissing(for: question.entry.title)])
        var ambiguousAppointment = valid
        ambiguousAppointment.id = "ambiguous"
        ambiguousAppointment.entry.id = UUID()
        ambiguousAppointment.entry.kind = .appointment
        ambiguousAppointment.entry.due = .now
        var missingDeadline = valid
        missingDeadline.id = "missing-deadline"
        missingDeadline.entry.id = UUID()
        missingDeadline.entry.detail = EntryDetail(facts: [ExtractedFact(kind: .deadline, value: "Mitte Dezember",
                                                                         evidence: "bis Mitte Dezember", section: "Seite 1")])
        var incomplete = valid
        incomplete.id = "incomplete"
        incomplete.entry.id = UUID()
        incomplete.entry.origin = nil
        var hold = valid
        hold.id = "hold"
        hold.entry.id = UUID()

        let oldRecord = #"{"id":"old","entry":{"id":"16F9F86C-36F5-4A66-AB38-22B091D22FC0","title":"Alt","notes":"","kind":"task","timed":false,"duration":60,"priority":"normal","recurrence":"none"},"reason":"Alt"}"#
        let legacy = try JSONDecoder().decode(Suggestion.self, from: Data(oldRecord.utf8))
        precondition(legacy.sourceSection == nil && legacy.sourceDate == nil && legacy.deferredUntil == nil)
        precondition(legacy.isAvailable(at: .now) && !legacy.canAcceptDirectly)

        let workspace = Workspace(entries: [target], suggestions: [valid, changed, question, ambiguousAppointment,
                                                                   missingDeadline, incomplete, hold])
        try WorkspaceFile.write(workspace, to: path)
        let store = PlannerStore()
        precondition(!store.isDemo)
        let updatedDraft = store.entryForProposalReview(changed)
        precondition(updatedDraft.title == "Auftakt" && updatedDraft.workBlock == target.workBlock)
        precondition(updatedDraft.detail?.pending == [newQuestion])
        precondition(updatedDraft.detail?.facts.first?.value == "Leipzig")
        precondition(updatedDraft.detail?.answers.first?.text == "Geklärt")
        precondition(!store.acceptProposalDirectly(changed.id))
        precondition(!store.acceptProposalDirectly(question.id))
        precondition(!store.acceptProposalDirectly(ambiguousAppointment.id))
        precondition(!store.acceptProposalDirectly(missingDeadline.id))
        precondition(!store.acceptProposalDirectly(incomplete.id))
        precondition(store.acceptProposalDirectly(valid.id))
        precondition(!store.acceptProposalDirectly(valid.id))
        precondition(store.entries.filter { $0.id == valid.entry.id }.count == 1)

        let now = Date()
        let resumed = now.addingTimeInterval(3600)
        precondition(store.setProposalDeferral(hold.id, until: resumed))
        let reloaded = PlannerStore()
        let deferred = reloaded.suggestions.first { $0.id == hold.id }!
        precondition(deferred.deferredUntil == resumed)
        precondition(!deferred.isAvailable(at: now) && deferred.isAvailable(at: resumed))
        precondition(!reloaded.acceptProposalDirectly(hold.id, now: now))
        precondition(reloaded.setProposalDeferral(hold.id, until: nil))
        precondition(reloaded.suggestions.first { $0.id == hold.id }!.isAvailable(at: now))

        precondition(reloaded.resolve(changed, accepting: nil))
        precondition(reloaded.current.reviewed.contains(changed.id))
        precondition(reloaded.restoreDiscardedProposal(changed))
        precondition(!reloaded.current.reviewed.contains(changed.id))
        precondition(reloaded.suggestions.contains(changed))
        precondition(!reloaded.restoreDiscardedProposal(changed))

        // ⌘Z nach einem Scan: Der Undo-Stand darf spätere Scan-Vorschläge nicht löschen.
        let undoManager = UndoManager()
        undoManager.groupsByEvent = false
        reloaded.undoManager = undoManager
        undoManager.beginUndoGrouping()
        precondition(reloaded.setProposalDeferral(hold.id, until: resumed))
        undoManager.endUndoGrouping()
        let scanned = Suggestion(id: "scanned-after-edit", entry: Entry(title: "Später eingetroffen"),
                                 reason: "Nach dem Bearbeiten gefunden")
        reloaded.update { $0.suggestions.append(scanned) }
        precondition(reloaded.suggestions.contains { $0.id == scanned.id })
        undoManager.undo()
        precondition(reloaded.suggestions.first { $0.id == hold.id }?.deferredUntil == nil)
        precondition(reloaded.suggestions.contains { $0.id == scanned.id })
        undoManager.redo()
        precondition(reloaded.suggestions.first { $0.id == hold.id }?.deferredUntil == resumed)
        precondition(reloaded.suggestions.contains { $0.id == scanned.id })

        let backup = home.deletingLastPathComponent().appendingPathComponent("backup", isDirectory: true)
        try FileManager.default.moveItem(at: home, to: backup)
        try Data().write(to: home)
        defer {
            try? FileManager.default.removeItem(at: home)
            try? FileManager.default.moveItem(at: backup, to: home)
        }
        let beforeFailure = reloaded.current
        precondition(!reloaded.setProposalDeferral(hold.id, until: resumed))
        precondition(!reloaded.resolve(changed, accepting: nil))
        precondition(reloaded.storageError != nil && reloaded.current == beforeFailure)
        print("Vorschlagslogik, Abwärtskompatibilität, Quelllinks, Rückstellung, Rückgängig und Schreibfehler geprüft.")
    }
}
