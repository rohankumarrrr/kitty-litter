import ShadesCore
@testable import ShadesT3
import XCTest

final class T3StepsTests: XCTestCase {
    private let sentinel = "SENTINEL-FROM-THE-STEP"

    private func time(_ second: Int) -> String {
        String(format: "2026-12-04T01:%02d:%02d.000Z", second / 60, second % 60)
    }

    private func date(_ second: Int) throws -> Date {
        try XCTUnwrap(T3Wire.parseDate(time(second)))
    }

    private func step(_ type: String, _ from: Int, to: Int? = nil, tool: String? = nil, run: String = "r1", status: String? = nil, extra: [String: Any] = [:]) -> [String: Any] {
        var json: [String: Any] = [
            "id": "\(type)-\(from)", "type": type, "runId": run, "status": status ?? (to == nil ? "running" : "completed"),
            "startedAt": time(from), "completedAt": to.map(time) ?? NSNull(), "updatedAt": time(to ?? from),
            "nativeItemRef": ["driver": "claudeAgent", "nativeId": "n\(from)", "strength": "strong"],
        ]
        if type == "dynamic_tool" {
            json["toolName"] = tool ?? NSNull()
            json["input"] = ["file_path": "/Users/someone/notes.txt", "limit": 40]
            json["output"] = [["type": "text", "text": "The notes."]]
        }
        return json.merging(extra) { $1 }
    }

    private func said(_ from: Int, run: String = "r1", type: String = "reasoning") -> [String: Any] {
        step(type, from, to: from, run: run, extra: ["text": "Hm."])
    }

    private func asked(_ message: String, at second: Int, run: String = "r1", extra: [String: Any] = [:]) -> [String: Any] {
        step("user_message", second, to: second, run: run, extra: ["id": "ask-\(message)", "messageId": message, "text": "Please do \(message).", "createdBy": "user"].merging(extra) { $1 })
    }

    private func read(_ items: [[String: Any]], runs: [[String: Any]]? = nil, plans: [[String: Any]] = []) throws -> ThreadTranscript {
        let runs = runs ?? [run("r1", asked: "m1")]
        let data = try JSONSerialization.data(withJSONObject: ["thread": ["title": "Work"], "runs": runs, "turnItems": items, "plans": plans])
        let projection = try T3Wire.decoder().decode(T3Wire.Projection.self, from: data)
        return T3Transcript.transcript(
            in: projection.turnItems.compactMap(\.value),
            runs: projection.runs.compactMap(\.value),
            plans: projection.plans?.compactMap(\.value) ?? [],
            sender: { $0 }
        )
    }

    private func run(_ id: String, asked message: String, status: String = "running", from: Int = 0, to: Int? = nil) -> [String: Any] {
        ["id": id, "userMessageId": message, "status": status, "startedAt": time(from), "completedAt": to.map(time) ?? NSNull()]
    }

    private func plan(_ steps: [(String, String, Int?)], run: String = "r1", status: String = "active", kind: String = "todo_list") -> [String: Any] {
        ["id": "plan-\(steps.count)", "kind": kind, "runId": run, "status": status, "steps": steps.enumerated().map { index, step in
            ["id": "task-\(index)", "text": step.0, "status": step.1].merging(step.2.map { ["durationAnchorAt": time($0)] } ?? [:]) { $1 }
        }]
    }

    func testEachKindOfStepIsCountedAndT3sOwnBookkeepingIsnt() throws {
        let work = try XCTUnwrap(read([
            asked("m1", at: 0),
            step("command_execution", 1, to: 2, extra: ["input": "Preparing workspace", "nativeItemRef": NSNull()]),
            said(3),
            step("dynamic_tool", 4, to: 5, tool: "ToolSearch"),
            step("dynamic_tool", 6, to: 7, tool: "TaskUpdate"),
            step("command_execution", 8, to: 9), step("command_execution", 10, to: 11, status: "failed"),
            step("file_change", 12, to: 13),
            step("file_search", 14, to: 15), step("web_search", 16, to: 17), step("dynamic_tool", 18, to: 19, tool: "Grep"),
            step("dynamic_tool", 20, to: 21, tool: "Read"),
            step("subagent", 22, to: 23),
            step("dynamic_tool", 24, to: 25, tool: "mcp__mail__send"), step("dynamic_tool", 26, to: 27),
            step("checkpoint", 28, to: 28),
        ]).runs.first)
        XCTAssertEqual(work.taken, [.command: 2, .edit: 1, .search: 3, .read: 1, .subtask: 1, .tool: 2])
        XCTAssertEqual(work.latest, RunWork.Latest(kind: .tool, inARow: 2, since: try date(24), endedAt: try date(27)))
        XCTAssertEqual(work.movedAt, try date(28))
        XCTAssertNil(work.endedAt)
    }

