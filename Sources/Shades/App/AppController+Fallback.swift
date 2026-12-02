import Foundation
import ShadesCore

extension AppController {
    func frontierModel(keptOffScreen: Bool) -> ModelChoice {
        clearExpiredClaudeLimit()
        guard !keptOffScreen else { return settings.frontierModel }
        return claudeLimit.effectiveModel(for: settings.frontierModel, fallback: settings.fallbackModel, at: now())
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
        saveClaudeLimit(claudeLimit)
        claudeLimitResetTask?.cancel()
        claudeLimitResetTask = nil
        bringThreadsBackToClaude()
        return true
    }

    func noteClaudeUsageLimit(resetAt: Date?, message: String) {
        let at = now()
        let reset = resetAt ?? ClaudeUsageLimit.parseReset(in: message, relativeTo: at)
        guard claudeLimit.noteLimit(resetAt: reset, now: at) else { return }
        saveClaudeLimit(claudeLimit)
        scheduleClaudeLimitReset()
        if health != nil { healthTask = Task { await runHealthCheck() } }
    }

    func updateClaudeLimit(from threads: [AgentThread]) {
        let cleared = clearExpiredClaudeLimit()
        let changed = claudeLimit.noteThreads(threads, now: now())
        if changed {
            saveClaudeLimit(claudeLimit)
            scheduleClaudeLimitReset()
        }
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
        let model = frontierModel(keptOffScreen: !(await isKittensWorkClearOfScreenlessOnes(thread)))
        guard !model.isClaude else { return false }
        claudeLimit.willCarryOn(thread, on: model)
        saveClaudeLimit(claudeLimit)
        inbox.appWillWrite(to: thread.id, at: now())
        do {
            if try await backend.carryOn(threadID: thread.id, after: run, text: Prompts.carryOn, on: model) { return true }
            claudeLimit.wasRefused(thread)
            saveClaudeLimit(claudeLimit)
            inbox.appDidntWrite(to: thread.id)
        } catch {
            claudeLimit.heardNothing(about: thread)
        }
        return false
    }

    private func bringThreadsBackToClaude() {
        guard threadListArrived else { return }
        let before = claudeLimit
        for (id, move) in claudeLimit.takeThreadsToBringBack(listed: latestThreads, at: now()) {
            let isListed = latestThreads.contains { $0.id == id }
            Task {
                do {
                    let taken = try await backend.switchModel(of: id, to: move.from)
                    guard !taken || !isListed else { return }
                    claudeLimit.wontComeBack(id, move)
                    saveClaudeLimit(claudeLimit)
                } catch {
                    claudeLimit.heardNothing(aboutBringingBack: move)
                }
            }
        }
        if claudeLimit.moves != before.moves { saveClaudeLimit(claudeLimit) }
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
