@testable import Shades
import ShadesCore
import XCTest

final class ChannelBookTests: XCTestCase {
    private let at = Date(timeIntervalSince1970: 1_000_000)
    private let steve = Kitten(name: "Steve", role: "Professional", covers: "", folder: "/k/steve")
    private let pepper = Kitten(name: "Pepper", role: "Finance", covers: "", folder: "/k/pepper")
    private let cali = Kitten(name: "Cali", role: "Scheduling", covers: "", folder: "/k/cali", planned: true)

    private func thread(_ id: String, project: String? = "Steve", title: String = "Work", status: AgentStatus = .completed, settled: Bool = false, age: TimeInterval = 0) -> AgentThread {
        AgentThread(id: id, title: title, projectTitle: project, status: status, model: "m", updatedAt: at.addingTimeInterval(-age), isSettled: settled, projectPath: project.map { "/k/\($0.lowercased())" })
    }

    private func exchange(_ id: String, asker: Exchange.Asker = .you, ask: String? = "Ask", reply: String? = "Reply", asked: TimeInterval = 0, replied: TimeInterval? = nil) -> Exchange {
        Exchange(
            id: id,
            asker: asker,
            askedAt: at.addingTimeInterval(asked),
            ask: ask,
            reply: reply,
            repliedAt: reply == nil ? nil : at.addingTimeInterval(replied ?? asked + 1)
        )
    }

    private func book(
        kittens: [Kitten]? = nil,
        threads: [AgentThread] = [],
        transcripts: [String: [Exchange]] = [:],
        waiting: Waiting = Waiting(),
        sent: [SentMessage] = [],
        isUnread: @escaping (AgentThread) -> Bool = { _ in false },
        messagesThreads: [String: Date] = [:]
    ) -> ChannelBook {
        ChannelBook.build(
            kittens: kittens ?? [steve, pepper], threads: threads, transcripts: transcripts, isReading: false, unreadable: 0, cantReachT3: false,
            waiting: waiting, sent: sent, isUnread: isUnread, messagesThreads: messagesThreads
        )
    }

    private func said(_ thread: ChannelThread?) -> [String] {
        thread?.messages.map { "\($0.speaker == .you ? "you" : $0.speaker == .cat ? "cat" : $0.speaker == .someoneElse ? "someone" : "kitten"): \($0.text ?? "-")" } ?? []
    }

    func testThePlacesAreTheCatThenAChannelForEachKitten() {
        XCTAssertEqual(book(kittens: [steve]).channels.map(\.id), [.shades, .kitten(steve.id)])
        let more = book(kittens: [steve, pepper, cali])
        XCTAssertEqual(more.channels.map(\.id), [.shades, .of(steve), .of(pepper), .of(cali)])
        XCTAssertTrue(more.channels.allSatisfy(\.posts.isEmpty))
    }

    func testAListedThreadNothingsBeenReadOfLivesWithTheKittenItsTitleNames() {
        let elsewhere = thread("fix", project: "Shades", title: "Steve: Fix login")
        let built = book(threads: [elsewhere])
        XCTAssertEqual(built.listed["fix"]?.title, "Fix login")
        XCTAssertEqual(built.home(ofThread: "fix"), .of(steve), "so Also send names Steve")
        XCTAssertEqual(book(threads: [elsewhere], messagesThreads: ["fix": at]).home(ofThread: "fix"), .of(steve), "even when Messages started it")
    }

    func testAChannelIsNamedForItsKittenTheWayTheCatIs() {
        let named = Kitten(name: "Steve Pawsniak", role: "", covers: "", folder: "/k/sp")
        let built = book(kittens: [named, Kitten(name: "Dr. Mew  2", role: "", covers: "", folder: "/k/m")])
        XCTAssertEqual(built.name(of: .of(named)), "Steve Pawsniak")
        XCTAssertEqual(built.name(of: ChannelID.kitten("/k/m")), "Dr. Mew  2", "as its kitten.json writes it")
        XCTAssertEqual(built.name(of: .shades), "Shades")
        XCTAssertEqual(ChannelBook.slug(named.name), "steve-pawsniak", "which is still how an @ names it")
    }

    func testEachSessionIsAThreadWhoseParentIsYourAskAndTheRestAreReplies() throws {
        let built = book(threads: [thread("t")], transcripts: ["t": [exchange("a", ask: "Tidy it", reply: "Tidied.", asked: 0), exchange("b", ask: "And the logo?", reply: "Smaller now.", asked: 10)]])
        let thread = try XCTUnwrap(built.threads["t"])
        XCTAssertEqual(thread.parent.text, "Tidy it")
        XCTAssertEqual(thread.replies.compactMap(\.text), ["Tidied.", "And the logo?", "Smaller now."], "oldest first")
        XCTAssertEqual(thread.home, .of(steve))
        XCTAssertEqual(thread.owner, steve.id)
        XCTAssertEqual(built.channel(.of(steve))?.posts, [.thread("t")], "the channel shows only its parent")
        XCTAssertEqual(built.channel(.shades)?.posts, [])
    }

    func testAMessageFromAnotherKittenIsAReplyInTheSessionsThreadNotAPairOfKittens() throws {
        let fromPepper = thread("p", project: "Pepper")
        let built = book(threads: [thread("s"), fromPepper], transcripts: [
            "s": [exchange("a", ask: "Tidy it", asked: 0), exchange("b", asker: .agent(threadID: "p"), ask: "Numbers?", reply: "Here.", asked: 10)],
            "p": [exchange("c", asked: 5)],
        ])
        let steves = try XCTUnwrap(built.threads["s"])
        XCTAssertEqual(steves.replies.map(\.speaker), [.kitten(steve.id), .kitten(pepper.id), .kitten(steve.id)])
        XCTAssertEqual(steves.repliers, [.kitten(steve.id), .kitten(pepper.id)])
        XCTAssertEqual(built.channels.map(\.id), [.shades, .of(steve), .of(pepper)], "no channel for the pair")
    }

    func testASessionAnotherKittenStartedHasItsAskAsTheParentInTheOwnersChannel() throws {
        let built = book(threads: [thread("s"), thread("p", project: "Pepper")], transcripts: [
            "s": [exchange("a", asker: .agent(threadID: "p"), ask: "Are the names final?", reply: "Yes.")],
            "p": [],
        ])
        let thread = try XCTUnwrap(built.threads["s"])
        XCTAssertEqual(thread.parent.speaker, .kitten(pepper.id))
        XCTAssertEqual(thread.parent.text, "Are the names final?")
        XCTAssertEqual(thread.home, .of(steve))
    }

