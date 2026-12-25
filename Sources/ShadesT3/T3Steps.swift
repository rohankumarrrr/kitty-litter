import Foundation
import ShadesCore

enum T3Steps {
    static func runs(in items: [T3Wire.TurnItem], runs: [T3Wire.Run], plans: [T3Wire.Plan], answering: (String) -> String?) -> [RunWork] {
        let byRun = Dictionary(grouping: T3Wire.ownItems(items).filter { $0.runId != nil && !$0.isUserMessage }) { $0.runId ?? "" }
        let lists = Dictionary(plans.filter(\.isChecklist).compactMap { plan in plan.runId.map { ($0, plan) } }, uniquingKeysWith: { $1 })
        return runs.compactMap { run in
            guard let startedAt = run.startedAt else { return nil }
            let items = byRun[run.id] ?? []
            let movedAt = items.flatMap { [$0.startedAt, $0.completedAt, $0.updatedAt].compactMap { $0 } }.max() ?? startedAt
            let isOver = run.outcome != nil
            return RunWork(
                id: run.id,
                exchangeID: answering(run.id),
                startedAt: startedAt,
                endedAt: isOver ? run.completedAt ?? movedAt : nil,
                movedAt: max(movedAt, startedAt),
                taken: Dictionary(items.compactMap { item in item.stepKind.map { ($0, 1) } }, uniquingKeysWith: +),
                latest: latest(in: items, isOver: isOver),
                subtasks: isOver ? nil : subtasksUnderWay(in: items),
                checklist: lists[run.id]?.listed ?? []
            )
        }
    }

    private static func latest(in items: [T3Wire.TurnItem], isOver: Bool) -> RunWork.Latest? {
        let steps = items.enumerated().compactMap { at, item in item.stepKind.map { (kind: $0, at: at, item: item) } }
        let wentOn = items.lastIndex { $0.isAssistantMessage || $0.isReasoning } ?? -1
        guard let current = steps.lastIndex(where: { $0.at > wentOn && $0.item.isRunning }) ?? steps.indices.last else { return nil }
        let kind = steps[current].kind
        let first = steps[..<current].lastIndex { $0.kind != kind }.map { $0 + 1 } ?? 0
        let item = steps[current].item
        return RunWork.Latest(kind: kind, inARow: current - first + 1, since: steps[first].item.when, endedAt: item.isRunning && !isOver ? nil : item.completedAt ?? item.updatedAt ?? item.when)
    }

    private static func subtasksUnderWay(in items: [T3Wire.TurnItem]) -> RunWork.Latest? {
        let going = items.filter { $0.stepKind == .subtask && $0.isRunning }
        return going.first.map { RunWork.Latest(kind: .subtask, inARow: going.count, since: $0.when) }
    }
}

extension T3Wire {
    struct Plan: Decodable, Equatable {
        struct Step: Decodable, Equatable {
            let text: String
            let status: String
            let durationAnchorAt: Date?
        }

        let id: Lossy<String>?
        let kind: String
        let status: String
        let runId: String?
        let steps: [Lossy<Step>]?

        var isChecklist: Bool { kind == "todo_list" && status != "superseded" }

        var listed: [RunWork.ListedStep] {
            (steps ?? []).compactMap(\.value).map { step in
                let state: RunWork.ListedStep.State = switch step.status {
                case "completed": .done
                case "running": .underWay
                default: .waiting
                }
                return RunWork.ListedStep(withoutToolBlocks(Prompts.withoutScreenBlocks(step.text)), state: state, since: step.durationAnchorAt)
            }
        }
    }
}

extension T3Wire.TurnItem {
    // Outside the repo: how Claude keeps its checklist and finds its tools, which T3 sends as steps too.
    private static let bookkeeping: Set<String> = ["todowrite", "taskcreate", "taskupdate", "tasklist", "taskget", "toolsearch"]

    var isReasoning: Bool { type == "reasoning" }
    // Outside the repo: an edit that waited for a yes can stay pending until its run is over.
    var isRunning: Bool { status == "running" }

    var stepKind: RunWork.Kind? {
        switch type {
        // Outside the repo: T3 sends its own "Preparing workspace" as a command, with nothing from the provider behind it.
        case "command_execution": return nativeItemRef == nil ? nil : .command
        case "file_change": return .edit
        case "file_search", "web_search": return .search
        case "subagent": return .subtask
        case "dynamic_tool":
            let tool = toolName?.lowercased() ?? ""
            if Self.bookkeeping.contains(tool) { return nil }
            return ["read", "notebookread"].contains(tool) ? .read : ["grep", "glob", "ls"].contains(tool) ? .search : .tool
        default: return nil
        }
    }
}
