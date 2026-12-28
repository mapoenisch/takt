import SwiftUI

struct CalendarWorkspaceView: View {
    let entries: [Entry]
    let layers: [CalendarLayer]
    let preferences: CalendarPreferences
    @Binding var selection: Date
    let changePreferences: (CalendarPreferences) -> Void
    let setLayerVisible: (UUID, Bool) -> Void
    let create: (Date, Bool) -> Void
    let edit: (Entry) -> Void
    let openSettings: () -> Void
    var openCalendars: (() -> Void)? = nil
    var editOccurrence: ((CalendarOccurrence) -> Void)? = nil
    var tasksToPlan: [Entry] = []
    var planTask: ((UUID, Date?) -> Bool)? = nil

    @State private var miniMonth: Date?
    @State private var showSidebar = false
    @State private var showPeople = false
    @State private var peopleQuery = ""
    @State private var person: String?
    @State private var showTaskTray = false
    private var calendar: Calendar { preferences.calendar }
    private var range: CalendarDateRange { CalendarDateRange(selection: selection, preferences: preferences) }

    var body: some View {
        GeometryReader { geometry in
            let inlineSidebar = geometry.size.width >= 930
            let period = range
            let occurrences = visibleOccurrences(in: period.interval)
            VStack(spacing: 0) {
                toolbar(period, inlineSidebar: inlineSidebar, compact: geometry.size.width < 580 * TextSize.factor)
                Rectangle().fill(Tone.line).frame(height: 1)
                if planTask != nil { taskTray }
                HStack(spacing: 0) {
                    if inlineSidebar {
                        navigator
                            .frame(width: 212)
                            .background(Tone.panel)
                        Rectangle().fill(Tone.line).frame(width: 1)
                    }
                    content(period, occurrences: occurrences)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .background(Tone.canvas)
        .onChange(of: selection) { _, selected in miniMonth = selected }
        .onChange(of: entries) { _, _ in
            if let person, !people.contains(where: { $0.caseInsensitiveCompare(person) == .orderedSame }) {
                self.person = nil
            }
        }
    }

    private var taskTray: some View {
        VStack(alignment: .leading, spacing: 8) {
            DisclosureGroup("Aufgaben einplanen", isExpanded: $showTaskTray) {
                if tasksToPlan.isEmpty {
                    Text("Keine offenen Aufgaben ohne Arbeitsblock.").foregroundStyle(Tone.muted)
                } else {
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 8) {
                            ForEach(tasksToPlan) { task in
                                Button(task.title) { _ = planTask?(task.id, nil) }
                                    .buttonStyle(ActionStyle(compact: true))
                                    .draggable(TaskCalendarDrop(taskID: task.id))
                                    .help("Ins Zeitraster ziehen oder Arbeitszeit öffnen")
                            }
                        }
                    }
                    .frame(height: 31)
                }
            }
        }
        .padding(.horizontal, 15).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tone.panel)
    }