    func testASessionAKittenStartedItselfHasItsFirstReplyAsTheParent() throws {
        let started = thread("worker", project: "site", title: "Steve: Build it")
        let brief = exchange("e", asker: .agent(threadID: "main"), ask: "A long brief", reply: "Built.")
        let built = book(threads: [started, thread("main")], transcripts: ["worker": [brief, exchange("f", asker: .agent(threadID: "main"), ask: "Another brief", reply: "Tested.", asked: 5)], "main": []])
        let thread = try XCTUnwrap(built.threads["worker"])
        XCTAssertEqual(thread.parent.text, "Built.")
        XCTAssertEqual(thread.replies.compactMap(\.text), ["Tested."], "talking to itself, its briefs get no rows")
        XCTAssertEqual(thread.title, "Build it")
    }

    func testAKittenTalkingToItselfWithNoReplyYetHasNoThread() {
        let working = thread("worker", status: .running)
        let built = book(threads: [working, thread("main")], transcripts: ["worker": [exchange("e", asker: .agent(threadID: "main"), reply: nil)], "main": []])
        XCTAssertNil(built.threads["worker"])
    }

    func testAnUnknownSenderIsSomeoneElseInTheThread() throws {
        let built = book(threads: [thread("t"), thread("x", project: "Not a kitten")], transcripts: ["t": [
            exchange("archived", asker: .agent(threadID: nil), asked: 0),
            exchange("nobodys", asker: .agent(threadID: "x"), asked: 5),
        ]])
        XCTAssertEqual(try XCTUnwrap(built.threads["t"]).messages.map(\.speaker), [.someoneElse, .kitten(steve.id), .someoneElse, .kitten(steve.id)])
    }

    func testAThreadSitsWhereItsParentWasSaidAsInSlack() {
        let built = book(threads: [thread("a"), thread("b")], transcripts: [
            "a": [exchange("first", asked: 0, replied: 100)],
            "b": [exchange("second", asked: 10, replied: 20)],
        ])
        XCTAssertEqual(built.channel(.of(steve))?.posts, [.thread("a"), .thread("b")], "a later reply doesn't move a thread")
    }

    func testOnlyTheLastExchangeOfAnActiveThreadIsStillGoing() throws {
        let built = book(threads: [thread("t", status: .running)], transcripts: ["t": [
            exchange("first", asked: 0, replied: 1),
            exchange("second", reply: nil, asked: 5),
        ]])
        let thread = try XCTUnwrap(built.threads["t"])
        XCTAssertEqual(thread.messages.map(\.id), ["first:ask", "first:reply", "second:ask", "second:reply"])
        XCTAssertEqual(thread.messages.map(\.isStillGoing), [false, false, false, true])
        XCTAssertTrue(thread.isGoing)
        XCTAssertEqual(thread.replyCount, 2, "the reply bar doesn't count what hasn't been said yet")
    }

    func testAThreadWaitingOnYouIsntStillGoing() throws {
        for status in [AgentStatus.waitingForAnswer, .waitingForApproval] {
            let built = book(threads: [thread("t", status: status)], transcripts: ["t": [exchange("e")]])
            let reply = try XCTUnwrap(built.threads["t"]?.latest)
            XCTAssertEqual(reply.text, "Reply")
            XCTAssertFalse(reply.isStillGoing)
        }
        let quiet = book(threads: [thread("t", status: .waitingForAnswer)], transcripts: ["t": [exchange("e", reply: nil)]])
        XCTAssertEqual(said(quiet.threads["t"]), ["you: Ask"])
    }

    func testAThreadWatchingItsPullRequestIsntStillWriting() throws {
        var watching = thread("t", status: .running)
        watching.turnEnded = true
        let reply = try XCTUnwrap(book(threads: [watching], transcripts: ["t": [exchange("e")]]).threads["t"]?.latest)
        XCTAssertEqual(reply.text, "Reply")
        XCTAssertFalse(reply.isStillGoing, "its turn ended, so what it said is said")
    }

    func testASubagentAskingYouSomethingIsntStillGoing() throws {
        var asking = thread("t", status: .running)
        asking.pendingQuestion = AgentQuestion(id: "q", threadID: "child", threadTitle: "Work", text: "")
        let built = book(threads: [asking], transcripts: ["t": [exchange("e")]])
        XCTAssertEqual(built.threads["t"]?.latest.isStillGoing, false)
        XCTAssertEqual(built.statuses.first?.state, .needsYou)
        XCTAssertEqual(built.issues.first?.threads.first?.status, .waitingForAnswer, "its row says so too, however the thread was listed")
    }

    func testWhatsWrongNowComesBeforeOlderMessages() {
        let lost = ChannelBook.build(kittens: [steve], threads: [thread("t")], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: true)
        XCTAssertEqual(ChannelRows.rows(.channel(.of(steve)), in: lost), [.note(CatWords.cantReachT3Yet)])
        let failed = ChannelBook.build(kittens: [steve], threads: [thread("t")], transcripts: [:], isReading: false, unreadable: 1, cantReachT3: false)
        XCTAssertEqual(ChannelRows.rows(.channel(.of(steve)), in: failed), [.note(CatWords.couldntRead(1))])

        let threads = [thread("read"), thread("missing")]
        let said = ["read": [exchange("e")]]
        func notes(unreadable: Int, cantReachT3: Bool) -> [String] {
            let built = ChannelBook.build(
                kittens: [steve], threads: threads, transcripts: said, isReading: false, unreadable: unreadable, cantReachT3: cantReachT3,
                couldntRead: unreadable > 0 ? ["missing"] : []
            )
            return ChannelRows.rows(.channel(.of(steve)), in: built).compactMap { row in
                switch row {
                case .note(let text): return text
                case .older: return CatWords.loadOlder
                default: return nil
                }
            }
        }
        XCTAssertEqual(notes(unreadable: 1, cantReachT3: false), [CatWords.couldntRead(1)])
        XCTAssertEqual(notes(unreadable: 0, cantReachT3: true), [CatWords.cantReachT3Yet])
        XCTAssertEqual(notes(unreadable: 0, cantReachT3: false), [CatWords.loadOlder], "and once it's only that they're old, they load")
    }

    func testALaterAskInAThreadNeverSitsAboveAnEarlierOne() {
        let built = book(threads: [thread("t", status: .running)], transcripts: ["t": [
            exchange("first", ask: "First", reply: "Still narrating", asked: 0, replied: 50),
            exchange("queued", ask: "Queued", reply: nil, asked: 10),
        ]])
        XCTAssertEqual(built.threads["t"]?.messages.compactMap(\.text), ["First", "Still narrating", "Queued"])
    }

