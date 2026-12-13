import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum SettingsSection: String, CaseIterable, Identifiable {
    case general, views, calendars, apple, exchange, sources, memory, globalInstructions, projectInstructions

    var id: Self { self }

    var title: String {
        switch self {
        case .general: "Allgemein"
        case .views: "Ansichten"
        case .calendars: "Kalender"
        case .apple: "Apple-Quellen"
        case .exchange: "Import und Export"
        case .sources: "Quellen und Checks"
        case .memory: "Gedächtnis"
        case .globalInstructions: "Globale Anweisungen"
        case .projectInstructions: "Projektanweisungen"
        }
    }

    var icon: String {
        switch self {
        case .general: "gearshape"
        case .views: "rectangle.split.3x1"
        case .calendars: "calendar"
        case .apple: "link"
        case .exchange: "arrow.up.arrow.down"
        case .sources: "tray.full"
        case .memory: "brain"
        case .globalInstructions: "doc.text"
        case .projectInstructions: "folder"
        }
    }
}

struct SettingsWorkspace: View {
    @ObservedObject var store: PlannerStore
    @ObservedObject var apple: AppleSources
    @Binding var section: SettingsSection
    @State private var document: WorkspaceDocument?
    @State private var removal: Removal?
    @State private var importMemory = false
    @State private var selectedProject: UUID?
    @State private var calendarDraft: CalendarLayer?
    @State private var importTarget: UUID?
    @State private var exportTarget: UUID?
    @State private var exportFormat: CalendarExportFormat = .ics
    @State private var calendarOperation: SettingsSection?
    @State private var updatingReminders = false
    @State private var statuses: [SettingsSection: String] = [:]

    init(store: PlannerStore, apple: AppleSources, section: Binding<SettingsSection>) {
        self.store = store
        self.apple = apple
        _section = section
    }

    private let calendarSections: [SettingsSection] = [.general, .views, .calendars, .apple, .exchange]
    private let analysisSections: [SettingsSection] = [.sources, .memory, .globalInstructions, .projectInstructions]
    private var memoryState: WorkspaceMemory { store.current.memoryState }
    private var layers: [CalendarLayer] { store.current.calendarLayers }
    private var importLayers: [CalendarLayer] { layers.filter(\.acceptsEvents) }
    private var activeImportTarget: UUID? {
        importLayers.first(where: { $0.id == importTarget })?.id ?? importLayers.first?.id
    }

    var body: some View {
        GeometryReader { proxy in
            if proxy.size.width >= 580 {
                HStack(spacing: 0) {
                    navigation.frame(width: 188)
                    Rectangle().fill(Tone.line).frame(width: 1)
                    detail(horizontalPadding: proxy.size.width >= 760 ? 32 : 20)
                }
            } else {
                VStack(spacing: 0) {
                    Picker("Einstellungen", selection: $section) {
                        Section("Kalender") { sectionOptions(calendarSections) }
                        Section("Analyse") { sectionOptions(analysisSections) }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Tone.panel)
                    Rectangle().fill(Tone.line).frame(height: 1)
                    detail(horizontalPadding: 20)
                }
            }
        }
        .background(Tone.canvas)
        .sheet(item: $document) { draft in
            SettingsDocumentEditor(draft: draft) { updated in
                store.changeMemory { state in
                    if let index = state.documents.firstIndex(where: { $0.id == updated.id }) {
                        state.documents[index] = updated
                    } else {
                        state.documents.append(updated)
                    }
                }
                return store.current.memoryState.documents.contains(updated)
            }
            .onAppear { store.editingWeeklyMemory = draft.id == WorkspaceMemory.weeklyDocumentID }
            .onDisappear { store.editingWeeklyMemory = false }
        }
        .sheet(item: $calendarDraft) { draft in
            SettingsCalendarEditor(draft: draft, existing: layers.contains { $0.id == draft.id }) { updated in
                store.saveCalendar(updated)
                let saved = store.current.calendarLayers.contains(updated)
                if saved && updated.kind == .external && draft.subscriptionURL != updated.subscriptionURL {
                    refresh(updated)
                }
                return saved
            }
        }
        .fileImporter(isPresented: $importMemory, allowedContentTypes: Self.textTypes) { result in
            do {
                let url = try result.get()
                let text = try WorkspaceDocument.readText(from: url)
                statuses[.memory] = nil
                document = WorkspaceDocument(name: url.lastPathComponent, body: text, scope: .memory)
            } catch {
                statuses[.memory] = "Datei nicht geöffnet. \(error.localizedDescription)"
            }
        }
        .alert("\(removal?.name ?? "Eintrag") entfernen?", isPresented: Binding(
            get: { removal != nil }, set: { if !$0 { removal = nil } }
        ), presenting: removal) { item in
            Button("Entfernen", role: .destructive) { remove(item) }
            Button("Abbrechen", role: .cancel) { removal = nil }
        } message: { item in
            if case .calendar(let layer) = item {
                if layer.kind == .external {
                    Text("Takt entfernt die Termine aus diesem Abonnement.")
                } else {
                    let mainName = layers.first { $0.id == CalendarLayer.mainID }?.name ?? "Persönlich"
                    Text("Takt verschiebt die Termine in den Kalender „\(mainName)“.")
                }
            }
        }
    }

