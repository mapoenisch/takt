import AppKit
import Combine
import EventKit
import SwiftUI

@main
struct TaktApp: App {
    @StateObject private var store = PlannerStore()
    @NSApplicationDelegateAdaptor(CaptureService.self) private var captureService

    var body: some Scene {
        Window("Takt", id: "planner") {
            PlannerView(store: store, captureService: captureService)
                .environment(\.locale, german)
                .environment(\.calendar, plannerCalendar)
                .environment(\.timeZone, berlin)
                .tint(Tone.action)
                .frame(minWidth: 840, minHeight: 610)
                .onAppear { store.checkSchedule() }
        }
        .defaultSize(width: 1240, height: 798)
        .windowStyle(.hiddenTitleBar)
        .commands {
            PlannerCommands()
        }
    }
}

enum PlannerSheet: Identifiable {
    case capture
    case taskPlan(TaskPlanRequest)
    case entry(Entry, Suggestion?, initialPredecessors: Set<UUID> = [], occurrenceOf: (UUID, Date)? = nil)
    case readOnlyEvent(CalendarOccurrence)
    case project(Project)
    case shortcuts

    var id: String {
        switch self {
        case .capture: "capture"
        case .shortcuts: "shortcuts"
        case .taskPlan(let request): "task-plan-\(request.id)"
        case .entry(let entry, _, _, _): "entry-\(entry.id.uuidString)"
        case .readOnlyEvent(let occurrence): "event-\(occurrence.id)"
        case .project(let project): "project-\(project.id.uuidString)"
        }
    }
}

struct PlannerView: View {
    @ObservedObject var store: PlannerStore
    @ObservedObject var captureService: CaptureService
    @StateObject private var apple = AppleSources()
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var windowObserver = WindowZoomObserver()
    @StateObject private var captureShortcut = CaptureShortcut()
    @State private var destination: Destination = .today
    @State private var columns: NavigationSplitViewVisibility = .all
    @Environment(\.undoManager) private var undoManager
    @State private var settingsSection: SettingsSection = .sources
    @State private var sheet: PlannerSheet?
    @State private var recurringOccurrence: CalendarOccurrence?
    @State private var filter = ""
    @State private var showCompleted = false
    @State private var showFilters = false
    @State private var showSourceDetails = false
    @State private var blockedEntry: Entry?
    @State private var confirmBlocked = false
    @State private var requestedFile: UUID?
    @State private var pendingFiles: [URL] = []
    @State private var now = Date.now
    @FocusState private var searchFocus: Bool
    @State private var selectedDay = plannerCalendar.startOfDay(for: .now)
    @AppStorage("takt.tornDay") private var tornDay: Double = 0
    @AppStorage(TextSize.defaultsKey) private var textScale: Double = 1
    @State private var searchIndex: SearchIndex?
    @State private var searchHits: SearchIndex.Hits?
    @State private var searchRevision = 0
    @State private var tearing = false
    @State private var revealing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let ticker = Timer.publish(every: 45, on: .main, in: .common).autoconnect()

