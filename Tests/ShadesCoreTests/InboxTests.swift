import ShadesCore
import XCTest

final class InboxTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000)

    private func thread(
        _ id: String = "t",
        run: String? = "run-1",
        status: AgentStatus = .completed,
        ended: TimeInterval = 10
    ) -> AgentThread {
        AgentThread(
            id: id,
            title: "Clawde: Work",
            projectTitle: nil,
            status: status,
            model: "m",
            updatedAt: start.addingTimeInterval(ended),
            lastRunID: run,
            lastRunEndedAt: start.addingTimeInterval(ended)
        )
    }

    private func counter() -> () -> String {
        var count = 0
        return {
            count += 1
            return "row-\(count)"
        }
    }

    func testAChangeItAskedForWaitsWhateverTheThreadSaysNext() throws {
        var inbox = Inbox(since: start)
        let change = ChangeRequest(file: "/k/c/.claude/settings.json", replace: "a", with: "b", why: nil)
        let entry = InboxEntry(id: "c", kind: .decision, text: "Asks to change it.", threadID: "t", threadTitle: "Clawde: Work", at: start, change: change)
        inbox.ask(entry, startedBy: .you, held: false)
        inbox.ask(InboxEntry(id: "c2", kind: .decision, text: "Again.", threadID: "u", threadTitle: "Clawde: Other", at: start, change: change), startedBy: .you, held: false)
        XCTAssertEqual(inbox.entries.map(\.id), ["c"], "the same change isn't asked twice, from any thread")
        XCTAssertEqual(inbox.entries.first?.change?.alsoAskedIn, ["u"], "but the other thread that asked hears what you decided")
        inbox.ask(InboxEntry(id: "c3", kind: .decision, text: "Again.", threadID: "u", threadTitle: "Clawde: Other", at: start, change: change), startedBy: .you, held: false)
        XCTAssertEqual(inbox.entries.first?.change?.alsoAskedIn, ["u"], "once")

        inbox.flag("Merge it?", from: thread(), startedBy: .you, at: start, id: "f")
        inbox.file(SortedReport(decision: "Ship it?"), from: thread(), startedBy: .you, at: start, id: counter())
        inbox.file(SortedReport(note: "By the way."), from: thread(run: "run-2"), startedBy: .you, at: start, id: counter())
        XCTAssertEqual(inbox.entries.first { $0.id == "c" }?.text, entry.text, "still there, with nothing under it")
        XCTAssertNil(inbox.entries.first { $0.id == "c" }?.answer)
        XCTAssertEqual(inbox.entries.filter { $0.change == nil }.map(\.text), ["By the way."], "a report that doesn't ask takes its decision away")
        XCTAssertEqual(inbox.entries.filter { $0.change == nil }.map(\.kind), [.note])
        let saved = try JSONDecoder().decode(Inbox.self, from: JSONEncoder().encode(inbox))
        XCTAssertEqual(saved.entries.first { $0.id == "c" }?.change, inbox.entries.first { $0.id == "c" }?.change)
    }

    private func asked(at raised: Date) -> (Inbox, AgentThread) {
        var inbox = Inbox(since: start)
        var asking = thread()
        asking.lastRunEndedAt = raised
        inbox.file(SortedReport(decision: "Pick one?"), from: asking, startedBy: .you, at: raised, id: { "row" })
        return (inbox, asking)
    }

    func testATurnYouDidntStartLeavesTheRowWaiting() {
        var (inbox, thread) = asked(at: start)
        thread.lastMessageAt = start.addingTimeInterval(30)
        thread.lastRunStartedAt = start.addingTimeInterval(30)
        inbox.follow([thread], at: start.addingTimeInterval(40))
        XCTAssertEqual(inbox.entries.map(\.needsYou), [true], "a worker's line or a check doesn't answer you")
        XCTAssertEqual(inbox.record.visits.map(\.exit), [nil])
    }

    func testYourWordsAnswerARowEvenIfAWakeCameAfter() {
        var (inbox, thread) = asked(at: start)
        thread.lastWordsFromYouAt = start.addingTimeInterval(10)
        thread.lastMessageAt = start.addingTimeInterval(30)
        thread.lastRunStartedAt = start.addingTimeInterval(30)
        inbox.follow([thread], at: start.addingTimeInterval(40))
        XCTAssertEqual(inbox.entries.map(\.needsYou), [false])
        XCTAssertEqual(inbox.record.visits.map(\.exit), [.replied])
        inbox.follow([thread], at: start.addingTimeInterval(41))
        XCTAssertEqual(inbox.entries, [], "and the wake after your words isn't the answer you're waiting for")
        XCTAssertEqual(inbox.record.visits.map(\.exit), [.replied])
    }

    func testTheAppsOwnNoteIsntYourAnswerWhicheverArrivesFirst() {
        var (inbox, thread) = asked(at: start)
        inbox.appWillWrite(to: thread.id, at: start.addingTimeInterval(10))
        thread.lastWordsFromYouAt = start.addingTimeInterval(11)
        thread.lastMessageAt = start.addingTimeInterval(11)
        thread.lastRunStartedAt = start.addingTimeInterval(12)
        inbox.follow([thread], at: start.addingTimeInterval(13))
        inbox.follow([thread], at: start.addingTimeInterval(14))
        XCTAssertEqual(inbox.entries.map(\.needsYou), [true])
        XCTAssertEqual(inbox.record.visits.map(\.exit), [nil])
    }

    private enum Filed: CaseIterable {
        case decision, shipped, note, saidInBubble
    }

    private enum Ending: CaseIterable {
        case archived, settled, merged, closed, answeredByYou, notedByTheApp, wokenByAnother
    }

    private func row(_ filed: Filed, repliedTo: Bool) -> (Inbox, AgentThread) {
        var inbox = Inbox(since: start)
        var asking = thread()
        asking.pullRequest = ThreadPullRequest(number: 7, state: "open")
        let at = start.addingTimeInterval(10)
        switch filed {
        case .decision: inbox.file(SortedReport(decision: "Pick one?"), from: asking, startedBy: .you, at: at, id: { "row" })
        case .shipped: inbox.file(SortedReport(shipped: "It's live."), from: asking, startedBy: .you, at: at, id: { "row" })
        case .note: inbox.file(SortedReport(note: "By the way."), from: asking, startedBy: .you, at: at, id: { "row" })
        case .saidInBubble: _ = inbox.fileSaid(SortedReport(shipped: "It's live."), from: asking, at: at, id: { "row" })
        }
        if repliedTo { inbox.markReplied("row", at: start.addingTimeInterval(20)) }
        return (inbox, asking)
    }

    private func end(_ thread: AgentThread, _ ending: Ending, in inbox: inout Inbox) -> AgentThread {
        var ended = thread
        let at = start.addingTimeInterval(30)
        switch ending {
        case .archived: return self.thread("another")
        case .settled: ended.settledAt = at
        case .merged: ended.pullRequest?.state = "merged"
        case .closed: ended.pullRequest?.state = "closed"
        case .answeredByYou, .notedByTheApp, .wokenByAnother:
            if ending == .notedByTheApp { inbox.appWillWrite(to: ended.id, at: at) }
            if ending != .wokenByAnother { ended.lastWordsFromYouAt = at }
            ended.lastMessageAt = at
            ended.lastRunStartedAt = at.addingTimeInterval(1)
        }
        return ended
    }

    func testFollowingTheThreadsSaysTheInboxChangedOnlyWhenItDidHoweverARowEnds() throws {
        for filed in Filed.allCases {
            for repliedTo in [false, true] {
                for ending in Ending.allCases {
                    let name = "a \(filed) row \(repliedTo ? "you replied to" : "you left"), \(ending)"
                    var (inbox, thread) = row(filed, repliedTo: repliedTo)
                    let threads = [end(thread, ending, in: &inbox)]
                    let rows = inbox.entries
                    let changed = inbox.follow(threads, at: start.addingTimeInterval(40))
                    XCTAssertEqual(changed, inbox.entries != rows, name)

                    let settled = inbox
                    let changedAgain = inbox.follow(threads, at: start.addingTimeInterval(50))
                    XCTAssertFalse(changedAgain, "\(name): the same threads again changed nothing, and saying they did writes the whole inbox on every update from T3")
                    XCTAssertEqual(inbox, settled, name)

                    var loaded = try JSONDecoder().decode(Inbox.self, from: JSONEncoder().encode(inbox))
                    XCTAssertFalse(loaded.follow(threads, at: start.addingTimeInterval(60)), "\(name), after a restart")
                }
            }
        }
    }

    func testARowYouAskedOnStopsWaitingToHearBackOnceItsThreadEnds() {
        let exits: [Ending: WaitingVisit.Exit] = [.archived: .archived, .settled: .settled, .merged: .pullRequestMerged, .closed: .pullRequestClosed]
        for (ending, exit) in exits {
            var (shipped, thread) = row(.shipped, repliedTo: true)
            XCTAssertNotNil(shipped.entries.first?.repliedAt)
            XCTAssertTrue(shipped.follow([end(thread, ending, in: &shipped)], at: start.addingTimeInterval(40)), "\(ending)")
            XCTAssertEqual(shipped.entries.map(\.repliedAt), [nil], "\(ending): the row stays and stops waiting to hear back")

            var (asked, asking) = row(.decision, repliedTo: false)
            XCTAssertTrue(asked.follow([end(asking, ending, in: &asked)], at: start.addingTimeInterval(40)), "\(ending)")
            XCTAssertEqual(asked.entries, [], "\(ending)")
            XCTAssertEqual(asked.record.visits.map(\.exit), [exit], "the record says how it left")
        }
    }

    func testForgettingWhatYouSentTheServerIsAChangeOnlyOnce() {
        var (inbox, thread) = row(.shipped, repliedTo: false)
        inbox.sentToServer.sent(SentToServer.Message("Fix it.", in: "t", for: "builder", withScreen: false, correction: false, at: start))
        let tomorrow = start.addingTimeInterval(25 * 3600)
        XCTAssertTrue(inbox.follow([thread], at: tomorrow))
        XCTAssertFalse(inbox.follow([thread], at: tomorrow))
        thread.settledAt = tomorrow
        XCTAssertFalse(inbox.follow([thread], at: tomorrow))
    }

    func testAnotherDecisionFromTheSameThreadUpdatesItsRow() {
        var (inbox, thread) = asked(at: start)
        thread.lastRunID = "run-2"
        XCTAssertFalse(inbox.file(SortedReport(decision: "Pick one of four?"), from: thread, startedBy: .you, at: start.addingTimeInterval(20), id: { "new" }), "no second notice")
        XCTAssertEqual(inbox.entries.map(\.id), ["row"])
        XCTAssertEqual(inbox.entries.map(\.text), ["Pick one of four?"])
        XCTAssertEqual(inbox.entries.map(\.at), [start], "it came when it first asked")
        XCTAssertEqual(inbox.record.visits.map(\.text), ["Pick one of four?"])
        XCTAssertEqual(inbox.record.visits.map(\.updates), [1])
    }

    func testARecordFromBeforeTextsLoadsAndOldExitsDontCount() throws {
        let old = #"{"visits":[{"row":"r","threadID":"t","threadTitle":"T","startedBy":"you","held":false,"source":"sorter","enteredAt":"2026-11-25T07:34:00Z","leftAt":"2026-11-25T07:36:00Z","exit":"turnWithoutYou"}]}"#
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data(old.utf8).write(to: folder.appendingPathComponent(WaitingRecord.fileName))
        let record = WaitingRecord.load(beside: folder.appendingPathComponent("inbox.json"))
        XCTAssertEqual(record.visits.map(\.exit), [.turnWithoutYou])
        XCTAssertNil(record.visits.first?.text)
        let left = record.leftSince(.distantPast)
        XCTAssertEqual(left.all, 0, "a turn you didn't start isn't counted either way")
        XCTAssertEqual(left.withoutYou, 0)
    }

    func testAnotherThreadWritingLeavesARowYouRepliedOnForItsAnswer() {
        var (inbox, thread) = asked(at: start)
        inbox.markReplied("row", at: start.addingTimeInterval(5))
        XCTAssertEqual(inbox.entries.map(\.id), ["row"])
        thread.lastRunID = "run-2"
        XCTAssertTrue(inbox.file(SortedReport(note: "Going with A."), from: thread, startedBy: .you, at: start.addingTimeInterval(20), id: { "n" }))
        XCTAssertEqual(inbox.entries.first?.answer, "Going with A.")
        XCTAssertTrue(inbox.entries.first?.needsYou == true)
    }

    func testTheSameCardAskedAgainStaysOneVisitWaitingOnYou() {
        var inbox = Inbox(since: start)
        for turn in 1...5 {
            let card = InboxEntry(id: "card-\(turn)", kind: .decision, text: "Asks for your yes.", threadID: "t", threadTitle: "Clawde: Work", at: start.addingTimeInterval(Double(turn)), ask: AskRequest(ask: "Merge pull request #9.", readFromWords: false))
            inbox.ask(card, startedBy: .you, held: false)
        }
        XCTAssertEqual(inbox.entries.map(\.id), ["card-5"])
        XCTAssertEqual(inbox.record.visits.map(\.row), ["card-5"], "one ask, still waiting, not four that left without you")
        XCTAssertEqual(inbox.record.visits.map(\.isOpen), [true])
    }

    func testAFinishedRunIsOwedOnceWhetherItWorkedOrNot() {
        var inbox = Inbox(since: start)
        XCTAssertTrue(inbox.owes(thread()))
        XCTAssertTrue(inbox.owes(thread(status: .failed)))
        inbox.file(SortedReport(shipped: "Done."), from: thread(), startedBy: .you, at: start, id: counter())
        XCTAssertFalse(inbox.owes(thread()))
        XCTAssertTrue(inbox.owes(thread(run: "run-2")))
    }

    func testNothingOlderThanSinceIsOwed() {
        let inbox = Inbox(since: start)
        XCTAssertFalse(inbox.owes(thread(ended: -1)))
        XCTAssertTrue(inbox.owes(thread(ended: 0)))
    }

    func testARunStillGoingIsntOwed() {
        let inbox = Inbox(since: start)
        for status in [AgentStatus.starting, .running, .waitingForApproval, .waitingForAnswer, .idle, .interrupted] {
            XCTAssertFalse(inbox.owes(thread(status: status)), "\(status)")
        }
    }

    func testARunThatEndedWhileWorkItWaitsOnCarriesOnIsOwedAndUnread() {
        var waiting = thread(status: .running)
        waiting.turnEnded = true
        var inbox = Inbox(since: start)
        XCTAssertTrue(inbox.owes(waiting))
        XCTAssertTrue(inbox.isUnread(waiting))
        XCTAssertTrue(inbox.markRead([waiting]))
        XCTAssertFalse(inbox.isUnread(waiting))
        inbox.skip(waiting)
        XCTAssertFalse(inbox.owes(waiting))
    }

    func testAThreadWithNoRunIDIsntOwed() {
        XCTAssertFalse(Inbox(since: start).owes(thread(run: nil)))
    }

    func testARunWithNoEndTimeGoesByTheLastUpdate() {
        var old = thread(ended: -1)
        old.lastRunEndedAt = nil
        XCTAssertFalse(Inbox(since: start).owes(old))
        var new = thread()
        new.lastRunEndedAt = nil
        XCTAssertTrue(Inbox(since: start).owes(new), "nothing would ever say it finished")
    }

    func testSkippingMeansItsNotOwed() {
        var inbox = Inbox(since: start)
        inbox.skip(thread())
        XCTAssertFalse(inbox.owes(thread()))
        XCTAssertTrue(inbox.entries.isEmpty)
    }

    func testFilingRules() {
        struct Case {
            var name: String
            var sorted: SortedReport
            var replied: Bool
            var kept: [String]
            var answerOn: String?
            var stillDim: [String]
        }
        let cases = [
            Case(name: "a decision replaces the thread's decisions", sorted: SortedReport(decision: "New?"), replied: true,
                 kept: ["old shipped", "other decision", "New?"], stillDim: []),
            Case(name: "shipped does too", sorted: SortedReport(shipped: "New."), replied: false,
                 kept: ["old shipped", "other decision", "New."], stillDim: []),
            Case(name: "both come through, the decision in its old row's place", sorted: SortedReport(shipped: "New.", decision: "New?"), replied: false,
                 kept: ["New?", "old shipped", "other decision", "New."], stillDim: []),
            Case(name: "a note goes on the row you replied on", sorted: SortedReport(note: "Because."), replied: true,
                 kept: ["old decision", "old shipped", "other decision"], answerOn: "old decision", stillDim: []),
            Case(name: "a note you didn't ask for takes the thread's decision away", sorted: SortedReport(note: "Because."), replied: false,
                 kept: ["old shipped", "other decision"], answerOn: "old shipped", stillDim: []),
            Case(name: "an opening read when sorting failed leaves the decision where it is", sorted: SortedReport(note: "It went.", isOpening: true), replied: false,
                 kept: ["old decision", "old shipped", "other decision"], answerOn: "old shipped", stillDim: []),
        ]
        for test in cases {
            var inbox = Inbox(since: start)
            inbox.file(SortedReport(shipped: "old shipped", decision: "old decision"), from: thread(), startedBy: .you, at: start, id: counter())
            let otherID: () -> String = { "other" }
            inbox.file(SortedReport(decision: "other decision"), from: thread("o"), startedBy: .you, at: start, id: otherID)
            if test.replied { inbox.markReplied("row-1", at: start) }

            var nextID = 10
            inbox.file(test.sorted, from: thread(run: "run-2"), startedBy: .you, at: start) {
                nextID += 1
                return "row-\(nextID)"
            }

            XCTAssertEqual(inbox.entries.map(\.text), test.kept, test.name)
            XCTAssertEqual(inbox.entries.first { $0.answer != nil }?.text, test.answerOn, test.name)
            XCTAssertEqual(inbox.entries.filter { $0.repliedAt != nil }.map(\.text), test.stillDim, test.name)
        }
    }

    func testAnAnswerGoesOnTheNewestRowYouRepliedOn() {
        var inbox = Inbox(since: start)
        inbox.file(SortedReport(shipped: "A.", decision: "B?"), from: thread(), startedBy: .you, at: start, id: counter())
        inbox.markReplied("row-2", at: start.addingTimeInterval(5))
        inbox.markReplied("row-1", at: start.addingTimeInterval(1))
        inbox.file(SortedReport(note: "Because."), from: thread(run: "run-2"), startedBy: .you, at: start, id: counter())
        XCTAssertEqual(inbox.entries.first { $0.id == "row-2" }?.answer, "Because.")
        XCTAssertNil(inbox.entries.first { $0.id == "row-1" }?.answer)
        XCTAssertNotNil(inbox.entries.first { $0.id == "row-1" }?.repliedAt)
    }

    func testAFreshAnswerReplacesTheLastOneAndOtherNotesWaitWithIt() {
        var inbox = Inbox(since: start)
        inbox.file(SortedReport(shipped: "B."), from: thread(), startedBy: .you, at: start, id: counter())
        inbox.file(SortedReport(note: "One."), from: thread(run: "r2"), startedBy: .you, at: start, id: counter())
        inbox.file(SortedReport(note: "Two."), from: thread(run: "r3"), startedBy: .you, at: start, id: counter())
        XCTAssertEqual(inbox.entries[0].answer, "Two.")
        XCTAssertEqual(inbox.entries[0].earlierAnswers, ["One."])
        inbox.markReplied("row-1", at: start)
        inbox.file(SortedReport(note: "Three."), from: thread(run: "r4"), startedBy: .you, at: start, id: counter())
        XCTAssertEqual(inbox.entries[0].answer, "Three.")
        XCTAssertNil(inbox.entries[0].earlierAnswers)
    }

    func testOnlyTheNewestReportOfAThreadEverReadsAsCurrentWhicheverWayItsFiled() {
        let off = "The weekly photos won't restart by themselves."
        let on = "The weekly photos restart by themselves on Monday."
        for inBubbles in [false, true] {
            for (first, second) in [("shipped", "shipped"), ("shipped", "note"), ("note", "shipped"), ("note", "note")] {
                for youAsked in [false, true] {
                    var inbox = Inbox(since: start)
                    let ids = counter()
                    func file(_ kind: String, _ words: String, run: String, at: TimeInterval) {
                        let sorted = kind == "shipped" ? SortedReport(shipped: words) : SortedReport(note: words)
                        if inBubbles {
                            _ = inbox.fileSaid(sorted, from: thread(run: run), at: start.addingTimeInterval(at), id: ids)
                        } else {
                            inbox.file(sorted, from: thread(run: run), startedBy: .you, at: start.addingTimeInterval(at), id: ids)
                        }
                    }
                    func current() -> [String] {
                        inbox.entries.filter { $0.isEarlier != true }.map { $0.answer ?? $0.text }
                    }
                    let name = "\(first) then \(second), in bubbles \(inBubbles), asked \(youAsked)"
                    file(first, off, run: "run-1", at: 0)
                    XCTAssertEqual(current(), [off], name)
                    XCTAssertFalse(inbox.entries[0].saysSomethingNewerThanItsText, name)
                    if youAsked { inbox.markReplied("row-1", at: start.addingTimeInterval(1)) }
                    file(second, on, run: "run-2", at: 2)
                    XCTAssertEqual(current(), [on], name)
                    XCTAssertTrue(inbox.entries.first { $0.text == off }?.saysSomethingNewerThanItsText == true, name)
                    file(second, off, run: "run-3", at: 3)
                    XCTAssertEqual(current(), [off], "\(name), then back again")
                }
            }
        }
    }

    func testANewQuestionMakesWhatItsThreadSaidBeforeEarlierAndLeavesOtherThreadsAlone() {
        var inbox = Inbox(since: start)
        let ids = counter()
        inbox.file(SortedReport(shipped: "The photos restart on Monday."), from: thread(), startedBy: .you, at: start, id: ids)
        inbox.file(SortedReport(shipped: "The shelf is up."), from: thread("other"), startedBy: .you, at: start, id: ids)
        inbox.flag("The restart failed. Try again?", from: thread(run: "run-2"), startedBy: .you, at: start, id: "asked")
        XCTAssertEqual(inbox.entries.filter { $0.isEarlier == true }.map(\.text), ["The photos restart on Monday."])
    }

    func testAnAnsweredDecisionNeedsYouAgain() {
        var inbox = Inbox(since: start)
        inbox.file(SortedReport(decision: "B?"), from: thread(), startedBy: .you, at: start, id: counter())
        inbox.markReplied("row-1", at: start)
        XCTAssertFalse(inbox.entries[0].needsYou)
        inbox.file(SortedReport(note: "Because."), from: thread(run: "run-2"), startedBy: .you, at: start, id: counter())
        XCTAssertTrue(inbox.entries[0].needsYou)
    }

    func testANoteGoesUnderTheThreadsLatestRowIfThatsAllItHas() {
        var inbox = Inbox(since: start)
        inbox.file(SortedReport(shipped: "A."), from: thread(), startedBy: .you, at: start, id: counter())
        inbox.file(SortedReport(note: "Because."), from: thread(run: "run-2"), startedBy: .you, at: start, id: counter())
        XCTAssertEqual(inbox.entries.map(\.text), ["A."])
        XCTAssertEqual(inbox.entries.map(\.answer), ["Because."])
    }

    func testANoteWithNoRowIsKeptWithoutBeingCalledShipped() {
        var inbox = Inbox(since: start)
        inbox.file(SortedReport(note: "Nothing to report."), from: thread(), startedBy: .you, at: start, id: counter())
        XCTAssertEqual(inbox.entries.map(\.kind), [.note])
        XCTAssertEqual(inbox.entries.map(\.text), ["Nothing to report."])
        XCTAssertFalse(inbox.entries[0].needsYou)
    }

    func testFilingSaysWhetherItsWorthTellingYou() {
        var inbox = Inbox(since: start)
        let ids = counter()
        XCTAssertFalse(inbox.file(SortedReport(note: "A."), from: thread("n"), startedBy: .you, at: start, id: ids), "a note can wait")
        XCTAssertTrue(inbox.file(SortedReport(shipped: "B."), from: thread("s"), startedBy: .you, at: start, id: ids))
        XCTAssertFalse(inbox.file(SortedReport(note: "C."), from: thread("s", run: "r2"), startedBy: .you, at: start, id: ids), "nor one under a row")
        XCTAssertTrue(inbox.file(SortedReport(decision: "D?"), from: thread("d"), startedBy: .you, at: start, id: ids))
        XCTAssertFalse(inbox.file(SortedReport(decision: "D?"), from: thread("d"), startedBy: .you, at: start, id: ids), "already filed")

        let shipped = inbox.entries.first { $0.threadID == "s" }!
        inbox.markReplied(shipped.id, at: start)
        XCTAssertTrue(inbox.file(SortedReport(note: "E."), from: thread("s", run: "r3"), startedBy: .you, at: start, id: ids), "you asked, so you hear")
    }

    func testClearingOneKindLeavesTheOthers() {
        var inbox = Inbox(since: start)
        inbox.file(SortedReport(shipped: "A."), from: thread("s"), startedBy: .you, at: start, id: counter())
        inbox.file(SortedReport(note: "B."), from: thread("n"), startedBy: .you, at: start, id: counter())
        inbox.clear(.shipped, at: start)
        XCTAssertEqual(inbox.entries.map(\.kind), [.note])
        inbox.clear(.note, at: start)
        XCTAssertTrue(inbox.entries.isEmpty)
    }

    func testClearingWhatWasThereAtATimeLeavesWhatCameLater() {
        var inbox = Inbox(since: start)
        inbox.file(SortedReport(shipped: "A."), from: thread("s"), startedBy: .you, at: start, id: counter())
        inbox.file(SortedReport(shipped: "B."), from: thread("n"), startedBy: .you, at: start.addingTimeInterval(60), id: { "later" })
        inbox.clear(.shipped, thereAt: start.addingTimeInterval(-1), at: start.addingTimeInterval(90))
        XCTAssertEqual(inbox.entries.map(\.text), ["A.", "B."])
        inbox.clear(.shipped, thereAt: start, at: start.addingTimeInterval(90))
        XCTAssertEqual(inbox.entries.map(\.text), ["B."])
        inbox.clear(.shipped, at: start.addingTimeInterval(90))
        XCTAssertTrue(inbox.entries.isEmpty)
    }

    func testClearingLeavesARowThatGotANewAnswerAfterYouPressed() throws {
        var inbox = Inbox(since: start)
        inbox.file(SortedReport(shipped: "A."), from: thread("s"), startedBy: .you, at: start, id: counter())
        inbox.file(SortedReport(note: "And B."), from: thread("s", run: "r2"), startedBy: .you, at: start.addingTimeInterval(60), id: counter())
        inbox = try JSONDecoder().decode(Inbox.self, from: JSONEncoder().encode(inbox))
        XCTAssertEqual(inbox.entries.map(\.answer), ["And B."])
        XCTAssertEqual(inbox.entries.map(\.newsAt), [start.addingTimeInterval(60)])
        inbox.clear(.shipped, thereAt: start.addingTimeInterval(30), at: start.addingTimeInterval(90))
        XCTAssertEqual(inbox.entries.map(\.text), ["A."], "you hadn't seen its answer")
        inbox.clear(.shipped, thereAt: start.addingTimeInterval(60), at: start.addingTimeInterval(90))
        XCTAssertEqual(inbox.entries, [])
    }

    func testANoteAlongsideRowsIsntLostOrSaidTwice() {
        var inbox = Inbox(since: start)
        inbox.file(SortedReport(shipped: "A.", note: "Also this."), from: thread(), startedBy: .you, at: start, id: counter())
        XCTAssertEqual(inbox.entries.map(\.text), ["A. Also this."])

        var both = Inbox(since: start)
        both.file(SortedReport(shipped: "A.", decision: "B?", note: "Also this."), from: thread(), startedBy: .you, at: start, id: counter())
        XCTAssertEqual(both.entries.map(\.text), ["B? Also this.", "A."])
    }

    func testFilingTheSameRunTwiceChangesNothing() {
        var inbox = Inbox(since: start)
        inbox.file(SortedReport(decision: "First?"), from: thread(), startedBy: .you, at: start, id: counter())
        let before = inbox
        inbox.file(SortedReport(shipped: "Again.", note: "Again."), from: thread(), startedBy: .you, at: start, id: counter())
        XCTAssertEqual(inbox, before)
    }

    func testRemovingOneAndClearingShipped() {
        var inbox = Inbox(since: start)
        inbox.file(SortedReport(shipped: "A.", decision: "B?"), from: thread(), startedBy: .you, at: start, id: counter())
        inbox.file(SortedReport(decision: "C?"), from: thread("o"), startedBy: .you, at: start, id: { "other" })
        inbox.remove("other", because: .done, at: start)
        XCTAssertEqual(inbox.entries.map(\.text), ["B?", "A."])
        inbox.clear(.shipped, at: start)
        XCTAssertEqual(inbox.entries.map(\.text), ["B?"])
    }

    func testASendThatFailedPutsTheRowBack() {
        var inbox = Inbox(since: start)
        inbox.file(SortedReport(decision: "B?"), from: thread(), startedBy: .you, at: start, id: counter())
        inbox.markReplied("row-1", at: start)
        inbox.markReplied("row-1", at: nil)
        XCTAssertTrue(inbox.entries[0].needsYou)
    }

    func testThePanelsOrder() {
        func row(_ id: String, _ kind: InboxEntry.Kind, at: TimeInterval, replied: Bool = false) -> InboxEntry {
            InboxEntry(id: id, kind: kind, text: id, threadID: id, threadTitle: id, at: start.addingTimeInterval(at), repliedAt: replied ? start : nil)
        }
        let rows = [
            row("shipped old", .shipped, at: 1),
            row("replied old", .decision, at: 2, replied: true),
            row("needs old", .decision, at: 3),
            row("shipped new", .shipped, at: 4),
            row("replied new", .decision, at: 5, replied: true),
            row("needs new", .decision, at: 6),
            row("shipped replied", .shipped, at: 7, replied: true),
            row("note", .note, at: 8),
        ]
        XCTAssertEqual(Inbox.panelOrder(rows).map(\.id), [
            "needs new", "needs old", "replied new", "replied old", "shipped replied", "shipped new", "shipped old", "note",
        ])
    }

    func testRowsFromOneReportStayInOrderNewestFirst() {
        var rows: [InboxEntry] = []
        for id in ["a", "b"] {
            rows.append(InboxEntry(id: id, kind: .shipped, text: id, threadID: id, threadTitle: id, at: start))
        }
        XCTAssertEqual(Inbox.panelOrder(rows).map(\.id), ["b", "a"])
    }

    func testTheMarkersAreRead() {
        let sorted = SortedReport(reply: """
        SHIPPED: The icon is live.
        DECISION: Ship the fix? Tests pass.
        NOTE: The risk is low.
        """)
        XCTAssertEqual(sorted, SortedReport(shipped: "The icon is live.", decision: "Ship the fix? Tests pass.", note: "The risk is low."))
    }

    func testContinuationLinesAreJoined() {
        let sorted = SortedReport(reply: """
        DECISION: Ship the fix?

          Tests pass.
        Say ship it.
        SHIPPED: Done.
        """)
        XCTAssertEqual(sorted?.decision, "Ship the fix? Tests pass. Say ship it.")
        XCTAssertEqual(sorted?.shipped, "Done.")
    }

    func testAMarkerSaidTwiceKeepsBoth() {
        XCTAssertEqual(SortedReport(reply: "SHIPPED: One.\nSHIPPED: Two.")?.shipped, "One. Two.")
    }

    func testPassedIsReadAndCountsAsAnAnswer() {
        XCTAssertEqual(SortedReport(reply: "PASSED: yes"), SortedReport(passedOn: true))
        XCTAssertEqual(SortedReport(reply: "PASSED: yes")?.hasLines, false)
        XCTAssertNil(SortedReport(reply: "PASSED: none"))
        XCTAssertNil(SortedReport(reply: "PASSED: no"))
        XCTAssertEqual(SortedReport(reply: "PASSED: no\nNOTE: Still going.")?.passedOn, false)
        XCTAssertEqual(SortedReport(reply: "PASSED: Yes.")?.passedOn, true)
    }

    func testAnythingBeforeTheFirstMarkerIsIgnored() {
        XCTAssertEqual(SortedReport(reply: "Here you go:\nSHIPPED: Done."), SortedReport(shipped: "Done."))
    }

    func testAMarkerIsReadInAnyCase() {
        XCTAssertEqual(SortedReport(reply: "Decision: Which one?"), SortedReport(decision: "Which one?"))
    }

    func testNoneAndEmptyAreDropped() {
        let sorted = SortedReport(reply: "SHIPPED: none\nDECISION:\nNOTE: None.\nSHIPPED:")
        XCTAssertNil(sorted, "nothing's left to file")
        XCTAssertEqual(SortedReport(reply: "SHIPPED: none\nDECISION: Which?"), SortedReport(decision: "Which?"))
    }

    func testNoMarkerIsNil() {
        XCTAssertNil(SortedReport(reply: "It went well, and I've shipped it."))
        XCTAssertNil(SortedReport(reply: ""))
    }

    func testAMarkerPartWayThroughALineIsJustWords() {
        XCTAssertNil(SortedReport(reply: "Not really SHIPPED: yet."))
    }

    func testEachLineIsCut() {
        let sorted = SortedReport(reply: "NOTE: " + String(repeating: "word ", count: 200))
        XCTAssertEqual(sorted?.note?.count, 400)
    }

    private func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("inbox-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    func testSavingAndLoadingKeepsEverything() throws {
        let file = try folder().appendingPathComponent("deep/inbox.json")
        var inbox = Inbox(since: start)
        inbox.file(SortedReport(shipped: "A.", decision: "B?"), from: thread(), startedBy: .you, at: start, id: counter())
        inbox.markReplied("row-1", at: start)
        try inbox.save(to: file)

        let loaded = Inbox.load(from: file, now: start.addingTimeInterval(100))
        XCTAssertEqual(loaded, inbox)
        XCTAssertFalse(loaded.owes(thread()), "what's handled stays handled")
        XCTAssertTrue(loaded.owes(thread(run: "run-2")), "and since stays where it was")
    }

    func testAFinishedRunIsUnreadUntilYouveSeenIt() {
        var inbox = Inbox(since: start)
        XCTAssertTrue(inbox.isUnread(thread()))
        XCTAssertFalse(inbox.isUnread(thread(status: .running)), "one still going isn't news yet")
        XCTAssertFalse(inbox.isUnread(thread(run: nil)))
        XCTAssertFalse(inbox.isUnread(thread(ended: -1)), "nothing from before since")

        XCTAssertTrue(inbox.markRead([thread(), thread("other", status: .running)]))
        XCTAssertFalse(inbox.isUnread(thread()))
        XCTAssertTrue(inbox.isUnread(thread(run: "run-2")), "its next run is news again")
        XCTAssertFalse(inbox.markRead([thread()]), "seeing it twice changes nothing, so there's nothing to save")
    }

    func testARunYouLookedAtInT3IsntUnreadHere() {
        var inbox = Inbox(since: start)
        var looked = thread()
        looked.lastVisitedAt = looked.lastRunEndedAt
        XCTAssertFalse(inbox.isUnread(looked))
        XCTAssertNil(inbox.firstNew(in: looked, among: [("reply-1", false)]))

        looked.lastVisitedAt = looked.lastRunEndedAt?.addingTimeInterval(-0.001)
        XCTAssertTrue(inbox.isUnread(looked), "T3's Mark as Unread puts it a moment before the run ended")

        looked.lastVisitedAt = looked.lastRunEndedAt
        inbox.markUnread("t", from: "reply-1", of: ["reply-1"])
        XCTAssertTrue(inbox.isUnread(looked), "and marking it unread here still counts")
    }

    func testWhatYouveReadIsSavedAsIDsAndAFileFromBeforeItStillLoads() throws {
        let file = try folder().appendingPathComponent("inbox.json")
        var inbox = Inbox(since: start)
        _ = inbox.markRead([thread()])
        try inbox.save(to: file)
        XCTAssertFalse(Inbox.load(from: file, now: start).isUnread(thread()))
        let saved = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(saved.contains(#""t" : "run-1""#))
        XCTAssertFalse(saved.contains("Clawde"), "no titles or words, only IDs")

        let older = #"{"entries":[],"handled":{},"since":-999999999}"#
        try older.write(to: file, atomically: true, encoding: .utf8)
        let loaded = Inbox.load(from: file, now: start)
        XCTAssertTrue(loaded.isUnread(thread()))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.deletingLastPathComponent().appendingPathComponent("inbox.broken.json").path))
    }

    private let said: [(id: String, isYours: Bool)] = [("ask-1", true), ("reply-1", false), ("ask-2", true), ("reply-2", false)]

    func testTheNewLineGoesAfterTheLastMessageYouSaw() {
        var inbox = Inbox(since: start)
        XCTAssertEqual(inbox.firstNew(in: thread(), among: said), "reply-1", "never looked at, it's all new, from the first words that aren't yours")

        _ = inbox.markRead([thread(status: .running)], upTo: { _ in "reply-1" })
        XCTAssertFalse(inbox.isUnread(thread(status: .running)), "watching it work isn't seeing a run end")
        XCTAssertEqual(inbox.firstNew(in: thread(), among: said), "reply-2", "what you said in between is yours, so the line goes over the answer")

        XCTAssertTrue(inbox.markRead([thread()], upTo: { _ in "reply-2" }))
        XCTAssertNil(inbox.firstNew(in: thread(), among: said), "seen, nothing's new")
        XCTAssertEqual(inbox.firstNew(in: thread(run: "run-2"), among: said + [("reply-3", false)]), "reply-3")
    }

    func testAThreadSeenBeforeThisOnlyKnowsItsLatestIsNew() {
        var inbox = Inbox(since: start)
        _ = inbox.markRead([thread()])
        XCTAssertEqual(inbox.firstNew(in: thread(run: "run-2"), among: said), "reply-2")
        _ = inbox.markRead([thread(run: "run-2")], upTo: { _ in "gone" })
        XCTAssertEqual(inbox.firstNew(in: thread(run: "run-3"), among: said), "reply-2", "and one it can't find any more is the same")
    }

    func testMarkingUnreadMakesThatMessageAndAfterNewUntilYouLookAgain() {
        var inbox = Inbox(since: start)
        _ = inbox.markRead([thread()], upTo: { _ in "reply-2" })

        inbox.markUnread("t", from: "ask-2", of: said.map(\.id))
        XCTAssertTrue(inbox.isUnread(thread()), "it waits for you, with no new run")
        XCTAssertEqual(inbox.firstNew(in: thread(), among: said), "ask-2", "your own words, since you picked them")

        inbox.markUnread("t", from: "ask-1", of: said.map(\.id))
        XCTAssertEqual(inbox.firstNew(in: thread(), among: said), "ask-1", "from the first, all of it")
        inbox.markUnread("t", from: "not-here", of: said.map(\.id))
        XCTAssertEqual(inbox.firstNew(in: thread(), among: said), "ask-1", "a message that isn't in it changes nothing")

        XCTAssertTrue(inbox.markRead([thread()], upTo: { _ in "reply-2" }))
        XCTAssertFalse(inbox.isUnread(thread()))
        XCTAssertNil(inbox.firstNew(in: thread(), among: said))
        let old = thread("old", ended: -1)
        XCTAssertFalse(inbox.isUnread(old), "one from before since isn't news")
        inbox.markUnread("old", from: "reply-1", of: said.map(\.id))
        XCTAssertTrue(inbox.isUnread(old), "unless you mark it")
        XCTAssertFalse(inbox.isUnread(thread("old", status: .running)), "one still going isn't news yet")
    }

    func testWhereYouReadToIsSavedAsIDsAndAFileFromBeforeItStillLoads() throws {
        let file = try folder().appendingPathComponent("inbox.json")
        var inbox = Inbox(since: start)
        _ = inbox.markRead([thread(), thread("other")], upTo: { $0 == "t" ? "reply-2" : nil })
        inbox.markUnread("other", from: "reply-1", of: said.map(\.id))
        try inbox.save(to: file)

        let loaded = Inbox.load(from: file, now: start.addingTimeInterval(100))
        XCTAssertEqual(loaded, inbox, "a restart keeps where the line goes")
        XCTAssertTrue(loaded.isUnread(thread("other")))
        XCTAssertEqual(loaded.firstNew(in: thread("other"), among: said), "reply-1")
        let saved = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(saved.contains(#""t" : "reply-2""#))
        XCTAssertTrue(saved.contains(#""markedUnread" : ["#))
        XCTAssertFalse(saved.contains("Clawde"), "no titles or words, only IDs")

        let older = #"{"entries":[],"handled":{},"read":{"t":"run-1"},"since":-999999999}"#
        try older.write(to: file, atomically: true, encoding: .utf8)
        let before = Inbox.load(from: file, now: start)
        XCTAssertFalse(before.isUnread(thread()))
        XCTAssertEqual(before.firstNew(in: thread(run: "run-2"), among: said), "reply-2")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.deletingLastPathComponent().appendingPathComponent("inbox.broken.json").path))
    }

    func testCorrectedThreadsAreSavedAsIDsAndAFileFromBeforeThemStillLoads() throws {
        let file = try folder().appendingPathComponent("inbox.json")
        var inbox = Inbox(since: start)
        inbox.noteCorrection(in: "t")
        try inbox.save(to: file)
        XCTAssertTrue(Inbox.load(from: file, now: start).wasCorrected("t"))
        XCTAssertFalse(Inbox.load(from: file, now: start).wasCorrected("other"))

        let older = #"{"entries":[],"handled":{},"since":-999999999}"#
        try older.write(to: file, atomically: true, encoding: .utf8)
        XCTAssertFalse(Inbox.load(from: file, now: start).wasCorrected("t"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.deletingLastPathComponent().appendingPathComponent("inbox.broken.json").path))
    }

    func testWhereMessagesPutThingsIsSavedAsIDsAndAFileFromBeforeItStillLoads() throws {
        let file = try folder().appendingPathComponent("inbox.json")
        var inbox = Inbox(since: start)
        inbox.messagesThreads["handed"] = start
        inbox.catsWork["fix"] = start
        inbox.onPhone["fix"] = start
        inbox.alsoSent["turn-2:ask"] = start
        try inbox.save(to: file)
        let loaded = Inbox.load(from: file, now: start)
        XCTAssertEqual(loaded.messagesThreads, ["handed": start])
        XCTAssertEqual(loaded.catsWork, ["fix": start])
        XCTAssertEqual(loaded.onPhone, ["fix": start])
        XCTAssertEqual(loaded.alsoSent, ["turn-2:ask": start])

        let older = #"{"entries":[],"handled":{},"since":-999999999}"#
        try older.write(to: file, atomically: true, encoding: .utf8)
        let before = Inbox.load(from: file, now: start)
        XCTAssertEqual(before.messagesThreads, [:])
        XCTAssertEqual(before.catsWork, [:])
        XCTAssertEqual(before.onPhone, [:])
        XCTAssertEqual(before.alsoSent, [:])
        XCTAssertEqual(before.reactions, [:])
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.deletingLastPathComponent().appendingPathComponent("inbox.broken.json").path))
    }

    func testAnInboxFromWhenGeneralWasThereLoadsWholeAndKeepsWhatItSavedAboutIt() throws {
        let file = try folder().appendingPathComponent("inbox.json")
        let older = #"""
            {"entries":[{"id":"e","kind":"decision","text":"Merged. Say ship it.","threadID":"t","threadTitle":"Work","at":1000}],
             "handled":{"t":"run-1"},"since":0,
             "general":{"handed":1000},"withShades":{"fix":1000},"answeredInGeneral":{"turn-1":1000},
             "alsoShown":{"turn-2:ask":1000},"alsoShownInGeneral":{"turn-3:ask":{"thread":"steves","at":1000}},
             "reacted":{"turn-2:ask":{"reactions":["thumbsUp"],"at":1000}}}
            """#
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try older.write(to: file, atomically: true, encoding: .utf8)
        let loaded = Inbox.load(from: file, now: start)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.deletingLastPathComponent().appendingPathComponent("inbox.broken.json").path), "it isn't set aside as broken")
        let then = Date(timeIntervalSinceReferenceDate: 1000)
        XCTAssertEqual(loaded.entries.map(\.id), ["e"])
        XCTAssertEqual(loaded.messagesThreads, ["handed": then], "what #general held now shows with the cat or its kitten")
        XCTAssertEqual(loaded.catsWork, ["fix": then])
        XCTAssertEqual(loaded.alsoSent, ["turn-2:ask": then])
        XCTAssertEqual(loaded.reactions, ["turn-2:ask": [.thumbsUp]])

        try loaded.save(to: file)
        let saved = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? NSDictionary)
        let before = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(older.utf8)) as? NSDictionary)
        for key in ["general", "answeredInGeneral", "alsoShownInGeneral", "handled", "entries"] {
            XCTAssertEqual(saved[key] as? NSObject, before[key] as? NSObject, "\(key) comes through a save as it was")
        }
    }

    func testReactionsAreSavedAsIDsAndPressingOneAgainTakesItOff() throws {
        let file = try folder().appendingPathComponent("inbox.json")
        var inbox = Inbox(since: start)
        inbox.react(.thumbsUp, to: "turn:reply", at: start)
        inbox.react(.eyes, to: "turn:reply", at: start)
        inbox.react(.heart, to: "other:ask", at: start)
        inbox.react(.heart, to: "other:ask", at: start)
        try inbox.save(to: file)
        XCTAssertEqual(Inbox.load(from: file, now: start).reactions, ["turn:reply": [.thumbsUp, .eyes]], "in the order you added them, and the second press took it off")
        let saved = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(saved.contains("\"thumbsUp\""))
        XCTAssertFalse(saved.contains("👍"), "by its name")

        let later = saved.replacingOccurrences(of: "\"eyes\"", with: "\"rocket\"")
        try later.write(to: file, atomically: true, encoding: .utf8)
        var loaded = Inbox.load(from: file, now: start)
        XCTAssertEqual(loaded.reactions, ["turn:reply": [.thumbsUp]])
        loaded.react(.thumbsUp, to: "turn:reply", at: start)
        XCTAssertEqual(loaded.reactions, [:])
        try loaded.save(to: file)
        XCTAssertTrue(try String(contentsOf: file, encoding: .utf8).contains("\"rocket\""))

        for index in 0...Inbox.placesKept {
            inbox.react(.check, to: "t\(index):reply", at: start.addingTimeInterval(TimeInterval(index)))
        }
        XCTAssertEqual(inbox.reactions.count, Inbox.placesKept, "only the newest are kept")
        XCTAssertNil(inbox.reactions["turn:reply"])
    }

    func testOnlyTheNewestPlacesAreKept() {
        var inbox = Inbox(since: start)
        for index in 0...Inbox.placesKept {
            inbox.messagesThreads["t\(index)"] = start.addingTimeInterval(TimeInterval(index))
        }
        XCTAssertEqual(inbox.messagesThreads.count, Inbox.placesKept)
        XCTAssertNil(inbox.messagesThreads["t0"], "the oldest goes")
        XCTAssertNotNil(inbox.messagesThreads["t\(Inbox.placesKept)"])
    }

    func testOnlyYouCanReadIt() throws {
        let file = try folder().appendingPathComponent("inbox.json")
        try Inbox(since: start).save(to: file)
        try Inbox(since: start).save(to: file)
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o600)
    }

    func testNoFileStartsFromNow() throws {
        let file = try folder().appendingPathComponent("inbox.json")
        let inbox = Inbox.load(from: file, now: start)
        XCTAssertTrue(inbox.entries.isEmpty)
        XCTAssertFalse(inbox.owes(thread(ended: -1)))
        XCTAssertTrue(inbox.owes(thread(ended: 1)))
    }

    func testABrokenFileIsMovedAsideAndNewsSinceThenStillCounts() throws {
        let root = try folder()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("inbox.json")
        let written = start.addingTimeInterval(50)
        try Data("not json".utf8).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: written], ofItemAtPath: file.path)

        let inbox = Inbox.load(from: file, now: start.addingTimeInterval(500))

        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("inbox.broken.json")), Data("not json".utf8))
        XCTAssertTrue(inbox.owes(thread(ended: 100)), "that ended after the file was last good")
        XCTAssertFalse(inbox.owes(thread(ended: 10)))
    }

    func testAFileThatCantBeReadIsntOverwritten() throws {
        let root = try folder()
        let file = root.appendingPathComponent("inbox.json")
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        _ = Inbox.load(from: file, now: start)
        var isFolder: ObjCBool = false
        let moved = root.appendingPathComponent("inbox.broken.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: moved.path, isDirectory: &isFolder))
        XCTAssertTrue(isFolder.boolValue, "whatever was there is kept")
    }

    func testAKittenSaysWhetherItUsesTheInbox() throws {
        let root = try folder()
        for (name, json) in [
            ("yes", #"{"name":"Yes","role":"r","covers":"c","inbox":true}"#),
            ("no", #"{"name":"No","role":"r","covers":"c"}"#),
        ] {
            let home = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            try Data(json.utf8).write(to: home.appendingPathComponent("kitten.json"))
        }
        XCTAssertEqual(Kittens.load(from: root).map(\.usesInbox), [false, true])
    }

    func testTheFileIsNeverReadableByOthersEvenWhileSaving() throws {
        final class Modes: @unchecked Sendable {
            private let lock = NSLock()
            private var seen: Set<UInt16> = []
            private var running = true
            var isRunning: Bool { lock.withLock { running } }
            func add(_ mode: UInt16) { lock.withLock { _ = seen.insert(mode) } }
            func stop() -> Set<UInt16> {
                lock.withLock {
                    running = false
                    return seen
                }
            }
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("inbox.json")
        var inbox = Inbox(since: start)
        inbox.file(SortedReport(decision: String(repeating: "private ", count: 50)), from: thread(), startedBy: .you, at: start, id: counter())

        let modes = Modes()
        let watcher = Thread {
            while modes.isRunning {
                for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] {
                    var info = stat()
                    if stat(folder.appendingPathComponent(name).path, &info) == 0 { modes.add(info.st_mode & 0o777) }
                }
            }
        }
        watcher.start()
        for _ in 0..<500 { try inbox.save(to: file) }
        XCTAssertEqual(modes.stop(), [0o600])
    }
}
