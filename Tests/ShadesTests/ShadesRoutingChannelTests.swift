import AppKit
@testable import Shades
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class ShadesRoutingChannelTests: XCTestCase {
    private let at = Date(timeIntervalSince1970: 1_700_000_000)
    private let steve = Kitten(name: "Steve Pawsniak", role: "Jobs", covers: "Career", folder: "/k/steve")
    private let pepper = Kitten(name: "Pepper", role: "Money", covers: "Budget", folder: "/k/pepper")
    private let cali = Kitten(name: "Cali", role: "Travel", covers: "Trips", folder: "/k/cali", planned: true)

    private final class KeyWindow: NSWindow {
        override var canBecomeKey: Bool { true }
        override var isKeyWindow: Bool { true }
    }

    private func makeController(backend: FakeBackend = FakeBackend(), inbox: Inbox? = nil) -> AppController {
        let log = Log()
        var settings = Settings()
        settings.quickModel = ModelChoice(provider: "claudeAgent", model: "claude-haiku-5-5", effort: "medium")
        settings.frontierModel = ModelChoice(provider: "claudeAgent", model: "claude-fable-5-1", effort: "high")
        settings.quickMode = .approvalRequired
        settings.frontierMode = .autoAcceptEdits
        let controller = AppController(
            dependencies: AppDependencies(
                backend: backend,
                context: FakeContext(log: log),
                voice: FakeVoice(),
                inserter: FakeInserter(),
                keys: FakeKeys(),
                settings: settings,
                saveSettings: { _ in },
                kittens: { [steve, pepper, cali] in [steve, pepper, cali] },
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

    private func makeBook(
        threads: [AgentThread] = [],
        transcripts: [String: [Exchange]] = [:],
        shadesRoutes: [ShadesRoute] = [],
        withShades: Set<String> = [],
        catsWork: Set<String> = [],
        onPhone: Set<String> = [],
        messagesThreads: [String: Date] = [:],
        lockdown: Lockdown? = nil
    ) -> ChannelBook {
        var waiting = Waiting()
        waiting.lockdown = lockdown
        return ChannelBook.build(
            kittens: [steve, pepper, cali],
            threads: threads,
            transcripts: transcripts,
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            waiting: waiting,
            messagesThreads: messagesThreads,
            withShades: withShades,
            catsWork: catsWork,
            onPhone: onPhone,
            shadesRoutes: shadesRoutes
        )
    }

    func testShadesRoutesPersistInInboxAndCapAtLimit() throws {
        var inbox = Inbox(since: at)
        let route = ShadesRoute(
            id: "r-1",
            asked: "Draft my resume",
            at: at,
            kind: .routing
        )
        inbox.recordRoute(route)
        inbox.updateRoute("r-1", at: at.addingTimeInterval(5)) {
            $0.kind = .kitten
            $0.kittenID = steve.id
            $0.kittenName = steve.name
            $0.threadID = "t-steve"
            $0.threadTitle = "Draft my resume"
        }

        let data = try JSONEncoder().encode(inbox)
        let decoded = try JSONDecoder().decode(Inbox.self, from: data)
        XCTAssertEqual(decoded.shadesRoutes.count, 1)
        XCTAssertEqual(decoded.shadesRoutes.first?.kind, .kitten)
        XCTAssertEqual(decoded.shadesRoutes.first?.threadID, "t-steve")
        XCTAssertEqual(decoded.shadesRoutes.first?.kittenID, steve.id)

        for index in 0..<(Inbox.routesKept + 15) {
            inbox.recordRoute(ShadesRoute(id: "bulk-\(index)", asked: "Ask \(index)", at: at.addingTimeInterval(Double(index + 10)), kind: .answered, answer: "Ok"))
        }
        XCTAssertEqual(inbox.shadesRoutes.count, Inbox.routesKept)
        XCTAssertEqual(inbox.shadesRoutes.last?.id, "bulk-\(Inbox.routesKept + 14)")
    }

    func testControllerRecordsStructuredRoutesForAnswerKittenSessionHandoffAndRetry() async throws {
        let backend = FakeBackend()
        backend.projects = [
            "/shades/router": "project-router",
            steve.workspace: "p-steve",
            pepper.workspace: "p-pepper",
        ]
        let existing = AgentThread(id: "t-pepper-existing", title: "Pepper: Monthly budget", projectTitle: "Pepper", status: .completed, model: "m", updatedAt: at, projectPath: pepper.folder)
        backend.listed = [existing]
        backend.routerSays = [
            "What time is lunch?": "Noon.",
            "Polish my resume": "\(Prompts.kittenMarker) 1",
            "Add groceries to budget": "\(Prompts.routeMarker) 1",
            "Find a quiet cafe": "\(Prompts.handoffMarker) Find a quiet cafe",
        ]
        let controller = makeController(backend: backend)
        controller.threadsChanged([existing])
        controller.channelsPressed(selecting: .channel(.shades))

        controller.messagesAction(.send("What time is lunch?", to: .router, shownIn: .shades))
        await controller.messagesTurn?.value
        let answered = try XCTUnwrap(controller.inbox.shadesRoutes.last)
        XCTAssertEqual(answered.kind, .answered)
        XCTAssertEqual(answered.answer, "Noon.")
        XCTAssertNotNil(answered.talkThreadID)

        controller.messagesAction(.send("Polish my resume", to: .router, shownIn: .shades))
        await controller.messagesTurn?.value
        await controller.flow?.value
        await controller.frontierTask?.value
        let toKitten = try XCTUnwrap(controller.inbox.shadesRoutes.last)
        XCTAssertEqual(toKitten.kind, .kitten)
        XCTAssertEqual(toKitten.kittenID, steve.id)
        XCTAssertEqual(toKitten.kittenName, steve.name)
        XCTAssertNotNil(toKitten.threadID)

        controller.messagesAction(.send("Add groceries to budget", to: .router, shownIn: .shades))
        await controller.messagesTurn?.value
        await controller.forwardTask?.value
        let toSession = try XCTUnwrap(controller.inbox.shadesRoutes.last)
        XCTAssertEqual(toSession.kind, .session)
        XCTAssertEqual(toSession.kittenID, pepper.id)
        XCTAssertEqual(toSession.threadID, existing.id)
        XCTAssertEqual(toSession.threadTitle, "Monthly budget")

        controller.messagesAction(.send("Find a quiet cafe", to: .router, shownIn: .shades))
        await controller.messagesTurn?.value
        await controller.frontierTask?.value
        let handoff = try XCTUnwrap(controller.inbox.shadesRoutes.last)
        XCTAssertEqual(handoff.kind, .handoff)
        XCTAssertEqual(handoff.threadTitle, "Find a quiet cafe")
        let handoffThread = try XCTUnwrap(handoff.threadID)
        XCTAssertNotNil(controller.onPhone[handoffThread], "screenless Shades-channel handoff is openable on mobile")

        var persisted = controller.inbox
        persisted.recordRoute(ShadesRoute(id: "failed-1", asked: "What time is lunch?", at: at.addingTimeInterval(200), kind: .failed, note: "Offline"))
        let restarted = makeController(backend: backend, inbox: persisted)
        restarted.messagesAction(.tryAgain("failed-1"))
        await restarted.messagesTurn?.value
        let retried = try XCTUnwrap(restarted.inbox.shadesRoutes.first { $0.id == "failed-1" })
        XCTAssertEqual(retried.kind, .answered)
        XCTAssertEqual(retried.answer, "Noon.")
    }

    func testMacShadesChannelShowsFeaturedRowChipsRoutedCardsAndOpensDestinationThread() throws {
        let steveThread = AgentThread(id: "t-steve", title: "Steve Pawsniak: Resume review", projectTitle: "Steve", status: .running, model: "m", updatedAt: at, projectPath: steve.folder)
        let route = ShadesRoute(
            id: "route-1",
            asked: "Check my resume",
            at: at,
            kind: .kitten,
            kittenID: steve.id,
            kittenName: steve.name,
            threadID: steveThread.id,
            threadTitle: "Resume review"
        )
        let failed = ShadesRoute(
            id: "route-2",
            asked: "Try something offline",
            at: at.addingTimeInterval(30),
            kind: .failed,
            note: "Can't reach T3"
        )
        let book = makeBook(
            threads: [steveThread],
            transcripts: [steveThread.id: [Exchange(id: "e1", asker: .you, askedAt: at, ask: "Check my resume", reply: "On it.", repliedAt: at)]],
            shadesRoutes: [route, failed]
        )

        let window = KeyWindow(contentRect: NSRect(origin: .zero, size: ChannelsWindow.size), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        let view = ChannelsView(frame: NSRect(origin: .zero, size: ChannelsWindow.size))
        window.contentView = view
        window.setContentSize(ChannelsWindow.size)
        var actions: [MessagesAction] = []
        view.onAction = { actions.append($0) }
        view.show(book)
        view.selectSection(.kittens)
        view.layoutSubtreeIfNeeded()

        let shadesRow = try XCTUnwrap(view.kittensPanel.kittenButton(for: .shades))
        let steveRow = try XCTUnwrap(view.kittensPanel.kittenButton(for: .of(steve)))
        XCTAssertGreaterThan(shadesRow.frame.height, steveRow.frame.height, "featured Shades row is taller than specialist rows")
        try Press.click(shadesRow)
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.selection, .channel(.shades))
        XCTAssertFalse(view.shadesPage.isHidden)
        XCTAssertTrue(view.kittenPage.isHidden)

        let chips = view.shadesPage.headerView.kittenChips
        XCTAssertEqual(chips.map(\.entry.name), [steve.name, pepper.name], "planned kittens stay out of routing chips")
        try Press.click(chips[0])
        XCTAssertEqual(view.shadesPage.composer.textView.string, "@steve-pawsniak ")
        try Press.click(chips[1])
        XCTAssertEqual(view.shadesPage.composer.textView.string, "@pepper ", "tapping another chip swaps the leading mention cleanly")

        let retryCard = try XCTUnwrap(view.shadesPage.routeCards.first { $0.content.id == "route-2" })
        let retryButton = try XCTUnwrap(retryCard.retryButton)
        try Press.click(retryButton)
        XCTAssertEqual(actions.last, .tryAgain("route-2"))

        let routedCard = try XCTUnwrap(view.shadesPage.routeCards.first { $0.content.id == "route-1" })
        let destButton = try XCTUnwrap(routedCard.destinationButton)
        try Press.click(destButton)
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.selection, .thread(steveThread.id, in: .channel(.of(steve))), "clicking a routed card opens the destination thread in app")

        view.select(.channel(.shades))
        view.layoutSubtreeIfNeeded()
        XCTAssertTrue(view.perform(.compose))
        XCTAssertTrue(window.firstResponder === view.shadesPage.composer.textView, "Command-N focuses the Shades composer")
    }

    private func agedBook() -> ChannelBook {
        let cafe = AgentThread(id: "t-cafe", title: "Quiet cafe", projectTitle: nil, status: .completed, model: "m", updatedAt: at)
        let found = Exchange(id: "e-cafe", asker: .you, askedAt: at, ask: "Find a quiet cafe", reply: "Found one.", repliedAt: at)
        return makeBook(
            threads: [cafe],
            transcripts: [cafe.id: [found]],
            shadesRoutes: [
                ShadesRoute(id: "r-lunch", asked: "What time is lunch?", at: at, kind: .answered, answer: "Noon."),
                ShadesRoute(id: "r-train", asked: "When is the next train?", at: at.addingTimeInterval(60), kind: .failed, note: "Offline"),
            ],
            catsWork: [cafe.id]
        )
    }

    private func ages(on page: ShadesChannelView) -> [String] {
        let cards = page.routeCards.map(\.content.age)
        let rows = page.recentRows.compactMap(\.content.age)
        return cards + rows
    }

    func testAgesOnShadesPageKeepUpWhileItsShowingAndAreRightAsSoonAsYoureBack() {
        let window = ChannelsWindow(defaults: nil)
        let page = window.view.shadesPage
        var clock = at.addingTimeInterval(120)
        page.now = { clock }
        window.view.show(agedBook())
        window.view.select(.channel(.shades))
        window.view.layoutSubtreeIfNeeded()
        XCTAssertEqual(ages(on: page), ["1m", "2m", "2m"], "two routing cards, newest first, then Recent")

        clock += 300
        window.refreshTimes()
        XCTAssertEqual(ages(on: page), ["6m", "7m", "7m"], "five minutes later")

        window.view.select(.activity)
        clock += 300
        window.refreshTimes()
        XCTAssertEqual(ages(on: page), ["6m", "7m", "7m"], "nobody can see it")

        window.view.select(.channel(.shades))
        XCTAssertEqual(ages(on: page), ["11m", "12m", "12m"], "right as soon as you're back")

        window.view.setCustomPage(NSView())
        window.view.layoutSubtreeIfNeeded()
        XCTAssertTrue(page.isHidden)
        clock += 300
        window.view.setCustomPage(nil)
        window.view.layoutSubtreeIfNeeded()
        XCTAssertEqual(ages(on: page), ["16m", "17m", "17m"], "and when Settings or Routines closes over it")
    }

    func testAgesOnShadesPageUpdateWhenUnhiddenWithinAMinuteAcrossAMinuteBoundary() {
        let window = ChannelsWindow(defaults: nil)
        let page = window.view.shadesPage
        var clock = at.addingTimeInterval(110)
        page.now = { clock }
        window.view.show(agedBook())
        window.view.select(.channel(.shades))
        window.view.layoutSubtreeIfNeeded()
        XCTAssertEqual(ages(on: page), ["now", "1m", "1m"])

        window.view.setCustomPage(NSView())
        window.view.layoutSubtreeIfNeeded()
        XCTAssertTrue(page.isHidden)
        clock += 25
        window.view.setCustomPage(nil)
        window.view.layoutSubtreeIfNeeded()
        XCTAssertEqual(ages(on: page), ["1m", "2m", "2m"])
    }

    func testAgesAreRightAsSoonAsYouSeeTheWindowAgain() {
        let window = ChannelsWindow(defaults: nil)
        defer { window.keepTimes(whileSeen: false) }
        let page = window.view.shadesPage
        var clock = at.addingTimeInterval(120)
        page.now = { clock }
        window.view.show(agedBook())
        window.view.select(.channel(.shades))
        window.view.layoutSubtreeIfNeeded()
        window.keepTimes(whileSeen: true)

        window.keepTimes(whileSeen: false)
        clock += 3600
        XCTAssertEqual(ages(on: page), ["1m", "2m", "2m"], "nothing moves while another window covers it")

        window.keepTimes(whileSeen: true)
        XCTAssertEqual(ages(on: page), ["1h", "1h", "1h"])
    }

    func testANewAgeOnShadesPageLeavesTheKeyboardWhereItIs() throws {
        QuietFocus.fullKeyboardAccess = { true }
        defer { QuietFocus.fullKeyboardAccess = { NSApplication.shared.isFullKeyboardAccessEnabled } }
        let window = KeyWindow(contentRect: NSRect(origin: .zero, size: ChannelsWindow.size), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = ChannelsView(frame: NSRect(origin: .zero, size: ChannelsWindow.size))
        window.contentView = view
        let page = view.shadesPage
        var clock = at.addingTimeInterval(120)
        page.now = { clock }
        view.show(agedBook())
        view.select(.channel(.shades))
        view.layoutSubtreeIfNeeded()

        let tryAgain = try XCTUnwrap(page.routeCards.first?.retryButton)
        let cafe = try XCTUnwrap(page.recentRows.first)
        let steps: [(control: NSView, ages: [String])] = [(tryAgain, ["6m", "7m", "7m"]), (cafe, ["11m", "12m", "12m"])]
        for (control, expected) in steps {
            XCTAssertTrue(window.makeFirstResponder(control))
            clock += 300
            page.refreshTimes()
            XCTAssertEqual(ages(on: page), expected)
            XCTAssertTrue(window.firstResponder === control, "the keyboard stays on \(type(of: control))")
        }
    }

    func testMobileShadesChannelExposesRouterChipsRoutedCardsMentionsAndRespectsMacPrivacy() throws {
        let steveThread = AgentThread(id: "t-steve", title: "Steve Pawsniak: Resume review", projectTitle: "Steve", status: .completed, model: "m", updatedAt: at, projectPath: steve.folder)
        let privateTalk = AgentThread(id: "talk-1", title: "PRIVATE-APP screen question", projectTitle: "Shades router", status: .completed, model: "m", updatedAt: at, projectPath: "/shades/router")
        let macOnlyHandoff = AgentThread(id: "mac-only", title: "PRIVATE-FILE handoff", projectTitle: nil, status: .completed, model: "m", updatedAt: at)
        let phoneHandoff = AgentThread(id: "phone-handoff", title: "Quiet cafe", projectTitle: nil, status: .completed, model: "m", updatedAt: at)

        let routes = [
            ShadesRoute(id: "r-live", asked: "Check my calendar", at: at.addingTimeInterval(40), kind: .routing),
            ShadesRoute(id: "r-ans", asked: "What day is it?", at: at.addingTimeInterval(10), kind: .answered, answer: "Friday."),
            ShadesRoute(id: "r-kit", asked: "Review resume", at: at.addingTimeInterval(20), kind: .kitten, kittenID: steve.id, kittenName: steve.name, threadID: steveThread.id, threadTitle: "Resume review"),
            ShadesRoute(id: "r-hand", asked: "Find a cafe", at: at.addingTimeInterval(25), kind: .handoff, threadID: phoneHandoff.id, threadTitle: "Quiet cafe"),
            ShadesRoute(id: "r-mac", asked: "Check attached file", at: at.addingTimeInterval(28), kind: .handoff, threadID: macOnlyHandoff.id, threadTitle: "Attached file"),
            ShadesRoute(id: "r-fail", asked: "Retry me", at: at.addingTimeInterval(35), kind: .failed, note: "Offline"),
        ]
        let book = makeBook(
            threads: [steveThread, privateTalk, macOnlyHandoff, phoneHandoff],
            transcripts: [
                steveThread.id: [Exchange(id: "e1", asker: .you, askedAt: at, ask: "Review resume", reply: "Done.", repliedAt: at)],
                privateTalk.id: [Exchange(id: "e2", asker: .you, askedAt: at, ask: "PRIVATE-PAGE", reply: "PRIVATE-ANSWER", repliedAt: at)],
                macOnlyHandoff.id: [Exchange(id: "e3", asker: .you, askedAt: at, ask: "Check file", reply: "PRIVATE-FILE-REPLY", repliedAt: at)],
                phoneHandoff.id: [Exchange(id: "e4", asker: .you, askedAt: at, ask: "Find a cafe", reply: "Try Blue Bottle.", repliedAt: at)],
            ],
            shadesRoutes: routes,
            withShades: [privateTalk.id],
            catsWork: [macOnlyHandoff.id, phoneHandoff.id],
            onPhone: [phoneHandoff.id],
            messagesThreads: [phoneHandoff.id: at]
        )

        let shadesPlace = PhonePlace("shades", in: book)
        XCTAssertEqual(shadesPlace.selection, .channel(.shades))
        XCTAssertEqual(shadesPlace.target, .router)

        let view = PhoneView(shadesPlace, in: book, now: at)
        XCTAssertEqual(view.cat, "sit/shades")
        XCTAssertEqual(view.kittens?.map(\.slug), ["steve-pawsniak", "pepper"], "mobile Shades exposes active kitten chips only")
        XCTAssertNotNil(view.box)

        let encoded = String(decoding: try JSONEncoder().encode(view), as: UTF8.self)
        for secret in ["PRIVATE-APP", "PRIVATE-PAGE", "PRIVATE-ANSWER", "PRIVATE-FILE", "PRIVATE-FILE-REPLY"] {
            XCTAssertFalse(encoded.contains(secret), "\(secret) leaked into mobile Shades view")
        }

        let kittenCard = try XCTUnwrap(view.rows.first { $0.id == "route-card:r-kit" })
        XCTAssertEqual(kittenCard.kind, "routed")
        XCTAssertEqual(kittenCard.name, "Routed to Steve Pawsniak")
        XCTAssertEqual(kittenCard.open, PhonePlace.key(.thread(steveThread.id, in: .channel(.of(steve)))))

        let handoffCard = try XCTUnwrap(view.rows.first { $0.id == "route-card:r-hand" })
        XCTAssertEqual(handoffCard.open, PhonePlace.key(.thread(phoneHandoff.id, in: .channel(.shades))))

        let macOnlyCard = try XCTUnwrap(view.rows.first { $0.id == "route-card:r-mac" })
        XCTAssertNil(macOnlyCard.open, "Mac-only handoff without onPhone stays non-openable on mobile")
        XCTAssertEqual(macOnlyCard.detail, CatWords.routeOnMacNote)

        let routingState = try XCTUnwrap(view.rows.first { $0.id == "route-state:r-live:reply" })
        XCTAssertEqual(routingState.working, CatWords.routing)

        let directMention = PhoneAsk(act: "send", key: "shades", text: "@pepper check spending").action(in: book) { "sent-42" }
        XCTAssertEqual(directMention?.action, .startTopic("@pepper check spending", with: pepper, id: "sent-42"))
        XCTAssertEqual(directMention?.opens, PhonePlace.key(.thread("sent-42", in: .channel(.of(pepper)))))

        let lockedBook = makeBook(threads: [steveThread], lockdown: Lockdown(kitten: steve.id, thread: nil))
        let lockedMention = PhoneAsk(act: "send", key: "shades", text: "@pepper check spending").action(in: lockedBook) { "sent-43" }
        XCTAssertEqual(lockedMention?.action, .send("@pepper check spending", to: .router, shownIn: .shades))

        let retry = PhoneAsk(act: "retry", id: "route-ask:r-fail:ask").action(in: book) { "x" }
        XCTAssertEqual(retry?.action, .tryAgain("r-fail"))
    }
}
