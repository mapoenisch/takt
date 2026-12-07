import AppKit
import SwiftUI

struct EntryEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @FocusState private var titleFocus: Bool
    @State var entry: Entry
    @State private var confirmDelete = false
    @State private var followUps: [Entry] = []
    @State private var predecessors: Set<UUID>
    @State private var successors: Set<UUID>
    var proposal: Suggestion?
    var projects: [Project]
    var allEntries: [Entry]
    var goals: [Goal]
    var links: [TaskLink]
    var layers: [CalendarLayer]
    var calendarPreferences: CalendarPreferences
    var existing: Bool
    var save: (Entry, [Entry], (Set<UUID>, Set<UUID>)) -> Bool
    var delete: () -> Void

    init(entry: Entry, proposal: Suggestion? = nil, projects: [Project],
         allEntries: [Entry] = [], goals: [Goal] = [], links: [TaskLink] = [],
         layers: [CalendarLayer] = CalendarLayer.defaults,
         calendarPreferences: CalendarPreferences = CalendarPreferences(),
         initialPredecessors: Set<UUID> = [],
         existing: Bool,
         save: @escaping (Entry, [Entry], (Set<UUID>, Set<UUID>)) -> Bool,
         delete: @escaping () -> Void) {
        _entry = State(initialValue: entry)
        _predecessors = State(initialValue: Set(links.filter { $0.successor == entry.id }.map(\.predecessor)).union(initialPredecessors))
        _successors = State(initialValue: Set(links.filter { $0.predecessor == entry.id }.map(\.successor)))
        self.proposal = proposal
        self.projects = projects
        self.allEntries = allEntries
        self.goals = goals
        self.links = links
        self.layers = layers
        self.calendarPreferences = calendarPreferences
        self.existing = existing
        self.save = save
        self.delete = delete
    }

    private var title: String {
        if proposal != nil { return "Vorschlag prüfen" }
        return "\(entry.kind.title) \(existing ? "bearbeiten" : "hinzufügen")"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: entry.kind.symbol).foregroundStyle(Tone.blue)
                Text(title).font(.system(size: 20, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
            }.padding(.horizontal, 22).padding(.vertical, 16)
            Rectangle().fill(Tone.line).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    reviewSection
                    Picker("Typ", selection: $entry.kind) {
                        ForEach(EntryKind.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.pickerStyle(.segmented)
                    TextField("Titel", text: $entry.title, prompt: Text("Was steht an?"))
                        .textFieldStyle(.roundedBorder).focused($titleFocus)
                    TextField("Notizen", text: $entry.notes, prompt: Text("Notizen"), axis: .vertical)
                        .textFieldStyle(.roundedBorder).lineLimit(2...5)
                    Picker("Projekt", selection: $entry.project) {
                        Text("Ohne Projekt").tag(nil as UUID?)
                        ForEach(projects) { Text($0.name).tag(Optional($0.id)) }
                    }
                    if entry.kind == .task {
                        Picker("Priorität", selection: $entry.priority) {
                            ForEach(Priority.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        Toggle("Fälligkeitsdatum", isOn: hasDate)
                        if entry.due != nil {
                            Toggle("Mit Uhrzeit", isOn: $entry.timed)
                            DatePicker("Fällig am", selection: due,
                                       displayedComponents: entry.timed ? [.date, .hourAndMinute] : [.date])
                            Picker("Wiederholung", selection: $entry.recurrence) {
                                ForEach(RepeatRule.allCases, id: \.self) { Text($0.title).tag($0) }
                            }
                        }
                        EntryRelationships(entryID: entry.id, entries: allEntries, goals: goals, links: links,
                                           goalID: $entry.goalID, predecessors: $predecessors, successors: $successors)
                    } else {
                        EventFields(entry: $entry, layers: layers, preferences: calendarPreferences)
                    }
                    metadataSection
                    if let origin = entry.origin {
                        VStack(alignment: .leading, spacing: 7) {
                            Text("\(origin.label) · \(origin.title)").font(.system(size: 12, weight: .semibold))
                            Text("„\(origin.evidence)“").textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            if let reason = proposal?.reason, !reason.isEmpty { Text(reason).foregroundStyle(Tone.muted) }
                            if let link = origin.link, let url = URL(string: link), ["file", "message"].contains(url.scheme ?? "") || (url.scheme == "https" && url.host == "github.com") {
                                Button("Quelle öffnen") { openURL(url) }
                                    .buttonStyle(ActionStyle(compact: true))
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Tone.panel, in: RoundedRectangle(cornerRadius: 8))
                    }
                }.padding(22)
            }
            Rectangle().fill(Tone.line).frame(height: 1)
            HStack {
                if existing {
                    Button("Löschen", role: .destructive) { confirmDelete = true }
                        .foregroundStyle(Tone.rust)
                }
                Spacer()
                Button("Abbrechen") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(proposal == nil ? "Speichern" : "Übernehmen") { finish() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(entry.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }.padding(.horizontal, 22).padding(.vertical, 14)
        }
        .frame(width: 560, height: proposal != nil || entry.detail != nil || entry.kind == .appointment ? 640 : 540)
        .background(Tone.canvas).foregroundStyle(Tone.ink)
        .onAppear { if entry.detail?.pending.isEmpty != false { titleFocus = true } }
        .onChange(of: entry.kind) { _, value in
            if value == .appointment && entry.due == nil {
                let cal = calendarPreferences.calendar
                let today = cal.startOfDay(for: .now)
                let start = cal.date(bySettingHour: max(0, min(23, calendarPreferences.startHour)), minute: 0, second: 0, of: today) ?? today
                entry.due = start
                entry.timed = true
                var event = entry.event ?? CalendarEventData()
                if event.end == nil { event.end = start.addingTimeInterval(3600) }
                entry.event = event
            }
        }
        .confirmationDialog("Eintrag löschen?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Eintrag löschen", role: .destructive) { delete(); dismiss() }
            Button("Abbrechen", role: .cancel) {}
        }
    }

    @ViewBuilder private var reviewSection: some View {
        if let detail = entry.detail {
            ForEach(detail.pending) { issue in
                ReviewChoiceCard(issue: issue) { selection in
                    selection.apply(to: &entry, question: issue, followUps: &followUps)
                }
            }
            if !detail.requirements.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Voraussetzungen für den Abschluss").font(.system(size: 13, weight: .semibold))
                    ForEach(detail.requirements) { item in
                        Toggle(item.title, isOn: Binding(get: {
                            entry.detail?.requirements.first(where: { $0.id == item.id })?.done ?? false
                        }, set: { checked in
                            if let index = entry.detail?.requirements.firstIndex(where: { $0.id == item.id }) {
                                entry.detail?.requirements[index].done = checked
                            }
                        }))
                    }
                }
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(Tone.panel, in: RoundedRectangle(cornerRadius: 8))
            }
            ForEach(detail.answers) { answer in
                VStack(alignment: .leading, spacing: 4) {
                    Text(answer.prompt).font(.system(size: 11)).foregroundStyle(Tone.muted)
                    Label(answer.text, systemImage: "checkmark.circle").foregroundStyle(Tone.pine)
                }
            }
            if !followUps.isEmpty {
                Text("Beim Speichern entstehen zusätzlich \(followUps.count) Klärungsaufgaben.")
                    .foregroundStyle(Tone.muted)
            }
        }
    }

    @ViewBuilder private var metadataSection: some View {
        if let details = entry.detail {
            if let focus = details.focus {
                Label(focus, systemImage: "scope").font(.system(size: 12, weight: .semibold)).foregroundStyle(Tone.blue)
            }
            if !details.facts.isEmpty { FactsList(facts: details.facts) }
        }
        let editableKinds: [FactKind] = entry.kind == .appointment ? [.occasion, .person, .phone, .email] : [.place, .occasion, .person, .phone, .email]
        DisclosureGroup(entry.kind == .appointment ? "Anlass und Kontakt" : "Ort, Anlass und Kontakt") {
            VStack(alignment: .leading, spacing: 7) {
                ForEach(editableKinds, id: \.self) { kind in
                    TextField(kind.title, text: editableFact(kind)).textFieldStyle(.roundedBorder)
                }
            }.padding(.top, 8)
        }
    }

    private func editableFact(_ kind: FactKind) -> Binding<String> {
        Binding(get: {
            entry.detail?.facts.first(where: { $0.kind == kind && $0.section == "Eigene Angabe" })?.value
            ?? entry.detail?.facts.first(where: { $0.kind == kind })?.value ?? ""
        }, set: { value in
            var details = entry.detail ?? EntryDetail()
            details.facts.removeAll { $0.kind == kind && $0.section == "Eigene Angabe" }
            details.facts.insert(ExtractedFact(kind: kind, value: String(value.prefix(250)),
                                               evidence: "", section: "Eigene Angabe"), at: 0)
            entry.detail = details
        })
    }

    private var hasDate: Binding<Bool> {
        Binding(get: { entry.due != nil }, set: {
            if $0 { entry.due = plannerCalendar.startOfDay(for: .now) }
            else { entry.due = nil; entry.timed = false; entry.recurrence = .none }
        })
    }

    private var due: Binding<Date> {
        Binding(get: { entry.due ?? .now }, set: { entry.due = $0 })
    }

    private func finish() {
        entry.title = String(entry.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(180))
        if !entry.timed, let date = entry.due { entry.due = plannerCalendar.startOfDay(for: date) }
        if entry.kind == .appointment, entry.timed, let start = entry.due, let end = entry.event?.end, end > start {
            entry.duration = max(5, Int(round(end.timeIntervalSince(start) / 60)))
        }
        let relations: (Set<UUID>, Set<UUID>) = entry.kind == .task ? (predecessors, successors) : ([], [])
        if save(entry, followUps, relations) {
            dismiss()
        }
    }
}

