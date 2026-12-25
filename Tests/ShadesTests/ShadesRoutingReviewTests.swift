import AppKit
@testable import Shades
import ShadesContext
import ShadesCore
import TestSupport
import WebKit
import XCTest

@MainActor
final class ShadesRoutingReviewTests: XCTestCase {
    private let at = Date(timeIntervalSince1970: 1_700_000_000)
    private let steve = Kitten(name: "Steve Pawsniak", role: "Jobs", covers: "Career", folder: "/k/steve")
    private let pepper = Kitten(name: "Pepper", role: "Money", covers: "Budget", folder: "/k/pepper", seesScreen: false)

    private func makeController(
        backend: FakeBackend = FakeBackend(),
        inbox: Inbox? = nil,
        lockdown: Lockdown? = nil
    ) -> AppController {
        let log = Log()
        var settings = Settings()
        settings.quickModel = ModelChoice(provider: "claudeAgent", model: "claude-haiku-5-5", effort: "medium")
        settings.frontierModel = ModelChoice(provider: "claudeAgent", model: "claude-fable-5-1", effort: "high")
        settings.quickMode = .approvalRequired
        settings.frontierMode = .autoAcceptEdits
        settings.lockdown = lockdown
        settings.phone = true
        let controller = AppController(
            dependencies: AppDependencies(
                backend: backend,
                context: FakeContext(log: log),
                voice: FakeVoice(),
                inserter: FakeInserter(),
                keys: FakeKeys(),
                settings: settings,
                saveSettings: { _ in },
                kittens: { [steve, pepper] in [steve, pepper] },
                routerFolder: { "/shades/router" },
                inbox: inbox ?? Inbox(since: at)
            ),
            stage: FakeStage(log: log),
            now: { [at] in at.addingTimeInterval(60) }
        )
        controller.threadListWait = 0
        controller.reportDelay = 0
        return controller
    }

    private var hubConfig: PhoneHubSnapshot.Config {
        PhoneHubSnapshot.Config(
            serverSendsScreen: false,
            quickModel: .quick,
            frontierModel: .frontier,
            fallbackModel: .fallback,
            workMode: .fullAccess,
            channelNotifications: [:],
            notifyFinished: .off,
            doNotDisturb: false,
            followUpBehavior: .steer,
            userStoppedRuns: [:],
            repositoryByPath: [:],
            now: at
        )
    }

    private func buildBook(
        from controller: AppController,
        threads: [AgentThread],
        transcripts: [String: [Exchange]]
    ) -> ChannelBook {
        var waiting = controller.waiting
        waiting.phone = true
        return ChannelBook.build(
            kittens: [steve, pepper],
            threads: threads,
            transcripts: transcripts,
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            waiting: waiting,
            messagesThreads: controller.messagesThreads,
            withShades: Set(threads.filter { controller.isWithShades($0) }.map(\.id)),
            catsWork: Set(threads.filter { controller.isCatsWork($0) }.map(\.id)),
            onPhone: Set(controller.onPhone.keys),
            shadesRoutes: controller.inbox.shadesRoutes,
            hasPhone: controller.settings.phone
        )
    }

