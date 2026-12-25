import ShadesCore
@testable import ShadesT3
import XCTest

final class AnswerOnceT3Tests: XCTestCase {
    private enum Refusal { case keptForGood, forgotten, stoppedPartway }

    private final class Thread: @unchecked Sendable {
        private let lock = NSLock()
        private var commands: [(id: String, intent: String?)] = []
        private var receipts: [String: Bool] = [:]
        private var messages: [(id: String, run: String, text: String)]
        private var refusals: [Refusal]
        private var beforeTaking: [(id: String, run: String, text: String)]

        init(holding messages: [(String, String, String)], refusing refusals: [Refusal], arrivingFirst: [(String, String, String)]) {
            self.messages = messages.map { (id: $0.0, run: $0.1, text: $0.2) }
            self.refusals = refusals
            beforeTaking = arrivingFirst.map { (id: $0.0, run: $0.1, text: $0.2) }
        }

        var tried: [String] { lock.withLock { commands.map { "\($0.id)\($0.intent.map { " \($0)" } ?? "")" } } }
        var held: [String] { lock.withLock { messages.map(\.text) } }

        func takes(_ payload: [String: Any]) -> Bool? {
            lock.withLock {
                let id = payload["commandId"] as? String ?? ""
                let intent = payload["deliveryIntent"] as? String
                commands.append((id, intent))
                for early in beforeTaking {
                    messages.append(early)
                    receipts[early.id] = true
                }
                beforeTaking = []
                if let receipt = receipts[id] { return receipt }
                if intent == "steer", !refusals.isEmpty {
                    let refusal = refusals.removeFirst()
                    if refusal == .stoppedPartway { return nil }
                    if refusal == .keptForGood { receipts[id] = false }
                    return false
                }
                receipts[id] = true
                messages.append((payload["messageId"] as? String ?? "", "run-2", payload["text"] as? String ?? ""))
                return true
            }
        }

