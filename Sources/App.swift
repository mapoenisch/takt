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
                .tint(Tone.blue)
                .frame(minWidth: 840, minHeight: 610)
                .onAppear { store.checkSchedule() }
        }
        .defaultSize(width: 1240, height: 798)
        .windowStyle(.hiddenTitleBar)
    }
}

enum Destination: Equatable {
    case today, inbox, upcoming, calendar, goals, proposals, files, completed, sources
    case project(UUID)
    case filtered(PlannerFilter)

    var symbol: String {
        switch self {
        case .today: "sun.max"
        case .inbox: "tray"
        case .upcoming: "calendar.badge.clock"
        case .calendar: "calendar"
        case .goals: "scope"
        case .proposals: "text.magnifyingglass"
        case .files: "tray.and.arrow.down"
        case .completed: "checkmark.circle"
        case .sources: "slider.horizontal.3"
        case .project: "folder"
        case .filtered(let filter): filter.symbol
        }
    }

    var title: String {
        switch self {
        case .today: "Heute"
        case .inbox: "Eingang"
        case .upcoming: "Demnächst"
        case .calendar: "Kalender"
        case .goals: "Ziel-Canvas"
        case .proposals: "Vorschläge"
        case .files: "Dateien"
        case .completed: "Erledigt"
        case .sources: "Quellen & Check"
        case .project: "Projekt"
        case .filtered(let filter): filter.title
        }
    }
}

enum PlannerSheet: Identifiable {
    case capture
    case taskPlan(TaskPlanRequest)
    case entry(Entry, Suggestion?, initialPredecessors: Set<UUID> = [], occurrenceOf: (UUID, Date)? = nil)
    case readOnlyEvent(CalendarOccurrence)
    case project(Project)

    var id: String {
        switch self {
        case .capture: "capture"
        case .taskPlan(let request): "task-plan-\(request.id)"
        case .entry(let entry, _, _, _): "entry-\(entry.id.uuidString)"
        case .readOnlyEvent(let occurrence): "event-\(occurrence.id)"
        case .project(let project): "project-\(project.id.uuidString)"
        }
    }
}

struct PlannerView: View {
    private enum MainView: Hashable {
        case tasks, calendar
    }

    @ObservedObject var store: PlannerStore
    @ObservedObject var captureService: CaptureService
    @StateObject private var apple = AppleSources()
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var windowObserver = WindowZoomObserver()
    @StateObject private var captureShortcut = CaptureShortcut()
    @State private var destination: Destination = .today
    @State private var lastTaskDestination: Destination = .today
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
    @FocusState private var mainViewFocus: MainView?
    @State private var selectedDay = plannerCalendar.startOfDay(for: .now)
    @AppStorage("takt.tornDay") private var tornDay: Double = 0
    @State private var tearing = false
    @State private var revealing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let ticker = Timer.publish(every: 45, on: .main, in: .common).autoconnect()

