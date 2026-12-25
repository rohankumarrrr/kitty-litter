import ShadesCore
@testable import ShadesT3
import XCTest

final class AnswerOnceT3Tests: XCTestCase {
    private enum Refusal { case keptForGood, forgotten, stoppedPartway, anyTry, replyLost }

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

        var stopsReadingOnceTold = false
        var isReadable: Bool { !stopsReadingOnceTold || lock.withLock { commands.isEmpty } }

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
                let isForSteersOnly = refusals.first.map([.keptForGood, .forgotten, .stoppedPartway].contains) == true
                let trouble = refusals.isEmpty || isForSteersOnly && intent != "steer" ? nil : refusals.removeFirst()
                switch trouble {
                case .keptForGood?, .anyTry?:
                    receipts[id] = false
                    return false
                case .forgotten?: return false
                case .stoppedPartway?: return nil
                case .replyLost?, nil: break
                }
                receipts[id] = true
                messages.append((payload["messageId"] as? String ?? "", "run-2", payload["text"] as? String ?? ""))
                return trouble == .replyLost ? nil : true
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
                guard thread.isReadable else { return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Failure","cause":[{"_tag":"Fail","error":{"message":"Not now."}}]}}"# }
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

    private var refused = 0

    @MainActor
    private func press(_ text: String, on backend: T3Backend, for request: String? = nil) async throws -> AnswerTaken {
        let tries = RefusedTries(last: refused) { [weak self] number in await self?.note(number) }
        return try await backend.answer(request: request ?? self.request, after: tries, in: "t", text: text, behavior: .steer)
    }

    @MainActor
    private func note(_ number: Int) { refused = number }

    func testPressingTwiceSendsOneAnswer() async throws {
        let (backend, thread) = try await standIn()
        let first = try await press("Allow", on: backend)
        let second = try await press("Allow", on: backend)
        let changedYourMind = try await press("Deny", on: backend)
        XCTAssertEqual([first, second, changedYourMind], [.yours, .yours, .another("Allow")])
        XCTAssertEqual(thread.tried, ["\(request) steer"])
        XCTAssertEqual(thread.held, ["Allow"])
    }

    func testAnAnswerFromYourPhoneStandsWhetherItsThereAlreadyOrGetsThereWhileYouPress() async throws {
        let (late, held) = try await standIn(holding: [(request, "run-2", "Allow")])
        let tooLate = try await press("Deny", on: late)
        XCTAssertEqual(tooLate, .another("Allow"))
        XCTAssertEqual(held.tried, [], "there's nothing left to send")

        let (racing, raced) = try await standIn(arrivingFirst: [(request, "run-2", "Allow")])
        let lost = try await press("Deny", on: racing)
        XCTAssertEqual(lost, .another("Allow"), "you're told the answer T3 took, not the one it didn't")
        XCTAssertEqual(raced.held, ["Allow"])
    }

    func testAnAnswerToALaterAskingOfTheSameThingAnswersTheOlderCardAndNeverTheOtherWayRound() async throws {
        let (older, answered) = try await standIn(holding: [("shades-answer:run-3:0123", "run-4", "Allow")])
        let stale = try await press("Deny", on: older)
        XCTAssertEqual(stale, .another("Allow"))
        XCTAssertEqual(answered.held, ["Allow"])

        let (newer, askedAgain) = try await standIn(holding: [(request, "run-2", "Allow")])
        let fresh = try await press("Deny", on: newer, for: "shades-answer:run-3:0123")
        XCTAssertEqual(fresh, .yours, "it asked again after your first answer")
        XCTAssertEqual(askedAgain.held, ["Allow", "Deny"])

        let (other, unrelated) = try await standIn(holding: [("shades-answer:run-1:4567", "run-2", "Allow")])
        let anotherAsk = try await press("Deny", on: other)
        XCTAssertEqual(anotherAsk, .yours)
        XCTAssertEqual(unrelated.held, ["Allow", "Deny"])
    }

    func testARefusedSteerGoesInUnderItsOwnIDUnlessThatIDIsUsedUp() async throws {
        let (forgets, forgetful) = try await standIn(refusing: [.forgotten])
        let sent = try await press("Allow", on: forgets)
        XCTAssertEqual(sent, .yours)
        XCTAssertEqual(forgetful.tried, ["\(request) steer", request], "your phone would send this same ID, so a new one here could be a second answer")

        let (keeps, strict) = try await standIn(refusing: [.keptForGood])
        let sentAgain = try await press("Allow", on: keeps)
        XCTAssertEqual(sentAgain, .yours)
        XCTAssertEqual(strict.tried, ["\(request) steer", request, "\(request):2"])
        XCTAssertEqual(strict.held, ["Allow"])
    }

    func testAnAnswerT3StoppedPartwayMayBeThereSoItNeverGoesAsAnotherCommand() async throws {
        let (backend, thread) = try await standIn(refusing: [.stoppedPartway])
        do {
            _ = try await press("Allow", on: backend)
            XCTFail("T3 stopped partway through")
        } catch {
            XCTAssertEqual(error as? T3Error, .connectionLost, "stopping partway isn't a no")
        }
        XCTAssertEqual(thread.tried, ["\(request) steer"])
        let again = try await press("Allow", on: backend)
        XCTAssertEqual(again, .yours)
        XCTAssertEqual(thread.tried, ["\(request) steer", "\(request) steer"])
        XCTAssertEqual(thread.held, ["Allow"])
    }

    func testDenyAfterAnAllowThatNeverArrivedIsTheAnswerTheThreadHolds() async throws {
        let (backend, thread) = try await standIn(refusing: [.stoppedPartway])
        do {
            _ = try await press("Allow", on: backend)
            XCTFail("nothing says T3 has it")
        } catch {
            XCTAssertEqual(error as? T3Error, .connectionLost)
        }
        XCTAssertEqual(thread.held, [])
        let taken = try await press("Deny", on: backend)
        XCTAssertEqual(taken, .yours)
        XCTAssertEqual(thread.held, ["Deny"])
    }

    func testDenyAfterAnAllowWhoseReplyWasLostIsNeverSentAndYoureToldAllowStands() async throws {
        let (backend, thread) = try await standIn(refusing: [.replyLost])
        do {
            _ = try await press("Allow", on: backend)
            XCTFail("the reply was lost")
        } catch {
            XCTAssertEqual(error as? T3Error, .connectionLost)
        }
        let taken = try await press("Deny", on: backend)
        XCTAssertEqual(taken, .another("Allow"))
        XCTAssertEqual(thread.tried, ["\(request) steer"], "no second answer is sent")
        XCTAssertEqual(thread.held, ["Allow"])
    }

    func testAPressAfterT3RefusedTheLastOneIsANewCommandAndTheThreadStillHearsOneAnswer() async throws {
        let (backend, thread) = try await standIn(refusing: [.anyTry, .anyTry])
        do {
            _ = try await press("Allow", on: backend)
            XCTFail("T3 refused it")
        } catch {
            XCTAssertEqual(error as? T3Error, .rejected("That run cannot be steered."))
        }
        XCTAssertEqual(refused, 2)
        let before = thread.tried
        let taken = try await press("Deny", on: backend)
        XCTAssertEqual(taken, .yours)
        XCTAssertEqual(thread.tried, before + ["\(request):3 steer"], "T3 repeats its no to a command it has refused")
        XCTAssertEqual(thread.held, ["Deny"])
    }

    func testAnAnswerIsNeverSaidToBeTakenWhileTheThreadCantBeRead() async throws {
        let (backend, thread) = try await standIn(arrivingFirst: [(request, "run-2", "Allow")])
        thread.stopsReadingOnceTold = true
        do {
            _ = try await press("Deny", on: backend)
            XCTFail("T3's yes was to the Allow that got there first")
        } catch {
            XCTAssertEqual(error as? T3Error, .connectionLost)
        }
        thread.stopsReadingOnceTold = false
        let taken = try await press("Deny", on: backend)
        XCTAssertEqual(taken, .another("Allow"))
        XCTAssertEqual(thread.held, ["Allow"])
    }

    func testQueueNeverSteersAnAnswer() async throws {
        let (backend, thread) = try await standIn()
        _ = try await backend.answer(request: request, after: RefusedTries(last: 0) { _ in }, in: "t", text: "Allow", behavior: .queue)
        XCTAssertEqual(thread.tried, [request])
    }
}
