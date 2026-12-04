import Foundation
import ShadesCore

extension AppController {
    var effectiveQuickModel: ModelChoice {
        model(for: settings.quickModel, waitsForClaude: false)
    }

    func frontDoor(for usual: ModelChoice? = nil) async throws -> (model: ModelChoice, projectID: String) {
        let configured = usual ?? settings.quickModel
        clearExpiredClaudeLimit()
        let at = now()
        let chosen = claudeLimit.effectiveModel(for: configured, fallback: settings.fallbackModel, at: at)
        let projectID = try await routerProjectID(for: chosen, usual: configured, at: at)
        return (chosen, projectID)
    }

    func isFallbackFrontDoor(_ model: ModelChoice, for usual: ModelChoice? = nil, at: Date? = nil) -> Bool {
        if at == nil { clearExpiredClaudeLimit() }
        return claudeLimit.usesFallback(for: usual ?? settings.quickModel, at: at ?? now()) && model == settings.fallbackModel
    }

    func frontDoorMode(for model: ModelChoice) -> RuntimeMode {
        model.isClaude ? settings.quickMode.held(on: model.provider) : .approvalRequired
    }

    func frontierModel(waitsForClaude: Bool) -> ModelChoice {
        model(for: settings.frontierModel, waitsForClaude: waitsForClaude)
    }

    func discardFailedFallbackThread(_ threadID: String?) {
        guard let threadID else { return }
        hiddenThreads.insert(threadID)
        dispatchers.remove(threadID)
        catsWork.removeValue(forKey: threadID)
        Task { [backend] in try? await backend.archive(threadID: threadID) }
    }

    private func model(for usual: ModelChoice, waitsForClaude: Bool) -> ModelChoice {
        clearExpiredClaudeLimit()
        return waitsForClaude ? usual : claudeLimit.effectiveModel(for: usual, fallback: settings.fallbackModel, at: now())
    }

    var activeClaudeFallback: ClaudeFallbackStatus? {
        clearExpiredClaudeLimit()
        let at = now()
        guard let resetAt = claudeLimit.resetAt,
              claudeLimit.usesFallback(for: settings.quickModel, at: at)
                || claudeLimit.usesFallback(for: settings.frontierModel, at: at)
        else { return nil }
        return ClaudeFallbackStatus(
            fallbackModel: settings.fallbackModel,
            primaryModel: settings.frontierModel.isClaude ? settings.frontierModel : settings.quickModel,
            resetAt: resetAt
        )
    }

    @discardableResult
    func clearExpiredClaudeLimit() -> Bool {
        guard claudeLimit.clearIfReset(at: now()) else { return false }
        claudeLimitResetTask?.cancel()
        claudeLimitResetTask = nil
        quick.reset()
        messagesQuick.reset()
        bringThreadsBack()
        resumeStoppedWork()
        return true
    }

    func noteClaudeUsageLimit(resetAt: Date?, message: String) {
        let at = now()
        let wasActive = claudeLimit.isActive(at: at)
        let reset = resetAt ?? ClaudeUsageLimit.parseReset(in: message, relativeTo: at)
        guard claudeLimit.noteLimit(resetAt: reset, now: at) else { return }
        if !wasActive {
            quick.reset()
            messagesQuick.reset()
        }
        scheduleClaudeLimitReset()
        if health != nil { healthTask = Task { await runHealthCheck() } }
    }

    func updateClaudeLimit(from threads: [AgentThread]) {
        let cleared = clearExpiredClaudeLimit()
        let at = now()
        let wasActive = claudeLimit.isActive(at: at)
        let changed = claudeLimit.noteThreads(threads, now: at)
        if changed {
            if !wasActive {
                quick.reset()
                messagesQuick.reset()
            }
            scheduleClaudeLimitReset()
        }
        if (cleared || changed), health != nil {
            healthTask = Task { await runHealthCheck() }
        }
        for thread in claudeLimit.takeStoppedWork(in: threads, at: now()) {
            guard let run = thread.lastRunID else { continue }
            carryOns[run] = Task {
                let carriesOn = await carryOn(thread, after: run)
                if !carriesOn { giveAutoBack() }
                return carriesOn
            }
        }
        bringThreadsBack()
        resumeStoppedWork()
    }

    func carriesOn(after thread: AgentThread) async -> Bool {
        guard let run = thread.lastRunID, let carryOn = carryOns[run] else { return false }
        return await carryOn.value
    }

