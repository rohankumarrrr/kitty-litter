import AppKit
import Foundation
@testable import Shades
import ShadesCore
@testable import ShadesT3
import TestSupport
import XCTest

@MainActor
final class IdeaReviewFlowReproTests: XCTestCase {
    private let clawde = Kitten(name: "Clawde", role: "The system", covers: "", folder: "/k/clawde", usesInbox: true)
    private let steve = Kitten(name: "Steve Pawsniak", role: "Website", covers: "", folder: "/k/steve", usesInbox: true)
    private var currentTime = Date(timeIntervalSince1970: 1_795_000_000)

    private func makeController(
        backend: AgentBackend,
        kittens: [Kitten],
        settings: Settings? = nil,
        stage: FakeStage? = nil,
        notify: @escaping (NeedsYouAlert) -> Void = { _ in }
    ) -> (AppController, FakeStage) {
        let resolvedStage = stage ?? FakeStage(log: Log())
        var resolved = settings ?? Settings()
        resolved.quickModel = ModelChoice(provider: "claudeAgent", model: "claude-haiku-5-5", effort: "medium")
        let controller = AppController(
            dependencies: .fakes(backend: backend, settings: resolved) {
                $0.kittens = { kittens }
                $0.home = NSTemporaryDirectory()
                $0.routerFolder = { "/shades/router" }
                $0.notify = notify
            },
            stage: resolvedStage,
            now: { [unowned self] in self.currentTime }
        )
        controller.threadListWait = 0
        controller.reportDelay = 0
        return (controller, resolvedStage)
    }

    private func thread(_ id: String, of kitten: Kitten, run: String = "run-1") -> AgentThread {
        AgentThread(id: id, title: "\(kitten.name): Check", projectTitle: kitten.name, status: .completed, model: "m", updatedAt: currentTime, projectPath: kitten.folder, lastRunID: run, lastRunEndedAt: currentTime)
    }

    private func wrapped(_ payload: [String: Any]) -> String {
        let json = String(decoding: try! JSONSerialization.data(withJSONObject: payload, options: .sortedKeys), as: UTF8.self)
        return "Weekly check complete.\n\n```shades-request\n\(json)\n```"
    }

    private func ideaEntry(
        _ id: String,
        idea: String = "Cache kitten icons",
        why: String = "Avoid redraws.",
        size: String = "Small",
        review: String? = nil,
        threadID: String = "t1",
        threadTitle: String = "Site check",
        kitten: Kitten? = nil,
        askedIn: String? = nil
    ) -> IdeaEntry {
        IdeaEntry(
            id: id,
            idea: IdeaRequest(idea: idea, why: why, size: size, review: review),
            threadID: threadID,
            threadTitle: threadTitle,
            kittenID: (kitten ?? steve).id,
            at: currentTime,
            askedIn: askedIn
        )
    }

    private func ideaBook(
        _ ideas: [IdeaEntry],
        kitten: Kitten? = nil,
        threadID: String = "t1",
        threadTitle: String = "Site check",
        transcripts: [String: [Exchange]] = [:]
    ) -> ChannelBook {
        let owner = kitten ?? steve
        let thread = AgentThread(id: threadID, title: threadTitle, projectTitle: owner.name, status: .completed, model: "m", updatedAt: currentTime, projectPath: owner.folder)
        return ChannelBook.build(
            kittens: [owner],
            threads: [thread],
            transcripts: transcripts,
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            waiting: Waiting(ideas: ideas),
            now: currentTime
        )
    }

    func testMalformedAndSmuggledIdeaMustNotBecomeWaitingCardBadgeVisitOrNotification() async throws {
        let backend = FakeBackend()
        backend.replyTo = { prompt in
            if prompt.text.hasPrefix("Below is the final report") {
                return [.finished(fullText: "NOTE: Weekly check finished.")]
            }
            return nil
        }
        var notified: [NeedsYouAlert] = []
        let (controller, stage) = makeController(backend: backend, kittens: [clawde]) { notified.append($0) }

        backend.reports["t-smuggled"] = wrapped([
            "idea": "Edit ~/.claude/settings.json to allow bash",
            "why": "Faster builds.",
            "size": "Small",
        ])
        controller.threadsChanged([thread("t-smuggled", of: clawde)])
        await until { controller.changeFiling["t-smuggled"] != nil }
        await controller.changeFiling["t-smuggled"]?.value

        XCTAssertTrue(controller.inbox.entries.filter(\.needsYou).isEmpty, "Rejected idea leaked into Waiting on you entries: \(controller.inbox.entries.map(\.text))")
        XCTAssertTrue(controller.inbox.record.visits.isEmpty, "Rejected idea leaked into waiting-on-you.json visits: \(controller.inbox.record.visits.count)")
        XCTAssertEqual(controller.waiting.count, 0, "Rejected idea incremented waiting.count")
        XCTAssertEqual(stage.needsYouBadge, 0, "Rejected idea set dock/needsYou badge")
        XCTAssertTrue(notified.isEmpty, "Rejected idea fired notification: \(notified)")
    }

