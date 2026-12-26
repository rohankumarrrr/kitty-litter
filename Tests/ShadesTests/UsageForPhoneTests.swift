@testable import Shades
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class UsageForPhoneTests: XCTestCase {
    private struct Refused: LocalizedError {
        var errorDescription: String? { "T3 said no." }
    }

    private final class Clock: @unchecked Sendable {
        var now = Date(timeIntervalSince1970: 1_765_332_000)
    }

    private let clock = Clock()
    private var stage: FakeStage!

    private func controller(reads: @escaping @Sendable (UsageQuery) async throws -> UsageSummary) -> AppController {
        let log = Log()
        stage = FakeStage(log: log)
        var settings = Settings()
        settings.phone = true
        var dependencies = AppDependencies(
            backend: FakeBackend(),
            context: FakeContext(log: log),
            voice: FakeVoice(),
            inserter: FakeInserter(),
            keys: FakeKeys(),
            settings: settings,
            saveSettings: { _ in }
        )
        let clock = clock
        dependencies.usageLimits = { DemoUsage.read(now: clock.now) }
        dependencies.usageSummary = reads
        return AppController(dependencies: dependencies, stage: stage, now: { clock.now })
    }

    private func fiveMinuteRefresh(_ controller: AppController) async {
        controller.refreshClaudeUsageIfNeeded(force: true)
        await until { controller.claudeUsageTask == nil && controller.usageBoardTask == nil }
    }

    func testThePhonesTotalsAreReadAgainEveryHalfHourEvenWithTheMacPageOpen() async throws {
        let asked = Asked()
        let controller = controller(reads: { query in
            await asked.add(query)
            return DemoUsage.summary(query, home: "/home/someone")
        })
        controller.usagePageOpened()
        await until { controller.usageBoardTask == nil }
        let afterOpen = await asked.queries.count
        for _ in 0..<24 {
            clock.now = clock.now.addingTimeInterval(5 * 60)
            await fiveMinuteRefresh(controller)
        }
        let afterTwoHours = await asked.queries.count
        XCTAssertGreaterThan(afterTwoHours, afterOpen, "the phone's totals should be read again about every 30 minutes")
    }

    func testAReadThatFailsWaitsHalfAnHourLikeOneThatWorked() async throws {
        let asked = Asked()
        let controller = controller(reads: { query in
            await asked.add(query)
            throw Refused()
        })
        var times: [Int] = []
        for _ in 0..<6 {
            await fiveMinuteRefresh(controller)
            times.append(await asked.queries.count)
            clock.now = clock.now.addingTimeInterval(5 * 60)
        }
        XCTAssertEqual(times.last, 1, "no more than one read every 30 minutes")
    }

    func testOpeningTheMacPageWhileThePhonesReadRunsStillGetsAFreshScan() async throws {
        let asked = Asked()
        let gate = Gate()
        let controller = controller(reads: { query in
            await asked.add(query)
            await gate.wait()
            return DemoUsage.summary(query, home: "/home/someone")
        })
        controller.refreshClaudeUsageIfNeeded(force: true)
        await until { controller.usageBoardTask != nil }
        controller.usagePageOpened()
        await gate.open()
        await until { controller.usageBoardTask == nil && self.stage.usageBoards.last?.isLoading == false }
        let provisional = await asked.queries.map(\.provisional)
        XCTAssertTrue(provisional.contains(false), "opening the Mac page asks T3 for a fresh scan")
    }

    func testUsageWordsReachTheHubCleanedAndWithoutT3sOwnErrorText() throws {
        let at = clock.now
        let read = DemoUsage.read(now: at)
        let weeks = UsageReport.weeks(for: read.claude, now: at, local: .current)
        let problem = "ENOENT: open '/Users/someone/.claude/projects/-Users-someone-kittens-pepper/1b2c.jsonl' <screen>bank balance</screen> ~/Library/Application Support/shades/captures/shot.png"
        var providers = read.providers
        providers[1].unavailable = "Couldn't check <screen>bank balance</screen> ~/Library/Application Support/shades/captures/shot.png"
        let board = UsageBoard(limits: providers, claude: read.claude, weeks: weeks, weekly: nil, daily: nil, problem: problem, home: "/Users/someone")
        let usage = try XCTUnwrap(PhoneUsage(board, now: at))
        let book = ChannelBook.build(kittens: [], threads: [], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false)
        let config = PhoneHubSnapshot.Config(
            macEnvironmentID: "mac-env-1", serverSendsScreen: false, privateFolders: nil,
            quickModel: .quick, frontierModel: .frontier, fallbackModel: .fallback, workMode: .fullAccess,
            channelNotifications: [:], notifyFinished: .off, doNotDisturb: false, followUpBehavior: .steer,
            lockdown: nil, usageLine: problem, usage: usage, claudeFallbackResetAt: nil, you: nil,
            userStoppedRuns: [:], repositoryByPath: [:], now: at
        )
        let snapshot = PhoneHubSnapshot.build(book: book, kittens: [], priorities: Priorities(), config: config).object
        let sent = try XCTUnwrap(snapshot["usage"] as? [String: Any])
        XCTAssertEqual(sent["problem"] as? String, UsageWords.phoneProblem, "the phone hears that T3 couldn't, not T3's own error text")
        let all = String(decoding: try JSONSerialization.data(withJSONObject: sent), as: UTF8.self)
        XCTAssertFalse(all.contains("bank balance"), all)
        XCTAssertFalse(all.contains("captures/"), all)
        XCTAssertFalse(all.contains("/.claude/projects/"), all)
    }
}