        var projection: String {
            lock.withLock {
                let runs = (1...4).map { #"{"id":"run-\#($0)","userMessageId":"m-\#($0)","status":"completed","ordinal":\#($0)}"# }
                let said = messages.map { #"{"id":"\#($0.id)","runId":"\#($0.run)","text":"\#($0.text)"}"# }
                return #"{"thread":{"title":"Work"},"runs":[\#(runs.joined(separator: ","))],"turnItems":[],"messages":[\#(said.joined(separator: ","))]}"#
            }
        }
    }

    private static let session = #"{"authenticated":true,"permissions":["orchestration:read","orchestration:operate","filesystem:read","access:write"],"expiresAt":"2099-01-01T00:00:00.000Z"}"#
    private let request = "shades-answer:run-1:0123"

    private func standIn(holding messages: [(String, String, String)] = [], refusing refusals: [Refusal] = [], arrivingFirst: [(String, String, String)] = []) async throws -> (T3Backend, Thread) {
        let thread = Thread(holding: messages, refusing: refusals, arrivingFirst: arrivingFirst)
        let local = try await LocalT3 { asked in
            switch asked.path {
            case "/.well-known/t3/environment": return (200, [:], #"{"environmentId":"e","serverVersion":"1","orchestrationProtocolVersion":2}"#)
            case "/api/auth/session": return (200, [:], Self.session)
            case "/ws": return (200, [:], "")
            default: return (204, [:], "")
            }
        }
        local.reply = { frame in
            if frame.contains("Ping") { return #"{"_tag":"Pong"}"# }
            guard let asked = try? JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [String: Any], let id = asked["id"] else { return nil }
            switch asked["tag"] as? String {
            case "orchestration.subscribeThread":
                return #"{"_tag":"Chunk","requestId":"\#(id)","values":[{"kind":"snapshot","snapshotSequence":1,"projection":\#(thread.projection)}]}"#
            case "orchestration.dispatchCommand":
                switch thread.takes(asked["payload"] as? [String: Any] ?? [:]) {
                case true?: return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Success","value":{"sequence":2}}}"#
                case false?: return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Failure","cause":[{"_tag":"Fail","error":{"message":"That run cannot be steered."}}]}}"#
                case nil: return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Failure","cause":[{"_tag":"Interrupt","fiberId":1}]}}"#
                }
            default:
                return nil
            }
        }
        addTeardownBlock { local.stop() }
        let store = MemoryCredentialStore()
        store.save(T3Credential(sessionID: "saved", token: "t-saved"))
        var machine = T3Machine.server(
            Server(address: URL(string: local.origin)!, environmentID: "e", signInHost: "box"),
            ssh: URL(fileURLWithPath: "/usr/bin/false"),
            takesPlainHTTPToThisMac: true
        )
        machine.probeTimeout = 1
        return (T3Backend(machine: machine, credentials: store, label: "Shades test", sessionTTL: "30d", renewBefore: 3600, revokesSignInsItDidntMake: false, openLink: { _ in }), thread)
    }

    func testPressingTwiceSendsOneAnswer() async throws {
        let (backend, thread) = try await standIn()
        let first = try await backend.answer(request: request, in: "t", text: "Allow", behavior: .steer)
        let second = try await backend.answer(request: request, in: "t", text: "Allow", behavior: .steer)
        let changedYourMind = try await backend.answer(request: request, in: "t", text: "Deny", behavior: .steer)
        XCTAssertEqual([first, second, changedYourMind], [true, true, false])
        XCTAssertEqual(thread.tried, ["\(request) steer"])
        XCTAssertEqual(thread.held, ["Allow"])
    }

    func testAnAnswerFromYourPhoneStandsWhetherItsThereAlreadyOrGetsThereWhileYouPress() async throws {
        let (late, held) = try await standIn(holding: [(request, "run-2", "Allow")])
        let tooLate = try await late.answer(request: request, in: "t", text: "Deny", behavior: .steer)
        XCTAssertFalse(tooLate)
        XCTAssertEqual(held.tried, [], "there's nothing left to send")

        let (racing, raced) = try await standIn(arrivingFirst: [(request, "run-2", "Allow")])
        let lost = try await racing.answer(request: request, in: "t", text: "Deny", behavior: .steer)
        XCTAssertFalse(lost, "you're told the answer T3 took, not the one it didn't")
        XCTAssertEqual(raced.held, ["Allow"])
    }

    func testAnAnswerToALaterAskingOfTheSameThingAnswersTheOlderCardAndNeverTheOtherWayRound() async throws {
        let (older, answered) = try await standIn(holding: [("shades-answer:run-3:0123", "run-4", "Allow")])
        let stale = try await older.answer(request: request, in: "t", text: "Deny", behavior: .steer)
        XCTAssertFalse(stale)
        XCTAssertEqual(answered.held, ["Allow"])

        let (newer, askedAgain) = try await standIn(holding: [(request, "run-2", "Allow")])
        let fresh = try await newer.answer(request: "shades-answer:run-3:0123", in: "t", text: "Deny", behavior: .steer)
        XCTAssertTrue(fresh, "it asked again after your first answer")
        XCTAssertEqual(askedAgain.held, ["Allow", "Deny"])

        let (other, unrelated) = try await standIn(holding: [("shades-answer:run-1:4567", "run-2", "Allow")])
        let anotherAsk = try await other.answer(request: request, in: "t", text: "Deny", behavior: .steer)
        XCTAssertTrue(anotherAsk)
        XCTAssertEqual(unrelated.held, ["Allow", "Deny"])
    }

    func testARefusedSteerGoesInUnderItsOwnIDUnlessThatIDIsUsedUp() async throws {
        let (forgets, forgetful) = try await standIn(refusing: [.forgotten])
        let sent = try await forgets.answer(request: request, in: "t", text: "Allow", behavior: .steer)
        XCTAssertTrue(sent)
        XCTAssertEqual(forgetful.tried, ["\(request) steer", request], "your phone would send this same ID, so a new one here could be a second answer")

        let (keeps, strict) = try await standIn(refusing: [.keptForGood])
        let sentAgain = try await keeps.answer(request: request, in: "t", text: "Allow", behavior: .steer)
        XCTAssertTrue(sentAgain)
        XCTAssertEqual(strict.tried, ["\(request) steer", request, "\(request):2"])
        XCTAssertEqual(strict.held, ["Allow"])
    }

    func testAnAnswerT3StoppedPartwayMayBeThereSoItNeverGoesAsAnotherCommand() async throws {
        let (backend, thread) = try await standIn(refusing: [.stoppedPartway])
        do {
            _ = try await backend.answer(request: request, in: "t", text: "Allow", behavior: .steer)
            XCTFail("T3 stopped partway through")
        } catch {
            XCTAssertEqual(error as? T3Error, .connectionLost, "stopping partway isn't a no")
        }
        XCTAssertEqual(thread.tried, ["\(request) steer"])
        let again = try await backend.answer(request: request, in: "t", text: "Allow", behavior: .steer)
        XCTAssertTrue(again)
        XCTAssertEqual(thread.tried, ["\(request) steer", "\(request) steer"])
        XCTAssertEqual(thread.held, ["Allow"])
    }

    func testQueueNeverSteersAnAnswer() async throws {
        let (backend, thread) = try await standIn()
        _ = try await backend.answer(request: request, in: "t", text: "Allow", behavior: .queue)
        XCTAssertEqual(thread.tried, [request])
    }
}
