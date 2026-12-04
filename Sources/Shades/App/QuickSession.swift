import Foundation
import ShadesCore

struct QuickSession {
    static let lifetime: TimeInterval = 10 * 60

    private var threadID: String?
    private var model: ModelChoice?
    private var lastUsed = Date.distantPast

    func thread(at now: Date) -> String? {
        now.timeIntervalSince(lastUsed) < Self.lifetime ? threadID : nil
    }

    func thread(for model: ModelChoice, at now: Date) -> String? {
        guard self.model == model else { return nil }
        return thread(at: now)
    }

    mutating func use(_ threadID: String, on model: ModelChoice, at now: Date) {
        self.threadID = threadID
        self.model = model
        lastUsed = now
    }

    mutating func touch(_ threadID: String, at now: Date) {
        guard self.threadID == threadID, thread(at: now) == threadID else { return }
        lastUsed = now
    }

    mutating func reset() {
        threadID = nil
        model = nil
        lastUsed = .distantPast
    }
}
