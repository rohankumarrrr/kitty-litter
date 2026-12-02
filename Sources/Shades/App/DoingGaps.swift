import Foundation
import ShadesCore

struct DoingGaps: Equatable {
    var kitten: String
    var workersLeftOut: Int
    var linesWithoutAThread: Int

    static func found(for kittens: [Kitten], backlogs: [String: Backlog], threads: [AgentThread], schedules: [ScheduledTask]?) -> [DoingGaps] {
        let record = WorkRecord(backlogs: backlogs, schedules: schedules)
        let owners = KittenBoard.Owners(kittens)
        let routines = Set((schedules ?? []).filter(\.enabled).compactMap(\.threadID))
        let listed = Set(threads.map(\.id))
        let leftOut = threads.filter { thread in
            thread.startedByAgent && !thread.isDelegated && !thread.isLiveTest && thread.status.isActive && record.doing[thread.id] == nil && !routines.contains(thread.id)
        }
        let byKitten = Dictionary(grouping: leftOut) { owners.of($0)?.id }
        return kittens.compactMap { kitten in
            let doing = (backlogs[kitten.id]?.items ?? []).filter { $0.level == .doing }
            let gaps = DoingGaps(
                kitten: kitten.name,
                workersLeftOut: byKitten[kitten.id]?.count ?? 0,
                linesWithoutAThread: doing.filter { $0.thread.map { !listed.contains($0) } ?? true }.count
            )
            return gaps.workersLeftOut + gaps.linesWithoutAThread == 0 ? nil : gaps
        }
    }

    var finding: HealthFinding {
        let problems = [
            workersLeftOut == 0 ? nil : "\(workersLeftOut) of \(kitten)'s threads at work \(workersLeftOut == 1 ? "isn't" : "aren't") under Doing in its backlog.md, so if one stops early, Activity can't tell it isn't finished.",
            linesWithoutAThread == 0 ? nil : "\(linesWithoutAThread) \(linesWithoutAThread == 1 ? "line" : "lines") under \(kitten)'s Doing \(linesWithoutAThread == 1 ? "names" : "name") no thread T3 lists, so Activity can't show \(linesWithoutAThread == 1 ? "it" : "them").",
        ]
        return HealthFinding(
            check: "doing: \(kitten)",
            ok: false,
            problem: problems.compactMap { $0 }.joined(separator: " "),
            fix: "Ask \(kitten) to keep one line under Doing for each thread it starts, ending in \u{201C} · thread <id>\u{201D}, and to take it off when the work is done.",
            advice: true
        )
    }
}
