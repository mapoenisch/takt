import AppKit
import CryptoKit
import Foundation
import ImageIO
import PDFKit
import Vision

struct FileAnalysisResult {
    var file: ImportedFile
    var suggestions: [Suggestion]
}

enum FileAnalysis {
    private static let textExtensions: Set<String> = ["md", "markdown", "txt", "csv", "tsv", "log"]
    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "heif", "tif", "tiff", "bmp"]
    private static let officeExtensions: Set<String> = ["docx", "doc", "rtf", "odt"]
    private static let maximumFileBytes = 50 * 1024 * 1024
    private static let maximumCharacters = 93000

    static func register(_ selected: URL, directory: URL) throws -> ImportedFile {
        let accessible = selected.startAccessingSecurityScopedResource()
        defer { if accessible { selected.stopAccessingSecurityScopedResource() } }
        guard selected.isFileURL else { throw AnalysisProblem.message("Wähle eine lokale Datei oder einen Google-Docs-Export.") }
        let source = selected.resolvingSymlinksInPath()
        let ext = source.pathExtension.lowercased()
        if ext == "gdoc" { throw AnalysisProblem.message("Exportiere das Google-Dokument zuerst als DOCX oder PDF.") }
        guard textExtensions.contains(ext) || imageExtensions.contains(ext) ||
                officeExtensions.contains(ext) || ext == "pdf" else {
            throw AnalysisProblem.message("Das Format „.\(ext)“ ist für den Import nicht verfügbar.")
        }
        let values = try source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize, size > 0 else {
            throw AnalysisProblem.message("Die Datei ist leer oder nicht lesbar.")
        }
        guard size <= maximumFileBytes else { throw AnalysisProblem.message("Die Datei überschreitet 50 MB.") }
        let data = try Data(contentsOf: source, options: [.mappedIfSafe])
        return try storeImport(data, name: selected.lastPathComponent, ext: ext, directory: directory)
    }

    static func registerText(_ text: String, directory: URL) throws -> ImportedFile {
        let name = "Texteingabe \(displayDate(.now, "dd.MM.yyyy HH-mm-ss")).txt"
        return try storeImport(Data(text.utf8), name: name, ext: "txt", directory: directory)
    }

    private static func storeImport(_ data: Data, name: String, ext: String, directory: URL) throws -> ImportedFile {
        guard data.count <= maximumFileBytes else { throw AnalysisProblem.message("Der Import überschreitet 50 MB.") }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let target = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        try data.write(to: target, options: .atomic)
        do {
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        } catch {
            try? FileManager.default.removeItem(at: target)
            throw error
        }
        return ImportedFile(name: name, storedName: target.lastPathComponent, sha256: hash, sourceURL: target)
    }

    static func analyze(_ file: ImportedFile, entries: [Entry], projects: [Project], focuses: [String],
                        memory: WorkspaceMemory = WorkspaceMemory()) -> FileAnalysisResult {
        var document = file
        var suggestions: [Suggestion] = []
        do {
            let (sources, extractionNotes) = try sources(for: file)
            var notes = extractionNotes
            var facts: [ExtractedFact] = []
            var issues: [ReviewIssue] = []
            var analyzed = 0
            for index in stride(from: 0, to: sources.count, by: 4) {
                let batch = Array(sources[index..<min(index + 4, sources.count)])
                do {
                    let result = try Analyzer.codex(sources: batch, entries: entries + suggestions.map(\.entry),
                                                    projects: projects, focuses: focuses, now: .now, document: true, memory: memory)
                    let proposed = result.suggestions.compactMap {
                        Analyzer.proposal(for: $0, from: batch, projects: projects, focuses: focuses, entries: entries)
                    }
                    suggestions += proposed
                    facts += Analyzer.validatedFacts(result.facts, sources: batch)
                    facts += proposed.flatMap { $0.entry.detail?.facts ?? [] }
                    issues += Analyzer.validatedIssues(result.issues, sources: batch)
                    analyzed += batch.count
                } catch {
                    notes.append(error.localizedDescription)
                    break
                }
            }
            var issueKeys = Set<String>()
            let previouslyAnswered = Dictionary(uniqueKeysWithValues: file.issues.compactMap { issue in
                file.answers.contains(where: { $0.id == issue.id }) ? (issueKey(issue), issue.id) : nil
            })
            // Keep reviewed answers when an import is retried and wording survives.
            document.issues = (analyzed < sources.count ? file.issues + issues : issues)
                .filter { issueKeys.insert(issueKey($0)).inserted }
                .map { issue in
                    var current = issue
                    if let id = previouslyAnswered[issueKey(issue)] { current.id = id }
                    return current
                }
            document.facts = ExtractedFact.distinct(analyzed < sources.count ? file.facts + facts : facts)
            document.notes = Array(Set(notes)).sorted()
            document.status = analyzed == 0 ? .failed : notes.isEmpty && analyzed == sources.count ? .ready : .partial
        } catch {
            document.status = .failed
            document.notes = [error.localizedDescription]
        }
        return FileAnalysisResult(file: document, suggestions: suggestions)
    }

    private static func issueKey(_ issue: ReviewIssue) -> String {
        "\(issue.kind.rawValue)|\(issue.prompt.lowercased())"
    }

    static func sources(for file: ImportedFile) throws -> ([SourceText], [String]) {
        let url = file.sourceURL
        let ext = url.pathExtension.lowercased()
        var segments: [(section: String, text: String)] = []
        var notes: [String] = []
        if ext == "pdf" {
            guard let pdf = PDFDocument(url: url), !pdf.isLocked else {
                throw AnalysisProblem.message("Das PDF ist beschädigt oder passwortgeschützt.")
            }
            if pdf.pageCount > 40 { notes.append("Die ersten 40 von \(pdf.pageCount) PDF-Seiten wurden berücksichtigt.") }
            for index in 0..<min(40, pdf.pageCount) {
                guard let page = pdf.page(at: index) else { continue }
                let embedded = page.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                var text = embedded
                if embedded.count < 90 {
                    do {
                        if let rendered = try recognize(page: page), !rendered.isEmpty, rendered.count > embedded.count {
                            text = rendered
                        }
                    } catch {
                        if text.isEmpty { notes.append("PDF-Seite \(index + 1) konnte nicht gelesen werden.") }
                    }
                }
                if !text.isEmpty { segments.append(("Seite \(index + 1)", text)) }
                else if !notes.contains("PDF-Seite \(index + 1) konnte nicht gelesen werden.") {
                    notes.append("Auf PDF-Seite \(index + 1) wurde kein lesbarer Text erkannt.")
                }
            }
        } else if imageExtensions.contains(ext) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
                throw AnalysisProblem.message("Das Bild konnte nicht geladen werden.")
            }
            var text = ""
            let pages = min(CGImageSourceGetCount(source), 12)
            for index in 0..<pages {
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 3600
                ]
                if let image = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary) {
                    text = try recognize(image: image)
                    if !text.isEmpty { segments.append((pages == 1 ? "Bildtext" : "Bild \(index + 1)", text)) }
                }
            }
            if CGImageSourceGetCount(source) > pages {
                notes.append("Bei der mehrseitigen Bilddatei wurden die ersten \(pages) Seiten berücksichtigt.")
            }
        } else if officeExtensions.contains(ext) {
            let result = try ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/textutil"),
                                               ["-convert", "txt", "-stdout", "-noload", "-nostore", url.path], timeout: 35)
            guard result.status == 0, let text = String(data: result.data, encoding: .utf8) else {
                throw AnalysisProblem.message("Der Text in der Office-Datei konnte nicht gelesen werden.")
            }
            segments = [("Dokumenttext", text)]
        } else {
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            let bom = Array(data.prefix(2))
            let encodings: [String.Encoding] = (bom == [0xFF, 0xFE] || bom == [0xFE, 0xFF])
                ? [.utf16, .utf8, .windowsCP1252, .isoLatin1]
                : [.utf8, .windowsCP1252, .isoLatin1]
            guard let text = encodings.lazy.compactMap({ String(data: data, encoding: $0) }).first else {
                throw AnalysisProblem.message("Die Zeichenkodierung der Datei konnte nicht gelesen werden.")
            }
            segments = [("Dateitext", text)]
        }
        var chunks: [SourceText] = []
        var remaining = maximumCharacters
        for segment in segments where remaining > 0 {
            let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let sample = String(text.prefix(remaining))
            remaining -= sample.count
            let pieces = slices(sample, size: 5400)
            for (index, piece) in pieces.enumerated() {
                let section = pieces.count == 1 ? segment.section : "\(segment.section), Abschnitt \(index + 1)"
                chunks.append(SourceText(key: "file:\(file.sha256)", label: "Datei", title: file.name,
                                         text: piece, link: url.absoluteString, section: section))
            }
        }
        if remaining <= 0 { notes.append("Die Textgrenze für einen Import wurde erreicht. Für mehr Inhalt teile die Datei auf.") }
        guard !chunks.isEmpty else { throw AnalysisProblem.message("In der Datei wurde kein lesbarer Text erkannt.") }
        return (chunks, notes)
    }

    private static func slices(_ text: String, size: Int) -> [String] {
        var pieces: [String] = []
        var start = text.startIndex
        while start < text.endIndex {
            let limit = text.index(start, offsetBy: size, limitedBy: text.endIndex) ?? text.endIndex
            if limit == text.endIndex {
                pieces.append(String(text[start..<limit]))
                break
            }
            let lateStart = text.index(limit, offsetBy: -600)
            let end = text[lateStart..<limit].lastIndex(of: "\n") ?? limit
            pieces.append(String(text[start..<end]))
            start = text.index(end, offsetBy: -280)
        }
        return pieces
    }

    private static func recognize(image: CGImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["de-DE", "en-US"]
        request.usesLanguageCorrection = true
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    private static func recognize(page: PDFPage) throws -> String? {
        guard let reference = page.pageRef else { return nil }
        let bounds = page.bounds(for: .mediaBox)
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let scale = min(3, 2500 / max(bounds.width, bounds.height))
        let width = max(Int((bounds.width * scale).rounded()), 1)
        let height = max(Int((bounds.height * scale).rounded()), 1)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(rect)
        context.concatenate(reference.getDrawingTransform(.mediaBox, rect: rect, rotate: 0, preserveAspectRatio: true))
        context.drawPDFPage(reference)
        guard let image = context.makeImage() else { return nil }
        return try recognize(image: image)
    }
}
