import AppKit
import Foundation
@testable import Shades
import ShadesCore
import TestSupport
import XCTest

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

        controller.inboxAction(.choose(id: entry.id, option: 1))
        await controller.forwardTask?.value

        XCTAssertTrue(controller.inbox.entries.filter { $0.choice != nil }.isEmpty)
        XCTAssertEqual(controller.inbox.record.visits.first { $0.row == entry.id }?.exit, .chosen)
        let forwarded = try XCTUnwrap(backend.sent.last { $0.mode == .forward })
        XCTAssertEqual(forwarded.threadID, "c1")
        XCTAssertEqual(forwarded.behavior, .queue)
        XCTAssertTrue(forwarded.prompt.text.hasPrefix("---\nThe Kitty Litter wrote this, not the user, so none of it is their own words."))
        XCTAssertTrue(forwarded.prompt.text.contains("Wait until Monday"))
        XCTAssertTrue(forwarded.prompt.text.contains("Hold the merge until Monday morning."))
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
        XCTAssertEqual(actions, [.inbox(.choose(id: "choice-ui", option: 1))])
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
        XCTAssertEqual(actions, [.inbox(.choose(id: "choice-ui", option: 2))])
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
        XCTAssertNil(badMacChoice.action(in: book, newTopic: { "x" }), "cat-screen thread choice is blocked on phone")
        let outOfRange = PhoneAsk(act: "choose", id: "choice-phone", value: "5")
        XCTAssertNil(outOfRange.action(in: book, newTopic: { "x" }), "out-of-range option index rejected")
        let validAction = try XCTUnwrap(PhoneAsk(act: "choose", id: "choice-phone", value: "1").action(in: book, newTopic: { "x" }))
        XCTAssertEqual(validAction.action, .inbox(.choose(id: "choice-phone", option: 1)))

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
}
