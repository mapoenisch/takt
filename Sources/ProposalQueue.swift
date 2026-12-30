import SwiftUI

extension Suggestion {
    var reviewSourceURL: URL? {
        guard let value = entry.origin?.link, let url = URL(string: value),
              let scheme = url.scheme?.lowercased(), ["file", "https", "http", "message"].contains(scheme) else {
            return nil
        }
        if PortalMailSignal.isPortal(self) || entry.origin?.label == PortalMailSignal.sourceLabel {
            return value == PortalMailSignal.portalURL ? url : nil
        }
        return url
    }
}

struct ProposalQueue: View {
    @ObservedObject var store: PlannerStore
    var now: Date
    var openProposal: (Suggestion) -> Void
    var openImportedFile: (UUID) -> Void
    var openSources: () -> Void
    @State private var segment = Segment.open

    private enum Segment: Hashable {
        case open, deferred
    }

    @ViewBuilder private func filters(open: Int, deferred: Int) -> some View {
        filterButton("Offen (\(open))", value: .open)
        filterButton("Zurückgestellt (\(deferred))", value: .deferred)
    }

    private func filterButton(_ title: String, value: Segment) -> some View {
        let selected = segment == value
        return Button {
            segment = value
        } label: {
            Text(title)
                .font(.system(size: TextSize.small, weight: selected ? .bold : .medium))
                .foregroundStyle(selected ? Tone.canvas : Tone.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(selected ? Tone.ink : Tone.panel, in: RoundedRectangle(cornerRadius: Radius.control))
        }
        .buttonStyle(RowStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    var body: some View {
        let all = store.suggestions
        let open = all.filter { $0.isAvailable(at: now) }
        let deferred = all.filter { !$0.isAvailable(at: now) }
        let visible = segment == .open ? open : deferred
        LazyVStack(alignment: .leading, spacing: 14) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) { filters(open: open.count, deferred: deferred.count) }
                VStack(alignment: .leading, spacing: 4) { filters(open: open.count, deferred: deferred.count) }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Vorschläge filtern")

            ProposalReviewList(store: store, proposals: visible, now: now,
                               openProposal: openProposal, openImportedFile: openImportedFile,
                               filtersByDeferral: true)

            if visible.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    if segment == .deferred {
                        Text("Keine zurückgestellten Vorschläge").font(.headline)
                    } else {
                        Text("Keine Vorschläge offen").font(.headline)
                        if all.isEmpty {
                            Text("Nach einem Quellencheck erscheinen hier erkannte Aufgaben und Termine.")
                                .foregroundStyle(Tone.muted)
                            Button("Quellen & Check öffnen", action: openSources)
                                .buttonStyle(ActionStyle(compact: true))
                        } else {
                            Button("Zurückgestellte Vorschläge anzeigen") { segment = .deferred }
                                .buttonStyle(ActionStyle(compact: true))
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Tone.raised, in: RoundedRectangle(cornerRadius: Radius.small))
            }
        }
    }
}

struct ProposalReviewList: View {
    @ObservedObject var store: PlannerStore
    var proposals: [Suggestion]
    var now: Date
    var openProposal: (Suggestion) -> Void
    var openImportedFile: ((UUID) -> Void)?
    var filtersByDeferral = false

    @State private var feedback: Feedback?
    @State private var discarded: Suggestion?
    @State private var showKeyHelp = false
    @FocusState private var focusedProposal: String?
    @Environment(\.openURL) private var openURL

    private struct Feedback {
        var title: String
        var failed: Bool
    }

