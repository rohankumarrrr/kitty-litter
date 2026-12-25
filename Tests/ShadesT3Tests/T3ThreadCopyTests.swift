import ShadesCore
@testable import ShadesT3
import XCTest

final class T3ThreadCopyTests: XCTestCase {
    private func read<Value: Decodable>(_ json: [String: Any], as type: Value.Type = Value.self) throws -> Value {
        try T3Wire.decoder().decode(Value.self, from: JSONSerialization.data(withJSONObject: json))
    }

    private func copy(of json: [String: Any], thread: String = "made-up", at sequence: Int = 0) throws -> T3ThreadCopy {
        try XCTUnwrap(T3ThreadCopy(of: thread, try read(json), sequence: sequence, connection: 1, bytes: 0))
    }

    private func news(in json: [String: Any]) throws -> (change: T3Wire.ThreadChange, sequence: Int) {
        guard case .change(let change, let sequence) = try read(json, as: T3Wire.ThreadNews.self) else { throw CocoaError(.coderInvalidValue) }
        return (change, sequence)
    }

    private func told(_ projection: T3Wire.Projection) -> ThreadTranscript {
        T3Transcript.transcript(
            in: projection.turnItems.compactMap(\.value),
            runs: projection.runs.compactMap(\.value),
            plans: projection.plans?.compactMap(\.value) ?? [],
            sender: { $0 }
        )
    }

    func testACopyBroughtUpToDateIsWhatTheWholeThreadSaysForEveryCut() throws {
        var kinds: Set<String> = []
        for seed in UInt64(1)...6 {
            var thread = MadeUpThread(rows: 3, seed: seed, rowsPerRun: 2)
            for _ in 0..<40 { thread.somethingHappens() }
            kinds.formUnion(thread.events.map(\.type))
            let cuts = [thread.events[0].sequence - 1] + thread.events.map(\.sequence)
            let wholes = try cuts.map { try copy(of: thread.whole(at: $0), at: $0) }
            let changes = try thread.events.map { try news(in: thread.news($0)) }
            for start in cuts.indices {
                var kept = wholes[start]
                for next in start..<changes.count {
                    XCTAssertTrue(kept.take(changes[next].change, sequence: changes[next].sequence), "\(thread.events[next].type) in thread \(seed) should be one it knows")
                    guard kept.projection == wholes[next + 1].projection else {
                        return XCTFail("thread \(seed), read at \(cuts[start]) and brought up to \(cuts[next + 1]) by \(thread.events[next].type), isn't what T3 has")
                    }
                }
                XCTAssertEqual(kept.sequence, thread.sequence)
                XCTAssertEqual(told(kept.projection), told(try read(thread.whole())))
                XCTAssertEqual(T3Wire.endedRuns(in: kept.projection), T3Wire.endedRuns(in: try read(thread.whole())))
            }
        }
        XCTAssertTrue(kinds.isSuperset(of: ["run.created", "run.updated", "turn-item.updated", "plan.updated", "thread.metadata-updated", "message.updated"]))
    }

    func testTheRecordedTurnsAreTakenExactlyForEveryCut() throws {
        for (frames, thread) in [(T3Fixtures.streamedTurn, T3Fixtures.streamedTurnThreadID), (T3Fixtures.approvalTurn, T3Fixtures.approvalTurnThreadID)] {
            let values = try frames.flatMap { frame -> [[String: Any]] in
                let chunk = try JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [String: Any]
                return chunk?["values"] as? [[String: Any]] ?? []
            }
            let events = values.compactMap { value -> MadeUpThread.Event? in
                guard let sequence = value["sequence"] as? Int, let event = value["event"] as? [String: Any] else { return nil }
                return MadeUpThread.Event(sequence: sequence, type: event["type"] as? String ?? "", payload: event["payload"] as? [String: Any] ?? [:])
            }
            XCTAssertEqual(events.count, frames.count)
            let none: [[String: Any]] = []
            let start: [String: Any] = ["thread": ["id": thread, "title": "Before"], "runs": none, "turnItems": none, "plans": none]
            let changes = try values.map { try news(in: $0) }
            for from in 0...events.count {
                var kept = try copy(of: MadeUpThread.fold(Array(events[..<from]), onto: start), thread: thread, at: from == 0 ? 0 : events[from - 1].sequence)
                for next in from..<events.count {
                    XCTAssertTrue(kept.take(changes[next].change, sequence: changes[next].sequence), events[next].type)
                    let whole = try copy(of: MadeUpThread.fold(Array(events[...next]), onto: start), thread: thread)
                    XCTAssertEqual(kept.projection, whole.projection)
                }
            }
        }
    }