    private func toolbar(_ period: CalendarDateRange, inlineSidebar: Bool, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if compact { periodHeading(period) }
            toolbarButtons(period, inlineSidebar: inlineSidebar, compact: compact)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 11)
        .frame(minHeight: 57)
    }

    private func periodHeading(_ period: CalendarDateRange) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(periodTitle(period))
                .font(.system(size: TextSize.display, weight: .semibold)).tracking(-0.55)
                .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            if let subtitle = periodSubtitle(period) {
                Text(subtitle).font(.system(size: TextSize.caption, weight: .medium)).foregroundStyle(Tone.muted)
            }
        }
    }

    private func toolbarButtons(_ period: CalendarDateRange, inlineSidebar: Bool, compact: Bool) -> some View {
        HStack(spacing: 9) {
            if !inlineSidebar {
                Button { showSidebar.toggle() } label: { Image(systemName: "sidebar.left") }
                    .buttonStyle(ActionStyle(compact: true))
                    .help("Kalendernavigation und Kalenderliste")
                    .accessibilityLabel("Kalendernavigation und Kalenderliste öffnen")
                    .popover(isPresented: $showSidebar, arrowEdge: .bottom) {
                        navigator.frame(width: 238, height: 440).background(Tone.panel)
                    }
            }
            Button("Heute") {
                selection = calendar.startOfDay(for: .now)
                miniMonth = selection
            }
            .buttonStyle(ActionStyle(compact: true))
            HStack(spacing: 2) {
                navButton("chevron.left", label: "Vorheriger Zeitraum") { move(-1, period: period) }
                navButton("chevron.right", label: "Nächster Zeitraum") { move(1, period: period) }
            }
            if !compact { periodHeading(period) }
            Spacer(minLength: 4)
            Button {
                peopleQuery = ""
                showPeople.toggle()
            } label: {
                Label(person ?? "Personen", systemImage: person == nil ? "person" : "person.fill")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(ActionStyle(primary: person != nil, compact: true))
            .accessibilityLabel(person.map { "Personenfilter · \($0)" } ?? "Personen suchen")
            .help(person.map { "Gefiltert nach \($0)" } ?? "Personen suchen")
            .popover(isPresented: $showPeople, arrowEdge: .bottom) { peoplePicker }
            Menu {
                Picker("Ansicht", selection: Binding(get: { preferences.mode }, set: setMode)) {
                    ForEach(CalendarMode.allCases, id: \.self) { mode in
                        Text(mode == .custom ? "\(preferences.customDays) Tage" : mode.title).tag(mode)
                    }
                }
                Divider()
                Toggle("Wochenenden", isOn: preference(\.showWeekends))
                Toggle("Kalenderwochen", isOn: preference(\.showWeekNumbers))
                Toggle("Abgelehnte Termine", isOn: preference(\.showDeclined))
                Divider()
                Button("Kalendereinstellungen …", action: openSettings)
            } label: {
                Text(preferences.mode == .custom ? "\(preferences.customDays) Tage" : preferences.mode.title)
                    .fixedSize()
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Ansicht und Kalendereinstellungen")
            .accessibilityLabel("Kalenderansicht")
            Button {
                let base = calendar.startOfDay(for: selection)
                let hour = min(max(preferences.startHour, 0), 23)
                create(CalendarDateRange.date(on: base, minute: hour * 60, calendar: calendar) ?? base, true)
            } label: {
                if compact {
                    Image(systemName: "plus")
                } else {
                    Label("Termin", systemImage: "plus")
                }
            }
            .buttonStyle(ActionStyle(primary: true, compact: true))
            .accessibilityLabel("Termin erstellen")
            .help("Termin erstellen")
        }
    }

    @ViewBuilder private func content(_ period: CalendarDateRange, occurrences: [CalendarOccurrence]) -> some View {
        VStack(spacing: 0) {
            if let person {
                HStack(spacing: 8) {
                    Image(systemName: "person.fill").foregroundStyle(Tone.blue).accessibilityHidden(true)
                    Text(person).foregroundStyle(Tone.ink).lineLimit(1)
                    Button { self.person = nil } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain)
                        .foregroundStyle(Tone.muted)
                        .accessibilityLabel("Personenfilter entfernen")
                    Spacer()
                }
                .font(.system(size: TextSize.small, weight: .medium))
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Tone.wash)
            }
            switch preferences.mode {
            case .day, .week, .custom:
                CalendarTimeGrid(dates: period.dates, occurrences: occurrences, selection: selection, preferences: preferences,
                                 appearance: appearance, select: openDay, create: create, planTask: planTask)
            case .month:
                CalendarMonthGrid(weeks: period.weeks, occurrences: occurrences, selection: selection, preferences: preferences,
                                  appearance: appearance, select: openDay, create: { create($0, false) })
            case .year:
                yearGrid(period, occurrences: occurrences)
            case .agenda:
                agenda(period, occurrences: occurrences)
            }
        }
    }

    private var navigator: some View {
        let month = miniMonth ?? selection
        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(spacing: 7) {
                    HStack(spacing: 5) {
                        Text(calendarDate(month, "MMMM yyyy", calendar: calendar)).font(.system(size: TextSize.body, weight: .semibold))
                            .lineLimit(1).accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 0)
                        navButton("chevron.left", label: "Vorheriger Monat in der Datumsauswahl") { changeMiniMonth(-1) }
                        navButton("chevron.right", label: "Nächster Monat in der Datumsauswahl") { changeMiniMonth(1) }
                    }
                    CalendarMiniMonth(month: month, selection: selection, calendar: calendar, showWeekends: preferences.showWeekends,
                                      showWeekNumbers: preferences.showWeekNumbers, markedDates: []) {
                        selection = $0
                        showSidebar = false
                    }
                }
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("Kalender").font(.system(size: TextSize.small, weight: .semibold)).accessibilityAddTraits(.isHeader)
                        Spacer()
                        Button {
                            showSidebar = false
                            (openCalendars ?? openSettings)()
                        } label: {
                            Image(systemName: "slider.horizontal.3").frame(width: 24, height: 22)
                        }
                        .buttonStyle(RowStyle())
                        .help("Kalender verwalten")
                        .accessibilityLabel("Kalender verwalten")
                    }
                    ForEach(layers) { layer in
                        Toggle(isOn: Binding(get: { layer.visible }, set: { setLayerVisible(layer.id, $0) })) {
                            HStack(spacing: 7) {
                                Circle().fill(Tone.project(layer.color)).frame(width: 7, height: 7).accessibilityHidden(true)
                                Text(layer.name).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .toggleStyle(.checkbox)
                        .font(.system(size: TextSize.small))
                        .padding(.vertical, 2)
                    }
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 13)
        }
    }

    private var people: [String] {
        var unique: [String: String] = [:]
        for guest in entries.flatMap({ $0.event?.guests ?? [] }) {
            let name = guest.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { unique[name.lowercased()] = name }
        }
        return unique.values.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private var peoplePicker: some View {
        let results = people.filter { peopleQuery.isEmpty || $0.localizedStandardContains(peopleQuery) }
        return VStack(alignment: .leading, spacing: 10) {
            Text("Personen suchen").font(.system(size: TextSize.heading, weight: .semibold)).accessibilityAddTraits(.isHeader)
            TextField("Name oder E-Mail", text: $peopleQuery)
                .textFieldStyle(.roundedBorder)
            if people.isEmpty {
                Text("In deinen Terminen sind noch keine Gäste eingetragen.")
                    .foregroundStyle(Tone.muted).fixedSize(horizontal: false, vertical: true)
            } else if results.isEmpty {
                Text("Keine passenden Gäste gefunden.").foregroundStyle(Tone.muted)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(results, id: \.self) { name in
                            Button {
                                person = name
                                showPeople = false
                            } label: {
                                Label(name, systemImage: "person.crop.circle")
                                    .lineLimit(1).padding(6).frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(RowStyle(selected: person == name))
                        }
                    }
                }.frame(height: min(CGFloat(results.count) * 28, 230))
            }
            if person != nil {
                Button("Personenfilter entfernen") {
                    person = nil
                    showPeople = false
                }
                .buttonStyle(ActionStyle(compact: true))
            }
        }
        .font(.system(size: TextSize.small))
        .padding(14).frame(width: 270)
        .background(Tone.panel)
    }

    private func yearGrid(_ period: CalendarDateRange, occurrences: [CalendarOccurrence]) -> some View {
        let months = (0..<12).compactMap { calendar.date(byAdding: .month, value: $0, to: period.interval.start) }
        let marks = Set(occurrences.flatMap { occurrence in
            let start = max(period.interval.start, calendar.startOfDay(for: occurrence.start))
            let end = min(period.interval.end, max(occurrence.end, occurrence.start.addingTimeInterval(1)))
            guard end >= start else { return [Date]() }
            return CalendarDateRange.days(in: DateInterval(start: start, end: end), calendar: calendar)
        })
        return ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 172, maximum: 260), spacing: 16, alignment: .top)], spacing: 16) {
                ForEach(months, id: \.self) { month in
                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            selection = calendar.startOfDay(for: month)
                            setMode(.month)
                        } label: {
                            Text(calendarDate(month, "MMMM", calendar: calendar))
                                .font(.system(size: TextSize.heading, weight: .semibold))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 3)
                                .padding(.horizontal, 4)
                        }
                        .buttonStyle(RowStyle())
                        .accessibilityHint("Öffnet die Monatsansicht")
                        CalendarMiniMonth(month: month, selection: selection, calendar: calendar, showWeekends: preferences.showWeekends,
                                          showWeekNumbers: preferences.showWeekNumbers, markedDates: marks, select: openDay)
                    }
                    .padding(10)
                    .background(Tone.raised, in: RoundedRectangle(cornerRadius: Radius.card))
                    .overlay { RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Tone.line).allowsHitTesting(false) }
                }
            }
            .padding(17)
        }
    }

    private func agenda(_ period: CalendarDateRange, occurrences: [CalendarOccurrence]) -> some View {
        let days = period.dates.compactMap { day -> (Date, [CalendarOccurrence])? in
            let items = CalendarDateRange.dayOccurrences(occurrences, date: day, calendar: calendar)
            return items.isEmpty ? nil : (day, items)
        }
        return ScrollView {
            if days.isEmpty {
                VStack(alignment: .leading, spacing: 9) {
                    Text("Keine Einträge im Zeitraum").font(.system(size: TextSize.title, weight: .semibold))
                    Button("Termin hinzufügen") { create(selection, false) }.buttonStyle(ActionStyle(compact: true))
                }
                .padding(25).frame(maxWidth: .infinity, alignment: .leading)
            } else {
                LazyVStack(alignment: .leading, spacing: 13) {
                    ForEach(days, id: \.0) { day, items in
                        VStack(alignment: .leading, spacing: 3) {
                            Button { openDay(day) } label: {
                                Text(calendarDate(day, "EEEE, d. MMMM", calendar: calendar))
                                    .font(.system(size: TextSize.heading, weight: .semibold))
                                    .foregroundStyle(calendar.isDateInToday(day) ? Tone.blue : Tone.ink)
                                    .padding(.horizontal, 7).padding(.vertical, 6)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(RowStyle())
                            .accessibilityAddTraits(.isHeader)
                            ForEach(items) { occurrence in
                                Button { appearance.open(occurrence) } label: {
                                    agendaRow(occurrence, day: day)
                                }
                                .buttonStyle(RowStyle())
                            }
                        }
                    }
                }
                .padding(17)
            }
        }
    }

    private func agendaRow(_ occurrence: CalendarOccurrence, day: Date) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Text(occurrence.isTimed ? calendarTimeRange(occurrence, day: day, calendar: calendar) : occurrence.isDeadline ? "Frist" : "Ganztägig")
                .font(.system(size: TextSize.caption, weight: .medium, design: .monospaced))
                .foregroundStyle(Tone.muted)
                .frame(width: 104, alignment: .leading)
            Circle().fill(appearance.color(occurrence.entry)).frame(width: 7, height: 7)
                .accessibilityHidden(true)
            Image(systemName: occurrence.entry.kind.symbol).foregroundStyle(Tone.muted).accessibilityHidden(true)
            Text(occurrence.entry.title)
                .font(.system(size: TextSize.body, weight: .semibold)).strikethrough(occurrence.entry.completed != nil)
            if let place = occurrence.entry.eventPlace, !place.isEmpty {
                Text(place).font(.system(size: TextSize.small)).foregroundStyle(Tone.muted).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 7)
        .contentShape(Rectangle())
    }

    private var appearance: CalendarEntryAppearance {
        CalendarEntryAppearance(layers: layers, edit: edit, editOccurrence: editOccurrence)
    }

    private func visibleOccurrences(in interval: DateInterval) -> [CalendarOccurrence] {
        let all = CalendarEngine.occurrences(in: interval, entries: entries, layers: layers, preferences: preferences)
        guard let person else { return all }
        return all.filter { occurrence in
            occurrence.entry.event?.guests.contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(person) == .orderedSame
            } == true
        }
    }

    private func setMode(_ mode: CalendarMode) {
        var updated = preferences
        updated.mode = mode
        changePreferences(updated)
    }

    private func preference(_ keyPath: WritableKeyPath<CalendarPreferences, Bool>) -> Binding<Bool> {
        Binding(get: { preferences[keyPath: keyPath] }, set: { value in
            var updated = preferences
            updated[keyPath: keyPath] = value
            changePreferences(updated)
        })
    }

    private func openDay(_ day: Date) {
        selection = day
        setMode(.day)
    }

    private func changeMiniMonth(_ step: Int) {
        miniMonth = calendar.date(byAdding: .month, value: step, to: miniMonth ?? selection)
    }

    private func move(_ step: Int, period: CalendarDateRange) {
        if preferences.mode == .custom && !preferences.showWeekends {
            var next = period.dates.first ?? selection
            var remaining = period.dates.count
            while remaining > 0 {
                guard let day = calendar.date(byAdding: .day, value: step, to: next) else { return }
                next = day
                if !calendar.isDateInWeekend(day) { remaining -= 1 }
            }
            selection = next
            return
        }
        let offset: (Calendar.Component, Int)
        switch preferences.mode {
        case .day: offset = (.day, 1)
        case .week: offset = (.weekOfYear, 1)
        case .month: offset = (.month, 1)
        case .year: offset = (.year, 1)
        case .agenda: offset = (.day, 30)
        case .custom: offset = (.day, period.dates.count)
        }
        if let next = calendar.date(byAdding: offset.0, value: offset.1 * step, to: selection) {
            selection = calendar.startOfDay(for: next)
        }
    }

    private func periodTitle(_ period: CalendarDateRange) -> String {
        switch preferences.mode {
        case .day: calendarDate(selection, "EEEE, d. MMMM", calendar: calendar)
        case .week, .custom, .agenda: periodDateLabel(period)
        case .month: calendarDate(selection, "MMMM yyyy", calendar: calendar)
        case .year: calendarDate(selection, "yyyy", calendar: calendar)
        }
    }

    private func periodSubtitle(_ period: CalendarDateRange) -> String? {
        switch preferences.mode {
        case .day:
            var details = [calendarDate(selection, "yyyy", calendar: calendar)]
            if preferences.showWeekNumbers { details.append("KW \(calendar.component(.weekOfYear, from: selection))") }
            if let alt = calendarAlternateDate(selection, preferences: preferences) { details.append(alt) }
            return details.joined(separator: " · ")
        case .week, .custom:
            guard preferences.showWeekNumbers else { return nil }
            let start = calendar.component(.weekOfYear, from: period.interval.start)
            let end = calendar.component(.weekOfYear, from: period.interval.end.addingTimeInterval(-1))
            return start == end ? "KW \(start)" : "KW \(start)–\(end)"
        case .month, .year, .agenda:
            return nil
        }
    }

    private func periodDateLabel(_ period: CalendarDateRange) -> String {
        let start = period.interval.start
        let end = period.interval.end.addingTimeInterval(-1)
        let sameYear = calendar.isDate(start, equalTo: end, toGranularity: .year)
        let sameMonth = calendar.isDate(start, equalTo: end, toGranularity: .month)
        let first = calendarDate(start, sameMonth ? "d." : sameYear ? "d. MMM" : "d. MMM yyyy", calendar: calendar)
        return "\(first) – \(calendarDate(end, "d. MMM yyyy", calendar: calendar))"
    }
}