    func testWhoSentItIsLookedUpWhenItsShown() throws {
        let sender = thread("sender", project: "site", title: "Work")
        let transcripts = ["t": [exchange("e", asker: .agent(threadID: "sender"))], "sender": []]
        let before = book(threads: [thread("t"), sender], transcripts: transcripts)
        XCTAssertEqual(before.threads["t"]?.parent.speaker, .someoneElse)

        var renamed = sender
        renamed.title = "Pepper: Work"
        let after = book(threads: [thread("t"), renamed], transcripts: transcripts)
        XCTAssertEqual(after.threads["t"]?.parent.speaker, .kitten(pepper.id))
    }

    func testAThreadThatWasntReadDoesntMakeAChannelClaimYouveNeverTalked() throws {
        let built = book(threads: [thread("old")])
        let channel = try XCTUnwrap(built.channel(.of(steve)))
        XCTAssertTrue(channel.isCut)
        XCTAssertEqual(ChannelRows.rows(.channel(channel.id), in: built), [.older(isLoading: false)])
        XCTAssertFalse(try XCTUnwrap(built.channel(.of(pepper))).isCut)

        let reading = ChannelBook.build(kittens: [steve], threads: [thread("old")], transcripts: [:], isReading: true, unreadable: 0, cantReachT3: false)
        XCTAssertEqual(reading.channel(.of(steve))?.isCut, false)
    }

    func testAThreadCarryingAnotherKittensNameCountsOnlyForItsOwner() {
        let inOwnFolder = thread("t", project: "Steve", title: "Pepper: Work", status: .waitingForAnswer)
        let ownBuilt = book(threads: [inOwnFolder], transcripts: ["t": [exchange("e")]])
        XCTAssertEqual(ownBuilt.statuses.map(\.state), [.needsYou, .idle])
        XCTAssertEqual(ownBuilt.issues.map(\.threads.count), [1, 0])
        XCTAssertEqual(ownBuilt.threads["t"]?.home, .of(steve))

        let worker = Kitten(name: "Worker", role: "Apps", covers: "", folder: "/k/worker", project: "/code/app")
        let inExternalProject = AgentThread(id: "ext", title: "Pepper: Work", projectTitle: "app", status: .waitingForAnswer, model: "m", updatedAt: at, projectPath: "/code/app")
        let extBuilt = book(kittens: [worker, pepper], threads: [inExternalProject], transcripts: ["ext": [exchange("e")]])
        XCTAssertEqual(extBuilt.statuses.map(\.state), [.idle, .needsYou])
        XCTAssertEqual(extBuilt.issues.map(\.threads.count), [0, 1])
        XCTAssertEqual(extBuilt.threads["ext"]?.home, .of(pepper))
    }

    func testASettledThreadThatNeedsYouIsAnIssue() {
        var waiting = thread("t", settled: true)
        waiting.pendingQuestion = AgentQuestion(id: "q", threadID: "child", threadTitle: "Work", text: "")
        XCTAssertEqual(book(threads: [waiting]).issueCount, 1)
    }

    func testAPlannedKittensChannelWithUnreadThreadsPointsAtT3() {
        let built = book(kittens: [steve, cali], threads: [thread("t", project: "Cali", status: .completed)])
        XCTAssertEqual(ChannelRows.rows(.channel(.of(cali)), in: built), [.older(isLoading: false)])
    }

    func testAPlannedKittensOpenThreadIsAnIssue() {
        let built = book(kittens: [steve, cali], threads: [thread("t", project: "Cali", status: .running)])
        XCTAssertEqual(built.issues.map(\.kitten), [steve, cali])
        XCTAssertEqual(built.issueCount, 1)
        XCTAssertEqual(book(kittens: [steve, cali]).issues.map(\.kitten), [steve])
    }

    func testAFailureGetsARowWithOrWithoutAReply() {
        var failed = exchange("e", reply: nil)
        failed.failure = "Ran out of quota"
        let built = book(threads: [thread("t")], transcripts: ["t": [failed]])
        XCTAssertEqual(built.threads["t"]?.latest.failure, "Ran out of quota")
        XCTAssertNil(built.threads["t"]?.latest.text)
    }

    func testAnExchangeWithNothingToShowHasNoThread() {
        let built = book(threads: [thread("t")], transcripts: ["t": [exchange("e", ask: nil, reply: nil)]])
        XCTAssertNil(built.threads["t"])
        XCTAssertEqual(built.channel(.of(steve))?.posts, [])
    }

    func testNarrationCountComesAlong() {
        var narrated = exchange("e")
        narrated.earlierNotes = 2
        let built = book(threads: [thread("t")], transcripts: ["t": [narrated]])
        XCTAssertEqual(built.threads["t"]?.messages.map(\.earlierNotes), [0, 2])
    }

    func testEachChannelKeepsItsNewestPosts() throws {
        let threads = (0..<203).map { thread("t\($0)", age: TimeInterval(203 - $0)) }
        let transcripts = Dictionary(uniqueKeysWithValues: (0..<203).map { ("t\($0)", [exchange("e\($0)", asked: TimeInterval($0))]) })
        let channel = try XCTUnwrap(book(threads: threads, transcripts: transcripts).channel(.of(steve)))
        XCTAssertTrue(channel.isCut)
        XCTAssertEqual(channel.posts.count, 200)
        XCTAssertEqual(channel.posts.first, .thread("t3"))
        XCTAssertEqual(channel.posts.last, .thread("t202"))
    }

    func testALongThreadKeepsItsParent() throws {
        let many = (0..<ChannelBook.keptExchanges).map { exchange("e\($0)", ask: $0 == 0 ? "Start here" : "More", asked: TimeInterval($0)) }
        let thread = try XCTUnwrap(book(threads: [thread("t")], transcripts: ["t": many]).threads["t"])
        XCTAssertEqual(thread.parent.text, "Start here")
        XCTAssertTrue(thread.isCut)
        XCTAssertEqual(ChannelRows.thread("t", in: book(threads: [self.thread("t")], transcripts: ["t": many])).prefix(3), [.message(thread.parent), .replies(thread.replyCount), .note(CatWords.olderReplies)])
    }

