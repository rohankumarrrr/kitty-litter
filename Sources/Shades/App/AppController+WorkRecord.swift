import Foundation
import os
import ShadesCore

extension AppController {
    private static let launcherLookupsAtOnce = 8
    private static let slowRecord: Duration = .milliseconds(250)
    private static let loadingLogger = Logger(subsystem: "dev.shades.app", category: "loading")

    func invalidateWorkRecordSchedules() {
        cachedWorkRecordSchedules = nil
    }

    func applyMutatedScheduledTask(_ task: ScheduledTask) {
        if var cached = cachedWorkRecordSchedules {
            if let index = cached.tasks.firstIndex(where: { $0.id == task.id && $0.machine == task.machine }) {
                cached.tasks[index] = task
            } else {
                cached.tasks.append(task)
            }
            cached.at = now()
            cachedWorkRecordSchedules = cached
        }
        channels.updateScheduledTask(task)
    }

    private func workRecordSchedules(for threads: [AgentThread]) async -> [ScheduledTask]? {
        let currentNow = now()
        if let cached = cachedWorkRecordSchedules,
           currentNow.timeIntervalSince(cached.at) < workRecordSchedulesTTL
        {
            let needsServerNow = threads.contains { $0.machine == .server } && !cached.sawServer && backend.hasServerScheduledTasks
            if !needsServerNow {
                return cached.tasks
            }
        }
        let fetched = await backend.scheduledTasks()
        if let fetched {
            cachedWorkRecordSchedules = (fetched, now(), backend.hasServerScheduledTasks)
        }
        return fetched
    }

    func workRecord(of threads: [AgentThread]) async -> WorkRecord {
        let started = ContinuousClock.now
        let backend = backend
        async let schedules = workRecordSchedules(for: threads)
        let backlogs = readPriorities(loadKittens().filter { !$0.planned }).backlogs
        let backlogsRead = ContinuousClock.now
        var record = WorkRecord(backlogs: backlogs, schedules: await schedules)
        let schedulesIn = ContinuousClock.now
        var lookups = 0
        let byID = Dictionary(threads.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var frontier = threads.filter { !$0.isLiveTest && record.keepsGoing($0) && $0.startedByAgent }
        var seen: Set<String> = []

        while !frontier.isEmpty {
            var nextWave: [AgentThread] = []
            var toFetch: [String] = []
            for worker in frontier where seen.insert(worker.id).inserted {
                if let known = launchers[worker.id] {
                    record.launchers[worker.id] = known
                    if let parent = byID[known], parent.startedByAgent, !seen.contains(parent.id) {
                        nextWave.append(parent)
                    }
                } else {
                    toFetch.append(worker.id)
                }
            }
            if !toFetch.isEmpty {
                lookups += toFetch.count
                let fetched = await resolveLaunchers(of: toFetch, backend: backend)
                for (id, launcher) in fetched {
                    launchers[id] = launcher
                    record.launchers[id] = launcher
                    if let parent = byID[launcher], parent.startedByAgent, !seen.contains(parent.id) {
                        nextWave.append(parent)
                    }
                }
            }
            frontier = nextWave
        }
        let total = ContinuousClock.now - started
        if total >= Self.slowRecord {
            let backlogsMs = Int((backlogsRead - started) / .milliseconds(1))
            let schedulesMs = Int((schedulesIn - backlogsRead) / .milliseconds(1))
            let launchersMs = Int((ContinuousClock.now - schedulesIn) / .milliseconds(1))
            let totalMs = Int(total / .milliseconds(1))
            Self.loadingLogger.info(
                "slow work record: total=\(totalMs, privacy: .public)ms backlogs=\(backlogsMs, privacy: .public)ms schedules=\(schedulesMs, privacy: .public)ms launchers=\(launchersMs, privacy: .public)ms lookups=\(lookups, privacy: .public)"
            )
        }
        return record
    }

    private func resolveLaunchers(of ids: [String], backend: AgentBackend) async -> [(String, String)] {
        await withTaskGroup(of: (String, String?).self) { group in
            var remaining = ids.makeIterator()
            func enqueueNext() {
                guard !Task.isCancelled, let id = remaining.next() else { return }
                group.addTask {
                    guard case .thread(let launcher)? = await backend.origin(of: id)?.startedBy else { return (id, nil) }
                    return (id, launcher)
                }
            }
            for _ in 0..<Self.launcherLookupsAtOnce { enqueueNext() }
            var resolved: [(String, String)] = []
            while let (id, launcher) = await group.next() {
                if let launcher { resolved.append((id, launcher)) }
                enqueueNext()
            }
            return resolved
        }
    }
}
