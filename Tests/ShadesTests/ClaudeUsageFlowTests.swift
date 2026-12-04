import AppKit
@testable import Shades
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class ClaudeUsageFlowTests: XCTestCase {
    private let steve = Kitten(name: "Steve Pawsniak", role: "Jobs", covers: "", folder: "/k/steve")
    private var clock = Date(timeIntervalSince1970: 1_796_414_400)
    private var usageAlerts: [(id: String, title: String, body: String)] = []
    private var savedNotices: [ClaudeUsageNotice] = []

    private func makeController(
        backend: FakeBackend,
        stage: FakeStage,
        settings: Settings = Settings(),
        notice: ClaudeUsageNotice = ClaudeUsageNotice(),
        claudeLimit: ClaudeUsageLimit = ClaudeUsageLimit()
    ) -> AppController {
        var dependencies = AppDependencies(
            backend: backend,
            context: FakeContext(log: stage.log),
            voice: FakeVoice(),
            inserter: FakeInserter(),
            keys: FakeKeys(),
            settings: settings,
            saveSettings: { _ in }
        )
        dependencies.kittens = { [self.steve] }
        dependencies.claudeLimit = claudeLimit
        dependencies.claudeUsage = { await backend.claudeUsage() }
        dependencies.claudeUsageNotice = notice
        dependencies.saveClaudeUsageNotice = { [weak self] in self?.savedNotices.append($0) }
        dependencies.notifyUsage = { [weak self] id, title, body in
            self?.usageAlerts.append((id, title, body))
        }
        return AppController(dependencies: dependencies, stage: stage, now: { self.clock })
    }

    func testControllerShowsWarningFrom80PercentHidesInFallbackAndNotifiesOncePerResetWindow() async {
        let log = Log()
        let stage = FakeStage(log: log)
        let backend = FakeBackend()
        let weekOneReset = clock.addingTimeInterval(3 * 24 * 60 * 60)
        backend.usage = ClaudeUsage(checkedAt: clock.addingTimeInterval(-4 * 60), windows: [
            ClaudeUsageWindow(id: "seven_day", kind: .weekly, label: "Weekly", usedPercent: 75, resetsAt: weekOneReset),
        ])

        let controller = makeController(backend: backend, stage: stage)
        await controller.connect()
        await until { controller.claudeUsage != nil }
        XCTAssertNil(controller.claudeUsageLine)
        XCTAssertEqual(stage.usageLines.last ?? nil, nil)
        XCTAssertTrue(usageAlerts.isEmpty)

        backend.usage = ClaudeUsage(checkedAt: clock.addingTimeInterval(-4 * 60), windows: [
            ClaudeUsageWindow(id: "seven_day", kind: .weekly, label: "Weekly", usedPercent: 84, resetsAt: weekOneReset),
        ])
        controller.refreshClaudeUsageIfNeeded(force: true)
        await until { controller.claudeUsageLine != nil }
        let shown = controller.claudeUsageLine
        XCTAssertTrue(shown?.hasPrefix("Claude: 84% of this week used, resets ") == true)
        XCTAssertTrue(shown?.hasSuffix(" · checked 4m ago") == true)
        XCTAssertEqual(stage.usageLines.last ?? nil, shown)
        XCTAssertEqual(usageAlerts.count, 1)
        XCTAssertEqual(usageAlerts.first?.title, "Claude")
        XCTAssertTrue(usageAlerts.first?.body.hasPrefix("84% of this week used, resets ") == true)
        XCTAssertEqual(savedNotices.last?.notifiedWeeklyResetAt, weekOneReset)
        XCTAssertTrue(backend.sent.isEmpty)

        controller.refreshClaudeUsageIfNeeded(force: true)
        await until { controller.claudeUsageTask == nil }
        XCTAssertEqual(usageAlerts.count, 1)

        controller.noteClaudeUsageLimit(resetAt: clock.addingTimeInterval(3600), message: "usage_limit")
        XCTAssertNil(controller.claudeUsageLine)
        XCTAssertEqual(stage.usageLines.last ?? nil, nil)

        clock = clock.addingTimeInterval(3601)
        controller.clearExpiredClaudeLimit()
        XCTAssertNotNil(controller.claudeUsageLine)
        XCTAssertEqual(stage.usageLines.last ?? nil, controller.claudeUsageLine)
        XCTAssertEqual(usageAlerts.count, 1)

        let weekTwoReset = clock.addingTimeInterval(10 * 24 * 60 * 60)
        backend.usage = ClaudeUsage(checkedAt: clock.addingTimeInterval(-60), windows: [
            ClaudeUsageWindow(id: "seven_day", kind: .weekly, label: "Weekly", usedPercent: 88, resetsAt: weekTwoReset),
        ])
        controller.refreshClaudeUsageIfNeeded(force: true)
        await until { self.usageAlerts.count == 2 }
        XCTAssertEqual(usageAlerts.count, 2)
        XCTAssertTrue(usageAlerts.last?.body.hasPrefix("88% of this week used, resets ") == true)
    }

    func testDoNotDisturbHoldsWeeklyUsageNotificationUntilTurnedOff() {
        let stage = FakeStage(log: Log())
        let backend = FakeBackend()
        var settings = Settings()
        settings.doNotDisturb = true
        let controller = makeController(backend: backend, stage: stage, settings: settings)
        let reset = clock.addingTimeInterval(2 * 24 * 60 * 60)
        controller.applyClaudeUsage(ClaudeUsage(checkedAt: clock, windows: [
            ClaudeUsageWindow(id: "seven_day", kind: .weekly, label: "Weekly", usedPercent: 85, resetsAt: reset),
        ]))
        XCTAssertNotNil(controller.claudeUsageLine)
        XCTAssertTrue(usageAlerts.isEmpty)

        controller.setDoNotDisturb(false)
        XCTAssertEqual(usageAlerts.count, 1)
        XCTAssertEqual(usageAlerts.first?.title, "Claude")
    }

    func testMacChannelsViewRendersAndClearsUsageWarningBannerAlongsideFocus() {
        let book = ChannelBook.build(
            kittens: [steve],
            threads: [],
            transcripts: [:],
            isReading: false,
            unreadable: 0,
            cantReachT3: false
        )
        let view = ChannelsView(frame: NSRect(origin: .zero, size: ChannelsWindow.size))
        view.readPriorities = { _ in Priorities(focus: "Ship the release", backlogs: [:]) }
        view.show(book)
        view.refreshPriorities()
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.banners.entries.map(\.id), ["focus"])

        let line = "Claude: 84% of this week used, resets Mon 8 PM · checked 4m ago"
        view.setUsageLine(line, symbol: "gauge.with.needle", tone: .warning)
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.banners.entries.map(\.id), ["focus", "usage"])
        XCTAssertEqual(view.banners.entries.last?.message, line)
        XCTAssertEqual(view.banners.entries.last?.tone, .warning)
        XCTAssertEqual(view.banners.entries.last?.symbol, "gauge.with.needle")
        XCTAssertEqual(view.banners.banners.count, 2)

        view.setUsageLine(nil)
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.banners.entries.map(\.id), ["focus"])
        XCTAssertEqual(view.banners.banners.count, 1)
    }

    func testUsageNotificationContentUsesClaudeTitleAndBody() {
        let content = NeedsYouNotifications.content(title: "Claude", body: "84% of this week used, resets Mon 8 PM")
        XCTAssertEqual(content.title, "Claude")
        XCTAssertEqual(content.body, "84% of this week used, resets Mon 8 PM")
    }

    func testPhonePageShowsUsageBannerOnlyWhenPresentAndHidesInSearchAndUnpair() {
        let book = ChannelBook.build(
            kittens: [steve],
            threads: [],
            transcripts: [:],
            isReading: false,
            unreadable: 0,
            cantReachT3: false
        )
        let line = "Claude: 84% of this week used, resets Mon 8 PM · checked 4m ago"
        var currentUsage: String? = nil
        var refusing = false
        let phone = PhoneScript(at: PhonePlace.home)
        phone.mac = { request in
            if refusing, request.path != "/pair" { return .status(401) }
            switch request.path {
            case "/hello":
                return .status(204)
            case "/events":
                let view = PhoneView(PhonePlace(request.query["key"] ?? PhonePlace.home, in: book), in: book, now: self.clock, usage: currentUsage)
                let data = (try? JSONEncoder().encode(view)) ?? Data()
                return .stream(String(decoding: data, as: UTF8.self))
            default:
                return nil
            }
        }
        phone.settle()
        XCTAssertTrue(phone.isHidden("usage"))
        XCTAssertEqual(phone.text("usage"), "")

        currentUsage = line
        phone.run("listen()")
        phone.settle()
        XCTAssertFalse(phone.isHidden("usage"))
        XCTAssertEqual(phone.text("usage"), line)

        phone.tap("#find")
        XCTAssertTrue(phone.isHidden("usage"))
        phone.tap("#searchcancel")
        XCTAssertFalse(phone.isHidden("usage"))

        refusing = true
        phone.run("listen()")
        phone.settle()
        XCTAssertTrue(phone.isHidden("usage"))
        XCTAssertEqual(phone.text("usage"), "")
    }
}
