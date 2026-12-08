import AppKit
import SwiftUI

@MainActor
final class PlannerStore: ObservableObject {
    @Published private(set) var data = Workspace()
    @Published private var demoData = Demo.workspace()
    @Published private(set) var isDemo = false
    @Published private(set) var scanning = false
    @Published private(set) var importing = false
    @Published private(set) var importErrors: [String] = []
    @Published private(set) var reviewingWeek = false
    @Published private(set) var weeklyReviewError: String?
    var editingWeeklyMemory = false
    private var lastWeeklyAttempt: Date?
    @Published var storageError: String?
    private let file: URL
    private let bridge: URL?
    private var timer: Timer?
    private var loadFailed = false

    var current: Workspace { isDemo ? demoData : data }
    var entries: [Entry] { current.entries }
    var projects: [Project] { current.projects }
    var suggestions: [Suggestion] {
        let today = plannerCalendar.startOfDay(for: .now)
        func rank(_ proposal: Suggestion) -> Int {
            let days = proposal.entry.due.flatMap {
                plannerCalendar.dateComponents([.day], from: today, to: plannerCalendar.startOfDay(for: $0)).day
            }
            let urgency = days.map { (0...3).contains($0) ? (4 - $0) * 4 : 0 } ?? 0
            return (proposal.priorityHint ?? 0) + (proposal.entry.detail?.focus == nil ? 0 : 13) + urgency
        }
        return current.suggestions.enumerated().sorted {
            let left = rank($0.element)
            let right = rank($1.element)
            return left == right ? $0.offset < $1.offset : left > right
        }.map(\.element)
    }
    var files: [ImportedFile] { data.files }