    private var navigation: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                navigationGroup("Kalender", sections: calendarSections)
                navigationGroup("Analyse", sections: analysisSections)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 22)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Tone.panel)
        .accessibilityLabel("Einstellungsbereiche")
    }

    private func navigationGroup(_ title: String, sections: [SettingsSection]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: TextSize.caption, weight: .semibold))
                .foregroundStyle(Tone.muted)
                .padding(.leading, 9)
                .padding(.bottom, 3)
                .accessibilityAddTraits(.isHeader)
            ForEach(sections) { item in
                let active = section == item
                Button { section = item } label: {
                    HStack(spacing: 8) {
                        Image(systemName: item.icon).frame(width: 16).accessibilityHidden(true)
                        Text(item.title).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.system(size: TextSize.small, weight: active ? .semibold : .medium))
                    .foregroundStyle(active ? Tone.blue : Tone.ink)
                    .padding(.horizontal, 9)
                    .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                }
                .buttonStyle(RowStyle(selected: active))
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
    }

    private func sectionOptions(_ sections: [SettingsSection]) -> some View {
        ForEach(sections) { item in Text(item.title).tag(item) }
    }

    private func detail(horizontalPadding: CGFloat) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(section.title)
                    .font(.system(size: TextSize.page, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                switch section {
                case .general: generalSettings
                case .views: viewSettings
                case .calendars: calendarSettings
                case .apple:
                    if store.isDemo {
                        note("Wechsle zu „Mein Plan“, um deine Apple-Quellen zu verbinden.")
                    } else {
                        AppleSourcesSettings(apple: apple, planner: store)
                    }
                case .exchange: exchangeSettings
                case .sources:
                    if store.isDemo {
                        note("Wechsle zu „Mein Plan“, um Quellen zu verbinden oder zu prüfen.")
                    } else {
                        SourcesView(store: store)
                    }
                case .memory: memorySettings
                case .globalInstructions: globalInstructions
                case .projectInstructions: projectInstructions
                }
                if let status = statuses[section] {
                    note(status).textSelection(.enabled)
                }
            }
            .frame(maxWidth: 675, alignment: .leading)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, 26)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .id(section)
    }

    private var generalSettings: some View {
        SettingsPanel {
            Picker("Wochenbeginn", selection: calendarBinding(\.firstWeekday)) {
                ForEach(Array(2...7) + [1], id: \.self) { weekday in
                    Text(weekdayNames[weekday - 1]).tag(weekday)
                }
            }
            SettingsSeparator()
            SettingsTimeZone(selection: calendarBinding(\.timeZoneID))
            SettingsSeparator()
            Picker("Tagesansicht beginnt um", selection: calendarBinding(\.startHour)) {
                ForEach(0..<24) { hour in Text(String(format: "%02d:00", hour)).tag(hour) }
            }
            SettingsSeparator()
            Toggle("Erinnerungen für Aufgaben und Termine erlauben", isOn: Binding(
                get: { store.current.calendarOptions.remindersEnabled ?? false }, set: updateReminders
            ))
            .disabled(updatingReminders)
            if !store.isDemo, store.current.calendarOptions.remindersEnabled == true || store.notificationStatus.isError {
                note(store.notificationStatus.message)
            }
        }
    }

    private var weekdayNames: [String] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = german
        return calendar.weekdaySymbols
    }

    private var viewSettings: some View {
        SettingsPanel {
            Picker("Standardansicht", selection: calendarBinding(\.mode)) {
                ForEach(CalendarMode.allCases, id: \.self) { mode in Text(mode.title).tag(mode) }
            }
            Picker("Tage im eigenen Zeitraum", selection: calendarBinding(\.customDays)) {
                ForEach(2...14, id: \.self) { days in Text("\(days) Tage").tag(days) }
            }
            SettingsSeparator()
            Toggle("Wochenenden anzeigen", isOn: calendarBinding(\.showWeekends))
            Toggle("Kalenderwochen anzeigen", isOn: calendarBinding(\.showWeekNumbers))
            Toggle("Abgelehnte Termine anzeigen", isOn: calendarBinding(\.showDeclined))
            SettingsSeparator()
            Picker("Zweiter Kalender", selection: calendarBinding(\.alternateCalendar)) {
                Text("Aus").tag(nil as String?)
                Text("Hebräisch").tag("hebrew" as String?)
                Text("Islamisch").tag("islamic" as String?)
                Text("Chinesisch").tag("chinese" as String?)
                Text("Buddhistisch").tag("buddhist" as String?)
            }
        }
    }

    private var calendarSettings: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsPanel {
                ForEach(layers) { layer in
                    if layer.id != layers.first?.id { SettingsSeparator() }
                    calendarRow(layer)
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { calendarButtons }
                VStack(alignment: .leading, spacing: 8) { calendarButtons }
            }
        }
    }

    private var calendarButtons: some View {
        Group {
            Button("Kalender hinzufügen", systemImage: "plus") { calendarDraft = CalendarLayer(name: "") }
                .buttonStyle(ActionStyle(primary: true, compact: true))
            Button("Kalender abonnieren", systemImage: "link") {
                calendarDraft = CalendarLayer(name: "", kind: .external)
            }
            .buttonStyle(ActionStyle(compact: true))
        }
        .disabled(calendarOperation != nil)
    }

    private func calendarRow(_ layer: CalendarLayer) -> some View {
        HStack(spacing: 10) {
            Circle().fill(Tone.project(layer.color)).frame(width: 9, height: 9)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(layer.name).fontWeight(.semibold).lineLimit(1)
                if let url = layer.subscriptionURL {
                    Text(url).font(.system(size: TextSize.caption)).foregroundStyle(Tone.muted)
                        .lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer(minLength: 4)
            if layer.kind == .external && layer.subscriptionURL != nil {
                iconButton("\(layer.name) aktualisieren", icon: "arrow.clockwise") { refresh(layer) }
                    .disabled(calendarOperation != nil)
            }
            iconButton("\(layer.name) bearbeiten", icon: "pencil") { calendarDraft = layer }
                .disabled(calendarOperation != nil)
            if !layer.isBuiltIn {
                iconButton("\(layer.name) entfernen", icon: "trash") { removal = .calendar(layer) }
                    .disabled(calendarOperation != nil)
            }
            Toggle("\(layer.name) anzeigen", isOn: Binding(get: { layer.visible }, set: { visible in
                store.setLayerVisible(layer.id, visible)
            }))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
        }
    }

    private var exchangeSettings: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsPanel {
                Text("Kalenderdatei importieren").fontWeight(.semibold).accessibilityAddTraits(.isHeader)
                Picker("Zielkalender", selection: Binding(get: { activeImportTarget }, set: { importTarget = $0 })) {
                    ForEach(importLayers) { layer in Text(layer.name).tag(Optional(layer.id)) }
                }
                Button("ICS- oder CSV-Datei wählen", systemImage: "square.and.arrow.down") { importCalendarFile() }
                    .buttonStyle(ActionStyle(compact: true))
                    .disabled(activeImportTarget == nil || calendarOperation != nil)
            }
            SettingsPanel {
                Text("Kalenderdatei exportieren").fontWeight(.semibold).accessibilityAddTraits(.isHeader)
                Picker("Kalender", selection: Binding(
                    get: { layers.first(where: { $0.id == exportTarget })?.id }, set: { exportTarget = $0 }
                )) {
                    Text("Alle Kalender").tag(nil as UUID?)
                    ForEach(layers) { layer in Text(layer.name).tag(Optional(layer.id)) }
                }
                Picker("Dateiformat", selection: $exportFormat) {
                    ForEach(CalendarExportFormat.allCases, id: \.self) { format in
                        Text(format.title).tag(format)
                    }
                }
                Button("Als \(exportFormat.title) exportieren", systemImage: "square.and.arrow.up") { exportCalendarFile() }
                    .buttonStyle(ActionStyle(compact: true))
                    .disabled(calendarOperation != nil)
            }
        }
    }

    private var memorySettings: some View {
        let documents = memoryState.documents.filter { $0.scope == .memory && $0.id != WorkspaceMemory.weeklyDocumentID }
        return VStack(alignment: .leading, spacing: 12) {
            SettingsPanel {
                Toggle("Gedächtnis verwenden", isOn: Binding(get: { memoryState.enabled }, set: { enabled in
                    store.changeMemory { $0.enabled = enabled }
                }))
                note("Wenn das Gedächtnis aktiv ist, nutzt Codex bei der Analyse Auszüge aus den hier gespeicherten Dateien.")
            }
            SettingsPanel {
                Toggle("Wöchentlicher Codex-Rückblick", isOn: Binding(
                    get: { memoryState.weeklyReviewEnabledSince != nil },
                    set: { store.setWeeklyMemoryEnabled($0) }
                ))
                .disabled(store.isDemo || !memoryState.enabled)
                note("Freitags um 17 Uhr. Codex ergänzt Erkenntnisse aus Aufgaben, Terminen, Importen und offenen Vorschlägen. Takt holt den Rückblick beim nächsten Start nach.")
                if let updated = memoryState.weeklyReviewUpdated {
                    note("Zuletzt ergänzt am \(displayDate(updated, "dd.MM.yyyy 'um' HH:mm"))")
                }
                if let review = memoryState.weeklyDocument { documentRow(review, existing: true) }
                if let error = store.weeklyReviewError { note(error) }
                Button(store.reviewingWeek ? "Rückblick läuft …" : "Rückblick jetzt erstellen") {
                    store.reviewWeeklyMemory()
                }
                .buttonStyle(ActionStyle(compact: true))
                .disabled(store.isDemo || !memoryState.enabled || memoryState.weeklyReviewEnabledSince == nil || store.reviewingWeek)
            }
            SettingsPanel {
                Text("Gedächtnisdateien").fontWeight(.semibold).accessibilityAddTraits(.isHeader)
                if documents.isEmpty { note("Du hast noch keine eigenen Gedächtnisdateien hinzugefügt.") }
                ForEach(documents) { item in
                    SettingsSeparator()
                    documentRow(item, existing: true)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { memoryButtons }
                    VStack(alignment: .leading, spacing: 8) { memoryButtons }
                }
            }
        }
    }

    private var memoryButtons: some View {
        Group {
            Button("Datei importieren", systemImage: "square.and.arrow.down") { importMemory = true }
                .buttonStyle(ActionStyle(primary: true, compact: true))
            Button("Datei erstellen", systemImage: "plus") {
                document = WorkspaceDocument(name: "", body: "", scope: .memory)
            }
            .buttonStyle(ActionStyle(compact: true))
        }
    }

    private var globalInstructions: some View {
        SettingsPanel {
            note("Codex berücksichtigt diese Anweisungen bei der Analyse. Takt speichert die Texte lokal und berücksichtigt begrenzte Auszüge.")
            ForEach(["AGENTS.md", "CLAUDE.md"], id: \.self) { name in
                SettingsSeparator()
                instructionRow(name, scope: .globalInstructions)
            }
        }
    }

    private var projectInstructions: some View {
        SettingsPanel {
            if let first = store.projects.first {
                let active = store.project(selectedProject)?.id ?? first.id
                Picker("Projekt", selection: Binding(get: { active }, set: { selectedProject = $0 })) {
                    ForEach(store.projects) { project in Label(project.name, systemImage: project.icon).tag(project.id) }
                }
                note("Diese Anweisungen gelten für die Analyse von Quellen, die diesem Projekt zugeordnet sind.")
                ForEach(["AGENTS.md", "CLAUDE.md"], id: \.self) { name in
                    SettingsSeparator()
                    instructionRow(name, scope: .projectInstructions, project: active)
                }
            } else {
                note("Lege ein Projekt an, um Anweisungen dafür zu hinterlegen.")
            }
        }
    }

    private func instructionRow(_ name: String, scope: WorkspaceDocumentScope, project: UUID? = nil) -> some View {
        let existing = memoryState.documents.first { $0.name == name && $0.scope == scope && $0.projectID == project }
        let item = existing ?? WorkspaceDocument(name: name, body: "", scope: scope, projectID: project)
        return documentRow(item, existing: existing != nil)
    }

    private func documentRow(_ item: WorkspaceDocument, existing: Bool) -> some View {
        HStack(spacing: 10) {
            Button { document = item } label: {
                Label(item.name, systemImage: "doc.text")
                    .lineLimit(1)
            }
            .buttonStyle(ActionStyle(compact: true))
            .accessibilityHint("Öffnet den Dateieditor")
            Text(existing ? "Gespeichert" : "Leer")
                .font(.system(size: TextSize.caption)).foregroundStyle(Tone.muted)
            Spacer(minLength: 0)
            if existing {
                iconButton("\(item.name) entfernen", icon: "trash") { removal = .document(item) }
            }
        }
    }

    private func iconButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).frame(width: 25, height: 27)
        }
        .buttonStyle(RowStyle())
        .help(title)
        .accessibilityLabel(title)
    }

    private func calendarBinding<Value>(_ field: WritableKeyPath<CalendarPreferences, Value>) -> Binding<Value> {
        Binding(get: { store.current.calendarOptions[keyPath: field] }, set: { value in
            store.changeCalendar { $0[keyPath: field] = value }
        })
    }

    private func refresh(_ layer: CalendarLayer) {
        guard calendarOperation == nil else { return }
        calendarOperation = .calendars
        statuses[.calendars] = "\(layer.name) wird aktualisiert …"
        Task {
            statuses[.calendars] = await store.refreshCalendar(layer.id)
            calendarOperation = nil
        }
    }

    private func updateReminders(_ enabled: Bool) {
        updatingReminders = true
        statuses[.general] = nil
        Task {
            if await store.setCalendarReminders(enabled), (store.current.calendarOptions.remindersEnabled ?? false) != enabled {
                statuses[.general] = "Takt konnte die Einstellung für Erinnerungen nicht speichern."
            }
            updatingReminders = false
        }
    }

    private func importCalendarFile() {
        guard let target = activeImportTarget else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowedContentTypes = CalendarExportFormat.allCases.map(\.type)
        panel.prompt = "Importieren"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        calendarOperation = .exchange
        statuses[.exchange] = "Kalenderdatei wird importiert …"
        Task {
            statuses[.exchange] = await store.importCalendar(url, into: target)
            calendarOperation = nil
        }
    }

    private func exportCalendarFile() {
        let layer = layers.first { $0.id == exportTarget }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(layer?.name ?? "Takt-Kalender").\(exportFormat.rawValue)"
        panel.allowedContentTypes = [exportFormat.type]
        panel.prompt = "Exportieren"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        statuses[.exchange] = store.exportCalendar(layer?.id, to: url)
    }

    private func remove(_ item: Removal) {
        removal = nil
        switch item {
        case .document(let document):
            store.changeMemory { $0.documents.removeAll { $0.id == document.id } }
        case .calendar(let layer):
            store.removeCalendar(layer.id)
        }
    }

    fileprivate static let textTypes = [UTType.plainText, UTType(filenameExtension: "md"), UTType(filenameExtension: "markdown")].compactMap { $0 }
    private enum Removal {
        case document(WorkspaceDocument)
        case calendar(CalendarLayer)

        var name: String {
            switch self {
            case .document(let document): document.name
            case .calendar(let layer): layer.name
            }
        }
    }
}