    func testNothingAStepWasDoneToIsEverKept() throws {
        let secrets: [String: Any] = [
            "input": sentinel, "output": sentinel, "title": sentinel, "fileName": sentinel, "diffStr": sentinel, "oldStr": sentinel, "newStr": sentinel,
            "pattern": sentinel, "patterns": [sentinel], "prompt": sentinel, "progress": sentinel, "result": sentinel, "viewedImagePath": sentinel,
            "results": [["title": sentinel, "url": "https://example.com/\(sentinel)", "snippet": sentinel]], "explanation": sentinel,
        ]
        let types = ["command_execution", "file_change", "file_search", "web_search", "subagent", "dynamic_tool", "reasoning", "proposed_plan", "approval_request", "compaction"]
        let items = types.enumerated().map { index, type in step(type, index, to: index == types.count - 1 ? nil : index, tool: "/Users/\(sentinel)/notes.txt", extra: secrets) }
            + [step("dynamic_tool", 20, to: 21, tool: "Read", extra: ["input": ["file_path": sentinel], "output": ["text": sentinel]])]
        let transcript = try read([asked("m1", at: 0)] + items, plans: [plan([(sentinel, "running", 1)], kind: "proposed_plan")])
        XCTAssertEqual(transcript.runs.first?.taken.values.reduce(0, +), 7)
        XCTAssertFalse(String(describing: transcript.runs).contains(sentinel), "only the kind of a step may be kept, never the command, the path, the page or the words of it")
    }

    func testARunKeepsItsOwnNewestChecklistWithHowLongItsBeenOnEachStep() throws {
        let transcript = try read(
            [asked("m1", at: 0), step("file_change", 5, to: 6, run: "r1"), asked("m2", at: 20, run: "r2"), step("command_execution", 25, run: "r2")],
            runs: [run("r1", asked: "m1", status: "completed", to: 15), run("r2", asked: "m2", from: 20)],
            plans: [
                plan([("Make the file", "completed", nil)], run: "r1", status: "completed"),
                plan([("An older list", "running", 21)], run: "r2", status: "superseded"),
                plan([("Make the file", "completed", nil), ("Wait a bit", "running", 24), ("Change the file", "pending", 24)], run: "r2"),
            ]
        )
        XCTAssertEqual(transcript.runs.map(\.checklist), [
            [RunWork.ListedStep("Make the file", state: .done)],
            [RunWork.ListedStep("Make the file", state: .done), RunWork.ListedStep("Wait a bit", state: .underWay, since: try date(24)), RunWork.ListedStep("Change the file", state: .waiting, since: try date(24))],
        ])
        XCTAssertEqual(transcript.runs.map(\.endedAt), [try date(15), nil])
        XCTAssertEqual(transcript.runs[1].workingOn(at: try date(30)).what, .step(2, of: 3, words: "Wait a bit"))
    }

    func testAChecklistStepNeverCarriesAScreenBlock() throws {
        let transcript = try read([asked("m1", at: 0)], plans: [plan([("Read it <screen>\(sentinel)</screen>", "running", 1)])])
        XCTAssertEqual(transcript.runs.first?.checklist.map(\.words), ["Read it"])
    }

