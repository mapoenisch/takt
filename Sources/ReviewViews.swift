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
                .font(.system(size: TextSize.caption, weight: .semibold)).foregroundStyle(Tone.blue)
            Text(issue.prompt).font(.system(size: TextSize.body, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
            if let evidence = issue.evidence {
                Text("„\(evidence)“").font(.system(size: TextSize.caption)).foregroundStyle(Tone.muted)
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
        .background(Tone.panel, in: RoundedRectangle(cornerRadius: Radius.card))
        .overlay { RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Tone.line).allowsHitTesting(false) }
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
                if recommended { Text("Empfohlen").font(.system(size: TextSize.micro, weight: .semibold)).foregroundStyle(Tone.blue) }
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
                Text("Erkannte Angaben").font(.system(size: TextSize.heading, weight: .semibold)).accessibilityAddTraits(.isHeader)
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
                                    .font(.system(size: TextSize.caption, weight: .medium)).foregroundStyle(Tone.muted)
                                    .frame(width: 124, alignment: .leading)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(fact.value).font(.system(size: TextSize.small, weight: .medium)).textSelection(.enabled)
                                    if showEvidence && !fact.evidence.isEmpty {
                                        Text([fact.section, "„\(fact.evidence)“"].compactMap { $0 }.joined(separator: " · "))
                                            .font(.system(size: TextSize.caption)).foregroundStyle(Tone.muted)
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
    var incomingText: String? = nil
    var consumeIncomingText: () -> Void = {}
    @State private var chooser = false
    @State private var targeted = false
    @State private var selected: UUID?
    @State private var text = ""
    @State private var showTextResult = false
    @FocusState private var textFocused: Bool
    @Environment(\.openURL) private var openURL

    private enum ScrollTarget {
        case result
    }

    var body: some View {
        ScrollViewReader { proxy in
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
                    fileHistory
                    if let file = store.files.first(where: { $0.id == selected }) ?? store.files.last {
                        fileDetail(file).id(ScrollTarget.result)
                    }
                }
            }
            .onAppear {
                receiveText()
                if let initialSelection {
                    selected = initialSelection
                    if incomingText == nil { proxy.scrollTo(ScrollTarget.result, anchor: .top) }
                }
            }
            .onChange(of: initialSelection) { _, id in
                if let id {
                    selected = id
                    proxy.scrollTo(ScrollTarget.result, anchor: .top)
                }
            }
            .onChange(of: store.importing) { _, importing in
                if !importing && showTextResult {
                    showTextResult = false
                    proxy.scrollTo(ScrollTarget.result, anchor: .top)
                }
            }
        }
        .fileImporter(isPresented: $chooser, allowedContentTypes: [.data], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { importURLs(urls) }
        }
        .onChange(of: incomingText) { receiveText() }
        .onChange(of: store.files.last?.id) { _, id in if let id { selected = id } }
    }

    private var fileHistory: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Importiert (\(store.files.count))")
                .font(.system(size: TextSize.heading, weight: .semibold)).accessibilityAddTraits(.isHeader)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(store.files.reversed()) { file in
                            VStack(spacing: 0) {
                                fileRow(file)
                                Rectangle().fill(Tone.line).frame(height: 1)
                            }
                            .id(file.id)
                        }
                    }
                }
                .frame(height: CGFloat(min(6, store.files.count)) * 36)
                .defaultScrollAnchor(.top)
                .accessibilityLabel("Importierte Dateien")
                .onAppear {
                    if let selection = selected ?? initialSelection { proxy.scrollTo(selection, anchor: .center) }
                }
                .onChange(of: selected) { _, selection in
                    if let selection { proxy.scrollTo(selection, anchor: .center) }
                }
            }
        }
    }

    private var dropArea: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: "tray.and.arrow.down").font(.system(size: TextSize.title, weight: .medium))
                    .foregroundStyle(Tone.blue).frame(width: 42, height: 42)
                    .background(Tone.wash, in: RoundedRectangle(cornerRadius: Radius.card))
                VStack(alignment: .leading, spacing: 4) {
                    Text(targeted ? "Zum Importieren loslassen" : "Dateien hier ablegen")
                        .font(.system(size: TextSize.heading, weight: .semibold)).accessibilityAddTraits(.isHeader)
                    Text("PDF, Word, Markdown, Text oder Bilder")
                        .font(.system(size: TextSize.small)).foregroundStyle(Tone.muted)
                }
                Spacer(minLength: 6)
                Button("Dateien auswählen") { chooser = true }
                    .buttonStyle(ActionStyle(primary: true)).disabled(store.importing)
            }
            Text("Takt liest Text und Scans aus. Codex analysiert die erkannten Textauszüge. Die Originaldatei bleibt lokal.")
                .font(.system(size: TextSize.caption)).foregroundStyle(Tone.muted).fixedSize(horizontal: false, vertical: true)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(targeted ? Tone.wash : Tone.panel, in: RoundedRectangle(cornerRadius: Radius.card))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.card)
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

    private func receiveText() {
        guard let incomingText,
              !incomingText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if !text.isEmpty { text += "\n\n" }
        text += incomingText
        textFocused = true
        consumeIncomingText()
    }

    private var textArea: some View {
        let canImport = !store.importing && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .leading, spacing: 10) {
            Text("Text schreiben oder einfügen")
                .font(.system(size: TextSize.heading, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            TextEditor(text: $text)
                .font(.system(size: TextSize.body))
                .focused($textFocused)
                .scrollContentBackground(.hidden)
                .padding(5)
                .frame(height: 110)
                .background(Tone.raised, in: RoundedRectangle(cornerRadius: Radius.control))
                .overlay {
                    RoundedRectangle(cornerRadius: Radius.control)
                        .strokeBorder(textFocused ? Tone.blue : Tone.line)
                        .allowsHitTesting(false)
                }
                .accessibilityLabel("Text für die Analyse")
            Text("Takt speichert den Text lokal. Codex analysiert die Textauszüge. Gefundene Aufgaben kannst du im Ergebnis prüfen und übernehmen.")
                .font(.system(size: TextSize.caption)).foregroundStyle(Tone.muted)
                .fixedSize(horizontal: false, vertical: true)
            Button("Text analysieren") {
                let submitted = text
                store.importText(submitted) {
                    showTextResult = true
                    if text == submitted { text = "" }
                }
            }
            .buttonStyle(ActionStyle(primary: true))
            .disabled(!canImport)
            .opacity(canImport ? 1 : 0.55)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(Tone.panel, in: RoundedRectangle(cornerRadius: Radius.card))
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
                    .font(.system(size: TextSize.caption, weight: .medium))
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
        let links = store.current.suggestions.filter { $0.entry.origin?.link == file.sourceURL.absoluteString }
        let completedLinks = store.entries.filter { $0.origin?.link == file.sourceURL.absoluteString }
        let openIssues = file.issues.filter { issue in !file.answers.contains(where: { $0.id == issue.id }) }
        return VStack(alignment: .leading, spacing: 15) {
            HStack(alignment: .top) {
                Text(file.name).font(.system(size: TextSize.title, weight: .semibold)).lineLimit(2)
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
                Text("Vorgeschlagene Einträge")
                    .font(.system(size: TextSize.heading, weight: .semibold)).accessibilityAddTraits(.isHeader)
            }
            TimelineView(.periodic(from: .now, by: 60)) { context in
                ProposalReviewList(store: store, proposals: links, now: context.date, openProposal: openProposal)
            }
            .id(file.id)
            if !completedLinks.isEmpty {
                Label(completedLinks.count == 1 ? "1 Eintrag im Plan" : "\(completedLinks.count) Einträge im Plan",
                      systemImage: "checkmark.circle")
                    .font(.system(size: TextSize.small)).foregroundStyle(Tone.pine)
            }
            ForEach(openIssues) { issue in
                ReviewChoiceCard(issue: issue) { selection in
                    store.answerFile(file.id, issue: issue, selection: selection)
                }
            }
            ForEach(file.answers) { answer in
                VStack(alignment: .leading, spacing: 3) {
                    Text(answer.prompt).foregroundStyle(Tone.muted).font(.system(size: TextSize.caption))
                    Label(answer.text, systemImage: "checkmark.circle").foregroundStyle(Tone.pine)
                }
            }
            if !file.facts.isEmpty { FactsList(facts: file.facts) }
            if file.status == .ready && file.facts.isEmpty && links.isEmpty && completedLinks.isEmpty &&
                openIssues.isEmpty && file.answers.isEmpty {
                Text("Keine relevanten Angaben oder nächsten Schritte gefunden.").foregroundStyle(Tone.muted)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(Tone.raised, in: RoundedRectangle(cornerRadius: Radius.card))
        .overlay { RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Tone.line).allowsHitTesting(false) }
    }
}
