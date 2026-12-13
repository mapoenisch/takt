import CryptoKit
import EventKit
import SwiftUI

@MainActor
final class AppleSources: ObservableObject {
    struct List: Identifiable {
        let id: String
        let name: String
    }

    @Published private(set) var calendars: [List] = []
    @Published private(set) var reminderLists: [List] = []
    @Published private(set) var events: [Entry] = []
    @Published private(set) var calendarIDs: Set<String>
    @Published private var hiddenCalendarIDs: Set<UUID> = []
    @Published var importing = false
    @Published var message: String?

    private let eventStore = EKEventStore()
    private var referenceDay = Date.now
    private var loadedYear: Date?
    private var queryID = UUID()
    private var query: Task<Void, Never>?

    init() {
        calendarIDs = Set(UserDefaults.standard.stringArray(forKey: "takt.appleCalendarIDs") ?? [])
    }

    var layers: [CalendarLayer] {
        calendars.filter { calendarIDs.contains($0.id) }.map {
            let id = Self.identifier("calendar:\($0.id)")
            return CalendarLayer(id: id, name: $0.name, color: 2, visible: !hiddenCalendarIDs.contains(id), kind: .external)
        }
    }

    func connectCalendar() async {
        await connect(.event)
    }

    func connectReminders() async {
        await connect(.reminder)
    }

    private func connect(_ entity: EKEntityType) async {
        do {
            let granted: Bool
            switch entity {
            case .event: granted = try await eventStore.requestFullAccessToEvents()
            case .reminder: granted = try await eventStore.requestFullAccessToReminders()
            @unknown default: return
            }
            guard granted else {
                message = "Der Zugriff ist aus. Du kannst ihn in den macOS-Datenschutzeinstellungen erlauben."
                return
            }
            message = nil
            refresh(around: referenceDay, force: true)
        } catch {
            message = "macOS konnte den Zugriff nicht einrichten. \(error.localizedDescription)"
        }
    }

    func setCalendar(_ id: String, visible: Bool) {
        if visible { calendarIDs.insert(id) }
        else { calendarIDs.remove(id) }
        UserDefaults.standard.set(calendarIDs.sorted(), forKey: "takt.appleCalendarIDs")
        refresh(around: referenceDay, force: true)
    }

    func setLayerVisible(_ id: UUID, visible: Bool) {
        if visible { hiddenCalendarIDs.remove(id) }
        else { hiddenCalendarIDs.insert(id) }
    }

