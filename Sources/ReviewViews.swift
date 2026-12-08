import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ReviewChoiceCard: View {
    var issue: ReviewIssue
    var apply: (ReviewSelection) -> Void
    @State private var choice: Int?
    @State private var custom = ""

    private var selected: Int { choice ?? issue.preferred }
    private var decision: ReviewSelection { selected == -1 ? .custom(custom) : .choice(selected) }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(issue.kind.title, systemImage: issue.kind.symbol)
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(Tone.blue)
            Text(issue.prompt).font(.system(size: 13, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
            if let evidence = issue.evidence {
                Text("„\(evidence)“").font(.system(size: 11)).foregroundStyle(Tone.muted)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(issue.options.enumerated()), id: \.offset) { index, option in
                    optionRow(index, title: option.title, recommended: index == issue.preferred)
                }
                optionRow(-1, title: "Eigene Entscheidung")
            }
            if selected == -1 {
                TextField("Deine Entscheidung", text: $custom, axis: .vertical)
                    .textFieldStyle(.roundedBorder).lineLimit(1...4)
            }
            Button("Entscheidung anwenden") { apply(decision) }
                .buttonStyle(ActionStyle(compact: true)).disabled(!decision.valid)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tone.panel, in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Tone.line).allowsHitTesting(false) }
    }

    private func optionRow(_ index: Int, title: String, recommended: Bool = false) -> some View {
        Button {
            choice = index
        } label: {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: selected == index ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selected == index ? Tone.blue : Tone.muted).padding(.top, 1)
                Text(title).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 3)
                if recommended { Text("Empfohlen").font(.system(size: 10, weight: .semibold)).foregroundStyle(Tone.blue) }
            }
            .padding(.horizontal, 6).padding(.vertical, 6)
        }.buttonStyle(RowStyle(selected: selected == index))
            .accessibilityAddTraits(selected == index ? .isSelected : [])
    }
}

struct FactsList: View {
    var facts: [ExtractedFact]
    @State private var showEvidence = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Erkannte Angaben").font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button(showEvidence ? "Belege ausblenden" : "Belege anzeigen") {
                    showEvidence.toggle()
                }.buttonStyle(ActionStyle(compact: true))
            }
            ForEach(FactKind.allCases, id: \.self) { kind in
                let rows = facts.filter { $0.kind == kind }
                if !rows.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(rows) { fact in
                            HStack(alignment: .top, spacing: 11) {
                                Label(kind.title, systemImage: kind.symbol)
                                    .font(.system(size: 11, weight: .medium)).foregroundStyle(Tone.muted)
                                    .frame(width: 124, alignment: .leading)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(fact.value).font(.system(size: 12, weight: .medium)).textSelection(.enabled)
                                    if showEvidence && !fact.evidence.isEmpty {
                                        Text([fact.section, "„\(fact.evidence)“"].compactMap { $0 }.joined(separator: " · "))
                                            .font(.system(size: 11)).foregroundStyle(Tone.muted)
                                            .textSelection(.enabled)
                                    }
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }.padding(.vertical, 5)
                            Rectangle().fill(Tone.line).frame(height: 1)
                        }
                    }
                }
            }
        }
    }
}

