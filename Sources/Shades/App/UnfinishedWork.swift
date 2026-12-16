import Foundation
import ShadesCore

enum WaitingOn: Equatable {
    case working(WorkingOn?)
    case you
    case claude(until: Date)
    case pullRequest(Int, checking: Bool)
    case worker(String)
    case backgroundTask
    case schedule(Date?)
    case nothing
}

struct WorkRecord: Equatable {
    var doing: [String: String] = [:]
    var launchers: [String: String] = [:]
    var schedules: [ScheduledTask]?

    init(doing: [String: String] = [:], launchers: [String: String] = [:], schedules: [ScheduledTask]? = nil) {
        self.doing = doing
        self.launchers = launchers
        self.schedules = schedules
    }

    init(backlogs: [String: Backlog], schedules: [ScheduledTask]?) {
        self.schedules = schedules
        for (kitten, backlog) in backlogs {
            for thread in backlog.doing { doing[thread] = kitten }
        }
    }

    func schedules(on thread: AgentThread) -> [ScheduledTask] {
        (schedules ?? []).filter { $0.enabled && $0.threadID == thread.id }
    }

    func wake(of thread: AgentThread) -> ThreadWake {
        guard schedules != nil else { return .unknown }
        let own = schedules(on: thread)
        return own.isEmpty ? .nothing : .schedule(own.compactMap(\.nextRunAt).min())
    }

    func keepsGoing(_ thread: AgentThread) -> Bool {
        thread.status.isActive || doing[thread.id] != nil || (!thread.isSettled && thread.pullRequest?.isOpen == true)
    }
}

struct UnfinishedWork {
    private let record: WorkRecord
    private let threads: [String: AgentThread]
    private let unfinished: Set<String>
    private let workers: [String: [String]]

    init(_ threads: [String: AgentThread], record: WorkRecord) {
        self.record = record
        self.threads = threads
        var unfinished = Set(threads.values.filter { !$0.isLiveTest && record.keepsGoing($0) }.map(\.id))
        for worker in unfinished {
            var next = record.launchers[worker]
            while let launcher = next, let thread = threads[launcher], !thread.isSettled, unfinished.insert(launcher).inserted {
                next = record.launchers[launcher]
            }
        }
        self.unfinished = unfinished
        workers = Dictionary(grouping: unfinished.filter { record.launchers[$0] != nil }.sorted()) { record.launchers[$0] ?? "" }
    }

    func contains(_ thread: AgentThread) -> Bool {
        unfinished.contains(thread.id) || KittenBoard.needsYou(thread) || (!thread.isSettled && thread.status != .completed && record.schedules(on: thread).isEmpty)
    }

    func launcher(of thread: AgentThread, where isFound: (AgentThread) -> Bool) -> AgentThread? {
        var seen: Set<String> = [thread.id]
        var next = record.launchers[thread.id]
        while let id = next, seen.insert(id).inserted, let launcher = threads[id] {
            if isFound(launcher) { return launcher }
            next = record.launchers[id]
        }
        return nil
    }

    func waitingOn(_ thread: AgentThread, asksYou: Set<String>, title: (AgentThread) -> String, now: Date) -> WaitingOn? {
        waitingOn(thread, asksYou: asksYou, title: title, now: now, above: [])
    }

    private func waitingOn(_ thread: AgentThread, asksYou: Set<String>, title: (AgentThread) -> String, now: Date, above: Set<String>) -> WaitingOn? {
        guard contains(thread) else { return nil }
        let needsYou = KittenBoard.needsYou(thread)
        if thread.status.isActive, !thread.turnEnded, !needsYou { return nil }
        if asksYou.contains(thread.id) { return .you }
        if needsYou { return nil }
        switch thread.awaiting {
        case .worker(let title)?: return .worker(title)
        case .pullRequest(let number, let checking)?: return .pullRequest(number, checking: checking)
        case .backgroundTask?: return .backgroundTask
        case nil where thread.turnEnded: return .backgroundTask
        case nil: break
        }
        if thread.isClaude, let reset = thread.usageLimitResetAt, reset > now { return .claude(until: reset) }
        let above = above.union([thread.id])
        let moving = (workers[thread.id] ?? []).filter { !above.contains($0) }.compactMap { threads[$0] }.first { worker in
            if worker.status.isActive { return true }
            let next = waitingOn(worker, asksYou: asksYou, title: title, now: now, above: above)
            return next != nil && next != .nothing
        }
        if let moving { return .worker(title(moving)) }
        switch record.wake(of: thread) {
        case .unknown: return nil
        case .nothing: return .nothing
        case .schedule(let next): return .schedule(next)
        }
    }
}