    func testOwnFolderBeatsATitlePrefixWhileATitlePrefixBeatsAnExternalProject() {
        let worker = Kitten(name: "Worker", role: "Apps", covers: "", folder: "/k/worker", project: "/code/app")
        let inOwnFolder = thread("t", project: "Pepper", title: "Steve: Fix the site")
        XCTAssertEqual(KittenBoard.owner(of: inOwnFolder, among: [pepper, steve]), pepper)
        XCTAssertTrue(KittenBoard.belongs(inOwnFolder, to: pepper))
        XCTAssertTrue(KittenBoard.belongs(inOwnFolder, to: steve))

        let inExternalProject = AgentThread(id: "ext", title: "Steve: Fix the site", projectTitle: "app", status: .completed, model: "m", updatedAt: at, projectPath: "/code/app")
        XCTAssertEqual(KittenBoard.owner(of: inExternalProject, among: [worker, steve]), steve)
        XCTAssertTrue(KittenBoard.belongs(inExternalProject, to: worker))
        XCTAssertTrue(KittenBoard.belongs(inExternalProject, to: steve))

        let plainInExternalProject = AgentThread(id: "ext-plain", title: "Fix the site", projectTitle: "app", status: .completed, model: "m", updatedAt: at, projectPath: "/code/app")
        XCTAssertEqual(KittenBoard.owner(of: plainInExternalProject, among: [worker, steve]), worker)

        let inOtherRepo = thread("other", project: "site", title: "Steve: Fix the site")
        XCTAssertEqual(KittenBoard.owner(of: inOtherRepo, among: [pepper, steve]), steve)
        XCTAssertEqual(KittenBoard.owner(of: thread("t", project: "Pepper"), among: [pepper, steve]), pepper)
        XCTAssertNil(KittenBoard.owner(of: thread("t", project: "site"), among: [pepper, steve]))
    }

    func testAFolderCountsHoweverItsPathIsWritten() {
        let worker = Kitten(name: "Worker", role: "", covers: "", folder: "/k/worker", project: "/code/site")
        let at = { (path: String) in AgentThread(id: "t", title: "Work", projectTitle: nil, status: .completed, model: "m", updatedAt: self.at, projectPath: path) }
        XCTAssertEqual(KittenBoard.owner(of: at("/k/worker/"), among: [steve, worker]), worker)
        XCTAssertEqual(KittenBoard.owner(of: at("/k/steve/../worker"), among: [steve, worker]), worker)
        XCTAssertEqual(KittenBoard.owner(of: at("/code/site"), among: [steve, worker]), worker, "its project counts too")
        XCTAssertNil(KittenBoard.owner(of: at("/code/site/more"), among: [steve, worker]))
    }

    func testBuildingTheBookWorksOutEachThreadsOwnerOnce() throws {
        let kittens = (0..<6).map { Kitten(name: "Kitten \($0)", role: "", covers: "", folder: "/k/\($0)") }
        let threads = (0..<800).map { thread("\($0)", project: "elsewhere-\($0 % 30)") }
        func best(_ work: () -> Void) -> TimeInterval {
            (0..<3).map { _ in
                let start = Date()
                work()
                return Date().timeIntervalSince(start)
            }.min() ?? 0
        }
        let askingEachOnce = best { for thread in threads { _ = KittenBoard.owner(of: thread, among: kittens) } }
        let building = best { _ = book(kittens: kittens, threads: threads) }
        XCTAssertLessThan(building, askingEachOnce * 2, "a build takes \(building)s, and asking each thread once takes \(askingEachOnce)s")
    }

    func testAnIssueIsAnOpenThreadAndAFinishedOneIsntWhetherOrNotItsSettled() throws {
        let built = book(kittens: [steve], threads: [
            thread("done-unsettled", status: .completed, age: 1),
            thread("done-settled", status: .completed, settled: true, age: 2),
            thread("failed-unsettled", status: .failed),
            thread("failed-settled", status: .failed, settled: true, age: 3),
            thread("working-settled", status: .running, settled: true),
            thread("someone-elses", project: "site", status: .running),
        ])
        XCTAssertEqual(Set(try XCTUnwrap(built.issues.first).threads.map(\.id)), ["failed-unsettled", "working-settled"])
        XCTAssertEqual(built.issueCount, 2)
    }

    func testIssuesPutWhatNeedsYouFirstThenWorkingThenNewest() throws {
        var approving = thread("approving", status: .running, age: 40)
        approving.pendingApprovals = [ApprovalRequest(id: "r", threadID: "approving", threadTitle: "Work", kind: .command, summary: "x", createdAt: at)]
        let built = book(kittens: [steve], threads: [
            thread("old-stopped", status: .interrupted, age: 30),
            thread("new-stopped", status: .interrupted, age: 1),
            thread("working", status: .running, age: 20),
            thread("asking", status: .waitingForAnswer, age: 50),
            approving,
        ])
        XCTAssertEqual(try XCTUnwrap(built.issues.first).threads.map(\.id), ["approving", "asking", "working", "new-stopped", "old-stopped"])
    }

    func testIssuesCoverEveryKittenThatsSetUpWithTheirNameTakenOff() throws {
        let built = book(kittens: [steve, pepper, cali], threads: [thread("t", project: "site", title: "Steve: Fix the site", status: .running)])
        XCTAssertEqual(built.issues.map(\.kitten), [steve, pepper])
        XCTAssertEqual(built.issues[0].threads.map(\.title), ["Fix the site"])
        XCTAssertEqual(built.issues[1].threads, [])
    }

    func testAThreadMessagesStartedLivesWithItsKittenOrElseWithTheCat() throws {
        let built = book(
            threads: [thread("from-messages"), thread("own"), thread("cats", project: nil)],
            transcripts: ["from-messages": [exchange("a")], "own": [exchange("b")], "cats": [exchange("c", ask: nil, reply: "Done.")]],
            messagesThreads: ["from-messages": at, "cats": at]
        )
        XCTAssertEqual(built.threads["from-messages"]?.home, .of(steve))
        XCTAssertEqual(built.threads["from-messages"]?.owner, steve.id)
        XCTAssertEqual(built.threads["own"]?.home, .of(steve))
        XCTAssertEqual(built.threads["cats"]?.home, .shades, "the cat's own work no kitten owns")
        XCTAssertEqual(built.threads["cats"]?.parent.speaker, .cat)
        XCTAssertEqual(built.channel(.of(steve))?.posts, [.thread("from-messages"), .thread("own")])
        XCTAssertEqual(built.channel(.shades)?.posts, [.thread("cats")])
        XCTAssertEqual(MessageTarget.reply(in: "cats", of: built), .thread(id: "cats", title: "Work"), "and it still takes a reply, as it did")
        XCTAssertEqual(built.home(ofThread: "cats"), .shades)
    }

    func testTheCatsOwnWorkOnlyShowsIfMessagesPassedYourWordsToIt() {
        let built = book(threads: [thread("ask-box", project: nil)], transcripts: ["ask-box": [exchange("a")]])
        XCTAssertNil(built.threads["ask-box"], "anything else the cat started can hold your screen")
    }

