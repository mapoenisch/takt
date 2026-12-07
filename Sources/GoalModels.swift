import Foundation

struct Goal: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String
    var notes: String = ""
    var parentID: UUID?
    var project: UUID?

    static func canSetParent(_ candidate: UUID?, for goalID: UUID, in goals: [Goal]) -> Bool {
        guard let candidate else { return true }
        let byID = Dictionary(goals.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var visited: Set<UUID> = [goalID]
        var next: UUID? = candidate
        while let id = next {
            guard visited.insert(id).inserted, let goal = byID[id] else { return false }
            next = goal.parentID
        }
        return true
    }
}

struct TaskLink: Identifiable, Codable, Hashable {
    var predecessor: UUID
    var successor: UUID
    var id: Self { self }

    static func wouldCreateCycle(_ link: Self, in links: [Self]) -> Bool {
        let outgoing = Dictionary(grouping: links, by: \.predecessor)
        var visited: Set<UUID> = []
        var pending = [link.successor]
        while let next = pending.popLast() {
            if next == link.predecessor { return true }
            if visited.insert(next).inserted {
                pending.append(contentsOf: outgoing[next, default: []].map(\.successor))
            }
        }
        return false
    }
}

struct CanvasPoint: Codable, Equatable {
    var x: Double
    var y: Double
}
