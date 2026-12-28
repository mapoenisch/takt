import SwiftUI

struct GoalCanvasView: View {
    @ObservedObject var store: PlannerStore
    var openEntry: (Entry) -> Void
    var createTask: (UUID?, UUID?) -> Void

    @State private var includeStandalone = false
    @State private var showLegend = false
    @State private var selection: UUID?
    @State private var move: CanvasMove?
    @State private var sheet: GoalCanvasSheet?
    @State private var goalToDelete: Goal?

    private var goals: [Goal] { store.current.planGoals }
    private var tasks: [Entry] { store.entries.filter { $0.kind == .task } }
    private var links: [TaskLink] { store.current.links }

    var body: some View {
        let layout = GoalCanvasLayout(goals: goals, tasks: tasks, links: links,
                                      stored: store.current.positions, includeStandalone: includeStandalone)
        GeometryReader { viewport in
            VStack(spacing: 0) {
                controls
                Divider()
                HStack(spacing: 0) {
                    if layout.nodes.isEmpty {
                        GeometryReader { area in
                            ScrollView {
                                emptyBoard.frame(maxWidth: .infinity, minHeight: area.size.height)
                            }
                        }
                    } else {
                        board(layout)
                    }
                    if let node = layout.nodes.first(where: { $0.id == selection }) {
                        Divider()
                        inspector(node, layout: layout)
                    }
                }
                Divider()
                if TextSize.factor > 1.4 {
                    DisclosureGroup("Linien und Pfeile", isExpanded: $showLegend) { legend }
                        .font(.system(size: TextSize.caption, weight: .medium))
                        .padding(8)
                        .background(Tone.raised)
                } else {
                    legend
                }
            }
            .frame(width: viewport.size.width, height: viewport.size.height)
        }
        .background(Tone.panel)
        .clipShape(RoundedRectangle(cornerRadius: Radius.card))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Tone.line).allowsHitTesting(false)
        }
        .sheet(item: $sheet) { request in
            switch request {
            case .goal(let goal, let existing):
                GoalForm(goal: goal, existing: existing, goals: goals, projects: store.projects) { value in
                    guard store.saveGoal(value) else { return false }
                    selection = value.id
                    return true
                }
            case .link(let predecessor, let successor):
                CanvasLinkForm(tasks: tasks, links: links, predecessor: predecessor, successor: successor) {
                    store.setTaskLink($0, enabled: true)
                }
            case .assignment(let goal):
                CanvasAssignmentForm(goal: goal, goals: goals, tasks: tasks) { task in
                    var changed = task
                    changed.goalID = goal.id
                    return store.save(changed)
                }
            }
        }
        .confirmationDialog("Ziel löschen?", isPresented: Binding(
            get: { goalToDelete != nil },
            set: { if !$0 { goalToDelete = nil } }
        ), titleVisibility: .visible, presenting: goalToDelete) { goal in
            Button("Ziel löschen", role: .destructive) {
                store.removeGoal(goal)
                selection = nil
                goalToDelete = nil
            }
            Button("Abbrechen", role: .cancel) {}
        } message: { goal in
            Text("„\(goal.title)“ wird aus der Zielstruktur entfernt. Die zugehörigen Aufgaben und Teilziele bleiben erhalten.")
        }
        .onChange(of: store.isDemo) { _, _ in
            selection = nil
            move = nil
            sheet = nil
        }
    }

    private var controls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                toolbarActions
                Spacer(minLength: 8)
                standaloneToggle
            }
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) { toolbarActions }
                    .labelStyle(.iconOnly)
                standaloneToggle
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Tone.raised)
    }

    @ViewBuilder private var toolbarActions: some View {
        Button {
            sheet = .goal(Goal(title: ""), existing: false)
        } label: {
            Label("Neues Ziel", systemImage: "scope")
        }
        .buttonStyle(ActionStyle(primary: true, compact: true))
        .help("Neues Ziel")
        Button {
            includeStandalone = true
            createTask(nil, nil)
        } label: {
            Label("Aufgabe", systemImage: "plus")
        }
        .buttonStyle(ActionStyle(compact: true))
        .accessibilityLabel("Neue Aufgabe")
        .help("Neue Aufgabe")
        Button {
            sheet = .link()
        } label: {
            Label("Verknüpfen", systemImage: "link")
        }
        .buttonStyle(ActionStyle(compact: true))
        .disabled(tasks.count < 2)
        .accessibilityLabel("Aufgaben verknüpfen")
        .help("Vorhandene Aufgaben als Vorgänger und Nachfolger verbinden")
    }

    private var standaloneToggle: some View {
        Toggle("Unverbundene Aufgaben zeigen", isOn: $includeStandalone)
            .toggleStyle(.checkbox)
            .font(.system(size: TextSize.small))
            .fixedSize(horizontal: false, vertical: true)
    }

    private var emptyBoard: some View {
        VStack(spacing: 10) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.system(size: TextSize.page, weight: .light)).foregroundStyle(Tone.blue)
                .accessibilityHidden(true)
            Text("Dein Canvas ist leer").font(.system(size: TextSize.heading, weight: .semibold))
            Text(tasks.count < 2 ? "Lege ein Ziel an. Wähle es aus und füge über „Neue Aufgabe“ zwei Schritte hinzu." : "Ordne Aufgaben einem Ziel zu oder lege ihre Reihenfolge fest.")
                .font(.system(size: TextSize.small)).foregroundStyle(Tone.muted)
                .multilineTextAlignment(.center)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { exampleSequence(direction: "arrow.right") }
                VStack(spacing: 8) { exampleSequence(direction: "arrow.down") }
            }
            .padding(.top, 4)
            Text("Das Ziel „Umzug abschließen“ fasst beide Aufgaben zusammen. Der Pfeil zeigt die Reihenfolge. Erst wenn die Wohnung gekündigt ist, steht die Schlüsselübergabe an.")
                .font(.system(size: TextSize.caption)).foregroundStyle(Tone.muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { firstSteps }
                VStack(spacing: 8) { firstSteps }
            }
            .padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var firstSteps: some View {
        Button("Neues Ziel") { sheet = .goal(Goal(title: ""), existing: false) }
            .buttonStyle(ActionStyle(primary: true, compact: true))
        if tasks.count >= 2 {
            Button("Aufgaben verknüpfen") { sheet = .link() }
                .buttonStyle(ActionStyle(compact: true))
        }
    }

    @ViewBuilder private func exampleSequence(direction: String) -> some View {
        exampleNode("Wohnung kündigen", color: Tone.pine)
        Image(systemName: direction).foregroundStyle(Tone.muted).accessibilityHidden(true)
        exampleNode("Schlüsselübergabe", color: Tone.blue)
    }

    private func exampleNode(_ title: String, color: Color) -> some View {
        Text(title)
            .font(.system(size: TextSize.caption, weight: .medium))
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(Tone.raised, in: RoundedRectangle(cornerRadius: Radius.small))
            .overlay { RoundedRectangle(cornerRadius: Radius.small).strokeBorder(color.opacity(0.6)) }
    }

    private func board(_ layout: GoalCanvasLayout) -> some View {
        GeometryReader { proxy in
            let positions = move.map { active in
                layout.points.merging([active.id: active.point]) { _, point in point }
            } ?? layout.points
            // Gespeicherte Positionen bleiben in den ursprünglichen Blattkoordinaten.
            let scale = TextSize.factor
            let points = positions.mapValues { CanvasPoint(x: $0.x * scale, y: $0.y * scale) }
            let extent = CGSize(width: layout.extent.width * scale, height: layout.extent.height * scale)
            ScrollView([.horizontal, .vertical]) {
                ZStack(alignment: .topLeading) {
                    GoalCanvasLines(points: points, edges: layout.edges, selection: move?.id ?? selection)
                        .onTapGesture { selection = nil }
                    ForEach(layout.nodes) { node in
                        if let point = points[node.id], let start = layout.points[node.id] {
                            nodeCard(node, start: start)
                                .position(x: point.x, y: point.y)
                                .zIndex((move?.id ?? selection) == node.id ? 1 : 0)
                        }
                    }
                }
                .frame(width: max(proxy.size.width, extent.width), height: max(proxy.size.height, extent.height))
                .coordinateSpace(name: "Ziel-Canvas")
            }
            .accessibilityLabel("Ziel-Canvas")
        }
    }

    private func nodeCard(_ node: GoalCanvasNode, start: CanvasPoint) -> some View {
        HStack(spacing: 0) {
            Button {
                selection = node.id
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: node.symbol)
                        .font(.system(size: TextSize.body, weight: .medium))
                        .foregroundStyle(node.accent)
                        .frame(width: 26, height: 26)
                        .background(Tone.panel, in: RoundedRectangle(cornerRadius: Radius.control))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(node.title).font(.system(size: TextSize.small, weight: .semibold)).lineLimit(2)
                        Text(node.caption).font(.system(size: TextSize.micro)).foregroundStyle(Tone.muted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 9)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onMoveCommand { direction in
                let delta: CGSize
                switch direction {
                case .left: delta = CGSize(width: -24, height: 0)
                case .right: delta = CGSize(width: 24, height: 0)
                case .up: delta = CGSize(width: 0, height: -24)
                case .down: delta = CGSize(width: 0, height: 24)
                @unknown default: return
                }
                nudge(node, from: start, by: delta)
            }
            .accessibilityHint("Mit den Pfeiltasten verschieben")
            .accessibilityAddTraits(selection == node.id ? [.isSelected] : [])
            .accessibilityAction(named: Text("Nach links verschieben")) {
                store.setCanvasPosition(node.id, position: start.offset(by: CGSize(width: -24, height: 0)))
            }
            .accessibilityAction(named: Text("Nach rechts verschieben")) {
                store.setCanvasPosition(node.id, position: start.offset(by: CGSize(width: 24, height: 0)))
            }
            .accessibilityAction(named: Text("Nach oben verschieben")) {
                store.setCanvasPosition(node.id, position: start.offset(by: CGSize(width: 0, height: -24)))
            }
            .accessibilityAction(named: Text("Nach unten verschieben")) {
                store.setCanvasPosition(node.id, position: start.offset(by: CGSize(width: 0, height: 24)))
            }
            Image(systemName: "line.3.horizontal")
                .font(.system(size: TextSize.caption))
                .foregroundStyle(Tone.muted)
                .frame(width: max(26, TextSize.scaled(20)), height: GoalCanvasLayout.nodeHeight * TextSize.factor)
                .contentShape(Rectangle())
                .help("Knoten verschieben")
                .accessibilityHidden(true)
                .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .named("Ziel-Canvas"))
                    .onChanged { value in
                        move = CanvasMove(id: node.id, point: start.dragged(by: value.translation))
                    }
                    .onEnded { value in
                        store.setCanvasPosition(node.id, position: start.dragged(by: value.translation))
                        selection = node.id
                        move = nil
                    })
        }
        .frame(width: GoalCanvasLayout.nodeWidth * TextSize.factor, height: GoalCanvasLayout.nodeHeight * TextSize.factor)
        .background(Tone.raised, in: RoundedRectangle(cornerRadius: Radius.card))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.card)
                .strokeBorder((move?.id ?? selection) == node.id ? Tone.blue : Tone.line,
                              lineWidth: (move?.id ?? selection) == node.id ? 1.5 : 1)
                .allowsHitTesting(false)
        }
        .help(node.title)
        .contextMenu {
            Section("Knoten verschieben") {
                Button("Nach links") { nudge(node, from: start, by: CGSize(width: -24, height: 0)) }
                Button("Nach rechts") { nudge(node, from: start, by: CGSize(width: 24, height: 0)) }
                Button("Nach oben") { nudge(node, from: start, by: CGSize(width: 0, height: -24)) }
                Button("Nach unten") { nudge(node, from: start, by: CGSize(width: 0, height: 24)) }
            }
        }
    }

    /// Verschiebt einen Knoten ohne Ziehen – für Maus, Tastatur und Bedienungshilfen.
    private func nudge(_ node: GoalCanvasNode, from point: CanvasPoint, by delta: CGSize) {
        store.setCanvasPosition(node.id, position: point.offset(by: delta))
        selection = node.id
    }

    private func inspector(_ node: GoalCanvasNode, layout: GoalCanvasLayout) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(node.caption).font(.system(size: TextSize.caption)).foregroundStyle(Tone.muted)
                        Text(node.title).font(.system(size: TextSize.heading, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                    }
                    Spacer(minLength: 0)
                    Button { selection = nil } label: { Image(systemName: "xmark") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Auswahl schließen")
                }
                if let point = layout.points[node.id] {
                    positionControls(node, point: point)
                }
                if let goal = node.goal { goalDetails(goal) }
                if let task = node.task { taskDetails(task) }
            }
            .padding(13)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 228)
        .background(Tone.raised)
    }

    /// Sichtbare Verschiebe-Befehle im Inspector: derselbe Weg per Klick und Tastatur wie per Ziehen.
    private func positionControls(_ node: GoalCanvasNode, point: CanvasPoint) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Position").font(.system(size: TextSize.caption, weight: .semibold)).foregroundStyle(Tone.muted)
            HStack(spacing: 6) {
                moveButton("arrow.left", label: "Nach links") { nudge(node, from: point, by: CGSize(width: -24, height: 0)) }
                moveButton("arrow.right", label: "Nach rechts") { nudge(node, from: point, by: CGSize(width: 24, height: 0)) }
                moveButton("arrow.up", label: "Nach oben") { nudge(node, from: point, by: CGSize(width: 0, height: -24)) }
                moveButton("arrow.down", label: "Nach unten") { nudge(node, from: point, by: CGSize(width: 0, height: 24)) }
                Spacer(minLength: 0)
            }
        }
    }

    private func moveButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 26, height: 24)
        }
        .buttonStyle(ActionStyle(compact: true))
        .help(label)
        .accessibilityLabel(label)
    }

    @ViewBuilder private func goalDetails(_ goal: Goal) -> some View {
        if let parent = goals.first(where: { $0.id == goal.parentID }) {
            Button {
                selection = parent.id
            } label: {
                Label(parent.title, systemImage: "arrow.turn.left.up")
            }
            .buttonStyle(.plain)
            .foregroundStyle(Tone.blue)
            .accessibilityLabel("Übergeordnetes Ziel \(parent.title)")
        }
        if let project = store.project(goal.project) {
            Label(project.name, systemImage: project.icon)
                .foregroundStyle(Tone.project(project.color))
        }
        if !goal.notes.isEmpty {
            Text(goal.notes).foregroundStyle(Tone.muted).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        VStack(alignment: .leading, spacing: 6) {
            inspectorButton("Ziel bearbeiten", icon: "pencil") { sheet = .goal(goal, existing: true) }
            inspectorButton("Teilziel hinzufügen", icon: "point.topleft.down.to.point.bottomright.curvepath") {
                sheet = .goal(Goal(title: "", parentID: goal.id, project: goal.project), existing: false)
            }
            inspectorButton("Neue Aufgabe", icon: "plus.circle") { createTask(goal.id, nil) }
            inspectorButton("Aufgabe zuordnen", icon: "link") { sheet = .assignment(goal) }
                .disabled(!tasks.contains { $0.goalID != goal.id })
            Button("Ziel löschen", role: .destructive) { goalToDelete = goal }
                .buttonStyle(.borderless)
                .foregroundStyle(Tone.rust)
                .padding(.top, 5)
        }
    }

    @ViewBuilder private func taskDetails(_ task: Entry) -> some View {
        if let goal = goals.first(where: { $0.id == task.goalID }) {
            Button { selection = goal.id } label: { Label(goal.title, systemImage: "scope") }
                .buttonStyle(.plain)
                .foregroundStyle(Tone.blue)
                .accessibilityLabel("Zugeordnetes Ziel \(goal.title)")
        }
        VStack(alignment: .leading, spacing: 6) {
            inspectorButton("Aufgabe bearbeiten", icon: "pencil") { openEntry(task) }
            inspectorButton("Neue Folgeaufgabe", icon: "arrow.turn.down.right") { createTask(task.goalID, task.id) }
        }
        taskLinks("Vorgänger", for: task, asSuccessor: true)
        taskLinks("Nachfolger", for: task, asSuccessor: false)
    }

    private func inspectorButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(ActionStyle(compact: true))
    }

    private func taskLinks(_ title: String, for task: Entry, asSuccessor: Bool) -> some View {
        let related = links.filter { asSuccessor ? $0.successor == task.id : $0.predecessor == task.id }
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(title).font(.system(size: TextSize.caption, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button {
                    sheet = asSuccessor ? .link(successor: task.id) : .link(predecessor: task.id)
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("\(title) verknüpfen")
                .disabled(tasks.count < 2)
            }
            if related.isEmpty { Text("Keine").font(.system(size: TextSize.caption)).foregroundStyle(Tone.muted) }
            ForEach(related) { link in
                if let item = tasks.first(where: { $0.id == (asSuccessor ? link.predecessor : link.successor) }) {
                    HStack(spacing: 6) {
                        Button { selection = item.id } label: {
                            Text(item.title).multilineTextAlignment(.leading).lineLimit(2)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Tone.blue)
                        Spacer(minLength: 0)
                        Button { _ = store.setTaskLink(link, enabled: false) } label: {
                            Image(systemName: "xmark.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("Verknüpfung entfernen")
                        .accessibilityLabel("Verknüpfung mit \(item.title) entfernen")
                    }
                    .font(.system(size: TextSize.small))
                }
            }
        }
    }

    private var legend: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 13) { legendLabels }
            VStack(alignment: .leading, spacing: 6) { legendLabels }
        }
        .font(.system(size: TextSize.caption))
        .foregroundStyle(Tone.muted)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Tone.raised)
    }

    @ViewBuilder private var legendLabels: some View {
        Label {
            Text("Gehört zum Ziel")
        } icon: {
            Path { path in
                path.move(to: CGPoint(x: 0, y: 5))
                path.addLine(to: CGPoint(x: 15, y: 5))
            }
            .stroke(Tone.pine, style: StrokeStyle(lineWidth: 1.35, lineCap: .round, dash: [3, 3]))
            .frame(width: 15, height: 10)
        }
        .foregroundStyle(Tone.pine)
        Label("Vorgänger → Nachfolger", systemImage: "arrow.right").foregroundStyle(Tone.blue)
        Label("Griff oder Pfeiltasten", systemImage: "line.3.horizontal")
    }
}