    func testWorkYouStartedWithTheCatLivesInItsDMUnderYourWords() throws {
        let built = ChannelBook.build(
            kittens: [steve], threads: [thread("fix", project: nil, title: "Fix: Where could I find a keyboard like this?"), thread("steve-work")],
            transcripts: [
                "fix": [exchange("f", ask: "Where could I find a keyboard like this?", reply: "Try a Keychron K3.")],
                "steve-work": [exchange("s")],
            ],
            isReading: false, unreadable: 0, cantReachT3: false, isUnread: { $0.id == "fix" }, catsWork: ["fix", "steve-work"]
        )
        let fix = try XCTUnwrap(built.threads["fix"])
        XCTAssertEqual(fix.home, .shades)
        XCTAssertEqual(said(fix), ["you: Where could I find a keyboard like this?", "cat: Try a Keychron K3."])
        XCTAssertEqual(built.channel(.shades)?.posts, [.thread("fix")])
        XCTAssertEqual(built.home(ofThread: "fix"), .shades)
        XCTAssertTrue(built.isUnread(.shades), "a finished fix you haven't seen makes the DM bold")
        XCTAssertFalse(built.yours.contains { $0.id == "fix" }, "it stays in the DM")
        XCTAssertEqual(built.threads["steve-work"]?.home, .of(steve), "a kitten's work stays in its channel")
        XCTAssertEqual(MessageTarget.reply(in: "fix", of: built), .thread(id: "fix", title: "Fix: Where could I find a keyboard like this?"), "you can follow it up in Messages, not only in T3")
    }

    func testWorkTheCatPassedOnFromMessagesSpeaksAsTheCat() throws {
        let built = book(
            threads: [thread("dispatcher", project: nil), thread("worker", project: "Pepper")],
            transcripts: ["worker": [exchange("w", asker: .agent(threadID: "dispatcher"), ask: "Check the budget", reply: "It's fine.")]],
            messagesThreads: ["dispatcher": at, "worker": at]
        )
        XCTAssertEqual(try XCTUnwrap(built.threads["worker"]).parent.speaker, .cat)
        XCTAssertEqual(built.threads["worker"]?.home, .of(pepper))
    }

    func testYourWordsStartAThreadTheyGoToEvenBeforeT3HasIt() throws {
        let sent = echo("Find a flight", in: .shades, thread: "handed")
        let waiting = book(threads: [], sent: [sent], messagesThreads: ["handed": at])
        let thread = try XCTUnwrap(waiting.threads["handed"])
        XCTAssertEqual(thread.parent.text, "Find a flight")
        XCTAssertEqual(thread.home, .shades)
        XCTAssertEqual(waiting.channel(.shades)?.posts, [.thread("handed")])

        let read = book(
            threads: [self.thread("handed", project: nil)],
            transcripts: ["handed": [exchange("h", ask: nil, reply: "Found one for $212.", asked: 5)]],
            sent: [sent], messagesThreads: ["handed": at]
        )
        XCTAssertEqual(said(read.threads["handed"]), ["you: Find a flight", "cat: Found one for $212."])
    }

    func testANewTopicIsAThreadOfItsOwnUntilT3HasOne() throws {
        let topic = SentMessage(channel: .of(steve), message: ChannelMessage(exchangeID: "sent-topic", kind: .ask, speaker: .you, text: "Tidy it", at: at, threadID: "", threadTitle: ""), startsThread: true)
        let starting = book(sent: [topic])
        XCTAssertEqual(starting.threads["sent-topic"]?.isStarting, true)
        XCTAssertEqual(starting.threads["sent-topic"]?.home, .of(steve))
        XCTAssertEqual(starting.channel(.of(steve))?.posts, [.thread("sent-topic")])

        var started = topic
        started.message.threadID = "t"
        let read = book(threads: [thread("t")], transcripts: ["t": [exchange("e", ask: "Tidy it", asked: 1)]], sent: [started])
        XCTAssertEqual(read.started["sent-topic"], "t")
        XCTAssertEqual(said(read.threads["t"]), ["you: Tidy it", "kitten: Reply"], "said once, by T3")
        XCTAssertNil(read.threads["sent-topic"])
    }

    private func echo(_ text: String, at offset: TimeInterval = 0, in channel: ChannelID, thread: String = "", alsoSent: Bool = false, speaker: Speaker = .you) -> SentMessage {
        SentMessage(
            channel: channel,
            message: ChannelMessage(exchangeID: "sent-\(text)", kind: speaker == .you ? .ask : .reply, speaker: speaker, text: text, at: at.addingTimeInterval(offset), threadID: thread, threadTitle: ""),
            alsoSent: alsoSent
        )
    }

    func testAReplyAlsoSentToTheChannelShowsThereAndInItsThread() throws {
        let reply = echo("Keep the FAQ", at: 10, in: .of(steve), thread: "t", alsoSent: true)
        let waiting = book(threads: [thread("t")], transcripts: ["t": [exchange("e", ask: "Rewrite it", asked: 0)]], sent: [reply])
        XCTAssertEqual(waiting.threads["t"]?.latest.text, "Keep the FAQ", "in the thread at once")
        var shown = reply.message
        shown.threadTitle = "Work"
        XCTAssertEqual(waiting.channel(.of(steve))?.posts, [.thread("t"), .alsoSent(shown, thread: "t")])

        let heard = book(threads: [thread("t")], transcripts: ["t": [exchange("e", ask: "Rewrite it", asked: 0), exchange("f", ask: "Keep the FAQ", reply: nil, asked: 11)]], sent: [reply])
        let echoed = try XCTUnwrap(heard.threads["t"]?.latest)
        XCTAssertEqual(echoed.id, "f:ask", "once T3 has it, it's T3's copy")
        XCTAssertEqual(heard.channel(.of(steve))?.posts, [.thread("t"), .alsoSent(echoed, thread: "t")], "and it stays in the channel")
        XCTAssertEqual(heard.threads["t"]?.messages.filter { $0.text == "Keep the FAQ" }.count, 1)
    }

    func testAReplyAlsoSentToTheChannelIsStillThereAfterARestartByItsID() throws {
        let reply = echo("Keep the FAQ", at: 10, in: .of(steve), thread: "t", alsoSent: true)
        let said = ["t": [exchange("e", ask: "Rewrite it", asked: 0), exchange("f", ask: "Keep the FAQ", reply: "Kept.", asked: 11)]]
        let heard = book(threads: [thread("t")], transcripts: said, sent: [reply])
        XCTAssertEqual(heard.alsoSentHeard, ["f:ask": .init(thread: "t", channel: .of(steve))], "only the IDs of T3's copy and its thread, and where it shows")

        let restarted = ChannelBook.build(kittens: [steve, pepper], threads: [thread("t")], transcripts: said, isReading: false, unreadable: 0, cantReachT3: false, alsoSent: ["f:ask"])
        let echoed = try XCTUnwrap(restarted.threads["t"]?.replies.first { $0.id == "f:ask" })
        XCTAssertEqual(restarted.channel(.of(steve))?.posts, [.thread("t"), .alsoSent(echoed, thread: "t")])
        XCTAssertEqual(restarted.alsoSentHeard, [:])

        let both = ChannelBook.build(kittens: [steve, pepper], threads: [thread("t")], transcripts: said, isReading: false, unreadable: 0, cantReachT3: false, sent: [reply], alsoSent: ["f:ask"])
        XCTAssertEqual(both.channel(.of(steve))?.posts.count, 2, "shown once while it's in memory too")
    }