    private var calendar: Calendar { plannerCalendar }
    private var calendarLayers: [CalendarLayer] { store.current.calendarLayers + (store.isDemo ? [] : apple.layers) }
    private var calendarEntries: [Entry] { store.entries + (store.isDemo ? [] : apple.events) }
    private var today: Date { calendar.startOfDay(for: now) }
    private var open: [Entry] { store.entries.filter { $0.completed == nil } }
    private var late: [Entry] { open.filter { $0.kind == .task && isLate($0) }.sorted(by: ordered) }
    private var todayTasks: [Entry] { tasks(on: today) }
    /// Das oberste Blatt: heute, oder morgen, wenn heute schon abgerissen ist.
    private var torn: Bool { tornDay == today.timeIntervalSinceReferenceDate }
    private var sheetDay: Date { torn ? calendar.date(byAdding: .day, value: 1, to: today) ?? today : today }
    private func tasks(on day: Date) -> [Entry] {
        open.filter { $0.kind == .task && !isLate($0) &&
            (isDate($0.due, day) || isDate($0.workBlock?.start, day)) }.sorted(by: ordered)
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
    private var selectedMainView: MainView? {
        guard search.isEmpty else { return nil }
        switch destination {
        case .today, .inbox, .upcoming, .project, .filtered: return .tasks
        case .calendar: return .calendar
        default: return nil
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 214)
            VStack(spacing: 0) {
                toolbar
                workspaceBody
            }
        }
        .font(.system(size: 13))
        .foregroundStyle(Tone.ink)
        .background(Tone.backing)
        .background { WindowAccessor { windowObserver.attach(to: $0) } }
        .onAppear { captureShortcut.register() }
        .onAppear { refreshAppleSources() }
        .onChange(of: selectedDay) { _, _ in refreshAppleSources() }
        .onChange(of: store.isDemo) { _, _ in refreshAppleSources(force: true) }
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
            }
        }
        .alert("Plan konnte nicht aktualisiert werden", isPresented: Binding(
            get: { store.storageError != nil }, set: { if !$0 { store.storageError = nil } }
        )) {
            Button("OK") { store.storageError = nil }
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
                tasksToPlan: open.filter { $0.kind == .task && $0.workBlock == nil }.sorted(by: ordered),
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
                let split = isToday && proxy.size.width >= 860
                HStack(alignment: .top, spacing: 0) {
                    onSheet(trailing: split ? 6 : 18) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 24) {
                                header(compact: proxy.size.width < 760)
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
                    .rotationEffect(.degrees(isToday && tearing && !reduceMotion ? 7 : 0), anchor: .topLeading)
                    .offset(y: isToday && tearing && !reduceMotion ? 140 : 0)
                    .opacity(isToday && (tearing || revealing) ? 0 : 1)
                    if split {
                        ScrollView { dayPanel(inline: false) }
                            .scrollIndicators(.never)
                            .frame(width: 282)
                    }
                }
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
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                Mark(light: true)
                Text("Takt").font(.system(size: 20, weight: .bold)).tracking(-0.4)
                    .foregroundStyle(Tone.onBacking)
                Spacer(minLength: 0)
            }
            .padding(.top, 52)
            .padding(.horizontal, 12)
            .padding(.bottom, 24)
            .background {
                Color.clear.contentShape(Rectangle()).onTapGesture(count: 2) {
                    windowObserver.zoom()
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    nav(.today, count: todayTasks.count + late.count)
                    nav(.inbox, count: inbox.count)
                    nav(.upcoming)
                    nav(.goals)
                    nav(.proposals, count: activeProposals.count)
                    nav(.files)
                    nav(.completed)
                    Button { withAnimation(.easeOut(duration: 0.18)) { showFilters.toggle() } } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                                .rotationEffect(.degrees(showFilters ? 90 : 0))
                                .frame(width: 19)
                            Text("Filter").fontWeight(.medium)
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(Tone.onBacking)
                        .padding(.horizontal, 9).frame(height: 30)
                    }
                    .buttonStyle(RowStyle(onBacking: true))
                    .padding(.top, 6)
                    .accessibilityValue(showFilters ? "Ausgeklappt" : "Eingeklappt")
                    if showFilters {
                        ForEach(PlannerFilter.allCases) { nav(.filtered($0)).padding(.leading, 12) }
                    }
                    Rectangle().fill(Tone.backingLine).frame(height: 1).padding(.vertical, 16).padding(.horizontal, 8)
                    HStack {
                        Text("Projekte").font(.system(size: 12, weight: .semibold)).foregroundStyle(Tone.onBackingMuted)
                        Spacer()
                        Button { sheet = .project(Project(name: "", color: store.projects.count % 5)) } label: {
                            Image(systemName: "plus").foregroundStyle(Tone.onBacking).frame(width: 24, height: 24)
                        }.buttonStyle(RowStyle(onBacking: true)).help("Projekt erstellen").accessibilityLabel("Projekt erstellen")
                    }
                    .padding(.leading, 10)
                    ForEach(store.projects) { project in
                        nav(.project(project.id), project: project)
                    }
                }.padding(.bottom, 12)
            }
            nav(.sources)
            Rectangle().fill(Tone.backingLine).frame(height: 1).padding(.vertical, 10).padding(.horizontal, 8)
            HStack(spacing: 7) {
                Circle().fill(store.data.hasSources ? Tone.onBacking : .clear)
                    .overlay { Circle().strokeBorder(Tone.onBackingMuted, lineWidth: 1) }
                    .frame(width: 7, height: 7)
                Text(store.scanning ? "Codex prüft Quellen" : store.data.hasSources ? "Quellen verbunden" : "Lokaler Arbeitsbereich")
                    .font(.system(size: 11)).lineLimit(1)
            }.foregroundStyle(Tone.onBackingMuted).padding(.horizontal, 10).padding(.bottom, 16)
        }
        .padding(.horizontal, 12)
        .background(Tone.backing)
    }

    private func nav(_ item: Destination, count: Int? = nil, project: Project? = nil) -> some View {
        let active = destination == item && search.isEmpty
        return Button {
            navigate(item)
        } label: {
            HStack(spacing: 9) {
                if let project {
                    Image(systemName: project.icon).font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Tone.project(project.color))
                        .frame(width: 19, height: 19)
                        .background(Tone.canvas, in: RoundedRectangle(cornerRadius: 3))
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: item.symbol).font(.system(size: 14, weight: .medium)).frame(width: 19)
                }
                Text(project?.name ?? item.title).fontWeight(active ? .bold : .medium).lineLimit(1)
                Spacer(minLength: 3)
                if let count, count > 0 {
                    Text(count, format: .number).font(.system(size: 11, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(active ? Tone.onBacking : Tone.onBackingMuted)
                }
            }
            .frame(height: 34)
            .padding(.horizontal, 9)
            .foregroundStyle(Tone.onBacking)
        }
        .buttonStyle(RowStyle(selected: active, onBacking: true))
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Tone.muted)
                TextField("Plan durchsuchen", text: $filter)
                    .accessibilityLabel("Plan und Dateien durchsuchen")
                    .textFieldStyle(.plain)
                    .focused($searchFocus)
                if filter.isEmpty {
                    Text("⌘ F").font(.system(size: 10, weight: .medium)).foregroundStyle(Tone.muted)
                } else {
                    Button { filter = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Tone.muted) }
                        .buttonStyle(.plain).accessibilityLabel("Suche löschen")
                }
            }
            .padding(.horizontal, 10)
            .frame(minWidth: 105, idealWidth: 222, maxWidth: 222)
            .frame(height: 33)
            .foregroundStyle(Tone.ink)
            .background(Tone.canvas, in: RoundedRectangle(cornerRadius: 5))
            .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(searchFocus ? Tone.onBacking : .clear, lineWidth: 2) }
            mainViewSwitcher
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 4)
            if store.isDemo {
                Button {
                    store.leaveDemo()
                    navigate(.today)
                } label: {
                    HStack(spacing: 6) {
                        Text("Beispielansicht").fontWeight(.medium)
                        Image(systemName: "arrow.right").font(.system(size: 10, weight: .semibold))
                        Text("Mein Plan").fontWeight(.semibold)
                    }.foregroundStyle(Tone.onBacking)
                }.buttonStyle(.plain).help("Zum eigenen Plan wechseln")
            }
            Button { sheet = .capture } label: { Label("Aufgabe", systemImage: "plus") }
                .buttonStyle(ActionStyle(primary: true, onBacking: true))
                .keyboardShortcut("n")
                .help(captureShortcut.registered ? "Aufgabe erfassen · ⌘N · systemweit ⌃⇧N" : "Aufgabe erfassen · ⌘N")
            Menu {
                if !captureShortcut.registered { Text("Systemweiter Kurzbefehl ⌃⇧N nicht verfügbar") }
                Button("Termin hinzufügen") { newEntry(.appointment) }.keyboardShortcut("n", modifiers: [.command, .shift])
                Button("Projekt erstellen") { sheet = .project(Project(name: "", color: store.projects.count % 5)) }
            } label: {
                Image(systemName: "ellipsis").frame(width: 18)
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).tint(Tone.onBacking)
                .fixedSize().help("Weitere Einträge").accessibilityLabel("Weitere Einträge")
            Button("Suche fokussieren") { searchFocus = true }.keyboardShortcut("f").hidden()
                .frame(width: 0, height: 0).accessibilityHidden(true)
        }
        .padding(.leading, 4).padding(.trailing, 20).frame(height: 52)
        .padding(.top, 22)
        .background {
            Color.clear.contentShape(Rectangle()).onTapGesture(count: 2) {
                windowObserver.zoom()
            }
        }
    }

    private var mainViewSwitcher: some View {
        HStack(spacing: 2) {
            switcherButton("Aufgaben", symbol: "checklist", view: .tasks) {
                navigate(lastTaskDestination)
            }
            switcherButton("Kalender", symbol: "calendar", view: .calendar) {
                navigate(.calendar)
            }
        }
        .padding(3)
        .background(Tone.backingDeep, in: RoundedRectangle(cornerRadius: 6))
        .help("Zwischen Aufgabenansicht und Kalenderansicht wechseln")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Ansichtsumschalter")
        .onChange(of: selectedMainView) { _, selection in
            if mainViewFocus != nil { mainViewFocus = selection }
        }
    }

    private func switcherButton(_ title: String, symbol: String, view: MainView, action: @escaping () -> Void) -> some View {
        let active = selectedMainView == view
        return Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 12, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? Tone.ink : Tone.onBacking)
                .padding(.horizontal, 10)
                .frame(height: 27)
                .background(active ? Tone.canvas : .clear, in: RoundedRectangle(cornerRadius: 4))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($mainViewFocus, equals: view)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    @ViewBuilder private func header(compact: Bool = false) -> some View {
        if search.isEmpty, destination == .today { sheetHeader(compact: compact) } else { pageHeader }
    }

    /// Kopf des Tagesblatts: große Tageszahl, Wochentag, Monat und Kalenderwoche.
    private func sheetHeader(compact: Bool) -> some View {
        let day = sheetDay
        let sunday = calendar.component(.weekday, from: day) == 1
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .lastTextBaseline, spacing: compact ? 14 : 22) {
                Text(displayDate(day, "d"))
                    .font(Print.dayNumber(compact ? 104 : 150))
                    .tracking(-2)
                    .foregroundStyle(sunday ? Tone.red : Tone.ink)
                VStack(alignment: .leading, spacing: 5) {
                    Text(displayDate(day, "EEEE")).font(.system(size: compact ? 24 : 30, weight: .bold)).tracking(-0.6)
                        .foregroundStyle(sunday ? Tone.red : Tone.ink)
                    Text("\(displayDate(day, "MMMM yyyy")) · KW \(calendar.component(.weekOfYear, from: day))")
                        .font(.system(size: 14, weight: .medium)).foregroundStyle(Tone.muted)
                }
                .padding(.bottom, compact ? 10 : 16)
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
                    .font(.system(size: 43, weight: .semibold)).tracking(-1.7)
                    .accessibilityAddTraits(.isHeader)
                if let currentProject, search.isEmpty {
                    Button { sheet = .project(currentProject) } label: {
                        Image(systemName: "ellipsis.circle").font(.system(size: 17))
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
                else { entryList(inbox.sorted(by: ordered)) }
            case .upcoming: upcoming
            case .filtered(let filter):
                let items = open.filter { filter.includes($0, project: store.project($0.project)?.name,
                                                         today: today, calendar: calendar) }
                if items.isEmpty { empty("Keine passenden Aufgaben", message: "Dieser Filter zeigt nur offene Aufgaben.") }
                else { entryList(items.sorted(by: ordered)) }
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
                let items = open.filter { $0.project == id }.sorted(by: ordered)
                if let project = store.project(id) { ProjectContextView(project: project) }
                if items.isEmpty { empty("Dieses Projekt ist frei", message: "Hier sammelst du Termine und Aufgaben für das Projekt.", action: "Aufgabe hinzufügen") { sheet = .capture } }
                else { entryList(items) }
            }
        }
    }

    private var searchResults: some View {
        let terms = search.split(whereSeparator: \.isWhitespace).map(String.init)
        func matches(_ text: String) -> Bool { terms.allSatisfy { text.localizedStandardContains($0) } }
        func indexed(_ entry: Entry) -> String {
            [entry.title, entry.notes, entry.origin?.title ?? "", entry.origin?.evidence ?? "",
             entry.detail?.focus ?? "", store.project(entry.project)?.name ?? ""]
            .joined(separator: " ") + " " + (entry.detail?.facts ?? []).map(\.value).joined(separator: " ")
        }
        let items = store.entries.filter { matches(indexed($0)) }.sorted(by: ordered)
        let proposals = store.suggestions.filter { matches(indexed($0.entry) + " " + $0.reason) }
        let documents = store.files.filter { matches($0.name + " " + $0.facts.map(\.value).joined(separator: " ")) }
        return VStack(alignment: .leading, spacing: 15) {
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
                .background(Tone.panel, in: RoundedRectangle(cornerRadius: 4))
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
                Button { newEntry(.appointment, due: day) } label: {
                    Label("Termin hinzufügen", systemImage: "plus")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(Tone.blue)
                        .padding(.horizontal, 8).frame(height: 32)
                }.buttonStyle(RowStyle())
            }
            VStack(alignment: .leading, spacing: 7) {
                sectionTitle("Aufgaben", count: dayTasks.count)
                if dayTasks.isEmpty {
                    empty(torn ? "Für morgen ist nichts eingetragen" : "Keine Aufgaben für heute",
                          message: "Hier stehen fällige Aufgaben und geplante Arbeitszeiten.", action: "Aufgabe erfassen") { sheet = .capture }
                } else {
                    entryList(dayTasks)
                    Button { sheet = .capture } label: {
                        Label("Aufgabe hinzufügen", systemImage: "plus")
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(Tone.blue)
                            .padding(.horizontal, 8).frame(height: 32)
                    }.buttonStyle(RowStyle())
                }
            }
            let done = store.entries.filter { isDate($0.completed, today) }.sorted(by: ordered)
            if !done.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Button { showCompleted.toggle() } label: {
                        HStack(spacing: 7) {
                            Image(systemName: showCompleted ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold))
                            Text("\(done.count) heute erledigt").font(.system(size: 12, weight: .medium))
                        }.foregroundStyle(Tone.muted).padding(.horizontal, 8).frame(height: 32)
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
                    .help("Heutiges Blatt abreißen und das Blatt für morgen zeigen")
            }
        }
        .padding(.top, 8)
    }

    private func tearOff() {
        let day = today.timeIntervalSinceReferenceDate
        guard !reduceMotion else {
            withAnimation(.easeInOut(duration: 0.2)) { tornDay = day }
            return
        }
        withAnimation(.easeIn(duration: 0.34)) { tearing = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.36) {
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) {
                tornDay = day
                tearing = false
                revealing = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
                withAnimation(.easeOut(duration: 0.24)) { revealing = false }
            }
        }
    }

    private func restoreSheet() {
        withAnimation(.easeOut(duration: 0.2)) { tornDay = 0 }
    }

    private var sourceOverview: some View {
        let daily = store.dailyCheck
        let checks = store.sourceChecks.filter { $0.state != .paused || $0.id == SourceKind.portalMail.rawValue }
        let old = daily.lastRun.map { !calendar.isDate($0, inSameDayAs: now) } ?? false
        let knownErrors = Set(daily.errors + checks.flatMap(\.errors))
        let manualErrors = (store.lastSourceScan?.errors ?? []).filter { !knownErrors.contains($0) }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Quellenstatus").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Quellen & Check") { navigate(.sources) }.buttonStyle(ActionStyle(compact: true))
            }
            if !store.data.hasSources {
                Label("Keine Quellen verbunden", systemImage: "tray")
                    .foregroundStyle(Tone.ochre)
            }
            sourceStatus(daily, stale: old)
            ForEach(checks.filter { $0.state == .failed }) { check in
                sourceStatus(check, stale: false)
            }
            ForEach(Array(manualErrors.enumerated()), id: \.offset) { _, message in
                Text(message).foregroundStyle(Tone.rust)
            }
            DisclosureGroup("Einzelne Quellen", isExpanded: $showSourceDetails) {
                ForEach(checks.filter { $0.state != .failed }) { check in
                    sourceStatus(check, stale: check.lastRun.map { !calendar.isDate($0, inSameDayAs: now) } ?? false)
                }
            }
            if store.notificationStatus.isError {
                Label(store.notificationStatus.message, systemImage: "bell.slash").foregroundStyle(Tone.rust)
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Tone.panel, in: RoundedRectangle(cornerRadius: 4))
    }

    private func sourceStatus(_ check: SourceCheck, stale: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("\(check.title) · \(stale && check.state == .connected ? "Heute noch ungeprüft" : check.state.title)")
                .fontWeight(.medium)
            if let date = check.lastRun {
                Text("Letzter Lauf: \(displayDate(date, "dd.MM. 'um' HH:mm"))").foregroundStyle(Tone.muted)
            }
            if let detail = check.detail { Text(detail).foregroundStyle(Tone.muted) }
            ForEach(Array(check.errors.enumerated()), id: \.offset) { _, message in
                Text(message).foregroundStyle(Tone.rust)
            }
        }
        .font(.system(size: 12))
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
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(entry.completed != nil ? Tone.pine : entry.priority == .high ? Tone.rust : Tone.muted)
                    .frame(width: 29, height: 37)
            }
            .buttonStyle(RowStyle())
            .accessibilityLabel(entry.completed == nil ? "Erledigen: \(entry.title)" : "Wieder öffnen: \(entry.title)")
            Button {
                sheet = .entry(entry, nil)
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    Text(entry.title).font(.system(size: 13, weight: .medium))
                        .strikethrough(entry.completed != nil).foregroundStyle(entry.completed != nil ? Tone.muted : Tone.ink)
                        .multilineTextAlignment(.leading).lineLimit(2)
                    HStack(spacing: 8) {
                        if let project = store.project(entry.project) {
                            HStack(spacing: 4) {
                                Circle().fill(Tone.project(project.color)).frame(width: 5, height: 5)
                                Text(project.name)
                            }
                        }
                        if let goal = store.current.planGoals.first(where: { $0.id == entry.goalID }) {
                            Label(goal.title, systemImage: "scope").foregroundStyle(Tone.pine)
                        }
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
                        if entry.recurrence != .none { Image(systemName: "repeat").help(entry.recurrence.title).accessibilityLabel(entry.recurrence.title) }
                        if entry.detail?.requirements.contains(where: { !$0.done }) == true {
                            Label("Voraussetzung offen", systemImage: "checklist").foregroundStyle(Tone.rust)
                        } else if entry.kind == .task && entry.completed == nil && !store.completionBlockers(entry).isEmpty {
                            Label("Wartet auf Vorgänger", systemImage: "clock").foregroundStyle(Tone.ochre)
                        } else if entry.detail?.pending.isEmpty == false {
                            Label("Offene Rückfrage", systemImage: "questionmark.circle").foregroundStyle(Tone.blue)
                        }
                    }.font(.system(size: 11)).foregroundStyle(Tone.muted).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 10)
            }.buttonStyle(RowStyle())
            .contextMenu {
                if entry.kind == .task, entry.completed == nil {
                    Button("Arbeitszeit einplanen …") { _ = planTask(entry.id, at: nil) }
                }
            }
            .contextMenu {
                Button("Bearbeiten") { sheet = .entry(entry, nil) }
                Button(entry.completed == nil ? "Erledigen" : "Wieder öffnen") { toggleComplete(entry) }
            }
        }
        .padding(.vertical, 4)
        .padding(.trailing, 4)
        .frame(minHeight: 50)
    }

    private var upcoming: some View {
        let items = open.filter { ($0.due ?? .distantPast) > today && !isDate($0.due, today) }.sorted(by: ordered)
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

    private func ordered(_ lhs: Entry, _ rhs: Entry) -> Bool {
        let left = lhs.due ?? .distantFuture
        let right = rhs.due ?? .distantFuture
        if left != right { return left < right }
        if lhs.priority != rhs.priority { return lhs.priority == .high }
        return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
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
        switch next {
        case .today, .inbox, .upcoming, .project, .filtered:
            lastTaskDestination = next
        default:
            break
        }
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

    private func sectionTitle(_ title: String, count: Int? = nil, color: Color = Tone.ink) -> some View {
        HStack(spacing: 7) {
            Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(color).accessibilityAddTraits(.isHeader)
            if let count, count > 0 {
                Text(count, format: .number).font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(Tone.muted)
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 21)
    }

    @ViewBuilder private func empty(_ title: String, message: String, action: String? = nil,
                                    perform: (() -> Void)? = nil) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 14, weight: .semibold))
            Text(message).foregroundStyle(Tone.muted).fixedSize(horizontal: false, vertical: true)
            if let action, let perform {
                Button(action, action: perform).buttonStyle(ActionStyle(compact: true)).padding(.top, 4)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tone.panel, in: RoundedRectangle(cornerRadius: 4))
    }
}