struct SourcesView: View {
    @ObservedObject var store: PlannerStore
    private var settings: Settings { store.data.settings }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Quellencheck").font(.system(size: 16, weight: .semibold)).accessibilityAddTraits(.isHeader)
                    Text(store.scanning ? "Codex liest die ausgewählten Quellen …" : store.data.lastScan?.summary ?? "Noch kein Check gelaufen")
                        .foregroundStyle(Tone.muted)
                    if let last = store.data.lastScan {
                        Text(displayDate(last.date, "d. MMMM yyyy, HH:mm"))
                            .font(.system(size: 11)).foregroundStyle(Tone.muted)
                        ForEach(last.errors, id: \.self) { error in
                            Text(error).font(.system(size: 12)).foregroundStyle(Tone.rust)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                Spacer()
                if store.scanning { ProgressView().controlSize(.small).accessibilityLabel("Quellencheck läuft") }
                Button("Jetzt prüfen") { store.scan() }.buttonStyle(ActionStyle(primary: true))
                    .disabled(store.scanning || !store.data.hasSources)
            }
            .padding(16).background(Tone.panel, in: RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 12) {
                Text("Datenquellen").font(.system(size: 16, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Toggle(isOn: Binding(get: { settings.mail }, set: { value in store.changeSettings { $0.mail = value } })) {
                    Label("Apple Mail", systemImage: "envelope")
                }.toggleStyle(.switch).disabled(store.scanning)
                Text("Vergleicht Posteingang und Gesendet der letzten 21 Tage. Beim ersten Check fragt macOS nach der Freigabe.")
                    .foregroundStyle(Tone.muted).fixedSize(horizontal: false, vertical: true)
                Rectangle().fill(Tone.line).frame(height: 1)
                ForEach(settings.folders) { folder in
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Label(folder.name, systemImage: "folder").fontWeight(.semibold)
                            Text(folder.path).font(.system(size: 11)).foregroundStyle(Tone.muted).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        Button { store.changeSettings { $0.folders.removeAll { $0.id == folder.id } } } label: {
                            Image(systemName: "minus.circle").font(.system(size: 15))
                        }.buttonStyle(.plain).help("Quelle entfernen").accessibilityLabel("\(folder.name) entfernen")
                            .disabled(store.scanning)
                    }.padding(.vertical, 3)
                }
                HStack(spacing: 8) {
                    Button("Obsidian-Ordner wählen") { store.addFolder(kind: "Obsidian") }.buttonStyle(ActionStyle(compact: true))
                    Button("Projektordner wählen") { store.addFolder(kind: "Projektordner") }.buttonStyle(ActionStyle(compact: true))
                }.disabled(store.scanning || settings.folders.count >= 12)
                Text("In ausgewählten Ordnern berücksichtigt Codex Markdown- und Textdateien. Mailtexte und Auszüge aus diesen Dateien werden zur Analyse an Codex übermittelt.")
                    .foregroundStyle(Tone.muted).fixedSize(horizontal: false, vertical: true)
            }
            let connectedProjects = store.data.projects.filter { $0.connection?.activeSource == true }
            if !connectedProjects.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Verknüpfte Projekte").font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
                    ForEach(connectedProjects) { project in
                        Label(project.name + " · " + project.kind.title, systemImage: project.icon)
                            .foregroundStyle(Tone.muted)
                    }
                }
            }
            Rectangle().fill(Tone.line).frame(height: 1)
            VStack(alignment: .leading, spacing: 9) {
                Text("Projektfokus").font(.system(size: 16, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Text("Codex priorisiert diese Themen und die Projekte in deinem Plan. Laufende Mailgespräche werden höher gewichtet.")
                    .foregroundStyle(Tone.muted).fixedSize(horizontal: false, vertical: true)
                ForEach(settings.focusAreas) { focus in
                    Toggle(focus.name, isOn: Binding(get: {
                        settings.focusAreas.first(where: { $0.id == focus.id })?.enabled ?? false
                    }, set: { enabled in
                        store.changeSettings { current in
                            current.focus = current.focusAreas.map { $0.id == focus.id ? SearchFocus(name: $0.name, enabled: enabled) : $0 }
                        }
                    })).toggleStyle(.switch).disabled(store.scanning)
                }
            }
            Rectangle().fill(Tone.line).frame(height: 1)
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Täglichen Quellencheck zulassen", isOn: Binding(
                    get: { settings.daily }, set: { value in store.changeSettings { $0.daily = value } }
                )).toggleStyle(.switch)
                Text("Der tägliche Check ist für 08:30 Uhr (Berlin) geplant. Wenn er ausfällt, holt Takt ihn beim nächsten Öffnen am selben Tag nach.")
                    .foregroundStyle(Tone.muted).fixedSize(horizontal: false, vertical: true)
                if !store.isDemo {
                    Button("Beispielansicht öffnen") { store.showDemo() }.buttonStyle(ActionStyle(compact: true)).padding(.top, 5)
                }
            }
        }
        .frame(maxWidth: 675, alignment: .leading)
    }
}