    func testTheSameWordsAlsoSentTwiceAreKeptAsTwoMessages() {
        let said = ["t": [
            exchange("first", ask: "Rewrite it", asked: 0),
            exchange("a", ask: "ok", reply: "Sure.", asked: 10),
            exchange("b", ask: "ok", reply: "Sure.", asked: 30),
        ]]
        var first = echo("ok", at: 10, in: .of(steve), thread: "t", alsoSent: true)
        first.message.exchangeID = "sent-1"
        let second = echo("ok", at: 30, in: .of(steve), thread: "t", alsoSent: true)
        let live = book(threads: [thread("t")], transcripts: said, sent: [first, second])
        XCTAssertEqual(Set(live.alsoSentHeard.keys), ["a:ask", "b:ask"], "each kept by its own copy's ID")

        let restarted = ChannelBook.build(kittens: [steve, pepper], threads: [thread("t")], transcripts: said, isReading: false, unreadable: 0, cantReachT3: false, alsoSent: ["a:ask", "b:ask"])
        let shown = restarted.channel(.of(steve))?.posts.compactMap { post -> String? in if case .alsoSent(let message, _) = post { message.id } else { nil } }
        XCTAssertEqual(shown, ["a:ask", "b:ask"], "both are still in the channel after a restart")
        XCTAssertEqual(live.channel(.of(steve))?.posts, restarted.channel(.of(steve))?.posts, "as they were before it")
    }

    func testAReplyThatsntAlsoSentStaysInItsThread() {
        let reply = echo("Keep the FAQ", at: 10, in: .of(steve), thread: "t")
        let built = book(threads: [thread("t")], transcripts: ["t": [exchange("e", asked: 0)]], sent: [reply])
        XCTAssertEqual(built.channel(.of(steve))?.posts, [.thread("t")])
        XCTAssertEqual(built.threads["t"]?.latest.text, "Keep the FAQ")
    }

    func testAReplyToAThreadMessagesHasntReadOnlyShowsInItsThreadUnlessItsAlsoSent() throws {
        var reply = echo("Ship it", at: 10, in: .of(steve), thread: "t")
        reply.isReply = true
        let built = book(threads: [thread("t")], sent: [reply])
        XCTAssertEqual(built.channel(.of(steve))?.posts, [], "the channel gets no new post")
        XCTAssertEqual(try XCTUnwrap(built.threads["t"]).messages.map(\.text), ["Ship it"], "and the thread shows just what you sent there")
        XCTAssertEqual(built.home(ofThread: "t"), .of(steve))

        reply.alsoSent = true
        XCTAssertEqual(book(threads: [thread("t")], sent: [reply]).channel(.of(steve))?.posts.count, 1, "ticked, it shows in the channel too")
    }

    func testWhatYouSentShowsAtOnceAndGoesOnceT3HasIt() {
        let waitingForT3 = book(threads: [thread("s")], transcripts: ["s": []], sent: [echo("Anyone?", in: .shades)])
        XCTAssertEqual(waitingForT3.channel(.shades)?.posts.count, 1)
        XCTAssertEqual(waitingForT3.channel(.shades)?.posts.first, .message(echo("Anyone?", in: .shades).message))
    }

    func testAnOldMessageWithTheSameWordsDoesntHideANewOne() {
        let built = book(threads: [thread("s")], transcripts: ["s": [exchange("s1", ask: "ok", asked: -600)]], sent: [echo("ok", in: .of(steve), thread: "s")])
        XCTAssertEqual(built.threads["s"]?.messages.filter { $0.speaker == .you }.count, 2)
    }

    func testTheCatsOwnAnswerIsAPlainMessageAfterYoursUntilItHasATalk() {
        let built = book(sent: [echo("What day is it?", in: .shades), echo("It's Tuesday.", at: 2, in: .shades, speaker: .cat)])
        XCTAssertEqual(built.channel(.shades)?.posts.map { post -> Speaker? in if case .message(let message) = post { message.speaker } else { nil } }, [.you, .cat])
        XCTAssertTrue(built.threads.isEmpty)
        XCTAssertEqual(built.name(of: .cat), "Shades")
    }

    func testAChannelIsUnreadOnlyForTheUnreadThreadsItShows() {
        let built = book(threads: [thread("s"), thread("s-old"), thread("p", project: "Pepper"), thread("nobody", project: nil)], transcripts: ["s": [exchange("e")]], isUnread: { _ in true })
        XCTAssertEqual(built.unreadThreads, ["s"], "only threads that are shown")
        XCTAssertTrue(built.isUnread(.of(steve)))
        XCTAssertFalse(built.isUnread(.of(pepper)), "one Messages hasn't read couldn't be cleared by looking, so it can't keep a channel bold")
        XCTAssertFalse(built.isUnread(.shades))
        XCTAssertEqual(built.unreadThreads(in: .channel(.of(steve))), ["s"])
        XCTAssertEqual(built.unreadThreads(in: .activity), [])
        let steveRow = ChannelSidebarItem.groups(in: built).flatMap(\.items).first { $0.place == .channel(.of(steve)) }
        XCTAssertEqual(steveRow?.unread, 1, "which the sidebar counts")
    }

    func testTheCatIsUnreadWhenAThreadOfItsOwnWorkIs() {
        let built = book(threads: [thread("s"), thread("c", project: nil)], transcripts: ["s": [exchange("e")], "c": [exchange("f")]], isUnread: { _ in true }, messagesThreads: ["s": at, "c": at])
        XCTAssertTrue(built.isUnread(.shades))
        XCTAssertTrue(built.isUnread(.of(steve)), "and a kitten's is its own")
        XCTAssertEqual(ChannelSidebarItem.groups(in: built).flatMap(\.items).first { $0.place == .channel(.shades) }?.isUnread, true, "which the sidebar shows")
    }

    func testAChannelsBadgeCountsWhatItsKittenIsWaitingOnYouFor() {
        let waiting = Waiting(
            approvals: [ApprovalRequest(id: "a", threadID: "s", threadTitle: "Work", kind: .command, summary: "Run: ls", createdAt: at)],
            questions: [AgentQuestion(id: "q", threadID: "s", threadTitle: "Work", text: "Which?")],
            owners: ["a": steve.id, "q": steve.id],
            reports: [
                InboxEntry(id: "d", kind: .decision, text: "Merged. Say ship it.", threadID: "p", threadTitle: "Plans", at: at),
                InboxEntry(id: "n", kind: .shipped, text: "Shipped.", threadID: "p", threadTitle: "Plans", at: at),
            ]
        )
        let built = book(threads: [thread("s"), thread("p", project: "Pepper")], waiting: waiting)
        XCTAssertEqual(built.badge(of: .of(steve)), 2)
        XCTAssertEqual(built.badge(of: .of(pepper)), 1, "a decision counts and something shipped doesn't")
        XCTAssertEqual(built.badge(of: .shades), 0)
        XCTAssertEqual(built.waiting.count, 3, "Activity's total")
        let items = ChannelSidebarItem.groups(in: built).flatMap(\.items)
        XCTAssertEqual(items.map(\.badge), [3, 0, 0, 2, 1])
    }