private enum GoalCanvasSheet: Identifiable {
    case goal(Goal, existing: Bool)
    case link(predecessor: UUID? = nil, successor: UUID? = nil)
    case assignment(Goal)

    var id: String {
        switch self {
        case .goal(let goal, _): "goal-\(goal.id)"
        case .link: "link"
        case .assignment(let goal): "assignment-\(goal.id)"
        }
    }
}

private struct CanvasMove {
    var id: UUID
    var point: CanvasPoint
}

private extension CanvasPoint {
    func dragged(by translation: CGSize) -> Self {
        offset(by: CGSize(width: translation.width / TextSize.factor, height: translation.height / TextSize.factor))
    }

    func offset(by offset: CGSize) -> Self {
        CanvasPoint(x: x + offset.width, y: y + offset.height).contained
    }

    var contained: Self {
        let minimumX = GoalCanvasLayout.nodeWidth / 2 + 12
        let minimumY = GoalCanvasLayout.nodeHeight / 2 + 12
        return Self(x: x.isFinite ? min(max(x, minimumX), 100_000) : minimumX,
                    y: y.isFinite ? min(max(y, minimumY), 100_000) : minimumY)
    }
}

private struct GoalCanvasNode: Identifiable {
    let id: UUID
    var goal: Goal?
    var task: Entry?
    var waiting = false

