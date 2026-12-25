import Foundation

public struct SettledRequest: Codable, Equatable, Sendable {
    static let kept: TimeInterval = 28 * 24 * 3600

    public var threadID: String
    var at: Date
    var saidNo: Bool
}