    private var calendar: Calendar { plannerCalendar }
    private var calendarLayers: [CalendarLayer] { store.current.calendarLayers + (store.isDemo ? [] : apple.layers) }
    private var calendarEntries: [Entry] { store.entries + (store.isDemo ? [] : apple.events) }
    private var today: Date { calendar.startOfDay(for: now) }
    private var open: [Entry] { store.entries.filter { $0.completed == nil } }
    private var late: [Entry] { open.filter { $0.kind == .task && isLate($0) }.sorted(by: Entry.ordered) }
    private var todayTasks: [Entry] { tasks(on: today) }
    /// Das oberste Blatt: heute, oder morgen, wenn heute schon abgerissen ist.
    private var torn: Bool { tornDay == today.timeIntervalSinceReferenceDate }
    private var sheetDay: Date { torn ? calendar.date(byAdding: .day, value: 1, to: today) ?? today : today }
    private func tasks(on day: Date) -> [Entry] {
        open.filter { $0.kind == .task && !isLate($0) &&
            (isDate($0.due, day) || isDate($0.workBlock?.start, day)) }.sorted(by: Entry.ordered)
    }
    private func appointments(on day: Date) -> [CalendarOccurrence] {
        let cal = store.current.calendarOptions.calendar
        // Das Blattdatum gilt im Planer-Kalender; für die Abfrage wird derselbe Kalendertag
        // in den eingestellten Kalender übertragen, unabhängig von dessen Zeitzone.
        let start = isDate(day, today) ? cal.startOfDay(for: now)
            : cal.startOfDay(for: CalendarEngine.moveDay(day, from: plannerCalendar, to: cal))
        let end = cal.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        return CalendarEngine.occurrences(in: DateInterval(start: start, end: end),
                                          entries: calendarEntries,
                                          layers: calendarLayers,
                                          preferences: store.current.calendarOptions)
            .filter { $0.entry.kind == .appointment }
    }
    private var search: String { filter.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var activeProposals: [Suggestion] { store.suggestions.filter { $0.isAvailable(at: now) } }
    private var inbox: [Entry] { open.filter { $0.due == nil && $0.project == nil } }
    private var currentProject: Project? {
        guard case .project(let id) = destination else { return nil }
        return store.project(id)
    }
    /// Die Auswahl der Seitenleiste; während einer Suche ist kein Ziel ausgewählt.
    private var sidebarSelection: Binding<Destination?> {
        Binding(get: { search.isEmpty ? destination : nil },
                set: { if let next = $0 { navigate(next) } })
    }

    private var actions: PlannerActions {
        PlannerActions(
            navigate: { navigate($0) },
            newTask: { if sheet == nil { sheet = .capture } },
            newAppointment: { if sheet == nil { newEntry(.appointment) } },
            newProject: { if sheet == nil { sheet = .project(Project(name: "", color: store.projects.count % 5)) } },
            focusSearch: { if sheet == nil { searchFocus = true } },
            tearOff: !torn && !tearing && !revealing && sheet == nil ? {
                navigate(.today)
                tearOff()
            } : nil,
            restoreSheet: torn && !revealing && sheet == nil ? { restoreSheet() } : nil,
            runCheck: !store.isDemo && !store.scanning && store.data.hasSources ? { store.scan() } : nil,
            showShortcuts: { if sheet == nil { sheet = .shortcuts } },
            showDemo: store.isDemo ? nil : { store.showDemo(); navigate(.today) },
            sidebarVisible: columns != .detailOnly,
            // Tastaturinitiiert (⌃⌘S): ohne Animation umschalten. Der Klick auf den Knopf animiert selbst.
            toggleSidebar: { columns = columns == .detailOnly ? .all : .detailOnly }
        )
    }

    var body: some View {
        // Liest die Darstellungsgröße, damit eine Änderung diesen Baum neu aufbaut.
        // Die Schriftstufen selbst lesen den gespeicherten Wert in `TextSize.factor`.
        let _ = textScale
        NavigationSplitView(columnVisibility: $columns) {
            sidebar
                .frame(minWidth: 206, idealWidth: 220)
                .navigationSplitViewColumnWidth(min: 206, ideal: 220, max: 300)
                .toolbar(removing: .sidebarToggle)
        } detail: {
            VStack(spacing: 0) {
                toolbar
                workspaceBody
            }
            .background(Tone.backing)
        }
        .navigationSplitViewStyle(.balanced)
        // Keine Identitätsänderung bei anderer Schriftgröße: Sheets und Editor-Entwürfe
        // (z. B. GoalForm) hängen an diesem Teilbaum und dürfen nicht zurückgesetzt werden.
        // Die Größe fließt über TextSize.factor in den nächsten Aufbau ein.
        .font(.system(size: TextSize.body))
        .foregroundStyle(Tone.ink)
        .background(Tone.backing)
        .background { WindowAccessor { windowObserver.attach(to: $0) } }
        .focusedSceneValue(\.plannerActions, actions)
        .onAppear { store.undoManager = undoManager }
        .onChange(of: undoManager) { _, manager in store.undoManager = manager }
        .onAppear { captureShortcut.register() }
        .onAppear { refreshAppleSources() }
        .onChange(of: selectedDay) { _, _ in refreshAppleSources() }
        .onChange(of: store.isDemo) { _, _ in refreshAppleSources(force: true) }
        .onChange(of: store.current) { _, _ in
            searchIndex = nil
            searchHits = nil
            searchRevision += 1
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                refreshAppleSources(force: true)
                store.refreshNotifications(force: true)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in
            refreshAppleSources(force: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: CaptureShortcut.requested)) { _ in
            windowObserver.activate()
            if sheet == nil { sheet = .capture }
        }
        .onReceive(ticker) { now = $0 }
        .onReceive(captureService.$text) { text in
            if text != nil { navigate(.files) }
        }
        .onOpenURL { url in
            guard url.isFileURL, !pendingFiles.contains(url) else { return }
            pendingFiles.append(url)
            navigate(.files)
        }
        .confirmationDialog("Dateien analysieren?", isPresented: Binding(
            get: { !pendingFiles.isEmpty && !store.importing },
            set: { if !$0 && !store.importing { pendingFiles = [] } }
        ), titleVisibility: .visible) {
            Button("Dateien analysieren") {
                let urls = pendingFiles
                pendingFiles = []
                store.importFiles(urls)
            }
            Button("Abbrechen", role: .cancel) { pendingFiles = [] }
        } message: {
            Text(pendingFiles.map(\.lastPathComponent).joined(separator: "\n"))
        }
        .sheet(item: $sheet) { item in
            switch item {
            case .capture:
                QuickCaptureView(projects: store.projects, project: currentProject?.id, save: { entry in
                    guard store.save(entry) else { return false }
                    if let project = entry.project { navigate(.project(project)) }
                    else if isDate(entry.due, today) { navigate(.today) }
                    else { navigate(entry.due == nil ? .inbox : .upcoming) }
                    return true
                }, openDetails: { sheet = .entry($0, nil) })
            case .taskPlan(let request):
                TaskPlanView(request: request, entries: calendarEntries, layers: calendarLayers,
                             preferences: store.current.calendarOptions) { start, duration in
                    store.scheduleTask(request.task.id, at: start, durationMinutes: duration)
                }
            case .entry(let entry, let proposal, let initialPredecessors, let occurrenceOf):
                EntryEditor(entry: proposal.map(store.entryForProposalReview) ?? entry,
                            proposal: proposal, projects: store.projects,
                            allEntries: store.entries, goals: store.current.planGoals, links: store.current.links,
                            layers: store.current.calendarLayers, calendarPreferences: store.current.calendarOptions,
                            initialPredecessors: initialPredecessors,
                            existing: proposal == nil && occurrenceOf == nil && store.entries.contains { $0.id == entry.id }) { saved, followUps, relations in
                    if let proposal {
                        return store.resolve(proposal, accepting: saved, followUps: followUps, relations: relations)
                    } else {
                        return store.save(saved, followUps: followUps, relations: relations, occurrenceOf: occurrenceOf)
                    }
                } delete: {
                    store.remove(entry)
                }
            case .readOnlyEvent(let occurrence):
                ReadOnlyEvent(occurrence: occurrence,
                              layer: calendarLayers.first { $0.id == CalendarEngine.layerID(for: occurrence.entry) },
                              preferences: store.current.calendarOptions)
            case .project(let project):
                ProjectEditor(project: project, existing: store.project(project.id) != nil) { saved in
                    store.saveProject(saved)
                    navigate(.project(saved.id))
                } delete: {
                    store.removeProject(project)
                    navigate(.today)
                }
            case .shortcuts:
                ShortcutOverview()
            }
        }
        .alert("Plan konnte nicht aktualisiert werden", isPresented: Binding(
            get: { store.storageError != nil }, set: { if !$0 { store.storageError = nil } }
        )) {
            Button("Verstanden") { store.storageError = nil }
        } message: { Text(store.storageError ?? "") }
        .confirmationDialog("Aufgabe noch blockiert", isPresented: $confirmBlocked, titleVisibility: .visible) {
            if let entry = blockedEntry {
                Button("Eintrag öffnen") { sheet = .entry(entry, nil) }
                Button("Trotzdem abschließen") { store.complete(entry, overrideRequirements: true) }
            }
            Button("Offen lassen", role: .cancel) {}
        } message: {
            Text(blockedEntry.map { store.completionBlockers($0).joined(separator: "\n") } ?? "")
        }
        .confirmationDialog("Terminserie bearbeiten", isPresented: Binding(
            get: { recurringOccurrence != nil }, set: { if !$0 { recurringOccurrence = nil } }
        ), titleVisibility: .visible, presenting: recurringOccurrence) { occurrence in
            Button("Nur diesen Termin bearbeiten") { openSingleOccurrence(occurrence) }
            Button("Gesamte Serie bearbeiten") { sheet = .entry(occurrence.entry, nil) }
            Button("Abbrechen", role: .cancel) {}
        } message: { occurrence in
            Text("Möchtest du nur diesen Termin von „\(occurrence.entry.title)“ oder die gesamte Serie ändern?")
        }
    }

    @ViewBuilder private var workspaceBody: some View {
        if search.isEmpty && destination == .calendar {
            onSheet { CalendarWorkspaceView(
                entries: calendarEntries,
                layers: calendarLayers,
                preferences: store.current.calendarOptions,
                selection: $selectedDay,
                changePreferences: { updated in store.changeCalendar { $0 = updated } },
                setLayerVisible: { id, visible in
                    if apple.layers.contains(where: { $0.id == id }) { apple.setLayerVisible(id, visible: visible) }
                    else { store.setLayerVisible(id, visible) }
                },
                create: { date, timed in newCalendarEntry(on: date, timed: timed) },
                edit: { entry in sheet = .entry(entry, nil) },
                openSettings: { navigate(.sources, settings: .general) },
                openCalendars: { navigate(.sources, settings: .calendars) },
                editOccurrence: { occurrence in openCalendarOccurrence(occurrence) },
                tasksToPlan: open.filter { $0.kind == .task && $0.workBlock == nil }.sorted(by: Entry.ordered),
                planTask: { id, date in planTask(id, at: date) }
            ) }
        } else if search.isEmpty && destination == .goals {
            onSheet { VStack(alignment: .leading, spacing: 14) {
                header()
                GoalCanvasView(
                    store: store,
                    openEntry: { entry in sheet = .entry(entry, nil) },
                    createTask: { goalID, predecessorID in
                        newCanvasTask(goalID: goalID, predecessorID: predecessorID)
                    }
                )
            }
            .padding(.horizontal, 28)
            .padding(.top, 22)
            .padding(.bottom, 22)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading) }
        } else if search.isEmpty && destination == .sources {
            onSheet { SettingsWorkspace(store: store, apple: apple, section: $settingsSection) }
        } else {
            GeometryReader { proxy in
                let isToday = destination == .today && search.isEmpty
                let split = isToday && proxy.size.width >= 860 * max(1, TextSize.factor)
                HStack(alignment: .top, spacing: 0) {
                    onSheet(trailing: split ? 6 : 18) {
                        ScrollViewReader { reader in
                            ScrollView {
                                let compact = isToday && (!split || proxy.size.height < 700)
                                VStack(alignment: .leading, spacing: compact ? 12 : 24) {
                                    header(compact: compact)
                                    if isToday && !split {
                                        compactProposalHint
                                        if !tasks(on: sheetDay).isEmpty {
                                            Button {
                                                reader.scrollTo("day-tasks", anchor: .top)
                                            } label: {
                                                Label("Zu den Aufgaben", systemImage: "arrow.down")
                                                    .font(.system(size: TextSize.caption, weight: .semibold))
                                                    .foregroundStyle(Tone.blue)
                                            }
                                            .buttonStyle(RowStyle())
                                        }
                                    }
                                    mainContent
                                    if isToday && !split { dayPanel(inline: true) }
                                    if isToday { tearFoot }
                                }
                                .frame(maxWidth: 880, alignment: .leading)
                                .padding(.horizontal, proxy.size.width >= 730 ? 38 : 26)
                                .padding(.top, isToday ? 14 : 26)
                                .padding(.bottom, 32)
                                .frame(maxWidth: .infinity, alignment: .topLeading)
                            }
                        }
                    }
                    // Das Blatt wächst nur so weit wie sein Inhalt; breite Fenster zeigen mehr Rückwand statt leerem Papier.
                    .frame(maxWidth: 980)
                    // Beim Abreißen kippt das Blatt an der linken oberen Ecke weg und fällt um gut ein Drittel seiner Höhe.
                    .rotationEffect(.degrees(isToday && tearing && !reduceMotion ? 12 : 0), anchor: .topLeading)
                    .offset(y: isToday && tearing && !reduceMotion ? proxy.size.height * 0.35 : 0)
                    .opacity(isToday && (tearing || revealing) ? 0 : 1)
                    if split {
                        ScrollView { dayPanel(inline: false) }
                            .scrollIndicators(.never)
                            .frame(width: 282)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
    }

    /// Legt eine Ansicht als Kalenderblatt auf die Rückwand.
    private func onSheet<Content: View>(trailing: CGFloat = 18, @ViewBuilder _ content: () -> Content) -> some View {
        PaperSheet { content() }
            .padding(.leading, 4)
            .padding(.trailing, trailing)
            .padding(.top, 4)
            .padding(.bottom, 24)
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                Mark(light: true)
                Text("Takt").font(.system(size: TextSize.title, weight: .bold)).tracking(-0.4)
                    .foregroundStyle(Tone.onBacking)
                Spacer(minLength: 0)
            }
            .padding(.top, 52)
            .padding(.horizontal, 22)
            .padding(.bottom, 14)
            .background {
                Color.clear.contentShape(Rectangle()).onTapGesture(count: 2) {
                    windowObserver.zoom()
                }
            }
            .background(Tone.backing)
            List(selection: sidebarSelection) {
                Section {
                    ForEach(PlannerShortcuts.destinations.map(\.0), id: \.self) { sidebarRow($0) }
                }
                Section(isExpanded: $showFilters) {
                    ForEach(PlannerFilter.allCases) { sidebarRow(.filtered($0)) }
                } header: {
                    sidebarHeader("Filter")
                }
                Section {
                    ForEach(store.projects) { project in
                        sidebarRow(.project(project.id), project: project)
                            .contextMenu {
                                Button("Projekt bearbeiten …") { sheet = .project(project) }
                            }
                    }
                } header: {
                    HStack {
                        sidebarHeader("Projekte")
                        Spacer()
                        Button { sheet = .project(Project(name: "", color: store.projects.count % 5)) } label: {
                            Image(systemName: "plus").foregroundStyle(Tone.onBacking).frame(width: 24, height: 24)
                        }
                        .buttonStyle(RowStyle(onBacking: true))
                        .help("Projekt erstellen").accessibilityLabel("Projekt erstellen")
                    }
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .tint(Tone.backingDeep)
            sidebarFooter
        }
        .background(Tone.backing)
    }

    /// Der feste Fuß der Seitenleiste. Er liegt unter der Liste statt über ihr,
    /// damit bei knapper Fensterhöhe keine Projektzeile verdeckt wird.
    private var sidebarFooter: some View {
        VStack(alignment: .leading, spacing: 0) {
            let active = destination == .sources && search.isEmpty
            Button { navigate(.sources) } label: {
                HStack(spacing: 9) {
                    Image(systemName: Destination.sources.symbol).font(.system(size: TextSize.body, weight: .medium)).frame(width: 19)
                    Text(Destination.sources.title).fontWeight(active ? .bold : .medium).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 3)
                }
                .frame(minHeight: 34)
                .padding(.horizontal, 9)
                .foregroundStyle(Tone.onBacking)
            }
            .buttonStyle(RowStyle(selected: active, onBacking: true))
            .accessibilityAddTraits(active ? .isSelected : [])
            .help("Quellen & Check · ⌘,")
            Rectangle().fill(Tone.backingLine).frame(height: 1).padding(.vertical, 10).padding(.horizontal, 8)
            HStack(spacing: 7) {
                Circle().fill(store.data.hasSources ? Tone.onBacking : .clear)
                    .overlay { Circle().strokeBorder(Tone.onBackingMuted, lineWidth: 1) }
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
                let status = store.scanning ? "Codex prüft Quellen …" : store.data.hasSources ? "Quellen verbunden" : "Lokaler Arbeitsbereich"
                Text(TextSize.factor >= 1.6 && !store.data.hasSources && !store.scanning ? "Lokal" : status)
                    .font(.system(size: TextSize.caption))
                    .fixedSize(horizontal: false, vertical: true)
                    .help(status)
                    .accessibilityLabel(status)
            }
            .foregroundStyle(Tone.onBackingMuted).padding(.horizontal, 10).padding(.bottom, 16)
        }
        .padding(.horizontal, 12)
        .background(Tone.backing)
    }

    private func sidebarHeader(_ title: String) -> some View {
        Text(title).font(.system(size: TextSize.small, weight: .semibold)).foregroundStyle(Tone.onBackingMuted)
    }

    private func sidebarCount(_ item: Destination) -> Int {
        switch item {
        case .today: todayTasks.count + late.count
        case .inbox: inbox.count
        case .proposals: store.current.suggestions.lazy.filter { $0.isAvailable(at: now) }.count
        default: 0
        }
    }

    private func sidebarRow(_ item: Destination, project: Project? = nil) -> some View {
        let active = destination == item && search.isEmpty
        let count = sidebarCount(item)
        let key = PlannerShortcuts.destinations.first { $0.0 == item }.map { " · ⌘\($0.1.character)" } ?? ""
        return HStack(spacing: 9) {
            if let project {
                Image(systemName: project.icon).font(.system(size: TextSize.caption, weight: .semibold))
                    .foregroundStyle(Tone.project(project.color))
                    .frame(width: 19, height: 19)
                    .background(Tone.canvas, in: RoundedRectangle(cornerRadius: Radius.small))
                    .accessibilityHidden(true)
            } else {
                Image(systemName: item.symbol).font(.system(size: TextSize.body, weight: .medium)).frame(width: 19)
                    .accessibilityHidden(true)
            }
            Text(project?.name ?? item.title).fontWeight(active ? .bold : .medium).lineLimit(2)
            Spacer(minLength: 3)
            if count > 0 {
                Text(count, format: .number).font(.system(size: TextSize.caption, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(active ? Tone.onBacking : Tone.onBackingMuted)
                    .accessibilityHidden(true)
            }
        }
        .frame(minHeight: 26)
        .foregroundStyle(Tone.onBacking)
        .contentShape(Rectangle())
        .tag(item)
        .help((project?.name ?? item.title) + key)
        .accessibilityElement(children: .combine)
        .accessibilityValue(count > 0 ? "\(count) offen" : "")
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            if columns == .detailOnly {
                Button {
                    if reduceMotion { columns = .all }
                    else { withAnimation(.easeOut(duration: 0.18)) { columns = .all } }
                } label: {
                    Image(systemName: "sidebar.left").foregroundStyle(Tone.onBacking).frame(width: 28, height: 28)
                }
                .buttonStyle(RowStyle(onBacking: true))
                .help("Seitenleiste einblenden · ⌃⌘S")
                .accessibilityLabel("Seitenleiste einblenden")
                .padding(.leading, 72)
            }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Tone.muted).accessibilityHidden(true)
                TextField("Plan durchsuchen", text: $filter, prompt: Text(TextSize.factor > 1.2 ? "Suchen …" : "Plan durchsuchen …"))
                    .accessibilityLabel("Plan und Dateien durchsuchen")
                    .textFieldStyle(.plain)
                    .focused($searchFocus)
                    .onExitCommand { filter = ""; searchFocus = false }
                if !filter.isEmpty {
                    Button { filter = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Tone.muted) }
                        .buttonStyle(.plain).accessibilityLabel("Suche löschen")
                } else if TextSize.factor < 1.6 {
                    Text("⌘\u{00A0}F").fixedSize().font(.system(size: TextSize.micro, weight: .medium)).foregroundStyle(Tone.muted)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 10)
            .frame(minWidth: 105, idealWidth: 240, maxWidth: 240)
            .frame(minHeight: max(33, TextSize.scaled(26)))
            .foregroundStyle(Tone.ink)
            .background(Tone.canvas, in: RoundedRectangle(cornerRadius: Radius.control))
            .overlay { RoundedRectangle(cornerRadius: Radius.control).strokeBorder(searchFocus ? Tone.onBacking : .clear, lineWidth: 2) }
            Spacer(minLength: 4)
            if store.isDemo {
                Button {
                    store.leaveDemo()
                    navigate(.today)
                } label: {
                    HStack(spacing: 6) {
                        if TextSize.factor <= 1.15 { Text("Beispielansicht").fontWeight(.medium).fixedSize() }
                        Image(systemName: "arrow.right").font(.system(size: TextSize.micro, weight: .semibold))
                        Text("Mein Plan").fontWeight(.semibold).fixedSize()
                    }
                }
                .buttonStyle(ActionStyle(compact: true, onBacking: true))
                .help("Zum eigenen Plan wechseln")
            }
            Button { sheet = .capture } label: { Label("Aufgabe", systemImage: "plus") }
                .buttonStyle(ActionStyle(primary: true, onBacking: true))
                .help(captureShortcut.registered ? "Aufgabe erfassen · ⌘N · systemweit ⌃⇧N" : "Aufgabe erfassen · ⌘N")
            Menu {
                if !captureShortcut.registered { Text("Systemweiter Kurzbefehl ⌃⇧N nicht verfügbar") }
                Button("Termin hinzufügen …") { newEntry(.appointment) }
                Button("Projekt erstellen …") { sheet = .project(Project(name: "", color: store.projects.count % 5)) }
                Divider()
                Button("Kurzbefehle anzeigen") { sheet = .shortcuts }
            } label: {
                Image(systemName: "ellipsis").frame(width: 18)
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).tint(Tone.onBacking)
                .fixedSize().help("Weitere Einträge").accessibilityLabel("Weitere Einträge")
        }
        .padding(.leading, 4).padding(.trailing, 20).frame(minHeight: max(52, TextSize.scaled(36)))
        .padding(.top, 22)
        .background {
            Color.clear.contentShape(Rectangle()).onTapGesture(count: 2) {
                windowObserver.zoom()
            }
        }
    }

    @ViewBuilder private func header(compact: Bool = false) -> some View {
        if search.isEmpty, destination == .today { sheetHeader(compact: compact) } else { pageHeader }
    }

    /// Kopf des Tagesblatts: große Tageszahl, Wochentag, Monat und Kalenderwoche.
    private func sheetHeader(compact: Bool) -> some View {
        let day = sheetDay
        let sunday = calendar.component(.weekday, from: day) == 1
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .lastTextBaseline, spacing: compact ? 12 : 22) {
                Text(displayDate(day, "d"))
                    .font(Print.dayNumber(compact ? max(46, 72 / TextSize.factor) : 150))
                    .tracking(-2)
                    .foregroundStyle(sunday ? Tone.red : Tone.ink)
                VStack(alignment: .leading, spacing: 5) {
                    Text(displayDate(day, "EEEE")).font(.system(size: TextSize.scaled(compact ? 20 : 30), weight: .bold)).tracking(-0.6)
                        .foregroundStyle(sunday ? Tone.red : Tone.ink)
                    Text("\(displayDate(day, "MMMM yyyy")) · KW \(calendar.component(.weekOfYear, from: day))")
                        .font(.system(size: compact ? TextSize.small : TextSize.heading, weight: .medium)).foregroundStyle(Tone.muted)
                }
                .padding(.bottom, compact ? 6 : 16)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel((torn ? "Morgen, " : "Heute, ") + displayDate(day, "EEEE, d. MMMM yyyy"))
            .accessibilityAddTraits(.isHeader)
            Rectangle().fill(Tone.ink).frame(height: 2)
        }
    }

    private var pageHeader: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(search.isEmpty ? currentProject?.name ?? destination.title : "Suche")
                    .font(.system(size: TextSize.hero, weight: .semibold)).tracking(-1.7)
                    .accessibilityAddTraits(.isHeader)
                if let currentProject, search.isEmpty {
                    Button { sheet = .project(currentProject) } label: {
                        Image(systemName: "ellipsis.circle").font(.system(size: TextSize.title))
                    }.buttonStyle(.plain).foregroundStyle(Tone.muted).accessibilityLabel("Projekt bearbeiten")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var mainContent: some View {
        if !search.isEmpty {
            searchResults
        } else {
            switch destination {
            case .today: todayContent
            case .inbox:
                if inbox.isEmpty { empty("Der Eingang ist leer", message: "Aufgaben ohne Datum und Projekt erscheinen hier.", action: "Aufgabe hinzufügen") { sheet = .capture } }
                else { entryList(inbox.sorted(by: Entry.ordered)) }
            case .upcoming: upcoming
            case .filtered(let filter):
                let items = open.filter { filter.includes($0, project: store.project($0.project)?.name,
                                                         today: today, calendar: calendar) }
                if items.isEmpty { empty("Keine passenden Aufgaben", message: "Dieser Filter zeigt nur offene Aufgaben.") }
                else { entryList(items.sorted(by: Entry.ordered)) }
            case .calendar, .goals, .sources: EmptyView()
            case .proposals: proposalContent
            case .files:
                FileDesk(store: store, openProposal: { sheet = .entry($0.entry, $0) }, initialSelection: requestedFile,
                         incomingText: captureService.text, consumeIncomingText: { captureService.text = nil })
            case .completed:
                let done = store.entries.filter { $0.completed != nil }.sorted { ($0.completed ?? .distantPast) > ($1.completed ?? .distantPast) }
                if done.isEmpty { empty("Noch nichts abgehakt", message: "Erledigte Aufgaben und Termine bleiben hier auffindbar.") }
                else { entryList(done) }
            case .project(let id):
                let items = open.filter { $0.project == id }.sorted(by: Entry.ordered)
                if let project = store.project(id) { ProjectContextView(project: project) }
                if items.isEmpty { empty("Dieses Projekt ist frei", message: "Hier sammelst du Termine und Aufgaben für das Projekt.", action: "Aufgabe hinzufügen") { sheet = .capture } }
                else { entryList(items) }
            }
        }
    }

    private struct SearchRequest: Equatable {
        let query: String
        let revision: Int
    }

    @ViewBuilder private var searchResults: some View {
        let request = SearchRequest(query: search, revision: searchRevision)
        VStack(alignment: .leading, spacing: 0) {
            if let hits = searchHits {
                resultList(hits)
            } else {
                ProgressView("Suche …")
            }
        }
        .task(id: request) {
            searchHits = nil
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            let entries = store.entries
            let proposals = store.suggestions
            let files = store.current.files
            let projects = store.projects
            let cached = searchIndex
            let worker = Task.detached(priority: .userInitiated) {
                let index = cached ?? SearchIndex(entries: entries, proposals: proposals, files: files, projects: projects)
                return (index, index.results(for: request.query, entries: entries, suggestions: proposals, files: files))
            }
            let (index, hits) = await withTaskCancellationHandler {
                await worker.value
            } onCancel: { worker.cancel() }
            guard !Task.isCancelled else { return }
            searchIndex = index
            searchHits = hits
        }
    }

    private func resultList(_ hits: SearchIndex.Hits) -> some View {
        let (items, proposals, documents) = (hits.items, hits.proposals, hits.documents)
        return LazyVStack(alignment: .leading, spacing: 15) {
            if items.isEmpty && proposals.isEmpty && documents.isEmpty {
                empty("Keine Treffer", message: "Suche nach einem Titel, einem Namen, einer Frist oder einem Dateiinhaltsmerkmal.")
            }
            if !items.isEmpty {
                sectionTitle("Einträge", count: items.count)
                entryList(items)
            }
            if !proposals.isEmpty { sectionTitle("Vorschläge", count: proposals.count) }
            ForEach(proposals) { proposal in
                Button { sheet = .entry(proposal.entry, proposal) } label: {
                    Label(proposal.entry.title, systemImage: "text.magnifyingglass")
                        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(RowStyle())
            }
            if !documents.isEmpty { sectionTitle("Dateien", count: documents.count) }
            ForEach(documents) { file in
                Button {
                    requestedFile = file.id
                    navigate(.files)
                } label: {
                    Label(file.name, systemImage: "doc.text")
                        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(RowStyle())
            }
        }
    }

    private var todayContent: some View {
        let day = sheetDay
        let dayTasks = tasks(on: day)
        let dayAppointments = appointments(on: day)
        let leftover = torn ? tasks(on: today) : []
        return VStack(alignment: .leading, spacing: 25) {
            if torn {
                HStack(spacing: 10) {
                    Image(systemName: "scissors").foregroundStyle(Tone.muted).accessibilityHidden(true)
                    Text("\(displayDate(today, "EEEE")) ist abgerissen.").fontWeight(.medium)
                    Spacer(minLength: 8)
                    Button("Blatt zurückholen") { restoreSheet() }.buttonStyle(ActionStyle(compact: true))
                }
                .padding(.horizontal, 12).frame(minHeight: 44)
                .background(Tone.panel, in: RoundedRectangle(cornerRadius: Radius.small))
            }
            if !late.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    sectionTitle("Überfällig", count: late.count, color: Tone.red)
                    entryList(late)
                }
            }
            if !leftover.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    sectionTitle("Von \(displayDate(today, "EEEE")) übrig", count: leftover.count, color: Tone.ochre)
                    entryList(leftover)
                }
            }
            let portal = store.portalSuggestions.filter { $0.isAvailable(at: now) }
            if !portal.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    sectionTitle("Neue Jobcenter-Hinweise", count: portal.count, color: Tone.blue)
                    ForEach(portal.prefix(3)) { proposal in
                        Button { sheet = .entry(proposal.entry, proposal) } label: {
                            Label(proposal.entry.title, systemImage: "building.columns")
                                .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                        }.buttonStyle(RowStyle())
                    }
                    Button("Alle Vorschläge ansehen") { navigate(.proposals) }
                        .buttonStyle(ActionStyle(compact: true))
                }
            }
            let followUps = open.filter { ($0.followUp?.date ?? .distantFuture) <= now }
                .sorted { ($0.followUp?.date ?? .distantFuture) < ($1.followUp?.date ?? .distantFuture) }
            if !followUps.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    sectionTitle("Jetzt nachfassen", count: followUps.count, color: Tone.ochre)
                    entryList(followUps)
                }
            }
            VStack(alignment: .leading, spacing: 7) {
                sectionTitle("Termine", count: dayAppointments.count)
                if dayAppointments.isEmpty {
                    Text("Keine Termine an diesem Tag").foregroundStyle(Tone.muted)
                        .padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
                        .overlay(alignment: .top) { Rectangle().fill(Tone.line).frame(height: 1) }
                        .overlay(alignment: .bottom) { Rectangle().fill(Tone.line).frame(height: 1) }
                } else {
                    VStack(spacing: 0) {
                        Rectangle().fill(Tone.line).frame(height: 1)
                        ForEach(dayAppointments) { occurrence in
                            appointmentRow(occurrence)
                            Rectangle().fill(Tone.line).frame(height: 1)
                        }
                    }
                }
                addRow("Termin hinzufügen") { newEntry(.appointment, due: day) }
            }
            VStack(alignment: .leading, spacing: 7) {
                sectionTitle("Aufgaben", count: dayTasks.count).id("day-tasks")
                if dayTasks.isEmpty {
                    Text(torn ? "Für morgen ist nichts eingetragen" : "Keine Aufgaben für heute")
                        .foregroundStyle(Tone.muted)
                        .padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
                        .overlay(alignment: .top) { Rectangle().fill(Tone.line).frame(height: 1) }
                        .overlay(alignment: .bottom) { Rectangle().fill(Tone.line).frame(height: 1) }
                } else {
                    entryList(dayTasks)
                }
                addRow("Aufgabe hinzufügen") { sheet = .capture }
            }
            let done = store.entries.filter { isDate($0.completed, today) }.sorted(by: Entry.ordered)
            if !done.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Button { showCompleted.toggle() } label: {
                        HStack(spacing: 7) {
                            Image(systemName: showCompleted ? "chevron.down" : "chevron.right").font(.system(size: TextSize.micro, weight: .semibold))
                            Text("\(done.count) heute erledigt").font(.system(size: TextSize.small, weight: .medium))
                        }.foregroundStyle(Tone.muted).padding(.horizontal, 8).frame(minHeight: 32)
                    }.buttonStyle(RowStyle())
                    if showCompleted { entryList(done) }
                }
            }
            if !store.isDemo { sourceOverview }
        }
    }

    /// Fuß des Tagesblatts: die Abrisskante mit der Abreiß-Aktion.
    private var tearFoot: some View {
        HStack(spacing: 14) {
            Rectangle().fill(.clear).frame(height: 2)
                .overlay {
                    GeometryReader { proxy in
                        Path { path in
                            path.move(to: CGPoint(x: 0, y: 1))
                            path.addLine(to: CGPoint(x: proxy.size.width, y: 1))
                        }.stroke(Tone.perforation, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [0.1, 5]))
                    }
                }
                .accessibilityHidden(true)
            if !torn {
                Button { tearOff() } label: { Label("Tag abreißen", systemImage: "scissors") }
                    .buttonStyle(ActionStyle(primary: true))
                    .disabled(tearing || revealing)
                    .help("Heutiges Blatt abreißen und das Blatt für morgen zeigen · ⇧⌘D")
            }
        }
        .padding(.top, 8)
    }

    private func tearOff() {
        guard !torn, !tearing, !revealing else { return }
        let day = today.timeIntervalSinceReferenceDate
        guard !reduceMotion else {
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { tornDay = day }
            return
        }
        // Eine Feder statt einer Zeitkette: unterbrechbar und ohne feste Wartezeiten.
        withAnimation(.spring(duration: 0.35, bounce: 0)) {
            tearing = true
        } completion: {
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) {
                tornDay = day
                tearing = false
                revealing = true
            }
            // Erst im nächsten Durchlauf einblenden, damit das neue Blatt bei Deckkraft 0 beginnt.
            DispatchQueue.main.async {
                withAnimation(.easeOut(duration: 0.24)) { revealing = false }
            }
        }
    }

    private func restoreSheet() {
        if reduceMotion {
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { tornDay = 0 }
        } else {
            withAnimation(.easeOut(duration: 0.2)) { tornDay = 0 }
        }
    }

    /// Der eine Zustand des Quellenchecks, abgeleitet aus Tagescheck, Einzelquellen und laufendem Scan.
    private enum SourceHeadline {
        case noSources, running, failed, problems, paused(String), unchecked, checked(Date)

        /// Nach einem Fehler heißt die Aktion „Erneut prüfen“, sonst „Jetzt prüfen“.
        var isRetry: Bool {
            switch self {
            case .failed, .problems: true
            default: false
            }
        }
    }

    private var sourceOverview: some View {
        let daily = store.dailyCheck
        let checks = store.sourceChecks.filter { $0.state != .paused || $0.id == SourceKind.portalMail.rawValue }
        let running = store.scanning
        let checkedToday = store.lastCheckToday
        // Während eines Laufs gelten die alten Fehler nicht mehr als aktuell und werden ausgeblendet.
        var seen = Set<String>()
        let errors = running ? [] : (daily.errors + checks.flatMap(\.errors) + (store.lastSourceScan?.errors ?? []))
            .filter { seen.insert($0).inserted }
        let headline: SourceHeadline = {
            if !store.data.hasSources { return .noSources }
            if running { return .running }
            if daily.state == .failed { return .failed }
            if !errors.isEmpty { return .problems }
            if daily.state == .paused { return .paused(daily.detail ?? "Tagescheck pausiert") }
            if let checkedToday { return .checked(checkedToday) }
            return .unchecked
        }()
        let offerRun: Bool = switch headline {
        case .failed, .problems, .unchecked: true
        default: false
        }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Quellenstatus").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                switch headline {
                case .running:
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                    Text("Takt prüft gerade deine Quellen …").fontWeight(.semibold)
                case .noSources:
                    Label("Keine Quellen verbunden", systemImage: "tray").fontWeight(.semibold).foregroundStyle(Tone.ochre)
                case .failed:
                    Label("Tagescheck fehlgeschlagen", systemImage: "exclamationmark.triangle").fontWeight(.semibold).foregroundStyle(Tone.rust)
                case .problems:
                    Label("Check mit Problemen beendet", systemImage: "exclamationmark.triangle").fontWeight(.semibold).foregroundStyle(Tone.rust)
                case .paused(let reason):
                    Label(reason, systemImage: "pause.circle").fontWeight(.semibold).foregroundStyle(Tone.muted)
                case .unchecked:
                    Label("Heute noch nicht geprüft", systemImage: "clock").fontWeight(.semibold)
                case .checked(let date):
                    Label("Heute um \(displayDate(date, "HH:mm")) geprüft", systemImage: "checkmark.circle").fontWeight(.semibold).foregroundStyle(Tone.pine)
                }
            }
            .accessibilityElement(children: .combine)
            VStack(alignment: .leading, spacing: 3) {
                if let last = [daily.lastRun, store.lastSourceScan?.date].compactMap({ $0 }).max(),
                   checkedToday == nil || running {
                    Text("\(running ? "Vorheriger Lauf" : "Letzter Lauf"): \(displayDate(last, "dd.MM. 'um' HH:mm"))")
                }
                if store.data.hasSources && !running {
                    let count = activeProposals.count
                    Text(count == 0 ? "Keine offenen Vorschläge"
                         : count == 1 ? "1 Vorschlag wartet auf deine Prüfung"
                         : "\(count) Vorschläge warten auf deine Prüfung")
                }
            }
            .font(.system(size: TextSize.small)).foregroundStyle(Tone.muted)
            ForEach(errors, id: \.self) { message in
                Text(message).font(.system(size: TextSize.small)).foregroundStyle(Tone.rust)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                if offerRun {
                    Button(headline.isRetry ? "Erneut prüfen" : "Jetzt prüfen") { store.scan() }
                        .buttonStyle(ActionStyle(primary: true, compact: true))
                        .help("Quellen jetzt prüfen · ⌘R")
                }
                if store.data.hasSources {
                    Button(errors.isEmpty ? "Quellen & Check" : "Quellen & Check öffnen") { navigate(.sources) }
                        .buttonStyle(ActionStyle(compact: true))
                } else {
                    Button("Quellen einrichten") { navigate(.sources) }
                        .buttonStyle(ActionStyle(primary: true, compact: true))
                }
            }
            .padding(.top, 2)
            if store.data.hasSources {
                DisclosureGroup("Einzelne Quellen", isExpanded: $showSourceDetails) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(checks) { check in
                            sourceStatus(check, stale: check.lastRun.map { !calendar.isDate($0, inSameDayAs: now) } ?? false)
                        }
                    }
                    .padding(.top, 6)
                }
                .font(.system(size: TextSize.small))
            }
            if store.notificationStatus.isError {
                Label(store.notificationStatus.message, systemImage: "bell.slash").foregroundStyle(Tone.rust)
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Tone.panel, in: RoundedRectangle(cornerRadius: Radius.small))
    }

    private func sourceStatus(_ check: SourceCheck, stale: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("\(check.title) · \(stale && check.state == .connected ? "Heute noch ungeprüft" : check.state.title)")
                .fontWeight(.medium)
            if let date = check.lastRun {
                Text("Letzter Lauf: \(displayDate(date, "dd.MM. 'um' HH:mm"))").foregroundStyle(Tone.muted)
            }
            // Fehler sind nur aussagekräftig, solange kein neuer Lauf unterwegs ist.
            if check.state == .failed {
                ForEach(Array(check.errors.enumerated()), id: \.offset) { _, message in
                    Text(message).foregroundStyle(Tone.rust)
                }
            }
        }
        .font(.system(size: TextSize.small))
        .accessibilityElement(children: .combine)
    }

    private func entryList(_ entries: [Entry]) -> some View {
        LazyVStack(spacing: 0) {
            Rectangle().fill(Tone.line).frame(height: 1)
            ForEach(entries) { entry in
                entryRow(entry)
                Rectangle().fill(Tone.line).frame(height: 1)
            }
        }
    }

    private func entryRow(_ entry: Entry) -> some View {
        HStack(spacing: 9) {
            Button { toggleComplete(entry) } label: {
                Image(systemName: entry.completed != nil ? "checkmark.circle.fill" : entry.kind.symbol)
                    .font(.system(size: TextSize.heading, weight: .regular))
                    .foregroundStyle(entry.completed != nil ? Tone.pine : entry.priority == .high ? Tone.rust : Tone.muted)
                    .frame(width: 29, height: 37)
            }
            .buttonStyle(RowStyle())
            .accessibilityLabel(entry.completed == nil ? "Erledigen: \(entry.title)" : "Wieder öffnen: \(entry.title)")
            Button {
                sheet = .entry(entry, nil)
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    Text(entry.title).font(.system(size: TextSize.body, weight: .medium))
                        .strikethrough(entry.completed != nil).foregroundStyle(entry.completed != nil ? Tone.muted : Tone.ink)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            entryMetaPrimary(entry)
                            entryMetaSecondary(entry)
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        VStack(alignment: .leading, spacing: 3) {
                            entryMetaPrimary(entry)
                            entryMetaSecondary(entry)
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        VStack(alignment: .leading, spacing: 3) {
                            entryMetaPrimary(entry)
                            entryMetaSecondary(entry)
                        }
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.system(size: TextSize.caption))
                    .foregroundStyle(Tone.muted)
                    .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 10)
            }.buttonStyle(RowStyle())
            .contextMenu {
                if entry.kind == .task, entry.completed == nil {
                    Button("Arbeitszeit einplanen …") { _ = planTask(entry.id, at: nil) }
                }
                Button("Bearbeiten") { sheet = .entry(entry, nil) }
                Button(entry.completed == nil ? "Erledigen" : "Wieder öffnen") { toggleComplete(entry) }
            }
        }
        .padding(.vertical, 4)
        .padding(.trailing, 4)
        .frame(minHeight: 50)
    }

    /// Frist und Zustand zuerst: sie entscheiden, ob eine Aufgabe heute wichtig ist.
    @ViewBuilder private func entryMetaPrimary(_ entry: Entry) -> some View {
        if let due = entry.due {
            Text(dueLabel(entry, date: due))
                .foregroundStyle(isLate(entry) ? Tone.rust : Tone.muted)
        }
        if let followUp = entry.followUp {
            Label("\(followUp.kind.title) · \(displayDate(followUp.date, "d. MMM"))", systemImage: "clock")
        } else if let block = entry.workBlock {
            Label(displayDate(block.start, "d. MMM, HH:mm"), systemImage: "calendar.badge.clock")
        }
        if entry.priority == .high { Label("Hoch", systemImage: "flag").foregroundStyle(Tone.rust) }
        if entry.recurrence != .none {
            Image(systemName: "repeat").help(entry.recurrence.title).accessibilityLabel(entry.recurrence.title)
        }
        if entry.detail?.requirements.contains(where: { !$0.done }) == true {
            Label("Voraussetzung offen", systemImage: "checklist").foregroundStyle(Tone.rust)
        } else if entry.kind == .task && entry.completed == nil && !store.completionBlockers(entry).isEmpty {
            Label("Wartet auf Vorgänger", systemImage: "clock").foregroundStyle(Tone.ochre)
        } else if entry.detail?.pending.isEmpty == false {
            Label("Offene Rückfrage", systemImage: "questionmark.circle").foregroundStyle(Tone.blue)
        }
    }

    /// Projekt und Ziel sind Einordnung, nicht Dringlichkeit; sie weichen zuerst.
    @ViewBuilder private func entryMetaSecondary(_ entry: Entry) -> some View {
        if let project = store.project(entry.project) {
            HStack(spacing: 4) {
                Circle().fill(Tone.project(project.color)).frame(width: 5, height: 5)
                Text(project.name)
            }
        }
        if let goal = store.current.planGoals.first(where: { $0.id == entry.goalID }) {
            Label(goal.title, systemImage: "scope").foregroundStyle(Tone.pine)
        }
    }

    private var upcoming: some View {
        let items = open.filter { ($0.due ?? .distantPast) > today && !isDate($0.due, today) }.sorted(by: Entry.ordered)
        let groups = Dictionary(grouping: items) { calendar.startOfDay(for: $0.due ?? today) }
        return VStack(alignment: .leading, spacing: 24) {
            if items.isEmpty {
                empty("Noch nichts geplant", message: "Termine und Aufgaben mit einem Datum nach heute erscheinen hier.")
            }
            ForEach(groups.keys.sorted(), id: \.self) { date in
                VStack(alignment: .leading, spacing: 8) {
                    sectionTitle(displayDate(date, "EEEE, d. MMMM"))
                    entryList(groups[date] ?? [])
                }
            }
        }
    }

    private func toggleComplete(_ entry: Entry) {
        if entry.completed == nil && !store.completionBlockers(entry).isEmpty {
            blockedEntry = entry
            confirmBlocked = true
        } else {
            store.complete(entry)
        }
    }

    private func isDate(_ first: Date?, _ second: Date) -> Bool {
        first.map { calendar.isDate($0, inSameDayAs: second) } ?? false
    }

    private func isLate(_ entry: Entry) -> Bool {
        guard entry.kind == .task, entry.completed == nil, let due = entry.due else { return false }
        return due < (entry.timed ? now : today)
    }

    private func planTask(_ id: UUID, at date: Date?) -> Bool {
        guard sheet == nil, let task = open.first(where: { $0.id == id && $0.kind == .task }) else { return false }
        let start = date ?? task.workBlock?.start ?? calendar.dateInterval(of: .hour, for: now)?.end ?? now
        sheet = .taskPlan(TaskPlanRequest(task: task, start: start))
        return true
    }

    private func dueLabel(_ entry: Entry, date: Date) -> String {
        let day = isDate(date, today) ? "Heute" : displayDate(date, "d. MMM")
        return entry.timed ? "\(day), \(displayDate(date, "HH:mm"))" : day
    }

    private func navigate(_ next: Destination, settings: SettingsSection? = nil) {
        filter = ""
        if let settings {
            settingsSection = settings
        } else if next == .sources && destination != .sources {
            settingsSection = .sources
        }
        destination = next
    }

    private func newEntry(_ kind: EntryKind = .task, due: Date? = nil, inbox: Bool = false) {
        var entry = Entry(kind: kind, project: currentProject?.id)
        entry.due = due ?? ((destination == .today && !inbox) ? today : nil)
        if destination == .calendar { entry.due = due ?? selectedDay }
        if kind == .appointment {
            let cal = store.current.calendarOptions.calendar
            let day = entry.due ?? cal.startOfDay(for: now)
            let hour = max(0, min(23, store.current.calendarOptions.startHour))
            let start = cal.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day
            entry.due = start
            entry.timed = true
            entry.event = CalendarEventData(end: start.addingTimeInterval(3600), calendarID: CalendarLayer.mainID)
        }
        sheet = .entry(entry, nil)
    }

    private func newCalendarEntry(on date: Date, timed: Bool) {
        let cal = store.current.calendarOptions.calendar
        var entry = Entry(kind: .appointment, due: date, timed: timed, duration: 60)
        if timed {
            entry.event = CalendarEventData(end: date.addingTimeInterval(3600), calendarID: CalendarLayer.mainID)
        } else {
            let stored = CalendarEngine.moveDay(date, from: cal, to: plannerCalendar)
            entry.due = stored
            entry.event = CalendarEventData(
                end: plannerCalendar.date(byAdding: .day, value: 1, to: stored),
                calendarID: CalendarLayer.mainID
            )
        }
        sheet = .entry(entry, nil)
    }

    private func newCanvasTask(goalID: UUID?, predecessorID: UUID?) {
        var entry = Entry(kind: .task, project: store.current.planGoals.first(where: { $0.id == goalID })?.project)
        entry.goalID = goalID
        sheet = .entry(entry, nil, initialPredecessors: predecessorID.map { [$0] } ?? [])
    }

    private func refreshAppleSources(force: Bool = false) {
        guard !store.isDemo else { return }
        apple.refresh(around: selectedDay, force: force)
    }

    private func openCalendarOccurrence(_ occurrence: CalendarOccurrence) {
        let layerID = CalendarEngine.layerID(for: occurrence.entry)
        let layer = calendarLayers.first { $0.id == layerID }
        if layer?.kind == .holidays || layer?.kind == .external {
            sheet = .readOnlyEvent(occurrence)
            return
        }
        if occurrence.entry.kind == .appointment && occurrence.entry.recurrence != .none {
            recurringOccurrence = occurrence
            return
        }
        sheet = .entry(occurrence.entry, nil)
    }

    private func openSingleOccurrence(_ occurrence: CalendarOccurrence) {
        let cal = store.current.calendarOptions.calendar
        var single = occurrence.entry
        single.id = UUID()
        single.recurrence = .none
        var event = single.event ?? CalendarEventData()
        event.recurrenceSpec = nil
        event.repeatUntil = nil
        event.excludedDates = nil
        event.externalUID = nil
        if single.timed {
            single.due = occurrence.start
            event.end = occurrence.end
            single.duration = max(5, Int(round(occurrence.end.timeIntervalSince(occurrence.start) / 60)))
            single.event = event
            sheet = .entry(single, nil, occurrenceOf: (occurrence.entry.id, occurrence.start))
        } else {
            let storedStart = CalendarEngine.moveDay(occurrence.start, from: cal, to: plannerCalendar)
            let storedEnd = CalendarEngine.moveDay(occurrence.end, from: cal, to: plannerCalendar)
            single.due = storedStart
            event.end = storedEnd
            single.event = event
            sheet = .entry(single, nil, occurrenceOf: (occurrence.entry.id, storedStart))
        }
    }

    /// Die eine Form für „hinzufügen“ auf einem Blatt: Plus, blaue Beschriftung, Zeilenhöhe.
    private func addRow(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: "plus")
                .font(.system(size: TextSize.small, weight: .medium)).foregroundStyle(Tone.blue)
                .padding(.horizontal, 8).frame(minHeight: 32)
        }.buttonStyle(RowStyle())
    }

    private func sectionTitle(_ title: String, count: Int? = nil, color: Color = Tone.ink) -> some View {
        HStack(spacing: 7) {
            Text(title).font(.system(size: TextSize.heading, weight: .semibold)).foregroundStyle(color).accessibilityAddTraits(.isHeader)
            if let count, count > 0 {
                Text(count, format: .number).font(.system(size: TextSize.caption, weight: .medium)).monospacedDigit().foregroundStyle(Tone.muted)
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 21)
    }

    @ViewBuilder private func empty(_ title: String, message: String, action: String? = nil,
                                    perform: (() -> Void)? = nil) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: TextSize.heading, weight: .semibold))
            Text(message).foregroundStyle(Tone.muted).fixedSize(horizontal: false, vertical: true)
            if let action, let perform {
                addRow(action, action: perform).padding(.leading, -8)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tone.panel, in: RoundedRectangle(cornerRadius: Radius.small))
    }
}