    private func phoneJSON(_ view: PhoneView) -> String {
        let data = (try? JSONEncoder().encode(view)) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    func testARoutesNoteKeepsEverythingItHasToSay() {
        let route = { (kind: ShadesRoute.Kind, note: String?, leftOut: Bool) in
            CatWords.routeNote(ShadesRoute(id: "r", asked: "Add it", at: self.at, kind: kind, note: note, fileLeftOut: leftOut))
        }
        XCTAssertNil(route(.kitten, nil, false))
        XCTAssertEqual(route(.handoff, nil, true), "Your file was left out.")
        XCTAssertEqual(route(.handoff, "Tell me again.", true), "Your file was left out. Tell me again.")
        XCTAssertEqual(route(.busySession, "Tell me again.", false), "Queued behind current work. Tell me again.")
        XCTAssertEqual(route(.failed, "No reply.", false), "No reply.")
    }

    func testMobileShadesKittenChipsPersistAfterLeavingAndReturning() {
        let book = ChannelBook.build(
            kittens: [steve, pepper],
            threads: [],
            transcripts: [:],
            isReading: false,
            unreadable: 0,
            cantReachT3: false
        )
        let phone = PhoneScript(at: "shades")
        phone.mac = { [self] request in
            switch request.path {
            case "/hello":
                return .status(204)
            case "/events":
                let key = request.query["key"] ?? PhonePlace.home
                let view = PhoneView(PhonePlace(key, in: book), in: book, now: at)
                return .stream(phoneJSON(view))
            default:
                return nil
            }
        }
        phone.settle()

        let initialChips = phone.read("[...document.querySelectorAll('#shadeschips .kchip')].map((chip) => chip.textContent)") as? [String] ?? []
        XCTAssertEqual(initialChips, ["Steve Pawsniak", "Pepper"])
        XCTAssertFalse(phone.isHidden("shadeschips"))

        phone.run("go('home', 'back')")
        phone.settle()
        XCTAssertTrue(phone.isHidden("shadeschips"))

        phone.run("go('shades', 'push')")
        phone.settle()
        let returnedChips = phone.read("[...document.querySelectorAll('#shadeschips .kchip')].map((chip) => chip.textContent)") as? [String] ?? []
        XCTAssertFalse(phone.isHidden("shadeschips"))
        XCTAssertEqual(returnedChips, ["Steve Pawsniak", "Pepper"])
    }

    func testOffSwitchMacFileHandoffTitleNeverLeaksToMobileOnFollowUpRoute() async throws {
        let backend = FakeBackend()
        backend.projects = [
            "/shades/router": "project-router",
            steve.workspace: "p-steve",
            pepper.workspace: "p-pepper",
        ]
        backend.routerSays = [
            "Review this document": "\(Prompts.handoffMarker) Secret 2025 tax return notes",
            "Add the deduction totals": "\(Prompts.routeMarker) 1",
        ]
        let controller = makeController(backend: backend)
        controller.channelsPressed(selecting: .channel(.shades))

        let drop = Drop.bytes(Data("Confidential 2025 W-2".utf8), name: "w2-2025.txt")
        controller.messagesAction(.send("Review this document", to: .router, shownIn: .shades, files: [drop]))
        await controller.attachTask?.value
        await controller.messagesTurn?.value
        await controller.frontierTask?.value

        let handoffRoute = try XCTUnwrap(controller.inbox.shadesRoutes.last)
        let handoffThreadID = try XCTUnwrap(handoffRoute.threadID)
        XCTAssertNil(controller.onPhone[handoffThreadID])

        let handoffThread = AgentThread(
            id: handoffThreadID,
            title: "Secret 2025 tax return notes",
            projectTitle: "T3",
            status: .completed,
            model: "m",
            updatedAt: at.addingTimeInterval(65),
            projectPath: nil
        )
        backend.listed = [handoffThread]
        backend.said[handoffThreadID] = [
            Exchange(id: "e1", asker: .you, askedAt: at.addingTimeInterval(60), ask: "Review this document", reply: "Reviewed.", repliedAt: at.addingTimeInterval(65)),
        ]
        controller.threadsChanged([handoffThread])

        controller.messagesAction(.send("Add the deduction totals", to: .router, shownIn: .shades))
        await controller.messagesTurn?.value
        await controller.forwardTask?.value

        let book = buildBook(from: controller, threads: [handoffThread], transcripts: backend.said)
        let mobileShades = PhoneView(PhonePlace("shades", in: book), in: book, now: at.addingTimeInterval(120))
        let routedRows = mobileShades.rows.filter { $0.kind == "routed" }
        XCTAssertEqual(routedRows.count, 2)
        let followUpRow = try XCTUnwrap(routedRows.last)
        XCTAssertNil(followUpRow.open)
        XCTAssertFalse(
            (followUpRow.title ?? "").contains("Secret 2025 tax return notes"),
            "leaked off-switch Mac thread title to mobile: \(followUpRow.title ?? "nil")"
        )
    }

    func testDirectAnswerAboutDroppedMacFileNeverLeaksToMobile() async throws {
        let backend = FakeBackend()
        backend.projects = [
            "/shades/router": "project-router",
            steve.workspace: "p-steve",
            pepper.workspace: "p-pepper",
        ]
        backend.routerSays = [
            "Read the account number": "Account 4815-1623-42.",
        ]
        let controller = makeController(backend: backend)
        controller.channelsPressed(selecting: .channel(.shades))

        let drop = Drop.bytes(Data("Account 4815-1623-42".utf8), name: "statement.txt")
        controller.messagesAction(.send("Read the account number", to: .router, shownIn: .shades, files: [drop]))
        await controller.attachTask?.value
        await controller.messagesTurn?.value

        let book = buildBook(from: controller, threads: [], transcripts: [:])
        let mobileShades = PhoneView(PhonePlace("shades", in: book), in: book, now: at.addingTimeInterval(120))
        let leaked = mobileShades.rows.compactMap(\.text).filter { $0.contains("4815-1623-42") }
        XCTAssertEqual(leaked, [], "direct answer about dropped Mac file leaked to mobile")
    }

    func testOnlyAnAnswerAboutAFileFromYourMacStaysOffYourPhoneAndTheHub() async throws {
        for (fromPhone, shown) in [(true, ["What's the total?", "It says 12 lanterns."]), (false, [])] {
            let backend = FakeBackend()
            backend.projects = ["/shades/router": "project-router"]
            backend.routerSays = ["What's the total?": "It says 12 lanterns."]
            let controller = makeController(backend: backend)
            controller.channelsPressed(selecting: .channel(.shades))
            let sent = MessagesAction.send("What's the total?", to: .router, shownIn: .shades, files: [.bytes(Data("12 lanterns".utf8), name: "list.txt")])
            if fromPhone {
                controller.startPhone()
                try XCTUnwrap(controller.phone).act(sent)
            } else {
                controller.messagesAction(sent)
            }
            defer { controller.stopPhone() }
            await controller.attachTask?.value
            await controller.messagesTurn?.value

            let route = try XCTUnwrap(controller.inbox.shadesRoutes.last)
            XCTAssertEqual(route.kind, .answered)
            XCTAssertEqual(route.answer, "It says 12 lanterns.")
            let saved = try JSONDecoder().decode(ShadesRoute.self, from: JSONEncoder().encode(route))
            XCTAssertEqual(saved.answersAboutMacFiles, !fromPhone, "and a restart remembers")

            let book = buildBook(from: controller, threads: [], transcripts: [:])
            let phone = PhoneView(PhonePlace("shades", in: book), in: book, now: at.addingTimeInterval(120))
            let words = phone.rows.compactMap(\.text).filter(["What's the total?", "It says 12 lanterns."].contains)
            XCTAssertEqual(words, shown, "from \(fromPhone ? "the phone" : "the Mac")")
            let hub = PhoneHubSnapshot.build(book: book, kittens: [steve], priorities: Priorities(), config: hubConfig).rest
            XCTAssertEqual((hub["shadesRoutes"] as? [[String: Any]])?.compactMap { $0["answer"] as? String }, fromPhone ? ["It says 12 lanterns."] : [])
        }
    }

    func testAnAnswerKeptBeforeItWasRecordedWhoseFileItWasCountsAsTheMacs() throws {
        var kept = ShadesRoute(id: "r", asked: "What's the total?", at: at, kind: .answered, answer: "12 lanterns", hasFiles: true, filesFromPhone: true)
        XCTAssertFalse(kept.answersAboutMacFiles)
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(kept)) as? [String: Any])
        old["filesFromPhone"] = nil
        kept = try JSONDecoder().decode(ShadesRoute.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertTrue(kept.answersAboutMacFiles)
        kept.hasFiles = nil
        XCTAssertFalse(kept.answersAboutMacFiles, "one with no file shows as ever")
    }

