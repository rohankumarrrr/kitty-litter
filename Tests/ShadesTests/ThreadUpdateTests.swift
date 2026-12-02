@testable import Shades
import ShadesCore
import XCTest

@MainActor
final class ThreadUpdateTests: XCTestCase {
    private let clock = Date(timeIntervalSince1970: 1_795_723_200)
    private let kittens = [
        Kitten(name: "Builder", role: "Coding", covers: "the app being built", folder: "/k/builder", usesInbox: true),
        Kitten(name: "Rules", role: "The system", covers: "the rules", folder: "/k/rules", seesScreen: false),
    ]

    private func threads(_ count: Int) -> [AgentThread] {
        (0..<count).map { index in
            let isRunning = index % 4 == 1
            let isStopped = index % 4 == 2
            return AgentThread(
                id: "t\(index)",
                title: "Work \(index)",
                projectTitle: nil,
                status: isRunning ? .running : isStopped ? .failed : .completed,
                model: "claude-opus-5-5",
                updatedAt: clock.addingTimeInterval(-7200),
                projectPath: index % 4 == 3 ? "/code/site" : "/k/builder",
                lastRunID: "run-\(index)",
                lastRunEndedAt: isRunning ? nil : clock.addingTimeInterval(-7200),
                lastRunStartedAt: clock.addingTimeInterval(-7500),
                provider: "claudeAgent",
                stoppedByUsageLimit: isStopped,
                usageLimitResetAt: isStopped ? clock.addingTimeInterval(-3600) : nil
            )
        }
    }

    private func readsOfTheKittensFiles(inAnUpdateWith count: Int) -> Int {
        var reads = 0
        let controller = AppController(
            dependencies: AppDependencies(
                backend: FakeBackend(),
                context: FakeContext(log: Log()),
                voice: FakeVoice(),
                inserter: FakeInserter(),
                keys: FakeKeys(),
                settings: Settings(),
                saveSettings: { _ in },
                kittens: { [kittens] in
                    reads += 1
                    return kittens
                },
                routerFolder: { "/shades/router" },
                inbox: Inbox(since: clock)
            ),
            stage: FakeStage(log: Log()),
            now: { [clock] in clock }
        )
        let threads = threads(count)
        controller.threadsChanged(threads)
        reads = 0
        controller.threadsChanged(threads)
        return reads
    }

    func testAnUpdateReadsTheKittensFilesNoMoreOftenHoweverManyThreadsThereAre() {
        XCTAssertEqual(
            readsOfTheKittensFiles(inAnUpdateWith: 400),
            readsOfTheKittensFiles(inAnUpdateWith: 4),
            "T3 sends several updates a second while agents work, and reading every kitten.json for each thread holds the main thread, and the window and the phone with it, for seconds. Rule threads out by what's in memory first, and load the kittens once"
        )
    }
}