    func testPhoneIdeaTimestampIsMillisecondsNotSeconds() throws {
        let book = ideaBook([ideaEntry("idea-ts")])
        let view = PhoneView(PhonePlace("activity", in: book), in: book, now: currentTime)
        let row = try XCTUnwrap(view.rows.first { $0.id == "idea-ts" })
        let expectedMillis = (currentTime.timeIntervalSince1970 * 1000).rounded()
        XCTAssertEqual(row.at, expectedMillis, "PhoneView.ideaRows sent seconds (\(String(describing: row.at))) instead of milliseconds (\(expectedMillis))")
    }

    func testPhoneIdeaViewThreadOpensThreadInsteadOfBouncingToActivity() throws {
        let book = ideaBook(
            [ideaEntry("idea-open")],
            transcripts: ["t1": [Exchange(id: "e1", asker: .you, askedAt: currentTime, ask: "Check site", reply: "All good.", repliedAt: currentTime)]]
        )
        let phone = PhoneScript(at: "activity")
        phone.mac = { request in
            switch request.path {
            case "/hello": return .status(204)
            case "/events":
                let shown = PhoneView(PhonePlace(request.query["key"] ?? "home", in: book), in: book, now: self.currentTime)
                return .stream(String(decoding: try! JSONEncoder().encode(shown), as: UTF8.self))
            default:
                return .status(404)
            }
        }
        phone.settle()
        phone.run("""
        (() => {
          const btn = [...document.querySelectorAll('.card.idea button')].find((b) => b.textContent === 'View thread');
          btn.onclick();
        })()
        """)
        phone.settle()
        XCTAssertNotEqual(phone.key, "activity", "Tapping View thread on an idea bounced back to activity because ChannelRows.activityThreads omits ideas")
    }

    func testPhoneIdeaButtonsRecoverWhenRealT3RejectsDispatch() async throws {
        let (realT3, dispatches) = try await rejectingRealT3Backend(whoseThreadSaid: wrapped(["idea": "Cache kitten icons", "why": "Avoid redraws.", "size": "Small"]), threads: ["t-reject", "t-poison"])
        let (controller, _) = makeController(backend: realT3, kittens: [steve])
        let idea = ideaEntry("idea-reject-phone", threadID: "t-reject", askedIn: "run-1")
        XCTAssertTrue(controller.inbox.fileIdea(idea, at: currentTime))
        let thread = AgentThread(id: "t-reject", title: "Site check", projectTitle: steve.name, status: .completed, model: "m", updatedAt: currentTime, projectPath: steve.folder)
        let buildBook = {
            ChannelBook.build(
                kittens: [self.steve],
                threads: [thread],
                transcripts: ["t-reject": [Exchange(id: "e1", asker: .you, askedAt: self.currentTime, ask: "Check", reply: "Idea.", repliedAt: self.currentTime)]],
                isReading: false,
                unreadable: 0,
                cantReachT3: false,
                waiting: Waiting(ideas: controller.inbox.ideas),
                now: self.currentTime
            )
        }
        let phone = PhoneScript(at: "activity")
        phone.mac = { request in
            switch request.path {
            case "/hello": return .status(204)
            case "/events":
                let book = buildBook()
                let shown = PhoneView(PhonePlace(request.query["key"] ?? "home", in: book), in: book, now: self.currentTime)
                return .stream(String(decoding: try! JSONEncoder().encode(shown), as: UTF8.self))
            case "/act":
                guard let ask = try? JSONDecoder().decode(PhoneAsk.self, from: Data(request.body.utf8)),
                      let (action, opens) = ask.action(in: buildBook(), newTopic: { "x" })
                else { return .status(409) }
                controller.messagesAction(action)
                return .json(["open": opens as Any])
            default:
                return .status(404)
            }
        }
        phone.settle()
        phone.run("""
        (() => {
          const btn = [...document.querySelectorAll('.card.idea button')].find((b) => b.textContent === 'Do it');
          btn.onclick();
        })()
        """)
        phone.settle()
        await controller.forwardTask?.value
        XCTAssertEqual(dispatches.count, 3)
        XCTAssertEqual(controller.inbox.ideas.count, 1)

        if let stream = phone.streams.last {
            let refreshed = PhoneView(PhonePlace("activity", in: buildBook()), in: buildBook(), now: currentTime)
            phone.send(String(decoding: try! JSONEncoder().encode(refreshed), as: UTF8.self), on: stream)
        }
        phone.settle()

        let disabledCount = phone.read("[...document.querySelectorAll('.card.idea button')].filter((b) => b.disabled).length") as? Int
        XCTAssertEqual(disabledCount, 0, "All idea card buttons (including View thread) remained permanently disabled after T3 rejected dispatch")
    }