    func testWhateverItCantTakeExactlyItRefuses() throws {
        let thread = MadeUpThread(rows: 6)
        let last = thread.events.count - 1
        let item = try XCTUnwrap(thread.events.last { $0.type == "turn-item.updated" })
        let run = try XCTUnwrap(thread.events.last { $0.type == "run.updated" })
        let next = thread.sequence + 1

        func event(_ type: String, _ payload: [String: Any], at sequence: Int, changing field: String? = nil, to value: Any = NSNull()) -> [String: Any] {
            var payload = payload
            if let field { payload[field] = value }
            return thread.news(MadeUpThread.Event(sequence: sequence, type: type, payload: payload))
        }
        var fromAnother = event("turn-item.updated", item.payload, at: next)
        fromAnother["event"] = (fromAnother["event"] as? [String: Any])?.merging(["threadId": "another"]) { $1 }

        let refused: [(String, [String: Any])] = [
            ("an event it's had", thread.news(thread.events[last])),
            ("an event from before", thread.news(thread.events[0])),
            ("a kind it doesn't know", event("turn-item.removed", item.payload, at: next)),
            ("a rollback being asked for", event("checkpoint.rollback-requested", ["id": "c"], at: next)),
            ("a run rolled back", event("run.updated", run.payload, at: next, changing: "status", to: "rolled_back")),
            ("a deleted thread", event("thread.deleted", ["id": thread.id, "title": "t"], at: next)),
            ("a new mode", event("thread.runtime-mode-updated", ["id": thread.id, "title": "t"], at: next)),
            ("another thread's event", fromAnother),
            ("another thread's item", event("turn-item.updated", item.payload, at: next, changing: "threadId", to: "another")),
            ("an item with no place", event("turn-item.updated", item.payload, at: next, changing: "ordinal")),
            ("a second run in the same place", event("run.created", run.payload, at: next, changing: "id", to: "another-run")),
            ("a checklist with no ID", event("plan.updated", ["threadId": thread.id, "id": 4, "kind": "todo_list", "status": "active"], at: next)),
        ]
        for (what, json) in refused {
            var kept = try copy(of: thread.whole(), at: thread.sequence)
            do {
                let (change, sequence) = try news(in: json)
                XCTAssertFalse(kept.take(change, sequence: sequence), "\(what) has to send it back to the whole thread")
            } catch is DecodingError {}
            XCTAssertEqual(kept.sequence, thread.sequence, what)
        }
        var kept = try copy(of: thread.whole(), at: thread.sequence)
        let (fine, sequence) = try news(in: event("turn-item.updated", item.payload, at: next))
        XCTAssertTrue(kept.take(fine, sequence: sequence), "so what was refused was refused for what was wrong with it")
    }

    func testAThreadInAnOrderItDoesntKnowIsNeverKept() throws {
        let whole = MadeUpThread(rows: 6).whole()
        for rows in ["turnItems", "runs", "plans"] {
            var json = whole
            var first = (whole[rows] as? [[String: Any]])?.first ?? ["kind": "todo_list", "status": "active", "id": "b"]
            var second = first
            first["id"] = "b"
            second["id"] = "a"
            json[rows] = [first, second]
            XCTAssertNil(T3ThreadCopy(of: "made-up", try read(json), sequence: 1, connection: 1, bytes: 0), rows)
        }
    }
}
