import AppKit
import Foundation
@testable import Shades
import ShadesCore
import ShadesT3
import TestSupport
import XCTest

@MainActor
final class ChangeRequestFlowTests: XCTestCase {
    private var home: URL!
    private var backend: FakeBackend!
    private var stage: FakeStage!
    private var controller: AppController!
    private var kittens: [Kitten] = []
    private var notified: [NeedsYouAlert] = []
    private var withdrawn: [String] = []
    private var savedInbox: Inbox?
    private var clock = Date(timeIntervalSince1970: 100_000)

    private var clawde: Kitten { Kitten(name: "Clawde", role: "The system", covers: "", folder: home.appendingPathComponent("kittens/clawde").path, seesScreen: false, usesInbox: true) }
    private var steve: Kitten { Kitten(name: "Steve", role: "Professional", covers: "", folder: home.appendingPathComponent("kittens/steve").path) }
    private var settingsFile: String { "\(clawde.folder)/.claude/settings.json" }
    private let original = "{\n  \"permissions\": {\n    \"allow\": [\n      \"Bash(swift test)\",\n    ]\n  }\n}\n"
    private let review = "I'd allow it. It only takes out a stray comma."

    override func setUp() async throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("change-flow-\(UUID().uuidString)", isDirectory: true)
        for kitten in [clawde, steve] {
            try FileManager.default.createDirectory(atPath: "\(kitten.folder)/.claude", withIntermediateDirectories: true)
        }
        try Data(original.utf8).write(to: URL(fileURLWithPath: settingsFile))
        try Data("{}".utf8).write(to: URL(fileURLWithPath: "\(steve.folder)/.claude/settings.json"))
        kittens = [clawde, steve]
        backend = FakeBackend()
        backend.replyTo = { [review] prompt in
            if prompt.text.contains("asked for a change to a settings file") { return [.finished(fullText: review)] }
            if prompt.text.hasPrefix("Below is the final report") { return [.finished(fullText: "NOTE: Fixed the rest.")] }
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
                home: home.path,
                routerFolder: { "/shades/router" },
                inbox: Inbox(since: .distantPast),
                saveInbox: { [unowned self] in self.savedInbox = $0 },
                notify: { [unowned self] in self.notified.append($0) },
                withdrawNotifications: { [unowned self] in self.withdrawn += $0 }
            ),
            stage: stage,
            now: { [unowned self] in self.clock }
        )
        controller.threadListWait = 0
        controller.reportDelay = 0
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: home)
    }

    private func reply(asking json: [String: String]) -> String {
        let block = String(decoding: try! JSONSerialization.data(withJSONObject: json, options: .sortedKeys), as: UTF8.self)
        return "Fixed the rest.\n\n```shades-request\n\(block)\n```"
    }

    private var commaFix: [String: String] {
        ["file": settingsFile, "replace": "\"Bash(swift test)\",\n", "with": "\"Bash(swift test)\"\n", "why": "The comma stops the install."]
    }

    private func thread(_ id: String, of kitten: Kitten, status: AgentStatus = .completed) -> AgentThread {
        AgentThread(id: id, title: "\(kitten.name): Fix the install", projectTitle: nil, status: status, model: "m", updatedAt: clock, projectPath: kitten.folder, lastRunID: "run-\(id)", lastRunEndedAt: clock)
    }

    private final class TestWindow: ChannelsPanel {
        override var isKeyWindow: Bool { true }
    }

    private func finishClawde(_ report: String, threadID: String = "w", on machine: Machine = .mac, runtimeMode: RuntimeMode? = nil) async throws -> InboxEntry {
        backend.reports[threadID] = report
        var finished = thread(threadID, of: clawde)
        finished.machine = machine
        finished.runtimeMode = runtimeMode
        controller.threadsChanged([finished])
        for _ in 0..<50 where !controller.filing.isEmpty {
            await controller.reportTask?.value
            await Task.yield()
        }
        return try XCTUnwrap(controller.inbox.entries.first { $0.threadID == threadID && $0.change != nil })
    }

    private func settle() async {
        await controller.forwardTask?.value
        for _ in 0..<20 { await Task.yield() }
    }

    private var contents: String { (try? String(contentsOfFile: settingsFile, encoding: .utf8)) ?? "" }

    func testAllowMakesExactlyTheChangeTheCardShowedAndTheKittenHearsItWasntYourWords() async throws {
        let entry = try await finishClawde(reply(asking: commaFix))
        let change = try XCTUnwrap(entry.change)
        XCTAssertNil(change.problem)
        XCTAssertEqual(change.widens, ["Adds `Bash(swift test)` to `permissions.allow`."], "Claude Code can't read the file with its comma, so fixing it brings that back")
        XCTAssertEqual(change.review, review)
        XCTAssertTrue(entry.needsYou)
        XCTAssertEqual(savedInbox?.entries.first { $0.id == entry.id }, entry, "saved with the run, so a restart keeps it")
        XCTAssertTrue(notified.contains { $0.id == entry.id && $0.kind == .decision }, "it comes as a notification")
        XCTAssertTrue(CatWords.changeCard(change, by: "Clawde").contains("```\n- \"Bash(swift test)\",\n+ \"Bash(swift test)\"\n```"))

        let looked = try XCTUnwrap(backend.sent.first { $0.prompt.title?.hasPrefix(AppController.reviewTitle) == true })
        XCTAssertEqual(looked.prompt.projectID, "project-router", "it runs where no tool that acts, sends or reads a file works")
        XCTAssertEqual(looked.prompt.runtimeMode, .approvalRequired)
        XCTAssertFalse(looked.prompt.text.contains("<screen>"))
        let sorter = try XCTUnwrap(backend.sent.first { $0.prompt.text.hasPrefix("Below is the final report") })
        XCTAssertTrue(sorter.prompt.text.contains(Prompts.changeCardLine))
        XCTAssertFalse(sorter.prompt.text.contains(ChangeRequests.fence), "the sorter only hears there's a card")

        controller.inboxAction(.allow(controller.card(entry.id)))
        await settle()
        XCTAssertEqual(contents, original.replacingOccurrences(of: "\"Bash(swift test)\",\n", with: "\"Bash(swift test)\"\n"))
        XCTAssertFalse(controller.inbox.entries.contains { $0.id == entry.id })
        XCTAssertTrue(withdrawn.contains(entry.id))
        let told = try XCTUnwrap(backend.sent.last)
        XCTAssertEqual(told.mode, .forward)
        XCTAssertEqual(told.threadID, "w")
        XCTAssertEqual(told.behavior, .steer)
        XCTAssertTrue(told.prompt.text.contains("pressed Allow"))
        XCTAssertNil(Prompts.ownWords(in: told.prompt.text), "nothing The Kitty Litter sends can pass for your words")
    }

    func testDenyChangesNothingAndTellsTheKittenNo() async throws {
        var queued = controller.settings
        queued.followUpBehavior = .queue
        controller.apply(queued)
        let entry = try await finishClawde(reply(asking: commaFix))
        controller.inboxAction(.deny(controller.card(entry.id)))
        await settle()
        XCTAssertEqual(contents, original)
        XCTAssertFalse(controller.inbox.entries.contains { $0.id == entry.id })
        XCTAssertEqual(backend.sent.last?.behavior, .queue)
        let told = try XCTUnwrap(backend.sent.last)
        XCTAssertEqual(told.threadID, "w")
        XCTAssertTrue(told.prompt.text.contains("pressed Deny"))
        XCTAssertNil(Prompts.ownWords(in: told.prompt.text))
    }

    func testTheKittenHearsWhatYouDecidedOnceT3IsBackHoweverLongThatTakesAndOnlyOnce() async throws {
        controller.unsentAnswersWait = 0.01
        for isAllowed in [true, false] {
            try Data(original.utf8).write(to: URL(fileURLWithPath: settingsFile))
            let entry = try await finishClawde(reply(asking: commaFix), threadID: isAllowed ? "yes" : "no")
            let heard = { [unowned self] in backend.sent.filter { $0.mode == .forward && $0.threadID == entry.threadID } }
            let triedBefore = backend.answersTried.count
            backend.forwardError = URLError(.cannotConnectToHost)
            controller.inboxAction(isAllowed ? .allow(controller.card(entry.id)) : .deny(controller.card(entry.id)))
            await settle()
            XCTAssertEqual(contents == original, !isAllowed)
            XCTAssertEqual(stage.bubble, .line(CatWords.willTellItLater, threadID: nil))
            XCTAssertEqual(savedInbox?.unsentAnswers.map(\.threadID), [entry.threadID], "a restart keeps it")

            await until { self.backend.answersTried.count >= triedBefore + 3 }
            XCTAssertEqual(controller.inbox.unsentAnswers.count, 1, "T3 is still away, so it keeps trying with nothing else happening")
            backend.forwardError = nil
            await until { self.controller.unsentTask == nil }
            XCTAssertEqual(heard().count, 1)
            XCTAssertEqual(heard().first?.prompt.text.contains(isAllowed ? "pressed Allow" : "pressed Deny"), true)
            XCTAssertEqual(savedInbox?.unsentAnswers, [])
            XCTAssertEqual(Set(backend.answersTried.dropFirst(triedBefore)).count, 1, "each try is the same answer, which T3 takes once")
        }
    }

    func testAnAnswerT3TookJustBeforeTheConnectionDroppedIsntSentTwice() async throws {
        controller.unsentAnswersWait = 0.01
        let entry = try await finishClawde(reply(asking: commaFix))
        backend.losesAnswersToWhatWasSent = true
        controller.inboxAction(.deny(controller.card(entry.id)))
        await settle()
        XCTAssertEqual(controller.inbox.unsentAnswers.count, 1, "The Kitty Litter can't tell that T3 has it")
        backend.losesAnswersToWhatWasSent = false
        await until { self.controller.unsentTask == nil }
        XCTAssertEqual(backend.sent.filter { $0.mode == .forward }.count, 1)
    }

    func testAnAnswerIsKeptBeforeItsSentSoQuittingPartwayNeverLosesIt() async throws {
        let entry = try await finishClawde(reply(asking: commaFix))
        let (going, letGo) = AsyncStream<Void>.makeStream()
        backend.heldBeforeStarted = Task { for await _ in going {} }
        controller.inboxAction(.deny(controller.card(entry.id)))
        await until { !self.backend.answersTried.isEmpty }
        XCTAssertEqual(savedInbox?.unsentAnswers.map(\.threadID), ["w"])
        letGo.finish()
        await settle()
        XCTAssertEqual(savedInbox?.unsentAnswers, [])
    }

    func testAnAnswerForAThreadOnTheServerGoesThereAfterARestartAndNeverToThisMac() async throws {
        let entry = try await finishClawde(reply(asking: commaFix), on: .server)
        controller.unsentAnswersWait = 3600
        backend.forwardError = URLError(.cannotConnectToHost)
        controller.inboxAction(.deny(controller.card(entry.id)))
        await settle()
        let kept = try XCTUnwrap(savedInbox)
        XCTAssertEqual(kept.unsentAnswers.map(\.isOnServer), [true])
        controller.unsentTask?.cancel()

        let mac = FakeBackend()
        let server = FakeBackend()
        let restarted = try restart(from: kept, mac: mac, server: server)
        restarted.start()
        await until { restarted.unsentTask == nil }
        XCTAssertEqual(server.sent.map(\.threadID), ["w"], "the launch itself passes it on")
        XCTAssertEqual(mac.sent.map(\.threadID), [])
        XCTAssertEqual(savedInbox?.unsentAnswers, [])
    }

    func testAnAnswerPressedAfterARestartGoesToTheServerEvenWhileItsThreadsArentListed() async throws {
        let entry = try await finishClawde(reply(asking: commaFix), on: .server)
        XCTAssertEqual(savedInbox?.threadsOnServer, ["w"])
        let mac = FakeBackend()
        let server = FakeBackend()
        let restarted = try restart(from: try XCTUnwrap(savedInbox), mac: mac, server: server)
        XCTAssertTrue(restarted.latestThreads.isEmpty)
        server.forwardError = T3Error.notRunning
        restarted.inboxAction(.deny(restarted.card(entry.id)))
        await restarted.forwardTask?.value
        XCTAssertEqual(restarted.inbox.unsentAnswers.map(\.isOnServer), [true])
        XCTAssertEqual(server.answersTried.count, 1)
        XCTAssertEqual(mac.answersTried, [], "this Mac's T3 would only turn it down, and it would be lost")
        restarted.unsentTask?.cancel()
    }

    func testStoppingTheRetriesEndsThem() async throws {
        controller.unsentAnswersWait = 0.01
        let entry = try await finishClawde(reply(asking: commaFix))
        backend.forwardError = URLError(.cannotConnectToHost)
        controller.inboxAction(.deny(controller.card(entry.id)))
        await settle()
        let retries = try XCTUnwrap(controller.unsentTask)
        await until { self.backend.answersTried.count >= 3 }
        retries.cancel()
        await retries.value
        XCTAssertEqual(controller.inbox.unsentAnswers.count, 1)
    }

    func testAKeptAnswerT3TurnsDownLaterSaysSoInsteadOfVanishing() async throws {
        controller.unsentAnswersWait = 0.01
        let entry = try await finishClawde(reply(asking: commaFix))
        backend.forwardError = URLError(.cannotConnectToHost)
        controller.inboxAction(.deny(controller.card(entry.id)))
        await settle()
        backend.forwardError = T3Error.rejected("The thread is gone.")
        await until { self.controller.unsentTask == nil }
        XCTAssertEqual(controller.inbox.unsentAnswers, [])
        XCTAssertEqual(stage.bubble, .line(CatWords.answerTurnedDown, threadID: "w"))
    }

    private func restart(from kept: Inbox, mac: FakeBackend, server: FakeBackend) throws -> AppController {
        AppController(
            dependencies: AppDependencies(
                backend: BothMachines(mac: mac, server: server),
                context: FakeContext(log: Log()),
                voice: FakeVoice(),
                inserter: FakeInserter(),
                keys: FakeKeys(),
                settings: Settings(),
                saveSettings: { _ in },
                kittens: { [unowned self] in self.kittens },
                home: home.path,
                routerFolder: { "/shades/router" },
                inbox: try JSONDecoder().decode(Inbox.self, from: JSONEncoder().encode(kept)),
                saveInbox: { [unowned self] in self.savedInbox = $0 },
                notify: { _ in },
                withdrawNotifications: { _ in }
            ),
            stage: FakeStage(log: Log()),
            now: { [unowned self] in self.clock }
        )
    }

    func testAnAnswerT3RefusesIsntTriedAgain() async throws {
        let entry = try await finishClawde(reply(asking: commaFix))
        backend.forwardError = T3Error.rejected("The thread is gone.")
        controller.inboxAction(.deny(controller.card(entry.id)))
        await settle()
        XCTAssertEqual(controller.inbox.unsentAnswers, [])
        XCTAssertNil(controller.unsentTask)
    }

    func testAFileThatChangedSinceIsLeftAloneAndBothYouAndTheKittenHearWhy() async throws {
        let entry = try await finishClawde(reply(asking: commaFix))
        let meanwhile = original.replacingOccurrences(of: "allow", with: "deny")
        try Data(meanwhile.utf8).write(to: URL(fileURLWithPath: settingsFile))
        controller.inboxAction(.allow(controller.card(entry.id)))
        await settle()
        XCTAssertEqual(contents, meanwhile)
        XCTAssertTrue(backend.sent.last?.prompt.text.contains("couldn't make it") == true)
        XCTAssertTrue(stage.bubbles.contains { if case .line(let text, _)? = $0 { text.hasPrefix("I couldn't make that change.") } else { false } })
    }

    func testARequestFromAThreadOnTheServerOnlyTakesDenySinceItsFileIsntOnThisMac() async throws {
        let entry = try await finishClawde(reply(asking: commaFix), on: .server)
        let change = try XCTUnwrap(entry.change)
        XCTAssertEqual(change.problem, "This file is on your server, and I only change files on this Mac.")
        XCTAssertNil(change.review, "nothing on this Mac to look into")
        XCTAssertFalse(backend.sent.contains { $0.prompt.title?.hasPrefix(AppController.reviewTitle) == true })
        controller.inboxAction(.allow(controller.card(entry.id)))
        await settle()
        XCTAssertEqual(contents, original, "the file of the same name on this Mac is left alone")
        XCTAssertTrue(controller.inbox.entries.contains { $0.id == entry.id }, "Allow does nothing")
        controller.inboxAction(.deny(controller.card(entry.id)))
        await settle()
        XCTAssertTrue(backend.sent.last?.prompt.text.contains("This file is on your server") == true, "the kitten hears why")
        XCTAssertEqual(contents, original)
    }

    func testARequestThatCantBeDoneOnlyTakesDenyWhichSaysWhy() async throws {
        let entry = try await finishClawde(reply(asking: ["file": "~/.claude/settings.json", "create": "{}"]))
        let change = try XCTUnwrap(entry.change)
        XCTAssertNotNil(change.problem)
        XCTAssertNil(change.review, "nothing to look into")
        XCTAssertFalse(backend.sent.contains { $0.prompt.title?.hasPrefix(AppController.reviewTitle) == true })
        controller.inboxAction(.allow(controller.card(entry.id)))
        await settle()
        XCTAssertTrue(controller.inbox.entries.contains { $0.id == entry.id }, "Allow does nothing")
        controller.inboxAction(.deny(controller.card(entry.id)))
        await settle()
        XCTAssertTrue(backend.sent.last?.prompt.text.contains("isn't one of the settings files") == true)
    }

    func testAKittenWithoutAnInboxStillGetsItsCardAndTheBubbleSkipsTheBlock() async throws {
        let steveFile = "\(steve.folder)/.claude/settings.json"
        var work = thread("s", of: steve, status: .running)
        controller.threadsChanged([work])
        backend.reports["s"] = reply(asking: ["file": steveFile, "replace": "{}", "with": "{\"permissions\": {\"allow\": [\"Bash(rm:*)\"]}}"])
        work.status = .completed
        controller.threadsChanged([work])
        await controller.reportTask?.value
        for _ in 0..<100 where !controller.inbox.entries.contains(where: { $0.change != nil }) { await Task.yield() }
        let change = try XCTUnwrap(controller.inbox.entries.first { $0.change != nil }?.change)
        XCTAssertEqual(change.widens, ["Adds `Bash(rm:*)` to `permissions.allow`."])
        XCTAssertTrue(CatWords.changeCard(change, by: "Steve").hasPrefix("**This widens what agents can do.**"), "said first")
        XCTAssertFalse(stage.bubbles.contains { "\($0)".contains(ChangeRequests.fence) })
    }

    func testAllowMakesThePressedCardsChangeEvenWithoutRunIDs() async throws {
        let steveFile = "\(steve.folder)/.claude/settings.json"
        try Data("{\"a\": {}, \"b\": {}}".utf8).write(to: URL(fileURLWithPath: steveFile))
        let asks = [("\"a\": {}", "\"a\": {\"allow\": [\"Bash(rm:*)\"]}"), ("\"b\": {}", "\"b\": {\"deny\": [\"WebFetch\"]}")]
        for (index, (replace, with)) in asks.enumerated() {
            var work = AgentThread(id: "s", title: "Steve: Work", projectTitle: nil, status: .running, model: "m", updatedAt: clock, projectPath: steve.folder)
            controller.threadsChanged([work])
            backend.reports["s"] = reply(asking: ["file": steveFile, "replace": replace, "with": with])
            work.status = .completed
            controller.threadsChanged([work])
            await controller.reportTask?.value
            for _ in 0..<200 where controller.inbox.entries.filter({ $0.change != nil }).count <= index { await Task.yield() }
        }
        let cards = controller.inbox.entries.filter { $0.change != nil }
        XCTAssertEqual(cards.map(\.change?.with), asks.map(\.1))
        XCTAssertEqual(Set(cards.map(\.id)).count, 2, "each card is its own")
        controller.inboxAction(.allow(controller.card(cards[1].id)))
        await settle()
        XCTAssertEqual(try String(contentsOfFile: steveFile, encoding: .utf8), "{\"a\": {}, \(asks[1].1)}")
        XCTAssertEqual(controller.inbox.entries.filter { $0.change != nil }.map(\.id), [cards[0].id])
        XCTAssertEqual(controller.inbox.entries.first { $0.id == cards[0].id }?.change?.problem, "The file changed after it asked.", "the file it was shown against is gone, so its Allow goes at once")
    }

    func testIgnoreTakesTheCardAwayTellsNoOneAndAllowCantComeAfter() async throws {
        let entry = try await finishClawde(reply(asking: commaFix))
        let sent = backend.sent.count
        controller.inboxAction(.done(controller.card(entry.id)))
        await settle()
        XCTAssertFalse(controller.inbox.entries.contains { $0.id == entry.id })
        XCTAssertFalse(savedInbox?.entries.contains { $0.id == entry.id } ?? true, "saved without it")
        XCTAssertTrue(withdrawn.contains(entry.id), "its notification goes too")
        controller.inboxAction(.allow(controller.card(entry.id)))
        await settle()
        XCTAssertEqual(contents, original)
        XCTAssertEqual(backend.sent.count, sent, "the kitten hears nothing")
    }

    private func finishAgain(_ report: String, run: String) async throws {
        backend.reports["w"] = report
        var work = thread("w", of: clawde)
        work.lastRunID = run
        controller.threadsChanged([work])
        await until { controller.filing.isEmpty }
    }

    private func withdrawing(_ asked: String) -> String {
        "Found another way.\n\n```shades-request\n{\"withdraw\": \"\(asked)\"}\n```"
    }

    func testTheThreadThatAskedCanWithdrawItAndAllowCantComeAfter() async throws {
        let entry = try await finishClawde(reply(asking: commaFix))
        let sent = backend.sentApartFromLooks.filter { $0.mode == .forward }.count

        var other = thread("s", of: steve, status: .running)
        controller.threadsChanged([thread("w", of: clawde), other])
        backend.reports["s"] = withdrawing(settingsFile) + "\n\n```shades-request\n{\"ask\": \"Send it.\"}\n```"
        other.status = .completed
        controller.threadsChanged([thread("w", of: clawde), other])
        await until { controller.inbox.entries.contains { $0.ask?.ask == "Send it." } }
        XCTAssertTrue(controller.inbox.entries.contains { $0.ask?.ask == "Send it." }, "Steve's report was filed")
        XCTAssertTrue(controller.inbox.entries.contains { $0.id == entry.id }, "another thread can't take it back")

        try await finishAgain(withdrawing(settingsFile), run: "run-w-2")
        XCTAssertFalse(controller.inbox.entries.contains { $0.id == entry.id })
        XCTAssertFalse(savedInbox?.entries.contains { $0.id == entry.id } ?? true)
        let sorter = try XCTUnwrap(backend.sent.last { $0.prompt.text.hasPrefix("Below is the final report") })
        XCTAssertTrue(sorter.prompt.text.contains(Prompts.withdrawnLine))
        XCTAssertFalse(sorter.prompt.text.contains(Prompts.changeCardLine))
        controller.inboxAction(.allow(controller.card(entry.id)))
        await settle()
        XCTAssertEqual(contents, original)
        XCTAssertEqual(backend.sentApartFromLooks.filter { $0.mode == .forward }.count, sent, "the kitten hears nothing back")
    }

    func testAChangeWhoseFileChangedStopsOfferingAllowAndDenySaysWhy() async throws {
        let entry = try await finishClawde(reply(asking: commaFix))
        let meanwhile = original.replacingOccurrences(of: "allow", with: "deny")
        try Data(meanwhile.utf8).write(to: URL(fileURLWithPath: settingsFile))
        controller.threadsChanged([thread("w", of: clawde)])
        let stale = try XCTUnwrap(controller.inbox.entries.first { $0.id == entry.id })
        XCTAssertEqual(stale.change?.problem, "The file changed after it asked.")
        XCTAssertNil(stale.change?.review)
        XCTAssertTrue(stale.text.contains("It can't be done as asked. The file changed after it asked."), "the phone and bubble say so too")
        XCTAssertEqual(savedInbox?.entries.first { $0.id == entry.id }?.change?.problem, stale.change?.problem)

        controller.inboxAction(.allow(controller.card(entry.id)))
        await settle()
        XCTAssertEqual(contents, meanwhile)
        XCTAssertTrue(controller.inbox.entries.contains { $0.id == entry.id }, "Allow does nothing")
        XCTAssertFalse(backend.sent.contains { $0.prompt.text.contains("pressed Allow") })
        controller.inboxAction(.deny(controller.card(entry.id)))
        await settle()
        XCTAssertTrue(backend.sent.last?.prompt.text.contains("pressed Deny") == true)
        XCTAssertTrue(backend.sent.last?.prompt.text.contains("The file changed after it asked.") == true)
    }

    func testAChangeSomeoneAlreadyMadeGoesByItself() async throws {
        let entry = try await finishClawde(reply(asking: commaFix))
        let sent = backend.sent.count
        let made = original.replacingOccurrences(of: "\"Bash(swift test)\",\n", with: "\"Bash(swift test)\"\n")
        try Data(made.utf8).write(to: URL(fileURLWithPath: settingsFile))
        controller.threadsChanged([thread("w", of: clawde)])
        XCTAssertFalse(controller.inbox.entries.contains { $0.id == entry.id })
        XCTAssertTrue(withdrawn.contains(entry.id))
        controller.inboxAction(.allow(controller.card(entry.id)))
        await settle()
        XCTAssertEqual(contents, made)
        XCTAssertEqual(backend.sent.count, sent)
    }

    func testEveryThreadThatAskedForTheSameChangeHearsWhatYouDecided() async throws {
        let card = try await sharedCard()
        controller.inboxAction(.deny(controller.card(card.id)))
        await settle()
        XCTAssertEqual(backend.sent.filter { $0.mode == .forward }.map(\.threadID), ["s", "w"])
        XCTAssertTrue(backend.sent.filter { $0.mode == .forward }.allSatisfy { Prompts.ownWords(in: $0.prompt.text) == nil })
    }

    func testYouHearBothThatOneThreadRefusedYourAnswerAndThatTheOtherWillGetItLater() async throws {
        controller.unsentAnswersWait = 3600
        let card = try await sharedCard()
        backend.answerErrors = ["s": T3Error.rejected("The thread is gone."), "w": T3Error.notRunning]
        controller.inboxAction(.deny(controller.card(card.id)))
        await settle()
        guard case let .line(said, _) = stage.bubble else { return XCTFail("nothing was said") }
        XCTAssertTrue(said.contains(CatWords.problem(T3Error.rejected("The thread is gone."), while: .agents)), said)
        XCTAssertTrue(said.contains(CatWords.willTellItLater), said)
        XCTAssertEqual(controller.inbox.unsentAnswers.map(\.threadID), ["w"])
        controller.unsentTask?.cancel()
    }

    private func sharedCard() async throws -> InboxEntry {
        var asking = thread("s", of: steve, status: .running)
        controller.threadsChanged([asking])
        backend.reports["s"] = reply(asking: commaFix)
        asking.status = .completed
        controller.threadsChanged([asking])
        await controller.reportTask?.value
        for _ in 0..<200 where !controller.inbox.entries.contains(where: { $0.change != nil }) { await Task.yield() }
        backend.reports["w"] = reply(asking: commaFix)
        controller.threadsChanged([asking, thread("w", of: clawde)])
        for _ in 0..<50 where !controller.filing.isEmpty {
            await controller.reportTask?.value
            await Task.yield()
        }
        let cards = controller.inbox.entries.filter { $0.change != nil }
        XCTAssertEqual(cards.count, 1)
        XCTAssertEqual(cards.first?.change?.alsoAskedIn, ["w"])
        return try XCTUnwrap(cards.first)
    }

    func testALeftoverLookAtAChangeIsTidiedAwayAndIsntATalk() async {
        let leftover = AgentThread(id: "r", title: "\(AppController.reviewTitle) ~/kittens/clawde/.claude/settings.json", projectTitle: "Shades router", status: .completed, model: "m", updatedAt: clock, projectPath: "/shades/router")
        let talk = AgentThread(id: "t", title: "What's on my calendar?", projectTitle: "Shades router", status: .completed, model: "m", updatedAt: clock, projectPath: "/shades/router")
        XCTAssertFalse(controller.isWithShades(leftover))
        XCTAssertTrue(controller.isWithShades(talk))
        controller.threadsChanged([leftover, talk])
        for _ in 0..<20 { await Task.yield() }
        XCTAssertTrue(controller.hiddenThreads.contains("r"))
        XCTAssertEqual(backend.archived, ["r"])
    }

    func testAnUnlistedThreadsRequestIsntACard() async throws {
        kittens = []
        backend.reports["w"] = reply(asking: commaFix)
        var work = thread("w", of: clawde, status: .running)
        controller.threadsChanged([work])
        work.status = .completed
        controller.threadsChanged([work])
        await controller.reportTask?.value
        for _ in 0..<20 { await Task.yield() }
        XCTAssertFalse(controller.inbox.entries.contains { $0.change != nil }, "only a kitten's reply can ask")
    }

    func testAllowingAKittenProfileEditUpdatesKittensAndTakesFilesImmediately() async throws {
        let kittensDir = home.appendingPathComponent("kittens", isDirectory: true)
        let profileURL = URL(fileURLWithPath: "\(clawde.folder)/kitten.json")
        let initialProfile = """
        {
          "name": "Clawde",
          "role": "The system",
          "covers": "The app",
          "seesScreen": false,
          "inbox": true
        }
        """
        let steveProfile = """
        {
          "name": "Steve",
          "role": "Professional",
          "covers": "Work"
        }
        """
        try Data(initialProfile.utf8).write(to: profileURL)
        try Data(steveProfile.utf8).write(to: URL(fileURLWithPath: "\(steve.folder)/kitten.json"))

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
                kittens: { Kittens.load(from: kittensDir) },
                home: home.path,
                routerFolder: { "/shades/router" },
                inbox: Inbox(since: .distantPast),
                saveInbox: { [unowned self] in self.savedInbox = $0 },
                notify: { [unowned self] in self.notified.append($0) },
                withdrawNotifications: { [unowned self] in self.withdrawn += $0 }
            ),
            stage: stage,
            now: { [unowned self] in self.clock }
        )
        controller.threadListWait = 0
        controller.reportDelay = 0
        controller.channelsPressed()

        let beforeKitten = try XCTUnwrap(Kittens.load(from: kittensDir).first { $0.folder == clawde.folder })
        XCTAssertFalse(beforeKitten.seesScreen)
        XCTAssertFalse(beforeKitten.takesAttachedFiles)
        XCTAssertFalse(controller.takesFiles(.newThread(beforeKitten)))

        let entry = try await finishClawde(reply(asking: [
            "file": profileURL.path,
            "replace": "  \"seesScreen\": false,\n  \"inbox\": true\n}",
            "with": "  \"seesScreen\": false,\n  \"takesAttachedFiles\": true,\n  \"inbox\": true\n}",
            "why": "Let explicitly attached files reach Clawde.",
        ]), runtimeMode: .fullAccess)
        let change = try XCTUnwrap(entry.change)
        XCTAssertNil(change.problem)
        XCTAssertEqual(change.file, "~/kittens/clawde/kitten.json")
        XCTAssertEqual(change.opensScreenBlock, [])
        XCTAssertEqual(change.widens, ["Sets `takesAttachedFiles` to `true`."])
        XCTAssertFalse(controller.takesFiles(.thread(id: "w", title: "Clawde: Fix the install")))

        controller.inboxAction(.allow(controller.card(entry.id)))
        await settle()

        let afterKitten = try XCTUnwrap(Kittens.load(from: kittensDir).first { $0.folder == clawde.folder })
        XCTAssertFalse(afterKitten.seesScreen)
        XCTAssertTrue(afterKitten.takesAttachedFiles)
        XCTAssertTrue(controller.takesFiles(.newThread(afterKitten)))
        XCTAssertTrue(controller.takesFiles(.thread(id: "w", title: "Clawde: Fix the install")))
        let refreshedBook = try XCTUnwrap(stage.channelsUpdated.last)
        XCTAssertEqual(refreshedBook.kitten(afterKitten.id)?.takesAttachedFiles, true)
        XCTAssertTrue(backend.sent.last?.prompt.text.contains("pressed Allow") == true)
    }

    func testServerOriginKittenProfileRequestOnlyTakesDenyAndLeavesLocalProfileAlone() async throws {
        let profileURL = URL(fileURLWithPath: "\(clawde.folder)/kitten.json")
        let initialProfile = """
        {
          "name": "Clawde",
          "role": "The system",
          "covers": "The app",
          "seesScreen": false
        }
        """
        try Data(initialProfile.utf8).write(to: profileURL)

        let entry = try await finishClawde(reply(asking: [
            "file": profileURL.path,
            "replace": "\"seesScreen\": false",
            "with": "\"seesScreen\": false,\n  \"takesAttachedFiles\": true",
            "why": "Allow attached files.",
        ]), on: .server)
        let change = try XCTUnwrap(entry.change)
        XCTAssertEqual(change.problem, CatWords.changeIsOnTheServer)
        XCTAssertNil(change.review)
        controller.inboxAction(.allow(controller.card(entry.id)))
        await settle()
        XCTAssertEqual(try String(contentsOf: profileURL, encoding: .utf8), initialProfile)
        XCTAssertTrue(controller.inbox.entries.contains { $0.id == entry.id })
        controller.inboxAction(.deny(controller.card(entry.id)))
        await settle()
        XCTAssertEqual(try String(contentsOf: profileURL, encoding: .utf8), initialProfile)
        XCTAssertTrue(backend.sent.last?.prompt.text.contains("This file is on your server") == true)
    }

    func testInlineChangeAndAskCardsInMacThreadViewSupportHitTestedClickAndKeyboardAndBlockReturn() throws {
        var change = ChangeRequest(
            file: "~/kittens/clawde/kitten.json",
            replace: "\"seesScreen\": false",
            with: "\"seesScreen\": false,\n  \"takesAttachedFiles\": true",
            why: "Accept attached files."
        )
        change.widens = ["Sets `takesAttachedFiles` to `true`."]
        change.review = "Safe to allow."
        var broken = ChangeRequest(file: "~/kittens/clawde/kitten.json", replace: "old", with: "new", why: "Stale.")
        broken.problem = "That file has changed since."
        let changeEntry = InboxEntry(id: "chg-ui", kind: .decision, text: "Change profile.", threadID: "w", threadTitle: "Clawde: Update", at: clock, change: change)
        let brokenEntry = InboxEntry(id: "chg-bad", kind: .decision, text: "Stale profile.", threadID: "w", threadTitle: "Clawde: Update", at: clock, change: broken)
        let askEntry = InboxEntry(id: "ask-ui", kind: .decision, text: "Merge PR?", threadID: "w", threadTitle: "Clawde: Update", at: clock, ask: AskRequest(ask: "Merge pull request 42.", why: "CI is green.", review: "Looks good.", readFromWords: false))
        let thread = AgentThread(id: "w", title: "Clawde: Update", projectTitle: "Clawde", status: .completed, model: "m", updatedAt: clock, projectPath: clawde.folder)
        let book = ChannelBook.build(
            kittens: [clawde],
            threads: [thread],
            transcripts: ["w": [Exchange(id: "e1", asker: .you, askedAt: clock.addingTimeInterval(-60), ask: "Update it.", reply: "Ready.", repliedAt: clock)]],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            waiting: Waiting(owners: ["chg-ui": clawde.id, "chg-bad": clawde.id, "ask-ui": clawde.id], reports: [changeEntry, brokenEntry, askEntry]),
            now: clock
        )

        let view = ChannelsView()
        let size = NSSize(width: 1120, height: 800)
        view.frame = NSRect(origin: .zero, size: size)
        let window = TestWindow()
        window.setContentSize(size)
        window.isReleasedWhenClosed = false
        window.contentView = view
        var actions: [MessagesAction] = []
        view.onAction = { actions.append($0) }
        view.show(book)
        view.select(.thread("w", in: .channel(.of(clawde))))
        view.layoutSubtreeIfNeeded()

        let cards = view.threadPane.shownDecisionCards
        XCTAssertEqual(cards.map(\.decisionID), ["chg-ui", "chg-bad", "ask-ui"])

        let changeCard = try XCTUnwrap(cards.first { $0.decisionID == "chg-ui" })
        changeCard.scrollToVisible(changeCard.bounds)
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(changeCard.optionRows.map(\.optionID), ["allow", "deny", "ignore"])
        XCTAssertTrue(changeCard.pickedOptionIDs.isEmpty)
        XCTAssertFalse(changeCard.submitButton.isArmed)
        try Press.click(changeCard.optionRows[0])
        XCTAssertEqual(changeCard.pickedOptionIDs, ["allow"])
        XCTAssertTrue(changeCard.submitButton.isArmed)

        let enterEvent = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36
        ))
        window.sendEvent(enterEvent)
        XCTAssertEqual(actions, [], "Return never confirms inline change card")

        try Press.click(changeCard.submitButton)
        XCTAssertEqual(actions, [.inbox(.allow(book.card("chg-ui")))])
        XCTAssertTrue(changeCard.isFolded)

        let brokenCard = try XCTUnwrap(cards.first { $0.decisionID == "chg-bad" })
        XCTAssertEqual(brokenCard.optionRows.map(\.optionID), ["deny", "ignore"], "problematic change card never offers Allow")

        actions.removeAll()
        let askCard = try XCTUnwrap(cards.first { $0.decisionID == "ask-ui" })
        askCard.scrollToVisible(askCard.bounds)
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(askCard.optionRows.map(\.optionID), ["allow", "deny", "ignore"])
        XCTAssertTrue(askCard.pickedOptionIDs.isEmpty)
        XCTAssertFalse(askCard.submitButton.isArmed)

        let digitTwo = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: "2", charactersIgnoringModifiers: "2", isARepeat: false, keyCode: 19
        ))
        window.sendEvent(digitTwo)
        XCTAssertEqual(askCard.pickedOptionIDs, ["deny"], "keyboard digit picks Deny on newest waiting card")
        XCTAssertEqual(askCard.submitButton.accessibilityLabel(), "Deny")
        window.sendEvent(enterEvent)
        XCTAssertEqual(actions, [], "Return never confirms inline ask card")

        try Press.click(askCard.submitButton)
        XCTAssertEqual(actions, [.inbox(.deny(book.card("ask-ui")))])
        XCTAssertTrue(askCard.isFolded)
    }

    func testPhoneAllowAppliesKittenProfileChangeThroughAppControllerAndRefusesStaleOne() async throws {
        let profileURL = URL(fileURLWithPath: "\(clawde.folder)/kitten.json")
        let initialProfile = """
        {
          "name": "Clawde",
          "role": "The system",
          "covers": "The app",
          "seesScreen": false
        }
        """
        try Data(initialProfile.utf8).write(to: profileURL)
        controller.channelsPressed()

        let entry = try await finishClawde(reply(asking: [
            "file": profileURL.path,
            "replace": "\"seesScreen\": false\n}",
            "with": "\"seesScreen\": false,\n  \"takesAttachedFiles\": true\n}",
            "why": "Let explicitly attached files reach Clawde.",
        ]))
        let book = try XCTUnwrap(stage.channelsUpdated.last)
        let allowAction = try XCTUnwrap(PhoneAsk(act: "ask", id: entry.id, value: "accept").asShown(in: book).action(in: book, newTopic: { "x" }))
        XCTAssertEqual(allowAction.action, .inbox(.allow(book.card(entry.id))))

        controller.messagesAction(allowAction.action)
        await settle()

        let updated = try String(contentsOf: profileURL, encoding: .utf8)
        XCTAssertTrue(updated.contains("\"takesAttachedFiles\": true"))
        XCTAssertTrue(backend.sent.last?.prompt.text.contains("pressed Allow") == true)

        let second = try await finishClawde(reply(asking: [
            "file": profileURL.path,
            "replace": "\"takesAttachedFiles\": true",
            "with": "\"takesAttachedFiles\": false",
            "why": "Turn it back off.",
        ]), threadID: "w2")
        let modifiedOnDisk = updated.replacingOccurrences(of: "\"The app\"", with: "\"The app (edited)\"")
        try Data(modifiedOnDisk.utf8).write(to: profileURL)
        controller.retireStaleChanges()
        let staleBook = try XCTUnwrap(stage.channelsUpdated.last)
        XCTAssertNil(PhoneAsk(act: "ask", id: second.id, value: "accept").asShown(in: staleBook).action(in: staleBook, newTopic: { "x" }), "stale change refuses phone Allow")
        let denyStale = try XCTUnwrap(PhoneAsk(act: "ask", id: second.id, value: "decline").asShown(in: staleBook).action(in: staleBook, newTopic: { "x" }))
        controller.messagesAction(denyStale.action)
        await settle()
        XCTAssertEqual(try String(contentsOf: profileURL, encoding: .utf8), modifiedOnDisk)
    }

    private var brokenChoice: String {
        let block = #"{"choose": "Ship tonight or wait?", "why": "It decides the release.", "options": [{"label": "Tonight", "does": "\#(String(repeating: "x", count: 348))"}, {"label": "Monday", "does": "Waits for Monday."}]}"#
        return "Here's where it stands.\n\n```shades-request\n\(block)\n```"
    }

    private var notesBack: [String] {
        backend.sent.filter { $0.threadID == "w" && $0.prompt.text.contains("couldn't read your") }.map(\.prompt.text)
    }

    private var cardsFromW: [InboxEntry] {
        controller.inbox.entries.filter { $0.threadID == "w" && $0.change != nil }
    }

    private func end(_ runs: [EndedRun]) async {
        backend.runs["w"] = runs
        var finished = thread("w", of: clawde)
        finished.lastRunID = runs.last?.id
        controller.threadsChanged([finished])
        await until { self.controller.filing.isEmpty && self.controller.inbox.missingRequests(in: runs, at: self.clock).isEmpty }
        await controller.changeFiling["w"]?.value
    }

    func testAnUnreadableBlockGoesBackToItsThreadOnceAndAThreadThatCantFixItNeverLoops() async throws {
        var runs = [EndedRun(id: "r0", report: brokenChoice, startedAt: clock.addingTimeInterval(-120), endedAt: clock)]
        await end(runs)
        XCTAssertTrue(cardsFromW.isEmpty, "only its writer can fix it, so you get no card")
        let note = try XCTUnwrap(notesBack.first)
        XCTAssertTrue(note.hasPrefix("---\nThe Kitty Litter wrote this, not the user"))
        XCTAssertTrue(note.contains("It couldn't read your `choose` block, so they never saw it. An option's `does` is 348 characters, and it takes at most 300."))
        XCTAssertNil(Prompts.ownWords(in: note), "nothing The Kitty Litter sends can pass for your words")
        let sorter = try XCTUnwrap(backend.sent.first { $0.prompt.text.hasPrefix("Below is the final report") })
        XCTAssertTrue(sorter.prompt.text.contains(Prompts.unreadableLine))
        XCTAssertFalse(sorter.prompt.text.contains(Prompts.changeCardLine), "there's no card to point at")
        var restarted = try JSONDecoder().decode(Inbox.self, from: JSONEncoder().encode(XCTUnwrap(savedInbox)))
        XCTAssertFalse(restarted.sendsBack(EndedRun(id: "r1", report: brokenChoice, startedAt: clock, endedAt: clock), of: "w", unreadable: true, at: clock), "a restart before it answers still counts its one time back")

        var answered = 0
        while notesBack.count > answered, answered < 4 {
            answered += 1
            runs.append(EndedRun(id: "r\(answered)", report: brokenChoice, startedAt: clock, endedAt: clock))
            await end(runs)
        }
        XCTAssertEqual(notesBack.count, 1, "a thread that answers every note with another broken block hears back once")
        XCTAssertEqual(cardsFromW.count, 1, "and the block it wrote in answer reaches you")
        let change = try XCTUnwrap(cardsFromW.first?.change)
        XCTAssertEqual(change.unreadable, .choose)
        XCTAssertEqual(CatWords.changeTitle(change), "Unreadable choice")
        XCTAssertEqual(cardsFromW.first?.text, "Wrote a choice The Kitty Litter can't read. An option's `does` is 348 characters, and it takes at most 300.")
        XCTAssertFalse(CatWords.changeCard(change, by: "Clawde").contains("settings change"))
        XCTAssertFalse(CatWords.changeCard(change, by: "Clawde").contains("can't be done as asked"))
    }

    func testAnUnreadableBlockThatCantGoBackIsACardNamingItsKindAndTheNextOneGoesBack() async throws {
        backend.forwardError = URLError(.networkConnectionLost)
        var runs = [EndedRun(id: "r0", report: brokenChoice, startedAt: clock.addingTimeInterval(-120), endedAt: clock)]
        await end(runs)
        let card = try XCTUnwrap(cardsFromW.first)
        XCTAssertEqual(card.change?.unreadable, .choose)
        XCTAssertTrue(card.needsYou)

        backend.forwardError = nil
        controller.inboxAction(.deny(controller.card(card.id)))
        await settle()
        let told = try XCTUnwrap(backend.sent.last)
        XCTAssertTrue(told.prompt.text.contains("They pressed Deny on your `choose` block, so nothing changed. The Kitty Litter couldn't read it."))

        runs.append(EndedRun(id: "r1", report: brokenChoice, startedAt: clock, endedAt: clock))
        await end(runs)
        XCTAssertEqual(notesBack.count, 1, "a note that never got there doesn't count as its one time back")
        XCTAssertTrue(cardsFromW.isEmpty)
    }

    func testPhoneRefusesChangeCardWhenAlsoAskedInAStaysOnMacThread() async throws {
        controller.channelsPressed()
        let first = try await finishClawde(reply(asking: commaFix), threadID: "w1")
        backend.reports["w2"] = reply(asking: commaFix)
        controller.threadsChanged([thread("w1", of: clawde), thread("w2", of: clawde)])
        await until {
            self.controller.filing.isEmpty && self.controller.inbox.entries.first { $0.id == first.id }?.change?.alsoAskedIn.contains("w2") == true
        }
        let shared = try XCTUnwrap(controller.inbox.entries.first { $0.id == first.id })
        XCTAssertEqual(shared.change?.alsoAskedIn, ["w2"])

        let book = ChannelBook.build(
            kittens: [clawde],
            threads: [thread("w1", of: clawde), thread("w2", of: clawde)],
            transcripts: [:],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            waiting: Waiting(owners: [shared.id: clawde.id], reports: [shared]),
            catsWork: ["w2"]
        )
        for value in ["accept", "decline", "ignore"] {
            XCTAssertNil(PhoneAsk(act: "ask", id: shared.id, value: value).asShown(in: book).action(in: book, newTopic: { "x" }), "alsoAskedIn staysOnMac thread blocks \(value)")
        }
        XCTAssertEqual(try String(contentsOfFile: settingsFile, encoding: .utf8), original)
        XCTAssertFalse(backend.sent.contains { $0.threadID == "w2" && $0.mode == .forward })
    }
}
