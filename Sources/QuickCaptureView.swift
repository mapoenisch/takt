import SwiftUI

struct QuickCaptureView: View {
    let projects: [Project]
    let save: (Entry) -> Bool
    let openDetails: (Entry) -> Void

    @Environment(\.dismiss) private var dismiss
    @FocusState private var inputFocused: Bool
    @State private var input = ""
    @State private var project: UUID?
    @State private var dateOverride: DateOverride = .automatic
    @State private var manualDate = Date.now
    @State private var manualTime = false
    @State private var submitted = false

    private enum DateOverride: Equatable {
        case automatic, none, manual
    }

    init(projects: [Project], project: UUID?, save: @escaping (Entry) -> Bool,
         openDetails: @escaping (Entry) -> Void) {
        self.projects = projects
        self.save = save
        self.openDetails = openDetails
        _project = State(initialValue: project)
    }

    var body: some View {
        let parsed = QuickCaptureText(input, now: .now, calendar: plannerCalendar)
        let rawTitle = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = dateOverride == .none ? rawTitle : parsed.title
        let date = dateOverride == .manual ? manualDate : dateOverride == .none ? nil : parsed.date
        let timed = dateOverride == .manual ? manualTime : dateOverride == .automatic && parsed.timed
        let dateText = date.map { displayDate($0, timed ? "EEE, d. MMM 'um' HH:mm" : "EEE, d. MMM") } ?? "Ohne Datum"
        let invalid = dateOverride == .automatic && parsed.invalid
        let canSave = !title.isEmpty && !invalid
        VStack(alignment: .leading, spacing: 14) {
            Text("Aufgabe erfassen")
                .font(.system(size: TextSize.title, weight: .semibold)).accessibilityAddTraits(.isHeader)
            TextField("Aufgabe", text: $input, prompt: Text("Was steht an?"))
                .textFieldStyle(.roundedBorder)
                .focused($inputFocused)
            if input.isEmpty {
                Text("Zum Beispiel: Jobcenter-Unterlagen morgen um 10 Uhr")
                    .foregroundStyle(Tone.muted)
            } else if invalid {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Datum oder Uhrzeit nicht erkannt – gültig sind z. B. „morgen 10:00“, „Fr 14:30“ oder „24.12.“.",
                          systemImage: "exclamationmark.circle")
                        .foregroundStyle(Tone.rust)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Datum eingeben …") { choose(date ?? .now, timed: false) }
                        .buttonStyle(ActionStyle(compact: true))
                }
            } else if rawTitle != title {
                LabeledContent("Titel", value: title)
            }

            HStack(spacing: 12) {
                Menu {
                    Button("Ohne Datum") { dateOverride = .none }
                    Button("Heute") { choose(.now, timed: false) }
                    Button("Morgen") {
                        if let tomorrow = plannerCalendar.date(byAdding: .day, value: 1, to: .now) {
                            choose(tomorrow, timed: false)
                        }
                    }
                    Button("Datum eingeben …") { choose(date ?? .now, timed: timed) }
                    if dateOverride != .automatic {
                        Button("Datum aus dem Text erkennen") { dateOverride = .automatic }
                    }
                } label: {
                    Label(dateText, systemImage: "calendar")
                }
                .accessibilityLabel("Fälligkeit")
                .accessibilityValue(dateText)
                Picker("Projekt", selection: $project) {
                    Text("Ohne Projekt").tag(nil as UUID?)
                    ForEach(projects) { item in Text(item.name).tag(Optional(item.id)) }
                }
            }
            if dateOverride == .manual {
                HStack {
                    DatePicker("Fällig am", selection: $manualDate,
                               displayedComponents: manualTime ? [.date, .hourAndMinute] : [.date])
                    Toggle("Mit Uhrzeit", isOn: $manualTime)
                }
            }
            if date == nil && project == nil && !invalid {
                Text("Wird im Eingang gespeichert.").foregroundStyle(Tone.muted)
            }
            HStack {
                Button("Details …") {
                    if let entry = currentEntry() { openDetails(entry) }
                }
                    .disabled(!canSave)
                Spacer()
                Button("Abbrechen") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Speichern", action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
        }
        .padding(22)
        .frame(minWidth: 375, idealWidth: 460)
        .background(Tone.canvas)
        .onAppear { inputFocused = true }
    }

    private func choose(_ date: Date, timed: Bool) {
        manualDate = date
        manualTime = timed
        dateOverride = .manual
    }

    private func currentEntry() -> Entry? {
        let parsed = QuickCaptureText(input, now: .now, calendar: plannerCalendar)
        let title = dateOverride == .none ? input.trimmingCharacters(in: .whitespacesAndNewlines) : parsed.title
        guard !title.isEmpty, dateOverride != .automatic || !parsed.invalid else { return nil }
        let due: Date?
        let timed: Bool
        switch dateOverride {
        case .automatic: (due, timed) = (parsed.date, parsed.timed)
        case .none: (due, timed) = (nil, false)
        case .manual: (due, timed) = (manualDate, manualTime)
        }
        return Entry(title: title, due: timed ? due : due.map { plannerCalendar.startOfDay(for: $0) },
                     timed: timed, project: project)
    }

    private func submit() {
        guard !submitted, let entry = currentEntry() else { return }
        submitted = true
        if save(entry) { dismiss() }
        else { submitted = false }
    }
}
