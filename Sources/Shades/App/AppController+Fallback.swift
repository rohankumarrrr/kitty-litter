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

    func discardFailedFallbackThread(_ threadID: String?) {
        guard let threadID else { return }
        hiddenThreads.insert(threadID)
        dispatchers.remove(threadID)
        catsWork.removeValue(forKey: threadID)
        Task { [backend] in try? await backend.archive(threadID: threadID) }
    }
}