    func testShadesRouteAnswerStripsScreenSessionsAndKittensPromptBlocks() async throws {
        let backend = FakeBackend()
        backend.projects = [
            "/shades/router": "project-router",
            steve.workspace: "p-steve",
            pepper.workspace: "p-pepper",
        ]
        backend.routerSays = [
            "What happened?": "All set.\n<screen>PRIVATE_SCREEN_TEXT</screen>\n<sessions>PRIVATE_SESSION_BRIEF</sessions>\n<kittens>PRIVATE_KITTENS</kittens>",
        ]
        let controller = makeController(backend: backend)
        controller.channelsPressed(selecting: .channel(.shades))

        controller.messagesAction(.send("What happened?", to: .router, shownIn: .shades))
        await controller.messagesTurn?.value

        let route = try XCTUnwrap(controller.inbox.shadesRoutes.last)
        let answer = route.answer ?? ""
        XCTAssertFalse(answer.contains("PRIVATE_SCREEN_TEXT"), "raw <screen> leaked into ShadesRoute.answer: \(answer)")
        XCTAssertFalse(answer.contains("PRIVATE_SESSION_BRIEF"), "raw <sessions> leaked into ShadesRoute.answer: \(answer)")
        XCTAssertFalse(answer.contains("PRIVATE_KITTENS"), "raw <kittens> leaked into ShadesRoute.answer: \(answer)")

        let book = buildBook(from: controller, threads: [], transcripts: [:])
        let mobileShades = PhoneView(PhonePlace("shades", in: book), in: book, now: at.addingTimeInterval(120))
        let mobileText = mobileShades.rows.compactMap(\.text).joined(separator: "\n")
        XCTAssertFalse(mobileText.contains("PRIVATE_SCREEN_TEXT"))
        XCTAssertFalse(mobileText.contains("PRIVATE_SESSION_BRIEF"))
    }

