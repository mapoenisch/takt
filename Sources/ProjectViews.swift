import AppKit
import SwiftUI

struct ProjectEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var project: Project
    @State private var kind: ProjectKind
    @State private var directory: String?
    @State private var repositoryInput: String
    @State private var provider: AIProvider
    @State private var projectLink: String
    @State private var summary: String
    @State private var scan: Bool
    @State private var showSymbols = false
    @State private var confirmDelete = false
    var existing: Bool
    var save: (Project) -> Void
    var delete: () -> Void

    init(project: Project, existing: Bool, save: @escaping (Project) -> Void, delete: @escaping () -> Void) {
        _project = State(initialValue: project)
        _kind = State(initialValue: project.kind)
        _directory = State(initialValue: project.connection?.directory)
        _repositoryInput = State(initialValue: project.connection?.repository?.slug ?? "")
        _provider = State(initialValue: project.connection?.provider ?? .codex)
        _projectLink = State(initialValue: project.connection?.projectURL ?? "")
        _summary = State(initialValue: project.connection?.summary ?? "")
        _scan = State(initialValue: project.connection?.scan ?? false)
        self.existing = existing
        self.save = save
        self.delete = delete
    }

    private var name: String { project.name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var repository: GitHubReference? { GitHubReference(repositoryInput) }
    private var linkText: String { projectLink.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var activeIcon: String { project.symbol ?? kind.icon }

    private var valid: Bool {
        guard !name.isEmpty else { return false }
        switch kind {
        case .folder: return directory != nil
        case .github: return repository != nil
        case .ai: return linkText.isEmpty || ProjectConnection.safeURL(linkText) != nil
        case .idea: return true
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(existing ? "Projekt bearbeiten" : "Projekt erstellen")
                .font(.system(size: TextSize.title, weight: .semibold)).accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 22).padding(.vertical, 16)
            Rectangle().fill(Tone.line).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 17) {
                    kinds
                    TextField("Projektname", text: $project.name)
                        .textFieldStyle(.roundedBorder)
                    connectionFields
                    appearance
                    VStack(alignment: .leading, spacing: 5) {
                        Text(kind == .idea ? "Worum geht es?" : "Beschreibung").font(.system(size: TextSize.small, weight: .semibold))
                        TextField("Optional", text: $summary, axis: .vertical)
                            .textFieldStyle(.roundedBorder).lineLimit(2...4)
                            .accessibilityLabel("Projektbeschreibung")
                    }
                }
                .padding(22)
            }
            Rectangle().fill(Tone.line).frame(height: 1)
            HStack {
                if existing {
                    Button("Projekt löschen", role: .destructive) { confirmDelete = true }
                        .foregroundStyle(Tone.rust)
                }
                Spacer()
                Button("Abbrechen") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(existing ? "Speichern" : "Projekt erstellen") { finish() }
                    .keyboardShortcut(.defaultAction).disabled(!valid)
            }.padding(.horizontal, 22).padding(.vertical, 14)
        }
        .frame(width: 615, height: 610)
        .background(Tone.canvas).foregroundStyle(Tone.ink)
        .confirmationDialog("Projekt löschen und Einträge behalten?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Projekt löschen", role: .destructive) { delete(); dismiss() }
            Button("Abbrechen", role: .cancel) {}
        }
    }

    private var kinds: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Projektart").font(.system(size: TextSize.small, weight: .semibold)).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 2), spacing: 7) {
                ForEach(ProjectKind.allCases, id: \.self) { choice in
                    Button { kind = choice } label: {
                        HStack(spacing: 9) {
                            Image(systemName: choice.icon).font(.system(size: TextSize.heading, weight: .medium))
                                .foregroundStyle(choice == kind ? Tone.blue : Tone.muted)
                                .frame(width: 20)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(choice.title).font(.system(size: TextSize.small, weight: .semibold))
                                Text(choice.description).font(.system(size: TextSize.caption)).foregroundStyle(Tone.muted)
                            }
                            Spacer(minLength: 0)
                            if kind == choice {
                                Image(systemName: "checkmark").font(.system(size: TextSize.micro, weight: .semibold))
                                    .foregroundStyle(Tone.blue)
                            }
                        }
                        .multilineTextAlignment(.leading).padding(8).frame(minHeight: 47)
                        .overlay {
                            RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Tone.line).allowsHitTesting(false)
                        }
                    }.buttonStyle(RowStyle(selected: choice == kind)).accessibilityAddTraits(choice == kind ? .isSelected : [])
                }
            }
        }
    }

    @ViewBuilder private var connectionFields: some View {
        switch kind {
        case .folder:
            folderChooser(label: "Dateiordner")
            if directory != nil { scanToggle("Liest Markdown- und Textdateien aus diesem Ordner als Grundlage für Vorschläge.") }
        case .github:
            RepositoryChooser(value: $repositoryInput) { chosen in
                repositoryInput = chosen.slug
                if name.isEmpty { project.name = chosen.name }
            }
            if repository != nil {
                scanToggle("Liest offene Issues aus diesem Repository mit dem in der GitHub-CLI angemeldeten Konto.")
            }
        case .ai:
            VStack(alignment: .leading, spacing: 8) {
                Picker("Anbieter", selection: $provider) {
                    ForEach(AIProvider.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                TextField("Projektlink (optional)", text: $projectLink).textFieldStyle(.roundedBorder)
                if !linkText.isEmpty && ProjectConnection.safeURL(linkText) == nil {
                    Text("Gib einen vollständigen HTTPS-Link ein.").font(.system(size: TextSize.caption)).foregroundStyle(Tone.rust)
                }
                folderChooser(label: "Arbeitsordner (optional)")
                if directory != nil { scanToggle("Der Quellencheck liest Markdown und Text aus dem ausgewählten Arbeitsordner.") }
            }
        case .idea:
            EmptyView()
        }
    }

    private func scanToggle(_ explanation: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Toggle("Im Codex-Quellencheck berücksichtigen", isOn: $scan).toggleStyle(.switch)
            Text(explanation + " Codex erhält dafür Textauszüge.")
                .font(.system(size: TextSize.caption)).foregroundStyle(Tone.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func folderChooser(label: String) -> some View {
        HStack(spacing: 9) {
            VStack(alignment: .leading, spacing: 3) {
                Text(label).font(.system(size: TextSize.small, weight: .semibold))
                if let directory {
                    Text(directory).font(.system(size: TextSize.caption)).foregroundStyle(Tone.muted)
                        .lineLimit(1).truncationMode(.middle).help(directory)
                }
            }
            Spacer(minLength: 6)
            if let directory {
                Button {
                    self.directory = nil
                } label: {
                    Image(systemName: "xmark.circle").padding(4)
                }.buttonStyle(.plain)
                    .help("Ordnerverknüpfung entfernen").accessibilityLabel("Ordnerverknüpfung entfernen")
                    .accessibilityValue(directory)
            }
            Button(directory == nil ? "Ordner auswählen" : "Ordner ändern", action: selectFolder)
                .buttonStyle(ActionStyle(compact: true))
        }
        .padding(8).background(Tone.panel, in: RoundedRectangle(cornerRadius: Radius.control))
    }

    private func selectFolder() {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.canCreateDirectories = false
        picker.prompt = "Auswählen"
        picker.directoryURL = directory.map { URL(fileURLWithPath: $0, isDirectory: true) }
        guard picker.runModal() == .OK, let url = picker.url else { return }
        directory = url.resolvingSymlinksInPath().path
        if name.isEmpty { project.name = url.lastPathComponent }
    }

    private var appearance: some View {
        HStack {
            Button {
                showSymbols = true
            } label: {
                Label("Symbolbibliothek", systemImage: activeIcon)
                    .foregroundStyle(Tone.project(project.color))
            }.buttonStyle(ActionStyle(compact: true))
                .popover(isPresented: $showSymbols, arrowEdge: .bottom) {
                    SymbolLibrary(selected: project.symbol, defaultSymbol: kind.icon, color: project.color) { symbol in
                        project.symbol = symbol
                        showSymbols = false
                    }
                }
            Spacer()
            Picker("Farbe", selection: $project.color) {
                ForEach(Array(["Blau", "Grün", "Lila", "Ocker", "Rot"].enumerated()), id: \.offset) { index, label in
                    Label(label, systemImage: "circle.fill").tag(index)
                }
            }.fixedSize()
        }
    }

    private func finish() {
        guard valid else { return }
        let notes = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        let local = (kind == .folder || kind == .ai) ? directory : nil
        let remote = kind == .github ? repository : nil
        project.name = String(name.prefix(80))
        project.connection = ProjectConnection(kind: kind, directory: local, repository: remote,
                                               provider: kind == .ai ? provider : nil,
                                               projectURL: kind == .ai && !linkText.isEmpty ? ProjectConnection.safeURL(linkText)?.absoluteString : nil,
                                               summary: notes.isEmpty ? nil : String(notes.prefix(1000)),
                                               scan: scan && (local != nil || remote != nil))
        save(project)
        dismiss()
    }
}

private struct RepositoryChooser: View {
    @Binding var value: String
    var select: (GitHubReference) -> Void
    @State private var loading = false
    @State private var visible = false
    @State private var searched = false
    @State private var repositories: [GitHubProjects.Repository] = []
    @State private var error: String?
    @State private var filter = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                TextField("GitHub-Link oder owner/repo", text: $value).textFieldStyle(.roundedBorder)
                    .onSubmit {
                        if let reference = GitHubReference(value) { select(reference) }
                    }
                Button(visible ? "Liste schließen" : "Meine Repositories") {
                    visible.toggle()
                    if visible && !searched && !loading { fetch() }
                }.buttonStyle(ActionStyle(compact: true))
            }
            if !value.isEmpty && GitHubReference(value) == nil {
                Text("Gib den Repository-Stammlink oder Besitzer/Repository ein.").font(.system(size: TextSize.caption)).foregroundStyle(Tone.rust)
            }
            if visible {
                if loading {
                    HStack { ProgressView().controlSize(.small); Text("Repos werden geladen …").foregroundStyle(Tone.muted) }
                } else if let error {
                    HStack(alignment: .top, spacing: 8) {
                        Text(error).font(.system(size: TextSize.caption)).foregroundStyle(Tone.rust).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button("Erneut versuchen", action: fetch).buttonStyle(ActionStyle(compact: true))
                    }
                } else {
                    TextField("Repositories filtern", text: $filter).textFieldStyle(.roundedBorder)
                    let matches = repositories.filter { filter.isEmpty || $0.nameWithOwner.localizedStandardContains(filter) }
                    if matches.isEmpty {
                        Text("Keine passenden Repositories.").font(.system(size: TextSize.caption)).foregroundStyle(Tone.muted)
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 2) {
                                ForEach(matches) { record in
                                    Button {
                                        if let repo = GitHubReference(record.nameWithOwner) {
                                            select(repo)
                                            visible = false
                                        }
                                    } label: {
                                        HStack {
                                            Text(record.nameWithOwner).lineLimit(1)
                                            Spacer()
                                            if record.isPrivate {
                                                Label("Privat", systemImage: "lock").font(.system(size: TextSize.micro)).foregroundStyle(Tone.muted)
                                            }
                                        }.padding(.horizontal, 7).padding(.vertical, 6)
                                    }.buttonStyle(RowStyle())
                                }
                            }
                        }.frame(height: min(CGFloat(matches.count * 30), 146))
                    }
                }
            }
        }
    }

    private func fetch() {
        loading = true
        searched = true
        error = nil
        Task {
            let result = await Task.detached(priority: .utility) { Result { try GitHubProjects.repositories() } }.value
            switch result {
            case .success(let list): repositories = list
            case .failure(let failure): error = failure.localizedDescription
            }
            loading = false
        }
    }
}

struct ProjectContextView: View {
    var project: Project
    @Environment(\.openURL) private var openURL

    var body: some View {
        if let connection = project.connection {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Label(connection.provider?.rawValue ?? project.kind.title, systemImage: project.icon)
                        .font(.system(size: TextSize.small, weight: .semibold)).foregroundStyle(Tone.project(project.color))
                    if connection.activeSource {
                        Label("Im Quellencheck", systemImage: "scope").font(.system(size: TextSize.caption)).foregroundStyle(Tone.muted)
                    }
                }
                if let summary = connection.summary { Text(summary).foregroundStyle(Tone.muted).textSelection(.enabled) }
                if connection.folderURL != nil || connection.remoteURL != nil {
                    HStack(spacing: 8) {
                        if let folder = connection.folderURL {
                            Button { openURL(folder) } label: { Label(folder.lastPathComponent, systemImage: "folder") }
                                .buttonStyle(ActionStyle(compact: true)).help(folder.path)
                        }
                        if let link = connection.remoteURL {
                            Button { openURL(link) } label: {
                                Label(connection.repository?.slug ?? "Projekt öffnen", systemImage: "arrow.up.right")
                            }.buttonStyle(ActionStyle(compact: true))
                        }
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
