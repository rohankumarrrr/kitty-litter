import Foundation

public extension ClaudeUsageLimit {
    internal func end(for thread: AgentThread) -> Date? {
        guard thread.isClaude, thread.stoppedByUsageLimit else { return nil }
        if let run = thread.lastRunID, moves[thread.id]?.lastRunThere == run { return nil }
        return thread.usageLimitResetAt ?? thread.lastRunEndedAt?.addingTimeInterval(Self.defaultCooldown)
    }

    mutating func followMoves(in threads: [AgentThread]) -> [AgentThread] {
        threads.map { thread in
            if let run = waiting[thread.id], run != thread.lastRunID { waiting[thread.id] = nil }
            guard var move = moves[thread.id], let run = thread.lastRunID else { return followResumed(thread) }
            if run == move.after {
                if !asked.contains(run) { moves[thread.id] = nil }
                return thread
            }
            if !move.holds(thread) { move.isBack = true }
            if !move.isBack {
                if move.after != nil, move.carriedOnBy == nil { (move.carriedOnBy, move.notedAt) = (run, thread.lastMessageAt) }
                move.lastRunThere = run
            }
            moves[thread.id] = move.isBack && run != move.lastRunThere ? nil : move
            guard run == move.carriedOnBy else { return thread }
            return thread.sameTurn(startedAt: move.startedAt, lastMessageAt: move.lastMessageAt, notedAt: move.notedAt)
        }
    }

    private mutating func followResumed(_ thread: AgentThread) -> AgentThread {
        guard var turn = resumed[thread.id], let run = thread.lastRunID, run != turn.after else { return thread }
        if turn.by == nil {
            (turn.by, turn.notedAt) = (run, thread.lastMessageAt)
            resumed[thread.id] = turn
        }
        guard run == turn.by else {
            resumed[thread.id] = nil
            return thread
        }
        return thread.sameTurn(startedAt: turn.startedAt, lastMessageAt: turn.lastMessageAt, notedAt: turn.notedAt)
    }

    func resumesAt(_ thread: AgentThread) -> Date? {
        guard end(for: thread) != nil, let reset = thread.usageLimitResetAt, let ended = thread.lastRunEndedAt,
              reset > ended, reset <= ended.addingTimeInterval(Self.longestLimit)
        else { return nil }
        return reset
    }

    func isWaiting(_ thread: AgentThread) -> Bool {
        thread.lastRunID != nil && waiting[thread.id] == thread.lastRunID
    }

    mutating func wait(_ thread: AgentThread) {
        waiting[thread.id] = thread.lastRunID
    }

    mutating func stopWaiting(_ thread: AgentThread) {
        if isWaiting(thread) { waiting[thread.id] = nil }
    }

    mutating func takeWorkToResume(in threads: [AgentThread], at now: Date) -> [AgentThread] {
        guard !isActive(at: now) else { return [] }
        return threads.filter { thread in
            guard let run = thread.lastRunID, !thread.isSettled, moves[thread.id]?.after != run else { return false }
            guard let reset = resumesAt(thread), now.timeIntervalSince(reset) < Self.longestWaitToResume else {
                stopWaiting(thread)
                return false
            }
            return reset <= now && resuming.insert(run).inserted
        }
    }

    mutating func willResume(_ thread: AgentThread) {
        guard let run = thread.lastRunID else { return }
        moves[thread.id] = nil
        resumed[thread.id] = Resumed(after: run, startedAt: thread.lastRunStartedAt, lastMessageAt: thread.lastMessageAt)
    }

    mutating func wontResume(_ thread: AgentThread) {
        if resumed[thread.id]?.after == thread.lastRunID { resumed[thread.id] = nil }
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
        resumed[thread.id] = nil
        moves[thread.id] = Move(to: model, after: run, insteadOf: nil, startedAt: thread.lastRunStartedAt, lastMessageAt: thread.lastMessageAt)
    }

    mutating func started(_ id: String, on model: ModelChoice, insteadOf usual: ModelChoice) {
        moves[id] = Move(to: model, after: nil, insteadOf: usual, startedAt: nil, lastMessageAt: nil)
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
                guard move.after == nil || thread.lastRunID != move.after, !thread.isWorking else { return false }
            }
            return comingBack.insert(move.after ?? id).inserted
        }
    }

    mutating func isDone(with move: Move, of id: String) {
        if moves[id]?.after == move.after { moves[id] = nil }
    }

    mutating func isNotBack(_ move: Move, of id: String) {
        comingBack.remove(move.after ?? id)
    }

    mutating func holdFromAuto(_ id: String) {
        heldFromAuto.insert(id)
    }

    mutating func takeThreadsToGiveAutoBack(listed threads: [AgentThread]) -> [String] {
        let held = heldFromAuto
        return held.filter { id in
            if let thread = threads.first(where: { $0.id == id }) {
                guard thread.runtimeMode == .approvalRequired || thread.runtimeMode == .auto else {
                    heldFromAuto.remove(id)
                    return false
                }
                let mayStillMove = thread.lastRunID != nil && moves[id]?.after == thread.lastRunID
                guard !mayStillMove, !thread.isWorking, RuntimeMode.auto.held(on: thread.provider ?? "") == .auto else { return false }
            } else if moves[id] != nil {
                return false
            }
            return gettingAutoBack.insert(id).inserted
        }
    }

    mutating func triedToGiveAutoBack(to id: String, isOver: Bool) {
        gettingAutoBack.remove(id)
        if isOver { heldFromAuto.remove(id) }
    }
}

private extension AgentThread {
    func sameTurn(startedAt: Date?, lastMessageAt: Date?, notedAt: Date?) -> AgentThread {
        var turn = self
        turn.lastRunStartedAt = startedAt ?? lastRunStartedAt
        if self.lastMessageAt == notedAt { turn.lastMessageAt = lastMessageAt }
        return turn
    }
}
