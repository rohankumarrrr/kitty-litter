import ShadesCore
@testable import ShadesT3
import TestSupport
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
        private var reports: [String: String]
        private var runs = 4
        private var runStatuses: [String: String] = [:]
        private var extraSpoken: [String: [String]] = [:]
        private var staleAfterSend = false
        private var omitAnswerText = false
        private var markAnswerTextOmitted = false
        private var runUserMessageIDs: [String: (id: String, afterCommands: Int)] = [:]
        private var corruptPart: String?
        private var projectionThreadID: String?
        private var foreignRunThreadID: String?
        private var omitMessagesField = false
        private var postSendStreaming = false
        private var extraMessageJSON: [String] = []
        private var extraTurnItemJSON: [String] = []
        private var projectionLatestRunID: String?
        private var badOrdinalMode: String?
        private var straySpokenRun: (set: Bool, run: String?) = (false, nil)
        private var liveShellID: String?
        private var pushFrame: (@Sendable (String) -> Void)?
        private var listing: (latest: String?, active: String?, status: String)?

        init(
            holding messages: [(String, String, String)],
            saying reports: [String: String],
            refusing refusals: [Refusal],
            arrivingFirst: [(String, String, String)],
            listing: (latest: String?, active: String?, status: String)? = nil
        ) {
            self.reports = reports
            self.messages = messages.map { (id: $0.0, run: $0.1, text: $0.2) }
            self.refusals = refusals
            beforeTaking = arrivingFirst.map { (id: $0.0, run: $0.1, text: $0.2) }
            self.listing = listing
        }

        var tried: [String] { lock.withLock { commands.map { "\($0.id)\($0.intent.map { " \($0)" } ?? "")" } } }
        var held: [String] { lock.withLock { messages.map(\.text) } }
        var runCount: Int { lock.withLock { runs } }

        func says(_ report: String, in run: String) { lock.withLock { reports[run] = report } }
        func holds(runs count: Int) { lock.withLock { runs = count } }
        func setStatus(_ status: String, for run: String) { lock.withLock { runStatuses[run] = status } }
        func speak(_ words: [String], in run: String) { lock.withLock { extraSpoken[run] = words } }
        func setStaleAfterSend(_ isStale: Bool) { lock.withLock { staleAfterSend = isStale } }
        func setOmitAnswerText(_ omit: Bool) { lock.withLock { omitAnswerText = omit } }
        func setMarkAnswerTextOmitted(_ omit: Bool) { lock.withLock { markAnswerTextOmitted = omit } }
        func setUserMessageID(_ messageID: String, for run: String, afterCommands: Int = 0) {
            lock.withLock { runUserMessageIDs[run] = (messageID, afterCommands) }
        }
        func setCorruptPart(_ part: String?) { lock.withLock { corruptPart = part } }
        func setProjectionThreadID(_ id: String?) { lock.withLock { projectionThreadID = id } }
        func setForeignRunThreadID(_ id: String?) { lock.withLock { foreignRunThreadID = id } }
        func setOmitMessagesField(_ omit: Bool) { lock.withLock { omitMessagesField = omit } }
        func setPostSendStreaming(_ streaming: Bool) { lock.withLock { postSendStreaming = streaming } }
        func addRawMessage(_ json: String) { lock.withLock { extraMessageJSON.append(json) } }
        func addRawTurnItem(_ json: String) { lock.withLock { extraTurnItemJSON.append(json) } }
        func setProjectionLatestRunID(_ id: String?) { lock.withLock { projectionLatestRunID = id } }
        func setBadOrdinalMode(_ mode: String?) { lock.withLock { badOrdinalMode = mode } }
        func setStraySpoken(run: String?) { lock.withLock { straySpokenRun = (true, run) } }
        func attachPush(_ push: @escaping @Sendable (String) -> Void) { lock.withLock { pushFrame = push } }
        func recordLiveShellID(_ id: String) { lock.withLock { liveShellID = id } }
        var currentLiveShellID: String? { lock.withLock { liveShellID } }
        var currentListing: (latest: String?, active: String?, status: String) {
            lock.withLock { listing ?? (latest: "run-\(runs)", active: nil, status: "completed") }
        }
        func pushShellUpdate(latest: String?, active: String?, status: String = "completed") {
            let (id, push) = lock.withLock {
                listing = (latest: latest, active: active, status: status)
                return (liveShellID, pushFrame)
            }
            guard let id, let push else { return }
            let latestJSON = latest.map { #""\#($0)""# } ?? "null"
            let activeJSON = active.map { #""\#($0)""# } ?? "null"
            let listed = #"{"id":"t","projectId":"p","title":"Work","status":"\#(status)","updatedAt":"2026-01-01T00:00:01.000Z","modelSelection":{"instanceId":"claudeAgent","model":"claude-opus-5-6"},"lineage":{},"latestRunId":\#(latestJSON),"activeRunId":\#(activeJSON)}"#
            push(#"{"_tag":"Chunk","requestId":"\#(id)","values":[{"kind":"thread.updated","location":"active","thread":\#(listed)}]}"#)
        }
        func pushShellExit() {
            let (id, push) = lock.withLock { (liveShellID, pushFrame) }
            guard let id, let push else { return }
            push(#"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Failure","cause":[{"_tag":"Fail","error":{"message":"Stream reset"}}]}}"#)
        }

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
                var runs = (1...self.runs).map { number in
                    let id = "run-\(number)"
                    let status = (postSendStreaming && !commands.isEmpty && id == "run-2") ? "running" : (runStatuses[id] ?? "completed")
                    let override = runUserMessageIDs[id].flatMap { commands.count >= $0.afterCommands ? $0.id : nil }
                    let userMessage = override
                        ?? (omitAnswerText && !commands.isEmpty ? messages.first { $0.run == id }?.id : nil)
                        ?? "m-\(number)"
                    let ordinalPart: String
                    if number == 2 && badOrdinalMode == "missing" {
                        ordinalPart = ""
                    } else if number == 2 && badOrdinalMode == "zero" {
                        ordinalPart = #","ordinal":0"#
                    } else if number == 2 && badOrdinalMode == "duplicate" {
                        ordinalPart = #","ordinal":1"#
                    } else if number == 2 && badOrdinalMode == "gap" {
                        ordinalPart = #","ordinal":3"#
                    } else {
                        ordinalPart = #","ordinal":\#(number)"#
                    }
                    let runThreadPart = (number == 1 ? foreignRunThreadID : nil).map { #","threadId":"\#($0)""# } ?? ""
                    return #"{"id":"\#(id)","userMessageId":"\#(userMessage)","status":"\#(status)"\#(ordinalPart)\#(runThreadPart)}"#
                }
                let shownMessages = (staleAfterSend || omitAnswerText) && !commands.isEmpty ? [] : messages
                var said = shownMessages.map { message in
                    if markAnswerTextOmitted {
                        return #"{"id":"\#(message.id)","runId":"\#(message.run)","text":"","textOmitted":true}"#
                    }
                    return #"{"id":"\#(message.id)","runId":"\#(message.run)","text":"\#(message.text)"}"#
                }
                var spoken = reports.sorted { $0.key < $1.key }.map { run, report in
                    #"{"id":"said-\#(run)","type":"assistant_message","status":"completed","runId":"\#(run)","text":\#(Self.quoted(report)),"startedAt":"2026-11-05T04:00:00.000Z"}"#
                }
                for (run, lines) in extraSpoken.sorted(by: { $0.key < $1.key }) {
                    for (index, line) in lines.enumerated() {
                        spoken.append(#"{"id":"extra-\#(run)-\#(index)","type":"assistant_message","status":"completed","runId":"\#(run)","text":\#(Self.quoted(line)),"startedAt":"2026-11-05T04:00:0\#(index + 1).000Z"}"#)
                    }
                }
                if straySpokenRun.set {
                    let runPart = straySpokenRun.run.map { #","runId":"\#($0)""# } ?? ""
                    spoken.append(#"{"id":"stray-spoken","type":"assistant_message","status":"completed"\#(runPart),"text":"Never mind.","startedAt":"2026-11-05T04:00:09.000Z"}"#)
                }
                if corruptPart == "runs" { runs.append("{}") }
                if corruptPart == "turnItems" { spoken.append("{}") }
                if corruptPart == "messages" { said.append("{}") }
                if postSendStreaming && !commands.isEmpty {
                    said.append(#"{"id":"m-live","runId":"run-2","role":"assistant","text":"On","streaming":true}"#)
                    spoken.append(#"{"id":"a-live","type":"assistant_message","status":"running","runId":"run-2","messageId":"m-live","text":"On it...","streaming":true,"startedAt":"2026-11-05T04:01:00.000Z"}"#)
                }
                said.append(contentsOf: extraMessageJSON)
                spoken.append(contentsOf: extraTurnItemJSON)
                let threadIDPart = projectionThreadID.map { #""id":"\#($0)","# } ?? ""
                let threadLatest = projectionLatestRunID.map { #","latestRunId":"\#($0)""# } ?? ""
                let messagesPart = omitMessagesField ? "" : #","messages":[\#(said.joined(separator: ","))]"#
                return #"{"thread":{\#(threadIDPart)"title":"Work"\#(threadLatest)},"runs":[\#(runs.joined(separator: ","))],"turnItems":[\#(spoken.joined(separator: ","))]\#(messagesPart)}"#
            }
        }

        private static func quoted(_ text: String) -> String {
            String(decoding: (try? JSONEncoder().encode(text)) ?? Data(), as: UTF8.self)
        }
    }

    private static let session = #"{"authenticated":true,"permissions":["orchestration:read","orchestration:operate","filesystem:read","access:write"],"expiresAt":"2099-01-01T00:00:00.000Z"}"#
    private let request = "shades-answer:run-1:0123"

    private func standIn(
        holding messages: [(String, String, String)] = [],
        saying reports: [String: String] = [:],
        refusing refusals: [Refusal] = [],
        arrivingFirst: [(String, String, String)] = [],
        listing: (latest: String?, active: String?)? = nil,
        shellStatus: String = "completed",
        hasPendingRequest: Bool = false,
        shellLoaded: Bool = true,
        omitsThread: Bool = false,
        omitsLiveThread: Bool = false,
        holdNextShellSnapshot: (@Sendable () -> Bool)? = nil
    ) async throws -> (T3Backend, Thread) {
        let initialListing = listing.map { (latest: $0.latest, active: $0.active, status: shellStatus) }
        let thread = Thread(holding: messages, saying: reports, refusing: refusals, arrivingFirst: arrivingFirst, listing: initialListing)
        let local = try await LocalT3 { asked in
            switch asked.path {
            case "/.well-known/t3/environment": return (200, [:], #"{"environmentId":"e","serverVersion":"1","orchestrationProtocolVersion":2}"#)
            case "/api/auth/session": return (200, [:], Self.session)
            case "/ws": return (200, [:], "")
            default: return (204, [:], "")
            }
        }
        thread.attachPush { local.push($0) }
        local.reply = { frame in
            if frame.contains("Ping") { return #"{"_tag":"Pong"}"# }
            guard let asked = try? JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [String: Any], let id = asked["id"] else { return nil }
            switch asked["tag"] as? String {
            case "orchestration.subscribeShell":
                guard shellLoaded else { return nil }
                let isEverything = (asked["payload"] as? [String: Any])?["omitOlderSettled"] as? Bool == false
                if !isEverything {
                    thread.recordLiveShellID("\(id)")
                    if holdNextShellSnapshot?() == true { return nil }
                }
                if omitsThread || (omitsLiveThread && !isEverything) {
                    return #"{"_tag":"Chunk","requestId":"\#(id)","values":[{"kind":"snapshot","snapshot":{"projects":[{"id":"p","title":"P","workspaceRoot":"/p"}],"threads":[]}}]}"#
                }
                let listedRun = thread.currentListing
                let latest = listedRun.latest.map { #""\#($0)""# } ?? "null"
                let active = listedRun.active.map { #""\#($0)""# } ?? "null"
                let pending = hasPendingRequest ? #","pendingRuntimeRequest":{"id":"req-1","kind":"command","blocking":true}"# : ""
                let listed = #"{"id":"t","projectId":"p","title":"Work","status":"\#(listedRun.status)","updatedAt":"2026-01-01T00:00:00.000Z","modelSelection":{"instanceId":"claudeAgent","model":"claude-opus-5-6"},"lineage":{},"latestRunId":\#(latest),"activeRunId":\#(active)\#(pending)}"#
                return #"{"_tag":"Chunk","requestId":"\#(id)","values":[{"kind":"snapshot","snapshot":{"projects":[{"id":"p","title":"P","workspaceRoot":"/p"}],"threads":[\#(listed)]}}]}"#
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
        try await send(carriedOut(text, for: request ?? self.request), on: backend)
    }

    @MainActor
    private func press(_ text: String, on card: InboxEntry, _ backend: T3Backend, whileShown isShown: @escaping @Sendable () async -> Bool = { true }) async throws -> AnswerTaken {
        try await send(XCTUnwrap(CardAnswer(text, pressed: card.shown, on: card)), on: backend, whileShown: isShown)
    }

    @MainActor
    private func send(_ answer: CardAnswer, on backend: T3Backend, whileShown isShown: @escaping @Sendable () async -> Bool = { true }) async throws -> AnswerTaken {
        let tries = RefusedTries(last: refused) { [weak self] number in await self?.note(number) }
        return try await backend.answer(answer, after: tries, behavior: .steer, whileShown: isShown)
    }

    private func carriedOut(_ text: String, for request: String) -> CardAnswer {
        CardAnswer(carriedOut: UnsentAnswer(id: request, threadID: "t", text: text, at: Date(timeIntervalSince1970: 0), isOnServer: false))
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
        _ = try await backend.answer(carriedOut("Allow", for: request), after: RefusedTries(last: 0) { _ in }, behavior: .queue) { true }
        XCTAssertEqual(thread.tried, [request])
    }

    private let day = Date(timeIntervalSince1970: 1_800_000_000)

    private func asks(_ words: String, why: String? = nil) -> String {
        var asked = ["ask": words]
        asked["why"] = why
        let json = String(decoding: (try? JSONEncoder().encode(asked)) ?? Data(), as: UTF8.self)
        return "Ready.\n\n```shades-request\n\(json)\n```"
    }

    private func card(_ words: String, why: String? = nil, in run: String?) -> InboxEntry {
        InboxEntry(
            id: "card", kind: .decision, text: "Asks", threadID: "t", threadTitle: "Work", at: day,
            ask: AskRequest(ask: words, why: why, readFromWords: false), askedIn: run
        )
    }

    func testAnAnswerGoesOnlyWhileTheThreadStillAsksWhatItsCardShowed() async throws {
        let shown = card("Send the note", why: "It's ready.", in: "run-1")
        let mine = try XCTUnwrap(shown.request)

        let (same, asking) = try await standIn(saying: ["run-1": asks("Send the note", why: "It's ready."), "run-2": "Still here."])
        let taken = try await press("Allow", on: shown, same)
        XCTAssertEqual(taken, .yours)
        XCTAssertEqual(asking.tried, ["\(mine) steer"])

        let laterRuns = [
            ("the reason is another", asks("Send the note", why: "Someone wants it.")),
            ("it asked again in the same words", asks("Send the note", why: "It's ready.")),
            ("it took it back", "Never mind.\n\n```shades-request\n{\"withdraw\":\"Send the note\"}\n```"),
        ]
        for (what, later) in laterRuns {
            let (backend, thread) = try await standIn(saying: ["run-1": asks("Send the note", why: "It's ready."), "run-3": later])
            let changed = try await press("Allow", on: shown, backend)
            XCTAssertEqual(changed, .changed, what)
            XCTAssertEqual(thread.tried, [], what)
        }

        let (elsewhere, unasked) = try await standIn(saying: ["run-1": asks("Send the letter")])
        let gone = try await press("Allow", on: shown, elsewhere)
        XCTAssertEqual(gone, .changed)
        XCTAssertEqual(unasked.tried, [])
    }

    func testAChoiceAndAnIdeaAreAnsweredOnlyAsTheirCardsShowedThem() async throws {
        let options = [ChoiceRequest.Option(label: "Today", does: "Ships it now."), ChoiceRequest.Option(label: "Tomorrow", does: "Waits a day.")]
        let pick = InboxEntry(id: "pick", kind: .decision, text: "Pick", threadID: "t", threadTitle: "Work", at: day, choice: ChoiceRequest(choose: "When?", options: options, why: "It's ready."), askedIn: "run-1")
        let idea = IdeaEntry(id: "idea", idea: IdeaRequest(idea: "Sort by date", why: "Faster", size: "small"), threadID: "t", threadTitle: "Work", at: day, askedIn: "run-1")
        func pickReport(tomorrow does: String) -> String {
            #"""
            ```shades-request
            {"choose":"When?","why":"It's ready.","options":[{"label":"Today","does":"Ships it now."},{"label":"Tomorrow","does":"\#(does)"}]}
            ```
            """#
        }
        func ideaReport(size: String) -> String { "```shades-request\n{\"idea\":\"Sort by date\",\"why\":\"Faster\",\"size\":\"\(size)\"}\n```" }

        for (report, expected) in [(pickReport(tomorrow: "Waits a day."), AnswerTaken.yours), (pickReport(tomorrow: "Ships it tomorrow night."), .changed)] {
            let (backend, thread) = try await standIn(saying: ["run-1": report])
            let taken = try await press("Tomorrow", on: pick, backend)
            XCTAssertEqual(taken, expected)
            XCTAssertEqual(thread.held, expected == .yours ? ["Tomorrow"] : [])
        }
        for (report, expected) in [(ideaReport(size: "small"), AnswerTaken.yours), (ideaReport(size: "large"), .changed)] {
            let (backend, thread) = try await standIn(saying: ["run-1": report])
            let taken = try await send(XCTUnwrap(CardAnswer("Do it", pressed: idea.shown, on: idea)), on: backend)
            XCTAssertEqual(taken, expected)
            XCTAssertEqual(thread.held, expected == .yours ? ["Do it"] : [])
        }
        XCTAssertNil(CardAnswer("Today", pressed: ShownCard(id: "pick", proof: "another"), on: pick), "nothing answers a card without what it showed")
        XCTAssertNil(CardAnswer("Do it", pressed: ShownCard(id: "idea", proof: "another"), on: idea))
    }

    func testAnIdeaFromAThreadWhoseModelThoughtAloudIsStillAnswered() async throws {
        let idea = IdeaEntry(id: "idea", idea: IdeaRequest(idea: "Sort by date", why: "Faster", size: "small"), threadID: "t", threadTitle: "Work", at: day, askedIn: "run-1")
        let (backend, thread) = try await standIn(saying: ["run-1": "```shades-request\n{\"idea\":\"Sort by date\",\"why\":\"Faster\",\"size\":\"small\"}\n```"])
        thread.addRawTurnItem(#"{"id":"item-thinking-1","type":"assistant_message","status":"completed","runId":"run-1","messageId":"msg-thinking-1","text":"Weighing what to suggest next.","startedAt":"2026-11-05T03:59:00.000Z"}"#)
        thread.addRawMessage(#"{"id":"msg-thinking-1","runId":"run-1","role":"assistant","text":"Weighing what to suggest next."}"#)

        let taken = try await send(XCTUnwrap(CardAnswer("Do it", pressed: idea.shown, on: idea)), on: backend)

        XCTAssertEqual(taken, .yours)
        XCTAssertEqual(thread.held, ["Do it"])
    }

    func testACardThatChangesBetweenTwoTriesGetsNoSecondTry() async throws {
        let shown = card("Send the note", in: "run-1")
        let mine = try XCTUnwrap(shown.request)
        let looks = Looks()
        let (backend, thread) = try await standIn(saying: ["run-1": asks("Send the note")], refusing: [.keptForGood])
        let taken = try await press("Allow", on: shown, backend) { looks.next() == 1 }
        XCTAssertEqual(taken, .changed)
        XCTAssertEqual(thread.tried, ["\(mine) steer"])
        XCTAssertEqual(thread.held, [])

        let (closed, untold) = try await standIn(saying: ["run-1": asks("Send the note")])
        let gone = try await press("Allow", on: shown, closed) { false }
        XCTAssertEqual(gone, .changed)
        XCTAssertEqual(untold.tried, [])
    }

    func testAnAnswerWaitsForAReadWithEveryRunTheListOfThreadsNames() async throws {
        let shown = card("Send the note", in: "run-1")
        let mine = try XCTUnwrap(shown.request)
        let listings: [(latest: String, active: String?)] = [("run-5", nil), ("run-4", "run-5")]
        for listing in listings {
            let (backend, thread) = try await standIn(saying: ["run-1": asks("Send the note")], listing: listing)
            let listed = await backend.allThreads()
            XCTAssertEqual(listed?.map(\.id), ["t"])

            let early = try await press("Allow", on: shown, backend)
            XCTAssertEqual(early, .cantTell, "the read is older than the list: \(listing)")
            do {
                _ = try await press("Deny", on: backend)
                XCTFail("an answer you've carried out is kept and tried again")
            } catch {
                XCTAssertEqual(error as? T3Error, .notRunning)
            }
            XCTAssertEqual(thread.tried, [])

            thread.holds(runs: 5)
            if listing.active != nil {
                let contradicting = try await press("Allow", on: shown, backend)
                XCTAssertEqual(contradicting, .cantTell, "activeRunId in shell contradicts completed run in projection")
                XCTAssertEqual(thread.tried, [])
                thread.pushShellUpdate(latest: "run-5", active: nil)
                let synced = await until {
                    await backend.allThreads()?.first(where: { $0.id == "t" })?.lastRunID == "run-5"
                }
                XCTAssertTrue(synced)
            }
            let taken = try await press("Allow", on: shown, backend)
            XCTAssertEqual(taken, .yours)
            XCTAssertEqual(thread.tried, ["\(mine) steer"])
        }
    }

    func testAnAnswerAlreadyThereStandsHoweverOldTheReadIs() async throws {
        let shown = card("Send the note", in: "run-1")
        let mine = try XCTUnwrap(shown.request)
        let (backend, thread) = try await standIn(holding: [(mine, "run-2", "Allow")], saying: ["run-1": asks("Send the note")], listing: (latest: "run-5", active: nil))
        _ = await backend.allThreads()
        let taken = try await press("Deny", on: shown, backend)
        XCTAssertEqual(taken, .another("Allow"))
        XCTAssertEqual(thread.tried, [])
    }

    private final class Looks: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0

        func next() -> Int {
            lock.withLock {
                count += 1
                return count
            }
        }
    }

    func testACardThatDoesntKnowItsRunIsAnsweredOnlyWhenTheThreadShowsWhichAskingItIs() async throws {
        let unknown = card("Send the note", in: nil)
        let mark = try XCTUnwrap(AnswerID.parts(of: try XCTUnwrap(card("Send the note", in: "run-1").request))).mark
        let earlier = ("shades-answer:run-1:\(mark)", "run-2", "Deny")

        let (asking, told) = try await standIn(holding: [earlier], saying: ["run-1": asks("Send the note"), "run-3": asks("Send the note")])
        let answered = try await press("Allow", on: unknown, asking)
        XCTAssertEqual(answered, .yours, "it asked again after your earlier answer")
        XCTAssertEqual(told.held, ["Deny", "Allow"])

        let (settled, holding) = try await standIn(holding: [("shades-answer:run-3:\(mark)", "run-4", "Deny")], saying: ["run-3": asks("Send the note")])
        let late = try await press("Allow", on: unknown, settled)
        XCTAssertEqual(late, .another("Deny"))
        XCTAssertEqual(holding.tried, [])

        for held in [[], [earlier]] {
            let (unclear, untold) = try await standIn(holding: held, saying: ["run-1": "Ready."])
            let taken = try await press("Allow", on: unknown, unclear)
            XCTAssertEqual(taken, .cantTell, "nothing is sent, and nothing is called answered")
            XCTAssertEqual(untold.tried, [])
        }
    }

    private let change = ChangeRequest(file: "/made/up/.claude/settings.json", replace: "a", with: "b", why: "to build")

    private func changeCard(_ id: String, _ thread: String, _ run: String) -> InboxEntry {
        InboxEntry(id: id, kind: .decision, text: "Change a file", threadID: thread, threadTitle: thread, at: day, change: change, askedIn: run)
    }

    @MainActor
    func testEveryThreadSharingACardHearsYourAnswerToItsOwnLatestAsking() async throws {
        var alone = Inbox(since: .distantPast)
        alone.ask(changeCard("change-t", "t", "run-3"), startedBy: .you, held: false)
        var shared = Inbox(since: .distantPast)
        shared.ask(changeCard("change-a", "a", "run-9"), startedBy: .you, held: false)
        shared.ask(changeCard("change-t", "t", "run-3"), startedBy: .you, held: false)
        XCTAssertEqual(shared.entries.map(\.id), ["change-a"])
        shared = try JSONDecoder().decode(Inbox.self, from: JSONEncoder().encode(shared))
        var moved = shared
        moved.withdraw(change.file, file: change.file, by: "a", at: day)
        XCTAssertEqual(moved.entries.map(\.threadID), ["t"])

        let old = (try XCTUnwrap(changeCard("change-old", "t", "run-1").request), "run-2", "Deny")
        for (what, inbox) in [("its own card", alone), ("another thread's card", shared), ("a card the other thread took back", moved)] {
            let request = try XCTUnwrap(inbox.entries[0].requests.first { $0.thread == "t" }?.id, what)
            let (backend, thread) = try await standIn(holding: [old])
            let taken = try await press("Allow", on: backend, for: request)
            XCTAssertEqual(taken, .yours, what)
            XCTAssertEqual(thread.held, ["Deny", "Allow"], what)
        }
    }

    func testAnAnswerYouveCarriedOutIsNeverTakenForAnOlderOneWhenItsAskingCantBeTold() async throws {
        let request = try XCTUnwrap(changeCard("change-t", "t", "run-3").request)
        let mark = try XCTUnwrap(AnswerID.parts(of: request)).mark
        let (backend, thread) = try await standIn(holding: [("shades-answer:run-1:\(mark)", "run-2", "Deny")])
        let taken = try await press("Allow", on: backend, for: "shades-answer:card-change-t:\(mark)")
        XCTAssertEqual(taken, .cantTell)
        XCTAssertEqual(thread.tried, [])

        let (first, told) = try await standIn()
        let sent = try await press("Allow", on: first, for: "shades-answer:card-change-t:\(mark)")
        XCTAssertEqual(sent, .yours, "the thread has never heard an answer to it")
        XCTAssertEqual(told.held, ["Allow"])
    }

    func testAStalePostSendReadNeverClaimsYourAnswerWasTaken() async throws {
        let (backend, thread) = try await standIn(arrivingFirst: [(request, "run-2", "Allow")])
        thread.setStaleAfterSend(true)
        do {
            _ = try await press("Deny", on: backend)
            XCTFail("a stale read without the answer must never settle as yours")
        } catch {
            XCTAssertEqual(error as? T3Error, .connectionLost)
        }
        thread.setStaleAfterSend(false)
        let taken = try await press("Deny", on: backend)
        XCTAssertEqual(taken, .another("Allow"))
    }

    func testStaleReadsAreBlockedViaHubEvenWithoutCallingAllThreads() async throws {
        let shown = card("Send the note", in: "run-1")
        let (backend, thread) = try await standIn(saying: ["run-1": asks("Send the note")], listing: (latest: "run-5", active: nil))
        let loaded = try await backend.projects()
        XCTAssertEqual(loaded.map(\.id), ["p"])

        let early = try await press("Allow", on: shown, backend)
        XCTAssertEqual(early, .cantTell)
        XCTAssertEqual(thread.tried, [])

        thread.holds(runs: 5)
        let taken = try await press("Allow", on: shown, backend)
        XCTAssertEqual(taken, .yours)
    }

    func testAReadWithDroppedLossyItemsOrActiveOrWithdrawingStoppedRunsNeverSends() async throws {
        let shown = card("Send the note", in: "run-1")
        for part in ["runs", "turnItems", "messages"] {
            let (backend, thread) = try await standIn(saying: ["run-1": asks("Send the note")])
            thread.setCorruptPart(part)
            let taken = try await press("Allow", on: shown, backend)
            XCTAssertEqual(taken, .cantTell, part)
            XCTAssertEqual(thread.tried, [], part)
        }

        for status in ["preparing", "queued", "starting", "running", "waiting"] {
            let (backend, thread) = try await standIn(saying: ["run-1": asks("Send the note")])
            thread.setStatus(status, for: "run-2")
            let taken = try await press("Allow", on: shown, backend)
            XCTAssertEqual(taken, .changed, status)
            XCTAssertEqual(thread.tried, [], status)
        }

        for status in ["interrupted", "failed", "cancelled"] {
            let (backend, thread) = try await standIn(saying: ["run-1": asks("Send the note")])
            thread.setStatus(status, for: "run-2")
            thread.speak(["```shades-request\n{\"withdraw\":\"Send the note\"}\n```", "Stopping."], in: "run-2")
            let taken = try await press("Allow", on: shown, backend)
            XCTAssertEqual(taken, .changed, status)
            XCTAssertEqual(thread.tried, [], status)
        }
    }

    func testAnAnswerReadWithUserMessageIDButNoTextNeverClaimsAnotherOrDispatches() async throws {
        let shown = card("Send the note", in: "run-1")
        let mine = try XCTUnwrap(shown.request)
        let (preBackend, preThread) = try await standIn(saying: ["run-1": asks("Send the note")])
        preThread.setUserMessageID(mine, for: "run-2")
        let pre = try await press("Deny", on: shown, preBackend)
        XCTAssertEqual(pre, .cantTell)
        XCTAssertEqual(preThread.tried, [])

        let (postBackend, postThread) = try await standIn(arrivingFirst: [(request, "run-2", "Allow")])
        postThread.setOmitAnswerText(true)
        do {
            _ = try await press("Deny", on: postBackend)
            XCTFail("a post-send read lacking the answer text must never claim another")
        } catch {
            XCTAssertEqual(error as? T3Error, .connectionLost)
        }
        postThread.setOmitAnswerText(false)
        let recovered = try await press("Deny", on: postBackend)
        XCTAssertEqual(recovered, .another("Allow"))

        let (omittedPreBackend, omittedPreThread) = try await standIn(holding: [(mine, "run-2", "Allow")], saying: ["run-1": asks("Send the note")])
        omittedPreThread.setMarkAnswerTextOmitted(true)
        let omittedPre = try await press("Deny", on: shown, omittedPreBackend)
        XCTAssertEqual(omittedPre, .cantTell)
        XCTAssertEqual(omittedPreThread.tried, [])

        let (refusedPartialBackend, refusedPartialThread) = try await standIn(refusing: [.anyTry, .anyTry, .anyTry])
        refusedPartialThread.setUserMessageID(request, for: "run-2", afterCommands: 3)
        do {
            _ = try await press("Deny", on: refusedPartialBackend)
            XCTFail("an incomplete post-send read with answered(nil) must throw connectionLost before refusal")
        } catch {
            XCTAssertEqual(error as? T3Error, .connectionLost)
        }
    }

    func testAnAnswerFailsClosedWhenTheShellHasNotLoadedOrOmitsTheThread() async throws {
        let shown = card("Send the note", in: "run-1")
        for (shellLoaded, omitsThread) in [(false, false), (true, true)] {
            for projectionLatest in [nil, "run-4"] as [String?] {
                let (backend, thread) = try await standIn(saying: ["run-1": asks("Send the note")], shellLoaded: shellLoaded, omitsThread: omitsThread)
                thread.setProjectionLatestRunID(projectionLatest)
                let taken = try await press("Allow", on: shown, backend)
                XCTAssertEqual(taken, .cantTell)
                do {
                    _ = try await press("Deny", on: backend)
                    XCTFail("carried-out answers should throw so they retry")
                } catch {
                    XCTAssertEqual(error as? T3Error, .notRunning)
                }
                XCTAssertEqual(thread.tried, [])
            }
        }

        let (catalogOnly, thread) = try await standIn(saying: ["run-1": asks("Send the note")], omitsLiveThread: true)
        thread.setProjectionLatestRunID("run-4")
        let all = await catalogOnly.allThreads()
        XCTAssertEqual(all?.map(\.id), ["t"])
        let omitted = try await press("Allow", on: shown, catalogOnly)
        XCTAssertEqual(omitted, .cantTell)
        XCTAssertEqual(thread.tried, [])
    }

    func testACarriedOutAnswerRetriesWhenTheReadHasDroppedItems() async throws {
        let (backend, thread) = try await standIn(saying: ["run-1": asks("Send the note")])
        thread.setCorruptPart("messages")
        do {
            _ = try await press("Allow", on: backend)
            XCTFail("a carried-out answer must throw so it retries instead of being dropped")
        } catch {
            XCTAssertEqual(error as? T3Error, .notRunning)
        }
        XCTAssertEqual(thread.tried, [])

        let (answeredBackend, answeredThread) = try await standIn(holding: [(request, "run-2", "Allow")])
        answeredThread.setCorruptPart("turnItems")
        do {
            _ = try await press("Deny", on: answeredBackend)
            XCTFail("a carried-out answer must retry when the read has corrupt turnItems")
        } catch {
            XCTAssertEqual(error as? T3Error, .notRunning)
        }
        XCTAssertEqual(answeredThread.tried, [])

        let (missingTextBackend, missingTextThread) = try await standIn()
        missingTextThread.setUserMessageID(request, for: "run-2")
        do {
            _ = try await press("Allow", on: missingTextBackend)
            XCTFail("a carried-out answer with answered(nil) must throw so it retries")
        } catch {
            XCTAssertEqual(error as? T3Error, .notRunning)
        }
        XCTAssertEqual(missingTextThread.tried, [])

        let (unknownRunBackend, unknownRunThread) = try await standIn(holding: [("shades-answer:run-1:0123", "run-99", "Allow")])
        do {
            _ = try await press("Deny", on: unknownRunBackend, for: "shades-answer:run-3:0123")
            XCTFail("a carried-out answer with non-legacy cantTell must throw so it retries")
        } catch {
            XCTAssertEqual(error as? T3Error, .notRunning)
        }
        XCTAssertEqual(unknownRunThread.tried, [])
    }

    func testMissingListedLatestRunAndShellExitFailClosed() async throws {
        let shown = card("Send the note", in: "run-1")
        let (noLatest, noLatestThread) = try await standIn(saying: ["run-1": asks("Send the note")], listing: (latest: nil, active: nil))
        let blocked = try await press("Allow", on: shown, noLatest)
        XCTAssertEqual(blocked, .cantTell)
        XCTAssertEqual(noLatestThread.tried, [])

        let looks = Looks()
        let (exiting, exitThread) = try await standIn(
            saying: ["run-1": asks("Send the note")],
            holdNextShellSnapshot: { looks.next() > 1 }
        )
        let loaded = try await exiting.projects()
        XCTAssertEqual(loaded.map(\.id), ["p"])
        let shellID = try XCTUnwrap(exitThread.currentLiveShellID)
        XCTAssertFalse(shellID.isEmpty)
        exitThread.pushShellExit()
        let reopened = await until { exitThread.currentLiveShellID != shellID }
        XCTAssertTrue(reopened)
        let stale = try await press("Allow", on: shown, exiting)
        XCTAssertEqual(stale, .cantTell)
        XCTAssertEqual(exitThread.tried, [])
    }

    func testIncompleteRunOrdinalsAndStraySpokenItemsFailClosed() async throws {
        let shown = card("Send the note", in: "run-1")
        for mode in ["missing", "zero", "duplicate", "gap"] {
            let (backend, thread) = try await standIn(saying: ["run-1": asks("Send the note")])
            if mode == "gap" { thread.holds(runs: 2) }
            thread.setBadOrdinalMode(mode)
            let taken = try await press("Allow", on: shown, backend)
            XCTAssertEqual(taken, .cantTell, mode)
            do {
                _ = try await press("Deny", on: backend)
                XCTFail("carried-out answer must retry on \(mode) ordinal")
            } catch {
                XCTAssertEqual(error as? T3Error, .notRunning, mode)
            }
            XCTAssertEqual(thread.tried, [], mode)
        }

        for stray in [nil, "run-99"] as [String?] {
            let (backend, thread) = try await standIn(saying: ["run-1": asks("Send the note")])
            thread.setStraySpoken(run: stray)
            let taken = try await press("Allow", on: shown, backend)
            XCTAssertEqual(taken, .cantTell, String(describing: stray))
            do {
                _ = try await press("Deny", on: backend)
                XCTFail("carried-out answer must retry on stray spoken \(String(describing: stray))")
            } catch {
                XCTAssertEqual(error as? T3Error, .notRunning)
            }
            XCTAssertEqual(thread.tried, [])
        }
    }

    func testWorkingShellStatusWithNilActiveRunFailsClosed() async throws {
        let shown = card("Send the note", in: "run-1")
        for status in ["preparing", "queued", "starting", "running", "waiting", "something_new_working", ""] {
            let (backend, thread) = try await standIn(
                saying: ["run-1": asks("Send the note")],
                listing: (latest: "run-1", active: nil),
                shellStatus: status
            )
            thread.holds(runs: 1)
            let taken = try await press("Allow", on: shown, backend)
            XCTAssertEqual(taken, .cantTell, status)
            do {
                _ = try await press("Deny", on: backend)
                XCTFail("carried-out answer must retry when shell status is \(status)")
            } catch {
                XCTAssertEqual(error as? T3Error, .notRunning, status)
            }
            XCTAssertEqual(thread.tried, [], status)
        }
    }

    func testLegacyCardWithDroppedTurnItemNeverMatchesOlderAskingAnswer() async throws {
        let unknown = card("Send the note", in: nil)
        let mark = try XCTUnwrap(AnswerID.parts(of: try XCTUnwrap(card("Send the note", in: "run-1").request))).mark
        let (backend, thread) = try await standIn(
            holding: [("shades-answer:run-1:\(mark)", "run-2", "Deny")],
            saying: ["run-1": asks("Send the note")]
        )
        thread.setCorruptPart("turnItems")
        let taken = try await press("Allow", on: unknown, backend)
        XCTAssertEqual(taken, .cantTell)
        XCTAssertEqual(thread.tried, [])
    }

    func testPendingRuntimeRequestOnIdleShellFailsClosed() async throws {
        let shown = card("Send the note", in: "run-1")
        let (backend, thread) = try await standIn(
            saying: ["run-1": asks("Send the note")],
            listing: (latest: "run-1", active: nil),
            shellStatus: "completed",
            hasPendingRequest: true
        )
        thread.holds(runs: 1)
        let taken = try await press("Allow", on: shown, backend)
        XCTAssertEqual(taken, .cantTell)
        do {
            _ = try await press("Deny", on: backend)
            XCTFail("carried-out answer must retry when shell has pendingRuntimeRequest")
        } catch {
            XCTAssertEqual(error as? T3Error, .notRunning)
        }
        XCTAssertEqual(thread.tried, [])
    }

    func testSpoofedStreamingConflictingOrWrongThreadAnswersNeverSettleOnMac() async throws {
        let shown = card("Send the note", in: "run-1")
        let mine = try XCTUnwrap(shown.request)

        let spoiltCases: [(String, (Thread) -> Void)] = [
            ("assistant role message", { thread in
                thread.addRawMessage(#"{"id":"\#(mine)","runId":"run-2","role":"assistant","text":"Allow"}"#)
            }),
            ("system role message", { thread in
                thread.addRawMessage(#"{"id":"\#(mine)","runId":"run-2","role":"system","text":"Allow"}"#)
            }),
            ("streaming user message paired with turnItem", { thread in
                thread.addRawMessage(#"{"id":"\#(mine)","runId":"run-2","role":"user","text":"Allow","streaming":true}"#)
                thread.addRawTurnItem(#"{"id":"u-stream","type":"user_message","status":"completed","runId":"run-2","messageId":"\#(mine)","text":"Allow"}"#)
            }),
            ("conflicting answer texts", { thread in
                thread.addRawMessage(#"{"id":"\#(mine)","runId":"run-2","role":"user","text":"Allow"}"#)
                thread.addRawTurnItem(#"{"id":"u-conflict","type":"user_message","status":"completed","runId":"run-2","messageId":"\#(mine)","text":"Deny"}"#)
            }),
            ("subagent user_message with parentItemId", { thread in
                thread.addRawTurnItem(#"{"id":"u-sub","type":"user_message","status":"completed","runId":"run-2","parentItemId":"tool-1","messageId":"\#(mine)","text":"Allow"}"#)
            }),
            ("assistant_message sharing answer messageId", { thread in
                thread.addRawTurnItem(#"{"id":"a-collision","type":"assistant_message","status":"completed","runId":"run-2","messageId":"\#(mine)","text":"Allow","startedAt":"2026-11-05T04:01:00.000Z"}"#)
            }),
            ("user message tainted by colliding assistant_message", { thread in
                thread.addRawMessage(#"{"id":"\#(mine)","runId":"run-2","role":"user","text":"Allow"}"#)
                thread.addRawTurnItem(#"{"id":"a-collision-2","type":"assistant_message","status":"completed","runId":"run-2","messageId":"\#(mine)","text":"Allow","startedAt":"2026-11-05T04:01:00.000Z"}"#)
            }),
            ("wrong thread id even with exact message", { thread in
                thread.setProjectionThreadID("other-thread")
                thread.addRawMessage(#"{"id":"\#(mine)","runId":"run-2","role":"user","text":"Allow"}"#)
            }),
        ]

        for (label, spoil) in spoiltCases {
            let (backend, thread) = try await standIn(saying: ["run-1": asks("Send the note")])
            spoil(thread)
            let taken = try await press("Deny", on: shown, backend)
            XCTAssertEqual(taken, .cantTell, label)
            do {
                _ = try await press("Deny", on: backend, for: mine)
                XCTFail("carried-out answer must retry on \(label)")
            } catch {
                XCTAssertEqual(error as? T3Error, .notRunning, label)
            }
            XCTAssertEqual(thread.tried, [], label)
        }
    }

    func testIncompleteProjectionWithoutMessagesStreamingOrMissingSpokenItemFailsClosed() async throws {
        let shown = card("Send the note", in: "run-1")
        let mine = try XCTUnwrap(shown.request)
        let incompleteCases: [(String, (Thread) -> Void)] = [
            ("missing messages array", { thread in
                thread.setOmitMessagesField(true)
            }),
            ("streaming user message", { thread in
                thread.addRawMessage(#"{"id":"m-user-stream","runId":"run-2","role":"user","text":"Wait","streaming":true}"#)
            }),
            ("streaming user_message turnItem", { thread in
                thread.addRawTurnItem(#"{"id":"u-live","type":"user_message","status":"running","runId":"run-2","messageId":"m-u-live","text":"Wait","streaming":true,"startedAt":"2026-11-05T04:01:00.000Z"}"#)
            }),
            ("streaming assistant turnItem with unknown runId", { thread in
                thread.addRawTurnItem(#"{"id":"a-live-unknown","type":"assistant_message","status":"running","runId":"run-99","messageId":"m-live","text":"Working...","streaming":true,"startedAt":"2026-11-05T04:01:00.000Z"}"#)
            }),
            ("streaming assistant message with unknown runId", { thread in
                thread.addRawMessage(#"{"id":"m-stream-unknown","runId":"run-99","role":"assistant","text":"Working...","streaming":true}"#)
            }),
            ("spoken assistant message missing from turnItems", { thread in
                thread.addRawMessage(#"{"id":"m-dropped","runId":"run-2","role":"assistant","text":"Never mind."}"#)
            }),
            ("foreign threadId on a run", { thread in
                thread.setForeignRunThreadID("other-thread")
            }),
            ("foreign threadId on a message", { thread in
                thread.addRawMessage(#"{"id":"m-foreign","threadId":"other-thread","runId":"run-2","role":"user","text":"Hello"}"#)
            }),
            ("foreign threadId on a turnItem", { thread in
                thread.addRawTurnItem(#"{"id":"u-foreign","threadId":"other-thread","type":"user_message","status":"completed","runId":"run-2","messageId":"m-foreign-item","text":"Hello"}"#)
            }),
            ("orphaned user_message turnItem with AnswerID missing from messages", { thread in
                thread.addRawTurnItem(#"{"id":"u-orphan","type":"user_message","status":"completed","runId":"run-2","messageId":"\#(mine)","text":"Allow"}"#)
            }),
            ("user_message turnItem with AnswerID on unknown runId", { thread in
                thread.addRawMessage(#"{"id":"\#(mine)","runId":"run-99","role":"user","text":"Allow"}"#)
                thread.addRawTurnItem(#"{"id":"u-unknown-run","type":"user_message","status":"completed","runId":"run-99","messageId":"\#(mine)","text":"Allow"}"#)
            }),
            ("exact AnswerID user message on unknown runId without turnItem", { thread in
                thread.addRawMessage(#"{"id":"\#(mine)","runId":"run-99","role":"user","text":"Allow"}"#)
            }),
        ]

        for (label, spoil) in incompleteCases {
            let (backend, thread) = try await standIn(saying: ["run-1": asks("Send the note")])
            spoil(thread)
            let taken = try await press("Allow", on: shown, backend)
            XCTAssertEqual(taken, .cantTell, label)
            do {
                _ = try await press("Deny", on: backend)
                XCTFail("carried-out answer must retry on \(label)")
            } catch {
                XCTAssertEqual(error as? T3Error, .notRunning, label)
            }
            XCTAssertEqual(thread.tried, [], label)
        }
    }

    func testLiveStreamingAssistantReplyBlocksPreSendAndConfirmsPostSend() async throws {
        let shown = card("Send the note", in: "run-1")

        let (itemPreBackend, itemPreThread) = try await standIn(saying: ["run-1": asks("Send the note")])
        itemPreThread.addRawTurnItem(#"{"id":"a-live","type":"assistant_message","status":"running","runId":"run-2","messageId":"m-live","text":"Working...","streaming":true,"startedAt":"2026-11-05T04:01:00.000Z"}"#)
        let itemBlocked = try await press("Allow", on: shown, itemPreBackend)
        XCTAssertEqual(itemBlocked, .changed)
        XCTAssertEqual(itemPreThread.tried, [])

        let (msgPreBackend, msgPreThread) = try await standIn(saying: ["run-1": asks("Send the note")])
        msgPreThread.addRawMessage(#"{"id":"m-live","runId":"run-2","role":"assistant","text":"Working...","streaming":true}"#)
        let msgBlocked = try await press("Allow", on: shown, msgPreBackend)
        XCTAssertEqual(msgBlocked, .changed)
        XCTAssertEqual(msgPreThread.tried, [])

        let (postBackend, postThread) = try await standIn(saying: ["run-1": asks("Send the note")])
        postThread.setPostSendStreaming(true)
        let confirmed = try await press("Allow", on: shown, postBackend)
        XCTAssertEqual(confirmed, .yours)
        XCTAssertEqual(postThread.held, ["Allow"])
    }

    func testConflictingRunIDsTaintAnswerAndNonMessageItemNeverTaints() async throws {
        let shown = card("Send the note", in: "run-1")
        let mine = try XCTUnwrap(shown.request)

        let (conflictBackend, conflictThread) = try await standIn(saying: ["run-1": asks("Send the note")])
        conflictThread.addRawMessage(#"{"id":"\#(mine)","runId":"run-2","role":"user","text":"Allow"}"#)
        conflictThread.addRawTurnItem(#"{"id":"u-conflict-run","type":"user_message","status":"completed","runId":"run-3","messageId":"\#(mine)","text":"Allow"}"#)
        let blocked = try await press("Deny", on: shown, conflictBackend)
        XCTAssertEqual(blocked, .cantTell)
        do {
            _ = try await press("Deny", on: conflictBackend, for: mine)
            XCTFail("carried-out answer must retry when message and turnItem disagree on runId")
        } catch {
            XCTAssertEqual(error as? T3Error, .notRunning)
        }
        XCTAssertEqual(conflictThread.tried, [])

        let (nonMsgBackend, nonMsgThread) = try await standIn(saying: ["run-1": asks("Send the note")])
        nonMsgThread.addRawMessage(#"{"id":"\#(mine)","runId":"run-2","role":"user","text":"Allow"}"#)
        nonMsgThread.addRawTurnItem(#"{"id":"u-ok","type":"user_message","status":"completed","runId":"run-2","messageId":"\#(mine)","text":"Allow"}"#)
        nonMsgThread.addRawTurnItem(#"{"id":"cmd-same-mid","type":"command_execution","status":"completed","runId":"run-2","messageId":"\#(mine)","input":"echo ok"}"#)
        let stood = try await press("Deny", on: shown, nonMsgBackend)
        XCTAssertEqual(stood, .another("Allow"))
        XCTAssertEqual(nonMsgThread.tried, [])
    }

    func testEndedRunsDropsTaintedAnswersAndRejectsWrongThread() async throws {
        let shown = card("Send the note", in: "run-1")
        let mine = try XCTUnwrap(shown.request)
        let taintedJSON = #"{"thread":{"id":"t","title":"Work"},"runs":[{"id":"run-1","userMessageId":"m-1","status":"completed","ordinal":1},{"id":"run-2","userMessageId":"m-2","status":"completed","ordinal":2}],"turnItems":[],"messages":[{"id":"\#(mine)","runId":"run-2","role":"assistant","text":"Allow"}]}"#
        let taintedProjection = try T3Wire.decoder().decode(T3Wire.Projection.self, from: Data(taintedJSON.utf8))
        XCTAssertEqual(T3Wire.endedRuns(in: taintedProjection).flatMap(\.answers), [])

        let copyJSON = #"{"thread":{"id":"t","title":"Work"},"runs":[{"id":"run-1","userMessageId":"m-1","status":"completed","ordinal":1},{"id":"run-2","userMessageId":"\#(mine)","status":"completed","ordinal":2}],"turnItems":[{"id":"u-2","type":"user_message","status":"completed","runId":"run-2","messageId":"\#(mine)","text":"Allow"}]}"#
        let copyProjection = try T3Wire.decoder().decode(T3Wire.Projection.self, from: Data(copyJSON.utf8))
        XCTAssertEqual(T3Wire.endedRuns(in: copyProjection).flatMap(\.answers), [HeldAnswer(id: mine, text: "Allow")])

        let (wrongBackend, wrongThread) = try await standIn(saying: ["run-1": asks("Send the note")])
        wrongThread.setProjectionThreadID("other-thread")
        do {
            _ = try await wrongBackend.endedRuns(of: AgentThread(id: "t", title: "Work", projectTitle: "P", status: .completed, model: "claude-opus-5-6", updatedAt: day))
            XCTFail("endedRuns must reject wrong-thread projection")
        } catch {
            XCTAssertEqual(error as? T3Error, .connectionLost)
        }
    }

    func testCarriedOutLegacyCardRetriesWhenAlikeAnswerHasNilRun() async throws {
        let mark = try XCTUnwrap(AnswerID.parts(of: try XCTUnwrap(card("Send the note", in: "run-1").request))).mark
        let legacyRequest = "shades-answer:card-legacy-1:\(mark)"
        for reports in [[:], ["run-1": asks("Send the note")]] as [[String: String]] {
            let (backend, thread) = try await standIn(
                holding: [("shades-answer:run-1:\(mark)", "run-99", "Deny")],
                saying: reports
            )
            do {
                _ = try await press("Allow", on: backend, for: legacyRequest)
                XCTFail("carried-out legacy answer with unassociated alike answer must retry")
            } catch {
                XCTAssertEqual(error as? T3Error, .notRunning)
            }
            XCTAssertEqual(thread.tried, [])
        }
    }
}
