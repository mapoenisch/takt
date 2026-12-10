import SwiftUI
import UniformTypeIdentifiers

struct TaskCalendarDrop: Codable, Transferable {
    let taskID: UUID

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: UTType(exportedAs: "de.marcpoenisch.takt.task"))
    }
}

struct TaskPlanRequest: Identifiable {
    let task: Entry
    let start: Date
    var id: UUID { task.id }
}

struct TaskPlanView: View {
    let task: Entry
    let entries: [Entry]
    let layers: [CalendarLayer]
    let preferences: CalendarPreferences
    let save: (Date, Int) -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var date: Date
    @State private var duration: Int

    init(request: TaskPlanRequest, entries: [Entry], layers: [CalendarLayer],
         preferences: CalendarPreferences, save: @escaping (Date, Int) -> Bool) {
        task = request.task
        self.entries = entries
        self.layers = layers
        self.preferences = preferences
        self.save = save
        _date = State(initialValue: request.start)
        _duration = State(initialValue: min(720, max(5, request.task.suggestedWorkDuration)))
    }

    var body: some View {
        let period = DateInterval(start: date, duration: Double(duration) * 60)
        let blockers = CalendarEngine.occurrences(in: period, entries: entries.filter { item in
            guard item.id != task.id else { return false }
            if item.kind == .task { return item.workBlock != nil }
            return item.event?.availability != .free && item.event?.status != .declined
        }, layers: layers.filter { $0.kind != .holidays }.map { layer in
            var visible = layer
            visible.visible = true
            return visible
        }, preferences: preferences).filter { !$0.isDeadline && $0.start < period.end && $0.end > period.start }
        VStack(alignment: .leading, spacing: 14) {
            Text("Arbeitszeit einplanen").font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text(task.title).font(.headline)
            DatePicker("Beginn", selection: $date)
            Stepper("Dauer: \(duration) Minuten", value: $duration, in: 5...720, step: 5)
            if let due = task.due {
                Text("Frist: \(displayDate(due, task.timed ? "d. MMM yyyy, HH:mm" : "d. MMM yyyy"))")
                    .foregroundStyle(Tone.muted)
            }
            if !blockers.isEmpty {
                Label("Das Zeitfenster überschneidet sich mit \(blockers.count) Einträgen.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Tone.ochre)
                ForEach(blockers.prefix(3)) { Text($0.entry.title).lineLimit(1) }
            }
            HStack {
                Spacer()
                Button("Abbrechen") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Einplanen") { if save(date, duration) { dismiss() } }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(minWidth: 350, idealWidth: 430)
        .background(Tone.canvas)
        .environment(\.calendar, preferences.calendar)
        .environment(\.timeZone, preferences.calendar.timeZone)
    }
}