    var title: String { goal?.title ?? task?.title ?? "" }
    var caption: String {
        if let goal { return goal.parentID == nil ? "Ziel" : "Teilziel" }
        if task?.completed != nil { return "Aufgabe · Erledigt" }
        return waiting ? "Aufgabe · Wartet auf Vorgänger" : "Aufgabe"
    }
    var symbol: String {
        if goal != nil { return goal?.parentID == nil ? "scope" : "target" }
        if task?.completed != nil { return "checkmark.circle.fill" }
        return waiting ? "clock" : "circle"
    }
    var accent: Color {
        if goal != nil || task?.completed != nil { return Tone.pine }
        return waiting ? Tone.ochre : Tone.blue
    }
}

private struct GoalCanvasEdge {
    let from: UUID
    let to: UUID
    var dependency = false
}

private struct GoalCanvasLayout {
    static let nodeWidth: CGFloat = 194
    static let nodeHeight: CGFloat = 58
    let nodes: [GoalCanvasNode]
    let edges: [GoalCanvasEdge]
    let points: [UUID: CanvasPoint]
    let extent: CGSize

    init(goals: [Goal], tasks: [Entry], links: [TaskLink], stored: [UUID: CanvasPoint], includeStandalone: Bool) {
        let goalIDs = Set(goals.map(\.id))
        let taskIDs = Set(tasks.map(\.id))
        let dependencies = links.filter { taskIDs.contains($0.predecessor) && taskIDs.contains($0.successor) }
        let linkedIDs = Set(dependencies.flatMap { [$0.predecessor, $0.successor] })
        let unfinished = Set(tasks.filter { $0.completed == nil }.map(\.id))
        let waiting = Set(dependencies.filter { unfinished.contains($0.predecessor) }.map(\.successor))
        let visibleTasks = tasks.filter { task in
            includeStandalone || linkedIDs.contains(task.id) || task.goalID.map { goalIDs.contains($0) } == true
        }
        nodes = goals.map { GoalCanvasNode(id: $0.id, goal: $0) }
            + visibleTasks.map { GoalCanvasNode(id: $0.id, task: $0, waiting: waiting.contains($0.id)) }
        edges = goals.compactMap { goal in
            guard let parent = goal.parentID, goalIDs.contains(parent) else { return nil }
            return GoalCanvasEdge(from: parent, to: goal.id)
        } + visibleTasks.compactMap { task in
            guard let parent = task.goalID, goalIDs.contains(parent) else { return nil }
            return GoalCanvasEdge(from: parent, to: task.id)
        } + dependencies.map { GoalCanvasEdge(from: $0.predecessor, to: $0.successor, dependency: true) }

        let depths = Self.depths(for: nodes, edges: edges)
        var saved: [UUID: CanvasPoint] = [:]
        for node in nodes { saved[node.id] = stored[node.id]?.contained }
        var placements = saved
        var rows: [Int: Int] = [:]
        for node in nodes where saved[node.id] == nil {
            let column = depths[node.id, default: 0]
            var row = rows[column, default: 0]
            let x = Double(126 + column * 242)
            var position = CanvasPoint(x: x, y: Double(58 + row * 84))
            while saved.values.contains(where: {
                abs($0.x - position.x) < Self.nodeWidth + 8 && abs($0.y - position.y) < Self.nodeHeight + 8
            }) {
                row += 1
                position.y = Double(58 + row * 84)
            }
            placements[node.id] = position
            rows[column] = row + 1
        }
        points = placements
        extent = CGSize(width: (placements.values.map(\.x).max() ?? 0) + Self.nodeWidth / 2 + 134,
                        height: (placements.values.map(\.y).max() ?? 0) + Self.nodeHeight / 2 + 110)
    }