private struct CalendarEntryAppearance {
    let layers: [CalendarLayer]
    let edit: (Entry) -> Void
    let editOccurrence: ((CalendarOccurrence) -> Void)?

    func color(_ entry: Entry) -> Color {
        let index = layers.first { $0.id == CalendarEngine.layerID(for: entry) }?.color ?? 0
        return Tone.project(index)
    }

    func open(_ occurrence: CalendarOccurrence) {
        if let editOccurrence { editOccurrence(occurrence) }
        else { edit(occurrence.entry) }
    }
}

private func navButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Image(systemName: symbol).font(.system(size: TextSize.caption, weight: .semibold))
            .frame(width: 24, height: 25)
    }
    .buttonStyle(RowStyle())
    .foregroundStyle(Tone.ink)
    .help(label)
    .accessibilityLabel(label)
}

private let calendarDateFormatters: NSCache<NSString, DateFormatter> = {
    let cache = NSCache<NSString, DateFormatter>()
    cache.countLimit = 64
    return cache
}()

private func calendarDate(_ date: Date, _ format: String, calendar: Calendar) -> String {
    let key = "\(calendar.identifier)|\(calendar.timeZone.identifier)|\(format)" as NSString
    if let formatter = calendarDateFormatters.object(forKey: key) { return formatter.string(from: date) }
    let formatter = DateFormatter()
    formatter.locale = german
    formatter.calendar = calendar
    formatter.timeZone = calendar.timeZone
    formatter.dateFormat = format
    calendarDateFormatters.setObject(formatter, forKey: key)
    return formatter.string(from: date)
}