private enum CalendarExportFormat: String, CaseIterable {
    case ics, csv

    var title: String { rawValue.uppercased() }
    var type: UTType {
        switch self {
        case .ics: UTType(filenameExtension: rawValue) ?? .calendarEvent
        case .csv: .commaSeparatedText
        }
    }
}

private struct SettingsPanel<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 11) { content }
            .toggleStyle(.switch)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Tone.panel, in: RoundedRectangle(cornerRadius: Radius.card))
            .overlay { RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Tone.line).allowsHitTesting(false) }
    }
}

private struct SettingsSeparator: View {
    var body: some View { Rectangle().fill(Tone.line).frame(height: 1).accessibilityHidden(true) }
}

private func note(_ text: String) -> some View {
    Text(text).font(.system(size: TextSize.small)).foregroundStyle(Tone.muted)
        .fixedSize(horizontal: false, vertical: true)
}

private struct SettingsTimeZone: View {
    @Binding var selection: String
    @State private var choosing = false
    @State private var search = ""
    private let zones = Set(TimeZone.knownTimeZoneIdentifiers + ["UTC"]).sorted()

    var body: some View {
        HStack {
            Text("Zeitzone")
            Spacer()
            Button(selection) {
                search = ""
                choosing = true
            }
            .buttonStyle(ActionStyle(compact: true))
            .accessibilityLabel("Zeitzone auswählen, aktuell \(selection)")
            .popover(isPresented: $choosing, arrowEdge: .bottom) {
                VStack(spacing: 8) {
                    TextField("Stadt oder Region suchen", text: $search)
                        .textFieldStyle(.roundedBorder)
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            let filter = search.trimmingCharacters(in: .whitespacesAndNewlines)
                                .replacingOccurrences(of: " ", with: "_")
                            let results = filter.isEmpty ? zones : zones.filter { $0.localizedCaseInsensitiveContains(filter) }
                            if results.isEmpty { note("Keine Zeitzone gefunden.").padding(8) }
                            ForEach(results, id: \.self) { zone in
                                Button {
                                    selection = zone
                                    choosing = false
                                } label: {
                                    HStack {
                                        Text(zone)
                                        Spacer()
                                        if zone == selection { Image(systemName: "checkmark") }
                                    }
                                    .padding(6)
                                }
                                .buttonStyle(RowStyle(selected: zone == selection))
                                .accessibilityAddTraits(zone == selection ? .isSelected : [])
                            }
                        }
                    }
                }
                .padding(12)
                .frame(width: 270, height: 280)
            }
        }
    }
}

