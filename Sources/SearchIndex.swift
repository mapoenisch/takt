import Foundation

struct SearchIndex {
    private var entries: [UUID: String] = [:]
    private var proposals: [String: String] = [:]
    private var files: [UUID: String] = [:]

    init(entries: [Entry], proposals: [Suggestion], files: [ImportedFile], projects: [Project]) {
        let names = Dictionary(projects.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        func indexedText(_ entry: Entry) -> String {
            [entry.title, entry.notes, entry.origin?.title ?? "", entry.origin?.evidence ?? "",
             entry.detail?.focus ?? "", entry.project.flatMap { names[$0] } ?? ""]
            .joined(separator: " ") + " " + (entry.detail?.facts ?? []).map(\.value).joined(separator: " ")
        }
        for entry in entries { self.entries[entry.id] = indexedText(entry) }
        for proposal in proposals {
            self.proposals[proposal.id] = indexedText(proposal.entry) + " " + proposal.reason
        }
        for file in files {
            self.files[file.id] = file.name + " " + file.facts.map(\.value).joined(separator: " ")
        }
    }

    struct Hits {
        var items: [Entry]
        var proposals: [Suggestion]
        var documents: [ImportedFile]
    }

    func results(for search: String, entries: [Entry], suggestions: [Suggestion], files: [ImportedFile]) -> Hits {
        let terms = search.split(whereSeparator: \.isWhitespace).map(String.init)
        func matches(_ text: String) -> Bool {
            !Task.isCancelled && terms.allSatisfy { text.localizedStandardContains($0) }
        }
        let items = entries.filter { matches(self.entries[$0.id] ?? $0.title) }.sorted(by: Entry.ordered)
        let proposals = suggestions.filter { matches(self.proposals[$0.id] ?? $0.entry.title) }
        let documents = files.filter { matches(self.files[$0.id] ?? $0.name) }
        return Hits(items: items, proposals: proposals, documents: documents)
    }
}

extension Entry {
    static func ordered(_ lhs: Entry, _ rhs: Entry) -> Bool {
        let left = lhs.due ?? .distantFuture
        let right = rhs.due ?? .distantFuture
        if left != right { return left < right }
        if lhs.priority != rhs.priority { return lhs.priority == .high }
        return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
    }
}
