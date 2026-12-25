import Foundation

public struct SettledRequest: Codable, Equatable, Sendable {
    struct Idea: Codable, Equatable, Sendable {
        var owner: String
        var fingerprint: String

        init(_ entry: IdeaEntry) {
            owner = entry.ownerKey
            fingerprint = IdeaRequest.fingerprint(of: entry.idea.idea)
        }
    }

    static let kept: TimeInterval = 28 * 24 * 3600

    public var threadID: String
    var at: Date
    var saidNo: Bool
    var idea: Idea?
    public var ignoredWords: String?
}
