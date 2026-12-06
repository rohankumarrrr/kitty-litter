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

    var hubFallbackModelChoice: ModelChoice {
        settings.fallbackModel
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
        updateClaudeUsageDisplay()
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
        updateClaudeUsageDisplay()
        if health != nil { healthTask = Task { await runHealthCheck() } }
    }

    private static let scheduledTasksRefreshEvery: TimeInterval = 5 * 60

    func noteScheduledTasks(_ tasks: [ScheduledTask], sawServer: Bool = false) {
        let ids = Set(tasks.filter(\.enabled).compactMap(\.threadID))
        let changed = ids != scheduledThreadIDs
        scheduledThreadIDs = ids
        if sawServer { scheduledTasksSawServer = true }
        let waitingForServer = latestThreads.contains { $0.machine == .server } && !scheduledTasksSawServer
        scheduledTasksNextRefreshAt = now().addingTimeInterval(waitingForServer ? askT3AgainAfter : Self.scheduledTasksRefreshEvery)
        if changed, threadListArrived {
            if claudeLimit.isActive(at: now()) {
                actOnClaudeLimit(in: latestThreads)
            } else {
                upgradeModes(in: latestThreads)
            }
        }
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
        if cleared || changed { updateClaudeUsageDisplay() }
        if claudeLimit.isActive(at: now()) {
            refreshScheduledTasksIfNeeded(threads: threads)
            actOnClaudeLimit(in: threads)
        } else {
            if threads.contains(where: { thread in
                !thread.isWorking
                    && (thread.runtimeMode.map { $0.held(on: thread.provider ?? "") == .fullAccess && $0 != .fullAccess } ?? false)
            }) {
                refreshScheduledTasksIfNeeded(threads: threads)
            }
            upgradeModes(in: threads)
        }
        bringThreadsBack()
        resumeStoppedWork()
    }

    private func refreshScheduledTasksIfNeeded(threads: [AgentThread]) {
        guard scheduledTasksTask == nil else { return }
        let at = now()
        let hasServer = threads.contains { $0.machine == .server }
        if hasServer, !scheduledTasksHadServer {
            scheduledTasksHadServer = true
            scheduledTasksNextRefreshAt = nil
        }
        let due = scheduledTasksNextRefreshAt.map { at >= $0 } ?? true
        guard due else { return }
        scheduledTasksTask = Task { [weak self] in
            guard let self else { return }
            let tasks = await backend.scheduledTasks()
            scheduledTasksTask = nil
            if let tasks {
                noteScheduledTasks(tasks, sawServer: hasServer && backend.hasServerScheduledTasks)
            } else {
                scheduledTasksNextRefreshAt = now().addingTimeInterval(askT3AgainAfter)
            }
        }
    }

    private func actOnClaudeLimit(in threads: [AgentThread]) {
        let at = now()
        for thread in claudeLimit.takeStoppedWork(in: threads, scheduled: scheduledThreadIDs, at: at) {
            guard let run = thread.lastRunID else { continue }
            carryOns[run] = Task {
                let carriesOn = await carryOn(thread, after: run)
                if !carriesOn { restoreHeldModes() }
                return carriesOn
            }
        }
        let availableForSwitch = threads.filter { switches[$0.id] == nil && modeUpgrades[$0.id] == nil }
        for thread in claudeLimit.takeScheduledToSwitch(in: availableForSwitch, scheduled: scheduledThreadIDs, at: at) {
            let task = Task {
                let switched = await switchScheduled(thread)
                if !switched { restoreHeldModes() }
                return switched
            }
            switches[thread.id] = task
            Task {
                let switched = await task.value
                if switches[thread.id] == task { switches[thread.id] = nil }
                if !switched, claudeLimit.isActive(at: now()) { actOnClaudeLimit(in: latestThreads) }
            }
        }
        upgradeModes(in: threads)
    }

    private func upgradeModes(in threads: [AgentThread]) {
        let available = threads.filter {
            modeUpgrades[$0.id] == nil
                && switches[$0.id] == nil
                && modeReturns[$0.id] == nil
                && !inRouterFolder($0.projectPath)
                && !watch.isQuick($0.id)
        }
        for thread in claudeLimit.takeThreadsToUpgradeMode(in: available, scheduled: scheduledThreadIDs, at: now()) {
            let task = Task {
                await upgradeMode(of: thread)
            }
            modeUpgrades[thread.id] = task
            Task {
                await task.value
                if modeUpgrades[thread.id] == task { modeUpgrades[thread.id] = nil }
                if !claudeLimit.isActive(at: now()) { bringThreadsBack() }
            }
        }
    }

    private func upgradeMode(of thread: AgentThread) async {
        var startedUpgrade = false
        defer {
            if startedUpgrade { claudeLimit.didUpgradeMode(thread.id) }
        }
        let stillEligible = {
            let move = self.claudeLimit.moves[thread.id]
            let isUnreturnedMove = move != nil && move?.isBack != true
            return self.claudeLimit.isActive(at: self.now())
                || ((self.scheduledThreadIDs.contains(thread.id) || self.claudeLimit.heldModes[thread.id] != nil) && !isUnreturnedMove)
        }
        while true {
            guard stillEligible() else { return }
            do {
                let standing = try await withClaudeOut(thread)
                guard case .leaves = standing else { return }
                while let returning = modeReturns[thread.id] { await returning.value }
                guard stillEligible() else { return }
                let current = latestThreads.first(where: { $0.id == thread.id }) ?? thread
                if current.isWorking {
                    claudeLimit.clearModeUpgradeCheck(of: thread.id)
                    return
                }
                guard let provider = current.provider,
                      let currentMode = current.runtimeMode,
                      currentMode.held(on: provider) == .fullAccess,
                      currentMode != .fullAccess
                else { return }
                if !startedUpgrade {
                    claudeLimit.willUpgradeMode(thread.id)
                    startedUpgrade = true
                }
                let previous = claudeLimit.heldModes[thread.id]
                let keepsPrevious = previous?.matches(currentMode) ?? false
                let original = keepsPrevious ? previous!.original : currentMode
                claudeLimit.holdMode(of: thread.id, from: original, to: .fullAccess, replacing: currentMode, on: current.machine)
                if try await backend.setMode(.fullAccess, of: thread.id, from: nil) {
                    claudeLimit.holdMode(of: thread.id, from: original, to: .fullAccess, on: current.machine)
                    updateListedMode(of: thread.id, to: .fullAccess)
                    return
                }
                if let previous, keepsPrevious {
                    claudeLimit.holdMode(of: thread.id, from: previous.original, to: previous.held, replacing: previous.replacing, on: current.machine)
                } else {
                    claudeLimit.clearHeldMode(of: thread.id)
                }
                claudeLimit.clearModeUpgradeCheck(of: thread.id)
                return
            } catch {
                try? await Task.sleep(for: .seconds(askT3AgainAfter))
                if let current = latestThreads.first(where: { $0.id == thread.id }) {
                    guard !current.isWorking,
                          let provider = current.provider,
                          let currentMode = current.runtimeMode,
                          currentMode.held(on: provider) == .fullAccess,
                          currentMode != .fullAccess
                    else { return }
                }
            }
        }
    }

    private func prepareMode(of thread: AgentThread, for provider: String) async throws -> Bool {
        guard let currentMode = thread.runtimeMode else { return true }
        claudeLimit.willUpgradeMode(thread.id)
        defer { claudeLimit.didUpgradeMode(thread.id) }
        let existing = claudeLimit.heldModes[thread.id]
        let keepsExisting = existing?.matches(currentMode) ?? false
        if existing != nil, !keepsExisting {
            claudeLimit.clearHeldMode(of: thread.id)
        }
        let original = keepsExisting ? existing!.original : currentMode
        let target = original.held(on: provider)
        if target != original {
            claudeLimit.holdMode(of: thread.id, from: original, to: target, replacing: currentMode, on: thread.machine)
            if currentMode == target {
                claudeLimit.holdMode(of: thread.id, from: original, to: target, on: thread.machine)
                return true
            }
            let expected: RuntimeMode? = target == .fullAccess ? nil : currentMode
            let taken = try await backend.setMode(target, of: thread.id, from: expected)
            if taken {
                claudeLimit.holdMode(of: thread.id, from: original, to: target, on: thread.machine)
                updateListedMode(of: thread.id, to: target)
            }
            return taken
        }
        if keepsExisting, let existing {
            if currentMode != existing.original {
                guard try await backend.setMode(existing.original, of: thread.id, from: currentMode) else { return false }
                updateListedMode(of: thread.id, to: existing.original)
            }
            claudeLimit.clearHeldMode(of: thread.id)
        }
        return true
    }

    private func updateListedMode(of id: String, to mode: RuntimeMode, onlyIf expected: RuntimeMode? = nil) {
        guard let index = latestThreads.firstIndex(where: { $0.id == id }) else { return }
        if let expected, latestThreads[index].runtimeMode != expected { return }
        latestThreads[index].runtimeMode = mode
    }

    func carriesOn(after thread: AgentThread) async -> Bool {
        guard let run = thread.lastRunID, let carryOn = carryOns[run] else { return false }
        return await carryOn.value
    }

    func switchesToFallback(_ id: String) async -> Bool {
        guard let task = switches[id] else { return false }
        return await task.value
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
                while let switching = switches[thread.id] { _ = await switching.value }
                while let upgrading = modeUpgrades[thread.id] { await upgrading.value }
                while let returning = modeReturns[thread.id] { await returning.value }
                guard claudeLimit.isActive(at: now()) else { break }
                let current = latestThreads.first(where: { $0.id == thread.id }) ?? thread
                if current.lastRunID != run { return true }
                claudeLimit.willCarryOn(thread, on: next)
                guard try await prepareMode(of: current, for: next.provider) else { break }
                let folders = thread.machine == .server ? [] : kittens.map(\.folder)
                if try await backend.carryOn(threadID: thread.id, after: run, text: Prompts.carryOn(for: folders), on: next) { return true }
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
            if let listed = await backend.listedThreads(for: thread.id) {
                guard listed.first(where: { $0.id == thread.id })?.lastRunID == run else { return true }
                claudeLimit.wontCarryOn(thread)
                return false
            }
            try? await Task.sleep(for: .seconds(askT3AgainAfter))
        }
    }

    private func switchScheduled(_ thread: AgentThread) async -> Bool {
        let own = ModelChoice(provider: thread.provider ?? ModelChoice.frontier.provider, model: thread.model, effort: thread.effort)
        var expectedRun = thread.lastRunID
        var startedSwitch = false
        while claudeLimit.isActive(at: now()) {
            do {
                let standing = try await withClaudeOut(thread)
                guard case .leaves = standing else { break }
                let next = model(for: own, waitsForClaude: false)
                guard !next.isClaude else { break }
                var current = latestThreads.first(where: { $0.id == thread.id }) ?? thread
                if !startedSwitch {
                    guard claudeLimit.canSwitch(current, at: now()) else { break }
                    while let upgrading = modeUpgrades[thread.id] { await upgrading.value }
                    while let returning = modeReturns[thread.id] { await returning.value }
                    guard claudeLimit.isActive(at: now()) else { break }
                    current = latestThreads.first(where: { $0.id == thread.id }) ?? thread
                    guard claudeLimit.canSwitch(current, at: now()) else { break }
                    expectedRun = current.lastRunID
                    claudeLimit.willSwitch(thread.id, to: next, insteadOf: own, before: expectedRun, on: thread.machine)
                    startedSwitch = true
                } else {
                    guard current.isClaude, !current.isWorking, current.lastRunID == expectedRun else { break }
                }
                guard try await prepareMode(of: current, for: next.provider) else {
                    claudeLimit.wontSwitch(thread.id)
                    return false
                }
                if try await backend.switchModel(of: thread.id, to: .model(next), whileStillAt: .run(expectedRun)) {
                    claudeLimit.didSwitch(thread.id)
                    if !claudeLimit.isActive(at: now()) { bringThreadsBack() }
                    return true
                }
                claudeLimit.wontSwitch(thread.id)
                return false
            } catch {
                try? await Task.sleep(for: .seconds(askT3AgainAfter))
                if let current = latestThreads.first(where: { $0.id == thread.id }) {
                    if !current.isClaude {
                        if startedSwitch {
                            claudeLimit.didSwitch(thread.id)
                            if !claudeLimit.isActive(at: now()) { bringThreadsBack() }
                        }
                        return true
                    }
                    if current.isWorking || current.lastRunID != expectedRun {
                        if startedSwitch { claudeLimit.wontSwitch(thread.id) }
                        return false
                    }
                }
            }
        }
        guard startedSwitch else { return false }
        guard let move = claudeLimit.moves[thread.id], move.awaitingFallback else {
            claudeLimit.didSwitch(thread.id)
            return false
        }
        let took = await tookTheLastSwitch(thread.id, to: move.to)
        claudeLimit.didSwitch(thread.id)
        if took, !claudeLimit.isActive(at: now()) { bringThreadsBack() }
        return took
    }

    private func tookTheLastSwitch(_ id: String, to fallback: ModelChoice) async -> Bool {
        while true {
            if let listed = await backend.listedThreads(for: id) {
                if let thread = listed.first(where: { $0.id == id }),
                   thread.provider == fallback.provider,
                   thread.model == fallback.model
                {
                    return true
                }
                claudeLimit.wontSwitch(id)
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
                if !isListed, taken == true {
                    claudeLimit.isDone(with: move, of: id)
                    return restoreHeldModes()
                }
                if taken == true {
                    var lastRun: String?
                    if move.awaitingFallback,
                       let listed = await backend.listedThreads(for: id),
                       let current = listed.first(where: { $0.id == id }),
                       !current.isWorking
                    {
                        lastRun = current.lastRunID
                    }
                    claudeLimit.didBringBack(move, of: id, lastRun: lastRun)
                    if claudeLimit.moves[id]?.awaitingFallback != true { restoreHeldModes() }
                    return
                }
                try? await Task.sleep(for: .seconds(askT3AgainAfter))
                claudeLimit.isNotBack(move, of: id)
                if claudeLimit.isActive(at: now()) { upgradeModes(in: latestThreads) }
                bringThreadsBack()
            }
        }
        restoreHeldModes()
    }

    private func restoreHeldModes() {
        for (id, restore) in claudeLimit.takeThreadsToRestoreMode(listed: latestThreads) {
            let isListed = latestThreads.contains { $0.id == id }
            modeReturns[id] = Task {
                let taken = try? await backend.setMode(restore.target, of: id, from: restore.from)
                let isOver = taken == true
                if isOver { updateListedMode(of: id, to: restore.target, onlyIf: restore.from) }
                let unlistedWaiting = taken == false && !isListed
                claudeLimit.triedToRestoreMode(of: id, isOver: isOver)
                modeReturns[id] = nil
                if !isOver { upgradeModes(in: latestThreads) }
                guard !isOver, !unlistedWaiting else { return }
                Task {
                    try? await Task.sleep(for: .seconds(askT3AgainAfter))
                    restoreHeldModes()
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
