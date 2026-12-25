@testable import Shades
import ShadesCore
import XCTest

@MainActor
final class PhoneUsageTests: XCTestCase {
    private let at = Date(timeIntervalSince1970: 1_765_332_000)
    private let home = "/home/someone"

    private func board() -> UsageBoard {
        let read = DemoUsage.read(now: at)
        let weeks = UsageReport.weeks(for: read.claude, now: at, local: .current)
        let queries = UsageReport.queries(weeks: weeks, local: .current, now: at, provisional: false)
        return UsageBoard(limits: read.providers, claude: read.claude, weeks: weeks, weekly: DemoUsage.summary(queries.weekly, home: home), daily: DemoUsage.summary(queries.daily, home: home), home: home)
    }

    private func config(usage: PhoneUsage?) -> PhoneHubSnapshot.Config {
        PhoneHubSnapshot.Config(
            macEnvironmentID: "mac-env-1",
            serverSendsScreen: false,
            privateFolders: nil,
            quickModel: .quick,
            frontierModel: .frontier,
            fallbackModel: .fallback,
            workMode: .fullAccess,
            channelNotifications: [:],
            notifyFinished: .off,
            doNotDisturb: false,
            followUpBehavior: .steer,
            lockdown: nil,
            usageLine: nil,
            usage: usage,
            claudeFallbackResetAt: nil,
            you: nil,
            userStoppedRuns: [:],
            repositoryByPath: [:],
            now: at
        )
    }

    func testThePhoneGetsTotalsAlreadyAddedUpAndNeverAFolderOrASession() throws {
        let usage = try XCTUnwrap(PhoneUsage(board(), now: at))
        let json = String(decoding: try JSONEncoder().encode(usage), as: UTF8.self)
        XCTAssertFalse(json.contains(home), "no folder on this Mac reaches the phone")
        XCTAssertFalse(json.contains("projects") || json.contains("sessions") || json.contains("~/"), json)
        XCTAssertEqual(usage.spans.map(\.id), ["week", "weeks", "month"])
        XCTAssertEqual(usage.limits.map(\.name), ["Claude", "Antigravity", "Codex"])
        XCTAssertEqual(usage.meter, "29% left")
        let opus = try XCTUnwrap(usage.spans[0].models.first { $0.name == "claude-opus-5-5" })
        XCTAssertTrue(opus.unpriced)
        XCTAssertTrue(opus.cost.hasPrefix("Unpriced"), opus.cost)
        XCTAssertFalse(usage.spans.flatMap(\.models).contains { $0.cost == "$0" && $0.unpriced })
    }

    func testTheHubSnapshotCarriesUsageOnlyWhenTheMacHasSome() throws {
        let book = ChannelBook.build(kittens: [], threads: [], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false)
        let without = PhoneHubSnapshot.build(book: book, kittens: [], priorities: Priorities(), config: config(usage: nil)).object
        XCTAssertNil(without["usage"])
        let usage = try XCTUnwrap(PhoneUsage(board(), now: at))
        let with = PhoneHubSnapshot.build(book: book, kittens: [], priorities: Priorities(), config: config(usage: usage)).object
        let sent = try XCTUnwrap(with["usage"] as? [String: Any])
        XCTAssertEqual((sent["spans"] as? [Any])?.count, 3)
        XCTAssertEqual(sent["meter"] as? String, "29% left")
    }

    func testNothingToShowMeansNoUsageForThePhone() {
        XCTAssertNil(PhoneUsage(UsageBoard(), now: at))
    }
}
