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

    public static func fingerprint(of idea: String) -> String {
        let words = idea
            .precomposedStringWithCompatibilityMapping
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        guard ChangeRequests.wasClipped(idea, to: ChangeRequests.ideaLimit) else { return words.joined(separator: " ") }
        var opening = ""
        for word in words.dropLast() {
            let longer = opening.isEmpty ? word : opening + " " + word
            guard longer.count <= clippedFingerprintLength else { break }
            opening = longer
        }
        return opening.isEmpty ? words.joined(separator: " ") : opening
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
