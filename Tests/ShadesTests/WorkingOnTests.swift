import AppKit
@testable import Shades
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class WorkingOnTests: XCTestCase {
    private let steve = Kitten(name: "Steve", role: "The website", covers: "the site", folder: "/k/steve", usesInbox: true)
    private let now = Date(timeIntervalSince1970: 1_795_000_000)
    private let sentinel = "SENTINEL-STEP"

    private func ago(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }

    private func thread(_ id: String, _ status: AgentStatus = .running, in folder: String? = "/k/steve", run: String? = "r") -> AgentThread {
        AgentThread(id: id, title: "Tidy the page", projectTitle: nil, status: status, model: "m", updatedAt: now, projectPath: folder, lastRunID: run, activeRunID: status.isActive ? run : nil)
    }

    private func work(_ kind: RunWork.Kind? = .command, inARow: Int = 1, for minutes: Double = 4, underWay: Bool = true, moved: Double = 0, run: String = "r", over: Bool = false, list checklist: [RunWork.ListedStep] = []) -> RunWork {
        RunWork(id: run, startedAt: ago(40), endedAt: over ? ago(1) : nil, movedAt: ago(moved), latest: kind.map { RunWork.Latest(kind: $0, inARow: inARow, since: ago(minutes), endedAt: underWay ? nil : ago(moved)) }, checklist: checklist)
    }

    private func listed(_ words: String) -> [RunWork.ListedStep] {
        [RunWork.ListedStep("Read the page", state: .done), RunWork.ListedStep("Edit it", state: .done), RunWork.ListedStep(words, state: .underWay, since: ago(12))]
            + (4...6).map { RunWork.ListedStep("Later \($0)", state: .waiting) }
    }

    private func book(_ threads: [AgentThread], runs: [String: [RunWork]], waiting: Waiting = Waiting(), catsWork: Set<String> = [], onPhone: Set<String> = []) -> ChannelBook {
        let ask = { (id: String) in Exchange(id: "\(id)-e", asker: .you, askedAt: self.ago(40), ask: "Tidy the pricing page.") }
        return ChannelBook.build(
            kittens: [steve], threads: threads, transcripts: Dictionary(uniqueKeysWithValues: threads.filter { $0.projectPath != "/code/app" }.map { ($0.id, [ask($0.id)]) }), runs: runs,
            isReading: false, unreadable: 0, cantReachT3: false, waiting: waiting, catsWork: catsWork, onPhone: onPhone, hasPhone: true, now: now
        )
    }

    private func line(_ threads: [AgentThread], runs: [String: [RunWork]]) -> String? {
        let built = book(threads, runs: runs)
        return ChannelRows.rows(.activity, in: built).compactMap { row -> String? in
            guard case .issue(_, let waiting?) = row else { return nil }
            return CatWords.waitingOn(waiting, sayingItsWords: true, now: now)
        }.first
    }

    func testEachLineSaysWhatItsOnAndForHowLong() {
        let cases: [(RunWork?, String)] = [
            (work(list: listed("run the tests")), "Step 3 of 6: run the tests, 12 minutes"),
            (work(.edit, inARow: 3), "Editing files, 4 minutes"),
            (work(.edit, for: 0.9), "Editing a file"),
            (work(.command, for: 1), "Running a command, 1 minute"),
            (work(.command, inARow: 2, for: 72), "Running commands, 1 hour 12 minutes"),
            (work(.search, for: 120), "Searching, 2 hours"),
            (work(.read, for: 0), "Reading a file"),
            (work(.subtask, for: 25), "Running a subtask, 25 minutes"),
            (work(.tool, inARow: 4, for: 0), "Using its tools"),
            (work(nil), "Working on it, 40 minutes"),
            (work(underWay: false, moved: 2), "Thinking, 2 minutes"),
            (work(underWay: false, moved: 5), "Nothing new for 5 minutes"),
            (work(underWay: false, moved: 5, list: listed("run the tests")), "Step 3 of 6: run the tests, nothing new for 5 minutes"),
            (work(for: 90, moved: 90), "Running a command, 1 hour 30 minutes"),
            (nil, "Working on it"),
        ]
        for (work, words) in cases { XCTAssertEqual(line([thread("t")], runs: work.map { ["t": [$0]] } ?? [:]), words) }
        XCTAssertEqual(CatWords.waitingOn(.working(work(list: listed(sentinel)).workingOn(at: now)), now: now), "Step 3 of 6, 12 minutes", "a place that doesn't ask for a step's words doesn't get them")
    }

    func testOnlyTheRunThatsGoingSaysWhatTheThreadIsOn() {
        XCTAssertEqual(line([thread("t", run: "r2")], runs: ["t": [work(.edit, run: "r", over: true), work(.read, run: "r2")]]), "Reading a file, 4 minutes")
        XCTAssertEqual(line([thread("t", run: "r2")], runs: ["t": [work(.edit, run: "r")]]), "Working on it", "its next run has started and hasn't been read yet")
        XCTAssertEqual(line([thread("t", run: "r")], runs: ["t": [work(.edit, run: "r"), work(nil, run: "r2", over: true)]]), "Editing a file, 4 minutes")
        XCTAssertEqual(line([thread("t", run: nil)], runs: ["t": [work(.edit, run: "r")]]), "Editing a file, 4 minutes", "a T3 that doesn't name the run that's going")
    }

    func testAThreadThatNeedsYouOrIsOverSaysNothingAboutItsSteps() {
        for status in [AgentStatus.waitingForApproval, .waitingForAnswer, .failed, .interrupted] {
            let built = book([thread("t", status)], runs: ["t": [work()]])
            if case .working? = built.waitingOn["t"] { XCTFail("\(status)") }
        }
        var between = thread("t")
        between.turnEnded = true
        between.awaiting = .pullRequest(number: 4, checking: true)
        XCTAssertEqual(book([between], runs: ["t": [work()]]).waitingOn["t"], .pullRequest(4, checking: true))
    }

    func testTheChannelsReplyBarSaysTheSameAsActivity() throws {
        let built = book([thread("t")], runs: ["t": [work(list: listed("run the tests"))]])
        let post = try XCTUnwrap(ChannelRows.rows(.channel(.of(steve)), in: built).compactMap { row -> ThreadPost? in if case .parent(let post) = row { post } else { nil } }.first)
        XCTAssertEqual(ReplyBar(post, in: built).accessibilityWords(now: now), "Step 3 of 6: run the tests, 12 minutes")
    }

    func testNoRowChangesHeightOrRunsOffItsEdgeAsTheLineChanges() throws {
        let long = String(repeating: "Check the checkout button ", count: 8)
        let lines: [WorkingOn?] = [nil, work(nil).workingOn(at: now), work(.edit, for: 0).workingOn(at: now), work(list: listed(long)).workingOn(at: now), work(underWay: false, moved: 600, list: listed(long)).workingOn(at: now)]
        for width in [320.0, 700] {
            XCTAssertEqual(Set(lines.map { IssueRowView(thread: thread("t"), waitingOn: .working($0), now: { self.now }).fit(width: width) }).count, 1)
            let heights = lines.map { line -> CGFloat in
                let built = book([thread("t")], runs: [:])
                let parent = built.threads["t"]!.parent
                let row = MessageRowView(message: parent, look: ChannelSpeakerLook(parent.speaker, in: built))
                row.replyBar = ReplyBar(ThreadPost(built.threads["t"]!, waitingOn: .working(line), needsYou: false, isUnread: false), in: built)
                return row.fit(width: width)
            }
            XCTAssertEqual(Set(heights).count, 1, "\(heights)")
        }
        let bar = { (line: WorkingOn?) throws -> NSBitmapImageRep in
            let built = self.book([self.thread("t")], runs: [:])
            let parent = built.threads["t"]!.parent
            let row = MessageRowView(message: parent, look: ChannelSpeakerLook(parent.speaker, in: built))
            row.replyBar = ReplyBar(ThreadPost(built.threads["t"]!, waitingOn: .working(line), needsYou: false, isUnread: false), in: built)
            let host = QuietView(frame: NSRect(x: 0, y: 0, width: 320, height: row.fit(width: 320)))
            host.appearance = NSAppearance(named: .aqua)
            host.addSubview(row)
            row.frame = host.bounds
            return try XCTUnwrap(ChannelImages.bitmap(of: host, scale: 1))
        }
        let (short, cut) = (try bar(nil), try bar(lines[3]))
        for y in 0..<cut.pixelsHigh {
            for x in (cut.pixelsWide - 8)..<cut.pixelsWide { XCTAssertEqual(cut.colorAt(x: x, y: y), short.colorAt(x: x, y: y), "the bar stops before the row's edge") }
        }
    }

    func testThePhoneSaysWhatAWorkingThreadIsOnAndOnlySaysAStepsWordsForThreadsItOpens() throws {
        let cases: [(RunWork?, String)] = [
            (work(list: listed("run the tests")), "Step 3 of 6: run the tests, 12 minutes"),
            (work(.edit, inARow: 3), "Editing files, 4 minutes"),
            (work(underWay: false, moved: 2), "Thinking, 2 minutes"),
            (work(underWay: false, moved: 5), "Nothing new for 5 minutes"),
            (nil, "Working on it"),
        ]
        let steveKey = PhonePlace.key(.channel(.of(steve)))
        for (work, words) in cases {
            let built = book([thread("t")], runs: work.map { ["t": [$0]] } ?? [:])
            let activity = PhoneView(PhonePlace("activity", in: built), in: built, now: now)
            let channel = PhoneView(PhonePlace(steveKey, in: built), in: built, now: now)
            XCTAssertEqual(activity.rows.first { $0.kind == "issue" }?.text, words)
            XCTAssertEqual(channel.rows.first { $0.kind == "parent" }?.working, words)
        }

        var unread = thread("unread")
        unread.title = "Unread work"
        let cat = thread("cat", in: nil)
        let hidden = thread("hidden", in: nil)
        let talk = thread("talk", in: nil)
        var worker = thread("worker", in: "/code/app")
        worker.title = "Worker task"
        let all = [thread("t"), unread, cat, hidden, talk, worker]
        let runs = Dictionary(uniqueKeysWithValues: all.map { ($0.id, [work(list: listed($0.id == "t" ? "run the tests" : sentinel))]) })
        let ask = { (id: String) in Exchange(id: "\(id)-e", asker: .you, askedAt: self.ago(40), ask: "Tidy \(id).") }
        let transcripts = Dictionary(uniqueKeysWithValues: ["t", "cat", "hidden", "talk"].map { ($0, [ask($0)]) })

        let offPhone = ChannelBook.build(
            kittens: [steve], threads: all, transcripts: transcripts, runs: runs,
            isReading: false, unreadable: 0, cantReachT3: false,
            waiting: Waiting(shadesWork: [cat, hidden, talk, worker]),
            withShades: ["talk"], catsWork: ["cat", "hidden"], onPhone: [], hasPhone: true, now: now
        )
        let offActivity = PhoneView(PhonePlace("activity", in: offPhone), in: offPhone, now: now)
        let offIssues = Dictionary(uniqueKeysWithValues: offActivity.rows.filter { $0.kind == "issue" }.map { ($0.title ?? "", $0) })
        XCTAssertEqual(offIssues["Tidy the page"]?.text, "Step 3 of 6: run the tests, 12 minutes", "a kitten's thread the phone opens gets the step's words")
        XCTAssertEqual(offIssues["Tidy the page"]?.open, PhonePlace.key(.thread("t", in: .activity)))
        for title in ["Tidy cat.", "Tidy hidden.", "Tidy talk."] {
            let row = try XCTUnwrap(offIssues[title], title)
            XCTAssertEqual(row.text, "Step 3 of 6, 12 minutes", "threads that stay on the Mac never get a step's words on the phone: \(title)")
            XCTAssertNil(row.open, title)
            XCTAssertFalse(row.text?.contains(sentinel) == true, title)
        }
        for (title, id) in [("Unread work", "unread"), ("Worker task", "worker")] {
            let row = try XCTUnwrap(offIssues[title], title)
            XCTAssertEqual(row.text, "Step 3 of 6, 12 minutes", "an unread thread gets no step words until its messages are loaded: \(title)")
            XCTAssertEqual(row.open, PhonePlace.key(.thread(id, in: .activity)), "any listed Activity thread opens in-app on phone: \(title)")
            XCTAssertFalse(row.text?.contains(sentinel) == true, title)
        }
        for key in ["home", "activity", "threads", "shades", "t:cat@shades", "t:cat@activity", "t:hidden@shades", "t:talk@shades", "t:worker@activity", "t:unread@activity"] {
            let encoded = String(decoding: try JSONEncoder().encode(PhoneView(PhonePlace(key, in: offPhone), in: offPhone, now: now)), as: UTF8.self)
            XCTAssertFalse(encoded.contains(sentinel), key)
        }

        let shownOnPhone = ChannelBook.build(
            kittens: [steve], threads: all, transcripts: transcripts, runs: runs,
            isReading: false, unreadable: 0, cantReachT3: false,
            waiting: Waiting(shadesWork: [cat, hidden, talk, worker]),
            withShades: ["talk"], catsWork: ["cat", "hidden"], onPhone: ["cat"], hasPhone: true, now: now
        )
        let onActivity = PhoneView(PhonePlace("activity", in: shownOnPhone), in: shownOnPhone, now: now)
        let onIssues = Dictionary(uniqueKeysWithValues: onActivity.rows.filter { $0.kind == "issue" }.map { ($0.title ?? "", $0) })
        XCTAssertEqual(onIssues["Tidy cat."]?.text, "Step 3 of 6: \(sentinel), 12 minutes", "the cat's work shown on the phone opens there, so it gets the step's words")
        XCTAssertEqual(onIssues["Tidy cat."]?.open, PhonePlace.key(.thread("cat", in: .activity)))
        XCTAssertEqual(onIssues["Tidy hidden."]?.text, "Step 3 of 6, 12 minutes", "another piece of the cat's work still doesn't")
        XCTAssertNil(onIssues["Tidy hidden."]?.open)
        let shadesChannel = PhoneView(PhonePlace("shades", in: shownOnPhone), in: shownOnPhone, now: now)
        XCTAssertEqual(shadesChannel.rows.filter { $0.kind == "parent" }.map(\.working), ["Step 3 of 6: \(sentinel), 12 minutes"])
    }

    func testThePhonePacksAWorkingLineApartFromYourWords() throws {
        let built = book([thread("t")], runs: ["t": [work(list: listed(sentinel))]])
        let view = PhoneView(PhonePlace(PhonePlace.key(.channel(.of(steve))), in: built), in: built, now: now)
        let parts = view.parts().map { String(decoding: $0, as: UTF8.self) }
        XCTAssertTrue(parts.contains { $0.hasPrefix(#","working":"#) && $0.contains(sentinel) }, "the working line goes in a part of its own")
        XCTAssertFalse(parts.contains { $0.contains("Tidy the pricing page.") && $0.contains(sentinel) }, "never in the same part as your words")
    }

    func testAStepsWordsReachNoModelNoOtherThreadAndNoNotification() async throws {
        let backend = FakeBackend()
        let clock = now
        var alerts: [NeedsYouAlert] = []
        var saved: Inbox?
        backend.replyTo = { $0.text.hasPrefix("Below is the final report") ? [.finished(fullText: "DECISION: Merge it?")] : nil }
        let stage = FakeStage(log: Log())
        var settings = Settings()
        settings.privateFolders = PrivateFolders([])
        settings.notifyFinished = .on
        let controller = AppController(
            dependencies: AppDependencies(
                backend: backend, context: FakeContext(log: Log()), voice: FakeVoice(), inserter: FakeInserter(), keys: FakeKeys(), settings: settings, saveSettings: { _ in },
                kittens: { [steve] in [steve] }, home: NSTemporaryDirectory(), routerFolder: { "/shades/router" }, inbox: Inbox(since: .distantPast), saveInbox: { saved = $0 }, notify: { alerts.append($0) }
            ),
            stage: stage, now: { clock }
        )
        controller.threadListWait = 0
        controller.reportDelay = 0
        let launcher = thread("launcher", .completed, run: "l")
        var ended = thread("t", .completed)
        ended.startedByAgent = true
        ended.lastRunEndedAt = clock
        backend.said["t"] = [Exchange(id: "e", asker: .agent(threadID: "launcher"), askedAt: ago(40), ask: "Tidy it.", reply: "Tidied. Should I merge it?" + String(repeating: " More about it.", count: 60), repliedAt: clock, opensRun: "r")]
        backend.reports["t"] = backend.said["t"]?.first?.reply
        backend.runs["t"] = [EndedRun(id: "r", report: backend.reports["t"], startedAt: ago(40), endedAt: clock)]
        backend.work["t"] = [work(list: listed(sentinel))]
        backend.listed = [thread("t"), launcher]

        controller.threadsChanged([thread("t"), launcher])
        controller.channelsPressed(selecting: .activity)
        await until { self.shows(self.sentinel, controller) }
        XCTAssertTrue(shows(sentinel, controller), "The Kitty Litter's window has it")
        controller.messagesAction(.send("How's the page going?", to: .router, shownIn: .shades))
        await until { backend.sent.contains { $0.prompt.text.contains("How's the page going?") } }
        controller.messagesAction(.send("Make it wider.", to: .thread(id: "t", title: "Tidy the page"), shownIn: .of(steve)))
        await until { backend.sent.contains { $0.prompt.text.contains("Make it wider.") } }
        backend.listed = [ended, launcher]
        controller.threadsChanged([ended, launcher])
        for _ in 0..<4 { await until(seconds: 2) { controller.readers.isEmpty && controller.judging.isEmpty } }

        XCTAssertGreaterThan(backend.sent.count, 2)
        for sent in backend.sent { XCTAssertFalse(sent.prompt.text.contains(sentinel) || sent.prompt.title?.contains(sentinel) == true, sent.prompt.text) }
        XCTAssertFalse(String(describing: alerts).contains(sentinel))
        XCTAssertFalse(String(describing: controller.currentBubble).contains(sentinel))
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(saved), as: UTF8.self).contains(sentinel), "and none of it is kept on disk")
    }

    private func shows(_ words: String, _ controller: AppController) -> Bool {
        String(describing: controller.channels.open(threads: [])).contains(words)
    }

    func testVoiceOverHearsTheTimeTheRowShowsHoweverLongAgoItWasMade() {
        var clock = now
        let row = IssueRowView(thread: thread("t"), waitingOn: .working(work().workingOn(at: now)), now: { clock })
        XCTAssertEqual(row.accessibilityLabel(), "Tidy the page, Working, Running a command, 4 minutes")
        clock = now.addingTimeInterval(56 * 60)
        XCTAssertEqual(row.accessibilityLabel(), "Tidy the page, Working, Running a command, 1 hour")
    }

    func testWorkStepChecklistStaysInItsOpenThreadAndNeverLeaksToOtherViews() {
        let secretDone = "\(sentinel)-DONE"
        let secretWaiting = "\(sentinel)-WAIT"
        let finishedChecklist = [
            RunWork.ListedStep(secretDone, state: .done),
            RunWork.ListedStep(secretWaiting, state: .waiting),
        ]
        let liveChecklist = [
            RunWork.ListedStep(secretDone, state: .done),
            RunWork.ListedStep("run tests", state: .underWay, since: ago(4)),
            RunWork.ListedStep(secretWaiting, state: .waiting),
        ]
        let finished = thread("done", .completed)
        let live = thread("live", .running)
        let other = thread("other", .completed)
        let built = book(
            [finished, live, other],
            runs: [
                "done": [work(.edit, over: true, list: finishedChecklist)],
                "live": [work(.command, list: liveChecklist)],
            ]
        )

        let ownPane = ChannelPane(role: .thread)
        ownPane.frame = NSRect(x: 0, y: 0, width: 720, height: 600)
        ownPane.show(.thread("done", in: .channel(.of(steve))), in: built, isNewSelection: true)
        let ownWork = ownPane.views.compactMap { $0 as? WorkStepRow }
        XCTAssertEqual(ownWork.count, 1)
        XCTAssertTrue(ownWork[0].accessibilityLabel()?.contains(secretDone) == true)
        XCTAssertTrue(ownWork[0].accessibilityLabel()?.contains(secretWaiting) == true)

        let livePane = ChannelPane(role: .thread)
        livePane.frame = NSRect(x: 0, y: 0, width: 720, height: 600)
        livePane.show(.thread("live", in: .channel(.of(steve))), in: built, isNewSelection: true)
        XCTAssertTrue(livePane.views.compactMap { $0 as? WorkStepRow }.contains { $0.accessibilityLabel()?.contains(secretWaiting) == true })

        let otherPane = ChannelPane(role: .thread)
        otherPane.frame = NSRect(x: 0, y: 0, width: 720, height: 600)
        otherPane.show(.thread("other", in: .channel(.of(steve))), in: built, isNewSelection: true)
        XCTAssertTrue(otherPane.views.compactMap { $0 as? WorkStepRow }.isEmpty)
        XCTAssertFalse(otherPane.views.compactMap { $0.accessibilityLabel() }.joined(separator: "\n").contains(sentinel))

        for place in [ChannelPlace.channel(.of(steve)), .activity] {
            let placePane = ChannelPane(role: .place)
            placePane.frame = NSRect(x: 0, y: 0, width: 720, height: 600)
            placePane.show(ChannelSelection(place), in: built, isNewSelection: true)
            XCTAssertTrue(placePane.views.compactMap { $0 as? WorkStepRow }.isEmpty)
            let words = placePane.views.compactMap { $0.accessibilityLabel() }.joined(separator: "\n")
            XCTAssertFalse(words.contains(secretDone))
            XCTAssertFalse(words.contains(secretWaiting))
        }

        let activity = ActivityPageView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        activity.now = { self.now }
        activity.show(built)
        activity.layoutSubtreeIfNeeded()
        let activityLabels = activity.progressRows.compactMap { $0.accessibilityLabel() }.joined(separator: "\n")
        XCTAssertTrue(activityLabels.contains("run tests"), "the active step shows on its progress row")
        XCTAssertFalse(activityLabels.contains(secretDone))
        XCTAssertFalse(activityLabels.contains(secretWaiting))
        let longStep = String(repeating: "Check the checkout button ", count: 8)
        let heights = [
            ActivityProgressRow(thread: live, waitingOn: .working(work(nil).workingOn(at: now)), kittenName: "Steve", now: { self.now }).naturalHeight,
            ActivityProgressRow(thread: live, waitingOn: .working(work(list: listed(longStep)).workingOn(at: now)), kittenName: "Steve", now: { self.now }).naturalHeight,
            ActivityProgressRow(thread: live, waitingOn: .nothing, kittenName: "Steve", now: { self.now }).naturalHeight,
        ]
        XCTAssertEqual(Set(heights).count, 1, "Activity progress row height stays steady as the working line changes")
    }
}
