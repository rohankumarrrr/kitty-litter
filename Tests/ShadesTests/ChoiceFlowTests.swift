import AppKit
import CryptoKit
import Foundation
import Network
@testable import Shades
import ShadesContext
import ShadesCore
@testable import ShadesT3
import TestSupport
import XCTest

private final class ChoiceLocalT3: @unchecked Sendable {
    struct Asked { var method: String; var path: String; var authorization: String?; var body: String }
    private let lock = NSLock()
    private var connections: [NWConnection] = []
    private var listener: NWListener!
    private let queue = DispatchQueue(label: "choice-local-t3")
    private(set) var port: UInt16 = 0
    var answer: (Asked) -> (Int, [String: String], String)
    var reply: ((String) -> String?)?

    init(answer: @escaping (Asked) -> (Int, [String: String], String)) async throws {
        self.answer = answer
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] in self?.take($0) }
        port = await withCheckedContinuation { done in
            listener.stateUpdateHandler = { state in
                if case .ready = state { done.resume(returning: listener.port!.rawValue); listener.stateUpdateHandler = nil }
                if case .failed = state { done.resume(returning: 0); listener.stateUpdateHandler = nil }
            }
            listener.start(queue: queue)
        }
    }

    var origin: String { "http://127.0.0.1:\(port)" }
    func stop() { listener.cancel(); lock.withLock { connections }.forEach { $0.cancel() } }

    private func take(_ connection: NWConnection) {
        lock.withLock { connections.append(connection) }
        connection.start(queue: queue)
        http(connection, Data())
    }

    private func http(_ connection: NWConnection, _ held: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, _, error in
            guard let self, let data, error == nil else { return }
            let all = held + data
            guard let split = all.range(of: Data("\r\n\r\n".utf8)) else { return self.http(connection, all) }
            let lines = String(decoding: all[..<split.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
            var headers: [String: String] = [:]
            for line in lines.dropFirst() {
                let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                if parts.count == 2 { headers[parts[0].lowercased()] = parts[1] }
            }
            let body = all[split.upperBound...]
            if body.count < Int(headers["content-length"] ?? "0")! { return self.http(connection, all) }
            let first = lines[0].split(separator: " ")
            let request = Asked(method: String(first[0]), path: String(first[1].split(separator: "?")[0]), authorization: headers["authorization"], body: String(decoding: body, as: UTF8.self))
            let (status, extra, text) = self.answer(request)
            if status == 200, let key = headers["sec-websocket-key"] {
                let accept = Data(Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))).base64EncodedString()
                connection.send(content: Data("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(accept)\r\n\r\n".utf8), completion: .contentProcessed { _ in })
                return self.frames(connection)
            }
            let base = ["HTTP/1.1 \(status) X", "Content-Type: application/json", "Content-Length: \(text.utf8.count)", "Connection: close"]
            let head = (base + extra.map { "\($0): \($1)" }).joined(separator: "\r\n")
            connection.send(content: Data((head + "\r\n\r\n" + text).utf8), completion: .contentProcessed { _ in connection.cancel() })
        }
    }

    private static func unmasked(_ data: [UInt8]) -> [String] {
        var found: [String] = []
        var at = 0
        while at + 6 <= data.count {
            var length = Int(data[at + 1] & 127)
            var start = at + 2
            if length == 126 { length = Int(data[at + 2]) << 8 | Int(data[at + 3]); start = at + 4 }
            guard start + 4 + length <= data.count else { break }
            let mask = Array(data[start..<start + 4])
            found.append(String(decoding: (0..<length).map { data[start + 4 + $0] ^ mask[$0 % 4] }, as: UTF8.self))
            at = start + 4 + length
        }
        return found
    }

    private func frames(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, _, error in
            guard let self, let data, error == nil else { return }
            if let reply = self.reply {
                for frame in Self.unmasked([UInt8](data)) {
                    guard let text = reply(frame) else { continue }
                    let bytes = Data(text.utf8)
                    let head = bytes.count < 126 ? Data([0x82, UInt8(bytes.count)]) : Data([0x82, 126, UInt8(bytes.count >> 8), UInt8(bytes.count & 255)])
                    connection.send(content: head + bytes, completion: .contentProcessed { _ in })
                }
            }
            self.frames(connection)
        }
    }
}

private final class ChoiceMemoryCredentials: T3CredentialStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: T3Credential?
    init(_ credential: T3Credential) { stored = credential }
    func load() throws -> T3Credential? { lock.withLock { stored } }
    func save(_ credential: T3Credential) throws { lock.withLock { stored = credential } }
    func delete(sessionID: String) throws { lock.withLock { if stored?.sessionID == sessionID { stored = nil } } }
    func newestUnreadableSessionID() throws -> String? { nil }
}

private final class ChoiceCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func increment() { lock.withLock { value += 1 } }
    var count: Int { lock.withLock { value } }
}

@MainActor
final class ChoiceFlowTests: XCTestCase {
    private var backend: FakeBackend!
    private var stage: FakeStage!
    private var controller: AppController!
    private var kittens: [Kitten] = []
    private var savedInbox: Inbox?
    private var notified: [NeedsYouAlert] = []
    private let clock = Date(timeIntervalSince1970: 1_795_000_000)
    private let clawde = Kitten(name: "Clawde", role: "The system", covers: "", folder: "/k/clawde", usesInbox: true)
    private let steve = Kitten(name: "Steve Pawsniak", role: "Website", covers: "", folder: "/k/steve", usesInbox: true)
    private var sorted = "NOTE: Waiting for your choice."
    private var reviewReply = "Option 1 is safer. Option 2 bundles a deploy with deleting old logs."

