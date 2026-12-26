import AppKit
import Foundation
@testable import Shades
import ShadesCore
import ShadesT3
import TestSupport
import XCTest

@MainActor
final class PhoneUsageSteadyTests: XCTestCase {
    private struct Refused: LocalizedError {
        var text: String
        var errorDescription: String? { text }
    }

    private final class Asked: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: [UsageQuery] = []
        func add(_ query: UsageQuery) { lock.withLock { kept.append(query) } }
        var queries: [UsageQuery] { lock.withLock { kept } }
    }

    private var clock = Date(timeIntervalSince1970: 1_765_332_000)
    private var stage: FakeStage!
    private let home = "/home/someone"

    private func controller(limits: Bool = true, reads: @escaping @Sendable (UsageQuery) async throws -> UsageSummary) -> AppController {
        let log = Log()
        stage = FakeStage(log: log)
        var settings = Settings()
        settings.phone = true
        var dependencies = AppDependencies.fakes(log: log, settings: settings)
        let read = clock
        if limits { dependencies.usageLimits = { DemoUsage.read(now: read) } }
        dependencies.usageSummary = reads
        return AppController(dependencies: dependencies, stage: stage, now: { self.clock })
    }

    private func limitsRefresh(_ controller: AppController) async {
        controller.refreshClaudeUsageIfNeeded()
        await until { controller.claudeUsageTask == nil && controller.usageBoardTask == nil }
    }

    func testThePhonesTotalsAreReadAgainEveryHalfHourEvenWithTheMacPageOpen() async throws {
        let asked = Asked()
        let home = home
        let controller = controller(reads: { query in
            asked.add(query)
            return DemoUsage.summary(query, home: home)
        })
        controller.usagePageOpened()
        await until { controller.usageBoardTask == nil }
        let afterOpen = asked.queries.count
        for _ in 0..<24 {
            clock = clock.addingTimeInterval(5 * 60 + 1)
            await limitsRefresh(controller)
        }
        let afterTwoHours = asked.queries.count
        XCTAssertGreaterThan(afterTwoHours, afterOpen, "the phone's totals should be read again about every 30 minutes")
    }

    func testControlAReadThatWorksIsAskedOncePerHalfHour() async {
        let asked = Asked()
        let home = home
        let controller = controller(reads: { query in
            asked.add(query)
            return DemoUsage.summary(query, home: home)
        })
        await limitsRefresh(controller)
        XCTAssertEqual(asked.queries.map(\.provisional), [true, true])
        for _ in 0..<5 {
            clock = clock.addingTimeInterval(5 * 60 + 1)
            await limitsRefresh(controller)
        }
        XCTAssertEqual(asked.queries.count, 2, "25 minutes on, nothing more has been asked")
        clock = clock.addingTimeInterval(5 * 60 + 1)
        await limitsRefresh(controller)
        XCTAssertEqual(asked.queries.count, 4, "half an hour on, it reads again")
    }

    func testAReadT3RefusesIsNotAskedAgainForHalfAnHour() async {
        let asked = Asked()
        let controller = controller(reads: { query in
            asked.add(query)
            throw Refused(text: "T3 said no.")
        })
        await limitsRefresh(controller)
        XCTAssertEqual(asked.queries.count, 1)
        for _ in 0..<5 {
            clock = clock.addingTimeInterval(5 * 60 + 1)
            await limitsRefresh(controller)
        }
        XCTAssertEqual(asked.queries.count, 1, "25 minutes on, T3 has been asked for usage \(asked.queries.count) times for the phone")
    }

    func testThePhoneStillGetsNewNumbersAfterTheMacWindowIsClosedOnUsage() async throws {
        let asked = Asked()
        let home = home
        let controller = controller(reads: { query in
            asked.add(query)
            return DemoUsage.summary(query, home: home)
        })

        let window = ChannelsWindow(defaults: nil)
        var closedWindow = 0
        window.onClose = {
            closedWindow += 1
            controller.channelsClosed()
        }
        window.view.onUsageOpened = { controller.usagePageOpened() }
        window.view.onUsageClosed = { controller.usagePageClosed() }
        window.window.setContentSize(ChannelsWindow.size)
        window.view.show(ChannelBook.build(kittens: [], threads: [], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false))
        window.view.openUsage()
        await until { controller.usageBoardTask == nil && asked.queries.count == 4 }
        XCTAssertEqual(asked.queries.map(\.provisional), [true, true, false, false])

        window.window.close()
        XCTAssertEqual(closedWindow, 1, "the window told the app it closed")
        XCTAssertFalse(controller.isUsageOpen, "a closed window isn't showing the usage page")

        clock = clock.addingTimeInterval(2 * 3600)
        await limitsRefresh(controller)
        clock = clock.addingTimeInterval(2 * 3600)
        await limitsRefresh(controller)
        XCTAssertGreaterThan(asked.queries.count, 4, "four hours after the window closed, the phone's numbers were read again")
    }

    private actor Gate {
        private var opened = false
        private var waiting: [CheckedContinuation<Void, Never>] = []
        func wait() async {
            if opened { return }
            await withCheckedContinuation { waiting.append($0) }
        }
        func open() {
            opened = true
            waiting.forEach { $0.resume() }
            waiting = []
        }
    }

    func testOpeningTheMacPageWhileThePhonesReadIsOutStillAsksForAFreshScan() async {
        let asked = Asked()
        let gate = Gate()
        let home = home
        let controller = controller(reads: { query in
            asked.add(query)
            await gate.wait()
            return DemoUsage.summary(query, home: home)
        })
        controller.refreshClaudeUsageIfNeeded()
        await until { controller.claudeUsageTask == nil && asked.queries.count == 1 }
        XCTAssertNotNil(controller.usageBoardTask, "the phone's read is out")
        controller.usagePageOpened()
        await gate.open()
        await until { controller.usageBoardTask == nil }
        XCTAssertEqual(asked.queries.map(\.provisional), [true, true, false, false], "the Mac's page asked for the last scan and then a fresh one")
        clock = clock.addingTimeInterval(20 * 60)
        await limitsRefresh(controller)
        XCTAssertEqual(asked.queries.map(\.provisional), [true, true, false, false], "and 20 minutes on, with the page still open, nothing has asked for a fresh one")
    }

    func testAPhoneBoardWithNothingNewIsTheSameASecondLater() throws {
        let board = UsageBoard.demo(at: clock, home: home)
        let first = try XCTUnwrap(PhoneUsage(board, now: clock))
        let second = try XCTUnwrap(PhoneUsage(board, now: clock.addingTimeInterval(1)))
        XCTAssertEqual(first, second, "nothing changed in a second")
    }

    func testTheHubSnapshotIsTheSameASecondLaterWhenNothingChanged() async throws {
        func comparable(_ controller: AppController) throws -> Data {
            var snapshot = controller.buildPhoneHubSnapshot().object
            snapshot.removeValue(forKey: "syncedAt")
            return try JSONSerialization.data(withJSONObject: snapshot, options: [.sortedKeys])
        }
        let home = home
        let without = controller(limits: false, reads: { _ in throw Refused(text: "unused") })
        let before = try comparable(without)
        clock = clock.addingTimeInterval(1)
        XCTAssertEqual(before, try comparable(without), "control: with no usage, a second changes nothing the hub is sent")

        let with = controller(reads: { DemoUsage.summary($0, home: home) })
        await limitsRefresh(with)
        XCTAssertNotNil(with.phoneUsage)
        let first = try comparable(with)
        clock = clock.addingTimeInterval(1)
        let second = try comparable(with)
        XCTAssertEqual(first.count, second.count)
        XCTAssertEqual(first, second, "with usage, a second later the snapshot's digest changes, so every sync uploads all \(second.count) bytes again")
    }

    func testAPhoneOnUsageIsSentNothingWhenNothingChanged() throws {
        let board = UsageBoard.demo(at: clock, home: home)
        let book = ChannelBook.build(kittens: [], threads: [], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false)
        let link = PhoneLink(keys: MemoryPhoneKeys(), grace: 20, hold: { book }, release: {}, act: { _ in }, sendPush: { _ in 201 }, now: { self.clock })
        link.refreshEvery = 0
        link.usageBoard = { PhoneUsage(board, now: self.clock) }
        var sent: [String] = []
        let stream = link.watch(PhonePlace.usage, page: nil, sendsProof: true)
        stream.attach(sink: { sent.append($0) }, onEnd: {})
        link.publish(book)
        let first = sent.count
        XCTAssertGreaterThanOrEqual(first, 1)
        for _ in 0..<10 {
            clock = clock.addingTimeInterval(0.2)
            link.publish(book)
        }
        XCTAssertEqual(sent.count, first, "ten updates in two seconds with nothing new sent the whole board \(sent.count - first) more times, \(sent.last?.utf8.count ?? 0) bytes each")
        stream.close()
    }

    func testWhatT3SaysWhenItRefusesNeverTakesAPathToTheHub() async throws {
        let said = "ENOENT: no such file or directory, open '/Users/someone/.claude/projects/-Users-someone-secret-client/0f6f2a52-1d5b-4f0e-9a3e-5c1c6f1f9f10.jsonl'"
        let controller = controller(reads: { _ in throw T3Error.rejected(said) })
        await limitsRefresh(controller)
        let snapshot = controller.buildPhoneHubSnapshot().object
        let usage = try XCTUnwrap(snapshot["usage"] as? [String: Any])
        let json = String(decoding: try JSONSerialization.data(withJSONObject: usage, options: [.sortedKeys]), as: UTF8.self)
        XCTAssertFalse(json.contains("projects"), "the hub's usage carries a folder and a session: \(usage["problem"] ?? "")")
    }
}