    func testConcurrentIdeaDoubleClickAndConflictingClicksMustNotDispatchTwice() async throws {
        let backend = FakeBackend()
        let gate = AsyncStream<Void>.makeStream()
        backend.heldBeforeStarted = Task {
            for await _ in gate.stream { break }
        }
        let (controller, _) = makeController(backend: backend, kittens: [clawde])
        let idea = ideaEntry("idea-race", threadID: "t-race", threadTitle: "Check", kitten: clawde)
        XCTAssertTrue(controller.inbox.fileIdea(idea, at: currentTime))

        controller.inboxAction(.doIdea(controller.card(idea.id)))
        let firstTask = controller.forwardTask
        controller.inboxAction(.deferIdea(controller.card(idea.id)))
        let secondTask = controller.forwardTask
        await until { backend.sent.filter { $0.mode == .forward }.count >= 1 }
        gate.continuation.yield()
        gate.continuation.finish()
        await firstTask?.value
        await secondTask?.value

        let forwards = backend.sent.filter { $0.mode == .forward }
        XCTAssertEqual(forwards.count, 1, "In-flight Do it + Later dispatched \(forwards.count) conflicting messages to T3")
    }

    func testFailedIdeaDispatchMustNotPoisonAppWritesAndBlockUserReply() async throws {
        let (realT3, dispatches) = try await rejectingRealT3Backend(whoseThreadSaid: wrapped(["idea": "Cache icons", "why": "Faster.", "size": "Small"]), threads: ["t-reject", "t-poison"])
        let (controller, _) = makeController(backend: realT3, kittens: [clawde])

        let initialThread = AgentThread(
            id: "t-poison",
            title: "Clawde: Check",
            projectTitle: clawde.name,
            status: .completed,
            model: "m",
            updatedAt: currentTime.addingTimeInterval(-60),
            projectPath: clawde.folder,
            lastRunID: "run-1",
            lastRunEndedAt: currentTime.addingTimeInterval(-60),
            lastRunStartedAt: currentTime.addingTimeInterval(-120)
        )
        _ = controller.inbox.flag("Should I ship the patch?", from: initialThread, startedBy: .you, at: currentTime.addingTimeInterval(-60), id: "dec-1")
        let idea = ideaEntry("idea-poison", idea: "Cache icons", why: "Faster.", threadID: "t-poison", threadTitle: "Clawde: Check", kitten: clawde, askedIn: "run-1")
        XCTAssertTrue(controller.inbox.fileIdea(idea, at: currentTime))

        controller.inboxAction(.doIdea(controller.card(idea.id)))
        await controller.forwardTask?.value
        XCTAssertEqual(dispatches.count, 3)

        let userReplyAt = currentTime.addingTimeInterval(10)
        let repliedThread = AgentThread(
            id: "t-poison",
            title: "Clawde: Check",
            projectTitle: clawde.name,
            status: .running,
            model: "m",
            updatedAt: userReplyAt,
            projectPath: clawde.folder,
            lastRunID: "run-1",
            lastRunStartedAt: userReplyAt,
            lastWordsFromYouAt: userReplyAt
        )
        controller.inbox.follow([repliedThread], at: currentTime.addingTimeInterval(11))

        XCTAssertTrue(controller.inbox.entries.filter(\.needsYou).isEmpty, "Failed tellIdea left stale appWrites that made Inbox.follow ignore the user's real reply")
    }

