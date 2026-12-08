import AppKit
import Combine
import SwiftUI

@main
struct TaktApp: App {
    @StateObject private var store = PlannerStore()

    var body: some Scene {
        Window("Takt", id: "planner") {
            PlannerView(store: store)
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
        }
    }
}

enum PlannerSheet: Identifiable {
    case entry(Entry, Suggestion?, initialPredecessors: Set<UUID> = [], occurrenceOf: (UUID, Date)? = nil)
    case readOnlyEvent(CalendarOccurrence)
    case project(Project)

    var id: String {
        switch self {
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
    @StateObject private var windowObserver = WindowZoomObserver()
    @State private var destination: Destination = .today
    @State private var lastTaskDestination: Destination = .today
    @State private var settingsSection: SettingsSection = .sources
    @State private var sheet: PlannerSheet?
    @State private var recurringOccurrence: CalendarOccurrence?
    @State private var filter = ""
    @State private var showCompleted = false
    @State private var blockedEntry: Entry?
    @State private var confirmBlocked = false
    @State private var requestedFile: UUID?
    @State private var now = Date.now
    @FocusState private var searchFocus: Bool
    @FocusState private var mainViewFocus: MainView?
    @State private var selectedDay = plannerCalendar.startOfDay(for: .now)
    private let ticker = Timer.publish(every: 45, on: .main, in: .common).autoconnect()

    private var calendar: Calendar { plannerCalendar }
    private var today: Date { calendar.startOfDay(for: now) }
    private var open: [Entry] { store.entries.filter { $0.completed == nil } }
    private var late: [Entry] { open.filter { $0.kind == .task && ($0.due ?? .distantFuture) < today }.sorted(by: ordered) }
    private var todayTasks: [Entry] { open.filter { $0.kind == .task && isDate($0.due, today) }.sorted(by: ordered) }
    private var todayAppointments: [CalendarOccurrence] {
        let cal = store.current.calendarOptions.calendar
        let start = cal.startOfDay(for: now)
        let end = cal.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        return CalendarEngine.occurrences(in: DateInterval(start: start, end: end),
                                          entries: store.entries,
                                          layers: store.current.calendarLayers,
                                          preferences: store.current.calendarOptions)
            .filter { $0.entry.kind == .appointment }
    }
    private var search: String { filter.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var inbox: [Entry] { open.filter { $0.due == nil && $0.project == nil } }
    private var currentProject: Project? {
        guard case .project(let id) = destination else { return nil }
        return store.project(id)
    }
    private var selectedMainView: MainView? {
        guard search.isEmpty else { return nil }
        switch destination {
        case .today, .inbox, .upcoming, .project: return .tasks
        case .calendar: return .calendar
        default: return nil
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 214)
            Rectangle().fill(Tone.line).frame(width: 1)
            VStack(spacing: 0) {
                toolbar
                Rectangle().fill(Tone.line).frame(height: 1)
                workspaceBody
            }
        }
        .font(.system(size: 13))
        .foregroundStyle(Tone.ink)
        .background(Tone.canvas)
        .background { WindowAccessor { windowObserver.attach(to: $0) } }
        .onReceive(ticker) { now = $0 }
        .sheet(item: $sheet) { item in
            switch item {
            case .entry(let entry, let proposal, let initialPredecessors, let occurrenceOf):
                EntryEditor(entry: entry, proposal: proposal, projects: store.projects,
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
                              layer: store.current.calendarLayers.first { $0.id == CalendarEngine.layerID(for: occurrence.entry) },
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
            CalendarWorkspaceView(
                entries: store.entries,
                layers: store.current.calendarLayers,
                preferences: store.current.calendarOptions,
                selection: $selectedDay,
                changePreferences: { updated in store.changeCalendar { $0 = updated } },
                setLayerVisible: { id, visible in store.setLayerVisible(id, visible) },
                create: { date, timed in newCalendarEntry(on: date, timed: timed) },
                edit: { entry in sheet = .entry(entry, nil) },
                openSettings: { navigate(.sources, settings: .general) },
                openCalendars: { navigate(.sources, settings: .calendars) },
                editOccurrence: { occurrence in openCalendarOccurrence(occurrence) }
            )
        } else if search.isEmpty && destination == .goals {
            VStack(alignment: .leading, spacing: 14) {
                header
                GoalCanvasView(
                    store: store,
                    openEntry: { entry in sheet = .entry(entry, nil) },
                    createTask: { goalID, predecessorID in
                        newCanvasTask(goalID: goalID, predecessorID: predecessorID)
                    }
                )
            }
            .padding(.horizontal, 28)
            .padding(.top, 26)
            .padding(.bottom, 22)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else if search.isEmpty && destination == .sources {
            SettingsWorkspace(store: store, section: $settingsSection)
        } else {
            GeometryReader { proxy in
                let split = destination == .today && search.isEmpty && proxy.size.width >= 818
                HStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 24) {
                            header
                            mainContent
                            if destination == .today && search.isEmpty && !split { dayPanel(inline: true) }
                        }
                        .frame(maxWidth: 880, alignment: .leading)
                        .padding(.horizontal, proxy.size.width >= 730 ? 38 : 28)
                        .padding(.top, 34)
                        .padding(.bottom, 32)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                    if split {
                        Rectangle().fill(Tone.line).frame(width: 1)
                        ScrollView { dayPanel(inline: false) }
                            .frame(width: 282)
                            .background(Tone.panel)
                    }
                }
            }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                Mark(light: true)
                Text("Takt").font(.system(size: 20, weight: .semibold)).tracking(-0.5)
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
                    nav(.calendar)
                    nav(.goals)
                    nav(.proposals, count: store.suggestions.count)
                    nav(.files)
                    nav(.completed)
                    Rectangle().fill(Tone.line).frame(height: 1).padding(.vertical, 16).padding(.horizontal, 8)
                    HStack {
                        Text("Projekte").font(.system(size: 12, weight: .semibold)).foregroundStyle(Tone.muted)
                        Spacer()
                        Button { sheet = .project(Project(name: "", color: store.projects.count % 5)) } label: {
                            Image(systemName: "plus").frame(width: 24, height: 24)
                        }.buttonStyle(RowStyle()).help("Projekt erstellen").accessibilityLabel("Projekt erstellen")
                    }
                    .padding(.leading, 10)
                    ForEach(store.projects) { project in
                        nav(.project(project.id), project: project)
                    }
                }.padding(.bottom, 12)
            }
            nav(.sources)
            Rectangle().fill(Tone.line).frame(height: 1).padding(.vertical, 10).padding(.horizontal, 8)
            HStack(spacing: 7) {
                Circle().fill(store.data.hasSources ? Tone.pine : Tone.muted).frame(width: 6, height: 6)
                Text(store.scanning ? "Codex prüft Quellen" : store.data.hasSources ? "Quellen verbunden" : "Lokaler Arbeitsbereich")
                    .font(.system(size: 11)).lineLimit(1)
            }.foregroundStyle(Tone.muted).padding(.horizontal, 10).padding(.bottom, 16)
        }
        .padding(.horizontal, 12)
        .background(Tone.rail)
    }

    private func nav(_ item: Destination, count: Int? = nil, project: Project? = nil) -> some View {
        let active = destination == item && search.isEmpty
        return Button {
            navigate(item)
        } label: {
            HStack(spacing: 9) {
                if let project {
                    Image(systemName: project.icon).font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Tone.project(project.color)).frame(width: 17)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: item.symbol).font(.system(size: 14, weight: .medium)).frame(width: 17)
                }
                Text(project?.name ?? item.title).fontWeight(active ? .semibold : .medium).lineLimit(1)
                Spacer(minLength: 3)
                if let count, count > 0 {
                    Text(count, format: .number).font(.system(size: 11, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(active ? Tone.blue : Tone.muted)
                }
            }
            .frame(height: 35)
            .padding(.horizontal, 9)
            .foregroundStyle(active ? Tone.blue : Tone.ink)
        }
        .buttonStyle(RowStyle(selected: active))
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
            .frame(width: 222, height: 33)
            .background(Tone.raised, in: RoundedRectangle(cornerRadius: 7))
            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(searchFocus ? Tone.blue : Tone.line) }
            mainViewSwitcher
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
                    }.foregroundStyle(Tone.blue)
                }.buttonStyle(.plain).help("Zum eigenen Plan wechseln")
            }
            Button { newEntry() } label: { Label("Aufgabe", systemImage: "plus") }
                .buttonStyle(ActionStyle(primary: true))
                .keyboardShortcut("n")
            Menu {
                Button("Termin hinzufügen") { newEntry(.appointment) }.keyboardShortcut("n", modifiers: [.command, .shift])
                Button("Projekt erstellen") { sheet = .project(Project(name: "", color: store.projects.count % 5)) }
            } label: {
                Image(systemName: "ellipsis").frame(width: 18)
            }.menuStyle(.borderlessButton).menuIndicator(.hidden)
                .fixedSize().help("Weitere Einträge").accessibilityLabel("Weitere Einträge")
            Button("Suche fokussieren") { searchFocus = true }.keyboardShortcut("f").hidden()
                .frame(width: 0, height: 0).accessibilityHidden(true)
        }
        .padding(.horizontal, 24).frame(height: 52)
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
        .background(Tone.panel, in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Tone.line).allowsHitTesting(false) }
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
                .foregroundStyle(active ? .white : Tone.ink)
                .padding(.horizontal, 10)
                .frame(height: 27)
                .background(active ? Tone.action : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($mainViewFocus, equals: view)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var header: some View {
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
            if search.isEmpty, destination == .today {
                Text(displayDate(now, "EEEE, d. MMMM yyyy"))
                    .font(.system(size: 14, weight: .medium)).foregroundStyle(Tone.muted)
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
                if inbox.isEmpty { empty("Der Eingang ist leer", message: "Aufgaben ohne Datum und Projekt erscheinen hier.", action: "Aufgabe hinzufügen") { newEntry(.task, due: nil, inbox: true) } }
                else { entryList(inbox.sorted(by: ordered)) }
            case .upcoming: upcoming
            case .calendar, .goals, .sources: EmptyView()
            case .proposals: proposalContent
            case .files: FileDesk(store: store, openProposal: { sheet = .entry($0.entry, $0) }, initialSelection: requestedFile)
            case .completed:
                let done = store.entries.filter { $0.completed != nil }.sorted { ($0.completed ?? .distantPast) > ($1.completed ?? .distantPast) }
                if done.isEmpty { empty("Noch nichts abgehakt", message: "Erledigte Aufgaben und Termine bleiben hier auffindbar.") }
                else { entryList(done) }
            case .project(let id):
                let items = open.filter { $0.project == id }.sorted(by: ordered)
                if let project = store.project(id) { ProjectContextView(project: project) }
                if items.isEmpty { empty("Dieses Projekt ist frei", message: "Hier sammelst du Termine und Aufgaben für das Projekt.", action: "Aufgabe hinzufügen") { newEntry() } }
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
        VStack(alignment: .leading, spacing: 25) {
            if !late.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    sectionTitle("Überfällig", count: late.count, color: Tone.rust)
                    entryList(late)
                }
            }
            VStack(alignment: .leading, spacing: 7) {
                sectionTitle("Aufgaben für heute", count: todayTasks.count)
                if todayTasks.isEmpty {
                    empty("Heute ist noch Platz", message: "Fällige Aufgaben erscheinen hier.", action: "Aufgabe einplanen") { newEntry() }
                } else {
                    entryList(todayTasks)
                }
                if !todayTasks.isEmpty {
                    Button { newEntry() } label: {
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
        }
    }

    private func entryList(_ entries: [Entry]) -> some View {
        VStack(spacing: 0) {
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
                                .foregroundStyle(due < today && entry.kind == .task && entry.completed == nil ? Tone.rust : Tone.muted)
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

    private func dueLabel(_ entry: Entry, date: Date) -> String {
        let day = isDate(date, today) ? "Heute" : displayDate(date, "d. MMM")
        return entry.timed ? "\(day), \(displayDate(date, "HH:mm"))" : day
    }

    private func navigate(_ next: Destination, settings: SettingsSection? = nil) {
        filter = ""
        switch next {
        case .today, .inbox, .upcoming, .project:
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

    private func openCalendarOccurrence(_ occurrence: CalendarOccurrence) {
        let layerID = CalendarEngine.layerID(for: occurrence.entry)
        let layer = store.current.calendarLayers.first { $0.id == layerID }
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
        .background(Tone.panel, in: RoundedRectangle(cornerRadius: 9))
    }
}

extension PlannerView {
    private func dayPanel(inline: Bool) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Diese Woche").font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button { pickDay(today) } label: {
                        Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .semibold))
                            .frame(width: 26, height: 24)
                    }.buttonStyle(RowStyle()).help("Kalender öffnen").accessibilityLabel("Kalender öffnen")
                }
                weekStrip
            }
            Rectangle().fill(Tone.line).frame(height: 1)
            VStack(alignment: .leading, spacing: 12) {
                sectionTitle("Termine heute", count: todayAppointments.count)
                if todayAppointments.isEmpty {
                    Text("Keine Termine geplant").foregroundStyle(Tone.muted).font(.system(size: 12))
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(todayAppointments) { occurrence in appointmentRow(occurrence) }
                    }
                }
                Button { newEntry(.appointment, due: today) } label: {
                    Label("Termin hinzufügen", systemImage: "plus")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(Tone.blue)
                        .padding(.horizontal, 6).frame(height: 28)
                }.buttonStyle(RowStyle())
            }
            Rectangle().fill(Tone.line).frame(height: 1)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "text.magnifyingglass").foregroundStyle(Tone.blue).accessibilityHidden(true)
                    Text("Codex-Vorschläge").font(.system(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader)
                }
                if let first = store.suggestions.first {
                    Text(store.suggestions.count == 1 ? "1 Vorschlag wartet auf Prüfung" : "\(store.suggestions.count) Vorschläge warten auf Prüfung")
                        .font(.system(size: 11)).foregroundStyle(Tone.muted)
                    Button { sheet = .entry(first.entry, first) } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(first.entry.origin?.label ?? "Quelle").foregroundStyle(Tone.blue)
                                .font(.system(size: 10, weight: .semibold))
                            Text(first.entry.title).font(.system(size: 12, weight: .semibold)).lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(11)
                        .background(Tone.raised, in: RoundedRectangle(cornerRadius: 8))
                        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Tone.line).allowsHitTesting(false) }
                    }.buttonStyle(RowStyle())
                    Button { navigate(.proposals) } label: {
                        HStack(spacing: 5) {
                            Text("Alle Vorschläge ansehen")
                            Image(systemName: "arrow.right").font(.system(size: 9, weight: .semibold))
                        }.foregroundStyle(Tone.blue).font(.system(size: 11, weight: .semibold))
                    }.buttonStyle(.plain)
                } else {
                    Text(store.data.hasSources ? "Keine offenen Vorschläge" : "Verbinde Mail, einen Ordner oder ein Projekt für deinen täglichen Check.")
                        .font(.system(size: 12)).foregroundStyle(Tone.muted).fixedSize(horizontal: false, vertical: true)
                    Button(store.data.hasSources ? "Check ansehen" : "Quellen einrichten") { navigate(.sources) }
                        .buttonStyle(ActionStyle(compact: true))
                }
            }
        }
        .padding(inline ? 18 : 20)
        .padding(.top, inline ? 0 : 17)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tone.panel, in: RoundedRectangle(cornerRadius: inline ? 10 : 0))
    }

    private var weekStrip: some View {
        let start = calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        return HStack(spacing: 3) {
            ForEach(0..<7, id: \.self) { offset in
                let date = calendar.date(byAdding: .day, value: offset, to: start) ?? today
                let active = isDate(date, today)
                let hasItems = open.contains { isDate($0.due, date) }
                Button { pickDay(date) } label: {
                    VStack(spacing: 6) {
                        Text(displayDate(date, "EE").replacingOccurrences(of: ".", with: ""))
                            .font(.system(size: 10, weight: .medium)).foregroundStyle(active ? .white : Tone.muted)
                        Text(displayDate(date, "d"))
                            .font(.system(size: 13, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(active ? .white : Tone.ink)
                        Circle().fill(hasItems ? active ? Color.white : Tone.blue : .clear).frame(width: 3, height: 3)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 55)
                    .background(active ? Tone.action : .clear, in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(RowStyle())
                .accessibilityLabel(displayDate(date, "EEEE, d. MMMM"))
                .accessibilityValue(hasItems ? "Einträge vorhanden" : "Keine Einträge")
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Tone.raised, in: RoundedRectangle(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Tone.line).allowsHitTesting(false) }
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
            HStack(alignment: .top, spacing: 9) {
                Text(entry.timed ? displayDate(occurrence.start, "HH:mm", timeZone: cal.timeZone) : "Ganzt.")
                    .font(.system(size: 11, weight: .semibold)).monospacedDigit().foregroundStyle(Tone.muted)
                    .frame(width: 37, alignment: .trailing).padding(.top, 1)
                VStack(spacing: 0) {
                    Circle().fill(ink).frame(width: 7, height: 7)
                    Rectangle().fill(Tone.line).frame(width: 1, height: 38)
                }.padding(.top, 3).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.title).font(.system(size: 12, weight: .semibold)).lineLimit(2)
                    Text([entry.timed ? "bis \(displayDate(occurrence.end, "HH:mm", timeZone: cal.timeZone))" : "Ganztägig", project?.name ?? layer?.name]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: 10)).foregroundStyle(Tone.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
            }.padding(.horizontal, 3).padding(.top, 2).multilineTextAlignment(.leading)
        }.buttonStyle(RowStyle())
        .environment(\.timeZone, cal.timeZone)
    }

    private func pickDay(_ date: Date) {
        selectedDay = date
        navigate(.calendar)
    }

    private var proposalContent: some View {
        VStack(alignment: .leading, spacing: 15) {
            if store.suggestions.isEmpty {
                empty("Keine Vorschläge offen", message: "Erkannte Aufgaben, Fristen und Termine landen nach einem Quellencheck hier.",
                      action: "Quellen & Check öffnen") { navigate(.sources) }
            }
            ForEach(store.suggestions) { proposal in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 7) {
                        Image(systemName: proposal.entry.kind.symbol)
                        Text(proposal.targetEntryID == nil ? proposal.entry.kind.title : "Aktualisierung")
                        if let source = proposal.entry.origin {
                            Text("· \(source.label) · \(source.title)").lineLimit(1)
                        }
                    }.font(.system(size: 11, weight: .semibold)).foregroundStyle(Tone.blue)
                    Text(proposal.entry.title).font(.system(size: 17, weight: .semibold))
                    if !proposal.reason.isEmpty {
                        Text(proposal.reason).foregroundStyle(Tone.muted)
                    }
                    if let detail = proposal.entry.detail {
                        HStack(spacing: 10) {
                            if let focus = detail.focus { Label(focus, systemImage: "scope") }
                            if !detail.pending.isEmpty {
                                Label(detail.pending.count == 1 ? "1 Entscheidung offen" : "\(detail.pending.count) Entscheidungen offen",
                                      systemImage: "questionmark.circle")
                            }
                        }.font(.system(size: 11, weight: .medium)).foregroundStyle(Tone.blue)
                    }
                    if let origin = proposal.entry.origin {
                        Text("„\(origin.evidence)“").textSelection(.enabled).foregroundStyle(Tone.ink)
                            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                            .background(Tone.panel, in: RoundedRectangle(cornerRadius: 6))
                    }
                    HStack {
                        if let date = proposal.entry.due {
                            Label(dueLabel(proposal.entry, date: date), systemImage: "calendar").font(.system(size: 11))
                        }
                        Spacer()
                        Button("Verwerfen") { store.resolve(proposal, accepting: nil) }.buttonStyle(ActionStyle(compact: true))
                        Button("Prüfen & übernehmen") { sheet = .entry(proposal.entry, proposal) }
                            .buttonStyle(ActionStyle(primary: true, compact: true))
                    }.foregroundStyle(Tone.muted)
                }
                .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                .background(Tone.raised, in: RoundedRectangle(cornerRadius: 9))
                .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Tone.line).allowsHitTesting(false) }
            }
        }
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
