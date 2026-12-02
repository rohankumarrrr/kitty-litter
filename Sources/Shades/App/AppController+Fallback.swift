import Foundation
import ShadesCore

extension AppController {
    func frontierModel(keptOffScreen: Bool) -> ModelChoice {
        model(for: settings.frontierModel, staysOnClaude: keptOffScreen)
    }

    private func model(for usual: ModelChoice, staysOnClaude: Bool) -> ModelChoice {
        clearExpiredClaudeLimit()
        return staysOnClaude ? usual : claudeLimit.effectiveModel(for: usual, fallback: settings.fallbackModel, at: now())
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
        bringThreadsBackToClaude()
        return true
    }

    func noteClaudeUsageLimit(resetAt: Date?, message: String) {
        let at = now()
        let reset = resetAt ?? ClaudeUsageLimit.parseReset(in: message, relativeTo: at)
        guard claudeLimit.noteLimit(resetAt: reset, now: at) else { return }
        scheduleClaudeLimitReset()
        if health != nil { healthTask = Task { await runHealthCheck() } }
    }

    func updateClaudeLimit(from threads: [AgentThread]) {
        let cleared = clearExpiredClaudeLimit()
        let changed = claudeLimit.noteThreads(threads, now: now())
        if changed { scheduleClaudeLimitReset() }
        if (cleared || changed), health != nil {
            healthTask = Task { await runHealthCheck() }
        }
        for thread in claudeLimit.takeStoppedWork(in: threads, at: now()) {
            guard let run = thread.lastRunID else { continue }
            carryOns[run] = Task { await carryOn(thread, after: run) }
        }
        bringThreadsBackToClaude()
    }

    func carriesOn(after thread: AgentThread) async -> Bool {
        guard let run = thread.lastRunID, let carryOn = carryOns[run] else { return false }
        return await carryOn.value
    }

    private func carryOn(_ thread: AgentThread, after run: String) async -> Bool {
        let own = ModelChoice(provider: ModelChoice.frontier.provider, model: thread.model, effort: "")
        while claudeLimit.isActive(at: now()) {
            do {
                let next = model(for: own, staysOnClaude: !(try await mayLeaveClaude(thread)))
                guard !next.isClaude else { break }
                claudeLimit.willCarryOn(thread, on: next)
                if try await backend.carryOn(threadID: thread.id, after: run, text: Prompts.carryOn, on: next) { return true }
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

    private func bringThreadsBackToClaude() {
        guard threadListArrived else { return }
        for (id, move) in claudeLimit.takeThreadsToBringBack(listed: latestThreads, at: now()) {
            let isListed = latestThreads.contains { $0.id == id }
            Task {
                let taken = try? await backend.switchModel(of: id, toTheOneOf: move.after)
                if !isListed, taken != nil { return claudeLimit.isDone(with: move, of: id) }
                if taken == true { return }
                try? await Task.sleep(for: .seconds(askT3AgainAfter))
                claudeLimit.isNotBack(move)
                bringThreadsBackToClaude()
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