    private static func depths(for nodes: [GoalCanvasNode], edges: [GoalCanvasEdge]) -> [UUID: Int] {
        let outgoing = Dictionary(grouping: edges, by: \.from)
        var incoming = Dictionary(grouping: edges, by: \.to).mapValues(\.count)
        var pending = nodes.map(\.id).filter { incoming[$0, default: 0] == 0 }
        var depth: [UUID: Int] = [:]
        var index = 0
        while index < pending.count {
            let node = pending[index]
            index += 1
            for edge in outgoing[node, default: []] {
                depth[edge.to] = max(depth[edge.to, default: 0], depth[node, default: 0] + 1)
                incoming[edge.to, default: 0] -= 1
                if incoming[edge.to] == 0 { pending.append(edge.to) }
            }
        }
        return depth
    }
}

private struct GoalCanvasLines: View {
    let points: [UUID: CanvasPoint]
    let edges: [GoalCanvasEdge]
    let selection: UUID?

    var body: some View {
        Canvas { context, size in
            var grid = Path()
            let spacing = max(20, (size.width * size.height / 12_000).squareRoot())
            for x in stride(from: 16.0, to: size.width, by: spacing) {
                for y in stride(from: 16.0, to: size.height, by: spacing) {
                    grid.addEllipse(in: CGRect(x: x, y: y, width: 1.25, height: 1.25))
                }
            }
            context.fill(grid, with: .color(Tone.muted.opacity(0.27)))
            for edge in edges {
                guard let from = points[edge.from], let to = points[edge.to] else { continue }
                let path = Self.path(from: from, to: to)
                let color = edge.dependency ? Tone.blue : Tone.pine
                let emphasized = edge.from == selection || edge.to == selection
                let stroke = StrokeStyle(lineWidth: emphasized ? 2 : 1.35,
                                         lineCap: .round, dash: edge.dependency ? [] : [4, 4])
                context.stroke(path.curve, with: .color(color), style: stroke)
                if edge.dependency {
                    context.stroke(path.arrow, with: .color(color),
                                   style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                }
            }
        }
        .background(Tone.panel)
        .accessibilityHidden(true)
    }

    private static func path(from: CanvasPoint, to: CanvasPoint) -> (curve: Path, arrow: Path) {
        let dx = to.x - from.x
        let dy = to.y - from.y
        let horizontal = abs(dx) >= GoalCanvasLayout.nodeWidth * TextSize.factor + 14 || abs(dy) < GoalCanvasLayout.nodeHeight * TextSize.factor
        let direction: CGFloat = (horizontal ? dx : dy) >= 0 ? 1 : -1
        let width = GoalCanvasLayout.nodeWidth * TextSize.factor / 2 + 1
        let height = GoalCanvasLayout.nodeHeight * TextSize.factor / 2 + 1
        let start = CGPoint(x: from.x + (horizontal ? width * direction : 0),
                            y: from.y + (horizontal ? 0 : height * direction))
        let end = CGPoint(x: to.x - (horizontal ? (width + 4) * direction : 0),
                          y: to.y - (horizontal ? 0 : (height + 4) * direction))
        let bend = min(112, max(24, abs(horizontal ? end.x - start.x : end.y - start.y) * 0.47))
        func translate(_ amount: CGFloat, _ cross: CGFloat, from point: CGPoint) -> CGPoint {
            CGPoint(x: point.x + (horizontal ? amount * direction : cross),
                    y: point.y + (horizontal ? cross : amount * direction))
        }
        let curve = Path { path in
            path.move(to: start)
            path.addCurve(to: end, control1: translate(bend, 0, from: start),
                          control2: translate(-bend, 0, from: end))
        }
        let arrow = Path { path in
            path.move(to: translate(-7, -4, from: end))
            path.addLine(to: end)
            path.addLine(to: translate(-7, 4, from: end))
        }
        return (curve, arrow)
    }
}

private struct GoalForm: View {
    @State var goal: Goal
    let existing: Bool
    let goals: [Goal]
    let projects: [Project]
    var save: (Goal) -> Bool
    @State private var saveFailed = false

