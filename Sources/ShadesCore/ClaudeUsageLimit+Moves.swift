import Foundation

public extension ClaudeUsageLimit {
    internal func end(for thread: AgentThread) -> Date? {
        guard thread.isClaude, thread.stoppedByUsageLimit else { return nil }
        if let run = thread.lastRunID, moves[thread.id]?.stoppedThere == run { return nil }
        return thread.usageLimitResetAt ?? thread.lastRunEndedAt?.addingTimeInterval(Self.defaultCooldown)
    }

    mutating func takeStoppedWork(in threads: [AgentThread], at now: Date) -> [AgentThread] {
        guard isActive(at: now) else { return [] }
        return threads.filter { thread in
            guard let run = thread.lastRunID, !thread.isSettled, let end = end(for: thread), end > now else { return false }
            return asked.insert(run).inserted
        }
    }

    mutating func willCarryOn(_ thread: AgentThread, on model: ModelChoice) {
        guard let run = thread.lastRunID else { return }
        let was = ModelChoice(provider: thread.provider ?? ModelChoice.frontier.provider, model: thread.model, effort: thread.effort ?? "")
        moves[thread.id] = Move(from: was, to: model, after: run)
    }

    mutating func wasRefused(_ thread: AgentThread) {
        if moves[thread.id]?.after == thread.lastRunID { moves[thread.id] = nil }
    }

    mutating func heardNothing(about thread: AgentThread) {
        if let run = thread.lastRunID { asked.remove(run) }
    }

    mutating func takeThreadsToBringBack(listed threads: [AgentThread], at now: Date) -> [String: Move] {
        guard !isActive(at: now) else { return [:] }
        var back: [String: Move] = [:]
        for (id, move) in moves {
            if let thread = threads.first(where: { $0.id == id }) {
                guard let run = thread.lastRunID, run != move.after else { continue }
                guard move.holds(thread) else {
                    if run != move.stoppedThere { moves[id] = nil }
                    continue
                }
                if thread.status.isActive, !thread.turnEnded { continue }
            }
            if comingBack.insert(move.after).inserted { back[id] = move }
        }
        return back
    }

    mutating func wontComeBack(_ id: String, _ move: Move) {
        if moves[id]?.after == move.after { moves[id] = nil }
    }

    mutating func heardNothing(aboutBringingBack move: Move) {
        comingBack.remove(move.after)
    }
}