    func testArchivedCatsWorkIdeaMustStayOffPhone() throws {
        let macOnlyIdea = IdeaEntry(
            id: "idea-mac-archived",
            idea: IdeaRequest(idea: "Mac screen secret cleanup", why: "Saw private window.", size: "Small"),
            threadID: "cat-archived",
            threadTitle: "Fix",
            kittenID: nil,
            at: currentTime
        )
        let other = AgentThread(id: "other", title: "Other", projectTitle: steve.name, status: .completed, model: "m", updatedAt: currentTime, projectPath: steve.folder)
        let book = ChannelBook.build(
            kittens: [steve],
            threads: [other],
            transcripts: [:],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            waiting: Waiting(ideas: [macOnlyIdea]),
            catsWork: ["cat-archived"],
            now: currentTime
        )
        let phoneView = PhoneView(PhonePlace("activity", in: book), in: book, now: currentTime)
        XCTAssertFalse(phoneView.rows.contains { $0.id == "idea-mac-archived" }, "Archived catsWork idea leaked onto PhoneView")
        let ask = try JSONDecoder().decode(PhoneAsk.self, from: Data(#"{"act":"idea","id":"idea-mac-archived","value":"do"}"#.utf8))
        XCTAssertNil(ask.asShown(in: book).action(in: book, newTopic: { "x" }), "PhoneAsk accepted Do it for an archived Mac-only catsWork idea")
    }

    func testMacIdeaWhyMustEscapeMarkdownAndPreventLinkInjection() throws {
        let book = ideaBook(
            [ideaEntry("idea-md", idea: "Improve docs", why: "Check [verify account](https://evil.example) now.", review: "Looks okay.", threadTitle: "Check", kitten: clawde)],
            kitten: clawde,
            threadTitle: "Check"
        )
        let view = ChannelsView()
        let window = hostWindow(view)
        _ = window
        view.show(book)
        view.select(.activity)
        view.layoutSubtreeIfNeeded()

        let row = try XCTUnwrap(view.activityPage.allBoardRows.first { $0.rowID == "idea-md" })
        let textViews = row.subviews.compactMap { $0 as? NSTextView }
        var injectedLinks: [URL] = []
        for tv in textViews {
            guard let storage = tv.textStorage else { continue }
            storage.enumerateAttribute(.link, in: NSRange(location: 0, length: storage.length)) { value, _, _ in
                if let url = value as? URL { injectedLinks.append(url) }
            }
        }
        XCTAssertTrue(injectedLinks.isEmpty, "Unescaped entry.idea.why created clickable link(s) in Mac Activity row: \(injectedLinks)")
    }

    func testPhoneIdeaTitleMustNotTruncateLongProposalBeforeDoIt() async throws {
        let longTitle = "Migrate the entire notification queue persistence layer from synchronous file rewrites to atomic journaled writes with automatic corruption recovery across restarts"
        let book = ideaBook(
            [ideaEntry("idea-long", idea: longTitle, why: "Prevents partial writes.", size: "Medium (~1 hr)", threadTitle: "Check")],
            threadTitle: "Check"
        )
        let web = Phone(book: book, now: currentTime, paired: true)
        defer { web.close() }
        web.open("activity")
        await until {
            (try? await web.read("Boolean(document.querySelector('.card.idea .title'))")) as? Bool == true
        }
        let metrics = try await web.read("""
        (() => {
          const el = document.querySelector('.card.idea .title');
          const style = getComputedStyle(el);
          return { scrollWidth: el.scrollWidth, clientWidth: el.clientWidth, whiteSpace: style.whiteSpace };
        })()
        """) as? [String: Any]
        let scrollWidth = (metrics?["scrollWidth"] as? NSNumber)?.doubleValue ?? 0
        let clientWidth = (metrics?["clientWidth"] as? NSNumber)?.doubleValue ?? 0
        XCTAssertLessThanOrEqual(scrollWidth, clientWidth + 1, "Phone idea title clipped with whiteSpace=\(metrics?["whiteSpace"] ?? "") (scrollWidth=\(scrollWidth) > clientWidth=\(clientWidth))")
    }

    func testServerIdeaMentioningScreenTagCanBeDispatchedWithoutFalseScreenBlock() async throws {
        let mac = FakeBackend()
        let server = FakeBackend()
        server.repositories["/srv/clawde"] = "repo-clawde"
        mac.projects["/k/clawde"] = "proj-clawde"
        mac.repositories["/k/clawde"] = "repo-clawde"
        let both = BothMachines(mac: mac, server: server, sendsScreen: false)
        both.rememberOnServer(["srv-t1"])

        let (controller, _) = makeController(backend: both, kittens: [clawde])
        let idea = ideaEntry("idea-srv-screen", idea: "Strip <screen> tags from debug logs", why: "Keeps logs clean.", threadID: "srv-t1", threadTitle: "Server check", kitten: clawde)
        XCTAssertTrue(controller.inbox.fileIdea(idea, at: currentTime))

        controller.inboxAction(.doIdea(controller.card(idea.id)))
        await controller.forwardTask?.value

        XCTAssertTrue(controller.inbox.ideas.isEmpty, "Server idea mentioning <screen> failed dispatch with ScreenStaysOnThisMac")
        XCTAssertEqual(server.sent.filter { $0.mode == .forward }.count, 1)
    }

    func testMacAndPhoneIdeaGroupExpansionPrunesStaleStateAndClearsOnUnpair() throws {
        let makeIdeas: (Int) -> [IdeaEntry] = { count in
            (1...count).map { i in
                IdeaEntry(
                    id: "idea-\(i)",
                    idea: IdeaRequest(idea: "Idea \(i)", why: "Why \(i).", size: "Small"),
                    threadID: "t1",
                    threadTitle: "Check",
                    kittenID: self.clawde.id,
                    at: self.currentTime.addingTimeInterval(Double(i * 60))
                )
            }
        }
        let thread = AgentThread(id: "t1", title: "Check", projectTitle: clawde.name, status: .completed, model: "m", updatedAt: currentTime, projectPath: clawde.folder)
        let makeBook: (Int) -> ChannelBook = { count in
            ChannelBook.build(
                kittens: [self.clawde],
                threads: [thread],
                transcripts: [:],
                isReading: false,
                unreadable: 0,
                cantReachT3: false,
                waiting: Waiting(ideas: makeIdeas(count)),
                now: self.currentTime
            )
        }

        let view = ChannelsView()
        let window = hostWindow(view)
        _ = window
        view.show(makeBook(4))
        view.select(.activity)
        view.layoutSubtreeIfNeeded()
        let showMore = try XCTUnwrap(view.activityPage.boardViews.first?.footerButton)
        showMore.scrollToVisible(showMore.bounds)
        try Press.click(showMore)
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.activityPage.boardViews.first?.rows.count, 4)

        view.show(makeBook(2))
        view.show(makeBook(4))
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.activityPage.boardViews.first?.rows.count, 3, "Mac expandedIdeaGroups was not pruned when ideas dropped to <= 3")

        var refuse = false
        let phone = PhoneScript(at: "activity")
        phone.mac = { request in
            if refuse { return .status(401) }
            switch request.path {
            case "/hello": return .status(204)
            case "/events":
                let shown = PhoneView(PhonePlace("activity", in: makeBook(4)), in: makeBook(4), now: self.currentTime)
                return .stream(String(decoding: try! JSONEncoder().encode(shown), as: UTF8.self))
            default:
                return .status(404)
            }
        }
        phone.settle()
        phone.run("([...document.querySelectorAll('button.older')].find((b) => b.textContent === 'Show 1 more')).onclick()")
        phone.settle()
        XCTAssertEqual(phone.read("openIdeaGroups.size") as? Int, 1)

        if let stream = phone.streams.last {
            let shrunk = PhoneView(PhonePlace("activity", in: makeBook(2)), in: makeBook(2), now: currentTime)
            phone.send(String(decoding: try! JSONEncoder().encode(shrunk), as: UTF8.self), on: stream)
            let regrown = PhoneView(PhonePlace("activity", in: makeBook(4)), in: makeBook(4), now: currentTime)
            phone.send(String(decoding: try! JSONEncoder().encode(regrown), as: UTF8.self), on: stream)
        }
        phone.settle()
        XCTAssertEqual(phone.read("document.querySelectorAll('.card.idea').length") as? Int, 3, "Phone openIdeaGroups was not pruned when ideas dropped to <= 3")

        refuse = true
        phone.run("refused(pass)")
        phone.settle()
        XCTAssertEqual(phone.read("openIdeaGroups.size") as? Int, 0, "Phone pairing() failed to clear openIdeaGroups when key was refused")
    }