struct FileDesk: View {
    @ObservedObject var store: PlannerStore
    var openProposal: (Suggestion) -> Void
    var initialSelection: UUID?
    @State private var chooser = false
    @State private var targeted = false
    @State private var selected: UUID?
    @State private var text = ""
    @FocusState private var textFocused: Bool
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 19) {
            dropArea
            textArea
            if store.importing {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Takt liest Text und prüft Fundstellen …").foregroundStyle(Tone.muted)
                }
            }
            ForEach(Array(store.importErrors.enumerated()), id: \.offset) { _, problem in
                Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Tone.rust)
            }
            if !store.files.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Importiert").font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
                    ForEach(store.files.reversed()) { file in
                        fileRow(file)
                        Rectangle().fill(Tone.line).frame(height: 1)
                    }
                }
                if let file = store.files.first(where: { $0.id == selected }) ?? store.files.last { fileDetail(file) }
            }
        }
        .fileImporter(isPresented: $chooser, allowedContentTypes: [.data], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { importURLs(urls) }
        }
        .onAppear { if let initialSelection { selected = initialSelection } }
        .onChange(of: store.files.last?.id) { _, id in if let id { selected = id } }
    }

    private var dropArea: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: "tray.and.arrow.down").font(.system(size: 19, weight: .medium))
                    .foregroundStyle(Tone.blue).frame(width: 42, height: 42)
                    .background(Tone.wash, in: RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 4) {
                    Text(targeted ? "Zum Importieren loslassen" : "Dateien hier ablegen")
                        .font(.system(size: 16, weight: .semibold)).accessibilityAddTraits(.isHeader)
                    Text("PDF, Word, Markdown, Text oder Bilder")
                        .font(.system(size: 12)).foregroundStyle(Tone.muted)
                }
                Spacer(minLength: 6)
                Button("Dateien auswählen") { chooser = true }
                    .buttonStyle(ActionStyle(primary: true)).disabled(store.importing)
            }
            Text("Takt liest Text und Scans aus. Codex analysiert die erkannten Textauszüge. Die Originaldatei bleibt lokal.")
                .font(.system(size: 11)).foregroundStyle(Tone.muted).fixedSize(horizontal: false, vertical: true)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(targeted ? Tone.wash : Tone.panel, in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(targeted ? Tone.blue : Tone.line, style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .allowsHitTesting(false)
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty, !store.importing else { return false }
            importURLs(urls)
            return true
        } isTargeted: { targeted = $0 }
    }

    private func importURLs(_ urls: [URL]) { store.importFiles(urls) }

    private var textArea: some View {
        let canImport = !store.importing && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .leading, spacing: 10) {
            Text("Text schreiben oder einfügen")
                .font(.system(size: 16, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            TextEditor(text: $text)
                .font(.system(size: 13))
                .focused($textFocused)
                .scrollContentBackground(.hidden)
                .padding(5)
                .frame(height: 110)
                .background(Tone.raised, in: RoundedRectangle(cornerRadius: 7))
                .overlay {
                    RoundedRectangle(cornerRadius: 7)
                        .strokeBorder(textFocused ? Tone.blue : Tone.line)
                        .allowsHitTesting(false)
                }
                .accessibilityLabel("Text für die Analyse")
            HStack(spacing: 12) {
                Text("Takt speichert den Text lokal als Textdatei. Codex analysiert die Textauszüge.")
                    .font(.system(size: 11)).foregroundStyle(Tone.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Text analysieren") {
                    let submitted = text
                    store.importText(submitted) {
                        if text == submitted { text = "" }
                    }
                }
                .buttonStyle(ActionStyle(primary: true))
                .disabled(!canImport)
                .opacity(canImport ? 1 : 0.55)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(Tone.panel, in: RoundedRectangle(cornerRadius: 10))
    }

    private func fileRow(_ file: ImportedFile) -> some View {
        let active = file.id == (selected ?? store.files.last?.id)
        return Button {
            selected = file.id
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "doc.text").foregroundStyle(Tone.blue).frame(width: 21)
                Text(file.name).fontWeight(active ? .semibold : .medium).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(statusTitle(file.status))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(file.status == .failed ? Tone.rust : Tone.muted)
            }.padding(.horizontal, 8).frame(minHeight: 34)
        }.buttonStyle(RowStyle(selected: active)).accessibilityAddTraits(active ? .isSelected : [])
    }

    private func statusTitle(_ status: ImportedFile.Status) -> String {
        switch status {
        case .queued: store.importing ? "In Arbeit" : "Ausstehend"
        case .ready: "Ausgewertet"
        case .partial: "Teilweise ausgewertet"
        case .failed: "Prüfen"
        }
    }

    private func fileDetail(_ file: ImportedFile) -> some View {
        let links = store.data.suggestions.filter { $0.entry.origin?.link == file.sourceURL.absoluteString }
        let completedLinks = store.data.entries.filter { $0.origin?.link == file.sourceURL.absoluteString }
        let openIssues = file.issues.filter { issue in !file.answers.contains(where: { $0.id == issue.id }) }
        return VStack(alignment: .leading, spacing: 15) {
            HStack(alignment: .top) {
                Text(file.name).font(.system(size: 18, weight: .semibold)).lineLimit(2)
                Spacer()
                if file.status != .ready {
                    Button("Erneut prüfen") { store.retryFile(file) }.buttonStyle(ActionStyle(compact: true))
                        .disabled(store.importing)
                }
                Button("Original öffnen") { openURL(file.sourceURL) }.buttonStyle(ActionStyle(compact: true))
            }
            ForEach(file.notes, id: \.self) { note in
                Label(note, systemImage: "info.circle").foregroundStyle(Tone.rust)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !links.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Vorgeschlagene Einträge").font(.system(size: 14, weight: .semibold))
                    ForEach(links) { proposal in
                        Button {
                            openProposal(proposal)
                        } label: {
                            HStack {
                                Label(proposal.entry.title, systemImage: proposal.entry.kind.symbol)
                                Spacer()
                                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                            }.padding(7).frame(maxWidth: .infinity, alignment: .leading)
                        }.buttonStyle(RowStyle()).foregroundStyle(Tone.blue)
                    }
                }
            }
            if !completedLinks.isEmpty {
                Text("\(completedLinks.count) Einträge bereits im Plan").font(.system(size: 11)).foregroundStyle(Tone.muted)
            }
            ForEach(openIssues) { issue in
                ReviewChoiceCard(issue: issue) { selection in
                    store.answerFile(file.id, issue: issue, selection: selection)
                }
            }
            ForEach(file.answers) { answer in
                VStack(alignment: .leading, spacing: 3) {
                    Text(answer.prompt).foregroundStyle(Tone.muted).font(.system(size: 11))
                    Label(answer.text, systemImage: "checkmark.circle").foregroundStyle(Tone.pine)
                }
            }
            if !file.facts.isEmpty { FactsList(facts: file.facts) }
            if file.status == .ready && file.facts.isEmpty && links.isEmpty && openIssues.isEmpty && file.answers.isEmpty {
                Text("Keine relevanten Angaben oder nächsten Schritte gefunden.").foregroundStyle(Tone.muted)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(Tone.raised, in: RoundedRectangle(cornerRadius: 9))
        .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Tone.line).allowsHitTesting(false) }
    }
}