    private var cleanTitle: String { goal.title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var heading: String {
        if existing { return "Ziel bearbeiten" }
        return goal.parentID == nil ? "Neues Ziel" : "Neues Teilziel"
    }

    var body: some View {
        CanvasForm(heading: heading, actionTitle: "Speichern", disabled: cleanTitle.isEmpty) {
            var value = goal
            value.title = String(cleanTitle.prefix(180))
            value.notes = value.notes.trimmingCharacters(in: .whitespacesAndNewlines)
            let saved = save(value)
            saveFailed = !saved
            return saved
        } content: {
            TextField("Titel", text: $goal.title, prompt: Text("Was möchtest du erreichen?"))
                .textFieldStyle(.roundedBorder)
            TextField("Notizen", text: $goal.notes, axis: .vertical)
                .lineLimit(2...5)
                .textFieldStyle(.roundedBorder)
            Picker("Übergeordnetes Ziel", selection: $goal.parentID) {
                Text("Keines").tag(nil as UUID?)
                ForEach(goals.filter { Goal.canSetParent($0.id, for: goal.id, in: goals) }) { parent in
                    Text(goalChoiceTitle(parent, in: goals)).tag(Optional(parent.id))
                }
            }
            Picker("Projekt", selection: $goal.project) {
                Text("Ohne Projekt").tag(nil as UUID?)
                ForEach(projects) { project in Text(project.name).tag(Optional(project.id)) }
            }
            if saveFailed { Text("Das Ziel konnte nicht gespeichert werden.").foregroundStyle(Tone.rust) }
        }
    }
}

private struct CanvasLinkForm: View {
    let tasks: [Entry]
    let links: [TaskLink]
    @State var predecessor: UUID?
    @State var successor: UUID?
    var save: (TaskLink) -> Bool
    @State private var saveFailed = false