    func refresh(around day: Date, force: Bool = false) {
        referenceDay = day
        if EKEventStore.authorizationStatus(for: .reminder) == .fullAccess {
            reminderLists = lists(for: .reminder)
        } else {
            reminderLists = []
        }
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            calendars = []
            events = []
            loadedYear = nil
            queryID = UUID()
            query?.cancel()
            return
        }
        calendars = lists(for: .event)
        let chosen = eventStore.calendars(for: .event).filter { calendarIDs.contains($0.calendarIdentifier) }
        guard !chosen.isEmpty,
              let year = plannerCalendar.dateInterval(of: .year, for: day),
              let start = plannerCalendar.date(byAdding: .month, value: -1, to: year.start),
              let end = plannerCalendar.date(byAdding: .month, value: 1, to: year.end) else {
            events = []
            loadedYear = nil
            queryID = UUID()
            query?.cancel()
            return
        }
        guard force || loadedYear != year.start else { return }
        let includedIDs = Set(chosen.map(\.calendarIdentifier))
        let currentLayers = Set(layers.map(\.id))
        events = events.filter { item in item.event?.calendarID.map { currentLayers.contains($0) } ?? false }
        loadedYear = year.start
        let id = UUID()
        queryID = id
        query?.cancel()
        query = Task {
            let result = await Task.detached(priority: .utility) {
                let reader = EKEventStore()
                let calendars = reader.calendars(for: .event).filter { includedIDs.contains($0.calendarIdentifier) }
                guard !calendars.isEmpty else { return [Entry]() }
                let predicate = reader.predicateForEvents(withStart: start, end: end, calendars: calendars)
                return reader.events(matching: predicate).compactMap(Self.entry)
            }.value
            guard !Task.isCancelled, queryID == id else { return }
            events = result
        }
    }

    private func lists(for entity: EKEntityType) -> [List] {
        eventStore.calendars(for: entity).map { List(id: $0.calendarIdentifier, name: $0.title) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func importReminders(from id: String, into planner: PlannerStore) async {
        guard !planner.isDemo, !importing, EKEventStore.authorizationStatus(for: .reminder) == .fullAccess,
              let list = eventStore.calendar(withIdentifier: id) else { return }
        importing = true
        defer { importing = false }
        let predicate = eventStore.predicateForReminders(in: [list])
        let entries: [Entry]? = await withCheckedContinuation { continuation in
            _ = eventStore.fetchReminders(matching: predicate) { reminders in
                continuation.resume(returning: reminders?.compactMap { reminder in
                    guard !reminder.isCompleted, let title = reminder.title, !title.isEmpty else { return nil }
                    let parts = reminder.dueDateComponents
                    let due = parts.flatMap { ($0.calendar ?? plannerCalendar).date(from: $0) }
                    let external = reminder.calendarItemExternalIdentifier ?? reminder.calendarItemIdentifier
                    let id = Self.identifier("reminder:\(external)")
                    return Entry(id: id, title: title, notes: reminder.notes ?? "", due: due,
                                 timed: parts?.hour != nil, priority: (1...4).contains(reminder.priority) ? .high : .normal,
                                 origin: Origin(label: "Apple Erinnerungen", title: title, evidence: title))
                })
            }
        }
        guard let entries else {
            message = "Die Erinnerungen konnten nicht gelesen werden."
            return
        }
        var known = Set(planner.entries.map(\.id))
        let fresh = entries.filter { known.insert($0.id).inserted }
        guard !fresh.isEmpty else { message = "Keine neuen Erinnerungen in dieser Liste."; return }
        if planner.recorded("Erinnerungen übernehmen", { $0.entries += fresh }) {
            message = fresh.count == 1 ? "Eine Erinnerung übernommen." : "\(fresh.count) Erinnerungen übernommen."
        }
    }

    nonisolated private static func entry(_ event: EKEvent) -> Entry? {
        guard event.status != .canceled, let start = event.startDate, let end = event.endDate else { return nil }
        let layer = identifier("calendar:\(event.calendar.calendarIdentifier)")
        let eventID = event.eventIdentifier ?? event.calendarItemIdentifier
        let id = identifier("event:\(layer):\(eventID):\(start.timeIntervalSinceReferenceDate)")
        let due = event.isAllDay ? CalendarEngine.moveDay(start, from: .current, to: plannerCalendar) : start
        let finish = event.isAllDay ? CalendarEngine.moveDay(end, from: .current, to: plannerCalendar) : end
        return Entry(id: id, title: event.title ?? "Termin", kind: .appointment, due: due, timed: !event.isAllDay,
                     event: CalendarEventData(end: finish, calendarID: layer, place: event.location,
                                              availability: event.availability == .free ? .free : .busy))
    }

    nonisolated private static func identifier(_ value: String) -> UUID {
        let bytes = Array(SHA256.hash(data: Data(value.utf8)).prefix(16))
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}

struct AppleSourcesSettings: View {
    @ObservedObject var apple: AppleSources
    @ObservedObject var planner: PlannerStore
    @State private var reminderList: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Apple Kalender").font(.headline).accessibilityAddTraits(.isHeader)
            Text("Ausgewählte Kalender erscheinen schreibgeschützt als Belegung in Takt.")
                .foregroundStyle(Tone.muted)
            Button("Kalenderzugriff einrichten") { Task { await apple.connectCalendar() } }
                .buttonStyle(ActionStyle(compact: true))
            ForEach(apple.calendars) { list in
                Toggle(list.name, isOn: Binding(get: { apple.calendarIDs.contains(list.id) },
                                               set: { apple.setCalendar(list.id, visible: $0) }))
            }
            Divider().padding(.vertical, 4)
            Text("Apple Erinnerungen").font(.headline).accessibilityAddTraits(.isHeader)
            Text("Für unterwegs kannst du auf dem iPhone eine eigene Erinnerungen-Liste nutzen und offene Einträge hier übernehmen.")
                .foregroundStyle(Tone.muted).fixedSize(horizontal: false, vertical: true)
            Button("Zugriff auf Erinnerungen einrichten") { Task { await apple.connectReminders() } }
                .buttonStyle(ActionStyle(compact: true))
            if !apple.reminderLists.isEmpty {
                Picker("Liste", selection: $reminderList) {
                    Text("Liste auswählen").tag(nil as String?)
                    ForEach(apple.reminderLists) { Text($0.name).tag(Optional($0.id)) }
                }
                Button("Offene Erinnerungen übernehmen") {
                    guard let reminderList else { return }
                    Task { await apple.importReminders(from: reminderList, into: planner) }
                }
                .buttonStyle(ActionStyle(compact: true))
                .disabled(reminderList == nil || apple.importing || planner.isDemo)
            }
            if let message = apple.message { Text(message).foregroundStyle(Tone.muted) }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(Tone.panel, in: RoundedRectangle(cornerRadius: Radius.card))
    }
}
