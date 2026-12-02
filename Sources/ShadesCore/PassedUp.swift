import Foundation

public struct PassedUp: Codable, Equatable, Sendable {
    public var firstRun: String
    public var launcher: String
    public var at: Date

    public init(firstRun: String, launcher: String, at: Date) {
        self.firstRun = firstRun
        self.launcher = launcher
        self.at = at
    }

    public func heard(in said: [Exchange], from asker: String) -> Exchange? {
        said.last { ($0.asker == .agent(threadID: asker) || $0.passesOnReportOf == asker) && $0.askedAt >= at.addingTimeInterval(-60) }
    }
}

public enum LauncherAnswer: String, Sendable {
    case handled = "HANDLED"
    case passed = "PASSED"
    case left = "LEFT"

    public init?(reply: String) {
        let word = reply.trimmingCharacters(in: .whitespacesAndNewlines).prefix { $0.isLetter }
        self.init(rawValue: word.uppercased())
    }
}