    func testTheStepItsOnIsTheOneUnderWayAndNotAQuickOneStartedBesideIt() throws {
        let latest = { (items: [[String: Any]]) in try self.read([self.asked("m1", at: 0)] + items).runs.first?.latest }
        XCTAssertEqual(
            try latest([said(1), step("dynamic_tool", 2, to: 3, tool: "Read"), step("command_execution", 4), step("dynamic_tool", 5, to: 6, tool: "Read")]),
            RunWork.Latest(kind: .command, since: try date(4)), "called together, and the command is what it waits for"
        )
        XCTAssertEqual(
            try latest([said(1), step("command_execution", 2), said(3), step("file_change", 4, to: 5), step("file_change", 6, to: 7)]),
            RunWork.Latest(kind: .edit, inARow: 2, since: try date(4), endedAt: try date(7)), "it left the command running and went on"
        )
        XCTAssertEqual(
            try latest([step("file_change", 2, status: "pending"), step("command_execution", 8, to: 9)]),
            RunWork.Latest(kind: .command, since: try date(8), endedAt: try date(9)), "an edit that waited for a yes stays pending until the run is over"
        )
        XCTAssertEqual(
            try latest([step("command_execution", 1, to: 2), said(3), step("command_execution", 4, to: 5), said(6, type: "assistant_message"), step("command_execution", 7)]),
            RunWork.Latest(kind: .command, inARow: 3, since: try date(1)), "thinking and talking between them doesn't start the count again"
        )
        let over = try read([asked("m1", at: 0), step("command_execution", 4)], runs: [run("r1", asked: "m1", status: "interrupted", to: 9)]).runs.first
        XCTAssertEqual(over?.latest?.isUnderWay, false, "nothing is under way in a run that's over")
        XCTAssertEqual(over?.endedAt, try date(9))
    }

    func testARunsWorkGoesWithTheExchangeItAnswers() throws {
        let transcript = try read(
            [
                asked("m1", at: 0), step("command_execution", 1, to: 2),
                asked("m2", at: 3, run: "r1"), step("command_execution", 4, to: 5),
                step("notification", 10, to: 10, run: "r2"), step("command_execution", 11, to: 12, run: "r2"),
                asked("m4", at: 20, run: "r3"), step("error", 21, to: 21, run: "r3", extra: ["failure": ["message": "Claude usage limit reached."]]),
                asked(T3Wire.carryOnID(after: "r3"), at: 30, run: "r4", extra: ["createdBy": "agent"]), step("command_execution", 31, run: "r4"),
            ],
            runs: [
                run("r1", asked: "m1", status: "completed", to: 6), run("r2", asked: "woken", status: "completed", from: 10, to: 13),
                run("r3", asked: "m4", status: "failed", from: 20, to: 22), run("r4", asked: T3Wire.carryOnID(after: "r3"), from: 30),
                ["id": "r5", "userMessageId": "m6", "status": "queued", "startedAt": NSNull()],
            ]
        )
        XCTAssertEqual(transcript.runs.map(\.id), ["r1", "r2", "r3", "r4"], "a run that's only queued has done nothing")
        XCTAssertEqual(transcript.runs.map(\.exchangeID), ["ask-m2", "ask-m2", "ask-m4", "ask-m4"], "a steered run with what steered it, a woken one with the last, and one carried on with what asked for the work")
    }

    func testASubagentsOwnStepsAndAnotherRunsAreLeftOut() throws {
        let transcript = try read([
            asked("m1", at: 0), step("subagent", 1), step("command_execution", 2, to: 3, extra: ["parentItemId": "subagent-1"]), step("file_change", 4, to: 5, run: "other"),
        ])
        XCTAssertEqual(transcript.runs.first?.taken, [.subtask: 1])
    }

    private func workingOn(_ items: [[String: Any]], at second: Int) throws -> WorkingOn {
        try XCTUnwrap(read([asked("m1", at: 0)] + items).runs.first).workingOn(at: try date(second))
    }

    func testASubtaskStillGoingIsNeverNothingNewHoweverQuietTheAgentIs() throws {
        let items = [step("subagent", 2), said(3, type: "assistant_message"), step("dynamic_tool", 4, to: 5, tool: "Read"), said(6, type: "assistant_message")]
        XCTAssertEqual(try workingOn(items, at: 606), WorkingOn(run: "r1", what: .kind(.subtask, isOne: true), time: .on(since: try date(2))))
        XCTAssertEqual(try workingOn(items, at: 30).what, .kind(.read, isOne: true), "while it's still busy itself, that's what it's on")
    }

    func testAStepThatsOverGivesWayToThinkingAfterAMinute() throws {
        let thinking = step("reasoning", 4, extra: ["text": "Hm.", "updatedAt": time(1500)])
        let items = [step("dynamic_tool", 2, to: 3, tool: "Read"), thinking]
        XCTAssertEqual(try workingOn(items, at: 1501), WorkingOn(run: "r1", what: .thinking, time: .on(since: try date(3))))
        XCTAssertEqual(try workingOn(items, at: 40).what, .kind(.read, isOne: true), "not between two steps")
    }
}
