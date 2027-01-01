@testable import Shades
import ShadesCore
import XCTest

final class UnfinishedWorkTests: XCTestCase {
    private let clawde = Kitten(name: "Clawde", role: "The system", covers: "", folder: "/k/clawde")
    private let steve = Kitten(name: "Steve Pawsniak", role: "Professional", covers: "", folder: "/k/steve")
    private let now = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date(timeIntervalSince1970: 1_000_000))!
    private var nextCheck: Date { now.addingTimeInterval(44 * 60) }

    private func thread(
        _ id: String,
        _ title: String = "Work",
        in folder: String? = "/k/clawde",
        status: AgentStatus = .completed,
        awaiting: AwaitedWork? = nil,
        settled: Bool = false,
        pullRequest: ThreadPullRequest? = nil,
        byAgent: Bool = true,
        limitedUntil: Date? = nil,
        on model: ModelChoice = .frontier
    ) -> AgentThread {
        AgentThread(
            id: id, title: title, projectTitle: nil, status: awaiting == nil ? status : .running, turnEnded: awaiting != nil, awaiting: awaiting, model: model.model, updatedAt: now,
            isSettled: settled, pullRequest: pullRequest, projectPath: folder, startedByAgent: byAgent, provider: model.provider, usageLimitResetAt: limitedUntil
        )
    }

    private func check(on thread: String, at next: Date? = nil, enabled: Bool = true) -> ScheduledTask {
        ScheduledTask(title: "Check", projectID: "p", enabled: enabled, schedule: .other("interval"), threadID: thread, nextRunAt: next ?? nextCheck)
    }

    private func book(_ threads: [AgentThread], doing: [String] = [], launchers: [String: String] = [:], schedules: [ScheduledTask]? = [], waiting: Waiting = Waiting(), catsWork: Set<String> = []) -> ChannelBook {
        let record = WorkRecord(doing: Dictionary(uniqueKeysWithValues: doing.map { ($0, clawde.id) }), launchers: launchers, schedules: schedules)
        return ChannelBook.build(kittens: [clawde, steve], threads: threads, transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false, waiting: waiting, catsWork: catsWork, record: record, now: now)
    }

    private func lines(_ book: ChannelBook) -> [String: String] {
        Dictionary(uniqueKeysWithValues: ChannelRows.rows(.activity, in: book).compactMap { row -> (String, String)? in
            guard case .issue(let thread, let waiting) = row else { return nil }
            return (thread.id, waiting.map { CatWords.waitingOn($0, now: now) } ?? CatWords.status(thread))
        })
    }

    private var between: [AgentThread] {
        [
            thread("coordinator", "Clawde: The launch"),
            thread("merged", "Clawde: Tidy the settings panel", in: "/code/app", settled: true, pullRequest: ThreadPullRequest(number: 31, state: "merged")),
            thread("threeMerges", "Clawde: Update the menus", in: "/code/app", pullRequest: ThreadPullRequest(number: 32, state: "open")),
            thread("refused", "Clawde: Publish the docs"),
        ]
    }
    private let launchedBetween = ["merged": "coordinator", "refused": "coordinator"]
    private var nextTime: String { nextCheck.formatted(date: .omitted, time: .shortened) }

    func testABuildWithNothingRunningStillShowsEachPieceAndWhatWakesIt() {
        let built = book(between, doing: ["merged", "threeMerges", "refused"], launchers: launchedBetween, schedules: [check(on: "coordinator")])
        XCTAssertEqual(lines(built), [
            "coordinator": "Next check \(nextTime)",
            "merged": "Nothing will wake this",
            "threeMerges": "Nothing will wake this",
            "refused": "Nothing will wake this",
        ])
    }

    func testTwoMergedWorkersWaitingForEachOtherAreStalledAndOneWaitingOnCIIsnt() {
        let merged = { (id: String, number: Int) in self.thread(id, in: "/code/app", settled: true, pullRequest: ThreadPullRequest(number: number, state: "merged")) }
        let checking = thread("checking", "Clawde: Build it", in: "/code/app", awaiting: .pullRequest(number: 14, checking: true), pullRequest: ThreadPullRequest(number: 14, state: "open", watched: true))
        let launchers = ["first": "coordinator", "second": "coordinator", "checking": "coordinator"]
        let waiting = [thread("coordinator"), merged("first", 12), merged("second", 13)]
        XCTAssertEqual(lines(book(waiting, doing: ["first", "second"], launchers: launchers)), [
            "coordinator": "Nothing will wake this", "first": "Nothing will wake this", "second": "Nothing will wake this",
        ])
        XCTAssertEqual(lines(book(waiting + [checking], doing: ["first", "second"], launchers: launchers)), [
            "coordinator": "Waiting on “Build it”", "first": "Nothing will wake this", "second": "Nothing will wake this", "checking": "Waiting on CI for PR #14",
        ])
    }

    func testWithoutDoingOnlyTheOpenPullRequestIsKnownToBeUnfinished() {
        let built = book(between, launchers: launchedBetween, schedules: [check(on: "coordinator")])
        XCTAssertEqual(lines(built), ["threeMerges": "Nothing will wake this"])
    }

    func testFinishedWorkLeavesAndSoDoesTheThreadThatLaunchedIt() {
        let built = book([thread("launcher"), thread("worker"), thread("merged", pullRequest: ThreadPullRequest(number: 1, state: "merged"))], launchers: ["worker": "launcher", "merged": "launcher"])
        XCTAssertEqual(lines(built), [:])
        XCTAssertEqual(lines(book([thread("closed", settled: true, pullRequest: ThreadPullRequest(number: 1, state: "open"))])), [:], "settled with its pull request left open")
    }

    func testAStandingRoutineNeverSitsInProgressBetweenRuns() {
        let routines = [thread("daily", "Daily check"), thread("site", "Site report", in: "/k/steve", settled: true), thread("kittens", "Kittens check"), thread("old", "A fix it once launched")]
        let built = book(routines, launchers: ["old": "kittens"], schedules: routines.prefix(3).map { check(on: $0.id) })
        XCTAssertEqual(lines(built), [:])
        var running = routines
        running[0].status = .running
        XCTAssertEqual(lines(book(running, schedules: [check(on: "daily")])), ["daily": "Working on it"], "while it runs it's there, as any thread is")
        for ended in [AgentStatus.failed, .interrupted] {
            let last = [thread("daily", status: ended)]
            XCTAssertEqual(lines(book(last, schedules: [check(on: "daily")])), [:], "its next run tries again")
            XCTAssertEqual(lines(book(last, doing: ["daily"], schedules: [check(on: "daily")])), ["daily": "Next check \(nextTime)"], "unless it's under Doing")
            XCTAssertEqual(lines(book(last, schedules: [check(on: "daily", enabled: false)])), ["daily": "Nothing will wake this"], "a routine that's off won't")
        }
    }

    func testEachThingItCanWaitOnHasItsOwnLine() {
        let tomorrow = now.addingTimeInterval(24 * 60 * 60)
        let cases: [(String, AgentThread, [ScheduledTask], String)] = [
            ("CI", thread("t", awaiting: .pullRequest(number: 12, checking: true)), [], "Waiting on CI for PR #12"),
            ("a review", thread("t", awaiting: .pullRequest(number: 12, checking: false)), [], "Watching PR #12"),
            ("a reviewer", thread("t", awaiting: .worker(title: "Review the fix")), [], "Waiting on “Review the fix”"),
            ("a task", thread("t", awaiting: .backgroundTask), [], "Waiting on a background task"),
            ("its check", thread("t"), [check(on: "t")], "Next check \(nextTime)"),
            ("the soonest check", thread("t"), [check(on: "t", at: tomorrow), check(on: "t")], "Next check \(nextTime)"),
            ("a check that's off", thread("t"), [check(on: "t", enabled: false)], "Nothing will wake this"),
            ("another thread's check", thread("t"), [check(on: "other")], "Nothing will wake this"),
            ("Claude", thread("t", status: .failed, limitedUntil: nextCheck), [], "Waiting for Claude until \(nextTime)"),
            ("the fallback's own limit", thread("t", status: .failed, limitedUntil: nextCheck, on: .fallback), [], "Nothing will wake this"),
            ("a limit that's over", thread("t", status: .failed, limitedUntil: now), [], "Nothing will wake this"),
        ]
        for (name, thread, schedules, line) in cases {
            XCTAssertEqual(lines(book([thread], doing: ["t"], schedules: schedules)), ["t": line], name)
        }
        let later = lines(book([thread("t")], doing: ["t"], schedules: [check(on: "t", at: tomorrow)]))["t"]
        XCTAssertEqual(later?.contains(tomorrow.formatted(.dateTime.weekday(.abbreviated))), true, "another day is named")
    }

    func testALauncherWaitsOnAWorkerOnlyWhileThatWorkerWillMove() {
        let launchers = ["worker": "launcher"]
        let launcher = thread("launcher", byAgent: false)
        XCTAssertEqual(lines(book([launcher, thread("worker", "Clawde: Build it", status: .running)], launchers: launchers))["launcher"], "Waiting on “Build it”")
        XCTAssertEqual(lines(book([launcher, thread("worker", "Clawde: Build it")], doing: ["worker"], launchers: launchers, schedules: [check(on: "worker")]))["launcher"], "Waiting on “Build it”")
        let stuck = book([launcher, thread("worker")], doing: ["worker"], launchers: launchers)
        XCTAssertEqual(lines(stuck), ["launcher": "Nothing will wake this", "worker": "Nothing will wake this"], "a stalled worker wakes nobody")
        let loop = book([thread("a"), thread("b")], doing: ["a"], launchers: ["a": "b", "b": "a"])
        XCTAssertEqual(lines(loop), ["a": "Nothing will wake this", "b": "Nothing will wake this"], "two that name each other still end")
    }

    func testWhatWaitsOnYouPointsAtItsRowInsteadOfMakingAnother() {
        let decision = InboxEntry(id: "d", kind: .decision, text: "Merge them?", threadID: "t", threadTitle: "Work", at: now)
        let built = book([thread("t")], doing: ["t"], waiting: Waiting(reports: [decision]))
        XCTAssertEqual(lines(built), ["t": "Waiting on you, above"])
        XCTAssertEqual(ChannelRows.rows(.activity, in: built).filter { $0 == .report(decision) }.count, 1)
        XCTAssertEqual(built.waiting.count, 1, "and it counts once")

        XCTAssertEqual(lines(book([thread("t", status: .running)], waiting: Waiting(reports: [decision]))), ["t": "Working on it"], "a row you haven't answered doesn't hide that it's working again")
        XCTAssertEqual(lines(book([thread("t", awaiting: .backgroundTask)], waiting: Waiting(reports: [decision]))), ["t": "Waiting on you, above"], "your answer comes before what it left running")

        var ignored = thread("i")
        ignored.status = .waitingForApproval
        XCTAssertEqual(lines(book([ignored])), ["i": "Needs you"], "a card you ignored isn't above")
    }

    func testItNeverCallsWorkStalledWhenItCouldntReadTheSchedules() {
        XCTAssertEqual(lines(book([thread("t")], doing: ["t"], schedules: nil)), ["t": "Done"])
    }

    func testWorkNoKittenOwnsShowsOnlyUnderTheKittenWhoseThreadLaunchedIt() {
        let helper = thread("helper", "Bring two checkouts up to date", in: nil, status: .running)
        let test = thread("test", "Shades test: a connection", in: nil, status: .running)
        let stranger = thread("stranger", "Plan a trip", in: "/code/trips", status: .completed, pullRequest: ThreadPullRequest(number: 3, state: "open"), byAgent: false)
        let cats = thread("cats", "Fix: this", in: nil, status: .running)
        let launchers = ["helper": "launcher", "test": "launcher", "cats": "launcher"]
        let built = book([thread("launcher"), helper, test, stranger, cats], launchers: launchers, waiting: Waiting(shadesWork: [helper, cats]), catsWork: ["cats"])
        XCTAssertEqual(built.issues.first { $0.kitten == clawde }?.threads.map(\.id).sorted(), ["helper", "launcher"])
        XCTAssertEqual(built.waiting.shadesWork.map(\.id), ["cats"], "never in two places")
        XCTAssertNil(lines(built)["stranger"])
        XCTAssertNil(built.threads["helper"], "and it isn't in the kitten's channel")
        XCTAssertEqual(lines(book([stranger], doing: ["stranger"])), ["stranger": "Nothing will wake this"], "unless a kitten's Doing names it")
    }

    func testThePhoneSaysTheSameAsTheWindow() throws {
        let built = book(between, doing: ["merged", "refused"], launchers: launchedBetween, schedules: [check(on: "coordinator")])
        let rows = PhoneView(PhonePlace("activity", in: built), in: built, now: now).rows.filter { $0.kind == "issue" }
        XCTAssertEqual(rows.compactMap(\.text).sorted(), lines(built).values.sorted())
        XCTAssertEqual(rows.filter { $0.stalled == true }.count, 3)
        XCTAssertEqual(rows.first { $0.text == "Next check \(nextTime)" }?.detail, "just now", "what it waits on takes the place of Done")
        XCTAssertEqual(CatWords.details(thread("f", status: .failed), .nothing, now: now), ["just now", "Failed"], "but never of how it went")
        XCTAssertEqual(CatWords.details(thread("f", status: .idle), .nothing, now: now), ["just now", "Idle"])
    }

    @MainActor
    func testVoiceOverHearsWhatARowIsWaitingOn() {
        let label = { (thread: AgentThread, waiting: WaitingOn?) in ActivityProgressRow(thread: thread, waitingOn: waiting, now: { self.now }).accessibilityLabel() }
        XCTAssertEqual(label(thread("t", "Build it"), .nothing), "Build it, Nothing will wake this")
        XCTAssertEqual(label(thread("t", "Build it", status: .failed), .nothing), "Build it, Failed, Nothing will wake this")
        XCTAssertEqual(label(thread("t", "Build it", status: .running), nil), "Build it, Working")
    }

    func testTheSelfCheckNamesAKittenWhoseDoingLeavesWorkOut() {
        let threads = [
            thread("kept", status: .running), thread("left", status: .running), thread("routine", status: .running),
            thread("yours", status: .running, byAgent: false), thread("test", "Shades test: a connection", status: .running), thread("finished"),
        ]
        let backlogs = [clawde.id: Backlog(reading: "## Doing\n- 2026-11-20 · Build it · thread kept\n- Something with no thread\n- 2026-11-20 · Gone · thread archived\n## Next\n- Later on\n")]
        let gaps = DoingGaps.found(for: [clawde, steve], backlogs: backlogs, threads: threads, schedules: [check(on: "routine")])
        XCTAssertEqual(gaps, [DoingGaps(kitten: "Clawde", workersLeftOut: 1, linesWithoutAThread: 2)])
        let findings = HealthCheck.findings(from: HealthFacts(doingGaps: gaps))
        let finding = findings.first { $0.check == "doing: Clawde" }
        XCTAssertEqual(finding?.problem, "1 of Clawde's threads at work isn't under Doing in its backlog.md, so if one stops early, Activity can't tell it isn't finished. 2 lines under Clawde's Doing name no thread T3 lists, so Activity can't show them.")
        XCTAssertEqual(finding?.advice, true, "so it never makes the app look broken to install.sh")
    }
}
