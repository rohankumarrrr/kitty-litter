import Foundation
import os
import ShadesCore

struct LauncherAsks {
    private struct Ask {
        var run: String?
        var at: Date
        var wait: TimeInterval
    }

    private static let waitsWhenT3DoesntSay: ClosedRange<TimeInterval> = 30...1800
    private static let waitsWhenItCouldntBeRead: ClosedRange<TimeInterval> = 5...120

    private var asks: [String: Ask] = [:]

    fileprivate func isDue(for thread: AgentThread, at date: Date) -> Bool {
        guard let last = asks[thread.id], last.run == thread.lastRunID else { return true }
        return !(0..<last.wait).contains(date.timeIntervalSince(last.at))
    }

    fileprivate mutating func heard(_ starter: ThreadOrigin.Starter?, about thread: AgentThread, at date: Date) {
        let waits: ClosedRange<TimeInterval>
        switch starter {
        case .thread?:
            asks[thread.id] = nil
            return
        case .person?, .unknown?: waits = Self.waitsWhenT3DoesntSay
        case .unread?, nil: waits = Self.waitsWhenItCouldntBeRead
        }
        var wait = waits.lowerBound
        if let last = asks[thread.id], last.run == thread.lastRunID { wait = max(wait, last.wait * 2) }
        asks[thread.id] = Ask(run: thread.lastRunID, at: date, wait: min(wait, waits.upperBound))
    }

    fileprivate mutating func forget(allBut listed: [String: AgentThread]) {
        asks = asks.filter { listed[$0.key] != nil }
    }
}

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
        launcherAsks.forget(allBut: byID)

        while !frontier.isEmpty {
            var nextWave: [AgentThread] = []
            var toFetch: [AgentThread] = []
            let askingAt = now()
            for worker in frontier where seen.insert(worker.id).inserted {
                if let known = launchers[worker.id] {
                    record.launchers[worker.id] = known
                    if let parent = byID[known], parent.startedByAgent, !seen.contains(parent.id) {
                        nextWave.append(parent)
                    }
                } else if launcherAsks.isDue(for: worker, at: askingAt) {
                    toFetch.append(worker)
                }
            }
            if !toFetch.isEmpty {
                lookups += toFetch.count
                let fetched = await askWhoLaunched(toFetch, backend: backend)
                let answeredAt = now()
                for (worker, starter) in fetched {
                    launcherAsks.heard(starter, about: worker, at: answeredAt)
                    guard case .thread(let launcher)? = starter else { continue }
                    launchers[worker.id] = launcher
                    record.launchers[worker.id] = launcher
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

    private func askWhoLaunched(_ threads: [AgentThread], backend: AgentBackend) async -> [(AgentThread, ThreadOrigin.Starter?)] {
        await withTaskGroup(of: (AgentThread, ThreadOrigin.Starter?).self) { group in
            var remaining = threads.makeIterator()
            func enqueueNext() {
                guard !Task.isCancelled, let thread = remaining.next() else { return }
                group.addTask { (thread, await backend.origin(of: thread.id)?.startedBy) }
            }
            for _ in 0..<Self.launcherLookupsAtOnce { enqueueNext() }
            var answers: [(AgentThread, ThreadOrigin.Starter?)] = []
            while let answer = await group.next() {
                answers.append(answer)
                enqueueNext()
            }
            return answers
        }
    }
}
