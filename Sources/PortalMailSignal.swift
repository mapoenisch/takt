import Foundation
import CryptoKit

struct PortalMailSignal: Decodable {
    static let sourceLabel = "Jobcenter / BA-Portal"
    static let portalURL = "https://www.arbeitsagentur.de/grundsicherung/online-services-im-ueberblick"
    private static let keyPrefix = "ba-portal:"

    var id: String
    var subject: String
    var evidence: String
    var received: String

    func proposal() -> Suggestion {
        let token = id.trimmingCharacters(in: CharacterSet(charactersIn: "<> \n\t")).lowercased()
        let key = SHA256.hash(data: Data(token.utf8)).map { String(format: "%02x", $0) }.joined()
        let origin = Origin(label: Self.sourceLabel, title: subject, link: Self.portalURL, evidence: evidence)
        let entry = Entry(title: "Neue Mitteilung im BA-Portal prüfen", duration: 10, origin: origin)
        return Suggestion(id: Self.keyPrefix + key, entry: entry,
                          reason: "Die E-Mail entspricht der dokumentierten Benachrichtigung des BA-Mitteilungsservice. Prüfe neue Mitteilungen direkt im Portal.",
                          priorityHint: 25, sourceSection: "BA-Portal", sourceDate: Self.receivedDate(received))
    }

    static func isPortal(_ suggestion: Suggestion) -> Bool {
        suggestion.id.hasPrefix(keyPrefix)
    }

    static func receivedDate(_ value: String) -> Date? {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: value) { return date }
        iso.formatOptions = [.withInternetDateTime]
        return iso.date(from: value)
    }
}
