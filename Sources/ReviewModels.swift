import Foundation

enum FactKind: String, Codable, CaseIterable {
    case date, time, place, person, phone, email, occasion, deadline, reference, requirement, other

    var title: String {
        switch self {
        case .date: "Datum"
        case .time: "Uhrzeit"
        case .place: "Ort"
        case .person: "Name"
        case .phone: "Telefon"
        case .email: "E-Mail"
        case .occasion: "Anlass"
        case .deadline: "Frist"
        case .reference: "Aktenzeichen / Referenz"
        case .requirement: "Voraussetzung"
        case .other: "Weitere Angabe"
        }
    }

    var symbol: String {
        switch self {
        case .date, .deadline: "calendar"
        case .time: "clock"
        case .place: "mappin"
        case .person: "person"
        case .phone: "phone"
        case .email: "envelope"
        case .occasion, .other: "text.alignleft"
        case .reference: "number"
        case .requirement: "checklist"
        }
    }
}

struct ExtractedFact: Codable, Equatable, Identifiable {
    var kind: FactKind
    var value: String
    var evidence: String
    var section: String?

    var id: String { "\(kind.rawValue)|\(value.lowercased())" }

    static func distinct(_ facts: [ExtractedFact]) -> [ExtractedFact] {
        var result: [ExtractedFact] = []
        for fact in facts {
            if let index = result.firstIndex(where: { $0.equivalent(to: fact) }) {
                if fact.value.count > result[index].value.count { result[index] = fact }
            } else {
                result.append(fact)
            }
        }
        return result
    }

    private func equivalent(to other: ExtractedFact) -> Bool {
        guard kind == other.kind else { return false }
        let first = meaningfulTokens(value)
        let second = meaningfulTokens(other.value)
        if id == other.id || (!first.isEmpty && first == second) { return true }
        if kind == .phone || kind == .time {
            let digits = value.filter(\.isNumber)
            return !digits.isEmpty && digits == other.value.filter(\.isNumber)
        }
        if kind == .deadline || kind == .date {
            let patterns = #"\d{4}-\d{2}-\d{2}"#
            if let left = value.range(of: patterns, options: .regularExpression),
               let right = other.value.range(of: patterns, options: .regularExpression),
               value[left] == other.value[right] {
                let leftIsBare = String(value[left]) == value
                let rightIsBare = String(other.value[right]) == other.value
                return leftIsBare || rightIsBare || meaningfulTokens(evidence) == meaningfulTokens(other.evidence)
            }
        }
        return false
    }

    private func meaningfulTokens(_ text: String) -> Set<String> {
        let stop: Set<String> = ["der", "die", "das", "den", "dem", "des", "ein", "eine", "einen", "einem", "einer"]
        let normalized = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: german)
        return Set(normalized.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)).subtracting(stop)
    }
}

enum ReviewKind: String, Codable {
    case question, prerequisite, notice

    var title: String {
        switch self {
        case .question: "Rückfrage"
        case .prerequisite: "Voraussetzung"
        case .notice: "Hinweis"
        }
    }

    var symbol: String {
        switch self {
        case .question: "questionmark.circle"
        case .prerequisite: "checklist"
        case .notice: "info.circle"
        }
    }
}

struct ReviewOption: Codable, Equatable {
    enum Action: String, Codable { case record, followUp, useSlot, leaveOpen }
    var title: String
    var action: Action
    var date: String?
    var time: String?
    var task: String?
}

struct ReviewIssue: Codable, Equatable, Identifiable {
    var id = UUID()
    var kind: ReviewKind
    var prompt: String
    var evidence: String?
    var options: [ReviewOption]
    var preferred = 0

    static func dateMissing(for title: String, timeOnly: Bool = false) -> ReviewIssue {
        let prompt = timeOnly ? "Welche Uhrzeit gilt für „\(title)“?" : "Welches Datum gilt für „\(title)“?"
        return ReviewIssue(kind: .question, prompt: prompt, options: [
            ReviewOption(title: timeOnly ? "Uhrzeit erfragen" : "Terminzeitpunkt erfragen", action: .followUp,
                         task: "Terminzeitpunkt für „\(title)“ klären"),
            ReviewOption(title: timeOnly ? "Ganztägig vormerken" : "Ohne Datum vormerken", action: .leaveOpen),
            ReviewOption(title: "Im Eintrag selbst festlegen", action: .record)
        ])
    }
}