private func calendarAlternateDate(_ date: Date, preferences: CalendarPreferences, compact: Bool = false) -> String? {
    let identifier: Calendar.Identifier
    switch preferences.alternateCalendar {
    case "hebrew": identifier = .hebrew
    case "islamic": identifier = .islamic
    case "chinese": identifier = .chinese
    case "buddhist": identifier = .buddhist
    default: return nil
    }
    var calendar = Calendar(identifier: identifier)
    calendar.timeZone = preferences.calendar.timeZone
    return calendarDate(date, compact ? "d. MMM" : "d. MMM yyyy", calendar: calendar)
}

private func calendarTimeRange(_ occurrence: CalendarOccurrence, day: Date, calendar: Calendar) -> String {
    if occurrence.isDeadline {
        return "Frist \(calendarDate(occurrence.start, "HH:mm", calendar: calendar))"
    }
    let start = occurrence.start < day ? "00:00" : calendarDate(occurrence.start, "HH:mm", calendar: calendar)
    let next = CalendarDateRange.nextDay(day, calendar: calendar)
    let end = occurrence.end >= next ? "24:00" : calendarDate(occurrence.end, "HH:mm", calendar: calendar)
    return "\(start)–\(end)"
}

private struct CalendarMiniMonth: View {
    let month: Date
    let selection: Date
    let calendar: Calendar
    let showWeekends: Bool
    let showWeekNumbers: Bool
    let markedDates: Set<Date>
    let select: (Date) -> Void

    var body: some View {
        let weeks = CalendarDateRange.monthWeeks(for: month, calendar: calendar, showWeekends: showWeekends)
        let columns = Array(repeating: GridItem(.flexible(minimum: 13), spacing: 1),
                            count: (weeks.first?.count ?? 7) + (showWeekNumbers ? 1 : 0))
        LazyVGrid(columns: columns, spacing: 2) {
            if showWeekNumbers {
                Text("KW").font(.system(size: TextSize.micro, weight: .semibold)).foregroundStyle(Tone.muted)
                    .accessibilityLabel("Kalenderwoche")
            }
            ForEach(weeks.first ?? [], id: \.self) { date in
                Text(calendarDate(date, "EE", calendar: calendar).prefix(2))
                    .font(.system(size: TextSize.micro, weight: .semibold)).foregroundStyle(Tone.muted)
            }
            ForEach(weeks, id: \.self) { week in
                if showWeekNumbers, let first = week.first {
                    Text("\(calendar.component(.weekOfYear, from: first))")
                        .font(.system(size: TextSize.micro).monospacedDigit()).foregroundStyle(Tone.muted)
                }
                ForEach(week, id: \.self) { date in
                    dayButton(date)
                }
            }
        }
    }