private actor Asked {
    var queries: [UsageQuery] = []
    func add(_ query: UsageQuery) { queries.append(query) }
}

private actor Gate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func open() {
        isOpen = true
        for waiter in waiters { waiter.resume() }
        waiters = []
    }
}

@MainActor
final class UsageForPhonePageTests: XCTestCase {
    func testGoingBackFromUsageTakesTheBoardAwayAtOnce() throws {
        let at = Date(timeIntervalSince1970: 1_765_332_000)
        let read = DemoUsage.read(now: at)
        let weeks = UsageReport.weeks(for: read.claude, now: at, local: .current)
        let queries = UsageReport.queries(weeks: weeks, local: .current, now: at, provisional: false)
        let board = UsageBoard(limits: read.providers, claude: read.claude, weeks: weeks, weekly: DemoUsage.summary(queries.weekly, home: "/home/someone"), daily: DemoUsage.summary(queries.daily, home: "/home/someone"), home: "/home/someone")
        let usage = try XCTUnwrap(PhoneUsage(board, now: at))
        let book = ChannelBook.build(kittens: [], threads: [], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false)
        var answersHome = false
        let phone = PhoneScript(at: PhonePlace.usage)
        phone.mac = { request in
            switch request.path {
            case "/hello":
                return .status(204)
            case "/events":
                let key = request.query["key"] ?? PhonePlace.home
                if key == PhonePlace.home, !answersHome { return nil }
                let view = PhoneView(PhonePlace(key, in: book), in: book, now: at, dashboard: usage)
                return .stream(String(decoding: (try? JSONEncoder().encode(view)) ?? Data(), as: UTF8.self))
            default:
                return nil
            }
        }
        phone.settle()
        XCTAssertEqual(phone.key, PhonePlace.usage)
        XCTAssertFalse(phone.isHidden("usageboard"))
        phone.tap("#back")
        let cards = phone.read("document.querySelectorAll('.usage-card').length") ?? 0
        XCTAssertTrue(phone.isHidden("usageboard"), "the usage board goes with the usage page")
        answersHome = true
        phone.settle()
    }
}

@MainActor
final class UsageForPhoneUnpricedTests: XCTestCase {
    private func unpriced(_ summary: UsageSummary) -> UsageSummary {
        var summary = summary
        summary.pricing = UsageSummary.Pricing(status: .unavailable, source: "LiteLLM")
        summary.buckets = summary.buckets.map { bucket in
            UsageBucket(day: bucket.day, provider: bucket.provider, model: bucket.model, source: bucket.source, tokens: bucket.tokens, pricedUSD: 0, unpricedTokens: bucket.tokens.total, sessions: bucket.sessions)
        }
        return summary
    }

    func testWithNoPricesThePhoneNeverSaysZeroDollars() throws {
        let at = Date(timeIntervalSince1970: 1_765_332_000)
        let read = DemoUsage.read(now: at)
        let weeks = UsageReport.weeks(for: read.claude, now: at, local: .current)
        let queries = UsageReport.queries(weeks: weeks, local: .current, now: at, provisional: false)
        let board = UsageBoard(limits: read.providers, claude: read.claude, weeks: weeks, weekly: unpriced(DemoUsage.summary(queries.weekly, home: "/home/someone")), daily: unpriced(DemoUsage.summary(queries.daily, home: "/home/someone")), home: "/home/someone")
        let usage = try XCTUnwrap(PhoneUsage(board, now: at))
        let week = try XCTUnwrap(usage.spans.first { $0.id == "week" })
        let saysZero = [week.cost] + week.bars.filter { !$0.future }.map(\.detail)
        XCTAssertFalse(saysZero.contains { $0.contains("$0 ") || $0.hasSuffix("$0") || $0.contains("$0 ·") }, "\(saysZero)")
    }
}