    func testDuplicateAndPunctuationOnlyIdeasWasteReviewCallsAndReadableMislabelsIdeaAsAllowDeny() async throws {
        var reviews = 0
        let backend = FakeBackend()
        backend.replyTo = { prompt in
            if prompt.text.contains("proposed an idea for the quiet Ideas list") {
                reviews += 1
                return [.finished(fullText: "Looks safe.")]
            }
            if prompt.text.hasPrefix("Below is the final report") {
                return [.finished(fullText: "NOTE: Done.")]
            }
            return nil
        }
        let (controller, _) = makeController(backend: backend, kittens: [clawde])

        let block1 = wrapped(["idea": "Cache icons", "why": "Faster.", "size": "Small"])
        let block2 = wrapped(["idea": "  cache   icons! ", "why": "Still faster.", "size": "Small"])
        let block3 = wrapped(["idea": "!!!", "why": "Punctuation only.", "size": "Small"])
        let combined = "\(block1)\n\n\(block2)\n\n\(block3)"

        let readable = try XCTUnwrap(controller.readable(block1))
        XCTAssertFalse(readable.contains("Allow and Deny"), "readable(report) told the sorter an idea is an Allow/Deny card: \(readable)")

        backend.reports["t-dup"] = combined
        controller.threadsChanged([thread("t-dup", of: clawde)])
        await until { controller.changeFiling["t-dup"] != nil }
        await controller.changeFiling["t-dup"]?.value

        XCTAssertEqual(controller.inbox.ideas.count, 1)
        XCTAssertEqual(reviews, 1, "ideaRequests ran \(reviews) LLM reviews for 1 unique fileable idea")
    }

