import Foundation

enum ProjectKind: String, Codable, CaseIterable {
    case folder, github, ai, idea

    var title: String {
        switch self {
        case .folder: "Dateiordner"
        case .github: "GitHub-Repository"
        case .ai: "KI-Projekt"
        case .idea: "Freies Projekt"
        }
    }

    var description: String {
        switch self {
        case .folder: "Vorhandenen Ordner auswählen"
        case .github: "Vorhandenes Repository verbinden"
        case .ai: "Anbieter und Projekt verknüpfen"
        case .idea: "Mit einer Idee beginnen"
        }
    }

    var icon: String {
        switch self {
        case .folder: "folder"
        case .github: "point.3.connected.trianglepath.dotted"
        case .ai: "sparkles"
        case .idea: "lightbulb"
        }
    }
}

enum AIProvider: String, Codable, CaseIterable {
    case codex = "Codex"
    case chatGPT = "ChatGPT"
    case claude = "Claude"
    case gemini = "Gemini"
    case other = "Anderer Anbieter"
}

struct GitHubReference: Codable, Equatable, Hashable {
    let owner: String
    let name: String
    var slug: String { "\(owner)/\(name)" }
    var url: URL { URL(string: "https://github.com/" + slug)! }

    init?(_ value: String) {
        let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let path: String
        if let components = URLComponents(string: cleaned), let scheme = components.scheme {
            guard scheme.lowercased() == "https", components.host?.lowercased() == "github.com",
                  components.user == nil, components.password == nil, components.port == nil,
                  components.query == nil, components.fragment == nil else { return nil }
            path = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        } else {
            path = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let repository = String(parts[1])
        let name = repository.hasSuffix(".git") ? String(repository.dropLast(4)) : repository
        let owner = String(parts[0])
        guard owner.wholeMatch(of: /[a-zA-Z0-9][a-zA-Z0-9-]{0,38}/) != nil,
              name.wholeMatch(of: /[a-zA-Z0-9_.-]{1,100}/) != nil, name != ".", name != ".." else { return nil }
        self.owner = owner
        self.name = name
    }
}

struct ProjectConnection: Codable, Equatable {
    var kind: ProjectKind = .idea
    var directory: String?
    var repository: GitHubReference?
    var provider: AIProvider?
    var projectURL: String?
    var summary: String?
    var scan = false

    var folderURL: URL? {
        guard let directory, !directory.isEmpty else { return nil }
        return URL(fileURLWithPath: directory, isDirectory: true)
    }

    var remoteURL: URL? {
        if let repository { return repository.url }
        return Self.safeURL(projectURL ?? "")
    }

    var activeSource: Bool { scan && (folderURL != nil || repository != nil) }

    static func safeURL(_ text: String) -> URL? {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: cleaned),
              components.scheme?.lowercased() == "https", let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil else { return nil }
        return components.url
    }
}