    private func dayButton(_ date: Date) -> some View {
        let selected = calendar.isDate(date, inSameDayAs: selection)
        let today = calendar.isDateInToday(date)
        let inMonth = calendar.isDate(date, equalTo: month, toGranularity: .month)
        return Button { select(date) } label: {
            Text(calendarDate(date, "d", calendar: calendar))
                .font(.system(size: TextSize.micro, weight: selected || today ? .semibold : .regular).monospacedDigit())
                .foregroundStyle(selected ? Tone.canvas : !inMonth ? Tone.muted
                                 : calendar.component(.weekday, from: date) == 1 ? Tone.red
                                 : today ? Tone.blue : Tone.ink)
                .frame(maxWidth: .infinity, minHeight: 22)
                .background(selected ? Tone.ink : today ? Tone.wash : .clear, in: RoundedRectangle(cornerRadius: Radius.small))
                .overlay(alignment: .bottom) {
                    if markedDates.contains(date) {
                        Rectangle().fill(selected ? Tone.canvas : Tone.ink).frame(width: 6, height: 1.5).padding(.bottom, 1)
                    }
                }
        }
        .buttonStyle(RowStyle())
        .accessibilityLabel(calendarDate(date, "EEEE, d. MMMM yyyy", calendar: calendar))
        .accessibilityValue(markedDates.contains(date) ? "Einträge vorhanden" : "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct CalendarTimeGrid: View {
    let dates: [Date]
    let occurrences: [CalendarOccurrence]
    let selection: Date
    let preferences: CalendarPreferences
    let appearance: CalendarEntryAppearance
    let select: (Date) -> Void
    let create: (Date, Bool) -> Void
    let planTask: ((UUID, Date?) -> Bool)?

    @State private var scrollerInset: CGFloat = 0
    @State private var selectedMinutes: [Date: Int] = [:]
    @FocusState private var creationFocus: Date?
    private var gutter: CGFloat { max(66, TextSize.scaled(66)) }
    private var hourHeight: CGFloat { TextSize.scaled(57) }
    private var allDayRowHeight: CGFloat { TextSize.scaled(23) }
    private var calendar: Calendar { preferences.calendar }

    var body: some View {
        GeometryReader { geometry in
            let minimumWidth = gutter + CGFloat(dates.count) * max(112, TextSize.scaled(112)) + scrollerInset
            let width = max(minimumWidth, geometry.size.width)
            let compactHeight = geometry.size.height < TextSize.scaled(260)
            if minimumWidth > geometry.size.width + 0.1 {
                VStack(spacing: 0) {
                    HStack {
                        Label("Weitere Tage seitlich", systemImage: "arrow.left.and.right")
                            .foregroundStyle(Tone.muted)
                        Spacer(minLength: 4)
                        Button { select(selection) } label: {
                            Label("Tag", systemImage: "calendar.day.timeline.left")
                        }
                        .buttonStyle(ActionStyle(compact: true))
                        .help("Tagesansicht öffnen")
                        .accessibilityLabel("Tagesansicht öffnen")
                    }
                    .font(.system(size: TextSize.caption))
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(Tone.panel)
                    ScrollView(.horizontal) { grid(width: width, compactHeight: compactHeight) }
                }
            } else {
                grid(width: width, compactHeight: compactHeight)
            }
        }
        .background(Tone.canvas)
    }

    private func grid(width: CGFloat, compactHeight: Bool) -> some View {
        let contentWidth = width - scrollerInset
        let columnWidth = (contentWidth - gutter) / CGFloat(max(dates.count, 1))
        return VStack(alignment: .leading, spacing: compactHeight ? 4 : hourHeight / 2) {
            VStack(spacing: 0) {
                dayHeaders(columnWidth: columnWidth)
                Rectangle().fill(Tone.line).frame(height: 1)
                allDayLane(columnWidth: columnWidth, compact: compactHeight)
                Rectangle().fill(Tone.line).frame(height: 1)
            }
            .frame(width: contentWidth, alignment: .leading)
            .background(Tone.raised)

            ScrollViewReader { reader in
                ScrollView(.vertical) {
                    HStack(alignment: .top, spacing: 0) {
                        hourLabels
                        ForEach(dates, id: \.self) { date in
                            dayColumn(date, width: columnWidth)
                        }
                    }
                    .padding(.top, 5)
                    .padding(.bottom, 8)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                    .onGeometryChange(for: CGFloat.self) { geometry in
                        max(0, width - geometry.size.width)
                    } action: { inset in
                        scrollerInset = inset
                    }
                }
                .defaultScrollAnchor(.top)
                .onAppear { startAtHour(reader) }
                .onChange(of: preferences.startHour) { _, _ in startAtHour(reader) }
            }
            .frame(width: width)
            .background(alignment: .leading) {
                Tone.raised.frame(width: contentWidth)
            }
            .overlay(alignment: .topLeading) {
                Rectangle().fill(Tone.line).frame(width: contentWidth, height: 1).allowsHitTesting(false)
            }
        }
    }

    private func startAtHour(_ reader: ScrollViewProxy) {
        reader.scrollTo(min(max(preferences.startHour, 0), 23), anchor: .top)
    }

    private func dayHeaders(columnWidth: CGFloat) -> some View {
        HStack(spacing: 0) {
            Text("UTC\(utcOffset)")
                .font(.system(size: TextSize.micro, weight: .medium, design: .monospaced))
                .foregroundStyle(Tone.muted)
                .frame(width: gutter, height: max(55, TextSize.scaled(55)), alignment: .center)
                .help(calendar.timeZone.identifier)
                .accessibilityLabel("Zeitzone \(calendar.timeZone.identifier)")
            ForEach(dates, id: \.self) { date in
                dayHeader(date, columnWidth: columnWidth)
            }
        }
        .background(Tone.panel)
    }

    private func dayHeader(_ date: Date, columnWidth: CGFloat) -> some View {
        let selected = calendar.isDate(date, inSameDayAs: selection)
        let today = calendar.isDateInToday(date)
        let sunday = calendar.component(.weekday, from: date) == 1
        let preferred = min(max(preferences.startHour, 0), 23) * 60
        let initial = CalendarDateRange.date(on: date, minute: preferred, calendar: calendar)
            ?? calendar.startOfDay(for: date)
        let initialTime = calendar.dateComponents([.hour, .minute], from: initial)
        let minute = selectedMinutes[date] ?? ((initialTime.hour ?? 0) * 60 + (initialTime.minute ?? 0))
        let slot = CalendarDateRange.date(on: date, minute: minute, calendar: calendar) ?? initial
        let time = calendarDate(slot, "HH:mm", calendar: calendar)

        func adjust(_ step: Int) {
            var next = minute + step
            while (0..<1440).contains(next) {
                if CalendarDateRange.date(on: date, minute: next, calendar: calendar) != nil {
                    selectedMinutes[date] = next
                    return
                }
                next += step
            }
        }

        return HStack(spacing: 0) {
            Button { select(date) } label: {
                HStack(alignment: .lastTextBaseline, spacing: 6) {
                    Text(calendarDate(date, "d", calendar: calendar))
                        .font(Print.dayNumber(30).monospacedDigit())
                        .foregroundStyle(today ? Tone.canvas : sunday ? Tone.red : selected ? Tone.blue : Tone.ink)
                        .frame(minWidth: 34, minHeight: 40)
                        .background(today ? Tone.ink : .clear, in: RoundedRectangle(cornerRadius: Radius.small))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(calendarDate(date, dates.count == 1 ? "EEEE" : "EE", calendar: calendar))
                            .font(.system(size: TextSize.caption, weight: .semibold))
                            .foregroundStyle(sunday ? Tone.red : today ? Tone.ink : Tone.muted)
                        if let alternate = calendarAlternateDate(date, preferences: preferences, compact: true) {
                            Text(alternate).font(.system(size: TextSize.micro)).foregroundStyle(Tone.muted)
                        }
                    }
                    .lineLimit(1)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowStyle())
            .accessibilityLabel(calendarDate(date, "EEEE, d. MMMM yyyy", calendar: calendar))
            .accessibilityAddTraits(selected ? .isSelected : [])
            // Derselbe Halbstundentakt wie im Raster, aber nur ein Fokusziel pro Tag.
            Button {
                create(slot, true)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: TextSize.micro, weight: .bold))
                    .frame(width: 24, height: 24)
                    .background(Tone.raised, in: Circle())
                    .overlay { Circle().strokeBorder(Tone.muted) }
            }
            .buttonStyle(.plain)
            .focusable()
            .focused($creationFocus, equals: date)
            .onKeyPress(.upArrow) {
                adjust(30)
                return .handled
            }
            .onKeyPress(.downArrow) {
                adjust(-30)
                return .handled
            }
            .onKeyPress(.return) {
                create(slot, true)
                return .handled
            }
            .padding(4)
            .help("Mit ↑ und ↓ die Uhrzeit wählen, dann mit ↵ einen Termin erstellen")
            .accessibilityLabel("Termin am \(calendarDate(date, "EEEE, d. MMMM", calendar: calendar)) erstellen")
            .accessibilityValue(time + " Uhr")
            .accessibilityHint("Mit den Pfeiltasten die Uhrzeit wählen, dann Enter drücken")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: adjust(30)
                case .decrement: adjust(-30)
                @unknown default: break
                }
            }
        }
        .frame(width: columnWidth, height: max(55, TextSize.scaled(55)))
        .overlay(alignment: .bottomLeading) {
            if creationFocus == date {
                Text("↑ ↓ " + time)
                    .font(.system(size: TextSize.caption, weight: .semibold).monospacedDigit())
                    .padding(3).background(Tone.canvas, in: RoundedRectangle(cornerRadius: Radius.small))
                    .foregroundStyle(Tone.ink).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .background(selected ? Tone.wash.opacity(0.35) : Color.clear)
        .overlay(alignment: .leading) { verticalRule }
    }

    private var utcOffset: String {
        let offset = calendar.timeZone.secondsFromGMT(for: dates.first ?? selection) / 60
        let hours = String(abs(offset) / 60)
        let minutes = abs(offset) % 60
        return (offset < 0 ? "−" : "+") + hours + (minutes == 0 ? "" : String(format: ":%02d", minutes))
    }

    private func allDayLane(columnWidth: CGFloat, compact: Bool) -> some View {
        let events = occurrences.filter { !$0.isTimed }
        let spans = CalendarDaySpan.place(events, dates: dates, calendar: calendar)
        // Bei geringer Höhe bleibt das Zeitraster sichtbar. Der Überlauf öffnet alle Termine.
        let rowCount = (spans.map(\.row).max() ?? -1) + 1
        let visibleRows = compact && rowCount > 1 ? 0 : min(3, rowCount)
        let hasOverflow = spans.contains { $0.row >= visibleRows }
        let height = max(31, CGFloat(visibleRows + (hasOverflow ? 1 : 0)) * allDayRowHeight + 8)
        return HStack(spacing: 0) {
            Text("Ganztägig")
                .font(.system(size: TextSize.micro, weight: .medium))
                .lineLimit(1)
                .foregroundStyle(Tone.muted)
                .frame(width: gutter, height: height, alignment: .top)
                .padding(.top, 8)
                .frame(height: height, alignment: .top)
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(dates, id: \.self) { date in
                        CalendarEmptyCell(label: "Ganztägigen Termin erstellen, \(calendarDate(date, "EEEE, d. MMMM", calendar: calendar))") {
                            create(date, false)
                        }
                        .frame(width: columnWidth, height: height)
                        .background(calendar.isDateInToday(date) ? Tone.wash.opacity(0.24) : .clear)
                        .overlay(alignment: .leading) { verticalRule }
                    }
                }
                ForEach(spans.filter { $0.row < visibleRows }) { span in
                    CalendarEventChip(occurrence: span.occurrence, appearance: appearance)
                        .frame(width: max(0, columnWidth * CGFloat(span.columns.count) - 7), height: allDayRowHeight - 3)
                        .offset(x: CGFloat(span.columns.lowerBound) * columnWidth + 4,
                                y: CGFloat(span.row) * allDayRowHeight + 4)
                }
                if hasOverflow {
                    ForEach(Array(dates.enumerated()), id: \.element) { index, date in
                        let hidden = spans.filter { $0.row >= visibleRows && $0.columns.contains(index) }.map(\.occurrence)
                        if !hidden.isEmpty {
                            CalendarOverflow(date: date, hidden: hidden, calendar: calendar, appearance: appearance)
                                .frame(width: max(0, columnWidth - 7), height: allDayRowHeight - 3, alignment: .leading)
                                .offset(x: CGFloat(index) * columnWidth + 4, y: CGFloat(visibleRows) * allDayRowHeight + 4)
                        }
                    }
                }
            }
        }
        .frame(height: height)
        .background(Tone.panel.opacity(0.55))
    }

    private var hourLabels: some View {
        VStack(spacing: 0) {
            ForEach(0..<24, id: \.self) { hour in
                Text(String(format: "%02d:00", hour))
                    .font(.system(size: TextSize.micro, weight: .medium, design: .monospaced))
                    .foregroundStyle(Tone.muted)
                    .padding(.trailing, 13)
                    .frame(width: gutter, height: hourHeight, alignment: .topTrailing)
                    .id(hour)
            }
        }
        .accessibilityHidden(true)
    }

    private func dayColumn(_ date: Date, width: CGFloat) -> some View {
        let events = CalendarDateRange.dayOccurrences(occurrences, date: date, calendar: calendar)
            .filter { $0.isTimed }
        let blocks = CalendarTimeBlock.place(events, date: date, calendar: calendar)
        return ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                ForEach(0..<48, id: \.self) { halfHour in
                    timeCell(date, minute: halfHour * 30)
                        .accessibilityHidden(true)
                        .frame(height: hourHeight / 2)
                        .overlay(alignment: .top) {
                            Rectangle().fill(Tone.line.opacity(halfHour.isMultiple(of: 2) ? 0.9 : 0.47))
                                .frame(height: 1).allowsHitTesting(false)
                        }
                }
            }
            .background(calendar.isDateInToday(date) ? Tone.wash.opacity(0.16) : .clear)
            .overlay(alignment: .leading) { verticalRule }
            ForEach(blocks) { block in
                let laneWidth = (width - 7) / CGFloat(block.laneCount)
                let height = max(1, CGFloat(block.endMinute - block.startMinute) * (hourHeight / 60) - 2)
                let time = calendarTimeRange(block.occurrence, day: date, calendar: calendar)
                CalendarEventChip(occurrence: block.occurrence, appearance: appearance, time: time, style: .timed(height: height))
                    .frame(width: max(1, laneWidth - 2), height: height)
                    .offset(x: CGFloat(block.lane) * laneWidth + 4,
                            y: CGFloat(block.startMinute) * (hourHeight / 60) + 1)
            }
            if calendar.isDateInToday(date) {
                currentTimeLine(date)
            }
        }
        .frame(width: width)
    }

    @ViewBuilder private func timeCell(_ date: Date, minute: Int) -> some View {
        if let slot = CalendarDateRange.date(on: date, minute: minute, calendar: calendar) {
            Rectangle().fill(.clear).contentShape(Rectangle())
                .onTapGesture { create(slot, true) }
                .accessibilityHidden(true)
                .dropDestination(for: TaskCalendarDrop.self) { payloads, _ in
                    guard let payload = payloads.first else { return false }
                    return planTask?(payload.taskID, slot) ?? false
                }
        } else {
            Rectangle().fill(Tone.line.opacity(0.28))
                .accessibilityLabel("Diese Uhrzeit entfällt durch die Zeitumstellung")
        }
    }

    private func currentTimeLine(_ date: Date) -> some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            if calendar.isDate(context.date, inSameDayAs: date) {
                let minute = CalendarDateRange.wallMinute(context.date, day: date, calendar: calendar)
                HStack(spacing: 0) {
                    Circle().frame(width: 7, height: 7)
                    Rectangle().frame(height: 2)
                }
                .foregroundStyle(Tone.rust)
                .offset(y: CGFloat(minute) * (hourHeight / 60) - 3)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }

    private var verticalRule: some View {
        Rectangle().fill(Tone.line).frame(width: 1).allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct CalendarMonthGrid: View {
    let weeks: [[Date]]
    let occurrences: [CalendarOccurrence]
    let selection: Date
    let preferences: CalendarPreferences
    let appearance: CalendarEntryAppearance
    let select: (Date) -> Void
    let create: (Date) -> Void

    private let weekNumberWidth: CGFloat = 41
    private let chipsTop: CGFloat = 31
    private let chipRowHeight: CGFloat = 21
    private var calendar: Calendar { preferences.calendar }

    var body: some View {
        GeometryReader { geometry in
            let gutter = preferences.showWeekNumbers ? weekNumberWidth : 0
            let width = max(1, (geometry.size.width - gutter) / CGFloat(max(1, weeks.first?.count ?? 7)))
            let rowHeight = max(104, (geometry.size.height - 30) / CGFloat(max(1, weeks.count)))
            VStack(spacing: 0) {
                weekdayHeaders(width: width)
                Rectangle().fill(Tone.line).frame(height: 1)
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(weeks, id: \.self) { week in
                            weekRow(week, width: width, height: rowHeight)
                        }
                    }
                }
            }
        }
        .background(Tone.raised)
    }

    private func weekdayHeaders(width: CGFloat) -> some View {
        HStack(spacing: 0) {
            if preferences.showWeekNumbers {
                Text("KW").frame(width: weekNumberWidth)
                    .accessibilityLabel("Kalenderwoche")
            }
            ForEach(weeks.first ?? [], id: \.self) { date in
                Text(calendarDate(date, "EE", calendar: calendar))
                    .frame(width: width)
            }
        }
        .font(.system(size: TextSize.caption, weight: .semibold))
        .foregroundStyle(Tone.muted)
        .frame(height: 29)
        .background(Tone.panel)
    }

    private func weekRow(_ dates: [Date], width: CGFloat, height: CGFloat) -> some View {
        let weekItems = occurrences.filter { occurrence in
            guard let start = dates.first, let last = dates.last else { return false }
            return CalendarDateRange.intersects(occurrence, start: start, end: CalendarDateRange.nextDay(last, calendar: calendar))
        }
        let spans = CalendarDaySpan.place(weekItems.filter { !$0.isTimed }, dates: dates, calendar: calendar)
        let chipRows = max(1, Int((height - chipsTop - 2) / chipRowHeight) - 1)
        return HStack(spacing: 0) {
            if preferences.showWeekNumbers, let first = dates.first {
                let week = calendar.component(.weekOfYear, from: first)
                Text("\(week)")
                    .font(.system(size: TextSize.micro, weight: .medium).monospacedDigit())
                    .foregroundStyle(Tone.muted)
                    .frame(width: weekNumberWidth, height: height - 11, alignment: .top)
                    .padding(.top, 11)
                    .background(Tone.panel)
                    .accessibilityLabel("Kalenderwoche \(week)")
            }
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(dates, id: \.self) { date in
                        dayCell(date, width: width, height: height)
                    }
                }
                ForEach(spans.filter { $0.row < chipRows }) { span in
                    positionedChip(CalendarEventChip(occurrence: span.occurrence, appearance: appearance),
                                   width: width, column: span.columns.lowerBound, columns: span.columns.count, row: span.row)
                }
                ForEach(Array(dates.enumerated()), id: \.element) { index, date in
                    dayEvents(date, column: index, width: width, spans: spans, items: weekItems, chipRows: chipRows)
                }
            }
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(Tone.line).frame(height: 1).allowsHitTesting(false)
        }
    }

    private func dayCell(_ date: Date, width: CGFloat, height: CGFloat) -> some View {
        let selected = calendar.isDate(date, inSameDayAs: selection)
        let today = calendar.isDateInToday(date)
        let thisMonth = calendar.isDate(date, equalTo: selection, toGranularity: .month)
        return CalendarEmptyCell(label: "Ganztägigen Termin erstellen, \(calendarDate(date, "EEEE, d. MMMM", calendar: calendar))") {
            create(date)
        }
        .frame(width: width, height: height)
        .background(selected ? Tone.wash.opacity(0.35) : thisMonth ? Tone.raised : Tone.panel.opacity(0.55))
        .overlay(alignment: .topLeading) {
            HStack(spacing: 3) {
                Button { select(date) } label: {
                    Text(calendarDate(date, "d", calendar: calendar))
                        .font(Print.dayNumber(18).monospacedDigit())
                        .foregroundStyle(today ? Tone.canvas : !thisMonth ? Tone.muted
                                         : calendar.component(.weekday, from: date) == 1 ? Tone.red
                                         : selected ? Tone.blue : Tone.ink)
                        .frame(minWidth: 24, minHeight: 24)
                        .background(today ? Tone.ink : selected ? Tone.wash : .clear, in: RoundedRectangle(cornerRadius: Radius.small))
                }
                .buttonStyle(RowStyle())
                .accessibilityLabel(calendarDate(date, "EEEE, d. MMMM yyyy", calendar: calendar))
                .accessibilityHint("Öffnet die Tagesansicht")
                .accessibilityAddTraits(selected ? .isSelected : [])
                if let alternate = calendarAlternateDate(date, preferences: preferences, compact: true) {
                    Text(alternate)
                        .font(.system(size: TextSize.micro)).foregroundStyle(Tone.muted).lineLimit(1)
                }
            }
            .padding(.leading, 4)
            .padding(.top, 3)
        }
        .overlay(alignment: .leading) {
            Rectangle().fill(Tone.line).frame(width: 1).allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    @ViewBuilder private func dayEvents(_ date: Date, column: Int, width: CGFloat, spans: [CalendarDaySpan],
                           items: [CalendarOccurrence], chipRows: Int) -> some View {
        let statuses = spans.filter { $0.columns.contains(column) }
        let occupied = Set(statuses.map(\.row))
        let openRows = (0..<chipRows).filter { !occupied.contains($0) }
        let timed = CalendarDateRange.dayOccurrences(items.filter { $0.isTimed }, date: date, calendar: calendar)
        let positioned = Array(zip(openRows, timed))
        let hidden = statuses.filter { $0.row >= chipRows }.map(\.occurrence) + Array(timed.dropFirst(positioned.count))
        ForEach(positioned, id: \.1.id) { row, occurrence in
            let time = occurrence.start < date ? "00:00" : calendarDate(occurrence.start, "HH:mm", calendar: calendar)
            positionedChip(CalendarEventChip(occurrence: occurrence, appearance: appearance, time: time, style: .line),
                           width: width, column: column, columns: 1, row: row)
        }
        if !hidden.isEmpty {
            positionedChip(CalendarOverflow(date: date, hidden: hidden, calendar: calendar, appearance: appearance),
                           width: width, column: column, columns: 1, row: chipRows)
        }
    }

    private func positionedChip<Chip: View>(_ chip: Chip, width: CGFloat, column: Int, columns: Int, row: Int) -> some View {
        chip.frame(width: max(0, width * CGFloat(columns) - 7), height: chipRowHeight - 2, alignment: .leading)
            .offset(x: width * CGFloat(column) + 4, y: chipsTop + CGFloat(row) * chipRowHeight)
    }
}

private struct CalendarEmptyCell: View {
    let label: String
    let create: () -> Void

    var body: some View {
        Button(action: create) {
            Rectangle().fill(.clear).contentShape(Rectangle())
        }
        .buttonStyle(RowStyle())
        .accessibilityLabel(label)
    }
}

private struct CalendarEventChip: View {
    enum Style {
        case block, timed(height: CGFloat), line
    }

    let occurrence: CalendarOccurrence
    let appearance: CalendarEntryAppearance
    var time: String?
    var style: Style = .block

    private var entry: Entry { occurrence.entry }
    private var accent: Color { appearance.color(entry) }

    var body: some View {
        Button { appearance.open(occurrence) } label: {
            chipLabel
                .foregroundStyle(Tone.ink)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(RowStyle())
        .opacity(entry.event?.status == .declined ? 0.62 : 1)
        .accessibilityLabel([occurrence.isWorkBlock ? "Arbeitszeit" : nil,
                             time ?? (occurrence.isDeadline ? "Frist" : nil), entry.title, entry.event?.status == .tentative ? "Vorläufig" : nil,
                             entry.event?.status == .declined ? "Abgelehnt" : nil,
                             entry.completed == nil ? nil : "Erledigt"].compactMap { $0 }.joined(separator: ", "))
        .help([occurrence.isWorkBlock ? "Arbeitszeit" : nil,
               time ?? (occurrence.isDeadline ? "Frist" : nil), entry.title, entry.eventPlace].compactMap { $0 }.joined(separator: " · "))
    }

    @ViewBuilder private var chipLabel: some View {
        switch style {
        case .block:
            HStack(spacing: 5) {
                if entry.kind == .task { taskIcon }
                title
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(accent.opacity(0.16), in: RoundedRectangle(cornerRadius: Radius.small))
        case .timed(let height):
            HStack(spacing: 0) {
                Rectangle().fill(accent.opacity(entry.event?.status == .tentative ? 0.55 : 1)).frame(width: 3)
                VStack(alignment: .leading, spacing: 2) {
                    if occurrence.isDeadline, let time {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(time).font(.system(size: TextSize.micro, weight: .semibold)).lineLimit(1)
                            title
                        }
                    } else {
                        HStack(spacing: 4) {
                            if entry.kind == .task { taskIcon }
                            title
                        }
                    }
                    if !occurrence.isDeadline, height >= 36, let time {
                        Text(time).font(.system(size: TextSize.micro, weight: .medium).monospacedDigit())
                            .foregroundStyle(Tone.muted).lineLimit(1)
                    }
                    if height >= 52, let place = entry.eventPlace, !place.isEmpty {
                        Text(place).font(.system(size: TextSize.micro)).foregroundStyle(Tone.muted).lineLimit(1)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.top, height >= 28 ? 4 : 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: height >= 28 ? .topLeading : .leading)
            }
            .background(accent.opacity(0.16))
            .clipShape(RoundedRectangle(cornerRadius: Radius.small))
        case .line:
            HStack(spacing: 4) {
                Circle().fill(accent).frame(width: 5, height: 5).accessibilityHidden(true)
                if let time {
                    Text(time).font(.system(size: TextSize.micro, weight: .medium).monospacedDigit()).foregroundStyle(Tone.muted)
                }
                title
            }
            .padding(.leading, 3)
        }
    }

    private var title: some View {
        Text(entry.title)
            .font(.system(size: TextSize.micro, weight: .semibold))
            .strikethrough(entry.completed != nil || entry.event?.status == .declined)
            .lineLimit(1)
    }

    private var taskIcon: some View {
        Image(systemName: entry.completed != nil ? "checkmark.circle" : occurrence.isDeadline ? "flag" : "clock")
            .font(.system(size: TextSize.micro, weight: .medium))
            .foregroundStyle(accent)
            .accessibilityHidden(true)
    }
}

private struct CalendarOverflow: View {
    let date: Date
    let hidden: [CalendarOccurrence]
    let calendar: Calendar
    let appearance: CalendarEntryAppearance
    @State private var presented = false

    var body: some View {
        Button { presented.toggle() } label: {
            Text("+\(hidden.count) weitere")
                .font(.system(size: TextSize.micro, weight: .semibold)).foregroundStyle(Tone.blue)
                .lineLimit(1)
                .padding(.horizontal, 4)
        }
        .buttonStyle(RowStyle())
        .accessibilityLabel("\(hidden.count) weitere Einträge anzeigen, \(calendarDate(date, "d. MMMM", calendar: calendar))")
        .popover(isPresented: $presented, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 7) {
                Text(calendarDate(date, "EEEE, d. MMMM", calendar: calendar))
                    .font(.system(size: TextSize.body, weight: .semibold)).accessibilityAddTraits(.isHeader)
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(hidden) { occurrence in
                            let time = occurrence.isTimed ? calendarTimeRange(occurrence, day: date, calendar: calendar) : occurrence.isDeadline ? "Frist" : "Ganztägig"
                            Button {
                                presented = false
                                appearance.open(occurrence)
                            } label: {
                                HStack(spacing: 8) {
                                    Circle().fill(appearance.color(occurrence.entry)).frame(width: 6, height: 6)
                                        .accessibilityHidden(true)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(occurrence.entry.title).font(.system(size: TextSize.caption, weight: .semibold))
                                        Text(time).font(.system(size: TextSize.micro)).foregroundStyle(Tone.muted)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 5).padding(.vertical, 4)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(RowStyle())
                        }
                    }
                }
                .frame(height: min(CGFloat(hidden.count) * 42, 242))
            }
            .padding(12)
            .frame(width: 233)
            .background(Tone.panel)
        }
    }
}