extension PlannerView {
    /// Im schmalen Fenster steht der oberste Vorschlag direkt unter der Tagesübersicht,
    /// statt erst nach Terminen und Aufgaben am unteren Blattrand.
    @ViewBuilder private var compactProposalHint: some View {
        let available = activeProposals
        if let first = available.first {
            Button { sheet = .entry(first.entry, first) } label: {
                HStack(spacing: 8) {
                    Image(systemName: "text.magnifyingglass")
                        .foregroundStyle(Tone.blue)
                        .accessibilityHidden(true)
                    Text(first.entry.title)
                        .font(.system(size: TextSize.small, weight: .medium))
                        .lineLimit(2).multilineTextAlignment(.leading)
                    Spacer(minLength: 6)
                    Text("\(available.count) offen")
                        .font(.system(size: TextSize.caption))
                        .foregroundStyle(Tone.muted)
                        .monospacedDigit()
                }
                .padding(.horizontal, 10)
                .frame(minHeight: 32)
                .background(Tone.wash.opacity(0.45), in: RoundedRectangle(cornerRadius: Radius.control))
            }
            .buttonStyle(RowStyle())
            .help(first.entry.title)
            .accessibilityLabel("Vorschlag prüfen: \(first.entry.title)")
            .accessibilityHint("\(available.count) offene Vorschläge")
        }
    }

