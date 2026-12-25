import Foundation
@testable import ShadesT3

struct MadeUpThread {
    typealias JSON = [String: Any]

    struct Event {
        var sequence: Int
        var type: String
        var payload: JSON
    }

    struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 29)
        }
    }

    let id: String
    private(set) var sequence: Int
    private(set) var events: [Event] = []
    private let startSequence: Int
    private let start: JSON
    private var dice: Dice
    private var second = 0
    private var ordinal = 1_000_000
    private var runCount = 0
    private var run: JSON = [:]
    private var going: [JSON] = []
    private var checklist: JSON = [:]
    private var thread: JSON
    private static let model: JSON = ["instanceId": "claudeAgent", "model": "claude-opus-5-6"]

    init(id: String = "made-up", rows: Int = 0, seed: UInt64 = 7, rowsPerRun: Int = 130) {
        self.id = id
        dice = Dice(state: seed)
        var head: JSON = ["id": id, "title": "Shades test: made up", "runtimeMode": "auto", "projectId": "p1", "createdBy": "user"]
        head["worktreePath"] = NSNull()
        head["modelSelection"] = Self.model
        thread = head
        start = ["thread": head, "runs": [JSON](), "turnItems": [JSON](), "plans": [JSON]()]
        startSequence = 100
        sequence = 100
        for row in 0..<rows {
            if row % rowsPerRun == 0 {
                if row > 0 { endRun("completed") }
                startRun()
            } else {
                finishedItem()
            }
        }
    }

    func whole(at cut: Int? = nil) -> JSON {
        Self.fold(events.filter { $0.sequence <= cut ?? sequence }, onto: start)
    }

    static func fold(_ events: [Event], onto start: JSON) -> JSON {
        var projection = start
        var runs: [String: JSON] = [:]
        var items: [String: JSON] = [:]
        var plans: [String: JSON] = [:]
        for event in events {
            let key = event.payload["id"] as? String ?? ""
            switch event.type {
            case "run.created", "run.updated": runs[key] = event.payload
            case "turn-item.updated": items[key] = event.payload
            case "plan.updated": plans[key] = event.payload
            case "thread.metadata-updated", "thread.visited", "thread.runtime-mode-updated": projection["thread"] = event.payload
            default: break
            }
        }
        func ordinal(_ row: JSON) -> Int { row["ordinal"] as? Int ?? 0 }
        func id(_ row: JSON) -> String { row["id"] as? String ?? "" }
        projection["runs"] = runs.values.sorted { ordinal($0) < ordinal($1) }
        projection["turnItems"] = items.values.sorted { (ordinal($0), id($0)) < (ordinal($1), id($1)) }
        projection["plans"] = plans.values.sorted { id($0) < id($1) }
        return projection
    }

    func snapshot(at cut: Int? = nil) -> JSON {
        var projection = whole(at: cut)
        let items = projection["turnItems"] as? [JSON] ?? []
        projection["visibleTurnItems"] = items.enumerated().map { at, item -> JSON in
            ["position": at, "visibility": "local", "sourceThreadId": id, "sourceItemId": item["id"] ?? "", "item": item]
        }
        projection["messages"] = items.filter { $0["messageId"] != nil }.map { item -> JSON in
            ["id": item["messageId"] ?? "", "threadId": id, "runId": item["runId"] ?? "", "text": item["text"] ?? "", "createdAt": item["startedAt"] ?? "", "updatedAt": item["updatedAt"] ?? ""]
        }
        let last = events.last { $0.sequence <= cut ?? sequence }?.sequence ?? startSequence
        return ["kind": "snapshot", "snapshotSequence": last, "projection": projection]
    }

    func news(_ event: Event) -> JSON {
        ["kind": "event", "sequence": event.sequence, "event": ["id": "event:\(event.sequence)", "threadId": id, "type": event.type, "occurredAt": Self.time(event.sequence), "payload": event.payload] as JSON]
    }

    mutating func add(_ type: String, _ payload: JSON) {
        sequence += Int.random(in: 1...4, using: &dice)
        events.append(Event(sequence: sequence, type: type, payload: payload))
    }

    mutating func startRun(asked text: String? = nil) {
        runCount += 1
        let message = "message-\(runCount)"
        let runID = "run:thread:\(id):ordinal:\(runCount)"
        run = ["id": runID, "threadId": id, "ordinal": runCount, "userMessageId": message, "status": "queued", "modelSelection": Self.model]
        run["startedAt"] = NSNull()
        run["completedAt"] = NSNull()
        add("run.created", run)
        var item = newItem("user_message")
        item["messageId"] = message
        item["text"] = text ?? words(900)
        item["createdBy"] = "user"
        item["inputIntent"] = "turn_start"
        item["attachments"] = [JSON]()
        add("turn-item.updated", finished(item))
        run["status"] = "running"
        run["startedAt"] = tick()
        add("run.updated", run)
    }

    mutating func endRun(_ status: String) {
        for item in going { add("turn-item.updated", finished(item)) }
        going = []
        run["status"] = status
        run["completedAt"] = tick()
        add("run.updated", run)
    }

    mutating func finishedItem() {
        let kinds = ["command_execution", "command_execution", "dynamic_tool", "dynamic_tool", "file_change", "reasoning", "assistant_message"]
        add("turn-item.updated", finished(newItem(kinds.randomElement(using: &dice) ?? "reasoning")))
    }

    mutating func say(_ text: String) {
        var item = newItem("assistant_message")
        item["text"] = text
        add("turn-item.updated", finished(item))
    }

    mutating func aFewSecondsOfWork() {
        for _ in 0..<2 {
            let item = newItem(Bool.random(using: &dice) ? "command_execution" : "dynamic_tool")
            add("node.updated", ["id": "node:\(sequence)", "status": "running"])
            add("turn-item.updated", item)
            add("turn-item.updated", finished(item))
            add("provider-turn.updated", ["id": "turn:\(sequence)", "status": "running"])
        }
    }

    mutating func somethingHappens() {
        if runCount == 0 || run["status"] as? String != "running" { return startRun() }
        switch Int.random(in: 0..<16, using: &dice) {
        case 0...3:
            let item = newItem(["command_execution", "dynamic_tool", "file_change", "subagent", "web_search"].randomElement(using: &dice) ?? "subagent")
            going.append(item)
            add("turn-item.updated", item)
        case 4, 5:
            guard let item = going.popLast() else { return finishedItem() }
            add("turn-item.updated", finished(item))
        case 6:
            var item = newItem("assistant_message")
            item["text"] = words(20)
            add("turn-item.updated", item)
            item["text"] = "\(item["text"] ?? "") \(words(20))"
            add("message.updated", ["id": item["messageId"] ?? "", "threadId": id, "text": item["text"] ?? ""])
            add("turn-item.updated", finished(item))
        case 7:
            var item = newItem("error")
            item["failure"] = ["message": words(12), "class": "provider"] as JSON
            add("turn-item.updated", finished(item))
        case 8:
            var item = newItem("command_execution")
            item["ordinal"] = ordinal - Int.random(in: 1...3, using: &dice)
            add("turn-item.updated", item)
        case 9:
            guard var item = events.last(where: { $0.type == "turn-item.updated" })?.payload else { return }
            ordinal += 1
            item["ordinal"] = ordinal
            add("turn-item.updated", item)
        case 10:
            var item = newItem("dynamic_tool")
            item["parentItemId"] = "turn-item:parent"
            item["startedAt"] = Self.time(second)
            add("turn-item.updated", item)
        case 11:
            checklistMoves()
        case 12:
            thread["title"] = "Shades test: \(words(8))"
            add("thread.metadata-updated", thread)
        case 13:
            add(["provider-turn.updated", "checkpoint.captured", "thread.visit-recorded"].randomElement(using: &dice) ?? "node.updated", ["id": "other-\(sequence)"])
        case 14:
            say(words(30))
        default:
            endRun(["completed", "failed", "interrupted"].randomElement(using: &dice) ?? "completed")
        }
    }

    private mutating func checklistMoves() {
        let steps = (1...3).map { step -> JSON in
            ["text": "Step \(step)", "status": ["pending", "running", "completed"].randomElement(using: &dice) ?? "pending", "durationAnchorAt": Self.time(second)]
        }
        if checklist["runId"] as? String != run["id"] as? String {
            checklist = ["id": "plan-\(Int.random(in: 100...999, using: &dice))-\(runCount)", "threadId": id, "runId": run["id"] ?? "", "kind": "todo_list"]
        }
        checklist["status"] = Int.random(in: 0..<5, using: &dice) == 0 ? "superseded" : "active"
        checklist["steps"] = steps
        add("plan.updated", checklist)
    }

    private mutating func newItem(_ type: String) -> JSON {
        ordinal += 1
        let native = "toolu_\(ordinal)_\(id)"
        var item: JSON = ["threadId": id, "ordinal": ordinal, "status": "running", "type": type]
        item["id"] = "turn-item:provider:claudeAgent:native-item:\(native)"
        item["nodeId"] = "node:provider:claudeAgent:native-item:\(native)"
        item["runId"] = run["id"] ?? NSNull()
        item["nativeItemRef"] = ["driver": "claudeAgent", "nativeId": native]
        item["parentItemId"] = NSNull()
        item["startedAt"] = tick()
        item["completedAt"] = NSNull()
        item["updatedAt"] = Self.time(second)
        switch type {
        case "command_execution": item["input"] = words(180)
        case "dynamic_tool":
            item["toolName"] = ["Read", "Grep", "Edit"].randomElement(using: &dice) ?? "Read"
            item["input"] = ["file_path": "/code/\(words(30))", "limit": 200] as JSON
        case "file_change": item["fileName"] = "/code/\(words(30))"
        case "reasoning": item["text"] = words(420)
        case "assistant_message":
            item["messageId"] = "message:\(native)"
            item["text"] = words(700)
        default: break
        }
        return item
    }

    private mutating func finished(_ item: JSON) -> JSON {
        var item = item
        item["status"] = "completed"
        item["completedAt"] = tick()
        item["updatedAt"] = Self.time(second)
        return item
    }

    private mutating func words(_ length: Int) -> String {
        let some = ["sock", "basket", "window", "reads", "again", "merge", "owner", "layout", "evening", "scroll"]
        var text = ""
        while text.count < length { text += (text.isEmpty ? "" : " ") + (some.randomElement(using: &dice) ?? "sock") }
        return String(text.prefix(length))
    }

    private mutating func tick() -> String {
        second += Int.random(in: 0...2, using: &dice)
        return Self.time(second)
    }

    private static func time(_ second: Int) -> String {
        let days = second / 86_400
        return String(format: "2026-12-%02dT%02d:%02d:%02d.%03dZ", 1 + days, second / 3_600 % 24, second / 60 % 60, second % 60, second % 7 * 100)
    }
}
