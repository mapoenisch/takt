import SwiftUI

struct EventFields: View {
    @Binding var entry: Entry
    var layers: [CalendarLayer]
    var preferences: CalendarPreferences

    private var calendar: Calendar { preferences.calendar }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Kalender", selection: calendarID) {
                ForEach(layers.filter(\.acceptsEvents)) { layer in
                    Label(layer.name, systemImage: "calendar").tag(layer.id)
                }
            }
            if entry.due != nil {
                Toggle("Ganztägig", isOn: Binding(get: { !entry.timed }, set: changeAllDay))
                DatePicker("Beginn", selection: start, displayedComponents: components)
                DatePicker(entry.timed ? "Ende" : "Letzter Tag", selection: end, in: start.wrappedValue...,
                           displayedComponents: components)
                if entry.event?.recurrenceSpec != nil {
                    Text("Importierte Wiederholungsregel").font(.system(size: TextSize.caption)).foregroundStyle(Tone.muted)
                }
                Picker("Wiederholung", selection: repeats) {
                    ForEach(RepeatRule.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                if entry.recurrence != .none {
                    Toggle("Enddatum der Wiederholung", isOn: hasRepeatEnd)
                    if entry.event?.repeatUntil != nil {
                        DatePicker("Letzte Wiederholung bis", selection: repeatEnd,
                                   in: calendar.startOfDay(for: start.wrappedValue)..., displayedComponents: .date)
                    }
                }
                Picker("Erinnerung", selection: reminder) {
                    Text("Keine").tag(-1)
                    Text("Zum Beginn").tag(0)
                    ForEach([5, 10, 15, 30, 60, 120, 1440, 10080], id: \.self) {
                        Text($0 == 1440 ? "1 Tag vorher" : $0 == 10080 ? "1 Woche vorher" : "\($0) Min. vorher").tag($0)
                    }
                    if let custom = entry.event?.reminderMinutes, ![0, 5, 10, 15, 30, 60, 120, 1440, 10080].contains(custom) {
                        Text("\(custom) Min. vorher").tag(custom)
                    }
                }
                if entry.event?.reminderMinutes != nil && preferences.remindersEnabled != true {
                    Text("Aktiviere für Mitteilungen die Erinnerungen unter Einstellungen → Allgemein.")
                        .font(.system(size: TextSize.caption)).foregroundStyle(Tone.muted)
                }
            }
            TextField("Ort oder Adresse", text: stringField(\.place, fallback: entry.eventPlace))
                .textFieldStyle(.roundedBorder)
            TextField("Videolink (optional)", text: stringField(\.meetingURL))
                .textFieldStyle(.roundedBorder)
            TextField("Gäste (Name oder E-Mail)", text: attendees, axis: .vertical)
                .textFieldStyle(.roundedBorder).lineLimit(1...3)
            HStack(spacing: 14) {
                Picker("Status", selection: status) {
                    ForEach(EventStatus.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker("Verfügbarkeit", selection: availability) {
                    ForEach(EventAvailability.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            }
        }
        .environment(\.calendar, calendar)
        .environment(\.timeZone, calendar.timeZone)
    }

    private var components: DatePickerComponents { entry.timed ? [.date, .hourAndMinute] : [.date] }

    private func changeAllDay(_ allDay: Bool) {
        let displayedStart = start.wrappedValue
        let displayedEnd = end.wrappedValue
        entry.timed = !allDay
        if allDay {
            let from = calendar.startOfDay(for: displayedStart)
            let to = calendar.startOfDay(for: max(displayedStart, displayedEnd.addingTimeInterval(-1)))
            entry.due = storeDay(from)
            entry.event = changedEvent {
                $0.end = plannerCalendar.date(byAdding: .day, value: 1, to: storeDay(to))
            }
        } else {
            let from = calendar.date(bySettingHour: max(0, min(23, preferences.startHour)), minute: 0, second: 0,
                                     of: displayedStart) ?? displayedStart
            entry.due = from
            entry.event = changedEvent { $0.end = from.addingTimeInterval(3600) }
        }
    }

    private var start: Binding<Date> {
        Binding(get: {
            let date = entry.due ?? .now
            return entry.timed ? date : showDay(date)
        }, set: { chosen in
            let previous = entry.due
            let next = entry.timed ? chosen : storeDay(chosen)
            if let previous, entry.event?.end != nil {
                let storage = entry.timed ? calendar : plannerCalendar
                if let oldEnd = entry.effectiveEnd(calendar: storage) {
                    if entry.timed {
                        entry.event = changedEvent { $0.end = next.addingTimeInterval(max(60, oldEnd.timeIntervalSince(previous))) }
                    } else {
                        let span = max(1, plannerCalendar.dateComponents([.day], from: previous, to: oldEnd).day ?? 1)
                        entry.event = changedEvent { $0.end = plannerCalendar.date(byAdding: .day, value: span, to: next) }
                    }
                }
            }
            entry.due = next
        })
    }

    private var end: Binding<Date> {
        Binding(get: {
            let date = entry.effectiveEnd(calendar: entry.timed ? calendar : plannerCalendar) ?? (entry.due ?? .now)
            if entry.timed { return date }
            let inclusive = plannerCalendar.date(byAdding: .day, value: -1, to: date) ?? date
            return showDay(inclusive)
        }, set: { date in
            let from = entry.due ?? .now
            let through = entry.timed ? max(date, from.addingTimeInterval(60))
                : plannerCalendar.date(byAdding: .day, value: 1, to: max(storeDay(date), from)) ?? from
            entry.event = changedEvent { $0.end = through }
        })
    }

    private var repeats: Binding<RepeatRule> {
        Binding(get: { entry.recurrence }, set: {
            entry.recurrence = $0
            let removeEnd = $0 == .none
            entry.event = changedEvent { event in
                event.recurrenceSpec = nil
                if removeEnd { event.repeatUntil = nil }
            }
        })
    }

    private var hasRepeatEnd: Binding<Bool> {
        Binding(get: { entry.event?.repeatUntil != nil }, set: { enabled in
            let date = enabled ? inclusiveEnd(Date.now > start.wrappedValue ? .now : start.wrappedValue) : nil
            entry.event = changedEvent { $0.repeatUntil = date }
        })
    }

    private var repeatEnd: Binding<Date> {
        Binding(get: { entry.event?.repeatUntil ?? .now }, set: { chosen in
            let limit = inclusiveEnd(chosen)
            entry.event = changedEvent { $0.repeatUntil = limit }
        })
    }

    private func inclusiveEnd(_ date: Date) -> Date {
        let day = calendar.startOfDay(for: date)
        return (calendar.date(byAdding: .day, value: 1, to: day) ?? day).addingTimeInterval(-1)
    }

    private var calendarID: Binding<UUID> {
        Binding(get: { entry.event?.calendarID ?? CalendarLayer.mainID }, set: { value in
            entry.event = changedEvent { $0.calendarID = value }
        })
    }

    private var reminder: Binding<Int> {
        Binding(get: { entry.event?.reminderMinutes ?? -1 }, set: { value in
            entry.event = changedEvent { $0.reminderMinutes = value < 0 ? nil : value }
        })
    }

    private var status: Binding<EventStatus> {
        Binding(get: { entry.event?.status ?? .confirmed }, set: { value in entry.event = changedEvent { $0.status = value } })
    }

    private var availability: Binding<EventAvailability> {
        Binding(get: { entry.event?.availability ?? .busy }, set: { value in entry.event = changedEvent { $0.availability = value } })
    }

    private var attendees: Binding<String> {
        Binding(get: { (entry.event?.guests ?? []).joined(separator: ", ") }, set: { value in
            let contacts = value.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isNewline })
                .map { String($0.trimmingCharacters(in: .whitespaces).prefix(180)) }.filter { !$0.isEmpty }
            entry.event = changedEvent { $0.guests = Array(contacts.prefix(50)) }
        })
    }

    private func stringField(_ field: WritableKeyPath<CalendarEventData, String?>, fallback: String? = nil) -> Binding<String> {
        Binding(get: { entry.event?[keyPath: field] ?? fallback ?? "" }, set: { value in
            entry.event = changedEvent { $0[keyPath: field] = String(value.prefix(500)) }
        })
    }

    private func changedEvent(_ mutate: (inout CalendarEventData) -> Void) -> CalendarEventData {
        var event = entry.event ?? CalendarEventData()
        mutate(&event)
        return event
    }

    private func storeDay(_ date: Date) -> Date { CalendarEngine.moveDay(date, from: calendar, to: plannerCalendar) }
    private func showDay(_ date: Date) -> Date { CalendarEngine.moveDay(date, from: plannerCalendar, to: calendar) }
}

struct ReadOnlyEvent: View {
    var occurrence: CalendarOccurrence
    var layer: CalendarLayer?
    var preferences: CalendarPreferences
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        let entry = occurrence.entry
        VStack(alignment: .leading, spacing: 13) {
            Label(layer?.name ?? "Kalender", systemImage: "calendar").foregroundStyle(Tone.muted)
            Text(entry.title).font(.system(size: TextSize.display, weight: .semibold)).textSelection(.enabled)
            Label(dateLabel, systemImage: "clock")
            if let place = entry.eventPlace, !place.isEmpty { Label(place, systemImage: "mappin").textSelection(.enabled) }
            if let guests = entry.event?.guests, !guests.isEmpty { Label(guests.joined(separator: ", "), systemImage: "person.2") }
            if let link = entry.event?.meetingURL, let url = ProjectConnection.safeURL(link) {
                Button("Besprechungslink öffnen") { openURL(url) }
            }
            if !entry.notes.isEmpty { ScrollView { Text(entry.notes).textSelection(.enabled) }.frame(maxHeight: 180) }
            HStack { Spacer(); Button("Schließen") { dismiss() }.keyboardShortcut(.defaultAction) }
        }.padding(23).frame(width: 460).background(Tone.canvas).foregroundStyle(Tone.ink)
    }

    private var dateLabel: String {
        let formatter = DateFormatter()
        formatter.locale = german
        formatter.timeZone = preferences.calendar.timeZone
        // Lokalisierte Vorlage statt festem Muster: Reihenfolge und Satzzeichen kommen aus dem Gebietsschema.
        formatter.setLocalizedDateFormatFromTemplate("EEEEdMMMMyyyy")
        if !occurrence.entry.timed {
            let last = preferences.calendar.date(byAdding: .day, value: -1, to: occurrence.end) ?? occurrence.start
            let start = formatter.string(from: occurrence.start)
            if preferences.calendar.isDate(last, inSameDayAs: occurrence.start) { return start + " · Ganztägig" }
            return start + " – " + formatter.string(from: last)
        }
        formatter.setLocalizedDateFormatFromTemplate("EEEEdMMMMyyyyHHmm")
        return formatter.string(from: occurrence.start) + " – " + formatter.string(from: occurrence.end)
    }
}
