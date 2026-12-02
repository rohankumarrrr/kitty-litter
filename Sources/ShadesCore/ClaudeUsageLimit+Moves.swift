import Foundation

public extension ClaudeUsageLimit {
    internal func end(for thread: AgentThread) -> Date? {
        guard thread.isClaude, thread.stoppedByUsageLimit else { return nil }
        if let run = thread.lastRunID, moves[thread.id]?.lastRunThere == run { return nil }
        return thread.usageLimitResetAt ?? thread.lastRunEndedAt?.addingTimeInterval(Self.defaultCooldown)
    }

    mutating func followMoves(in threads: [AgentThread]) -> [AgentThread] {
        threads.map { thread in
            guard var move = moves[thread.id], let run = thread.lastRunID else { return thread }
            if run == move.after {
                if !asked.contains(run) { moves[thread.id] = nil }
                return thread
            }
            if !move.holds(thread) { move.isBack = true }
            if !move.isBack {
                if move.carriedOnBy == nil { (move.carriedOnBy, move.notedAt) = (run, thread.lastMessageAt) }
                move.lastRunThere = run
            }
            moves[thread.id] = move.isBack && run != move.lastRunThere ? nil : move
            guard run == move.carriedOnBy else { return thread }
            var turn = thread
            turn.lastRunStartedAt = move.startedAt ?? thread.lastRunStartedAt
            if thread.lastMessageAt == move.notedAt { turn.lastMessageAt = move.lastMessageAt }
            return turn
        }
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
        moves[thread.id] = Move(to: model, after: run, startedAt: thread.lastRunStartedAt, lastMessageAt: thread.lastMessageAt)
    }

    mutating func wontCarryOn(_ thread: AgentThread) {
        if moves[thread.id]?.after == thread.lastRunID { moves[thread.id] = nil }
    }

    mutating func takeThreadsToBringBack(listed threads: [AgentThread], at now: Date) -> [String: Move] {
        guard !isActive(at: now) else { return [:] }
        let all = moves
        return all.filter { id, move in
            guard !move.isBack else { return false }
            if let thread = threads.first(where: { $0.id == id }) {
                guard thread.lastRunID != move.after, !thread.status.isActive || thread.turnEnded else { return false }
            }
            return comingBack.insert(move.after).inserted
        }
    }

    mutating func isDone(with move: Move, of id: String) {
        if moves[id]?.after == move.after { moves[id] = nil }
    }

    mutating func isNotBack(_ move: Move) {
        comingBack.remove(move.after)
    }
}
