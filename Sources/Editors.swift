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
                Text(title).font(.system(size: TextSize.title, weight: .semibold)).accessibilityAddTraits(.isHeader)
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
                        Toggle("Frist", isOn: hasDate)
                        if entry.due != nil {
                            Toggle("Mit Uhrzeit", isOn: $entry.timed)
                            DatePicker("Fällig am", selection: due,
                                       displayedComponents: entry.timed ? [.date, .hourAndMinute] : [.date])
                            Picker("Wiederholung", selection: $entry.recurrence) {
                                ForEach(RepeatRule.allCases, id: \.self) { Text($0.title).tag($0) }
                            }
                        }
                        taskScheduling
                        EntryRelationships(entryID: entry.id, entries: allEntries, goals: goals, links: links,
                                           goalID: $entry.goalID, predecessors: $predecessors, successors: $successors)
                    } else {
                        EventFields(entry: $entry, layers: layers, preferences: calendarPreferences)
                    }
                    metadataSection
                    if let origin = entry.origin {
                        VStack(alignment: .leading, spacing: 7) {
                            Text("\(origin.label) · \(origin.title)").font(.system(size: TextSize.small, weight: .semibold))
                            Text("„\(origin.evidence)“").textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            if let reason = proposal?.reason, !reason.isEmpty { Text(reason).foregroundStyle(Tone.muted) }
                            if let link = origin.link, let url = URL(string: link),
                               ["file", "message"].contains(url.scheme ?? "") ||
                               (url.scheme == "https" && url.host == "github.com") ||
                               (origin.label == PortalMailSignal.sourceLabel && link == PortalMailSignal.portalURL) {
                                Button("Quelle öffnen") { openURL(url) }
                                    .buttonStyle(ActionStyle(compact: true))
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Tone.panel, in: RoundedRectangle(cornerRadius: Radius.card))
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
        .frame(minWidth: 380, idealWidth: 540, maxWidth: 560,
               minHeight: 370, idealHeight: proposal != nil || entry.detail != nil || entry.kind == .appointment ? 620 : 530,
               maxHeight: 640)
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
        .confirmationDialog(entry.title.trimmingCharacters(in: .whitespaces).isEmpty ? "Eintrag löschen?" : "„\(entry.title)“ löschen?",
                            isPresented: $confirmDelete, titleVisibility: .visible) {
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
                    Text("Voraussetzungen für den Abschluss").font(.system(size: TextSize.body, weight: .semibold))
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
                .background(Tone.panel, in: RoundedRectangle(cornerRadius: Radius.card))
            }
            ForEach(detail.answers) { answer in
                VStack(alignment: .leading, spacing: 4) {
                    Text(answer.prompt).font(.system(size: TextSize.caption)).foregroundStyle(Tone.muted)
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
                Label(focus, systemImage: "scope").font(.system(size: TextSize.small, weight: .semibold)).foregroundStyle(Tone.blue)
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

    private var taskScheduling: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Arbeitszeit einplanen", isOn: Binding(get: { entry.workBlock != nil }, set: { enabled in
                entry.workBlock = enabled ? TaskWorkBlock(start: defaultWorkStart, durationMinutes: entry.suggestedWorkDuration) : nil
            }))
            if let block = entry.workBlock {
                DatePicker("Arbeitsbeginn", selection: Binding(get: { entry.workBlock?.start ?? block.start }, set: {
                    entry.workBlock?.start = $0
                }), displayedComponents: [.date, .hourAndMinute])
                .environment(\.calendar, calendarPreferences.calendar)
                .environment(\.timeZone, calendarPreferences.calendar.timeZone)
                Stepper(value: Binding(get: { entry.workBlock?.durationMinutes ?? block.durationMinutes }, set: {
                    entry.workBlock?.durationMinutes = $0
                }), in: 1...1440, step: 5) {
                    Text("Dauer: \(block.durationMinutes) Min.")
                }
            }

            Picker("Nachfassen", selection: Binding(get: { entry.followUp?.kind }, set: { kind in
                entry.followUp = kind.map { TaskFollowUp(kind: $0, date: entry.followUp?.date ?? defaultFollowUp) }
            })) {
                Text("Keine Wiedervorlage").tag(nil as TaskFollowUpKind?)
                ForEach(TaskFollowUpKind.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
            }
            if let followUp = entry.followUp {
                DatePicker(followUp.kind == .waitingForReply ? "Nachfragen am" : "Erneut ansehen am",
                           selection: Binding(get: { entry.followUp?.date ?? followUp.date }, set: {
                               entry.followUp?.date = $0
                           }), displayedComponents: [.date, .hourAndMinute])
            }

            let reminders = entry.taskReminders ?? []
            DisclosureGroup(reminders.isEmpty ? "Erinnerungen" : "Erinnerungen (\(reminders.count))") {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(reminders.enumerated()), id: \.element.id) { index, reminder in
                        taskReminderFields(reminder, number: index + 1)
                    }
                    Button("Erinnerung hinzufügen", systemImage: "plus") {
                        let relative = entry.due != nil && !reminders.contains { $0.schedule.followsDeadline }
                        let schedule: TaskReminder.Schedule = relative ? .beforeDeadline(minutes: 0) : .at(defaultWorkStart)
                        entry.taskReminders = reminders + [TaskReminder(schedule: schedule)]
                    }.buttonStyle(ActionStyle(compact: true))
                }
                .padding(.vertical, 6)
            }
            if (!reminders.isEmpty || entry.followUp != nil) && calendarPreferences.remindersEnabled != true {
                Text("Aktiviere für Mitteilungen die Erinnerungen unter Einstellungen → Allgemein.")
                    .font(.system(size: TextSize.caption)).foregroundStyle(Tone.muted)
            }
        }
    }

    private var defaultWorkStart: Date {
        let nextHour = Date.now.addingTimeInterval(3600)
        return calendarPreferences.calendar.dateInterval(of: .hour, for: nextHour)?.start ?? nextHour
    }

    private var defaultFollowUp: Date {
        let calendar = plannerCalendar
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: .now) ?? .now
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) ?? tomorrow
    }

    private func taskReminderFields(_ reminder: TaskReminder, number: Int) -> some View {
        let followsDeadline = reminder.schedule.followsDeadline
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Picker("Erinnerung \(number)", selection: Binding(get: { followsDeadline }, set: { relative in
                    setReminder(reminder.id, to: relative ? .beforeDeadline(minutes: 0) : .at(defaultWorkStart))
                })) {
                    Text("Datum und Uhrzeit").tag(false)
                    Text("An der Frist ausrichten").tag(true)
                }
                Button(role: .destructive) {
                    entry.taskReminders?.removeAll { $0.id == reminder.id }
                    if entry.taskReminders?.isEmpty == true { entry.taskReminders = nil }
                } label: {
                    Label("Erinnerung \(number) entfernen", systemImage: "minus.circle").labelStyle(.iconOnly)
                }
                .help("Erinnerung entfernen")
            }
            switch reminder.schedule {
            case .at(let date):
                DatePicker("Mitteilung am", selection: Binding(get: { date }, set: {
                    setReminder(reminder.id, to: .at($0))
                }), displayedComponents: [.date, .hourAndMinute])
            case .beforeDeadline(let minutes):
                Picker("Zeitpunkt", selection: Binding(get: { minutes }, set: {
                    setReminder(reminder.id, to: .beforeDeadline(minutes: $0))
                })) {
                    Text("Am Fristtermin").tag(0)
                    Text("15 Minuten vorher").tag(15)
                    Text("1 Stunde vorher").tag(60)
                    Text("1 Tag vorher").tag(1440)
                    Text("1 Woche vorher").tag(10080)
                    if ![0, 15, 60, 1440, 10080].contains(minutes) { Text("\(minutes) Min. vorher").tag(minutes) }
                }
                if entry.due == nil {
                    Text("Lege eine Frist fest, damit Takt diese Erinnerung planen kann.")
                        .font(.system(size: TextSize.caption)).foregroundStyle(Tone.rust)
                } else if !entry.timed {
                    Text("Bei Fristen ohne Uhrzeit gilt 09:00 Uhr.")
                        .font(.system(size: TextSize.caption)).foregroundStyle(Tone.muted)
                }
            }
            if let date = entry.taskReminderDate(reminder), date <= .now {
                Text("Der Erinnerungszeitpunkt liegt in der Vergangenheit.")
                    .font(.system(size: TextSize.caption)).foregroundStyle(Tone.muted)
            }
        }
    }

    private func setReminder(_ id: UUID, to schedule: TaskReminder.Schedule) {
        guard let index = entry.taskReminders?.firstIndex(where: { $0.id == id }) else { return }
        entry.taskReminders?[index].schedule = schedule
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
                    Text("Quellencheck").font(.system(size: TextSize.heading, weight: .semibold)).accessibilityAddTraits(.isHeader)
                    Text(store.scanning ? "Takt liest die ausgewählten Quellen …" : store.lastSourceScan?.summary ?? "Noch kein Check gelaufen")
                        .foregroundStyle(Tone.muted)
                    if let last = store.lastSourceScan {
                        Text(displayDate(last.date, "d. MMMM yyyy, HH:mm"))
                            .font(.system(size: TextSize.caption)).foregroundStyle(Tone.muted)
                        ForEach(last.errors, id: \.self) { error in
                            Text(error).font(.system(size: TextSize.small)).foregroundStyle(Tone.rust)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                Spacer()
                if store.scanning { ProgressView().controlSize(.small).accessibilityLabel("Quellencheck läuft") }
                Button("Jetzt prüfen") { store.scan() }.buttonStyle(ActionStyle(primary: true))
                    .disabled(store.scanning || !store.data.hasSources)
            }
            .padding(16).background(Tone.panel, in: RoundedRectangle(cornerRadius: Radius.card))
            VStack(alignment: .leading, spacing: 12) {
                Text("Datenquellen").font(.system(size: TextSize.heading, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Toggle(isOn: Binding(get: { settings.mail }, set: { value in store.changeSettings { $0.mail = value } })) {
                    Label("Apple Mail", systemImage: "envelope")
                }.toggleStyle(.switch).disabled(store.scanning)
                Text("Vergleicht Posteingang und Gesendet der letzten 21 Tage. Beim ersten Check fragt macOS nach der Freigabe.")
                    .foregroundStyle(Tone.muted).fixedSize(horizontal: false, vertical: true)
                Toggle(isOn: Binding(get: { settings.portalMailEnabled }, set: { value in store.changeSettings { $0.portalMail = value } })) {
                    Label("Jobcenter / BA-Portal", systemImage: "tray")
                }.toggleStyle(.switch).disabled(store.scanning)
                Text("Prüft die letzten 21 Tage im Apple-Mail-Posteingang lokal auf Benachrichtigungen der Bundesagentur für Arbeit. Erkannte E-Mails ergeben einen Prüfhinweis mit Link zur offiziellen Portalseite.")
                    .foregroundStyle(Tone.muted).fixedSize(horizontal: false, vertical: true)
                Rectangle().fill(Tone.line).frame(height: 1)
                ForEach(settings.folders) { folder in
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Label(folder.name, systemImage: "folder").fontWeight(.semibold)
                            Text(folder.path).font(.system(size: TextSize.caption)).foregroundStyle(Tone.muted).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        Button { store.changeSettings { $0.folders.removeAll { $0.id == folder.id } } } label: {
                            Image(systemName: "minus.circle").font(.system(size: TextSize.heading))
                        }.buttonStyle(.plain).help("Quelle entfernen").accessibilityLabel("\(folder.name) entfernen")
                            .disabled(store.scanning)
                    }.padding(.vertical, 3)
                }
                HStack(spacing: 8) {
                    Button("Obsidian-Ordner wählen") { store.addFolder(kind: "Obsidian") }.buttonStyle(ActionStyle(compact: true))
                    Button("Projektordner wählen") { store.addFolder(kind: "Projektordner") }.buttonStyle(ActionStyle(compact: true))
                }.disabled(store.scanning || settings.folders.count >= 12)
                Text("Codex analysiert die für den allgemeinen Apple-Mail-Check ausgewählten Mailtexte und Auszüge aus Markdown- und Textdateien in den ausgewählten Ordnern.")
                    .foregroundStyle(Tone.muted).fixedSize(horizontal: false, vertical: true)
                ForEach(store.sourceChecks) { source in
                    HStack {
                        Text(source.title)
                        Spacer()
                        if let date = source.lastRun {
                            Text(displayDate(date, "dd.MM., HH:mm"))
                        }
                        Text(source.state.title)
                            .foregroundStyle(source.state == .failed ? Tone.rust : Tone.muted)
                    }
                    .font(.system(size: TextSize.small))
                    .foregroundStyle(Tone.muted)
                    .accessibilityElement(children: .combine)
                }
            }
            let connectedProjects = store.data.projects.filter { $0.connection?.activeSource == true }
            if !connectedProjects.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Verknüpfte Projekte").font(.system(size: TextSize.heading, weight: .semibold)).accessibilityAddTraits(.isHeader)
                    ForEach(connectedProjects) { project in
                        Label(project.name + " · " + project.kind.title, systemImage: project.icon)
                            .foregroundStyle(Tone.muted)
                    }
                }
            }
            Rectangle().fill(Tone.line).frame(height: 1)
            VStack(alignment: .leading, spacing: 9) {
                Text("Projektfokus").font(.system(size: TextSize.heading, weight: .semibold)).accessibilityAddTraits(.isHeader)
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
                if let detail = store.dailyCheck.detail, let lastRun = store.dailyCheck.lastRun {
                    Text("\(displayDate(lastRun, "dd.MM., HH:mm")) · \(detail)")
                        .font(.system(size: TextSize.small)).foregroundStyle(store.dailyCheck.state == .failed ? Tone.rust : Tone.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button("Beispielansicht öffnen") { store.showDemo() }.buttonStyle(ActionStyle(compact: true)).padding(.top, 5)
            }
        }
        .frame(maxWidth: 675, alignment: .leading)
    }
}