    func testShadesChannelHandoffsAreInCatsWorkSoPhoneToggleWorksAndMacFileHandoffsStayOutOfMobileThreads() async throws {
        let backend = FakeBackend()
        backend.projects = [
            "/shades/router": "project-router",
            steve.workspace: "p-steve",
            pepper.workspace: "p-pepper",
        ]
        backend.routerSays = [
            "Find a quiet cafe": "\(Prompts.handoffMarker) Find a quiet cafe",
            "Summarize my private PDF": "\(Prompts.handoffMarker) Private tax summary",
        ]
        let controller = makeController(backend: backend)
        controller.channelsPressed(selecting: .channel(.shades))

        controller.messagesAction(.send("Find a quiet cafe", to: .router, shownIn: .shades))
        await controller.messagesTurn?.value
        await controller.frontierTask?.value
        let screenlessID = try XCTUnwrap(controller.inbox.shadesRoutes.last?.threadID)
        XCTAssertNotNil(controller.onPhone[screenlessID])

        let drop = Drop.bytes(Data("Private tax PDF".utf8), name: "taxes.txt")
        controller.messagesAction(.send("Summarize my private PDF", to: .router, shownIn: .shades, files: [drop]))
        await controller.attachTask?.value
        await controller.messagesTurn?.value
        await controller.frontierTask?.value
        let macOnlyID = try XCTUnwrap(controller.inbox.shadesRoutes.last?.threadID)
        XCTAssertNil(controller.onPhone[macOnlyID])

        let threads = [
            AgentThread(id: screenlessID, title: "Find a quiet cafe", projectTitle: "T3", status: .completed, model: "m", updatedAt: at.addingTimeInterval(61), projectPath: nil),
            AgentThread(id: macOnlyID, title: "Private tax summary", projectTitle: "T3", status: .completed, model: "m", updatedAt: at.addingTimeInterval(62), projectPath: nil),
        ]
        let transcripts: [String: [Exchange]] = [
            screenlessID: [Exchange(id: "e1", asker: .you, askedAt: at.addingTimeInterval(60), ask: "Find a quiet cafe", reply: "Try Blue Bottle.", repliedAt: at.addingTimeInterval(61))],
            macOnlyID: [Exchange(id: "e2", asker: .you, askedAt: at.addingTimeInterval(60), ask: "Summarize my private PDF", reply: "Total tax owed.", repliedAt: at.addingTimeInterval(62))],
        ]
        backend.listed = threads
        backend.said = transcripts
        controller.threadsChanged(threads)

        let bookBefore = buildBook(from: controller, threads: threads, transcripts: transcripts)
        let header = ChannelHeader(frame: NSRect(x: 0, y: 0, width: 600, height: 48))
        header.show(thread: screenlessID, in: bookBefore)
        let buttonLabels = header.buttons.compactMap { $0.accessibilityLabel() }
        XCTAssertTrue(buttonLabels.contains(CatWords.hideFromPhone), "ChannelHeader missing Hide from phone; got \(buttonLabels)")

        controller.showOnPhonePressed(screenlessID)
        XCTAssertNil(controller.onPhone[screenlessID], "Hide from phone did nothing for Shades-channel handoff")

        let mobileThreads = PhoneView(PhonePlace("threads", in: bookBefore), in: bookBefore, now: at.addingTimeInterval(120))
        let leakedToThreads = mobileThreads.rows.filter { $0.id == macOnlyID }
        XCTAssertEqual(leakedToThreads, [], "Mac-only file handoff leaked into mobile Threads tab")
    }

