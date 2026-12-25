@testable import Shades
import ShadesCore
import XCTest

@MainActor
final class LauncherAsksTests: XCTestCase {
    private final class Clock {
        var now = Date(timeIntervalSince1970: 1_795_723_200)
    }

    private let clock = Clock()
    private var backend = FakeBackend()
    private lazy var controller = newlyStarted()

    private func newlyStarted() -> AppController {
        backend.scheduled = []
        return AppController(
            dependencies: AppDependencies(
                backend: backend,
                context: FakeContext(log: Log()),
                voice: FakeVoice(),
                inserter: FakeInserter(),
                keys: FakeKeys(),
                settings: Settings(),
                saveSettings: { _ in },
                kittens: { [] },
                routerFolder: { "/shades/router" },
                inbox: Inbox(since: clock.now)
            ),
            stage: FakeStage(log: Log()),
            now: { [clock] in clock.now }
        )
    }

    private func worker(_ id: String = "worker", run: String? = "run-1", status: AgentStatus = .running) -> AgentThread {
        AgentThread(id: id, title: "Build it", projectTitle: nil, status: status, model: "m", updatedAt: clock.now, lastRunID: run, startedByAgent: true)
    }

    private var launcher: AgentThread {
        AgentThread(id: "launcher", title: "Plan it", projectTitle: nil, status: .completed, model: "m", updatedAt: clock.now)
    }

    private func t3Says(_ starter: ThreadOrigin.Starter, about id: String = "worker") {
        backend.untraceable.remove(id)
        backend.origins[id] = ThreadOrigin(title: "Build it", projectPath: nil, startedBy: starter)
    }

    @discardableResult
    private func pass(over threads: [AgentThread], after seconds: TimeInterval = 3) async -> WorkRecord {
        clock.now += seconds
        return await controller.workRecord(of: threads)
    }

    private func passes(_ count: Int, over threads: [AgentThread], every seconds: TimeInterval = 3) async {
        for _ in 0..<count { await pass(over: threads, after: seconds) }
    }

    func testAThreadT3CantTraceIsntAskedAboutOnEveryPass() async {
        for listed in [1_000, 5_000] {
            for untraceable in [1, 5, 50] {
                backend = FakeBackend()
                controller = newlyStarted()
                let threads = (0..<listed).map { worker("w\($0)", status: $0 < untraceable ? .running : .completed) }
                for thread in threads.prefix(untraceable) { t3Says(.unknown, about: thread.id) }
                await passes(20, over: threads)
                XCTAssertLessThanOrEqual(
                    backend.originsAsked.count,
                    untraceable * 2,
                    "\(untraceable) threads T3 can't trace, of \(listed), were asked about \(backend.originsAsked.count) times in 20 passes. Each ask reads a thread's projection and holds up the window's record, so remember that T3 couldn't say"
                )
                XCTAssertEqual(Set(backend.originsAsked).count, untraceable, "each is still asked about")
            }
        }
    }

    func testAnHourOfPassesAsksAFewTimesAndNeverGivesUp() async {
        t3Says(.unknown)
        await passes(1_200, over: [worker()])
        XCTAssertLessThanOrEqual(backend.originsAsked.count, 10)
        XCTAssertGreaterThan(backend.originsAsked.count, 3, "a late answer still has to be found")

        backend = FakeBackend()
        controller = newlyStarted()
        backend.untraceable = ["worker"]
        await passes(1_200, over: [worker()])
        XCTAssertLessThanOrEqual(backend.originsAsked.count, 40, "a read that keeps failing backs off")
        XCTAssertGreaterThan(backend.originsAsked.count, 20, "but it's no answer, so it's tried again more often than one is")
    }

    func testAThreadsNextRunIsAskedAboutAtOnceAndThenItSaysWhoWaitsOnIt() async {
        t3Says(.unknown)
        await passes(200, over: [launcher, worker()])
        let asked = backend.originsAsked.count
        t3Says(.thread("launcher"))
        let threads = [launcher, worker(run: "run-2")]
        let record = await pass(over: threads)
        XCTAssertEqual(backend.originsAsked.count, asked + 1)
        XCTAssertEqual(record.launchers, ["worker": "launcher"])
        let work = UnfinishedWork(Dictionary(uniqueKeysWithValues: threads.map { ($0.id, $0) }), record: record)
        XCTAssertEqual(work.waitingOn(threads[0], asksYou: [], title: { $0.title }, now: clock.now), .worker("Build it"))

        await passes(200, over: threads)
        XCTAssertEqual(backend.originsAsked.count, asked + 1, "once T3 says, it's never asked again")
    }

    func testAnAnswerThatComesLateIsFoundWithoutANewRun() async {
        t3Says(.unknown)
        await pass(over: [launcher, worker()])
        t3Says(.thread("launcher"))
        let soon = await pass(over: [launcher, worker()])
        XCTAssertEqual(soon.launchers, [:])
        let later = await pass(over: [launcher, worker()], after: 30)
        XCTAssertEqual(later.launchers, ["worker": "launcher"])
    }

    func testAReadThatFailedIsTriedAgainSoonerThanAThreadT3CantTrace() async {
        for failure in [nil, ThreadOrigin.Starter.unread] {
            backend = FakeBackend()
            controller = newlyStarted()
            if let failure { t3Says(failure) } else { backend.untraceable = ["worker"] }
            await pass(over: [launcher, worker()])
            await pass(over: [launcher, worker()])
            XCTAssertEqual(backend.originsAsked.count, 1, "it isn't tried on every pass either")
            t3Says(.thread("launcher"))
            let record = await pass(over: [launcher, worker()])
            XCTAssertEqual(record.launchers, ["worker": "launcher"], "a failed read is never kept as T3's answer")
        }
    }

    func testAfterT3FailedForAnHourItsAnswerIsFoundWithinTwoMinutes() async {
        backend.untraceable = ["worker"]
        await passes(1_200, over: [launcher, worker()])
        t3Says(.thread("launcher"))
        await passes(39, over: [launcher, worker()])
        let record = await pass(over: [launcher, worker()])
        XCTAssertEqual(record.launchers, ["worker": "launcher"])
    }

    func testAThreadThatLeftTheListIsForgotten() async {
        t3Says(.unknown)
        await pass(over: [worker()])
        await pass(over: [launcher])
        await pass(over: [worker()])
        XCTAssertEqual(backend.originsAsked.count, 2, "what's remembered never outgrows the list")
    }

    func testAClockSetBackNeverKeepsAThreadFromBeingAskedAbout() async {
        t3Says(.unknown)
        await pass(over: [worker()])
        await pass(over: [worker()], after: -86_400)
        XCTAssertEqual(backend.originsAsked.count, 2)
    }
}
