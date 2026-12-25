import ShadesCore
@testable import ShadesT3
import TestSupport
import XCTest

final class T3AskedWordsTests: XCTestCase {
    private enum Answer {
        case item(String), refused, cutOff, droppedLine
    }

    private final class Script: @unchecked Sendable {
        private let lock = NSLock()
        private var answers: [Answer]
        private var made = 0
        private var threads: [AgentThread] = []

        init(_ answers: [Answer]) { self.answers = answers }

        var asks: Int { lock.withLock { made } }
        var seen: [AgentThread] { lock.withLock { threads } }
        func next() -> Answer {
            lock.withLock {
                made += 1
                return answers.count > 1 ? answers.removeFirst() : answers[0]
            }
        }
        func see(_ new: [AgentThread]) { lock.withLock { threads += new } }
    }

    private static let question = #"{"id":"i","type":"user_input","status":"waiting","questions":[{"id":"q","question":"Which colour?","options":[{"label":"Red"},{"label":"Blue"}]}]}"#
    private static let command = #"{"id":"i","type":"runtime_request","status":"waiting","prompt":"npm test"}"#

    private func waiting(on kind: String) -> String {
        let pending = #"{"id":"req-1","kind":"\#(kind)","createdAt":"2026-11-05T04:00:00.000Z","blocking":true}"#
        let thread = [
            ("__ID__", "t"), ("__PROJECT__", "p"), ("__TITLE__", "Paint the shed"), ("__STATUS__", "waiting"), ("__UPDATED__", "2026-11-05T04:00:00.000Z"),
            (#""__PENDING__""#, pending), (#""__PARENT__""#, "null"), (#""__RELATIONSHIP__""#, "null"), (#""__ARCHIVED__""#, "null"),
        ].reduce(T3Fixtures.threadTemplate) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
        let project = [("__ID__", "p"), ("__TITLE__", "Shed"), ("__ROOT__", "/code/shed")].reduce(T3Fixtures.projectTemplate) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
        return #"{"kind":"snapshot","snapshot":{"schemaVersion":2,"snapshotSequence":1,"threads":[\#(thread)],"archivedThreads":[],"projects":[\#(project)]}}"#
    }

    private func threads(waitingOn kind: String, answers: [Answer], until isDone: @escaping (Script) -> Bool) async throws -> Script {
        let script = Script(answers)
        let shell = waiting(on: kind)
        let local = try await LocalT3 { _ in (200, [:], "") }
        addTeardownBlock { local.stop() }
        local.reply = { [weak local] frame in
            if frame.contains("Ping") { return #"{"_tag":"Pong"}"# }
            guard let request = try? JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [String: Any],
                  let id = request["id"] as? String, let tag = request["tag"] as? String
            else { return nil }
            switch tag {
            case "orchestration.subscribeShell": return #"{"_tag":"Chunk","requestId":"\#(id)","values":[\#(shell)]}"#
            case "orchestration.getTurnItem":
                switch script.next() {
                case .item(let item): return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Success","value":{"item":\#(item)}}}"#
                case .cutOff: return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Failure","cause":[{"_tag":"Interrupt","fiberId":1}]}}"#
                case .refused: break
                case .droppedLine:
                    local?.drop()
                    return nil
                }
            default: break
            }
            return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Failure","cause":[{"_tag":"Fail","error":{"message":"No such thing"}}]}}"#
        }
        let url = URL(string: "ws://127.0.0.1:\(local.port)/ws")!
        let hub = T3ThreadHub(socket: T3Socket(quickestRetry: 0.01, slowestRetry: 0.05) { _ in URLRequest(url: url) }, scratchRoot: nil, quickestAsk: 0.01, slowestAsk: 0.05)
        let (updates, sink) = AsyncStream<[AgentThread]>.makeStream()
        let watching = Task { for await update in updates { script.see(update) } }
        await hub.add(sink, id: UUID())
        await hub.start()
        await until { isDone(script) }
        await hub.stop()
        watching.cancel()
        return script
    }

    func testAQuestionWhoseWordsDidntComeIsAskedForAgainAndNeverShownWithNone() async throws {
        for trouble in [[Answer.cutOff], [.cutOff, .cutOff, .cutOff], [.droppedLine], [.droppedLine, .cutOff]] {
            let script = try await threads(waitingOn: "user_input", answers: trouble + [.item(Self.question)]) { $0.seen.last?.pendingQuestion != nil }
            XCTAssertEqual(Set(script.seen.compactMap { $0.pendingQuestion?.text }), ["Which colour?"], "\(trouble)")
            XCTAssertEqual(script.seen.last?.pendingQuestion?.options, ["Red", "Blue"], "\(trouble)")
            XCTAssertTrue(script.seen.allSatisfy { $0.status == .waitingForAnswer }, "it says it's waiting meanwhile")
        }
    }

    func testAnApprovalWhoseWordsDidntComeIsAskedForAgainAndNeverShownWithoutThem() async throws {
        for trouble in [Answer.cutOff, .droppedLine] {
            let script = try await threads(waitingOn: "command", answers: [trouble, .item(Self.command)]) { $0.seen.last?.pendingApprovals.isEmpty == false }
            XCTAssertEqual(Set(script.seen.flatMap { $0.pendingApprovals.map(\.summary) }), ["Run: npm test"], "\(trouble)")
            XCTAssertTrue(script.seen.allSatisfy { $0.status == .waitingForApproval }, "it says it's waiting meanwhile")
        }
    }

    func testWhatT3SaysItCantGiveIsShownInPlainWordsRatherThanNever() async throws {
        let approval = try await threads(waitingOn: "command", answers: [.refused]) { $0.seen.last?.pendingApprovals.isEmpty == false }
        XCTAssertEqual(approval.seen.last?.pendingApprovals.map(\.summary), ["Run a command"])
        XCTAssertEqual(approval.asks, 1)
        let question = try await threads(waitingOn: "user_input", answers: [.refused]) { $0.seen.last?.pendingQuestion != nil }
        XCTAssertEqual(question.seen.last?.pendingQuestion?.text, "")
        XCTAssertEqual(question.asks, 1)
    }
}