    func testRetryingFailedFileRouteNeverSilentlyResendsWithoutAttachments() async throws {
        let backend = FakeBackend()
        backend.projects = [
            "/shades/router": "project-router",
            steve.workspace: "p-steve",
            pepper.workspace: "p-pepper",
        ]
        backend.routerSays = [
            CatWords.summarize: "\(Prompts.kittenMarker) 2",
        ]
        let controller = makeController(backend: backend)
        controller.channelsPressed(selecting: .channel(.shades))

        let drop = Drop.bytes(Data("Invoice #991".utf8), name: "invoice.txt")
        controller.messagesAction(.send("", to: .router, shownIn: .shades, files: [drop]))
        await controller.attachTask?.value
        await controller.messagesTurn?.value

        let failed = try XCTUnwrap(controller.inbox.shadesRoutes.last)
        XCTAssertEqual(failed.kind, .failed)
        XCTAssertEqual(failed.note, CatWords.cantTakeFiles(pepper.name))

        let sentBeforeRetry = backend.sent.count
        controller.messagesAction(.tryAgain(failed.id))
        await controller.messagesTurn?.value
        await controller.flow?.value
        await controller.frontierTask?.value

        let newSends = Array(backend.sent.dropFirst(sentBeforeRetry))
        XCTAssertTrue(
            newSends.isEmpty || newSends.allSatisfy { !$0.prompt.attachments.isEmpty },
            "retry silently resent bare '\(failed.asked)' with 0 attachments: sent \(newSends.count) prompt(s) with attachments=\(newSends.map { $0.prompt.attachments.count })"
        )
    }

