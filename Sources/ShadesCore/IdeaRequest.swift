import Foundation

public struct IdeaRequest: Codable, Equatable, Sendable {
    public var idea: String
    public var why: String
    public var size: String
    public var review: String?

    public init(idea: String, why: String, size: String, review: String? = nil) {
        self.idea = idea
        self.why = why
        self.size = size
        self.review = review
    }

    static let clippedFingerprintLength = 200

    public static func fingerprint(of written: String) -> String {
        let idea = ChangeRequests.clipped(written, to: ChangeRequests.ideaLimit)
        let parts = words(in: idea)
        guard ChangeRequests.wasClipped(idea, to: ChangeRequests.ideaLimit) else { return parts.joined(separator: " ") }
        var opening = ""
        for word in parts.dropLast() {
            let longer = opening.isEmpty ? word : opening + " " + word
            guard longer.count <= clippedFingerprintLength else { break }
            opening = longer
        }
        if !opening.isEmpty { return opening }
        return parts.first.map { String($0.prefix(clippedFingerprintLength)) } ?? ""
    }

    static func isSame(_ one: String, _ other: String) -> Bool {
        let first = ChangeRequests.clipped(one, to: ChangeRequests.ideaLimit)
        let second = ChangeRequests.clipped(other, to: ChangeRequests.ideaLimit)
        let firstPrint = fingerprint(of: first)
        let secondPrint = fingerprint(of: second)
        guard !firstPrint.isEmpty, !secondPrint.isEmpty else { return false }
        if firstPrint == secondPrint { return true }
        let firstWords = words(in: first)
        let secondWords = words(in: second)
        return (ChangeRequests.wasClipped(first, to: ChangeRequests.ideaLimit) && clippedPrefixMatches(firstWords, secondWords))
            || (ChangeRequests.wasClipped(second, to: ChangeRequests.ideaLimit) && clippedPrefixMatches(secondWords, firstWords))
    }

    private static func words(in idea: String) -> [String] {
        idea
            .precomposedStringWithCompatibilityMapping
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    private static func clippedPrefixMatches(_ clippedWords: [String], _ otherWords: [String]) -> Bool {
        guard !clippedWords.isEmpty, !otherWords.isEmpty else { return false }
        let prefix = clippedWords.dropLast()
        if !prefix.isEmpty {
            return otherWords.count >= prefix.count && zip(prefix, otherWords).allSatisfy { $0 == $1 }
        }
        let first = clippedWords[0]
        let other = otherWords[0]
        return first.count >= clippedFingerprintLength
            && other.count >= clippedFingerprintLength
            && first.prefix(clippedFingerprintLength) == other.prefix(clippedFingerprintLength)
    }
}

public struct IdeaEntry: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var idea: IdeaRequest
    public var threadID: String
    public var threadTitle: String
    public var kittenID: String?
    public var at: Date
    public var askedIn: String?

    public init(
        id: String,
        idea: IdeaRequest,
        threadID: String,
        threadTitle: String,
        kittenID: String? = nil,
        at: Date,
        askedIn: String? = nil
    ) {
        self.id = id
        self.idea = idea
        self.threadID = threadID
        self.threadTitle = threadTitle
        self.kittenID = kittenID
        self.at = at
        self.askedIn = askedIn
    }

    public var ownerKey: String { kittenID ?? threadID }

    public func asksAgain(for earlier: IdeaEntry) -> Bool { threadID == earlier.threadID && request != earlier.request }
}

public struct SuppressedIdea: Codable, Equatable, Sendable {
    public var kittenID: String
    public var fingerprint: String
    public var until: Date

    public init(kittenID: String, fingerprint: String, until: Date) {
        self.kittenID = kittenID
        self.fingerprint = fingerprint
        self.until = until
    }
}