    private func carryOn(_ thread: AgentThread, after run: String) async -> Bool {
        let own = ModelChoice(provider: ModelChoice.frontier.provider, model: thread.model, effort: "")
        while claudeLimit.isActive(at: now()) {
            do {
                let standing = try await withClaudeOut(thread)
                if standing == .waits, claudeLimit.moves[thread.id]?.after != run, claudeLimit.resumesAt(thread) != nil {
                    claudeLimit.wait(thread)
                    return true
                }
                guard case .leaves(let kittens) = standing else { break }
                let next = model(for: own, waitsForClaude: false)
                guard !next.isClaude else { break }
                let usesAuto = thread.runtimeMode == .auto || thread.runtimeMode == .approvalRequired && claudeLimit.heldFromAuto.contains(thread.id)
                while let giving = autoReturns[thread.id] { await giving.value }
                claudeLimit.willCarryOn(thread, on: next)
                let held = RuntimeMode.auto.held(on: next.provider)
                if usesAuto, held != .auto {
                    claudeLimit.holdFromAuto(thread.id)
                    guard try await backend.setMode(held, of: thread.id, from: .auto) else { break }
                } else if claudeLimit.heldFromAuto.contains(thread.id) {
                    guard try await backend.setMode(.auto, of: thread.id, from: .approvalRequired) else { break }
                    claudeLimit.triedToGiveAutoBack(to: thread.id, isOver: true)
                }
                if try await backend.carryOn(threadID: thread.id, after: run, text: Prompts.carryOn(for: kittens.map(\.folder)), on: next) { return true }
                claudeLimit.wontCarryOn(thread)
                return false
            } catch {
                try? await Task.sleep(for: .seconds(askT3AgainAfter))
                guard latestThreads.first(where: { $0.id == thread.id })?.lastRunID == run else { return true }
            }
        }
        guard claudeLimit.moves[thread.id]?.after == run else { return false }
        return await tookTheLastAsk(thread, after: run)
    }

    private func tookTheLastAsk(_ thread: AgentThread, after run: String) async -> Bool {
        while true {
            if let listed = await backend.allThreads() {
                guard listed.first(where: { $0.id == thread.id })?.lastRunID == run else { return true }
                claudeLimit.wontCarryOn(thread)
                return false
            }
            try? await Task.sleep(for: .seconds(askT3AgainAfter))
        }
    }

    private func resumeStoppedWork() {
        guard threadListArrived else { return }
        for thread in claudeLimit.takeWorkToResume(in: latestThreads.filter(mayResume), at: now()) {
            guard let run = thread.lastRunID else { continue }
            carryOns[run] = Task {
                let waited = claudeLimit.isWaiting(thread)
                let goesOn = await resume(thread, after: run)
                claudeLimit.stopWaiting(thread)
                if waited, !goesOn { reportWhatStopped(thread.id, after: run) }
                return goesOn
            }
        }
    }

    private func resume(_ thread: AgentThread, after run: String) async -> Bool {
        while true {
            do {
                if try await withClaudeOut(thread) == .leftAlone { return false }
                claudeLimit.willResume(thread)
                if try await backend.carryOn(threadID: thread.id, after: run, text: Prompts.claudesBack, on: nil) { return true }
                claudeLimit.wontResume(thread)
                return latestThreads.first { $0.id == thread.id }?.lastRunID != run
            } catch {
                try? await Task.sleep(for: .seconds(askT3AgainAfter))
            }
        }
    }

    private func mayResume(_ thread: AgentThread) -> Bool {
        claudeLimit.isWaiting(thread) || claudeLimit.resumesAt(thread) != nil && inbox.owes(thread) && kitten(of: thread) != nil
    }

    private func reportWhatStopped(_ id: String, after run: String) {
        guard let thread = latestThreads.first(where: { $0.id == id }), thread.lastRunID == run else { return }
        if goesToInbox(thread) { fileOwedReports() } else { reportOn(thread) }
    }

    private func bringThreadsBack() {
        guard threadListArrived else { return }
        for (id, move) in claudeLimit.takeThreadsToBringBack(listed: latestThreads, at: now()) {
            let isListed = latestThreads.contains { $0.id == id }
            Task {
                let taken = try? await backend.switchModel(of: id, to: move.usual)
                if !isListed, taken != nil {
                    claudeLimit.isDone(with: move, of: id)
                    return giveAutoBack()
                }
                if taken == true { return }
                try? await Task.sleep(for: .seconds(askT3AgainAfter))
                claudeLimit.isNotBack(move, of: id)
                bringThreadsBack()
            }
        }
        giveAutoBack()
    }

    private func giveAutoBack() {
        for id in claudeLimit.takeThreadsToGiveAutoBack(listed: latestThreads) {
            let isListed = latestThreads.contains { $0.id == id }
            autoReturns[id] = Task {
                let taken = try? await backend.setMode(.auto, of: id, from: .approvalRequired)
                let isOver = taken == true || taken != nil && !isListed
                claudeLimit.triedToGiveAutoBack(to: id, isOver: isOver)
                autoReturns[id] = nil
                guard !isOver else { return }
                Task {
                    try? await Task.sleep(for: .seconds(askT3AgainAfter))
                    giveAutoBack()
                }
            }
        }
    }

    func scheduleClaudeLimitReset() {
        claudeLimitResetTask?.cancel()
        claudeLimitResetTask = nil
        guard let resetAt = claudeLimit.resetAt else { return }
        let wait = resetAt.timeIntervalSince(now())
        guard wait > 0 else {
            if clearExpiredClaudeLimit(), health != nil {
                healthTask = Task { await runHealthCheck() }
            }
            return
        }
        let capped = min(wait + 1, 24 * 60 * 60)
        claudeLimitResetTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(capped))
            guard !Task.isCancelled, let self else { return }
            if self.clearExpiredClaudeLimit() {
                if self.health != nil { self.healthTask = Task { await self.runHealthCheck() } }
            } else {
                self.scheduleClaudeLimitReset()
            }
        }
    }
}
