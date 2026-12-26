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
            if thread.isWorking {
                checkedForSwitch.remove(thread.id)
                checkedForModeUpgrade[thread.id] = nil
            } else if thread.runtimeMode == .fullAccess {
                checkedForModeUpgrade[thread.id] = nil
            }
            guard var move = moves[thread.id] else { return followResumed(thread) }
            if move.awaitingFallback {
                if move.holds(thread) {
                    move.awaitingFallback = false
                    awaitingSwitch.remove(thread.id)
                    if let run = thread.lastRunID, run != move.before { move.lastRunThere = run }
                    moves[thread.id] = move
                } else if !thread.isClaude || !awaitingSwitch.contains(thread.id) {
                    awaitingSwitch.remove(thread.id)
                    if move.lastRunThere != nil {
                        move.awaitingFallback = false
                        move.isBack = true
                        moves[thread.id] = move
                    } else {
                        moves[thread.id] = nil
                    }
                }
                return thread
            }
            guard let run = thread.lastRunID else {
                if !move.holds(thread) {
                    comingBack.remove(move.after ?? thread.id)
                    if !move.returning { checkedForSwitch.insert(thread.id) }
                    moves[thread.id] = nil
                }
                return thread
            }
            if run == move.after {
                if !asked.contains(run) {
                    if let insteadOf = move.insteadOf, move.holds(thread) {
                        moves[thread.id] = Move(to: move.to, after: nil, insteadOf: insteadOf, before: move.before, startedAt: nil, lastMessageAt: nil)
                    } else {
                        moves[thread.id] = nil
                    }
                }
                return thread
            }
            if !move.isBack, !move.holds(thread) {
                move.isBack = true
                comingBack.remove(move.after ?? thread.id)
                if !move.returning, move.after == nil || move.lastRunThere != nil {
                    checkedForSwitch.insert(thread.id)
                }
            }
            if !move.isBack {
                if move.after != nil, move.carriedOnBy == nil { (move.carriedOnBy, move.notedAt) = (run, thread.lastMessageAt) }
                if run != move.before { move.lastRunThere = run }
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
        if thread.machine == .server { serverThreads.insert(thread.id) }
    }

    mutating func stopWaiting(_ thread: AgentThread) {
        if isWaiting(thread) { waiting[thread.id] = nil }
    }

    mutating func takeWorkToResume(in threads: [AgentThread], at now: Date) -> [AgentThread] {
        guard !isActive(at: now) else { return [] }
        return threads.filter { thread in
            guard let run = thread.lastRunID, !thread.isSettled || isWaiting(thread),
                  moves[thread.id]?.after != run, moves[thread.id]?.awaitingFallback != true,
                  !switchingToFallback.contains(thread.id)
            else { return false }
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
        if thread.machine == .server { serverThreads.insert(thread.id) }
    }

    mutating func wontResume(_ thread: AgentThread) {
        if resumed[thread.id]?.after == thread.lastRunID { resumed[thread.id] = nil }
    }

    mutating func takeStoppedWork(in threads: [AgentThread], scheduled: Set<String> = [], at now: Date) -> [AgentThread] {
        guard isActive(at: now) else { return [] }
        return threads.filter { thread in
            guard let run = thread.lastRunID, !thread.isSettled || scheduled.contains(thread.id),
                  let end = end(for: thread), end > now
            else { return false }
            return asked.insert(run).inserted
        }
    }

    func canSwitch(_ thread: AgentThread, at now: Date) -> Bool {
        isActive(at: now) && thread.isClaude && !thread.isWorking
            && (end(for: thread).map { $0 <= now } ?? true)
            && moves[thread.id]?.isBack != false
    }

    mutating func takeScheduledToSwitch(in threads: [AgentThread], scheduled: Set<String>, at now: Date) -> [AgentThread] {
        guard isActive(at: now) else { return [] }
        return threads.filter { thread in
            guard scheduled.contains(thread.id), canSwitch(thread, at: now) else { return false }
            return checkedForSwitch.insert(thread.id).inserted
        }
    }

    mutating func willCarryOn(_ thread: AgentThread, on model: ModelChoice) {
        guard let run = thread.lastRunID else { return }
        waiting[thread.id] = nil
        resumed[thread.id] = nil
        if thread.machine == .server { serverThreads.insert(thread.id) }
        let prior = moves[thread.id].flatMap { $0.after == nil && !$0.isBack ? $0 : nil }
        moves[thread.id] = Move(
            to: model,
            after: run,
            insteadOf: prior?.insteadOf,
            before: prior?.before,
            startedAt: thread.lastRunStartedAt,
            lastMessageAt: thread.lastMessageAt,
            lastRunThere: moves[thread.id]?.lastRunThere
        )
    }

    mutating func willSwitch(_ id: String, to model: ModelChoice, insteadOf usual: ModelChoice, before run: String? = nil, on machine: Machine = .mac) {
        waiting[id] = nil
        resumed[id] = nil
        comingBack.remove(id)
        if machine == .server { serverThreads.insert(id) }
        let lastRunThere = moves[id]?.lastRunThere
        moves[id] = Move(to: model, after: nil, insteadOf: usual, before: run, startedAt: nil, lastMessageAt: nil, lastRunThere: lastRunThere, awaitingFallback: true)
        switchingToFallback.insert(id)
        awaitingSwitch.insert(id)
    }

    mutating func didSwitch(_ id: String) {
        switchingToFallback.remove(id)
    }

    mutating func wontSwitch(_ id: String) {
        switchingToFallback.remove(id)
        awaitingSwitch.remove(id)
        guard var move = moves[id], move.awaitingFallback else { return }
        if move.lastRunThere != nil {
            move.awaitingFallback = false
            move.isBack = true
            moves[id] = move
        } else {
            moves[id] = nil
        }
    }

    mutating func started(_ id: String, on model: ModelChoice, insteadOf usual: ModelChoice) {
        moves[id] = Move(to: model, after: nil, insteadOf: usual, before: nil, startedAt: nil, lastMessageAt: nil)
    }

    mutating func wontCarryOn(_ thread: AgentThread) {
        guard let move = moves[thread.id], move.after == thread.lastRunID else { return }
        if let insteadOf = move.insteadOf {
            moves[thread.id] = Move(
                to: move.to,
                after: nil,
                insteadOf: insteadOf,
                before: move.before,
                startedAt: nil,
                lastMessageAt: nil,
                lastRunThere: move.lastRunThere,
                isBack: move.isBack,
                returning: move.returning
            )
        } else if move.lastRunThere != nil {
            moves[thread.id] = Move(
                to: move.to,
                after: nil,
                insteadOf: nil,
                before: move.before,
                startedAt: nil,
                lastMessageAt: nil,
                lastRunThere: move.lastRunThere,
                isBack: true,
                returning: move.returning
            )
        } else {
            moves[thread.id] = nil
        }
    }

    mutating func takeThreadsToBringBack(listed threads: [AgentThread], at now: Date) -> [String: Move] {
        guard !isActive(at: now) else { return [:] }
        var taken: [String: Move] = [:]
        for (id, var move) in moves {
            guard !move.isBack, !switchingToFallback.contains(id), upgradingModes[id] == nil else { continue }
            if let thread = threads.first(where: { $0.id == id }) {
                guard move.after == nil || thread.lastRunID != move.after, !thread.isWorking else { continue }
            }
            guard comingBack.insert(move.after ?? id).inserted else { continue }
            move.returning = true
            moves[id] = move
            taken[id] = move
        }
        return taken
    }

    mutating func didBringBack(_ move: Move, of id: String, lastRun: String? = nil) {
        guard moves[id]?.returning == true, moves[id]?.after == move.after, moves[id]?.awaitingFallback == true else { return }
        comingBack.remove(move.after ?? id)
        let runThere = (lastRun != nil && lastRun != move.before ? lastRun : nil) ?? moves[id]?.lastRunThere
        if let runThere {
            moves[id]?.awaitingFallback = false
            moves[id]?.isBack = true
            moves[id]?.lastRunThere = runThere
        } else {
            moves[id] = nil
        }
        awaitingSwitch.remove(id)
    }

    mutating func isDone(with move: Move, of id: String) {
        comingBack.remove(move.after ?? id)
        if moves[id]?.returning == true, moves[id]?.after == move.after {
            moves[id] = nil
            awaitingSwitch.remove(id)
        }
    }

    mutating func isNotBack(_ move: Move, of id: String) {
        comingBack.remove(move.after ?? id)
    }

    mutating func holdMode(
        of id: String,
        from original: RuntimeMode,
        to held: RuntimeMode,
        replacing: RuntimeMode? = nil,
        on machine: Machine = .mac
    ) {
        let keptReplacing = replacing != held && replacing != original ? replacing : nil
        heldModes[id] = HeldMode(original: original, held: held, replacing: keptReplacing)
        if machine == .server { serverThreads.insert(id) }
    }

    mutating func clearHeldMode(of id: String) {
        heldModes[id] = nil
    }

    func needsModeUpgrade(_ thread: AgentThread, scheduled: Set<String> = [], at now: Date) -> Bool {
        guard !thread.isWorking,
              let provider = thread.provider,
              let mode = thread.runtimeMode,
              mode.held(on: provider) == .fullAccess,
              mode != .fullAccess
        else { return false }
        let move = moves[thread.id]
        let isUnreturnedMove = move != nil && move?.isBack != true
        let isComingBack = move.map { comingBack.contains($0.after ?? thread.id) } ?? false
        guard move?.awaitingFallback != true,
              !isComingBack,
              !switchingToFallback.contains(thread.id),
              upgradingModes[thread.id] == nil,
              !(thread.lastRunID != nil && move?.after == thread.lastRunID)
        else { return false }
        return isActive(at: now) || ((scheduled.contains(thread.id) || heldModes[thread.id] != nil) && !isUnreturnedMove)
    }

    mutating func takeThreadsToUpgradeMode(in threads: [AgentThread], scheduled: Set<String> = [], at now: Date) -> [AgentThread] {
        threads.filter { thread in
            guard needsModeUpgrade(thread, scheduled: scheduled, at: now) else { return false }
            let key = thread.lastRunID ?? ""
            guard checkedForModeUpgrade[thread.id] != key else { return false }
            checkedForModeUpgrade[thread.id] = key
            return true
        }
    }

    mutating func clearModeUpgradeCheck(of id: String) {
        checkedForModeUpgrade[id] = nil
    }

    mutating func willUpgradeMode(_ id: String) {
        upgradingModes[id, default: 0] += 1
    }

    mutating func didUpgradeMode(_ id: String) {
        let remaining = (upgradingModes[id] ?? 0) - 1
        upgradingModes[id] = remaining > 0 ? remaining : nil
    }

    mutating func takeThreadsToRestoreMode(listed threads: [AgentThread]) -> [String: ModeRestore] {
        let held = heldModes
        var taken: [String: ModeRestore] = [:]
        for (id, entry) in held {
            let from: RuntimeMode
            if let thread = threads.first(where: { $0.id == id }) {
                let mayStillMove = moves[id]?.awaitingFallback == true
                    || switchingToFallback.contains(id)
                    || upgradingModes[id] != nil
                    || (thread.lastRunID != nil && moves[id]?.after == thread.lastRunID)
                guard !mayStillMove else { continue }
                guard entry.matches(thread.runtimeMode) else {
                    heldModes[id] = nil
                    continue
                }
                guard !thread.isWorking,
                      entry.original.held(on: thread.provider ?? "") == entry.original
                else { continue }
                if let replacing = entry.replacing, thread.runtimeMode == replacing {
                    from = replacing
                } else {
                    from = entry.held
                }
            } else if moves[id] != nil || switchingToFallback.contains(id) || upgradingModes[id] != nil {
                continue
            } else {
                from = entry.held
            }
            guard restoringModes.insert(id).inserted else { continue }
            taken[id] = ModeRestore(target: entry.original, from: from)
        }
        return taken
    }

    mutating func triedToRestoreMode(of id: String, isOver: Bool) {
        restoringModes.remove(id)
        if isOver { heldModes[id] = nil }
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