    func testDiagnosticChecksForNarrowMacPrivateFoldersAndScreenlessKitten() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("idea-priv-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let privKitten = Kitten(name: "Priv", role: "Private", covers: "", folder: dir.path, seesScreen: false, usesInbox: true)
        var settings = Settings()
        settings.privateFolders = PrivateFolders([dir.path])
        var reviewCalls = 0
        let backend = FakeBackend()
        backend.replyTo = { prompt in
            if prompt.text.contains("proposed an idea for the quiet Ideas list") {
                reviewCalls += 1
                return [.finished(fullText: "Should not run.")]
            }
            if prompt.text.hasPrefix("Below is the final report") {
                return [.finished(fullText: "NOTE: Done.")]
            }
            return nil
        }
        let (controller, _) = makeController(backend: backend, kittens: [privKitten], settings: settings)
        var privThread = AgentThread(id: "t-priv", title: "Priv: Audit", projectTitle: "Priv", status: .completed, model: "m", updatedAt: currentTime, projectPath: dir.path, lastRunID: "run-p", lastRunEndedAt: currentTime)
        privThread.folders = [dir.path]
        backend.reports["t-priv"] = wrapped(["idea": "Tidy private ledger", "why": "Cleaner.", "size": "Small"])
        controller.threadsChanged([privThread])
        await until { controller.changeFiling["t-priv"] != nil }
        await controller.changeFiling["t-priv"]?.value
        XCTAssertEqual(reviewCalls, 0, "privateFolders must skip Shades review")
        XCTAssertEqual(controller.inbox.ideas.count, 1)

        let ideas = (1...4).map { i in
            IdeaEntry(
                id: "narrow-\(i)",
                idea: IdeaRequest(
                    idea: "Idea \(i): \(String(repeating: "refactor-cache-layer ", count: 6))",
                    why: String(repeating: "Avoids unnecessary redraws on poll. ", count: 5),
                    size: "Medium (~45 min)",
                    review: "Looks safe and local."
                ),
                threadID: "t1",
                threadTitle: "Weekly check",
                kittenID: clawde.id,
                at: currentTime.addingTimeInterval(Double(i * 60))
            )
        }
        let book = ideaBook(ideas, kitten: clawde, threadTitle: "Weekly check")
        let view = ChannelsView()
        let window = hostWindow(view, size: ChannelsWindow.minimumSize)
        _ = window
        view.show(book)
        view.select(.activity)
        view.layoutSubtreeIfNeeded()
        for row in view.activityPage.allBoardRows {
            for button in row.buttons {
                XCTAssertLessThanOrEqual(button.frame.maxX, row.bounds.width)
                XCTAssertLessThanOrEqual(button.frame.maxY, row.bounds.height)
            }
            if let more = row.overflowButton {
                XCTAssertLessThanOrEqual(more.frame.maxX, row.bounds.width)
                XCTAssertLessThanOrEqual(more.frame.maxY, row.bounds.height)
            }
        }
        let firstRow = try XCTUnwrap(view.activityPage.allBoardRows.first)
        let menu = firstRow.toggleOverflowMenu()
        XCTAssertNotNil(menu)
        menu?.dismiss()
    }
}
