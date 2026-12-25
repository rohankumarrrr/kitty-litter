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
    private let scratch = NSTemporaryDirectory()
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
        XCTAssertEqual(controller.inbox.entries.filter { $0.saidInBubble != true }.count, 1, "only the decision, besides what its bubbles said")
        XCTAssertEqual(controller.inbox.entries.filter(\.needsYou).count, 1)

        await turn(run: 8, openedBy: .you, says: "Building both.")
        XCTAssertEqual(waiting, [])
        XCTAssertEqual(controller.inbox.record.visits.map(\.exit), [.replied])
        XCTAssertEqual(sorts, 7, "one call for each run with something to say, and none for the silent one")
        XCTAssertFalse(backend.sent.contains { $0.mode == .forward }, "and no other thread is told anything")
    }

    func testTheRowYouAnsweredStopsWaitingToHearBackOnceYourThreadAnswers() async throws {
        await turn(run: 1, openedBy: .you, says: report)
        let shipped = try XCTUnwrap(waiting.first)
        await turn(run: 2, openedBy: .you, says: "Built the list, and it's live.")
        XCTAssertEqual(waiting, [])
        XCTAssertNil(controller.inbox.entries.first { $0.id == shipped.id }, "what shipped replaces the decision you answered")
        XCTAssertEqual(controller.inbox.entries.filter { $0.repliedAt != nil }, [], "nothing still says it's waiting to hear back")

        await turn(run: 3, openedBy: .you, says: report)
        let noted = try XCTUnwrap(waiting.first)
        backend.replyTo = { prompt in
            prompt.text.hasPrefix("Below is the final report") ? [.finished(fullText: "NOTE: The list reads best on a phone.")] : nil
        }
        await turn(run: 4, openedBy: .you, says: "The list reads best on a phone, so I'd start there.")
        let answered = try XCTUnwrap(controller.inbox.entries.first { $0.id == noted.id }, "the answer goes under the row you asked on")
        XCTAssertEqual(answered.answer, "The list reads best on a phone.")
        XCTAssertNil(answered.repliedAt)
        XCTAssertEqual(waiting, [], "and what the bubble said never waits on you")
    }

    func testAThreadInAPrivateFolderIsNeverSentToAModel() async throws {
        let long = report + String(repeating: " More about the options, so it isn't short.", count: 30)
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("private-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        let worktree = home.appendingPathComponent("elsewhere")
        try FileManager.default.createDirectory(at: worktree.appendingPathComponent("app"), withIntermediateDirectories: true)
        try Data("gitdir: /code/secret/.git/worktrees/elsewhere\n".utf8).write(to: worktree.appendingPathComponent(".git"))
        let near = home.appendingPathComponent("secrets")
        try FileManager.default.createDirectory(at: near, withIntermediateDirectories: true)
        settings.privateFolders = PrivateFolders(["/code/secret", home.path + "/secret"])
        controller = makeController()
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
        await turn("near", run: 1, openedBy: .you, says: long, in: [near.path])
        XCTAssertEqual(waiting.map(\.threadID), ["near"], "a folder that only starts the same isn't private")
    }

    func testAKittensThreadGivesItsWordsOnlyFromAFolderThatCanBeTold() async throws {
        let long = "SHIPPED ZEBRA. " + String(repeating: "More about it, so it isn't short. ", count: 30)
        await turn("here", run: 1, openedBy: .you, says: long, in: [scratch]) { $0.title = "Steve: Here" }
        XCTAssertNotEqual(leaks("ZEBRA"), [], "in a folder that's there")
        for (id, folders) in [("gone", ["/no/such/folder"]), ("nowhere", [])] {
            let before = toAModel.count
            await turn(id, run: 1, openedBy: .you, says: long, in: folders) { $0.title = "Steve: Elsewhere" }
            XCTAssertEqual(toAModel.count, before, id)
        }
    }

    func testAListThatCantBeReadHoldsEveryThreadsWordsBack() async throws {
        let long = "The buyer is ZEBRA. " + String(repeating: "More about it, so it isn't short. ", count: 30)
        settings.privateFolders = .unreadable
        controller = makeController()
        await turn("mine", run: 1, openedBy: .you, says: long)
        await turn("steves", run: 1, openedBy: .you, says: long, in: [scratch]) { $0.title = "Steve: Work" }
        backend.projects["/shades/router"] = "project-router"
        await controller.beginAsk()
        stage.type("how is it going?")
        await controller.replyTask?.value
        await settleAll()
        XCTAssertTrue(toAModel.contains { $0.prompt.projectID == "project-router" })
        XCTAssertEqual(leaks("ZEBRA"), [])
        XCTAssertNil(controller.inbox.yourThreadsSince, "and none of yours is read for what waits on you")
        stage.isChannelsOnSettingsOrCustomSection = false
        controller.channelsPressed(selecting: .channel(.of(steve)))
        XCTAssertFalse(controller.mayCaptureChannelsWindow())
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
        XCTAssertEqual(controller.channels.messages(in: "mine").last?.text, "Both in one view")
        XCTAssertTrue(controller.channels.messages(in: "mine").allSatisfy { !$0.isSending }, "your reply settled once sent")
        let currentBook = controller.channels.open(threads: Array(listed.values))
        XCTAssertEqual(currentBook.channel(.shades)?.posts, [], "it stays out of channels")
        XCTAssertEqual(currentBook.channel(.of(steve))?.posts, [])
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
        let card = try XCTUnwrap(view.activityPage.allBoardRows.first)
        XCTAssertTrue(card.accessibilityLabel()?.contains("Connect my notes") == true)
        XCTAssertEqual(card.buttons.compactMap { $0.accessibilityLabel() }, ["Done", "Reply"])
        did = []
        try Press.click(card.buttons[0])
        XCTAssertEqual(did, [.inbox(.done(id: row.id))])
        let overflow = try XCTUnwrap(card.overflowButton)
        try Press.click(overflow)
        let menu = try XCTUnwrap(card.openMenu)
        guard case .action(let viewThreadAction) = menu.entries.first else {
            return XCTFail("expected View thread in overflow menu")
        }
        XCTAssertEqual(viewThreadAction.title, CatWords.viewThread)
        menu.dismiss()
        viewThreadAction.run?()
        XCTAssertEqual(opened, [], "View thread opens inside The Kitty Litter, not T3")
        XCTAssertEqual(view.selection, .thread("mine", in: .activity))
        view.closeThread()
        view.layoutSubtreeIfNeeded()
        let returnedCard = try XCTUnwrap(view.activityPage.allBoardRows.first)
        try Press.click(returnedCard.buttons[1])
        view.layoutSubtreeIfNeeded()
        let targets = descendants(of: view).compactMap { ($0 as? ChannelPane)?.composer.target }
        XCTAssertTrue(targets.contains(.thread(id: "mine", title: "Connect my notes", report: row.id)), "its box is open on that thread, about that row")
        XCTAssertEqual(ChannelRows.thread("mine", in: book), [.report(row)], "beside Shades, the box is under the question it answers")
        XCTAssertEqual(opened, [])
    }

    private func descendants(of view: NSView) -> [NSView] { view.subviews.flatMap { [$0] + descendants(of: $0) } }

    func testOnYourPhoneItsCardTakesAReplyAndOpensItsThread() async throws {
        let book = await book()
        let row = try XCTUnwrap(waiting.first)
        let shown = PhoneView(PhonePlace("activity", in: book), in: book, now: clock, t3: [.mac: "env"])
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
        let shown = PhoneView(PhonePlace("activity", in: book), in: book, now: clock, t3: [.mac: "env"])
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

    private func leaks(_ secret: String) -> [String] {
        toAModel.filter { $0.prompt.text.contains(secret) || $0.prompt.title?.contains(secret) == true }
            .map { "\($0.prompt.model.provider)/\($0.prompt.model.model) title=\($0.prompt.title ?? "-") text has the secret=\($0.prompt.text.contains(secret))" }
    }

    private func settleAll() async {
        await settle()
        for task in controller.changeFiling.values { await task.value }
        await settle()
    }

    private func git(_ arguments: String..., in folder: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-c", "user.name=a", "-c", "user.email=a@example.com"] + arguments
        process.currentDirectoryURL = folder
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "git \(arguments)")
    }

    func testARequestCardFromAPrivateFolderIsLookedIntoByNobody() async {
        let said = "Ready.\n\n```shades-request\n{\"ask\": \"Send ZEBRA to the buyer.\", \"why\": \"ZEBRA is signed.\"}\n```"
        await turn("named", run: 1, openedBy: .you, says: said, in: ["/code/secret"]) { $0.title = "Steve: Work" }
        await settleAll()
        XCTAssertEqual(leaks("ZEBRA"), [])
    }

    func testAnEarlierRunInAPrivateFolderIsntSentEither() async {
        backend.origins["other"] = ThreadOrigin(title: "Other", projectPath: nil, startedBy: .person)
        let name: (inout AgentThread) -> Void = { $0.title = "Steve: Work" }
        await turn("named", run: 1, openedBy: .you, says: "Started.", in: ["/code/secret"], change: name)
        clock = clock.addingTimeInterval(60)
        backend.said["named", default: []].append(Exchange(id: "named-2", asker: .you, askedAt: clock.addingTimeInterval(-11), ask: "Go on.", reply: "x", opensRun: "named-2"))
        backend.runs["named"]?.append(EndedRun(id: "named-2", report: "Merge pull request ZEBRA? Its tests pass.", startedAt: clock.addingTimeInterval(-10), endedAt: clock))
        await turn("named", run: 3, openedBy: .agent("other"), says: "Noted.", in: ["/code/secret"], change: name)
        await settleAll()
        XCTAssertEqual(leaks("ZEBRA"), [])
    }

    func testAskingTheCatSomethingSendsNoneOfAPrivateThreadsReport() async {
        await turn("mine", run: 1, openedBy: .you, says: "The buyer is ZEBRA. " + String(repeating: "More about it here. ", count: 40), in: ["/code/secret"])
        XCTAssertEqual(leaks("ZEBRA"), [], "before asking")
        backend.projects["/shades/router"] = "project-router"
        await controller.beginAsk()
        stage.type("what's the weather?")
        await controller.replyTask?.value
        await settleAll()
        XCTAssertTrue(toAModel.contains { $0.prompt.projectID == "project-router" })
        XCTAssertEqual(leaks("ZEBRA"), [])
    }

    func testEveryWayGitLinksAFolderToAPrivateOneCounts() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("adversary-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        let make = { (name: String) -> URL in
            let url = home.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }
        let secret = try make("secret"), library = try make("library"), bare = try make("bare"), outside = try make("outside"), gitDirs = try make("gitdirs")
        try git("init", "-q", in: secret)
        try git("commit", "-q", "--allow-empty", "-m", "x", in: secret)
        try git("init", "-q", in: library)
        try git("commit", "-q", "--allow-empty", "-m", "x", in: library)
        try git("-c", "protocol.file.allow=always", "submodule", "add", "-q", library.path, "lib", in: secret)
        try git("commit", "-q", "-m", "lib", in: secret)

        try git("worktree", "add", "-q", outside.appendingPathComponent("plain").path, in: secret)
        try git("init", "-q", "vendor/nested", in: outside.appendingPathComponent("plain"))
        try git("worktree", "add", "-q", outside.appendingPathComponent("of-submodule").path, in: secret.appendingPathComponent("lib"))
        try git("worktree", "add", "-q", outside.appendingPathComponent("removed").path, in: secret)
        try git("clone", "-q", "--bare", secret.path, ".bare", in: bare)
        try git("worktree", "add", "-q", outside.appendingPathComponent("of-bare").path, "-b", "ofbare", in: bare.appendingPathComponent(".bare"))
        let separate = try make("separate")
        try git("init", "-q", "--separate-git-dir", gitDirs.appendingPathComponent("sep").path, in: separate)
        try git("commit", "-q", "--allow-empty", "-m", "x", in: separate)
        try git("worktree", "add", "-q", outside.appendingPathComponent("of-separate").path, in: separate)
        try git("worktree", "add", "-q", outside.appendingPathComponent("linked").path, in: secret)
        try git("worktree", "remove", "--force", outside.appendingPathComponent("removed").path, in: secret)

        settings.privateFolders = PrivateFolders([secret.path, bare.path, separate.path])
        controller = makeController()
        let places = ["plain", "plain/vendor/nested", "of-submodule", "of-bare", "of-separate", "removed"]
        var read: [String] = []
        for (index, place) in places.enumerated() {
            let before = sorts
            await turn("w\(index)", run: 1, openedBy: .you, says: report, in: [outside.appendingPathComponent(place).path])
            if sorts > before { read.append(place) }
        }
        XCTAssertEqual(read, [])
    }

    func testWithTheModelOutNothingIsTakenForADecisionAndItsReadAgainLater() async {
        backend.origins["other"] = ThreadOrigin(title: "Other", projectPath: nil, startedBy: .person)
        await turn("mine", run: 1, openedBy: .you, says: "Started.")
        backend.replyTo = { _ in [.failed(message: "The model is out.")] }
        clock = clock.addingTimeInterval(60)
        backend.said["mine", default: []].append(Exchange(id: "mine-2", asker: .you, askedAt: clock.addingTimeInterval(-11), ask: "Go on.", reply: "x", opensRun: "mine-2"))
        backend.runs["mine"]?.append(EndedRun(id: "mine-2", report: "It's all merged and live. Nothing is left to do.", startedAt: clock.addingTimeInterval(-10), endedAt: clock))
        await turn("mine", run: 3, openedBy: .agent("other"), says: "Noted.")
        await settleAll()
        XCTAssertEqual(waiting, [], "it asked nothing")
    }

    func testTakingAFolderOffTheListBringsNothingOldBack() async throws {
        for index in 0..<12 { await turn("old\(index)", run: 1, openedBy: .you, says: report, in: ["/code/secret"]) }
        controller.keepInbox()
        clock = clock.addingTimeInterval(30 * 24 * 3600)
        settings.privateFolders = PrivateFolders([])
        controller = makeController(inbox: try XCTUnwrap(savedInbox))
        show()
        await settleAll()
        XCTAssertEqual(waiting.count, 0)
    }

    func testItsBubbleStillHasItsReportWhenItsMessagesCantBeRead() async {
        backend.unreadableTranscripts = ["mine"]
        await turn("mine", run: 1, openedBy: .you, says: "It's live.")
        await settleAll()
        guard case .notice(_, let text, _, _)? = controller.currentBubble else { return XCTFail("no bubble") }
        XCTAssertEqual(text, "It's live.")
    }

    func testAMessageFromTheThreadThatLaunchedItLeavesTheRow() async {
        backend.origins["launched"] = ThreadOrigin(title: "Work", projectPath: nil, startedBy: .thread("main"))
        backend.origins["main"] = ThreadOrigin(title: "Main", projectPath: nil, startedBy: .person)
        controller.inbox.startedForYou("main", at: clock)
        let byAgent: (inout AgentThread) -> Void = { $0.startedByAgent = true }
        await turn("launched", run: 1, openedBy: .agent("main"), says: "Started.", change: byAgent)
        await turn("launched", run: 2, openedBy: .you, says: report, change: byAgent)
        XCTAssertEqual(waiting.map(\.threadID), ["launched"])
        await turn("launched", run: 3, openedBy: .agent("main"), says: "Noted, nothing new.", change: byAgent)
        XCTAssertEqual(waiting.map(\.threadID), ["launched"], "you never answered")
    }

    func testAQuestionFromWhileTheAppWasOffIsReadHoweverLongThatWas() async throws {
        controller.keepInbox()
        backend.origins["helper"] = ThreadOrigin(title: "Read the notes", projectPath: nil, startedBy: .thread("mine"))
        let asked = clock.addingTimeInterval(3600)
        let noted = asked.addingTimeInterval(300)
        backend.said["mine"] = [
            Exchange(id: "mine-1", asker: .you, askedAt: asked.addingTimeInterval(-20), ask: "Look.", reply: report, opensRun: "mine-1"),
            Exchange(id: "mine-2", asker: .agent(threadID: "helper"), askedAt: noted.addingTimeInterval(-20), ask: "Done.", reply: "Noted.", opensRun: "mine-2"),
        ]
        backend.runs["mine"] = [EndedRun(id: "mine-1", report: report, startedAt: asked.addingTimeInterval(-10), endedAt: asked), EndedRun(id: "mine-2", report: "Noted.", startedAt: noted.addingTimeInterval(-10), endedAt: noted)]
        backend.reports["mine"] = "Noted."
        for hours in [2.0, 48.0] {
            let saved = try XCTUnwrap(savedInbox)
            let start = clock
            clock = noted
            listed = ["mine": thread("mine", run: 2, .completed, folders: [scratch])]
            clock = asked.addingTimeInterval(hours * 3600)
            controller = makeController(inbox: saved)
            show()
            await settleAll()
            XCTAssertEqual(waiting.map(\.threadID), ["mine"], "after \(hours) hours")
            controller = makeController(inbox: saved)
            clock = start
            savedInbox = saved
        }
    }

    func testTwoNotesFromTheAppThatLandTogetherLeaveTheRow() async {
        for worker in ["w1", "w2"] {
            backend.origins[worker] = ThreadOrigin(title: "Steve: \(worker)", projectPath: steve.folder, startedBy: .thread("mine"))
            backend.said[worker] = [Exchange(id: "launch-\(worker)", asker: .agent(threadID: "mine"), askedAt: clock, ask: "Go.")]
        }
        await turn(run: 1, openedBy: .you, says: report)
        XCTAssertEqual(waiting.map(\.threadID), ["mine"])
        var notes: [Date] = []
        for worker in ["w1", "w2"] {
            await turn(worker, run: 1, openedBy: .nothing, says: "Finished \(worker).", in: [steve.folder]) {
                $0.startedByAgent = true
                $0.title = "Steve: \(worker)"
            }
            notes.append(clock)
        }
        for (index, at) in notes.enumerated() {
            listed["mine"]?.lastWordsFromYouAt = at
            listed["mine"]?.lastMessageAt = at
            show()
            await settle()
        }
        XCTAssertEqual(waiting.map(\.threadID), ["mine"], "you never answered")
    }

    func testAKittensArchivedLaunchersAnswerIsStillRead() async {
        var asked = 0
        backend.replyTo = { [unowned self] prompt in
            if prompt.text.contains("I answered it myself") { asked += 1; return [.finished(fullText: "HANDLED")] }
            return prompt.text.hasPrefix("Below is the final report") ? [.finished(fullText: self.decision)] : nil
        }
        backend.origins["boss"] = ThreadOrigin(title: "Steve: Boss", projectPath: steve.folder, startedBy: .person)
        backend.origins["worker"] = ThreadOrigin(title: "Steve: Layout", projectPath: steve.folder, startedBy: .thread("boss"))
        backend.said["worker"] = [Exchange(id: "launch", asker: .agent(threadID: "boss"), askedAt: clock, ask: "Lay it out.")]
        var boss = thread("boss", run: 1, .running, folders: [steve.folder])
        boss.title = "Steve: Boss"
        listed["boss"] = boss
        await turn("worker", run: 1, openedBy: .nothing, says: report, in: [steve.folder]) {
            $0.startedByAgent = true
            $0.title = "Steve: Layout"
        }
        backend.said["boss", default: []].append(Exchange(id: "boss-2", asker: .you, askedAt: clock.addingTimeInterval(1), reply: "I answered it myself: the list first.", passesOnReportOf: "worker", opensRun: "boss-2"))
        listed["boss"] = nil
        clock = clock.addingTimeInterval(700)
        show()
        await settleAll()
        XCTAssertEqual(waiting, [], "its launcher dealt with it")
    }
}