    private var link: TaskLink? {
        guard let predecessor, let successor else { return nil }
        return TaskLink(predecessor: predecessor, successor: successor)
    }

    private var validation: String? {
        guard let link else { return nil }
        if links.contains(link) { return "Diese Aufgaben sind in dieser Reihenfolge bereits verbunden." }
        if TaskLink.wouldCreateCycle(link, in: links) {
            return "Diese Reihenfolge würde einen Kreis in der Aufgabenkette erzeugen."
        }
        return nil
    }

    var body: some View {
        CanvasForm(heading: "Aufgaben verknüpfen", actionTitle: "Verknüpfen",
                   disabled: link == nil || validation != nil) {
            guard let link else { return false }
            let saved = save(link)
            saveFailed = !saved
            return saved
        } content: {
            Picker("Vorgänger", selection: $predecessor) {
                Text("Aufgabe auswählen").tag(nil as UUID?)
                ForEach(sortedTasks(tasks.filter { $0.id != successor })) { task in
                    Text(taskChoiceTitle(task)).tag(Optional(task.id))
                }
            }
            Picker("Nachfolger", selection: $successor) {
                Text("Aufgabe auswählen").tag(nil as UUID?)
                ForEach(sortedTasks(tasks.filter { $0.id != predecessor })) { task in
                    Text(taskChoiceTitle(task)).tag(Optional(task.id))
                }
            }
            if let validation {
                Text(validation).foregroundStyle(Tone.rust)
            } else if saveFailed {
                Text("Die Verknüpfung konnte nicht gespeichert werden.").foregroundStyle(Tone.rust)
            }
        }
        .onChange(of: predecessor) { _, _ in saveFailed = false }
        .onChange(of: successor) { _, _ in saveFailed = false }
    }
}

private struct CanvasAssignmentForm: View {
    let goal: Goal
    let goals: [Goal]
    let tasks: [Entry]
    var save: (Entry) -> Bool
    @State private var taskID: UUID?
    @State private var saveFailed = false