    func testWaitingItemsKnowTheirKittenAndReportsAreTracedThroughTheirThread() {
        let waiting = Waiting(
            approvals: [ApprovalRequest(id: "a", threadID: "s", threadTitle: "Work", kind: .command, summary: "Run: ls", createdAt: at)],
            owners: ["a": steve.id],
            reports: [InboxEntry(id: "r", kind: .decision, text: "Merged. Say ship it.", threadID: "p", threadTitle: "Plans", at: at)]
        )
        let built = book(threads: [thread("s"), thread("p", project: "Pepper")], waiting: waiting)
        XCTAssertEqual(built.kitten(of: "a"), steve)
        XCTAssertEqual(built.kitten(of: "r"), pepper)
        XCTAssertEqual(built.waiting.count, 2)
    }

    func testThreadsAreEveryThreadYouWroteInWithUnreadFirstThenNewest() {
        let built = book(
            threads: [thread("yours-old"), thread("yours-new"), thread("unread"), thread("not-yours")],
            transcripts: [
                "yours-old": [exchange("a", asked: 0)],
                "yours-new": [exchange("b", asked: 50)],
                "unread": [exchange("c", asked: 10)],
                "not-yours": [exchange("d", asker: .agent(threadID: nil), asked: 60)],
            ],
            isUnread: { $0.id == "unread" }
        )
        XCTAssertEqual(built.yours.map(\.id), ["unread", "yours-new", "yours-old"])
    }
}

extension ChannelBookTests {
    private func talk(_ id: String, title: String = "Which plan is cheapest here?", status: AgentStatus = .completed) -> AgentThread {
        AgentThread(id: id, title: title, projectTitle: "Shades router", status: status, model: "m", updatedAt: at, projectPath: "/shades/router")
    }

    func testWhatYouAskedTheCatIsAThreadInItsDM() throws {
        let built = ChannelBook.build(
            kittens: [steve, pepper],
            threads: [talk("r"), thread("t")],
            transcripts: [
                "r": [
                    exchange("1", ask: "Which plan is cheapest here?", reply: "Starter, at $8 a month."),
                    exchange("2", ask: "And the fonts?", reply: "\(Prompts.kittenMarker) 1", asked: 10),
                    exchange("3", ask: "Compare the fonts", reply: "\(Prompts.handoffMarker) Compare pixel fonts", asked: 20),
                    exchange("4", ask: "It's 12 people, not 20", reply: "\(Prompts.correctionMarker) 2", asked: 30),
                    exchange("5", ask: "Hello?", reply: "\(Prompts.routeMarker) 3", asked: 40),
                ],
                "t": [exchange("e")],
            ],
            isReading: false, unreadable: 0, cantReachT3: false,
            withShades: ["r"]
        )
        XCTAssertEqual(said(built.threads["r"]), [
            "you: Which plan is cheapest here?", "cat: Starter, at $8 a month.",
            "you: And the fonts?", "cat: \(CatWords.passedOnToKitten)",
            "you: Compare the fonts", "cat: \(CatWords.handedOff("Compare pixel fonts"))",
            "you: It's 12 people, not 20", "cat: \(CatWords.passedOnCorrection)",
            "you: Hello?", "cat: \(CatWords.passedOnToSession)",
        ])
        XCTAssertEqual(built.threads["r"]?.home, .shades)
        XCTAssertEqual(built.channel(.shades)?.posts, [.thread("r")])
        XCTAssertFalse(built.yours.contains { $0.id == "r" }, "and Threads leaves talks with the cat")
    }

    func testALiveTestOfTheCatIsntShown() {
        let built = ChannelBook.build(kittens: [steve], threads: [talk("r", title: "Shades test: ask")], transcripts: ["r": [exchange("1")]], isReading: false, unreadable: 0, cantReachT3: false, withShades: ["r"])
        XCTAssertNil(built.threads["r"])
        XCTAssertEqual(built.channel(.shades)?.posts, [])
    }

    func testWhatYouSaidToTheCatAndItsAnswerKeepShowingInItsDMOnceTheRouterHasThem() throws {
        let asked = echo("What day is it?", at: 20, in: .shades, thread: "r", alsoSent: true)
        let answered = echo("Friday.", at: 22, in: .shades, thread: "r", alsoSent: true, speaker: .cat)
        let waiting = ChannelBook.build(kittens: [steve], threads: [], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false, sent: [asked, answered])
        XCTAssertEqual(waiting.channel(.shades)?.posts, [.message(asked.message), .message(answered.message)], "it shows at once")

        let read = ChannelBook.build(
            kittens: [steve], threads: [talk("r")],
            transcripts: ["r": [exchange("1", ask: "Earlier", reply: "Earlier answer."), exchange("2", ask: "What day is it?", reply: "Friday.", asked: 21)]],
            isReading: false, unreadable: 0, cantReachT3: false, sent: [asked, answered], withShades: ["r"]
        )
        let thread = try XCTUnwrap(read.threads["r"])
        XCTAssertEqual(thread.messages.compactMap(\.text), ["Earlier", "Earlier answer.", "What day is it?", "Friday."], "once T3 has it, only T3's copy")
        XCTAssertEqual(read.channel(.shades)?.posts, [.thread("r"), .alsoSent(thread.replies[1], thread: "r"), .alsoSent(thread.replies[2], thread: "r")])
        XCTAssertEqual(read.alsoSentHeard, ["2:ask": .init(thread: "r", channel: .shades), "2:reply": .init(thread: "r", channel: .shades)])

        let restarted = ChannelBook.build(
            kittens: [steve], threads: [talk("r")], transcripts: ["r": [exchange("1", ask: "Earlier", reply: "Earlier answer."), exchange("2", ask: "What day is it?", reply: "Friday.", asked: 21)]],
            isReading: false, unreadable: 0, cantReachT3: false, withShades: ["r"], alsoSent: ["2:ask", "2:reply"]
        )
        XCTAssertEqual(restarted.channel(.shades)?.posts, read.channel(.shades)?.posts, "and after a restart too")
    }