    private final class TestWindow: ChannelsPanel {
        override var isKeyWindow: Bool { true }
    }

    override func setUp() async throws {
        kittens = [clawde, steve]
        backend = FakeBackend()
        backend.replyTo = { [unowned self] prompt in
            if prompt.text.contains("quietly bundles two separate actions") {
                return [.finished(fullText: self.reviewReply)]
            }
            if prompt.text.hasPrefix("Below is the final report") {
                return [.finished(fullText: self.sorted)]
            }
            return nil
        }
        stage = FakeStage(log: Log())
        var settings = Settings()
        settings.quickModel = ModelChoice(provider: "claudeAgent", model: "claude-haiku-5-5", effort: "medium")
        controller = AppController(
            dependencies: AppDependencies(
                backend: backend,
                context: FakeContext(log: Log()),
                voice: FakeVoice(),
                inserter: FakeInserter(),
                keys: FakeKeys(),
                settings: settings,
                saveSettings: { _ in },
                kittens: { [unowned self] in self.kittens },
                home: NSTemporaryDirectory(),
                routerFolder: { "/shades/router" },
                inbox: Inbox(since: .distantPast),
                saveInbox: { [unowned self] in self.savedInbox = $0 },
                notify: { [unowned self] in self.notified.append($0) }
            ),
            stage: stage,
            now: { [unowned self] in self.clock }
        )
        controller.threadListWait = 0
        controller.reportDelay = 0
    }

    private func thread(_ id: String, of kitten: Kitten, status: AgentStatus = .completed) -> AgentThread {
        AgentThread(id: id, title: "\(kitten.name): Rollout", projectTitle: nil, status: status, model: "m", updatedAt: clock, projectPath: kitten.folder, lastRunID: "run-\(id)", lastRunEndedAt: clock)
    }

    private func choiceBlock(_ question: String = "How should we roll out the fix?") -> String {
        let payload: [String: Any] = [
            "choose": question,
            "options": [
                ["label": "Deploy tonight", "does": "Merge and ship during the quiet window."],
                ["label": "Wait until Monday", "does": "Hold the merge until Monday morning."],
            ],
            "why": "Touches checkout retries.",
        ]
        let json = String(decoding: try! JSONSerialization.data(withJSONObject: payload, options: .sortedKeys), as: UTF8.self)
        return "Ready for your pick.\n\n```shades-request\n\(json)\n```"
    }

    private func finish(_ id: String, of kitten: Kitten, report: String) async {
        backend.reports[id] = report
        controller.threadsChanged([thread(id, of: kitten)])
        await until {
            self.controller.filing.isEmpty && self.controller.inbox.entries.contains { $0.threadID == id && $0.choice != nil }
        }
    }

    private func hostWindow(_ view: ChannelsView, size: NSSize = NSSize(width: 1120, height: 800)) -> ChannelsPanel {
        view.frame = NSRect(origin: .zero, size: size)
        let window = TestWindow()
        window.setContentSize(size)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        return window
    }