    private var task: Entry? { tasks.first { $0.id == taskID && $0.goalID != goal.id } }

    var body: some View {
        CanvasForm(heading: "Aufgabe zuordnen", actionTitle: "Zuordnen", disabled: task == nil) {
            guard let task else { return false }
            let saved = save(task)
            saveFailed = !saved
            return saved
        } content: {
            Text(goal.title).foregroundStyle(Tone.muted)
            Picker("Aufgabe", selection: $taskID) {
                Text("Aufgabe auswählen").tag(nil as UUID?)
                ForEach(sortedTasks(tasks.filter { $0.goalID != goal.id })) { item in
                    Text(taskChoiceTitle(item)).tag(Optional(item.id))
                }
            }
            if let previous = goals.first(where: { $0.id == task?.goalID }) {
                Text("Die Aufgabe wechselt von „\(previous.title)“ zu „\(goal.title)“.")
                    .foregroundStyle(Tone.muted)
            }
            if saveFailed { Text("Die Zuordnung konnte nicht gespeichert werden.").foregroundStyle(Tone.rust) }
        }
        .onChange(of: taskID) { _, _ in saveFailed = false }
    }
}

private struct CanvasForm<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    let heading: String
    let actionTitle: String
    let disabled: Bool
    var commit: () -> Bool
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(heading).font(.system(size: TextSize.title, weight: .semibold)).accessibilityAddTraits(.isHeader)
            content()
            HStack {
                Spacer()
                Button("Abbrechen") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(actionTitle) { if commit() { dismiss() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(disabled)
            }
            .padding(.top, 5)
        }
        .padding(22)
        .frame(width: 455)
        .background(Tone.canvas)
        .foregroundStyle(Tone.ink)
    }
}

struct EntryRelationships: View {
    let entryID: UUID
    let entries: [Entry]
    let goals: [Goal]
    let links: [TaskLink]
    @Binding var goalID: UUID?
    @Binding var predecessors: Set<UUID>
    @Binding var successors: Set<UUID>
    @State private var expanded: Bool?

