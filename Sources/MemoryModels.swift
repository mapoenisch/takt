import Foundation

enum WorkspaceDocumentScope: String, Codable {
    case memory
    case globalInstructions
    case projectInstructions
}

struct WorkspaceDocument: Identifiable, Codable, Equatable {
    static let maximumFileBytes = 128 * 1024

    var id = UUID()
    var name: String
    var body: String
    var scope: WorkspaceDocumentScope
    var projectID: UUID? = nil

    static func readText(from url: URL) throws -> String {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let attributes = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard attributes.isRegularFile == true else { throw DocumentReadError.unsupported }
        if let fileSize = attributes.fileSize, fileSize > maximumFileBytes {
            throw DocumentReadError.tooLarge
        }

        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let bytes = try file.read(upToCount: maximumFileBytes + 1) ?? Data()
        guard bytes.count <= maximumFileBytes else { throw DocumentReadError.tooLarge }
        guard let content = String(data: bytes, encoding: .utf8), !content.contains("\0") else {
            throw DocumentReadError.unsupported
        }
        return String(content.trimmingPrefix("\u{FEFF}"))
    }
}

private enum DocumentReadError: LocalizedError {
    case tooLarge
    case unsupported

    var errorDescription: String? {
        switch self {
        case .tooLarge: "Wähle eine Datei mit höchstens 128 KB."
        case .unsupported: "Wähle eine Textdatei in UTF-8."
        }
    }
}

struct WorkspaceMemory: Codable, Equatable {
    static let weeklyDocumentID = UUID(uuidString: "9816D7FB-FA04-44A1-9CEE-84C2618EFBC6")!
    var enabled = false
    var documents: [WorkspaceDocument] = []
    var weeklyReviewEnabledSince: Date?
    var weeklyReviewThrough: Date?
    var weeklyReviewUpdated: Date?

    var weeklyDocument: WorkspaceDocument? { documents.first { $0.id == Self.weeklyDocumentID } }

    func analysisContext(projectID: UUID?, includeGlobal: Bool = true) -> String {
        var sections: [String] = []
        if let projectID {
            sections.append(context(documents.filter {
                $0.scope == .projectInstructions && $0.projectID == projectID
            }, budget: 12_000))
        }
        if includeGlobal {
            sections.append(context(documents.filter { $0.scope == .globalInstructions }, budget: 12_000))
            if enabled {
                let manual = documents.filter { $0.scope == .memory && $0.id != Self.weeklyDocumentID }
                sections.append(context(manual, budget: weeklyDocument == nil ? 8_000 : 4_000))
                if var review = weeklyDocument {
                    review.body = String(review.body.suffix(4_000))
                    sections.append(context([review], budget: manual.isEmpty ? 8_000 : 4_000))
                }
            }
        }
        return sections.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    private func context(_ documents: [WorkspaceDocument], budget: Int) -> String {
        let sources = documents.compactMap { document -> (heading: String, body: String)? in
            let body = document.body.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty else { return nil }
            let name = document.name.split(whereSeparator: \.isNewline).joined(separator: " ")
            return (heading: "### \(name)\n", body: body)
        }
        var remaining = budget
        var parts: [String] = []
        for (index, source) in sources.enumerated() {
            let (heading, body) = source
            let share = remaining / (sources.count - index)
            let overhead = heading.utf8.count + 2
            guard share > overhead else { continue }
            var bytes = body.utf8.prefix(share - overhead)
            if bytes.count < body.utf8.count {
                // Remove the partial sequence at a UTF-8 scalar boundary, if present.
                while bytes.endIndex < body.utf8.endIndex, body.utf8[bytes.endIndex] & 0xC0 == 0x80 {
                    bytes = bytes.dropLast()
                }
            }
            guard !bytes.isEmpty else { continue }
            let snippet = String(decoding: bytes, as: UTF8.self)
            parts.append(heading + snippet)
            remaining -= overhead + bytes.count
        }
        return parts.joined(separator: "\n\n")
    }
}