    init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let args = ProcessInfo.processInfo.arguments
        let testHome = ProcessInfo.processInfo.environment["TAKT_TEST_DIRECTORY"]
        let folder = testHome.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? home.appendingPathComponent("Library/Application Support/Takt", isDirectory: true)
        file = folder.appendingPathComponent("Plan.json")
        bridge = testHome == nil && !args.contains("--demo")
            ? (Bundle.main.object(forInfoDictionaryKey: "TaktScheduleDirectory") as? String).map { URL(fileURLWithPath: $0, isDirectory: true) }
            : nil
        do {
            data = try WorkspaceFile.read(from: file)
            isDemo = args.contains("--demo") || !FileManager.default.fileExists(atPath: file.path)
        } catch {
            loadFailed = true
            storageError = "Der lokale Plan konnte nicht gelesen werden. Die vorhandene Datei wurde erhalten."
        }
        if data.calendarOptions.remindersEnabled == true { CalendarAlerts.update(data) }
        if bridge != nil || (testHome == nil && !args.contains("--demo")) {
            timer = Timer.scheduledTimer(withTimeInterval: bridge == nil ? 60 : 6, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.checkSchedule() }
            }
        }
    }

    func project(_ id: UUID?) -> Project? { projects.first { $0.id == id } }

    func showDemo() { isDemo = true }

    func leaveDemo() {
        isDemo = false
        if !FileManager.default.fileExists(atPath: file.path) { updateReal { _ in } }
    }

    @discardableResult
    func update(_ body: (inout Workspace) -> Void) -> Bool {
        if isDemo {
            body(&demoData)
            return true
        }
        return updateReal(body)
    }

    @discardableResult
    private func updateReal(_ body: (inout Workspace) -> Void) -> Bool {
        guard !loadFailed else {
            storageError = "Bitte stelle die Lesbarkeit des lokalen Plans wieder her und starte Takt neu."
            return false
        }
        var copy = data
        body(&copy)
        do {
            try WorkspaceFile.write(copy, to: file)
            let calendarChanged = data.entries != copy.entries || data.calendarOptions != copy.calendarOptions
            data = copy
            if calendarChanged { CalendarAlerts.update(copy) }
            return true
        } catch {
            storageError = "Takt konnte den Plan nicht speichern. Prüfe den freien Speicher und die Schreibrechte."
            return false
        }
    }

    @discardableResult
    func save(_ entry: Entry, followUps: [Entry] = [], relations: (Set<UUID>, Set<UUID>)? = nil,
              occurrenceOf: (UUID, Date)? = nil) -> Bool {
        guard let newLinks = validatedLinks(for: entry, relations: relations) else { return false }
        if let occurrenceOf, !current.entries.contains(where: { $0.id == occurrenceOf.0 }) {
            storageError = "Die Terminserie ist nicht mehr im Plan."
            return false
        }
        return update { workspace in
            if let (seriesID, occurrence) = occurrenceOf,
               let index = workspace.entries.firstIndex(where: { $0.id == seriesID }) {
                var event = workspace.entries[index].event ?? CalendarEventData()
                event.excludedDates = (event.excludedDates ?? []) + [occurrence]
                workspace.entries[index].event = event
            }
            if let index = workspace.entries.firstIndex(where: { $0.id == entry.id }) {
                workspace.entries[index] = entry
            } else {
                workspace.entries.append(entry)
            }
            workspace.taskLinks = newLinks
            appendFollowUps(followUps, to: &workspace)
        }
    }

    private func validatedLinks(for entry: Entry, relations: (Set<UUID>, Set<UUID>)?) -> [TaskLink]? {
        if let goal = entry.goalID, !current.planGoals.contains(where: { $0.id == goal }) {
            storageError = "Das ausgewählte Ziel ist nicht mehr im Plan."
            return nil
        }
        let existing = current.links
        if entry.kind != .task { return existing.filter { $0.predecessor != entry.id && $0.successor != entry.id } }
        guard let (before, after) = relations else { return existing }
        let tasks = Set(entries.filter { $0.kind == .task }.map(\.id))
        guard before.isSubset(of: tasks), after.isSubset(of: tasks) else {
            storageError = "Eine verknüpfte Aufgabe ist nicht mehr im Plan."
            return nil
        }
        let additional = before.map { TaskLink(predecessor: $0, successor: entry.id) }
            + after.map { TaskLink(predecessor: entry.id, successor: $0) }
        var result = existing.filter { $0.predecessor != entry.id && $0.successor != entry.id }
        for link in additional {
            guard !TaskLink.wouldCreateCycle(link, in: result) else {
                storageError = "Die Aufgabenverknüpfungen würden einen Kreis bilden."
                return nil
            }
            result.append(link)
        }
        return result
    }

    func remove(_ entry: Entry) {
        update { workspace in
            workspace.entries.removeAll { $0.id == entry.id }
            workspace.taskLinks = workspace.links.filter { $0.predecessor != entry.id && $0.successor != entry.id }
            workspace.canvasPositions?.removeValue(forKey: entry.id)
        }
    }

    func completionBlockers(_ entry: Entry) -> [String] {
        let requirements = entry.detail?.requirements.filter { !$0.done }.map(\.title) ?? []
        let predecessors = Set(current.links.filter { $0.successor == entry.id }.map(\.predecessor))
        return requirements + entries.filter { predecessors.contains($0.id) && $0.completed == nil }.map { "Vorher: " + $0.title }
    }

    func complete(_ entry: Entry, overrideRequirements: Bool = false) {
        guard entry.completed != nil || overrideRequirements || completionBlockers(entry).isEmpty else { return }
        update { workspace in
            guard let index = workspace.entries.firstIndex(where: { $0.id == entry.id }) else { return }
            if workspace.entries[index].completed != nil {
                workspace.entries[index].completed = nil
                return
            }
            workspace.entries[index].completed = .now
            guard entry.kind == .task, let component = entry.recurrence.component, let due = entry.due else { return }
            let calendar = plannerCalendar
            let today = calendar.startOfDay(for: .now)
            var distance = max(1, calendar.dateComponents([component], from: due, to: today).value(for: component) ?? 1)
            guard var nextDate = calendar.date(byAdding: component, value: distance, to: due) else { return }
            if nextDate < today {
                distance += 1
                guard let next = calendar.date(byAdding: component, value: distance, to: due) else { return }
                nextDate = next
            }
            if entry.recurrence == .weekdays {
                while calendar.isDateInWeekend(nextDate), let next = calendar.date(byAdding: .day, value: 1, to: nextDate) {
                    nextDate = next
                }
            }
            let existing = workspace.entries.contains {
                $0.completed == nil && $0.id != entry.id && $0.title == entry.title && $0.project == entry.project && $0.due == nextDate
            }
            if !existing {
                var next = entry
                next.id = UUID()
                next.completed = nil
                next.due = nextDate
                workspace.entries.append(next)
            }
        }
    }

    func saveProject(_ project: Project) {
        update { workspace in
            let hadSources = workspace.hasSources
            if let index = workspace.projects.firstIndex(where: { $0.id == project.id }) {
                workspace.projects[index] = project
            } else {
                workspace.projects.append(project)
            }
            if !hadSources && workspace.hasSources {
                workspace.lastScheduledDay = displayDate(.now, "yyyy-MM-dd")
            }
        }
    }

    func removeProject(_ project: Project) {
        update { workspace in
            workspace.projects.removeAll { $0.id == project.id }
            workspace.storedGoals = workspace.planGoals.map {
                var goal = $0
                if goal.project == project.id { goal.project = nil }
                return goal
            }
            for index in workspace.entries.indices where workspace.entries[index].project == project.id {
                workspace.entries[index].project = nil
            }
            for index in workspace.suggestions.indices where workspace.suggestions[index].entry.project == project.id {
                workspace.suggestions[index].entry.project = nil
            }
        }
    }

    @discardableResult
    func resolve(_ proposal: Suggestion, accepting entry: Entry?, followUps: [Entry] = [],
                 relations: (Set<UUID>, Set<UUID>)? = nil) -> Bool {
        let links: [TaskLink]
        if let entry {
            guard let result = validatedLinks(for: entry, relations: relations) else { return false }
            links = result
        } else { links = current.links }
        if let id = proposal.targetEntryID, entry != nil,
           !current.entries.contains(where: { $0.id == id && $0.completed == nil }) {
            storageError = "Der Eintrag zu diesem Vorschlag ist nicht mehr offen."
            return false
        }
        return update { workspace in
            guard workspace.suggestions.contains(where: { $0.id == proposal.id }) else { return }
            if let entry {
                if let target = proposal.targetEntryID,
                   let index = workspace.entries.firstIndex(where: { $0.id == target && $0.completed == nil }) {
                    workspace.entries[index] = entry
                } else if proposal.targetEntryID == nil {
                    workspace.entries.append(entry)
                } else {
                    storageError = "Der Eintrag zu diesem Vorschlag ist nicht mehr offen."
                    return
                }
                workspace.taskLinks = links
                appendFollowUps(followUps, to: &workspace)
            }
            workspace.reviewed.insert(proposal.id)
            workspace.suggestions.removeAll { $0.id == proposal.id }
        }
    }

    func changeSettings(_ mutate: (inout Settings) -> Void) {
        updateReal {
            let hadSources = $0.hasSources
            mutate(&$0.settings)
            if !hadSources && $0.hasSources {
                // Initial setup is followed by the user-controlled preview check.
                $0.lastScheduledDay = displayDate(.now, "yyyy-MM-dd")
            }
        }
    }

    func addFolder(kind: String) {
        let dialog = NSOpenPanel()
        dialog.canChooseDirectories = true
        dialog.canChooseFiles = false
        dialog.canCreateDirectories = false
        dialog.prompt = "Ordner auswählen"
        if kind == "Obsidian" {
            let vault = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Obsidian Vault")
            if FileManager.default.fileExists(atPath: vault.path) { dialog.directoryURL = vault }
        }
        guard dialog.runModal() == .OK, let url = dialog.url else { return }
        let folder = SourceFolder(path: url.resolvingSymlinksInPath().path, label: kind)
        if !data.settings.folders.contains(where: { $0.path == folder.path }) {
            changeSettings { $0.folders.append(folder) }
        }
    }

    func checkSchedule() {
        checkWeeklyMemory()
        guard let bridge else { return }
        let marker = bridge.appendingPathComponent("daily.request")
        let today = displayDate(.now, "yyyy-MM-dd")
        let requested = (try? marker.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        let decodableRequest = requested.map { displayDate($0, "yyyy-MM-dd") == today } ?? false
        let scheduledTimePassed = displayDate(.now, "HHmm") >= "0830"
        guard !scanning, !loadFailed, decodableRequest || scheduledTimePassed else { return }
        if data.lastScheduledDay == today {
            if decodableRequest {
                let reason = data.lastScan.flatMap {
                    displayDate($0.date, "yyyy-MM-dd") == today ? $0 : nil
                } ?? ScanStatus(date: .now, summary: "Tagescheck für heute übersprungen", errors: [])
                reportSchedule(reason)
                try? FileManager.default.removeItem(at: marker)
            }
        } else if data.settings.daily, data.hasSources {
            updateReal { $0.lastScheduledDay = today }
            guard data.lastScheduledDay == today else { return }
            scan(scheduled: true)
        } else if decodableRequest {
            reportSchedule(ScanStatus(date: .now, summary: data.settings.daily ? "Keine Quellen verbunden" : "Tagescheck pausiert", errors: []))
            try? FileManager.default.removeItem(at: marker)
        }
    }

    func setWeeklyMemoryEnabled(_ enabled: Bool) {
        guard !isDemo else { return }
        changeMemory {
            $0.weeklyReviewEnabledSince = enabled ? .now : nil
            if enabled && $0.weeklyDocument == nil {
                $0.documents.append(WorkspaceDocument(id: WorkspaceMemory.weeklyDocumentID,
                    name: "Codex-Gedächtnis.md", body: "# Codex-Gedächtnis", scope: .memory))
            }
        }
        weeklyReviewError = nil
        lastWeeklyAttempt = nil
    }

    private func checkWeeklyMemory(now: Date = .now) {
        let memory = data.memoryState
        guard memory.enabled, let enabledSince = memory.weeklyReviewEnabledSince,
              let friday = WeeklyMemory.latestFriday(at: now), friday >= enabledSince,
              memory.weeklyReviewThrough.map({ $0 < friday }) ?? true,
              lastWeeklyAttempt.map({ now.timeIntervalSince($0) >= 900 }) ?? true else { return }
        reviewWeeklyMemory(through: friday)
    }

    func reviewWeeklyMemory(through date: Date = .now) {
        let memory = data.memoryState
        guard !isDemo, !loadFailed, !reviewingWeek, !editingWeeklyMemory, memory.enabled,
              memory.weeklyReviewEnabledSince != nil else { return }
        let friday = WeeklyMemory.latestFriday(at: date)
        let previous = memory.weeklyDocument
        let workspace = data
        let started = Date.now
        reviewingWeek = true
        weeklyReviewError = nil
        lastWeeklyAttempt = started
        Task {
            defer { reviewingWeek = false }
            do {
                let summary = try await Task.detached(priority: .utility) {
                    let observations = try WeeklyMemory.observations(in: workspace, through: date)
                    return try WeeklyMemory.summarize(observations: observations, previous: previous?.body ?? "")
                }.value
                let current = data.memoryState
                guard current.enabled, current.weeklyReviewEnabledSince == memory.weeklyReviewEnabledSince else { return }
                guard !editingWeeklyMemory, current.weeklyDocument == previous else {
                    weeklyReviewError = "Das Gedächtnis wurde während des Rückblicks bearbeitet. Der Rückblick wird erneut versucht."
                    return
                }
                var document = previous ?? WorkspaceDocument(id: WorkspaceMemory.weeklyDocumentID,
                    name: "Codex-Gedächtnis.md", body: "# Codex-Gedächtnis", scope: .memory)
                document.body += "\n\n## Rückblick bis \(displayDate(date, "dd.MM.yyyy"))\n\n\(summary)"
                guard document.body.utf8.count <= WorkspaceDocument.maximumFileBytes else {
                    weeklyReviewError = "Das Codex-Gedächtnis ist voll. Kürze die Datei, damit Takt weitere Rückblicke ergänzen kann."
                    return
                }
                if !updateReal({ workspace in
                    var state = workspace.memoryState
                    state.documents.removeAll { $0.id == document.id }
                    state.documents.append(document)
                    state.weeklyReviewUpdated = started
                    if let friday, friday >= (state.weeklyReviewEnabledSince ?? started) {
                        state.weeklyReviewThrough = friday
                    }
                    workspace.workspaceMemory = state
                }) {
                    weeklyReviewError = "Takt konnte den Rückblick nicht speichern."
                }
            } catch {
                weeklyReviewError = error.localizedDescription
            }
        }
    }

    func scan(scheduled: Bool = false) {
        guard !scanning, !loadFailed, data.hasSources else { return }
        scanning = true
        let settings = data.settings
        let entries = data.entries
        let projects = data.projects
        let memory = data.memoryState
        Task {
            let result = await Task.detached(priority: .utility) {
                do {
                    return try Analyzer.run(settings: settings, entries: entries, projects: projects, now: .now, memory: memory)
                } catch {
                    return AnalysisResult(suggestions: [], count: 0, errors: [error.localizedDescription])
                }
            }.value
            let fresh = newSuggestions(result.suggestions, in: data)
            let summary: String
            if !result.errors.isEmpty && fresh.isEmpty {
                summary = "Check mit Hinweisen beendet"
            } else if fresh.isEmpty {
                summary = "Keine neuen Vorschläge"
            } else {
                summary = fresh.count == 1 ? "1 neuer Vorschlag" : "\(fresh.count) neue Vorschläge"
            }
            let status = ScanStatus(date: .now, summary: summary, errors: result.errors)
            updateReal {
                $0.suggestions.append(contentsOf: fresh)
                $0.lastScan = status
            }
            if scheduled {
                reportSchedule(data.lastScan == status ? status : ScanStatus(date: .now, summary: "Speichern fehlgeschlagen", errors: ["Der lokale Plan war nicht beschreibbar."]))
                if let bridge { try? FileManager.default.removeItem(at: bridge.appendingPathComponent("daily.request")) }
            }
            scanning = false
        }
    }

    func importFiles(_ selected: [URL]) {
        guard !selected.isEmpty else { return }
        importDocuments { directory in
            selected.map { url in
                do {
                    return .success(try FileAnalysis.register(url, directory: directory))
                } catch {
                    return .failure(.message("\(url.lastPathComponent) · \(error.localizedDescription)"))
                }
            }
        }
    }

    func importText(_ text: String, onSaved: @escaping () -> Void) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        importDocuments(onSaved: onSaved) { directory in
            do {
                return [.success(try FileAnalysis.registerText(text, directory: directory))]
            } catch {
                return [.failure(.message("Texteingabe · \(error.localizedDescription)"))]
            }
        }
    }

    private func importDocuments(onSaved: (() -> Void)? = nil,
                                 register: @escaping @Sendable (URL) -> [Result<ImportedFile, AnalysisProblem>]) {
        guard !importing, !loadFailed else { return }
        if isDemo { leaveDemo() }
        importing = true
        importErrors = []
        let directory = file.deletingLastPathComponent().appendingPathComponent("Imports", isDirectory: true)
        Task {
            let registered = await Task.detached(priority: .utility) {
                register(directory)
            }.value
            var known = Set(files.map(\.sha256))
            var new: [ImportedFile] = []
            for item in registered {
                switch item {
                case .success(let imported):
                    if known.insert(imported.sha256).inserted {
                        new.append(imported)
                    } else {
                        try? FileManager.default.removeItem(at: imported.sourceURL)
                        importErrors.append("\(imported.name) ist bereits in Takt.")
                    }
                case .failure(let error):
                    importErrors.append(error.localizedDescription)
                }
            }
            guard !new.isEmpty else { importing = false; return }
            if updateReal({ $0.importedFiles = $0.files + new }) {
                onSaved?()
                await analyzeFiles(new)
            } else {
                for file in new { try? FileManager.default.removeItem(at: file.sourceURL) }
            }
            importing = false
        }
    }

    func retryFile(_ imported: ImportedFile) {
        guard !importing, !loadFailed else { return }
        importing = true
        importErrors = []
        Task {
            await analyzeFiles([imported])
            importing = false
        }
    }

    private func analyzeFiles(_ documents: [ImportedFile]) async {
        for document in documents {
            let entries = data.entries + data.suggestions.map(\.entry)
            let projects = data.projects
            let focuses = data.settings.focusAreas.filter(\.enabled).map(\.name)
            let memory = data.memoryState
            let result = await Task.detached(priority: .utility) {
                FileAnalysis.analyze(document, entries: entries, projects: projects, focuses: focuses, memory: memory)
            }.value
            updateReal { workspace in
                let current = workspace.files
                guard let previous = current.first(where: { $0.id == document.id }) else { return }
                var replacement = result.file
                replacement.answers = previous.answers
                workspace.importedFiles = current.map { $0.id == document.id ? replacement : $0 }
                workspace.suggestions += newSuggestions(result.suggestions, in: workspace)
            }
        }
    }

    func answerFile(_ fileID: UUID, issue: ReviewIssue, selection: ReviewSelection) {
        updateReal { workspace in
            let files = workspace.files
            guard let file = files.first(where: { $0.id == fileID }),
                  file.issues.contains(where: { $0.id == issue.id }),
                  !file.answers.contains(where: { $0.issue == issue.id }) else { return }
            var scratch = Entry(origin: Origin(label: "Datei", title: file.name,
                                               link: file.sourceURL.absoluteString, evidence: issue.evidence ?? ""))
            var followUps: [Entry] = []
            selection.apply(to: &scratch, question: issue, followUps: &followUps)
            if let answer = scratch.detail?.answers.first {
                var replacement = file
                replacement.answers.append(answer)
                workspace.importedFiles = files.map { $0.id == fileID ? replacement : $0 }
                appendFollowUps(followUps, to: &workspace)
            }
        }
    }

    private func appendFollowUps(_ followUps: [Entry], to workspace: inout Workspace) {
        var existing = Set(workspace.entries.filter { $0.completed == nil }.map { $0.title.lowercased() })
        workspace.entries += followUps.filter { existing.insert($0.title.lowercased()).inserted }
    }

    private func newSuggestions(_ suggestions: [Suggestion], in workspace: Workspace) -> [Suggestion] {
        var existing = Set(workspace.suggestions.map(\.id)).union(workspace.reviewed)
        func fingerprint(_ entry: Entry) -> String {
            let format = entry.timed ? "yyyy-MM-dd HH:mm" : "yyyy-MM-dd"
            return [entry.kind.rawValue, entry.title.lowercased(), entry.due.map { displayDate($0, format) } ?? ""]
                .joined(separator: "|")
        }
        var keys = Set((workspace.entries + workspace.suggestions.map(\.entry)).map(fingerprint))
        return suggestions.compactMap { proposal in
            guard existing.insert(proposal.id).inserted else { return nil }
            if let target = proposal.targetEntryID {
                guard workspace.entries.contains(where: { $0.id == target && $0.completed == nil }) else { return nil }
            } else {
                guard keys.insert(fingerprint(proposal.entry)).inserted else { return nil }
            }
            var adjusted = proposal
            if !workspace.projects.contains(where: { $0.id == proposal.entry.project }) { adjusted.entry.project = nil }
            return adjusted
        }
    }

    private func reportSchedule(_ status: ScanStatus) {
        guard let bridge else { return }
        let receipt = bridge.appendingPathComponent("daily.status")
        // The schedule runner sees only status and counts. Evidence remains in the app.
        let content = "\(displayDate(status.date, "yyyy-MM-dd HH:mm:ss"))\n\(status.summary)\n\(status.errors.count) Hinweise\n"
        try? content.write(to: receipt, atomically: true, encoding: .utf8)
    }
}
