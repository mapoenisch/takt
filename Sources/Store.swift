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
    @Published var notificationStatus = NotificationStatus.disabled
    private var lastNotificationRefresh: Date?
    private let file: URL
    private let bridge: URL?
    private var timer: Timer?
    private var loadFailed = false
    @Published private var immediateScanStatus: ScanStatus?
    @Published private var immediateDailyStatus: DailyCheckRun?
    private var runningDaily = false

    var sourceChecks: [SourceCheck] {
        SourceKind.allCases.map { kind in
            let last = data.sourceCheckRuns?[kind.rawValue]
            let state: SourceCheckState
            if !kind.isEnabled(in: data) { state = .paused }
            else if scanning { state = .running }
            else if last == nil { state = .pending }
            else { state = last?.errors.isEmpty == true ? .connected : .failed }
            return SourceCheck(id: kind.rawValue, title: kind.title, state: state, lastRun: last?.date,
                               errors: state == .paused ? [] : last?.errors ?? [])
        }
    }

    var lastSourceScan: ScanStatus? { immediateScanStatus ?? data.lastScan }

    /// Der letzte erfolgreiche Check von heute – Tagescheck oder manueller Scan.
    /// Ein manueller Scan aktualisiert `lastScan`, aber nicht `dailyCheckRun`; ohne ihn
    /// meldete der Quellenstatus nach einem erfolgreichen Scan „Heute noch nicht geprüft“.
    var lastCheckToday: Date? {
        let calendar = plannerCalendar
        let now = Date.now
        var dates: [Date] = []
        if let run = immediateDailyStatus ?? data.dailyCheckRun, run.outcome == .completed,
           calendar.isDate(run.status.date, inSameDayAs: now) {
            dates.append(run.status.date)
        }
        if let scan = lastSourceScan, scan.errors.isEmpty, calendar.isDate(scan.date, inSameDayAs: now) {
            dates.append(scan.date)
        }
        return dates.max()
    }

    var dailyCheck: SourceCheck {
        let run = immediateDailyStatus ?? data.dailyCheckRun
        let state: SourceCheckState
        if runningDaily { state = .running }
        else if loadFailed { state = .failed }
        else if !data.settings.daily || !data.hasSources || isDemo { state = .paused }
        else if run?.outcome == .failed { state = .failed }
        else if run?.outcome == .skipped { state = .paused }
        else if run == nil { state = .pending }
        else { state = .connected }
        return SourceCheck(id: "daily", title: "Tagescheck", state: state, lastRun: run?.status.date,
                           errors: run?.status.errors ?? [], detail: run?.status.summary)
    }

    var portalSuggestions: [Suggestion] { suggestions.filter(PortalMailSignal.isPortal) }

    var current: Workspace { isDemo ? demoData : data }
    var entries: [Entry] { current.entries }
    var projects: [Project] { current.projects }
    private var suggestionOrder: (day: Date, source: [Suggestion], sorted: [Suggestion])?

    var suggestions: [Suggestion] {
        let calendar = plannerCalendar
        let today = calendar.startOfDay(for: .now)
        func rank(_ proposal: Suggestion) -> Int {
            let days = proposal.entry.due.flatMap {
                calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: $0)).day
            }
            let urgency = days.map { (0...3).contains($0) ? (4 - $0) * 4 : 0 } ?? 0
            return (proposal.priorityHint ?? 0) + (proposal.entry.detail?.focus == nil ? 0 : 13) + urgency
        }
        let proposals = current.suggestions
        if let cached = suggestionOrder, cached.day == today, cached.source == proposals {
            return cached.sorted
        }
        let ranks = proposals.map(rank)
        let sorted = proposals.indices.sorted { ranks[$0] > ranks[$1] }.map { proposals[$0] }
        suggestionOrder = (today, proposals, sorted)
        return sorted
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
        if !isDemo && !loadFailed { refreshNotifications(force: true) }
        if bridge != nil || (testHome == nil && !args.contains("--demo")) {
            timer = Timer.scheduledTimer(withTimeInterval: bridge == nil ? 60 : 6, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    self?.refreshNotifications()
                    self?.checkSchedule()
                }
            }
        }
    }

    func project(_ id: UUID?) -> Project? { projects.first { $0.id == id } }

    func showDemo() { isDemo = true }

    func leaveDemo() {
        isDemo = false
        if !FileManager.default.fileExists(atPath: file.path) { updateReal { _ in } }
        refreshNotifications(force: true)
    }

    func refreshNotifications(force: Bool = false) {
        guard !isDemo, !loadFailed else { return }
        let enabled = data.calendarOptions.remindersEnabled == true
        let now = Date.now
        guard force || (enabled && (lastNotificationRefresh.map { now.timeIntervalSince($0) >= 300 } ?? true))
        else { return }
        lastNotificationRefresh = now
        if enabled, notificationStatus == .disabled { notificationStatus = .checking }
        CalendarAlerts.update(data) { [weak self] status in
            if self?.notificationStatus != status { self?.notificationStatus = status }
        }
    }

    @discardableResult
    func update(_ body: (inout Workspace) -> Void) -> Bool {
        if isDemo {
            body(&demoData)
            return true
        }
        return updateReal(body)
    }

    /// Fenster-Undo-Manager: Bearbeitungen am Plan lassen sich mit ⌘Z zurücknehmen.
    weak var undoManager: UndoManager?

    /// Der Teil des Arbeitsbereichs, den der Nutzer selbst bearbeitet. Undo stellt nur ihn wieder her,
    /// damit Scan-Ergebnisse, Einstellungen und Prüfprotokolle unberührt bleiben.
    private struct PlanState {
        var entries: [Entry]
        var projects: [Project]
        var suggestions: [Suggestion]
        var reviewed: Set<String>
        var goals: [Goal]?
        var links: [TaskLink]?
        var positions: [UUID: CanvasPoint]?

        init(_ workspace: Workspace) {
            entries = workspace.entries
            projects = workspace.projects
            suggestions = workspace.suggestions
            reviewed = workspace.reviewed
            goals = workspace.storedGoals
            links = workspace.taskLinks
            positions = workspace.canvasPositions
        }

        func apply(to workspace: inout Workspace) {
            workspace.entries = entries
            workspace.projects = projects
            workspace.suggestions = suggestions
            workspace.reviewed = reviewed
            workspace.storedGoals = goals
            workspace.taskLinks = links
            workspace.canvasPositions = positions
        }

        /// Stellt diesen Zustand wieder her, ohne Änderungen zu verwerfen, die seit `base` dazukamen –
        /// etwa Vorschläge aus einem Scan, der nach der bearbeiteten Aktion fertig wurde.
        /// `base` ist der Stand direkt nach der Aktion, `current` der jetzige.
        func restored(from base: PlanState, preserving current: PlanState) -> PlanState {
            var result = current
            result.entries = Self.merge(current.entries, base: base.entries, target: entries)
            result.projects = Self.merge(current.projects, base: base.projects, target: projects)
            result.suggestions = Self.merge(current.suggestions, base: base.suggestions, target: suggestions)
            result.reviewed = Self.merge(current.reviewed, base: base.reviewed, target: reviewed)
            result.goals = Self.merge(current.goals, base: base.goals, target: goals)
            result.links = Self.merge(current.links, base: base.links, target: links)
            result.positions = Self.merge(current.positions, base: base.positions, target: positions)
            return result
        }

        /// Vereinigt drei Stände pro Element: Änderungen der Aktion werden umgekehrt,
        /// Elemente, die erst danach dazukamen, bleiben erhalten.
        private static func merge<Element: Identifiable & Equatable>(
            _ current: [Element], base: [Element], target: [Element]
        ) -> [Element] where Element.ID: Hashable {
            let baseByID = Dictionary(base.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let targetByID = Dictionary(target.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var result = current.filter { !(baseByID[$0.id] != nil && targetByID[$0.id] == nil) }
            result = result.map { element in
                guard let after = baseByID[element.id], let before = targetByID[element.id],
                      after != before, element == after else { return element }
                return before
            }
            var present = Set(result.map(\.id))
            for (index, element) in target.enumerated() where baseByID[element.id] == nil {
                if present.insert(element.id).inserted {
                    result.insert(element, at: min(index, result.count))
                }
            }
            return result
        }

        private static func merge(_ current: Set<String>, base: Set<String>, target: Set<String>) -> Set<String> {
            var result = current
            result.subtract(base.subtracting(target))
            result.formUnion(target.subtracting(base))
            return result
        }

        private static func merge<Element: Identifiable & Equatable>(
            _ current: [Element]?, base: [Element]?, target: [Element]?
        ) -> [Element]? where Element.ID: Hashable {
            let merged = merge(current ?? [], base: base ?? [], target: target ?? [])
            return merged.isEmpty ? nil : merged
        }

        private static func merge(
            _ current: [UUID: CanvasPoint]?, base: [UUID: CanvasPoint]?, target: [UUID: CanvasPoint]?
        ) -> [UUID: CanvasPoint]? {
            let base = base ?? [:]
            let target = target ?? [:]
            var result = current ?? [:]
            for (id, value) in base {
                if let before = target[id] {
                    if value != before, result[id] == value { result[id] = before }
                } else if result[id] == value {
                    result[id] = nil
                }
            }
            for (id, value) in target where base[id] == nil && result[id] == nil {
                result[id] = value
            }
            return result.isEmpty ? nil : result
        }
    }

    /// Wie `update`, registriert die Änderung aber als rückgängig machbare Aktion.
    @discardableResult
    func recorded(_ name: String, _ body: (inout Workspace) -> Void) -> Bool {
        let before = PlanState(current)
        let changed = update(body)
        if changed { registerUndo(name, restoring: before, from: PlanState(current)) }
        return changed
    }

    private func registerUndo(_ name: String, restoring target: PlanState, from base: PlanState) {
        guard let undoManager else { return }
        let demo = isDemo
        undoManager.registerUndo(withTarget: self) { store in
            MainActor.assumeIsolated {
                guard store.isDemo == demo else { return }
                let current = PlanState(store.current)
                let restored = target.restored(from: base, preserving: current)
                if store.update({ restored.apply(to: &$0) }) {
                    store.registerUndo(name, restoring: current, from: restored)
                }
            }
        }
        undoManager.setActionName(name)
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
            let notificationsEnabled = data.calendarOptions.remindersEnabled == true || copy.calendarOptions.remindersEnabled == true
            let calendarChanged = data.entries != copy.entries || data.calendarOptions != copy.calendarOptions
            data = copy
            if notificationsEnabled && calendarChanged { refreshNotifications(force: true) }
            return true
        } catch {
            storageError = "Takt konnte den Plan nicht speichern. Prüfe den freien Speicher und die Schreibrechte."
            return false
        }
    }

    @discardableResult
    func scheduleTask(_ id: UUID, at start: Date, durationMinutes: Int? = nil) -> Bool {
        guard let entry = entries.first(where: { $0.id == id && $0.kind == .task && $0.completed == nil }) else {
            storageError = "Die Aufgabe ist nicht mehr offen."
            return false
        }
        let minutes = max(1, durationMinutes ?? entry.suggestedWorkDuration)
        var scheduled = entry
        scheduled.workBlock = TaskWorkBlock(start: start, durationMinutes: minutes)
        return save(scheduled)
    }

    @discardableResult
    func save(_ entry: Entry, followUps: [Entry] = [], relations: (Set<UUID>, Set<UUID>)? = nil,
              occurrenceOf: (UUID, Date)? = nil) -> Bool {
        guard let newLinks = validatedLinks(for: entry, relations: relations) else { return false }
        if let occurrenceOf, !current.entries.contains(where: { $0.id == occurrenceOf.0 }) {
            storageError = "Die Terminserie ist nicht mehr im Plan."
            return false
        }
        return recorded("Eintrag speichern") { workspace in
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
        recorded("Eintrag löschen") { workspace in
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
        guard let entry = entries.first(where: { $0.id == entry.id }),
              entry.completed != nil || overrideRequirements || completionBlockers(entry).isEmpty else { return }
        recorded(entry.completed == nil ? "Erledigen" : "Wieder öffnen") { workspace in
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
                next.workBlock = nil
                next.followUp = nil
                let relativeReminders = next.taskReminders?.filter { $0.schedule.followsDeadline } ?? []
                next.taskReminders = relativeReminders.isEmpty ? nil : relativeReminders
                workspace.entries.append(next)
            }
        }
    }

    func saveProject(_ project: Project) {
        recorded("Projekt speichern") { workspace in
            let hadSources = workspace.hasSources
            if let index = workspace.projects.firstIndex(where: { $0.id == project.id }) {
                workspace.projects[index] = project
            } else {
                workspace.projects.append(project)
            }
            if !hadSources && workspace.hasSources {
                workspace.dailyCheckRun = .skipped(reason: "Ersteinrichtung · Warte auf deinen ersten manuellen Check.")
            }
        }
    }

    func removeProject(_ project: Project) {
        recorded("Projekt löschen") { workspace in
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

    func entryForProposalReview(_ proposal: Suggestion) -> Entry {
        guard let id = proposal.targetEntryID,
              var entry = current.entries.first(where: { $0.id == id && $0.completed == nil }) else {
            return proposal.entry
        }
        entry.origin = proposal.entry.origin ?? entry.origin
        if let proposed = proposal.entry.detail {
            var detail = entry.detail ?? EntryDetail()
            detail.facts = ExtractedFact.distinct(detail.facts + proposed.facts)
            let requirements = Set(detail.requirements.map { $0.title.lowercased() })
            detail.requirements += proposed.requirements.filter { !requirements.contains($0.title.lowercased()) }
            let prompts = Set(detail.pending.map(\.prompt) + detail.answers.map(\.prompt))
            detail.pending += proposed.pending.filter { !prompts.contains($0.prompt) }
            detail.focus = proposed.focus ?? detail.focus
            entry.detail = detail
        }
        return entry
    }

    @discardableResult
    func resolve(_ proposal: Suggestion, accepting entry: Entry?, followUps: [Entry] = [],
                 relations: (Set<UUID>, Set<UUID>)? = nil) -> Bool {
        guard let currentProposal = current.suggestions.first(where: { $0.id == proposal.id }) else {
            storageError = "Dieser Vorschlag ist nicht mehr offen."
            return false
        }
        var targetIndex: Int?
        let links: [TaskLink]
        if let entry {
            if let target = currentProposal.targetEntryID {
                guard entry.id == target,
                      let index = current.entries.firstIndex(where: { $0.id == target && $0.completed == nil }) else {
                    storageError = "Der Eintrag zu diesem Vorschlag ist nicht mehr offen."
                    return false
                }
                targetIndex = index
            } else if current.entries.contains(where: { $0.id == entry.id }) {
                storageError = "Dieser Eintrag ist bereits im Plan."
                return false
            }
            guard let result = validatedLinks(for: entry, relations: relations) else { return false }
            links = result
        } else { links = current.links }
        return recorded(entry == nil ? "Vorschlag verwerfen" : "Vorschlag übernehmen") { workspace in
            if let entry {
                if let index = targetIndex {
                    workspace.entries[index] = entry
                } else {
                    workspace.entries.append(entry)
                }
                workspace.taskLinks = links
                appendFollowUps(followUps, to: &workspace)
            }
            workspace.reviewed.insert(currentProposal.id)
            workspace.suggestions.removeAll { $0.id == currentProposal.id }
        }
    }

    func acceptProposalDirectly(_ id: String, now: Date = .now) -> Bool {
        guard let proposal = current.suggestions.first(where: { $0.id == id }) else {
            storageError = "Dieser Vorschlag ist nicht mehr offen."
            return false
        }
        guard proposal.isAvailable(at: now), proposal.canAcceptDirectly else {
            storageError = "Öffne den Vorschlag zur Prüfung oder hole ihn zurück in die Warteschlange."
            return false
        }
        var entry = proposal.entry
        entry.title = String(entry.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(180))
        if !entry.timed, let date = entry.due { entry.due = plannerCalendar.startOfDay(for: date) }
        return resolve(proposal, accepting: entry)
    }

    func setProposalDeferral(_ id: String, until: Date?) -> Bool {
        guard let index = current.suggestions.firstIndex(where: { $0.id == id }) else {
            storageError = "Dieser Vorschlag ist nicht mehr offen."
            return false
        }
        return recorded(until == nil ? "Vorschlag zurückholen" : "Vorschlag zurückstellen") { $0.suggestions[index].deferredUntil = until }
    }

    func restoreDiscardedProposal(_ proposal: Suggestion) -> Bool {
        guard current.reviewed.contains(proposal.id),
              !current.suggestions.contains(where: { $0.id == proposal.id }),
              proposal.targetEntryID != nil || !current.entries.contains(where: { $0.id == proposal.entry.id }) else {
            storageError = "Dieser Vorschlag kann nicht wiederhergestellt werden."
            return false
        }
        return recorded("Vorschlag wiederherstellen") { workspace in
            workspace.reviewed.remove(proposal.id)
            workspace.suggestions.append(proposal)
        }
    }

    func changeSettings(_ mutate: (inout Settings) -> Void) {
        guard !isDemo else { return }
        updateReal {
            let hadSources = $0.hasSources
            let wasDaily = $0.settings.daily
            mutate(&$0.settings)
            if !hadSources && $0.hasSources {
                // Initial setup is followed by the user-controlled preview check.
                $0.dailyCheckRun = .skipped(reason: "Ersteinrichtung · Warte auf deinen ersten manuellen Check.")
            } else if !wasDaily && $0.settings.daily && $0.dailyCheckRun?.outcome == .skipped {
                $0.dailyCheckRun = nil
            }
        }
    }

    func addFolder(kind: String) {
        guard !isDemo else { return }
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
        let now = Date.now
        let today = displayDate(now, "yyyy-MM-dd")
        let request = DailyCheckRequest.read(from: bridge, on: today)
        guard !scanning, request != nil || displayDate(now, "HHmm") >= "0830" else { return }
        let last = immediateDailyStatus ?? data.dailyCheckRun

        if loadFailed {
            guard request != nil || last?.day != today else { return }
            let status = ScanStatus(date: now, summary: "Tagescheck fehlgeschlagen", errors: ["Der lokale Plan konnte nicht gelesen werden."])
            let run = DailyCheckRun(day: today, outcome: .failed, status: status)
            immediateDailyStatus = run
            reportSchedule(run, request: request)
            return
        }
        if isDemo || !data.settings.daily || !data.hasSources {
            let reason = isDemo ? "Tagescheck in der Beispielansicht pausiert"
                : data.settings.daily ? "Tagescheck ohne verbundene Quellen übersprungen" : "Tagescheck pausiert"
            if !isDemo, last?.day == today, last?.outcome == .completed {
                reportSchedule(.skipped(at: now, reason: reason), request: request)
                return
            }
            let run = (last?.day == today && last?.status.summary == reason ? last : nil)
                ?? .skipped(at: now, reason: reason)
            if !isDemo, run != last {
                if updateReal({ $0.dailyCheckRun = run }) { immediateDailyStatus = nil }
                else { immediateDailyStatus = run }
            }
            reportSchedule(run, request: request)
            return
        }
        if let last, last.blocksRetry(on: today) {
            reportSchedule(last, request: request)
            return
        }
        // Failures can be retried from the app or by issuing another automation request.
        guard request != nil || last?.day != today else { return }
        scan(scheduled: true)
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
        guard !isDemo, !scanning, !loadFailed, data.hasSources else { return }
        let now = Date.now
        let today = displayDate(now, "yyyy-MM-dd")
        let dailyAttempt = immediateDailyStatus ?? data.dailyCheckRun
        let completesDaily = scheduled || (data.settings.daily && dailyAttempt?.day == today && dailyAttempt?.outcome != .completed)
        runningDaily = completesDaily
        scanning = true
        let settings = data.settings
        let entries = data.entries
        let projects = data.projects
        let memory = data.memoryState
        Task {
            let result = await Task.detached(priority: .utility) {
                do {
                    return try Analyzer.run(settings: settings, entries: entries, projects: projects, now: now, memory: memory)
                } catch {
                    return AnalysisResult(suggestions: [], count: 0, errors: [error.localizedDescription])
                }
            }.value
            let fresh = Self.newSuggestions(result.suggestions, in: data)
            let summary: String
            if !result.errors.isEmpty && fresh.isEmpty {
                summary = "Check mit Hinweisen beendet"
            } else if fresh.isEmpty {
                summary = "Keine neuen Vorschläge"
            } else {
                summary = fresh.count == 1 ? "1 neuer Vorschlag" : "\(fresh.count) neue Vorschläge"
            }
            let status = ScanStatus(date: .now, summary: summary, errors: result.errors)
            let run = DailyCheckRun(day: today, outcome: status.errors.isEmpty ? .completed : .failed, status: status)
            let stored = updateReal {
                $0.suggestions.append(contentsOf: fresh)
                $0.lastScan = status
                $0.sourceCheckRuns = ($0.sourceCheckRuns ?? [:]).merging(result.sourceChecks) { _, latest in latest }
                if completesDaily {
                    $0.dailyCheckRun = run
                    if run.outcome == .completed { $0.lastScheduledDay = today }
                }
            }
            let writeError = ScanStatus(date: status.date, summary: "Speichern fehlgeschlagen",
                                        errors: status.errors + ["Der lokale Plan war nicht beschreibbar."])
            immediateScanStatus = stored ? nil : writeError
            if completesDaily {
                let receipt = stored ? run : DailyCheckRun(day: today, outcome: .failed, status: writeError)
                immediateDailyStatus = stored ? nil : receipt
                reportSchedule(receipt, request: DailyCheckRequest.read(from: bridge, on: today))
            }
            runningDaily = false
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
                workspace.suggestions += Self.newSuggestions(result.suggestions, in: workspace)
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

    static func newSuggestions(_ suggestions: [Suggestion], in workspace: Workspace) -> [Suggestion] {
        guard !suggestions.isEmpty else { return [] }
        var existing = Set(workspace.suggestions.map(\.id)).union(workspace.reviewed)
        func fingerprint(_ entry: Entry) -> String {
            let format = entry.timed ? "yyyy-MM-dd HH:mm" : "yyyy-MM-dd"
            return [entry.kind.rawValue, entry.title.lowercased(), entry.due.map { displayDate($0, format) } ?? ""]
                .joined(separator: "|")
        }
        let openIDs = Set(workspace.entries.lazy.filter { $0.completed == nil }.map(\.id))
        let projectIDs = Set(workspace.projects.map(\.id))
        var keys = Set((workspace.entries + workspace.suggestions.map(\.entry)).map(fingerprint))
        return suggestions.compactMap { proposal in
            guard existing.insert(proposal.id).inserted else { return nil }
            if PortalMailSignal.isPortal(proposal) { return proposal }
            if let target = proposal.targetEntryID {
                guard openIDs.contains(target) else { return nil }
            } else {
                guard keys.insert(fingerprint(proposal.entry)).inserted else { return nil }
            }
            var adjusted = proposal
            if let project = proposal.entry.project, !projectIDs.contains(project) { adjusted.entry.project = nil }
            return adjusted
        }
    }

    private func reportSchedule(_ run: DailyCheckRun, request: DailyCheckRequest?) {
        guard let request else { return }
        do { try request.writeReceipt(for: run) }
        catch { storageError = "Takt konnte den Status des Tageschecks nicht an die Automation übermitteln." }
    }
}
