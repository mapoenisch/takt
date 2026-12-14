import SwiftUI

/// Die Ziele der Seitenleiste (in eigener Datei, damit auch die Testläufe ohne App.swift sie kennen).
enum Destination: Hashable {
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


/// Was die Menüleiste im Planer auslösen kann. Das Planerfenster stellt die Aktionen bereit,
/// die Menübefehle sind deaktiviert, solange kein Planerfenster aktiv ist.
struct PlannerActions {
    var navigate: (Destination) -> Void
    var newTask: () -> Void
    var newAppointment: () -> Void
    var newProject: () -> Void
    var focusSearch: () -> Void
    var tearOff: (() -> Void)?
    var restoreSheet: (() -> Void)?
    var runCheck: (() -> Void)?
    var showShortcuts: () -> Void
    var showDemo: (() -> Void)?
    var sidebarVisible: Bool
    var toggleSidebar: () -> Void
}

private struct PlannerActionsKey: FocusedValueKey {
    typealias Value = PlannerActions
}

extension FocusedValues {
    var plannerActions: PlannerActions? {
        get { self[PlannerActionsKey.self] }
        set { self[PlannerActionsKey.self] = newValue }
    }
}

/// Die Ziele der Seitenleiste mit ihren Kurzbefehlen ⌘1 bis ⌘8.
enum PlannerShortcuts {
    static let destinations: [(Destination, KeyEquivalent)] = [
        (.today, "1"), (.inbox, "2"), (.upcoming, "3"), (.calendar, "4"),
        (.goals, "5"), (.proposals, "6"), (.files, "7"), (.completed, "8"),
    ]

    /// Für die Übersicht im Hilfe-Menü, in der Reihenfolge der Menüs.
    static let overview: [(group: String, items: [(String, String)])] = [
        ("Erfassen", [("Neue Aufgabe", "⌘N"), ("Neuer Termin", "⇧⌘N"), ("Aufgabe systemweit erfassen", "⌃⇧N")]),
        ("Gehe zu", destinations.map { ($0.0.title, "⌘\($0.1.character)") } + [("Quellen & Check", "⌘,")]),
        ("Tag", [("Tag abreißen", "⇧⌘D"), ("Quellen jetzt prüfen", "⌘R")]),
        ("Bearbeiten", [("Rückgängig", "⌘Z"), ("Wiederholen", "⇧⌘Z"), ("Plan durchsuchen", "⌘F")]),
        ("Darstellung", [("Seitenleiste ein- oder ausblenden", "⌃⌘S")]),
        ("Hilfe", [("Kurzbefehle anzeigen", "⇧⌘K")]),
    ]
}

struct PlannerCommands: Commands {
    @FocusedValue(\.plannerActions) private var actions
    @AppStorage(TextSize.defaultsKey) private var textScale: Double = 1

    var body: some Commands {
        CommandGroup(replacing: .sidebar) {
            Button(actions?.sidebarVisible == false ? "Seitenleiste einblenden" : "Seitenleiste ausblenden") {
                actions?.toggleSidebar()
            }
            .keyboardShortcut("s", modifiers: [.command, .control])
            .disabled(actions == nil)
        }
        CommandGroup(replacing: .appSettings) {
            Button("Quellen & Check …") { actions?.navigate(.sources) }
                .keyboardShortcut(",")
                .disabled(actions == nil)
        }
        CommandGroup(replacing: .newItem) {
            Button("Neue Aufgabe …") { actions?.newTask() }
                .keyboardShortcut("n")
                .disabled(actions == nil)
            Button("Neuer Termin …") { actions?.newAppointment() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(actions == nil)
            Button("Neues Projekt …") { actions?.newProject() }
                .disabled(actions == nil)
        }
        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Plan durchsuchen") { actions?.focusSearch() }
                .keyboardShortcut("f")
                .disabled(actions == nil)
        }
        CommandGroup(after: .sidebar) {
            Divider()
            Button("Schrift größer") { textScale = min(TextSize.maxScale, ((textScale + 0.1) * 10).rounded() / 10) }
                .keyboardShortcut("+", modifiers: .command)
                .disabled(textScale >= TextSize.maxScale)
            Button("Schrift kleiner") { textScale = max(TextSize.minScale, ((textScale - 0.1) * 10).rounded() / 10) }
                .keyboardShortcut("-", modifiers: .command)
                .disabled(textScale <= TextSize.minScale)
            Button("Standardgröße") { textScale = 1 }
                .keyboardShortcut("0", modifiers: .command)
                .disabled(textScale == 1)
        }
        CommandMenu("Gehe zu") {
            ForEach(PlannerShortcuts.destinations, id: \.1.character) { destination, key in
                Button(destination.title) { actions?.navigate(destination) }
                    .keyboardShortcut(key)
                    .disabled(actions == nil)
            }
        }
        CommandMenu("Tag") {
            if let restore = actions?.restoreSheet {
                Button("Blatt zurückholen", action: restore)
                    .keyboardShortcut("d", modifiers: [.command, .shift])
            } else {
                Button("Tag abreißen") { actions?.tearOff?() }
                    .keyboardShortcut("d", modifiers: [.command, .shift])
                    .disabled(actions?.tearOff == nil)
            }
            Divider()
            Button("Quellen jetzt prüfen") { actions?.runCheck?() }
                .keyboardShortcut("r")
                .disabled(actions?.runCheck == nil)
        }
        CommandGroup(replacing: .help) {
            Button("Kurzbefehle anzeigen") { actions?.showShortcuts() }
                .keyboardShortcut("k", modifiers: [.command, .shift])
                .disabled(actions == nil)
            Button("Beispielansicht öffnen") { actions?.showDemo?() }
                .disabled(actions?.showDemo == nil)
        }
    }
}

/// Übersicht aller Kurzbefehle, geöffnet über das Hilfe-Menü.
struct ShortcutOverview: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Kurzbefehle").font(.system(size: TextSize.title, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 6) {
                ForEach(PlannerShortcuts.overview, id: \.group) { group in
                    GridRow {
                        Text(group.group).font(.system(size: TextSize.small, weight: .semibold))
                            .foregroundStyle(Tone.muted)
                            .accessibilityAddTraits(.isHeader)
                            .gridCellColumns(2)
                    }
                    .padding(.top, 6)
                    ForEach(group.items, id: \.0) { item in
                        GridRow {
                            Text(item.0)
                            Text(item.1).monospaced().foregroundStyle(Tone.muted)
                                .gridColumnAlignment(.trailing)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .font(.system(size: TextSize.body))
            HStack {
                Spacer()
                Button("Schließen") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 380)
    }
}
