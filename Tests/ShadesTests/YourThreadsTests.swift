import AppKit
import Foundation
@testable import Shades
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class YourThreadsTests: XCTestCase {
    private var backend: FakeBackend!
    private var controller: AppController!
    private var stage: FakeStage!
    private var savedInbox: Inbox?
    private var notified: [NeedsYouAlert] = []
    private var listed: [String: AgentThread] = [:]
    private var settings = Settings()
    private var clock = Date(timeIntervalSince1970: 1_795_000_000)
    private let steve = Kitten(name: "Steve", role: "The website", covers: "", folder: "/k/steve")
    private let scratch = "/t3/scratch"
    private let report = "Three ways to show the notes:\n\n1. As a list\n2. As a map\n3. Both in one view\n\nWhich should I build first?"
    private let decision = "DECISION: Build the list, the map, or both in one view?"

    override func setUp() async throws {
        backend = FakeBackend()
        backend.replyTo = { [unowned self] prompt in
            guard prompt.text.hasPrefix("Below is the final report") else { return nil }
            return [.finished(fullText: prompt.text.contains("Which should I build first?") ? self.decision : "SHIPPED: It's live.\nNOTE: Nothing new.")]
        }
        settings.privateFolders = PrivateFolders(["/code/secret"])
        controller = makeController()
    }

    private func makeController(inbox: Inbox = Inbox(since: .distantPast)) -> AppController {
        stage = FakeStage(log: Log())
        let controller = AppController(
            dependencies: AppDependencies(
                backend: backend,
                context: FakeContext(log: Log()),
                voice: FakeVoice(),
                inserter: FakeInserter(),
                keys: FakeKeys(),
                settings: settings,
                saveSettings: { _ in },
                kittens: { [steve] in [steve] },
                home: NSTemporaryDirectory(),
                routerFolder: { "/shades/router" },
                inbox: inbox,
                saveInbox: { [unowned self] in self.savedInbox = $0 },
                notify: { [unowned self] in self.notified.append($0) }
            ),
            stage: stage,
            now: { [unowned self] in self.clock }
        )
        controller.threadListWait = 0
        controller.reportDelay = 0
        return controller
    }

    private func thread(_ id: String, run: Int, _ status: AgentStatus, folders: [String]) -> AgentThread {
        var thread = AgentThread(
            id: id, title: "Connect my notes", projectTitle: nil, status: status, model: "m", updatedAt: clock,
            projectPath: folders.first == scratch ? nil : folders.first, lastRunID: "\(id)-\(run)", lastRunEndedAt: status.isActive ? nil : clock,
            lastRunStartedAt: clock.addingTimeInterval(-10),
            lastWordsFromYouAt: backend.said[id]?.last { $0.asker == .you }?.askedAt,
            lastMessageAt: backend.said[id]?.last?.askedAt
        )
        thread.folders = folders
        return thread
    }

    private enum Opener { case you, agent(String), nothing, note(of: String) }

    private func show() { controller.threadsChanged(listed.values.sorted { $0.id < $1.id }) }

    private func settle() async {
        for _ in 0..<4 { await until(seconds: 2) { self.controller.readers.isEmpty && self.controller.judging.isEmpty } }
    }

    private func turn(
        _ id: String = "mine", run: Int, openedBy opener: Opener, says words: String?, in folders: [String]? = nil,
        status: AgentStatus = .completed, change: (inout AgentThread) -> Void = { _ in }
    ) async {
        clock = clock.addingTimeInterval(60)
        let asked = clock.addingTimeInterval(-11)
        let runID = "\(id)-\(run)"
        switch opener {
        case .you: backend.said[id, default: []].append(Exchange(id: runID, asker: .you, askedAt: asked, ask: "Look into it.", reply: words, opensRun: runID))
        case .agent(let from): backend.said[id, default: []].append(Exchange(id: runID, asker: .agent(threadID: from), askedAt: asked, ask: "Done.", reply: words, opensRun: runID))
        case .note(let from): backend.said[id, default: []].append(Exchange(id: runID, asker: .you, askedAt: asked, reply: words, passesOnReportOf: from, opensRun: runID))
        case .nothing: break
        }
        var running = thread(id, run: run, .running, folders: folders ?? [scratch])
        change(&running)
        listed[id] = running
        show()
        backend.reports[id] = words
        backend.runs[id, default: []].append(EndedRun(id: runID, report: words, startedAt: asked, endedAt: clock))
        var ended = thread(id, run: run, status, folders: folders ?? [scratch])
        change(&ended)
        listed[id] = ended
        show()
        await settle()
    }

    private var waiting: [InboxEntry] { controller.inboxEntries.filter(\.needsYou) }
    private var sorts: Int { backend.sent.filter { $0.prompt.text.contains("Sort it into the lines below") }.count }
    private var toAModel: [FakeBackend.Sent] { backend.sent.filter { $0.mode != .forward } }

    func testAQuestionInYourOwnThreadWaitsThroughSixTurnsAgentsStartUntilYouAnswer() async throws {
        backend.origins["helper"] = ThreadOrigin(title: "Read the notes", projectPath: nil, startedBy: .thread("mine"))
        await turn(run: 1, openedBy: .you, says: report)
        let row = try XCTUnwrap(waiting.first, "a decision only you can make never reached Waiting on you")
        XCTAssertEqual(row.text, "Build the list, the map, or both in one view?")
        XCTAssertEqual(row.threadTitle, "Connect my notes")

        let later: [(Opener, String?)] = [
            (.agent("helper"), "Noted, the helper is done."), (.nothing, "A subagent finished. Nothing to add."), (.agent("helper"), report),
            (.nothing, nil), (.note(of: "helper"), "Read it."), (.agent("helper"), "All quiet."),
        ]
        for (index, (opener, words)) in later.enumerated() {
            if case .note = opener { controller.inbox.appWillWrite(to: "mine", at: clock.addingTimeInterval(49)) }
            await turn(run: index + 2, openedBy: opener, says: words)
            XCTAssertEqual(waiting.map(\.id), [row.id], "gone, or there twice, after turn \(index + 2)")
        }
        XCTAssertEqual(notified.filter { $0.kind == .decision }.count, 1)
        XCTAssertEqual(controller.inbox.entries.count, 1, "only the decision: nothing shipped, and nothing under Also")

        await turn(run: 8, openedBy: .you, says: "Building both.")
        XCTAssertEqual(waiting, [])
        XCTAssertEqual(controller.inbox.record.visits.map(\.exit), [.replied])
        XCTAssertEqual(sorts, 7, "one call for each run with something to say, and none for the silent one")
        XCTAssertFalse(backend.sent.contains { $0.mode == .forward }, "and no other thread is told anything")
    }

    func testAThreadInAPrivateFolderIsNeverSentToAModel() async throws {
        let long = report + String(repeating: " More about the options, so it isn't short.", count: 30)
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("private-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        let worktree = home.appendingPathComponent("elsewhere")
        try FileManager.default.createDirectory(at: worktree.appendingPathComponent("app"), withIntermediateDirectories: true)
        try Data("gitdir: /code/secret/.git/worktrees/elsewhere\n".utf8).write(to: worktree.appendingPathComponent(".git"))
        let places = [
            ["/code/secret"], ["/code/Secret/app"], ["/code/other", "/code/secret"], [worktree.path], [worktree.path + "/app"], [],
        ]
        for (index, folders) in places.enumerated() {
            await turn("t\(index)", run: 1, openedBy: .you, says: long, in: folders)
            XCTAssertEqual(toAModel.count, 0, "\(folders)")
        }
        XCTAssertEqual(waiting, [])
        await turn("named", run: 1, openedBy: .you, says: long, in: ["/code/secret"]) { $0.title = "Steve: Work" }
        XCTAssertEqual(toAModel.count, 0, "not even one named for a kitten")
        await turn("near", run: 1, openedBy: .you, says: long, in: ["/code/secrets"])
        XCTAssertEqual(waiting.map(\.threadID), ["near"], "a folder that only starts the same isn't private")
    }

    func testWithNoListNoThreadOfYourOwnIsSentToAModel() async {
        settings.privateFolders = nil
        controller = makeController()
        await turn(run: 1, openedBy: .you, says: report + String(repeating: " More.", count: 200))
        XCTAssertEqual(toAModel.count, 0)
        XCTAssertEqual(waiting, [])
        guard case .notice(_, let text, _, _)? = controller.currentBubble else { return XCTFail("its bubble still comes") }
        XCTAssertTrue(text.hasPrefix("Three ways to show the notes"), "in its own first words")
    }

    func testOnlyRunsThatEndOnceItsOnAreReadAndARestartBringsNoneBack() async throws {
        settings.privateFolders = nil
        controller = makeController()
        await turn("old", run: 1, openedBy: .you, says: report)
        controller.keepInbox()
        clock = clock.addingTimeInterval(1)
        settings.privateFolders = PrivateFolders([])
        controller = makeController(inbox: try XCTUnwrap(savedInbox))
        show()
        await settle()
        XCTAssertEqual(sorts, 0, "it ended before this was on")

        await turn("new", run: 1, openedBy: .you, says: report)
        XCTAssertEqual(waiting.map(\.threadID), ["new"])
        controller.inboxAction(.done(id: waiting[0].id))
        let saved = try JSONDecoder().decode(Inbox.self, from: JSONEncoder().encode(try XCTUnwrap(savedInbox)))
        clock = clock.addingTimeInterval(60)
        controller = makeController(inbox: saved)
        show()
        await settle()
        XCTAssertEqual(sorts, 1)
        XCTAssertEqual(waiting, [])

        clock = clock.addingTimeInterval(60)
        backend.said["down"] = [Exchange(id: "down-1", asker: .you, askedAt: clock.addingTimeInterval(-20), ask: "Look.", opensRun: "down-1")]
        backend.reports["down"] = report
        backend.runs["down"] = [EndedRun(id: "down-1", report: report, endedAt: clock)]
        listed["down"] = thread("down", run: 1, .completed, folders: [scratch])
        controller = makeController(inbox: saved)
        show()
        await settle()
        XCTAssertEqual(waiting.map(\.threadID), ["down"], "one that ended while the app was off is read")
        XCTAssertNil(controller.currentBubble, "with no bubble of its own")
    }

    func testThreadsYouNeverWroteInAndTheAppsOwnAreLeftAlone() async {
        backend.origins["launched"] = ThreadOrigin(title: "Work", projectPath: nil, startedBy: .thread("main"))
        await turn("launched", run: 1, openedBy: .agent("main"), says: report) { $0.startedByAgent = true }
        await turn("launched", run: 2, openedBy: .note(of: "x"), says: report) { $0.startedByAgent = true }
        await turn("delegated", run: 1, openedBy: .you, says: report) { $0.isDelegated = true }
        await turn("test", run: 1, openedBy: .you, says: report) { $0.title = "Shades test: ask" }
        await turn("router", run: 1, openedBy: .you, says: report, in: ["/shades/router"])
        XCTAssertEqual(waiting, [])
        XCTAssertEqual(sorts, 0)
        XCTAssertFalse(backend.sent.contains { $0.mode == .forward }, "and no launcher is told")

        await turn("launched", run: 3, openedBy: .you, says: report) { $0.startedByAgent = true }
        XCTAssertEqual(waiting.map(\.threadID), ["launched"], "until you write in it")
        XCTAssertEqual(sorts, 1)
    }

    func testAnAnswerToAnotherAgentIsntPutToYou() async {
        backend.origins["other"] = ThreadOrigin(title: "Other", projectPath: nil, startedBy: .person)
        await turn(run: 1, openedBy: .you, says: "All done.")
        await turn(run: 2, openedBy: .agent("other"), says: report)
        XCTAssertEqual(waiting, [])
        XCTAssertFalse(backend.sent.contains { $0.mode == .forward }, "and the app passes nothing on for a thread no kitten owns")
    }

    func testAQuestionYouAnsweredBeforeItWasReadNeverComes() async {
        await turn("seen", run: 1, openedBy: .you, says: "Fine.")
        clock = clock.addingTimeInterval(60)
        backend.runs["seen"]?.append(EndedRun(id: "seen-2", report: report, endedAt: clock))
        await turn("seen", run: 3, openedBy: .you, says: "Building both.")
        XCTAssertEqual(waiting, [])
    }

    func testAFailedRunFilesNothing() async {
        await turn(run: 1, openedBy: .you, says: report, status: .failed)
        XCTAssertEqual(controller.inbox.entries, [], "its bubble already says so")
    }

    func testYourReplyGoesToThatThreadAndNowhereElse() async throws {
        await turn(run: 1, openedBy: .you, says: report)
        await turn("second", run: 1, openedBy: .you, says: report)
        let row = try XCTUnwrap(waiting.first { $0.threadID == "mine" })
        backend.listed = Array(listed.values)
        _ = controller.channels.open(threads: Array(listed.values))
        controller.messagesAction(.send("Both in one view", to: .thread(id: "mine", title: row.threadTitle, report: row.id), shownIn: .shades))
        await controller.forwardTask?.value
        let sent = backend.sent.filter { $0.mode == .forward }
        XCTAssertEqual(sent.map(\.threadID), ["mine"])
        XCTAssertEqual(sent.first.flatMap { Prompts.ownWords(in: $0.prompt.text) }, "Both in one view")
        XCTAssertEqual(waiting.map(\.threadID), ["second"])
        XCTAssertEqual(controller.channels.messages(in: "mine").map(\.isSending), [false], "its own words in T3 are never read here, so nothing else says it arrived")
        controller.channels.close()
    }

    private func book(catsWork: Set<String> = []) async -> ChannelBook {
        await turn(run: 1, openedBy: .you, says: report)
        return ChannelBook.build(
            kittens: [steve], threads: Array(listed.values), transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false,
            waiting: controller.waiting, catsWork: catsWork
        )
    }

    func testItsCardIsNamedForTheThreadAndEachOfItsButtonsWorks() async throws {
        let book = await book()
        let row = try XCTUnwrap(waiting.first)
        let view = ChannelsView(frame: NSRect(x: 0, y: 0, width: 1100, height: 640))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        var did: [MessagesAction] = []
        var opened: [String] = []
        view.onAction = { did.append($0) }
        view.onOpenThread = { opened.append($0) }
        view.show(book)
        view.select(.activity)
        view.layoutSubtreeIfNeeded()
        let card = try XCTUnwrap(descendants(of: view).compactMap { $0 as? CardRowView }.first)
        XCTAssertTrue(card.accessibilityLabel()?.contains("Connect my notes") == true)
        XCTAssertEqual(card.buttons.compactMap { $0.accessibilityLabel() }, ["Reply", "Done", CatWords.openInT3])
        did = []
        try Press.click(card.buttons[1])
        XCTAssertEqual(did, [.inbox(.done(id: row.id))])
        try Press.click(card.buttons[2])
        XCTAssertEqual(opened, ["mine"])
        try Press.click(card.buttons[0])
        view.layoutSubtreeIfNeeded()
        let targets = descendants(of: view).compactMap { ($0 as? ChannelPane)?.composer.target }
        XCTAssertTrue(targets.contains(.thread(id: "mine", title: "Connect my notes", report: row.id)), "its box is open on that thread, about that row")
        XCTAssertEqual(ChannelRows.thread("mine", in: book), [.report(row)], "beside Shades, the box is under the question it answers")
    }

    private func descendants(of view: NSView) -> [NSView] { view.subviews.flatMap { [$0] + descendants(of: $0) } }

    func testOnYourPhoneItsCardTakesAReplyAndOpensItsThread() async throws {
        let book = await book()
        let row = try XCTUnwrap(waiting.first)
        let shown = PhoneView(PhonePlace("activity", in: book), in: book, now: clock, t3: "env")
        let card = try XCTUnwrap(shown.rows.first { $0.id == row.id })
        XCTAssertEqual(card.title, "Connect my notes")
        XCTAssertEqual(card.text, row.text)
        XCTAssertEqual(card.t3, "/env/mine")
        let box = PhonePlace(try XCTUnwrap(card.open), in: book)
        XCTAssertEqual(box.target, .thread(id: "mine", title: "Connect my notes", report: row.id))
    }

    func testAQuestionInWorkTheCatStartedStaysOnYourMac() async throws {
        let book = await book(catsWork: ["mine"])
        let row = try XCTUnwrap(waiting.first)
        let shown = PhoneView(PhonePlace("activity", in: book), in: book, now: clock, t3: "env")
        let card = try XCTUnwrap(shown.rows.first { $0.id == row.id })
        XCTAssertEqual(card.text, CatWords.decisionIsOnMac)
        XCTAssertNotEqual(card.title, row.threadTitle)
        XCTAssertNil(card.t3)
        XCTAssertNil(PhonePlace(PhonePlace.reply(to: row), in: book).target, "what you asked the cat can be about your screen")
    }

    func testAKittensQuestionHandedToYourOwnThreadIsntAskedTwice() async throws {
        backend.origins["worker"] = ThreadOrigin(title: "Steve: Layout", projectPath: steve.folder, startedBy: .thread("mine"))
        backend.said["worker"] = [Exchange(id: "launch", asker: .agent(threadID: "mine"), askedAt: clock, ask: "Lay it out.")]
        await turn(run: 1, openedBy: .you, says: "Started a worker.")
        await turn("worker", run: 1, openedBy: .nothing, says: report, in: [steve.folder]) {
            $0.startedByAgent = true
            $0.title = "Steve: Layout"
        }
        XCTAssertEqual(waiting, [], "its launcher hears first")
        await turn(run: 2, openedBy: .note(of: "worker"), says: report)
        XCTAssertEqual(waiting.map(\.threadID), ["mine"], "your own thread asks you, so the worker's row isn't there too")
    }
}