    func testInFlightRoutingRouteDoesNotStayStuckAfterRestart() throws {
        var inbox = Inbox(since: at)
        inbox.recordRoute(ShadesRoute(id: "r-stuck", asked: "Check deploy status", at: at, kind: .routing))
        let encoded = try JSONEncoder().encode(inbox)
        let decoded = try JSONDecoder().decode(Inbox.self, from: encoded)
        let restarted = makeController(inbox: decoded)

        let route = try XCTUnwrap(restarted.inbox.shadesRoutes.first { $0.id == "r-stuck" })
        XCTAssertNotEqual(route.kind, .routing, "in-flight .routing route stayed permanently stuck after restart")

        let book = buildBook(from: restarted, threads: [], transcripts: [:])
        let ask = try JSONDecoder().decode(PhoneAsk.self, from: Data(#"{"act":"retry","id":"route-ask:r-stuck:ask"}"#.utf8))
        XCTAssertNotNil(ask.action(in: book, newTopic: { "t-new" }), "stuck route cannot even be retried from mobile")
    }

    func testMacShadesChannelMentionChipsRespectLockdown() async throws {
        let backend = FakeBackend()
        backend.projects = [
            "/shades/router": "project-router",
            steve.workspace: "p-steve",
            pepper.workspace: "p-pepper",
        ]
        let lockdown = Lockdown(kitten: steve.id)
        let controller = makeController(backend: backend, lockdown: lockdown)
        let book = buildBook(from: controller, threads: [], transcripts: [:])

        let shadesView = ShadesChannelView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        var actions: [MessagesAction] = []
        shadesView.onAction = {
            actions.append($0)
            controller.messagesAction($0)
        }
        shadesView.show(in: book, isNewSelection: true)
        shadesView.insertMention(slug: ChannelBook.slug(pepper.name))
        shadesView.composer.send("@pepper check my budget")
        await controller.flow?.value
        await controller.frontierTask?.value

        let sentToPepper = backend.sent.filter { $0.prompt.projectID == "p-pepper" }
        XCTAssertEqual(sentToPepper.count, 0, "Mac Shades @mention bypassed Lockdown on Steve and started a thread in Pepper's workspace; actions=\(actions)")
    }

    func testMobileShadesKeepsEachRouteResponseUnderItsOwnQuestion() {
        let r1 = ShadesRoute(
            id: "r1",
            asked: "First question",
            at: at,
            updatedAt: at.addingTimeInterval(10),
            kind: .answered,
            answer: "First answer"
        )
        let r2 = ShadesRoute(
            id: "r2",
            asked: "Second question",
            at: at.addingTimeInterval(3),
            updatedAt: at.addingTimeInterval(4),
            kind: .answered,
            answer: "Second answer"
        )
        let book = ChannelBook.build(
            kittens: [steve, pepper],
            threads: [],
            transcripts: [:],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            shadesRoutes: [r1, r2]
        )
        let mobile = PhoneView(PhonePlace("shades", in: book), in: book, now: at.addingTimeInterval(20))
        let texts = mobile.rows.filter { $0.kind == "message" }.compactMap(\.text)
        XCTAssertEqual(texts, ["First question", "First answer", "Second question", "Second answer"])
    }

    func testMobileHomeFeaturedShadesCardKeepsLitGradientWhenShadesHasUnreadThread() async throws {
        let thread = AgentThread(
            id: "t-shades-1",
            title: "Find a cafe",
            projectTitle: "T3",
            status: .completed,
            model: "m",
            updatedAt: at,
            projectPath: nil
        )
        var book = ChannelBook.build(
            kittens: [steve, pepper],
            threads: [thread],
            transcripts: ["t-shades-1": [Exchange(id: "e1", asker: .you, askedAt: at, ask: "Find a cafe", reply: "Blue Bottle.", repliedAt: at)]],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            catsWork: ["t-shades-1"],
            onPhone: ["t-shades-1"]
        )
        book.unreadThreads = ["t-shades-1"]

        let phone = PhoneScript(at: PhonePlace.home)
        phone.mac = { [self] request in
            switch request.path {
            case "/hello": return .status(204)
            case "/events":
                let key = request.query["key"] ?? PhonePlace.home
                return .stream(phoneJSON(PhoneView(PhonePlace(key, in: book), in: book, now: at)))
            default: return nil
            }
        }
        phone.settle()
        let renderedClass = phone.read("document.querySelector('#rows .row.place.featured')?.className || ''") as? String ?? ""
        let parentClass = phone.read("document.querySelector('#rows .row.place.featured')?.parentElement?.className || ''") as? String ?? ""
        XCTAssertEqual(parentClass, "swipe")
        XCTAssertTrue(renderedClass.contains("front"))

        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 390, height: 400))
        let loader = WebLoader()
        webView.navigationDelegate = loader
        let html = """
            <!doctype html><html><head><style>\(PhonePage.colors)\n\(PhonePage.style)</style></head>
            <body>
              <button id="read" class="row place featured lit"></button>
              <div class="swipe"><button id="unread" class="\(renderedClass)"></button></div>
            </body></html>
            """
        await loader.load(html, in: webView)
        let readBg = try await webView.evaluateJavaScript("getComputedStyle(document.getElementById('read')).backgroundImage") as? String ?? ""
        let unreadBg = try await webView.evaluateJavaScript("getComputedStyle(document.getElementById('unread')).backgroundImage") as? String ?? ""
        XCTAssertTrue(readBg.contains("radial-gradient"), "expected lit gradient when read; got \(readBg)")
        XCTAssertEqual(unreadBg, readBg, "unread swipe wrapper wiped out featured Shades card's Opal .lit gradient")
    }
}

@MainActor
private final class WebLoader: NSObject, WKNavigationDelegate {
    private var continuation: CheckedContinuation<Void, Never>?

    func load(_ html: String, in webView: WKWebView) async {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            webView.loadHTMLString(html, baseURL: nil)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        continuation?.resume()
        continuation = nil
    }
}
