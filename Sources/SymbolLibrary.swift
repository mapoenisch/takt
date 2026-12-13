import AppKit
import SwiftUI

struct SymbolLibrary: View {
    private enum Group: String, CaseIterable {
        case all = "Alle"
        case work = "Arbeit"
        case life = "Alltag"
        case learning = "Lernen"
        case tech = "Technik"
        case creative = "Kreativ"
    }

    private struct Icon: Identifiable {
        var id: String
        var title: String
        var group: Group
    }

    private static let catalog: [Icon] = {
        let collection: [(Group, [(String, String)])] = [
            (.work, [
                ("folder", "Ordner"), ("briefcase", "Beruf"), ("building.2", "Unternehmen"),
                ("person.2", "Team"), ("target", "Ziel"), ("flag", "Meilenstein"),
                ("calendar", "Kalender"), ("checklist", "Checkliste"), ("tray", "Eingang"),
                ("chart.bar", "Kennzahlen"), ("doc.text", "Dokument"), ("envelope", "E-Mail")
            ]),
            (.life, [
                ("house", "Wohnung"), ("key", "Schlüssel"), ("mappin", "Ort"),
                ("location", "Weg"), ("cart", "Einkauf"), ("wallet.bifold", "Budget"),
                ("heart", "Gesundheit"), ("leaf", "Natur"), ("figure.walk", "Unterwegs"),
                ("airplane", "Reise"), ("gift", "Geschenk"), ("phone", "Anruf")
            ]),
            (.learning, [
                ("book", "Buch"), ("graduationcap", "Weiterbildung"), ("pencil", "Schreiben"),
                ("text.book.closed", "Lernstoff"), ("rosette", "Zertifikat"), ("questionmark.circle", "Fragen"),
                ("brain.head.profile", "Wissen"), ("list.bullet.rectangle", "Prüfung"), ("bookmark", "Merkliste"),
                ("globe", "Sprachen"), ("clock", "Lernzeit"), ("books.vertical", "Bibliothek")
            ]),
            (.tech, [
                ("chevron.left.forwardslash.chevron.right", "Code"), ("point.3.connected.trianglepath.dotted", "GitHub-Repository"),
                ("terminal", "Terminal"), ("server.rack", "Server"), ("externaldrive", "Speicher"),
                ("cpu", "Computer"), ("sparkles", "Künstliche Intelligenz"), ("cloud", "Cloud"),
                ("network", "Netzwerk"), ("lock.shield", "Sicherheit"), ("link", "Verknüpfung"), ("wrench.and.screwdriver", "Werkzeuge")
            ]),
            (.creative, [
                ("lightbulb", "Idee"), ("paintpalette", "Design"), ("camera", "Foto"),
                ("photo", "Bild"), ("film", "Video"), ("music.note", "Musik"),
                ("mic", "Audio"), ("wand.and.stars", "Entwurf"), ("scissors", "Schnitt"),
                ("pencil.and.outline", "Skizze"), ("sun.max", "Inspiration"), ("star", "Favorit")
            ])
        ]
        return collection.flatMap { group, icons in
            icons.map { Icon(id: $0.0, title: $0.1, group: group) }
        }.filter { NSImage(systemSymbolName: $0.id, accessibilityDescription: nil) != nil }
    }()

    var selected: String?
    var defaultSymbol: String
    var color: Int
    var choose: (String?) -> Void
    @State private var group: Group = .all
    @State private var filter = ""
    @FocusState private var searchFocus: Bool

    private var matches: [Icon] {
        let text = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        return Self.catalog.filter {
            (group == .all || $0.group == group) &&
                (text.isEmpty || $0.title.localizedStandardContains(text) ||
                    $0.id.localizedStandardContains(text) || $0.group.rawValue.localizedStandardContains(text))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Symbolbibliothek").font(.system(size: TextSize.heading, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Standardsymbol") { choose(nil) }.buttonStyle(ActionStyle(compact: true))
            }
            TextField("Symbole suchen", text: $filter).textFieldStyle(.roundedBorder).focused($searchFocus)
            HStack(spacing: 3) {
                ForEach(Group.allCases, id: \.self) { category in
                    Button { group = category } label: {
                        Text(category.rawValue)
                            .font(.system(size: TextSize.caption, weight: group == category ? .semibold : .medium))
                            .foregroundStyle(group == category ? Tone.blue : Tone.muted)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, minHeight: 26)
                    }.buttonStyle(RowStyle(selected: group == category))
                        .accessibilityAddTraits(group == category ? .isSelected : [])
                }
            }.accessibilityLabel("Symbolkategorien")
            if matches.isEmpty {
                Text("Keine Symbole gefunden.").foregroundStyle(Tone.muted)
                    .frame(maxWidth: .infinity, minHeight: 159)
            } else {
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 8), spacing: 5) {
                        ForEach(matches) { icon in
                            let active = (selected ?? defaultSymbol) == icon.id
                            Button { choose(icon.id) } label: {
                                Image(systemName: icon.id).font(.system(size: TextSize.title, weight: .medium))
                                    .foregroundStyle(active ? Tone.project(color) : Tone.ink)
                                    .frame(maxWidth: .infinity, minHeight: 34)
                            }.buttonStyle(RowStyle(selected: active)).help(icon.title)
                                .accessibilityLabel(icon.title).accessibilityAddTraits(active ? .isSelected : [])
                        }
                    }
                }.frame(height: 190)
            }
        }
        .padding(14).frame(width: 415)
        .foregroundStyle(Tone.ink).background(Tone.canvas)
        .onAppear { searchFocus = true }
    }
}
