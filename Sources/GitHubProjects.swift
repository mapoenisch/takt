import Foundation

enum GitHubProjects {
    struct Repository: Decodable, Identifiable {
        var nameWithOwner: String
        var description: String?
        var isPrivate: Bool

        var id: String { nameWithOwner }
    }

    private struct Issue: Decodable {
        struct Assignee: Decodable { var login: String }
        var title: String
        var url: String
        var body: String?
        var number: Int
        var updatedAt: String
        var assignees: [Assignee]
    }

    static func repositories() throws -> [Repository] {
        let data = try request(["repo", "list", "--limit", "100", "--json", "nameWithOwner,description,isPrivate"], timeout: 18)
        return try JSONDecoder().decode([Repository].self, from: data)
    }

    static func sources(for reference: GitHubReference, project: String) throws -> [SourceText] {
        let data = try request(["issue", "list", "--repo", "github.com/" + reference.slug,
                                "--state", "open", "--limit", "10",
                                "--json", "title,url,body,number,updatedAt,assignees"], timeout: 12)
        let issues = try JSONDecoder().decode([Issue].self, from: data)
        return issues.sorted { lhs, rhs in
            if lhs.assignees.isEmpty != rhs.assignees.isEmpty { return !lhs.assignees.isEmpty }
            return lhs.updatedAt > rhs.updatedAt
        }.prefix(5).map { issue in
            let excerpt = String((issue.body ?? "").prefix(2200))
            let text = issue.title + "\n" + excerpt
            return SourceText(key: issue.url, label: "GitHub", title: "#\(issue.number) · \(issue.title)",
                              text: text, link: issue.url, context: "Offenes Issue im Projekt \(project)",
                              section: reference.slug, projectHint: project)
        }
    }

    private static func request(_ arguments: [String], timeout: TimeInterval) throws -> Data {
        guard let gh = executable() else {
            throw AnalysisProblem.message("Die GitHub-CLI fehlt. Du kannst einen Repository-Link direkt eingeben.")
        }
        let result = try ProcessRunner.run(gh, arguments, timeout: timeout,
                                           environment: ["GH_HOST": "github.com", "GH_PROMPT_DISABLED": "1",
                                                         "GH_NO_UPDATE_NOTIFIER": "1", "GH_PAGER": "cat"])
        guard result.status == 0 else {
            let error = result.error.lowercased()
            if error.contains("auth login") || error.contains("401") || error.contains("not logged") {
                throw AnalysisProblem.message("Melde dich in der GitHub-CLI an, um deine Repositories zu laden.")
            }
            throw AnalysisProblem.message("GitHub ist nicht erreichbar oder das Repository ist für das angemeldete Konto nicht freigegeben.")
        }
        return result.data
    }

    private static func executable() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let standard = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", home.appendingPathComponent(".local/bin/gh").path]
        let extra = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map { "\($0)/gh" }
        return (standard + extra).first(where: { FileManager.default.isExecutableFile(atPath: $0) })
            .map { URL(fileURLWithPath: $0) }
    }
}