private struct SettingsDocumentEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: WorkspaceDocument
    let save: (WorkspaceDocument) -> Bool
    @State private var importing = false
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(draft.scope == .memory ? "Gedächtnisdatei bearbeiten" : draft.name)
                .font(.system(size: TextSize.title, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            if draft.scope == .memory {
                TextField("Dateiname", text: $draft.name).textFieldStyle(.roundedBorder)
            }
            TextEditor(text: $draft.body)
                .font(.system(size: TextSize.body, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(5)
                .frame(minHeight: 225)
                .background(Tone.raised, in: RoundedRectangle(cornerRadius: Radius.control))
                .overlay { RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Tone.line).allowsHitTesting(false) }
                .accessibilityLabel("Dateiinhalt")
            if let message { note(message) }
            HStack {
                if draft.scope != .memory {
                    Button("Text importieren") { importing = true }.buttonStyle(ActionStyle(compact: true))
                }
                Spacer()
                Button("Abbrechen") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(ActionStyle())
                Button("Speichern") { saveDraft() }.buttonStyle(ActionStyle(primary: true))
                    .disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(minWidth: 480, idealWidth: 620, minHeight: 350)
        .background(Tone.canvas)
        .fileImporter(isPresented: $importing, allowedContentTypes: SettingsWorkspace.textTypes) { result in
            do {
                let text = try WorkspaceDocument.readText(from: result.get())
                draft.body = text
                message = "Text übernommen. Speichere, um die Anweisungen zu übernehmen."
            } catch {
                message = "Datei nicht geöffnet. \(error.localizedDescription)"
            }
        }
    }

    private func saveDraft() {
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.utf8.count <= 255, !name.contains(where: \.isNewline) else {
            message = "Verwende einen einzeiligen Dateinamen mit höchstens 255 Bytes."
            return
        }
        guard draft.body.utf8.count <= WorkspaceDocument.maximumFileBytes else {
            message = "Der Text darf höchstens 128 KB groß sein."
            return
        }
        var updated = draft
        updated.name = name
        if save(updated) {
            dismiss()
        } else {
            message = "Takt konnte die Datei nicht speichern."
        }
    }
}

private struct SettingsCalendarEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: CalendarLayer
    let existing: Bool
    let save: (CalendarLayer) -> Bool
    @State private var message: String?

    private var addingSubscription: Bool { !existing && draft.kind == .external }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(existing ? "Kalender bearbeiten" : addingSubscription ? "Kalender abonnieren" : "Kalender hinzufügen")
                .font(.system(size: TextSize.title, weight: .semibold)).accessibilityAddTraits(.isHeader)
            TextField("Kalendername", text: $draft.name).textFieldStyle(.roundedBorder)
            if draft.kind == .external {
                TextField("URL des Kalenders", text: Binding(
                    get: { draft.subscriptionURL ?? "" }, set: { draft.subscriptionURL = $0 }
                ))
                .textFieldStyle(.roundedBorder)
            }
            Picker("Farbe", selection: $draft.color) {
                ForEach(Array(["Blau", "Grün", "Violett", "Ocker", "Rot"].enumerated()), id: \.offset) { index, name in
                    Label { Text(name) } icon: { Circle().fill(Tone.project(index)).frame(width: 9, height: 9) }.tag(index)
                }
            }
            if let message { note(message) }
            HStack {
                Spacer()
                Button("Abbrechen") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(ActionStyle())
                Button(addingSubscription ? "Abonnieren" : "Speichern") { saveDraft() }
                    .keyboardShortcut(.defaultAction).buttonStyle(ActionStyle(primary: true))
                    .disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 398)
        .background(Tone.canvas)
    }

    private func saveDraft() {
        var updated = draft
        updated.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if draft.kind == .external {
            let raw = (draft.subscriptionURL ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let webcal = "webcal://"
            let address = raw.lowercased().hasPrefix(webcal) ? "https://" + raw.dropFirst(webcal.count) : raw
            guard let url = ProjectConnection.safeURL(address) else {
                message = "Gib eine vollständige Kalenderadresse mit https:// oder webcal:// ein."
                return
            }
            updated.subscriptionURL = url.absoluteString
        }
        if save(updated) { dismiss() }
        else { message = "Takt konnte den Kalender nicht speichern." }
    }
}