    /// Rechte Spalte: das nächste Blatt im Stapel, die Woche und der oberste Vorschlag.
    /// Breit liegt sie auf der Rückwand, schmal als Feld unten auf dem Blatt.
    private func dayPanel(inline: Bool) -> some View {
        let available = inline ? [] : activeProposals
        let next = calendar.date(byAdding: .day, value: 1, to: sheetDay) ?? sheetDay
        let fg: Color = inline ? Tone.ink : Tone.onBacking
        let sub: Color = inline ? Tone.muted : Tone.onBackingMuted
        return VStack(alignment: .leading, spacing: 22) {
            nextSheet(next)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Diese Woche").font(.system(size: TextSize.heading, weight: .semibold)).foregroundStyle(fg)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button { pickDay(today) } label: {
                        Image(systemName: "arrow.up.right").font(.system(size: TextSize.micro, weight: .semibold))
                            .foregroundStyle(fg).frame(width: 26, height: 24)
                    }.buttonStyle(RowStyle(onBacking: !inline)).help("Kalender öffnen").accessibilityLabel("Kalender öffnen")
                }
                weekStrip
            }
            if !inline {
            VStack(alignment: .leading, spacing: 10) {
                Text("Vorschläge").font(.system(size: TextSize.heading, weight: .semibold)).foregroundStyle(fg)
                    .accessibilityAddTraits(.isHeader)
                if let first = available.first {
                    Button { sheet = .entry(first.entry, first) } label: {
                        PaperSheet(stacked: available.count > 1) {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(first.entry.title).font(.system(size: TextSize.heading, weight: .semibold)).lineLimit(3)
                                    .multilineTextAlignment(.leading).foregroundStyle(Tone.ink)
                                    .fixedSize(horizontal: false, vertical: true)
                                HStack(alignment: .firstTextBaseline) {
                                    Text(first.entry.origin?.label ?? "Quelle").lineLimit(1)
                                    Text("· 1 / \(available.count)").monospacedDigit()
                                    Spacer(minLength: 6)
                                    Text("Prüfen").fontWeight(.semibold).foregroundStyle(Tone.blue)
                                }
                                .font(.system(size: TextSize.caption)).foregroundStyle(Tone.muted)
                            }
                            .padding(14)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .buttonStyle(.plain)
                    .help(first.entry.title)
            .accessibilityLabel("Vorschlag prüfen: \(first.entry.title)")
                    .accessibilityHint("1 von \(available.count)")
                    Button { navigate(.proposals) } label: {
                        HStack(spacing: 5) {
                            Text("Alle \(available.count) Vorschläge")
                            Image(systemName: "arrow.right").font(.system(size: TextSize.micro, weight: .semibold))
                        }.foregroundStyle(fg).font(.system(size: TextSize.small, weight: .semibold))
                    }.buttonStyle(.plain).padding(.top, 6)
                } else {
                    Text(store.data.hasSources ? "Keine offenen Vorschläge" : "Verbinde Mail, einen Ordner oder ein Projekt für deinen täglichen Check.")
                        .font(.system(size: TextSize.small)).foregroundStyle(sub).fixedSize(horizontal: false, vertical: true)
                    Button(store.data.hasSources ? "Check ansehen" : "Quellen einrichten") { navigate(.sources) }
                        .buttonStyle(ActionStyle(compact: true, onBacking: !inline))
                }
            }
            }
        }
        .padding(.leading, inline ? 18 : 4)
        .padding(.trailing, inline ? 18 : 20)
        .padding(.vertical, inline ? 18 : 4)
        .padding(.bottom, inline ? 0 : 24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(inline ? Tone.panel : .clear, in: RoundedRectangle(cornerRadius: inline ? 4 : 0))
    }

    /// Das nächste Blatt im Stapel, mit seiner Tageszahl.
    private func nextSheet(_ day: Date) -> some View {
        let sunday = calendar.component(.weekday, from: day) == 1
        let appointmentCount = appointments(on: day).count
        let taskCount = tasks(on: day).count
        let summary = [appointmentCount == 1 ? "1 Termin" : "\(appointmentCount) Termine",
                       taskCount == 1 ? "1 Aufgabe" : "\(taskCount) Aufgaben"].joined(separator: " · ")
        return Button { pickDay(day) } label: {
            PaperSheet {
                HStack(alignment: .lastTextBaseline, spacing: 12) {
                    Text(displayDate(day, "d")).font(Print.dayNumber(58)).tracking(-1)
                        .foregroundStyle(sunday ? Tone.red : Tone.ink)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(displayDate(day, "EEEE")).font(.system(size: TextSize.heading, weight: .bold))
                            .foregroundStyle(sunday ? Tone.red : Tone.ink)
                        Text(summary).font(.system(size: TextSize.caption)).foregroundStyle(Tone.muted)
                    }.padding(.bottom, 8)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 8)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Nächstes Blatt: \(displayDate(day, "EEEE, d. MMMM")), \(summary)")
        .accessibilityAddTraits(.isButton)
        .help("Diesen Tag im Kalender öffnen")
    }

    private var weekStrip: some View {
        let start = calendar.dateInterval(of: .weekOfYear, for: sheetDay)?.start ?? sheetDay
        return HStack(spacing: 4) {
            ForEach(0..<7, id: \.self) { offset in
                let date = calendar.date(byAdding: .day, value: offset, to: start) ?? today
                let active = isDate(date, sheetDay)
                let sunday = calendar.component(.weekday, from: date) == 1
                let hasItems = open.contains { isDate($0.due, date) }
                Button { pickDay(date) } label: {
                    VStack(spacing: 3) {
                        Text(displayDate(date, "EE").replacingOccurrences(of: ".", with: ""))
                            .font(.system(size: TextSize.micro, weight: .semibold))
                            .foregroundStyle(active ? Tone.canvas : sunday ? Tone.red : Tone.muted)
                        Text(displayDate(date, "d"))
                            .font(Print.dayNumber(22)).monospacedDigit()
                            .foregroundStyle(active ? Tone.canvas : sunday ? Tone.red : Tone.ink)
                        Rectangle().fill(hasItems ? (active ? Tone.canvas : Tone.ink) : .clear).frame(width: 10, height: 2)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 58)
                    .background(active ? Tone.ink : Tone.canvas, in: RoundedRectangle(cornerRadius: Radius.small))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(displayDate(date, "EEEE, d. MMMM"))
                .accessibilityValue(hasItems ? "Einträge vorhanden" : "Keine Einträge")
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
    }

    private func appointmentRow(_ occurrence: CalendarOccurrence) -> some View {
        let entry = occurrence.entry
        let cal = store.current.calendarOptions.calendar
        let project = store.project(entry.project)
        let layer = store.current.calendarLayers.first { $0.id == CalendarEngine.layerID(for: entry) }
        let ink = project.map { Tone.project($0.color) } ?? Tone.project(layer?.color ?? 0)
        return Button {
            openCalendarOccurrence(occurrence)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(entry.timed ? displayDate(occurrence.start, "HH:mm", timeZone: cal.timeZone) : "ganzt.")
                    .font(.system(size: TextSize.body, weight: .semibold)).monospacedDigit()
                    .fixedSize()
                    .frame(minWidth: TextSize.scaled(46), alignment: .leading)
                RoundedRectangle(cornerRadius: 1.5).fill(ink).frame(width: 8, height: 8)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.title).font(.system(size: TextSize.body, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    Text([entry.timed ? "bis \(displayDate(occurrence.end, "HH:mm", timeZone: cal.timeZone))" : "Ganztägig", project?.name ?? layer?.name]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: TextSize.caption)).foregroundStyle(Tone.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).padding(.vertical, 10)
            .multilineTextAlignment(.leading)
        }.buttonStyle(RowStyle())
        .environment(\.timeZone, cal.timeZone)
    }

    private func pickDay(_ date: Date) {
        selectedDay = date
        navigate(.calendar)
    }

    private var proposalContent: some View {
        ProposalQueue(store: store, now: now,
                      openProposal: { sheet = .entry($0.entry, $0) },
                      openImportedFile: { requestedFile = $0; navigate(.files) },
                      openSources: { navigate(.sources) })
    }
}

@MainActor
private final class WindowZoomObserver: ObservableObject {
    private weak var window: NSWindow?
    private var monitor: Any?

    func attach(to window: NSWindow?) {
        guard let window, self.window !== window else { return }
        detach()
        self.window = window
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { [weak self] event in
            MainActor.assumeIsolated {
                self?.handle(event)
            }
            return event
        }
    }

    func zoom() {
        guard let window, window.sheets.isEmpty, window.styleMask.contains(.resizable) else { return }
        window.performZoom(nil)
    }

    func activate() {
        guard let window else { return }
        NSApp.activate()
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    private func handle(_ event: NSEvent) {
        guard let window, event.window === window, event.clickCount == 2,
              window.sheets.isEmpty, window.styleMask.contains(.resizable) else { return }
        let point = event.locationInWindow
        let topDistance = window.frame.height - point.y
        // Top 32pt edge (hidden titlebar strip), excluding traffic light buttons on the left.
        guard topDistance >= 0 && topDistance < 32 && point.x >= 78 else { return }
        if let hit = window.contentView?.superview?.hitTest(point), hit is NSControl { return }
        window.performZoom(nil)
    }

    private func detach() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        window = nil
    }

    deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
    }
}

private struct WindowAccessor: NSViewRepresentable {
    var onWindow: (NSWindow?) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = AccessorView()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class AccessorView: NSView {
        var onWindow: ((NSWindow?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindow?(window)
        }
    }
}