    var body: some View {
        ScrollViewReader { proxy in
            LazyVStack(alignment: .leading, spacing: 12) {
                if let feedback {
                    Label(feedback.title, systemImage: feedback.failed ? "exclamationmark.circle" : "checkmark.circle")
                        .foregroundStyle(feedback.failed ? Tone.rust : Tone.pine)
                        .font(.system(size: TextSize.small))
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let discarded {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) { undoBanner(discarded) }
                        VStack(alignment: .leading, spacing: 6) { undoBanner(discarded) }
                    }
                }
                if !proposals.isEmpty {
                    // Die Kurzhilfe erscheint auf Wunsch oder sobald eine Karte den Tastaturfokus hat.
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Button { showKeyHelp.toggle() } label: {
                            Label("Tastaturaktionen", systemImage: "keyboard")
                                .font(.system(size: TextSize.caption))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Tone.muted)
                        .accessibilityHint("Zeigt oder verbirgt die Tastenkürzel für Vorschlagskarten")
                        if showKeyHelp || focusedProposal != nil {
                            Text("↑ ↓ wechseln · ↵ öffnen · A übernehmen · R zurückstellen · ⌫ verwerfen")
                                .font(.system(size: TextSize.caption)).foregroundStyle(Tone.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                ForEach(proposals) { proposal in
                    card(proposal, proxy: proxy)
                        .id(proposal.id)
                }
            }
        }
        .onChange(of: store.isDemo) {
            feedback = nil
            discarded = nil
        }
    }

    @ViewBuilder private func undoBanner(_ proposal: Suggestion) -> some View {
        Text("„\(proposal.entry.title)“ verworfen")
            .foregroundStyle(Tone.muted)
            .font(.system(size: TextSize.small))
            .fixedSize(horizontal: false, vertical: true)
        Button("Rückgängig") {
            if store.restoreDiscardedProposal(proposal) {
                discarded = nil
                feedback = Feedback(title: "Vorschlag wiederhergestellt.", failed: false)
            } else {
                showFailure()
            }
        }
        .buttonStyle(ActionStyle(compact: true))
    }

    @ViewBuilder private func entryLabels(_ proposal: Suggestion) -> some View {
        let entry = proposal.entry
        Label(proposal.targetEntryID == nil ? entry.kind.title : "Aktualisierung",
              systemImage: proposal.targetEntryID == nil ? entry.kind.symbol : "arrow.clockwise")
        Label(entryDate(entry), systemImage: "calendar")
    }

    private func card(_ proposal: Suggestion, proxy: ScrollViewProxy) -> some View {
        let entry = proposal.entry
        let pending = entry.detail?.pending.count ?? 0
        let available = proposal.isAvailable(at: now)
        return PaperSheet { VStack(alignment: .leading, spacing: 9) {
            Text(entry.title)
                .font(.system(size: TextSize.heading, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { entryLabels(proposal) }
                VStack(alignment: .leading, spacing: 4) { entryLabels(proposal) }
            }
            .font(.system(size: TextSize.caption)).foregroundStyle(Tone.muted)
            if let focus = entry.detail?.focus {
                Label(focus, systemImage: "scope").font(.system(size: TextSize.caption)).foregroundStyle(Tone.muted)
            }
            if pending > 0 {
                Label(pending == 1 ? "1 Entscheidung offen" : "\(pending) Entscheidungen offen",
                      systemImage: "questionmark.circle")
                    .font(.system(size: TextSize.caption, weight: .medium)).foregroundStyle(Tone.blue)
            }
            if !available, let until = proposal.deferredUntil {
                Label("Zurückgestellt bis \(timestamp(until))", systemImage: "clock")
                    .font(.system(size: TextSize.caption)).foregroundStyle(Tone.muted)
            }
            if !proposal.reason.isEmpty {
                Text(proposal.reason).foregroundStyle(Tone.muted).fixedSize(horizontal: false, vertical: true)
            }
            if let origin = entry.origin { evidence(for: proposal, origin: origin) }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { actions(for: proposal, available: available, proxy: proxy) }
                VStack(alignment: .leading, spacing: 7) { actions(for: proposal, available: available, proxy: proxy) }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.bottom, 10)
        .overlay {
            RoundedRectangle(cornerRadius: Radius.small)
                .strokeBorder(Tone.ink, lineWidth: 2)
                .padding(.bottom, 10)
                .opacity(focusedProposal == proposal.id ? 1 : 0)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Vorschlag zu \(entry.title)")
        .focusable()
        .focused($focusedProposal, equals: proposal.id)
        .onKeyPress(phases: .down) { press in
            handleKey(press, proposal: proposal, available: available, proxy: proxy)
        }
    }

    private func evidence(for proposal: Suggestion, origin: Origin) -> some View {
        let url = proposal.reviewSourceURL
        let imported = url.flatMap { url in store.files.first { $0.sourceURL == url } }
        let sourceDate = proposal.sourceDate.map(timestamp) ?? imported.map { "Importiert am \(timestamp($0.added))" }
        let source = [origin.label, origin.title, proposal.sourceSection, sourceDate]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 6) {
            Text(source)
                .font(.system(size: TextSize.caption, weight: .medium)).foregroundStyle(Tone.muted)
                .fixedSize(horizontal: false, vertical: true)
            if !origin.evidence.isEmpty {
                Text("„\(origin.evidence)“").textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            if let url {
                if let openImportedFile, let file = imported {
                    Button("In Dateien öffnen") { openImportedFile(file.id) }
                        .buttonStyle(ActionStyle(compact: true))
                } else {
                    Button(PortalMailSignal.isPortal(proposal) ? "BA-Portal öffnen" : "Quelle öffnen") {
                        openURL(url)
                    }
                    .buttonStyle(ActionStyle(compact: true))
                }
            }
        }
        .padding(.top, 10).frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Rectangle().fill(Tone.line).frame(height: 1) }
    }

    @ViewBuilder private func actions(for proposal: Suggestion, available: Bool, proxy: ScrollViewProxy) -> some View {
        let direct = available && proposal.canAcceptDirectly
        if direct {
            Button("Übernehmen") { accept(proposal, proxy: proxy) }
                .buttonStyle(ActionStyle(primary: true, compact: true))
        }
        Button(direct ? "Bearbeiten" : "Prüfen & bearbeiten") { openProposal(proposal) }
            .buttonStyle(ActionStyle(primary: available && !direct, compact: true))
        Button(available ? "Zurückstellen" : "Zurückholen") { changeDeferral(proposal, available: available, proxy: proxy) }
            .buttonStyle(ActionStyle(primary: !available, compact: true))
            .help(available ? "Bis morgen um 9 Uhr zurückstellen" : "Zurück in die offenen Vorschläge")
        Button("Verwerfen", role: .destructive) { discard(proposal, proxy: proxy) }
            .buttonStyle(ActionStyle(compact: true))
    }

    private func handleKey(_ press: KeyPress, proposal: Suggestion, available: Bool,
                           proxy: ScrollViewProxy) -> KeyPress.Result {
        guard press.modifiers.isEmpty else { return .ignored }
        switch press.key {
        case .upArrow: moveFocus(from: proposal.id, offset: -1, proxy: proxy)
        case .downArrow: moveFocus(from: proposal.id, offset: 1, proxy: proxy)
        case .return: openProposal(proposal)
        case "a" where available && proposal.canAcceptDirectly: accept(proposal, proxy: proxy)
        case "r": changeDeferral(proposal, available: available, proxy: proxy)
        case .delete: discard(proposal, proxy: proxy)
        default: return .ignored
        }
        return .handled
    }

    private func accept(_ proposal: Suggestion, proxy: ScrollViewProxy) {
        if store.acceptProposalDirectly(proposal.id, now: now) {
            feedback = Feedback(title: "„\(proposal.entry.title)“ in den Plan übernommen.", failed: false)
            focusAfterRemoving(proposal.id, proxy: proxy)
        } else {
            showFailure()
        }
    }

    private func changeDeferral(_ proposal: Suggestion, available: Bool, proxy: ScrollViewProxy) {
        let calendar = plannerCalendar
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now.addingTimeInterval(86_400)
        let nextMorning = available
            ? calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) ?? tomorrow
            : nil
        if store.setProposalDeferral(proposal.id, until: nextMorning) {
            feedback = Feedback(title: nextMorning.map { "Zurückgestellt bis \(timestamp($0))." }
                                ?? "Vorschlag wieder offen.", failed: false)
            if filtersByDeferral { focusAfterRemoving(proposal.id, proxy: proxy) }
        } else {
            showFailure()
        }
    }

    private func discard(_ proposal: Suggestion, proxy: ScrollViewProxy) {
        if store.resolve(proposal, accepting: nil) {
            discarded = proposal
            feedback = nil
            focusAfterRemoving(proposal.id, proxy: proxy)
        } else {
            showFailure()
        }
    }

    private func showFailure() {
        feedback = Feedback(title: store.storageError ?? "Die Änderung konnte nicht gespeichert werden.", failed: true)
    }

    private func moveFocus(from id: String, offset: Int, proxy: ScrollViewProxy) {
        guard let index = proposals.firstIndex(where: { $0.id == id }),
              proposals.indices.contains(index + offset) else { return }
        let next = proposals[index + offset].id
        proxy.scrollTo(next, anchor: .center)
        focusedProposal = next
    }

    private func focusAfterRemoving(_ id: String, proxy: ScrollViewProxy) {
        guard focusedProposal == id else { return }
        let offset = proposals.last?.id == id ? -1 : 1
        moveFocus(from: id, offset: offset, proxy: proxy)
    }

    private func entryDate(_ entry: Entry) -> String {
        guard let date = entry.due else { return "Ohne Datum" }
        return entry.timed ? timestamp(date) : displayDate(date, "dd.MM.yyyy")
    }

    private func timestamp(_ date: Date) -> String { displayDate(date, "dd.MM.yyyy, HH:mm") + " Uhr" }
}