    private var draft: [TaskLink] {
        links.filter { $0.predecessor != entryID && $0.successor != entryID }
            + predecessors.map { TaskLink(predecessor: $0, successor: entryID) }
            + successors.map { TaskLink(predecessor: entryID, successor: $0) }
    }

    var body: some View {
        if !goals.isEmpty {
            Picker("Ziel", selection: $goalID) {
                Text("Ohne Ziel").tag(nil as UUID?)
                ForEach(goals) { goal in Text(goalChoiceTitle(goal, in: goals)).tag(Optional(goal.id)) }
            }
        }
        let tasks = sortedTasks(entries.filter { $0.kind == .task && $0.id != entryID })
        if !tasks.isEmpty {
            DisclosureGroup("Vorgänger und Nachfolger", isExpanded: Binding(
                get: { expanded ?? (!predecessors.isEmpty || !successors.isEmpty) },
                set: { expanded = $0 }
            )) {
                let draftLinks = draft
                VStack(alignment: .leading, spacing: 10) {
                    relationGroup("Vorgänger", tasks: tasks, ids: $predecessors) {
                        !TaskLink.wouldCreateCycle(TaskLink(predecessor: $0, successor: entryID), in: draftLinks)
                    }
                    relationGroup("Nachfolger", tasks: tasks, ids: $successors) {
                        !TaskLink.wouldCreateCycle(TaskLink(predecessor: entryID, successor: $0), in: draftLinks)
                    }
                }
                .padding(.top, 8)
            }
        }
    }

    private func relationGroup(_ title: String, tasks: [Entry], ids: Binding<Set<UUID>>,
                               allowed: (UUID) -> Bool) -> some View {
        let assigned = tasks.filter { ids.wrappedValue.contains($0.id) }
        let options = tasks.filter { !ids.wrappedValue.contains($0.id) && allowed($0.id) }
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title).font(.system(size: TextSize.small, weight: .semibold))
                Spacer()
                Menu("\(title) hinzufügen") {
                    ForEach(options) { task in
                        Button(taskChoiceTitle(task)) { ids.wrappedValue.insert(task.id) }
                    }
                }
                .controlSize(.small)
                .disabled(options.isEmpty)
            }
            ForEach(assigned) { task in
                HStack {
                    Text(taskChoiceTitle(task))
                    Spacer(minLength: 4)
                    Button { ids.wrappedValue.remove(task.id) } label: { Image(systemName: "xmark.circle") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("\(task.title) als \(title) entfernen")
                }
                .font(.system(size: TextSize.small))
            }
        }
    }
}

private func sortedTasks(_ tasks: [Entry]) -> [Entry] {
    tasks.sorted {
        let order = $0.title.localizedStandardCompare($1.title)
        if order != .orderedSame { return order == .orderedAscending }
        return ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture)
    }
}

private func taskChoiceTitle(_ task: Entry) -> String {
    let date = task.due.map { displayDate($0, task.timed ? "d. MMM yyyy, HH:mm" : "d. MMM yyyy") }
    return ([task.title] + [date, task.completed == nil ? nil : "Erledigt"].compactMap { $0 })
        .joined(separator: " · ")
}

private func goalChoiceTitle(_ goal: Goal, in goals: [Goal]) -> String {
    guard let parent = goals.first(where: { $0.id == goal.parentID }) else { return goal.title }
    return "\(parent.title) / \(goal.title)"
}