struct ReviewAnswer: Codable, Equatable, Identifiable {
    var issue: UUID
    var prompt: String
    var text: String
    var id: UUID { issue }
}

struct Requirement: Codable, Equatable, Identifiable {
    var id = UUID()
    var title: String
    var done = false
}

struct EntryDetail: Codable, Equatable {
    var facts: [ExtractedFact] = []
    var requirements: [Requirement] = []
    var answers: [ReviewAnswer] = []
    var pending: [ReviewIssue] = []
    var focus: String?
}

struct ImportedFile: Codable, Equatable, Identifiable {
    enum Status: String, Codable { case queued, ready, partial, failed }

    var id = UUID()
    var name: String
    var storedName: String
    var sha256: String
    var added: Date = .now
    var status: Status = .queued
    var facts: [ExtractedFact] = []
    var issues: [ReviewIssue] = []
    var answers: [ReviewAnswer] = []
    var notes: [String] = []
    var sourceURL: URL
}

struct SearchFocus: Codable, Equatable, Identifiable {
    var name: String
    var enabled = true
    var id: String { name }

    static let initial: [SearchFocus] = ["Jobsuche", "Wohnungssuche", "Prüfungsvorbereitung"].map { SearchFocus(name: $0) }
}

enum ReviewSelection {
    case choice(Int), custom(String)

    var valid: Bool {
        switch self {
        case .choice: true
        case .custom(let text): !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    func apply(to entry: inout Entry, question: ReviewIssue, followUps: inout [Entry]) {
        guard valid else { return }
        var detail = entry.detail ?? EntryDetail()
        let answer: String
        switch self {
        case .custom(let text):
            answer = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(600))
        case .choice(let index):
            guard question.options.indices.contains(index) else { return }
            let option = question.options[index]
            answer = option.title
            switch option.action {
            case .record, .leaveOpen: break
            case .useSlot:
                if let date = option.date, let slot = ParsedSlot(date: date, time: option.time) {
                    // Ein ausdrückliches Terminende wandert mit, damit die Dauer erhalten bleibt:
                    // mit Uhrzeit als Zeitspanne, ganztägig als Zahl der Kalendertage
                    // (sonst verschiebt eine Zeitumstellung das Ende).
                    if let oldStart = entry.due, let end = entry.event?.end, end > oldStart {
                        if slot.timed != entry.timed {
                            entry.event?.end = nil
                        } else if slot.timed {
                            entry.event?.end = slot.date.addingTimeInterval(end.timeIntervalSince(oldStart))
                        } else {
                            let cal = plannerCalendar
                            let days = cal.dateComponents([.day], from: cal.startOfDay(for: oldStart),
                                                          to: cal.startOfDay(for: end)).day ?? 1
                            entry.event?.end = cal.date(byAdding: .day, value: days, to: cal.startOfDay(for: slot.date))
                        }
                    }
                    entry.due = slot.date
                    entry.timed = slot.timed
                }
            case .followUp:
                let title = option.task ?? question.prompt
                let child = Entry(title: title, project: entry.project, origin: entry.origin)
                if !followUps.contains(where: { $0.title == title }) { followUps.append(child) }
            }
        }
        let response = ReviewAnswer(issue: question.id, prompt: question.prompt, text: answer)
        detail.answers.removeAll { $0.id == question.id }
        detail.answers.append(response)
        detail.pending.removeAll { $0.id == question.id }
        entry.detail = detail
    }
}

struct ParsedSlot {
    var date: Date
    var timed: Bool

    func matches(_ entry: Entry) -> Bool {
        guard let due = entry.due, timed == entry.timed else { return false }
        return plannerCalendar.isDate(date, equalTo: due, toGranularity: timed ? .minute : .day)
    }

    init?(date day: String, time: String?) {
        guard let day = parseDay(day) else { return nil }
        date = day
        timed = false
        if let time, time.wholeMatch(of: /[0-9]{2}:[0-9]{2}/) != nil {
            let parts = time.split(separator: ":").compactMap { Int($0) }
            if parts.count == 2, (0...23).contains(parts[0]), (0...59).contains(parts[1]),
               let withTime = plannerCalendar.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: day),
               plannerCalendar.component(.hour, from: withTime) == parts[0] {
                date = withTime
                timed = true
            }
        }
    }
}
