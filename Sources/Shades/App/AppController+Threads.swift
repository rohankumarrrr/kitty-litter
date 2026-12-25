import Foundation
import ShadesCore

extension AppController {
    func stopThread(_ id: String) {
        guard !stoppingThreads.contains(id),
              let thread = listedThread(id),
              !isWithShades(thread),
              !thread.isLiveTest,
              thread.isWorking,
              let runID = thread.activeRunID ?? thread.lastRunID
        else { return }
        stoppingThreads.insert(id)
        inbox.noteStopped(id, run: runID)
        keepInbox()
        channels.refresh()
        Task { [weak self, backend] in
            defer { self?.stoppingThreads.remove(id) }
            do {
                let taken = try await backend.stopRun(threadID: id, runID: runID)
                guard let self else { return }
                guard taken else {
                    self.rollbackStopped(id, run: runID, message: CatWords.couldntStop)
                    return
                }
                let children = await self.runningChildren(of: id)
                if !children.isEmpty {
                    self.stoppedChildrenNotices[id] = children
                }
                self.channels.refresh()
            } catch {
                self?.rollbackStopped(id, run: runID, message: CatWords.problem(error, while: .agents))
            }
        }
    }

    func stopThreads(_ ids: [String]) {
        var seen: Set<String> = []
        let targets = ids.filter { seen.insert($0).inserted }
        guard !targets.isEmpty else { return }
        for id in targets { stopThread(id) }
        let stoppedSet = Set(targets)
        for (parent, children) in stoppedChildrenNotices {
            let remaining = children.filter { !stoppedSet.contains($0) }
            stoppedChildrenNotices[parent] = remaining.isEmpty ? nil : remaining
        }
        channels.refresh()
    }

    func dismissStoppedChildren(for parentID: String) {
        guard stoppedChildrenNotices.removeValue(forKey: parentID) != nil else { return }
        channels.refresh()
    }

    func pruneStoppedChildrenNotices(with threads: [AgentThread]) {
        guard !stoppedChildrenNotices.isEmpty else { return }
        let byID = Dictionary(threads.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for (parent, children) in stoppedChildrenNotices {
            if let listed = byID[parent], listed.isWorking, inbox.userStoppedRuns[parent] != listed.activeRunID ?? listed.lastRunID {
                stoppedChildrenNotices[parent] = nil
                continue
            }
            let remaining = children.filter { byID[$0]?.isWorking == true }
            stoppedChildrenNotices[parent] = remaining.isEmpty ? nil : remaining
        }
    }

    func carryOnThread(_ id: String) {
        guard !continuingThreads.contains(id),
              let thread = listedThread(id),
              canManuallyCarryOn(thread, at: now())
        else { return }
        continuingThreads.insert(id)
        let previousStopped = inbox.userStoppedRuns[id]
        inbox.clearStopped(id)
        stoppedChildrenNotices.removeValue(forKey: id)
        keepInbox()
        channels.refresh()

        let folders = manualCarryOnFolders(for: thread)
        let text = Prompts.manualCarryOn(for: folders)
        let wroteAt = now()
        inbox.appWillWrite(to: id, at: wroteAt)
        Task { [weak self, backend] in
            defer { self?.continuingThreads.remove(id) }
            do {
                let taken = try await backend.continueRun(threadID: id, after: thread.lastRunID, text: text)
                guard let self, !taken else { return }
                self.rollbackCarryOn(id, previousStopped: previousStopped, wroteAt: wroteAt, message: CatWords.couldntCarryOn)
            } catch {
                self?.rollbackCarryOn(id, previousStopped: previousStopped, wroteAt: wroteAt, message: CatWords.problem(error, while: .agents))
            }
        }
    }

    func carryOnAllThreads(_ ids: [String]) {
        let at = now()
        var seen: Set<String> = []
        let eligible = ids.filter { seen.insert($0).inserted }.compactMap { id -> AgentThread? in
            guard let thread = listedThread(id), isEligibleForCarryOnAll(thread, at: at) else { return nil }
            return thread
        }
        guard eligible.count >= 2 else { return }
        for thread in eligible {
            carryOnThread(thread.id)
        }
    }

    private func listedThread(_ id: String) -> AgentThread? {
        latestThreads.first(where: { $0.id == id }) ?? channels.listed(id)
    }

    private func canManuallyCarryOn(_ thread: AgentThread, at date: Date) -> Bool {
        guard !isWithShades(thread),
              !thread.isLiveTest,
              !thread.isDelegated,
              !thread.isSettled,
              !thread.isWorking,
              thread.status == .failed || thread.status == .interrupted
        else { return false }
        if thread.stoppedByUsageLimit, let reset = thread.usageLimitResetAt, reset > date { return false }
        if claudeLimit.isWaiting(thread) { return false }
        return true
    }

    private func isEligibleForCarryOnAll(_ thread: AgentThread, at date: Date) -> Bool {
        guard canManuallyCarryOn(thread, at: date),
              !inbox.wasStoppedByYou(thread),
              !thread.stoppedByUsageLimit
        else { return false }
        if let started = thread.lastRunStartedAt, let ended = thread.lastRunEndedAt, started > ended {
            return false
        }
        let stoppedAt = thread.lastRunEndedAt ?? thread.updatedAt
        return date.timeIntervalSince(stoppedAt) <= ChannelBook.carryOnAllWindow
    }

    private func manualCarryOnFolders(for thread: AgentThread) -> [String] {
        guard !thread.isClaude, thread.machine == .mac else { return [] }
        return loadKittens().filter { !$0.planned && KittenBoard.belongs(thread, to: $0) }.map(\.folder)
    }

    private func rollbackStopped(_ id: String, run: String, message: String) {
        inbox.clearStopped(id, run: run)
        keepInbox()
        channels.refresh()
        say(message, fades: true)
    }

    private func rollbackCarryOn(_ id: String, previousStopped: String?, wroteAt: Date, message: String) {
        inbox.appDidntWrite(to: id, at: wroteAt)
        if let previousStopped { inbox.noteStopped(id, run: previousStopped) }
        keepInbox()
        channels.refresh()
        say(message, fades: true)
    }

    private func runningChildren(of parentID: String) async -> [String] {
        let active = latestThreads
            .filter { $0.id != parentID && $0.isWorking && !hiddenThreads.contains($0.id) && !isWithShades($0) && !$0.isLiveTest }
            .sorted { $0.updatedAt > $1.updatedAt }
        guard !active.isEmpty else { return [] }
        let byID = Dictionary(latestThreads.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var known = channels.knownLaunchers.merging(launchers) { _, latest in latest }
        var children: [String] = []
        for candidate in active {
            var currentID = candidate.id
            var visited: Set<String> = [currentID]
            for _ in 0..<8 {
                let nextID: String?
                if let cached = known[currentID] {
                    nextID = cached
                } else if let current = byID[currentID], current.startedByAgent {
                    let resolved = await launcher(of: current)
                    if let resolved { known[currentID] = resolved }
                    nextID = resolved
                } else {
                    nextID = nil
                }
                guard let nextID else { break }
                if nextID == parentID {
                    children.append(candidate.id)
                    break
                }
                guard visited.insert(nextID).inserted else { break }
                currentID = nextID
            }
        }
        return children
    }
}