extension PlannerView {
    /// Rechte Spalte: das nächste Blatt im Stapel, die Woche und der oberste Vorschlag.
    /// Breit liegt sie auf der Rückwand, schmal als Feld unten auf dem Blatt.
    private func dayPanel(inline: Bool) -> some View {
        let next = calendar.date(byAdding: .day, value: 1, to: sheetDay) ?? sheetDay
        let fg: Color = inline ? Tone.ink : Tone.onBacking
        let sub: Color = inline ? Tone.muted : Tone.onBackingMuted
        return VStack(alignment: .leading, spacing: 22) {
            nextSheet(next)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Diese Woche").font(.system(size: 14, weight: .semibold)).foregroundStyle(fg)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button { pickDay(today) } label: {
                        Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(fg).frame(width: 26, height: 24)
                    }.buttonStyle(RowStyle(onBacking: !inline)).help("Kalender öffnen").accessibilityLabel("Kalender öffnen")
                }
                weekStrip
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("Vorschläge").font(.system(size: 14, weight: .semibold)).foregroundStyle(fg)
                    .accessibilityAddTraits(.isHeader)
                if let first = activeProposals.first {
                    Button { sheet = .entry(first.entry, first) } label: {
                        PaperSheet(stacked: activeProposals.count > 1) {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(first.entry.title).font(.system(size: 14, weight: .semibold)).lineLimit(3)
                                    .multilineTextAlignment(.leading).foregroundStyle(Tone.ink)
                                    .fixedSize(horizontal: false, vertical: true)
                                HStack(alignment: .firstTextBaseline) {
                                    Text(first.entry.origin?.label ?? "Quelle").lineLimit(1)
                                    Text("· 1 / \(activeProposals.count)").monospacedDigit()
                                    Spacer(minLength: 6)
                                    Text("Prüfen").fontWeight(.semibold).foregroundStyle(Tone.blue)
                                }
                                .font(.system(size: 11)).foregroundStyle(Tone.muted)
                            }
                            .padding(14)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Vorschlag prüfen: \(first.entry.title)")
                    .accessibilityHint("1 von \(activeProposals.count)")
                    Button { navigate(.proposals) } label: {
                        HStack(spacing: 5) {
                            Text("Alle \(activeProposals.count) Vorschläge")
                            Image(systemName: "arrow.right").font(.system(size: 9, weight: .semibold))
                        }.foregroundStyle(fg).font(.system(size: 12, weight: .semibold))
                    }.buttonStyle(.plain).padding(.top, 6)
                } else {
                    Text(store.data.hasSources ? "Keine offenen Vorschläge" : "Verbinde Mail, einen Ordner oder ein Projekt für deinen täglichen Check.")
                        .font(.system(size: 12)).foregroundStyle(sub).fixedSize(horizontal: false, vertical: true)
                    Button(store.data.hasSources ? "Check ansehen" : "Quellen einrichten") { navigate(.sources) }
                        .buttonStyle(ActionStyle(compact: true, onBacking: !inline))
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
                        Text(displayDate(day, "EEEE")).font(.system(size: 15, weight: .bold))
                            .foregroundStyle(sunday ? Tone.red : Tone.ink)
                        Text(summary).font(.system(size: 11)).foregroundStyle(Tone.muted)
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
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(active ? Tone.canvas : sunday ? Tone.red : Tone.muted)
                        Text(displayDate(date, "d"))
                            .font(Print.dayNumber(22)).monospacedDigit()
                            .foregroundStyle(active ? Tone.canvas : sunday ? Tone.red : Tone.ink)
                        Rectangle().fill(hasItems ? (active ? Tone.canvas : Tone.ink) : .clear).frame(width: 10, height: 2)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 58)
                    .background(active ? Tone.ink : Tone.canvas, in: RoundedRectangle(cornerRadius: 3))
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
                    .font(.system(size: 13, weight: .semibold)).monospacedDigit()
                    .frame(width: 46, alignment: .leading)
                RoundedRectangle(cornerRadius: 1.5).fill(ink).frame(width: 8, height: 8)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.title).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                    Text([entry.timed ? "bis \(displayDate(occurrence.end, "HH:mm", timeZone: cal.timeZone))" : "Ganztägig", project?.name ?? layer?.name]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: 11)).foregroundStyle(Tone.muted).lineLimit(1)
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