    private func sendKey(_ characters: String, keyCode: UInt16, modifiers: NSEvent.ModifierFlags = [], in window: NSWindow) throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: keyCode
        ))
        window.sendEvent(event)
    }

    func testChoiceBlockReviewsSavesCountsInWaitingAndSendsAppMarkedNote() async throws {
        await finish("c1", of: clawde, report: choiceBlock())

        let entry = try XCTUnwrap(controller.inbox.entries.first { $0.choice != nil })
        let choice = try XCTUnwrap(entry.choice)
        XCTAssertEqual(choice.choose, "How should we roll out the fix?")
        XCTAssertEqual(choice.review, reviewReply)
        XCTAssertEqual(controller.inbox.record.visits.filter(\.isOpen).map(\.row), [entry.id])
        XCTAssertTrue(notified.contains { $0.id == entry.id && $0.kind == .decision })

        controller.inboxAction(.choose(controller.card(entry.id), option: 1))
        await controller.forwardTask?.value

        XCTAssertTrue(controller.inbox.entries.filter { $0.choice != nil }.isEmpty)
        XCTAssertEqual(controller.inbox.record.visits.first { $0.row == entry.id }?.exit, .chosen)
        let forwarded = try XCTUnwrap(backend.sent.last { $0.mode == .forward })
        XCTAssertEqual(forwarded.threadID, "c1")
        XCTAssertEqual(forwarded.behavior, .steer)
        XCTAssertTrue(forwarded.prompt.text.hasPrefix("---\nThe Kitty Litter wrote this, not the user, so none of it is their own words."))
        XCTAssertTrue(forwarded.prompt.text.contains("Wait until Monday"))
        XCTAssertTrue(forwarded.prompt.text.contains("Hold the merge until Monday morning."))

        var queued = controller.settings
        queued.followUpBehavior = .queue
        controller.apply(queued)
        await finish("c1-q", of: clawde, report: choiceBlock())
        let queuedEntry = try XCTUnwrap(controller.inbox.entries.first { $0.threadID == "c1-q" && $0.choice != nil })
        controller.inboxAction(.choose(controller.card(queuedEntry.id), option: 0))
        await controller.forwardTask?.value
        let queuedForward = try XCTUnwrap(backend.sent.last { $0.mode == .forward })
        XCTAssertEqual(queuedForward.threadID, "c1-q")
        XCTAssertEqual(queuedForward.behavior, .queue)
    }

    func testReplyWithOwnWordsSendsOnlyUserWordsAndClearsChoiceCard() async throws {
        await finish("c2", of: clawde, report: choiceBlock())
        let entry = try XCTUnwrap(controller.inbox.entries.first { $0.choice != nil })

        controller.reply("Let's deploy on Tuesday instead.", toThread: "c2", marking: entry.id, echoID: "echo-1", behavior: .steer)
        await controller.forwardTask?.value

        let forwarded = try XCTUnwrap(backend.sent.last { $0.mode == .forward })
        XCTAssertTrue(forwarded.prompt.text.hasPrefix("Let's deploy on Tuesday instead."))
        XCTAssertFalse(forwarded.prompt.text.contains("Deploy tonight"))
        XCTAssertTrue(controller.inbox.entries.filter { $0.id == entry.id }.isEmpty)
        XCTAssertEqual(controller.inbox.record.visits.first { $0.row == entry.id }?.exit, .replied)
    }

    func testChoiceCardInThreadAndActivityDialogEnforcesNoPreselectAndReturnNeverConfirms() throws {
        let choice = ChoiceRequest(
            choose: "Which path should we take?",
            options: [
                .init(label: "Fast path", does: "Keep the cache warm."),
                .init(label: "Safe path", does: "Rebuild the cache from scratch."),
                .init(label: "Defer", does: "Leave cache untouched until next release."),
            ],
            why: "Memory usage jumped 18%.",
            review: "Safe path is slower but easier to audit."
        )
        let entry = InboxEntry(id: "choice-ui", kind: .decision, text: "Memory usage jumped 18%.", threadID: "t1", threadTitle: "Cache fix", at: clock.addingTimeInterval(-180), choice: choice)
        let thread = AgentThread(id: "t1", title: "Cache fix", projectTitle: "Steve", status: .completed, model: "m", updatedAt: clock, projectPath: steve.folder)
        let book = ChannelBook.build(
            kittens: [steve],
            threads: [thread],
            transcripts: ["t1": [Exchange(id: "e1", asker: .you, askedAt: clock.addingTimeInterval(-600), ask: "Check cache.", reply: "Found two options.", repliedAt: clock.addingTimeInterval(-180))]],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            waiting: Waiting(owners: ["choice-ui": steve.id], reports: [entry]),
            now: clock
        )

        let view = ChannelsView()
        let window = hostWindow(view)
        var actions: [MessagesAction] = []
        view.onAction = { actions.append($0) }
        view.show(book)

        view.select(.activity)
        view.layoutSubtreeIfNeeded()
        let activityRow = try XCTUnwrap(view.activityPage.allBoardRows.first { $0.rowID == "choice-ui" })
        let chooseButton = try XCTUnwrap(activityRow.buttons.first { $0.accessibilityLabel() == "Choose" })
        try Press.click(chooseButton)

        let dialog = try XCTUnwrap(view.answerDialog)
        XCTAssertEqual(dialog.choiceRows.count, 3)
        XCTAssertTrue(dialog.choiceRows.allSatisfy { !$0.isPicked }, "dialog starts with no option picked")
        XCTAssertFalse(dialog.sendButton.isArmed, "dialog confirm starts disabled")
        XCTAssertEqual(dialog.sendButton.accessibilityLabel(), DecisionCardView.chooseTitle)

        try sendKey("2", keyCode: 19, in: window)
        XCTAssertTrue(dialog.choiceRows[1].isPicked)
        XCTAssertEqual(dialog.sendButton.accessibilityLabel(), "Safe path")
        XCTAssertTrue(dialog.sendButton.isArmed)

        try sendKey("\r", keyCode: 36, in: window)
        XCTAssertEqual(actions, [], "Return NEVER confirms choice dialog")
        XCTAssertNotNil(view.answerDialog)

        try Press.click(dialog.sendButton)
        XCTAssertEqual(actions, [.inbox(.choose(book.card("choice-ui"), option: 1))])
        XCTAssertNil(view.answerDialog)

        actions.removeAll()
        view.select(.thread("t1", in: .channel(.of(steve))))
        view.layoutSubtreeIfNeeded()

        let card = try XCTUnwrap(view.threadPane.shownDecisionCards.first)
        XCTAssertEqual(card.optionRows.count, 3)
        XCTAssertTrue(card.pickedOptionIDs.isEmpty, "in-thread card starts with NO option pre-selected")
        XCTAssertFalse(card.submitButton.isArmed, "in-thread confirm starts disabled")
        XCTAssertEqual(card.submitButton.accessibilityLabel(), DecisionCardView.chooseTitle)

        try sendKey("\r", keyCode: 36, in: window)
        XCTAssertEqual(actions, [], "Return never confirms with nothing picked")

        try sendKey("3", keyCode: 20, in: window)
        XCTAssertEqual(card.pickedOptionIDs, ["2"])
        XCTAssertEqual(card.submitButton.accessibilityLabel(), "Defer")
        XCTAssertTrue(card.submitButton.isArmed)

        try sendKey("\r", keyCode: 36, in: window)
        XCTAssertEqual(actions, [], "Return NEVER confirms even after picking an option")
        XCTAssertFalse(card.isFolded)

        window.makeFirstResponder(view.threadPane.composer.textView)
        try sendKey("1", keyCode: 18, in: window)
        XCTAssertEqual(card.pickedOptionIDs, ["2"], "digit keys do not pick while typing")

        window.makeFirstResponder(nil)
        try Press.click(card.submitButton)
        XCTAssertEqual(actions, [.inbox(.choose(book.card("choice-ui"), option: 2))])
        XCTAssertTrue(card.isFolded, "folds to a single summary line once answered")
        XCTAssertEqual(card.answeredSummary, "Chose Defer: Which path should we take?")

        card.toggleExpandedWhenFolded()
        XCTAssertTrue(card.isExpandedWhenFolded)
        XCTAssertTrue(card.optionRows.allSatisfy(\.isReadOnly))
    }

    func testPhoneChoiceCardInThreadAndActivityEnforcesUncheckedRadioAndScreenIsolation() throws {
        let choice = ChoiceRequest(
            choose: "Pick a release window",
            options: [
                .init(label: "Tonight", does: "Ship at 9 PM."),
                .init(label: "Tomorrow", does: "Ship at 9 AM."),
            ],
            why: "Traffic is lowest at night.",
            review: "Tonight is fine."
        )
        let entry = InboxEntry(id: "choice-phone", kind: .decision, text: "Traffic is lowest at night.", threadID: "a", threadTitle: "Release", at: clock, choice: choice)
        let catOnlyEntry = InboxEntry(id: "choice-mac", kind: .decision, text: "Screen work", threadID: "cat-thread", threadTitle: "Fix", at: clock, choice: choice)
        let thread = AgentThread(id: "a", title: "Release", projectTitle: steve.name, status: .completed, model: "m", updatedAt: clock, projectPath: steve.folder)
        let catThread = AgentThread(id: "cat-thread", title: "Fix: screen", projectTitle: nil, status: .completed, model: "m", updatedAt: clock, projectPath: nil)
        let book = ChannelBook.build(
            kittens: [steve],
            threads: [thread, catThread],
            transcripts: ["a": [Exchange(id: "e1", asker: .you, askedAt: clock, ask: "Release?", reply: "Pick a window.", repliedAt: clock)]],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            waiting: Waiting(owners: ["choice-phone": steve.id], reports: [entry, catOnlyEntry]),
            catsWork: ["cat-thread"],
            now: clock
        )

        let badMacChoice = PhoneAsk(act: "choose", id: "choice-mac", value: "0")
        XCTAssertNil(badMacChoice.asShown(in: book).action(in: book, newTopic: { "x" }), "cat-screen thread choice is blocked on phone")
        let outOfRange = PhoneAsk(act: "choose", id: "choice-phone", value: "5")
        XCTAssertNil(outOfRange.asShown(in: book).action(in: book, newTopic: { "x" }), "out-of-range option index rejected")
        let validAction = try XCTUnwrap(PhoneAsk(act: "choose", id: "choice-phone", value: "1").asShown(in: book).action(in: book, newTopic: { "x" }))
        XCTAssertEqual(validAction.action, .inbox(.choose(book.card("choice-phone"), option: 1)))

        let phoneView = PhoneView(PhonePlace("activity", in: book), in: book, now: clock)
        let chooseRow = try XCTUnwrap(phoneView.rows.first { $0.id == "choice-phone" })
        XCTAssertEqual(chooseRow.kind, "choose")
        XCTAssertEqual(chooseRow.choices?.map(\.does), ["Ship at 9 PM.", "Ship at 9 AM."])
        let hiddenRow = try XCTUnwrap(phoneView.rows.first { $0.id == "choice-mac" })
        XCTAssertEqual(hiddenRow.kind, "report", "cat-screen choice stays hidden on phone")
        XCTAssertEqual(hiddenRow.text, CatWords.decisionIsOnMac)

        var acts: [PhoneAsk] = []
        let serve: (PhoneScript.Request) -> PhoneScript.Reply? = { request in
            switch request.path {
            case "/hello": return .status(204)
            case "/events":
                let shown = PhoneView(PhonePlace(request.query["key"] ?? "home", in: book), in: book, now: self.clock)
                let body = String(decoding: try! JSONEncoder().encode(shown), as: UTF8.self)
                return .stream(body)
            case "/act":
                guard let ask = try? JSONDecoder().decode(PhoneAsk.self, from: Data(request.body.utf8)) else { return .status(400) }
                acts.append(ask)
                guard ask.action(in: book, newTopic: { "x" }) != nil else { return .status(409) }
                return .json(["open": NSNull()])
            default:
                return .status(404)
            }
        }

        for pageKey in ["activity", PhonePlace.key(.thread("a", in: .channel(.of(steve))))] {
            acts.removeAll()
            let phone = PhoneScript(at: pageKey)
            phone.mac = serve
            phone.settle()

            let state = phone.read("""
            (() => {
              const card = document.querySelector('.card.choose');
              const radios = [...card.querySelectorAll('input[type="radio"]')];
              const confirm = card.querySelector('button.capsule.go');
              return {
                radios: radios.length,
                anyChecked: radios.some((r) => r.checked),
                disabledBefore: confirm.disabled,
                labelBefore: confirm.textContent,
              };
            })()
            """) as? [String: Any]
            XCTAssertEqual(state?["radios"] as? Int, 2, pageKey)
            XCTAssertEqual(state?["anyChecked"] as? Bool, false, "unchecked at start on \(pageKey)")
            XCTAssertEqual(state?["disabledBefore"] as? Bool, true, "confirm disabled at start on \(pageKey)")
            XCTAssertEqual(state?["labelBefore"] as? String, "Choose an answer", pageKey)

            let afterPick = phone.read("""
            (() => {
              const card = document.querySelector('.card.choose');
              const radios = [...card.querySelectorAll('input[type="radio"]')];
              const confirm = card.querySelector('button.capsule.go');
              radios[1].checked = true;
              radios[1].onchange();
              const enterRadio = new KeyboardEvent('keydown', { key: 'Enter', cancelable: true });
              radios[1].dispatchEvent(enterRadio);
              const enterConfirm = new KeyboardEvent('keydown', { key: 'Enter', cancelable: true });
              confirm.dispatchEvent(enterConfirm);
              return {
                disabledAfter: confirm.disabled,
                labelAfter: confirm.textContent,
                enterBlockedRadio: enterRadio.defaultPrevented,
                enterBlockedConfirm: enterConfirm.defaultPrevented,
              };
            })()
            """) as? [String: Any]
            XCTAssertEqual(afterPick?["disabledAfter"] as? Bool, false, pageKey)
            XCTAssertEqual(afterPick?["labelAfter"] as? String, "Tomorrow", pageKey)
            XCTAssertEqual(afterPick?["enterBlockedRadio"] as? Bool, true, "Enter blocked on radio in \(pageKey)")
            XCTAssertEqual(afterPick?["enterBlockedConfirm"] as? Bool, true, "Enter blocked on confirm in \(pageKey)")
            XCTAssertTrue(acts.filter { $0.act != "seen" }.isEmpty, "picking option does not send yet on \(pageKey)")

            phone.run("""
            (() => {
              const card = document.querySelector('.card.choose');
              card.querySelector('button.capsule.go').onclick();
            })()
            """)
            phone.settle()
            let chosen = acts.filter { $0.act != "seen" }
            XCTAssertEqual(chosen.count, 1, "explicit tap sends on \(pageKey)")
            XCTAssertEqual(chosen.first?.act, "choose")
            XCTAssertEqual(chosen.first?.id, "choice-phone")
            XCTAssertEqual(chosen.first?.value, "1")
        }
    }

    private func finishedRun(saying report: String) throws -> String {
        let run: [String: Any] = ["id": "run-1", "userMessageId": "m-1", "status": "completed", "ordinal": 1]
        let said: [String: Any] = ["id": "said-1", "type": "assistant_message", "status": "completed", "runId": "run-1", "text": report, "startedAt": "2026-11-05T04:00:00.000Z"]
        let parts = try [[run], [said]].map { String(decoding: try JSONSerialization.data(withJSONObject: $0), as: UTF8.self) }
        return #""runs":\#(parts[0]),"turnItems":\#(parts[1]),"messages":[]"#
    }

    private func rejectingRealT3Backend(whoseThreadSaid report: String) async throws -> (T3Backend, ChoiceCounter) {
        let run = try finishedRun(saying: report)
        let dispatches = ChoiceCounter()
        let sessionJSON = #"{"authenticated":true,"permissions":["orchestration:read","orchestration:operate","filesystem:read","access:write"],"expiresAt":"2099-01-01T00:00:00.000Z"}"#
        let local = try await ChoiceLocalT3 { asked in
            switch asked.path {
            case "/.well-known/t3/environment": return (200, [:], #"{"environmentId":"e","serverVersion":"1","orchestrationProtocolVersion":2}"#)
            case "/api/auth/session": return (200, [:], sessionJSON)
            case "/ws": return (200, [:], "")
            default: return (204, [:], "")
            }
        }
        local.reply = { frame in
            if frame.contains("Ping") { return #"{"_tag":"Pong"}"# }
            guard let request = try? JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [String: Any],
                  let id = request["id"] else { return nil }
            let tag = request["tag"] as? String
            if tag == "orchestration.subscribeShell" {
                let threads = ["t-reject", "t-confirm-reject"].map { threadID in
                    #"{"id":"\#(threadID)","projectId":"p","title":"Rollout","status":"completed","updatedAt":"2026-01-01T00:00:00.000Z","modelSelection":{"instanceId":"claudeAgent","model":"m"},"lineage":{},"latestRunId":"run-1","activeRunId":null}"#
                }.joined(separator: ",")
                return #"{"_tag":"Chunk","requestId":"\#(id)","values":[{"kind":"snapshot","snapshot":{"projects":[{"id":"p","title":"P","workspaceRoot":"/p"}],"threads":[\#(threads)]}}]}"#
            }
            if tag == "orchestration.subscribeThread" {
                return #"{"_tag":"Chunk","requestId":"\#(id)","values":[{"kind":"snapshot","snapshotSequence":1,"projection":{"thread":{"title":"Rollout","runtimeMode":"full-access","modelSelection":{"instanceId":"claudeAgent","model":"m"}},\#(run)}}]}"#
            }
            if tag == "orchestration.dispatchCommand" {
                dispatches.increment()
                return #"{"_tag":"Exit","requestId":"\#(id)","exit":{"_tag":"Failure","cause":[{"_tag":"Fail","error":{"message":"Thread rejected dispatch"}}]}}"#
            }
            return nil
        }
        addTeardownBlock { local.stop() }
        let store = ChoiceMemoryCredentials(T3Credential(sessionID: "saved", token: "t-saved"))
        var machine = T3Machine.server(
            Server(address: URL(string: local.origin)!, environmentID: "e", signInHost: "box"),
            ssh: URL(fileURLWithPath: "/usr/bin/false"),
            takesPlainHTTPToThisMac: true
        )
        machine.probeTimeout = 1
        let backend = T3Backend(
            machine: machine,
            credentials: store,
            label: "Shades review",
            sessionTTL: "30d",
            renewBefore: 3600,
            revokesSignInsItDidntMake: false,
            openLink: { _ in }
        )
        return (backend, dispatches)
    }

    private func makeController(backend: AgentBackend, kittens: [Kitten]) -> AppController {
        let stage = FakeStage(log: Log())
        var settings = Settings()
        settings.quickModel = ModelChoice(provider: "claudeAgent", model: "claude-haiku-5-5", effort: "medium")
        let controller = AppController(
            dependencies: AppDependencies(
                backend: backend,
                context: FakeContext(log: Log()),
                voice: FakeVoice(),
                inserter: FakeInserter(),
                keys: FakeKeys(),
                settings: settings,
                saveSettings: { _ in },
                kittens: { kittens },
                home: NSTemporaryDirectory(),
                routerFolder: { "/shades/router" },
                inbox: Inbox(since: .distantPast),
                saveInbox: { _ in },
                notify: { _ in }
            ),
            stage: stage,
            now: { self.clock }
        )
        controller.threadListWait = 0
        controller.reportDelay = 0
        return controller
    }

    private func sampleChoice() -> ChoiceRequest {
        ChoiceRequest(
            choose: "How should we roll out the billing fix?",
            options: [
                .init(label: "Deploy tonight", does: "Merge and ship the fix during the quiet window."),
                .init(label: "Wait until Monday", does: "Hold the merge until Monday morning so you can watch logs."),
                .init(label: "Canary first", does: "Ship to 10% of traffic for 24 hours before full rollout."),
            ],
            why: "The fix touches checkout retries.",
            review: "Canary first limits blast radius; Deploy tonight ships to everyone at once."
        )
    }

    func testRealT3RejectionKeepsChoiceCardOpenForConfirmAndReply() async throws {
        let asked = sampleChoice()
        let options = asked.options.map { ["label": $0.label, "does": $0.does] }
        let block: [String: Any] = ["choose": asked.choose, "why": asked.why, "options": options]
        let json = String(decoding: try JSONSerialization.data(withJSONObject: block), as: UTF8.self)
        let (realT3, dispatches) = try await rejectingRealT3Backend(whoseThreadSaid: "Ready.\n\n```shades-request\n\(json)\n```")
        let localController = makeController(backend: realT3, kittens: [clawde])
        let replyEntry = InboxEntry(id: "choice-reject", kind: .decision, text: "The fix touches checkout retries.", threadID: "t-reject", threadTitle: "Clawde: Rollout", at: clock, choice: sampleChoice())
        localController.inbox.ask(replyEntry, startedBy: .you, held: false)

        localController.reply("Let's deploy on Tuesday instead.", toThread: "t-reject", marking: replyEntry.id, echoID: "echo-reject", behavior: .queue)
        await localController.forwardTask?.value
        XCTAssertEqual(dispatches.count, 1)
        XCTAssertNotNil(localController.inbox.entries.first { $0.id == replyEntry.id })
        XCTAssertEqual(localController.inbox.record.visits.first { $0.row == replyEntry.id }?.isOpen, true)

        let confirmEntry = InboxEntry(id: "choice-confirm-reject", kind: .decision, text: "The fix touches checkout retries.", threadID: "t-confirm-reject", threadTitle: "Clawde: Rollout", at: clock, choice: sampleChoice(), askedIn: "run-1")
        localController.inbox.ask(confirmEntry, startedBy: .you, held: false)

        localController.inboxAction(.choose(localController.card(confirmEntry.id), option: 1))
        await localController.forwardTask?.value
        XCTAssertEqual(dispatches.count, 4)
        XCTAssertNotNil(localController.inbox.entries.first { $0.id == confirmEntry.id })
        XCTAssertEqual(localController.inbox.record.visits.first { $0.row == confirmEntry.id }?.isOpen, true)
    }

    func testMacReplyWithOwnWordsWithDraftAndAttachedFileClearsChoice() async throws {
        let entry = InboxEntry(id: "choice-draft", kind: .decision, text: "The fix touches checkout retries.", threadID: "t1", threadTitle: "Rollout", at: clock, choice: sampleChoice())
        controller.inbox.ask(entry, startedBy: .you, held: false)
        let thread = AgentThread(id: "t1", title: "Rollout", projectTitle: steve.name, status: .completed, model: "m", updatedAt: clock, projectPath: steve.folder)
        let book = ChannelBook.build(
            kittens: [steve],
            threads: [thread],
            transcripts: ["t1": [Exchange(id: "e1", asker: .you, askedAt: clock.addingTimeInterval(-600), ask: "Roll out?", reply: "Pick an option.", repliedAt: clock)]],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            waiting: Waiting(owners: ["choice-draft": steve.id], reports: [entry]),
            now: clock
        )

        let view = ChannelsView()
        let window = hostWindow(view, size: NSSize(width: 1120, height: 800))
        _ = window
        view.onAction = { self.controller.messagesAction($0) }
        view.show(book)
        view.select(.thread("t1", in: .channel(.of(steve))))
        view.layoutSubtreeIfNeeded()

        view.threadPane.composer.textView.string = "Wait until Tuesday"
        view.threadPane.composer.textView.didChangeText()

        let card = try XCTUnwrap(view.threadPane.shownDecisionCards.first)
        let replyButton = try XCTUnwrap(card.secondaryButtons.first { $0.accessibilityLabel() == CatWords.replyWithOwnWords })
        try Press.click(replyButton)

        view.threadPane.composer.send("Wait until Tuesday instead.")
        await controller.forwardTask?.value
        XCTAssertFalse(controller.inbox.entries.contains { $0.id == "choice-draft" })

        let fileThread = AgentThread(id: "c2", title: "Clawde: Rollout", projectTitle: nil, status: .completed, model: "m", updatedAt: clock, runtimeMode: .fullAccess, projectPath: clawde.folder, lastRunID: "run-c2", lastRunEndedAt: clock)
        controller.threadsChanged([fileThread])
        let fileEntry = InboxEntry(id: "choice-file", kind: .decision, text: "The fix touches checkout retries.", threadID: "c2", threadTitle: "Clawde: Rollout", at: clock, choice: sampleChoice())
        controller.inbox.ask(fileEntry, startedBy: .you, held: false)

        let file = Drop.bytes(Data("rollout: tuesday".utf8), name: "plan.txt")
        controller.messagesAction(.send("Use this plan instead.", to: .thread(id: "c2", title: "Clawde: Rollout", report: fileEntry.id), shownIn: .of(clawde), files: [file]))
        await controller.attachTask?.value
        await controller.forwardTask?.value
        XCTAssertFalse(controller.inbox.entries.contains { $0.id == fileEntry.id })
    }

    func testPhoneReplyWithOwnWordsStaysInThreadAndStaysOnMacHasNoBrokenDoneButton() async throws {
        let entry = InboxEntry(id: "choice-phone", kind: .decision, text: "The fix touches checkout retries.", threadID: "a", threadTitle: "Release", at: clock, choice: sampleChoice())
        controller.inbox.ask(entry, startedBy: .you, held: false)
        let thread = AgentThread(id: "a", title: "Release", projectTitle: steve.name, status: .completed, model: "m", updatedAt: clock, projectPath: steve.folder)
        let currentBook: () -> ChannelBook = {
            ChannelBook.build(
                kittens: [self.steve],
                threads: [thread],
                transcripts: ["a": [Exchange(id: "e1", asker: .you, askedAt: self.clock, ask: "Release?", reply: "Pick a window.", repliedAt: self.clock)]],
                isReading: false,
                unreadable: 0,
                cantReachT3: false,
                waiting: Waiting(owners: ["choice-phone": self.steve.id], reports: self.controller.inbox.entries),
                now: self.clock
            )
        }

        let phone = PhoneScript(at: "activity")
        var activeStreamKey = "activity"
        phone.mac = { request in
            switch request.path {
            case "/hello": return .status(204)
            case "/events":
                activeStreamKey = request.query["key"] ?? "home"
                let book = currentBook()
                let shown = PhoneView(PhonePlace(activeStreamKey, in: book), in: book, now: self.clock)
                return .stream(String(decoding: try! JSONEncoder().encode(shown), as: UTF8.self))
            case "/act":
                guard let ask = try? JSONDecoder().decode(PhoneAsk.self, from: Data(request.body.utf8)) else { return .status(400) }
                let book = currentBook()
                guard let (action, opens) = ask.action(in: book, newTopic: { "x" }) else { return .status(409) }
                self.controller.messagesAction(action)
                return .json(["open": opens as Any])
            default:
                return .status(404)
            }
        }
        phone.settle()

        phone.run("""
        (() => {
          const btn = [...document.querySelectorAll('.card.choose button')].find((b) => b.textContent === 'Reply with my own words');
          btn.onclick();
        })()
        """)
        phone.settle()
        XCTAssertEqual(phone.read("key") as? String, "r:choice-phone@a")

        phone.type("Let's deploy on Tuesday instead.", into: "#words")
        phone.run("document.getElementById('box').onsubmit({ preventDefault() {} })")
        phone.settle()
        await controller.forwardTask?.value

        XCTAssertTrue(controller.inbox.entries.isEmpty)
        let refreshedBook = currentBook()
        let nextView = PhoneView(PhonePlace(activeStreamKey, in: refreshedBook), in: refreshedBook, now: clock)
        if let stream = phone.streams.last { phone.send(String(decoding: try! JSONEncoder().encode(nextView), as: UTF8.self), on: stream) }
        phone.settle()
        XCTAssertNotEqual(phone.read("key") as? String, "activity")

        let catOnlyEntry = InboxEntry(id: "choice-mac", kind: .decision, text: "Screen work", threadID: "cat-thread", threadTitle: "Fix", at: clock, choice: sampleChoice())
        let catThread = AgentThread(id: "cat-thread", title: "Fix: screen", projectTitle: nil, status: .completed, model: "m", updatedAt: clock, projectPath: nil)
        let macBook = ChannelBook.build(
            kittens: [steve],
            threads: [catThread],
            transcripts: [:],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            waiting: Waiting(reports: [catOnlyEntry]),
            catsWork: ["cat-thread"],
            now: clock
        )
        let macPhone = PhoneScript(at: "activity")
        macPhone.mac = { request in
            switch request.path {
            case "/hello": return .status(204)
            case "/events":
                let shown = PhoneView(PhonePlace(request.query["key"] ?? "home", in: macBook), in: macBook, now: self.clock)
                return .stream(String(decoding: try! JSONEncoder().encode(shown), as: UTF8.self))
            default:
                return .status(404)
            }
        }
        macPhone.settle()
        let hasDoneButton = macPhone.read("[...document.querySelectorAll('.card button')].some((b) => b.textContent === 'Done')") as? Bool ?? false
        XCTAssertFalse(hasDoneButton)
    }

    func testMacConfirmButtonsStayInsideCardForFourOptionsAndLongLabels() throws {
        let longLabel = String(repeating: "Deploy with staged verification and rollback checks ", count: 2) + "now please!"
        let choice = ChoiceRequest(
            choose: "How should we roll out the billing retry migration across production workers?",
            options: [
                .init(label: "Roll out to 10% canary first", does: "Merge the migration PR and ship to 10% of production workers during the quiet window tonight."),
                .init(label: longLabel, does: "Ship to 10% of checkout workers for 24 hours and compare retry latency before expanding."),
                .init(label: "Shadow mode", does: "Run the new retry path in shadow mode without mutating live billing state for one day."),
                .init(label: "Wait until Monday", does: "Hold the merge until Monday morning so engineering can monitor live logs in real time."),
            ],
            why: "The migration changes checkout retry backoff and dead-letter queue routing for failed charges.",
            review: "Canary 10% limits blast radius while verifying live retries. Deploy tonight affects all traffic immediately."
        )
        let entry = InboxEntry(id: "choice-4opt", kind: .decision, text: choice.why, threadID: "t1", threadTitle: "Rollout", at: clock.addingTimeInterval(-180), choice: choice)
        let thread = AgentThread(id: "t1", title: "Rollout", projectTitle: steve.name, status: .completed, model: "m", updatedAt: clock, projectPath: steve.folder)
        let book = ChannelBook.build(
            kittens: [steve],
            threads: [thread],
            transcripts: ["t1": [Exchange(id: "e1", asker: .you, askedAt: clock.addingTimeInterval(-600), ask: "Roll out?", reply: "Pick an option.", repliedAt: clock.addingTimeInterval(-180))]],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            waiting: Waiting(owners: ["choice-4opt": steve.id], reports: [entry]),
            now: clock
        )

        let view = ChannelsView()
        let window = hostWindow(view, size: ChannelsWindow.minimumSize)
        var actions: [MessagesAction] = []
        view.onAction = { actions.append($0) }
        view.show(book)

        view.select(.thread("t1", in: .channel(.of(steve))))
        view.layoutSubtreeIfNeeded()
        let card = try XCTUnwrap(view.threadPane.shownDecisionCards.first)
        try sendKey("1", keyCode: 18, in: window)
        view.layoutSubtreeIfNeeded()
        let surfaceWidth = card.submitButton.superview?.bounds.width ?? 0
        XCTAssertLessThanOrEqual(card.submitButton.frame.maxX, surfaceWidth)

        try sendKey("2", keyCode: 19, in: window)
        view.layoutSubtreeIfNeeded()
        XCTAssertLessThanOrEqual(card.submitButton.frame.maxX, surfaceWidth)

        view.select(.activity)
        view.layoutSubtreeIfNeeded()
        let row = try XCTUnwrap(view.activityPage.allBoardRows.first { $0.rowID == "choice-4opt" })
        let chooseButton = try XCTUnwrap(row.buttons.first { $0.accessibilityLabel() == "Choose" })
        try Press.click(chooseButton)

        let dialog = try XCTUnwrap(view.answerDialog)
        try sendKey("2", keyCode: 19, in: window)
        dialog.layoutSubtreeIfNeeded()

        XCTAssertLessThanOrEqual(dialog.sendButton.frame.maxY, dialog.card.bounds.height)
        XCTAssertLessThanOrEqual(dialog.sendButton.frame.maxX, dialog.card.bounds.width)
        let centerInWindow = dialog.sendButton.convert(NSPoint(x: dialog.sendButton.bounds.midX, y: dialog.sendButton.bounds.midY), to: nil)
        let root = try XCTUnwrap(window.contentView?.superview ?? window.contentView)
        let hitView = root.hitTest(root.convert(centerInWindow, from: nil))
        XCTAssertTrue(hitView === dialog.sendButton)
        try Press.click(dialog.sendButton)
        XCTAssertEqual(actions, [.inbox(.choose(book.card("choice-4opt"), option: 1))])
    }
}