    func testTheCatsDMSaysWhenItHasOlderTalksToLoad() {
        let built = ChannelBook.build(
            kittens: [steve], threads: [talk("r"), talk("older")], transcripts: ["r": [exchange("1")]],
            isReading: false, unreadable: 0, cantReachT3: false, withShades: ["r", "older"]
        )
        XCTAssertEqual(built.channel(.shades)?.isCut, true)
        XCTAssertEqual(ChannelRows.rows(.channel(.shades), in: built).first, .older(isLoading: false))

        let loading = ChannelBook.build(
            kittens: [steve], threads: [talk("r"), talk("older")], transcripts: ["r": [exchange("1")]],
            isReading: false, unreadable: 0, cantReachT3: false, withShades: ["r", "older"], loadingOlder: [.shades]
        )
        XCTAssertEqual(ChannelRows.rows(.channel(.shades), in: loading).first, .older(isLoading: true))
    }

    func testEachPageOfOlderPostsShowsAsManyAgain() {
        let threads = (0...ChannelBook.keptExchanges).map { thread("t\($0)", age: TimeInterval($0)) }
        let transcripts = Dictionary(uniqueKeysWithValues: threads.map { ($0.id, [exchange("e-\($0.id)")]) })
        let first = ChannelBook.build(kittens: [steve], threads: threads, transcripts: transcripts, isReading: false, unreadable: 0, cantReachT3: false)
        XCTAssertEqual(first.channel(.of(steve))?.posts.count, ChannelBook.keptExchanges)
        XCTAssertEqual(first.channel(.of(steve))?.isCut, true)
        let more = ChannelBook.build(kittens: [steve], threads: threads, transcripts: transcripts, isReading: false, unreadable: 0, cantReachT3: false, olderPages: [.of(steve): 1])
        XCTAssertEqual(more.channel(.of(steve))?.posts.count, ChannelBook.keptExchanges + 1)
        XCTAssertEqual(more.channel(.of(steve))?.isCut, false)
    }
}

extension ChannelBook {
    var shadesMessages: [ChannelMessage] {
        threads(in: .shades).flatMap { threads[$0]?.messages ?? [] }
    }
}

extension ChannelBookTests {
    func testNothingIsKeptWhileT3OnlyHasTheSameWordsFromBefore() {
        let said = ["t": [exchange("e", ask: "Rewrite it", asked: 0), exchange("f", ask: "Yes", reply: nil, asked: 100)]]
        let second = echo("Yes", at: 130, in: .of(steve), thread: "t", alsoSent: true)
        let built = book(threads: [thread("t")], transcripts: said, sent: [second])
        XCTAssertEqual(built.alsoSentHeard, [:], "T3 doesn't have the second Yes yet")

        var failed = second
        failed.message.failure = "Couldn't send."
        let broken = book(threads: [thread("t")], transcripts: said, sent: [failed])
        XCTAssertEqual(broken.alsoSentHeard, [:], "a send that failed is kept nowhere")
    }
}

extension ChannelBookTests {
    func testBuildingMessagesCostsAboutTheSameHoweverLongItsRepliesAre() {
        let short = DemoBusy.transcripts.mapValues { exchanges in
            exchanges.map { exchange in
                var exchange = exchange
                exchange.reply = exchange.reply.map { String($0.prefix(12)) }
                return exchange
            }
        }
        let talks = Set(DemoBusy.threads.filter { $0.projectPath == DemoChannels.routerFolder }.map(\.id))
        let build = { (transcripts: [String: [Exchange]]) in
            _ = ChannelBook.build(kittens: Demo.kittens, threads: DemoBusy.threads, transcripts: transcripts, isReading: false, unreadable: 0, cantReachT3: false, withShades: talks, said: { $0 })
        }
        var long: [Double] = []
        var brief: [Double] = []
        for _ in 0..<12 {
            long.append(Self.seconds { build(DemoBusy.transcripts) })
            brief.append(Self.seconds { build(short) })
        }
        XCTAssertLessThan(long.min()!, brief.min()! * 1.6, "\(long.min()!)s with the load's replies against \(brief.min()!)s with each cut to 12 letters")
    }

    private static func seconds(_ work: () -> Void) -> Double {
        let start = DispatchTime.now().uptimeNanoseconds
        work()
        return Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000
    }
}

extension ChannelBookTests {
    func testEachKittensStateInTheBookIsWhatItsOwnThreadsSay() {
        let talks = Set(DemoBusy.threads.filter { $0.projectPath == DemoChannels.routerFolder }.map(\.id))
        let book = ChannelBook.build(kittens: Demo.kittens, threads: DemoBusy.threads, transcripts: DemoBusy.transcripts, isReading: false, unreadable: 0, cantReachT3: false, withShades: talks, said: { $0 })
        let others = DemoBusy.threads.filter { !talks.contains($0.id) }
        XCTAssertEqual(book.statuses, KittenBoard.statuses(kittens: Demo.kittens, threads: others), "the same states as reading each kitten's threads on their own")
        XCTAssertEqual(book.statuses.count, Demo.kittens.count)
        let owners = KittenBoard.Owners(Demo.kittens)
        for issues in book.issues {
            XCTAssertTrue(issues.threads.allSatisfy { thread in others.contains { $0.id == thread.id && owners.of($0)?.id == issues.kitten.id } }, "\(issues.kitten.name)'s open threads are all its own")
        }
    }

    func testChannelBookPreservesAttachmentIDAndByteCountAndRendersAttachmentOnlyAsk() throws {
        let attOnly = Exchange(
            id: "e-att",
            asker: .you,
            askedAt: at,
            ask: nil,
            reply: "Reviewed your file.",
            repliedAt: at.addingTimeInterval(2),
            files: [
                ExchangeFile(name: "config.json", attachmentID: "att-1", mimeType: "application/json", byteCount: 320),
                ExchangeFile(name: "chart.png", attachmentID: "att-2", mimeType: "image/png", byteCount: 4096),
            ]
        )
        let built = book(threads: [thread("t1")], transcripts: ["t1": [attOnly]])
        let messages = try XCTUnwrap(built.threads["t1"]?.messages)
        XCTAssertEqual(messages.count, 2)
        XCTAssertEqual(messages[0].speaker, .you)
        XCTAssertNil(messages[0].text)
        XCTAssertEqual(messages[0].files.count, 2)
        XCTAssertEqual(messages[0].files[0].name, "config.json")
        XCTAssertEqual(messages[0].files[0].attachmentID, "att-1")
        XCTAssertEqual(messages[0].files[0].byteCount, 320)
        XCTAssertNil(messages[0].files[0].source)
        XCTAssertEqual(messages[0].files[1].attachmentID, "att-2")
        XCTAssertEqual(messages[0].files[1].source, .sent(threadID: "t1", attachmentID: "att-2"))
    }
}
