@testable import Shades
import ShadesContext
import ShadesCore
import ShadesT3
import TestSupport
import XCTest

@MainActor
final class BothMachinesTests: XCTestCase {
    private var mac: FakeBackend!
    private var server: FakeBackend!
    private var both: BothMachines!
    private let clock = Date(timeIntervalSince1970: 1_795_723_200)
    private let steve = Kitten(name: "Steve Pawsniak", role: "Professional", covers: "their career", folder: "/Users/someone/kittens/steve", runsOn: .server)

    override func setUp() async throws {
        mac = FakeBackend()
        mac.projects = [steve.folder: "mac-steve"]
        mac.repositories = [steve.folder: "github.com/someone/kitten-steve"]
        server = FakeBackend()
        server.projects = ["/home/someone/kittens/steve": "server-steve"]
        server.repositories = ["/home/someone/kittens/steve": "github.com/someone/kitten-steve"]
        both = BothMachines(mac: mac, server: server)
    }

    private func thread(_ id: String, at path: String?, mode: RuntimeMode? = .auto) -> AgentThread {
        AgentThread(id: id, title: "Work \(id)", projectTitle: nil, status: .completed, model: "claude-opus-5-5", updatedAt: clock, runtimeMode: mode, projectPath: path)
    }

    private func listed() async -> [AgentThread] {
        var lists = both.watchThreads().makeAsyncIterator()
        let showing = Task { [mac, server] in
            await until { mac!.isWatched && server!.isWatched }
            mac!.show([thread("here", at: steve.folder)])
            server!.show([thread("there", at: "/home/someone/kittens/steve"), thread("elsewhere", at: "/home/someone/code/app")])
        }
        var latest: [AgentThread] = []
        while latest.count < 3, let next = await lists.next() { latest = next }
        await showing.value
        return latest
    }

    private func sent(to backend: FakeBackend) -> [String] {
        backend.sent.filter { $0.mode == .forward }.compactMap(\.threadID)
    }

    private func outcome(of stream: AsyncThrowingStream<AgentReplyEvent, Error>) async -> String {
        do {
            for try await _ in stream {}
            return "sent"
        } catch {
            return error.localizedDescription
        }
    }

    func testWhatAThreadIsOnIsReadFromTheMachineItLivesOn() async {
        _ = await listed()
        let run = { (id: String) in RunWork(id: id, startedAt: self.clock, movedAt: self.clock) }
        mac.work = ["here": [run("mac")], "there": [run("wrong")]]
        server.work = ["there": [run("server")], "here": [run("wrong")]]
        let here = await both.transcript(threadID: "here")
        let there = await both.transcript(threadID: "there")
        XCTAssertEqual(here?.runs.map(\.id), ["mac"])
        XCTAssertEqual(there?.runs.map(\.id), ["server"])
    }

    func testThreadsFromBothMachinesComeAsOneListAndAServerThreadSitsInItsKittensFolderHere() async {
        let all = await listed()
        XCTAssertEqual(Set(all.map(\.id)), ["here", "there", "elsewhere"])
        XCTAssertEqual(all.first { $0.id == "here" }?.machine, .mac)
        let there = all.first { $0.id == "there" }
        XCTAssertEqual(there?.machine, .server)
        XCTAssertEqual(there?.projectPath, steve.folder, "the same repository's folder on this Mac, so it's Steve's thread here too")
        XCTAssertTrue(there.map { KittenBoard.belongs($0, to: steve) } == true)
        XCTAssertEqual(all.first { $0.id == "elsewhere" }?.projectPath, "/home/someone/code/app", "a folder this Mac doesn't have keeps the server's path")
        XCTAssertEqual(there?.folders, [steve.folder])
        XCTAssertEqual(all.first { $0.id == "elsewhere" }?.folders, [], "and can't be told from a private one here")
    }

    private func answer(_ request: String, in thread: String, text: String, behavior: FollowUpBehavior) async throws -> AnswerTaken {
        let answer = CardAnswer(carriedOut: UnsentAnswer(id: request, threadID: thread, text: text, at: Date(), isOnServer: thread == "there"))
        return try await both.answer(answer, after: RefusedTries(last: 0) { _ in }, behavior: behavior) { true }
    }

    func testAReplyGoesToTheMachineItsThreadLivesOn() async {
        _ = await listed()
        let there = await outcome(of: both.forward(threadID: "there", text: "one more thing", attachments: [], behavior: .queue))
        let here = await outcome(of: both.forward(threadID: "here", text: "and here", attachments: [], behavior: .queue))
        XCTAssertEqual([there, here], ["sent", "sent"])
        XCTAssertEqual(sent(to: server), ["there"])
        XCTAssertEqual(sent(to: mac), ["here"])
    }

    func testAnAnswerToACardKeepsItsIDOnTheMachineItsThreadLivesOn() async throws {
        _ = await listed()
        server.taken = ["shades-answer:run-1:a": "Allow"]
        let onServer = try await answer("shades-answer:run-1:a", in: "there", text: "Deny", behavior: .steer)
        let onMac = try await answer("shades-answer:run-1:b", in: "here", text: "Deny", behavior: .steer)
        XCTAssertEqual([onServer, onMac], [.another("Allow"), .yours], "your phone answered the server's first")
        XCTAssertEqual(mac.taken, ["shades-answer:run-1:b": "Deny"])
        XCTAssertEqual(sent(to: server), [])
    }

    func testNothingFromYourScreenFollowsAThreadToTheServer() async {
        _ = await listed()
        let picture = AgentAttachment(name: "screen.jpg", mimeType: "image/jpeg", data: Data("Picture-5ad1".utf8))
        let screen = Prompts.forwarded(words: "this one", snapshot: ScreenBoundaryTests.screen, screenshotPath: nil, screenLeftOut: false)
        let withPicture = await outcome(of: both.forward(threadID: "there", text: "this one", attachments: [picture], behavior: .queue))
        let withText = await outcome(of: both.forward(threadID: "there", text: screen, attachments: [], behavior: .queue))
        XCTAssertEqual(withPicture, CatWords.screenStaysOnThisMac)
        XCTAssertEqual(withText, CatWords.screenStaysOnThisMac)
        do {
            try await both.deliver(threadID: "there", text: screen)
            XCTFail("it was delivered")
        } catch {
            XCTAssertEqual(error.localizedDescription, CatWords.screenStaysOnThisMac)
        }
        do {
            _ = try await answer("shades-answer:run-1:a", in: "there", text: screen, behavior: .steer)
            XCTFail("it was sent as an answer")
        } catch {
            XCTAssertEqual(error.localizedDescription, CatWords.screenStaysOnThisMac)
        }
        XCTAssertEqual(server.sent.count, 0, "the server was sent nothing at all")

        let toTheMac = await outcome(of: both.forward(threadID: "here", text: screen, attachments: [picture], behavior: .queue))
        XCTAssertEqual(toTheMac, "sent", "a thread on this Mac takes it as before")
    }

    func testWithYourScreenTurnedOnItFollowsAServerThreadOnlyInAModeThatTakesIt() async {
        both = BothMachines(mac: mac, server: server, sendsScreen: true)
        var lists = both.watchThreads().makeAsyncIterator()
        let showing = Task { [mac, server] in
            await until { mac!.isWatched && server!.isWatched }
            mac!.show([])
            server!.show([
                thread("careful", at: "/home/someone/kittens/steve", mode: .auto),
                thread("free", at: "/home/someone/kittens/steve", mode: .fullAccess),
                thread("unknown", at: "/home/someone/kittens/steve", mode: nil),
            ])
        }
        var latest: [AgentThread] = []
        while latest.count < 3, let next = await lists.next() { latest = next }
        await showing.value
        XCTAssertEqual(latest.first { $0.id == "careful" }?.takesScreen, true)
        XCTAssertEqual(latest.first { $0.id == "free" }?.takesScreen, true, "full access takes your screen too")
        XCTAssertEqual(latest.first { $0.id == "unknown" }?.takesScreen, false, "a mode nobody knows never gets your screen")

        let picture = AgentAttachment(name: "screen.jpg", mimeType: "image/jpeg", data: Data("Picture-5ad1".utf8))
        let toCareful = await outcome(of: both.forward(threadID: "careful", text: "this one", attachments: [picture], behavior: .queue))
        let toFree = await outcome(of: both.forward(threadID: "free", text: "this one", attachments: [picture], behavior: .queue))
        let toUnknown = await outcome(of: both.forward(threadID: "unknown", text: "this one", attachments: [picture], behavior: .queue))
        XCTAssertEqual(toCareful, "sent")
        XCTAssertEqual(toFree, "sent")
        XCTAssertEqual(toUnknown, CatWords.screenStaysOnThisMac)
        XCTAssertEqual(sent(to: server), ["careful", "free"])
    }

    func testAServerFolderThisMacCantMatchNeverTakesYourScreenAndCantVouchForAThreadItStarted() async {
        both = BothMachines(mac: mac, server: server, sendsScreen: true)
        var lists = both.watchThreads().makeAsyncIterator()
        let showing = Task { [mac, server] in
            await until { mac!.isWatched && server!.isWatched }
            mac!.show([])
            server!.show([thread("unplaced", at: "/home/someone/kittens/clawde"), thread("nowhere", at: nil), thread("placed", at: "/home/someone/kittens/steve")])
        }
        var latest: [AgentThread] = []
        while latest.count < 3, let next = await lists.next() { latest = next }
        await showing.value
        XCTAssertEqual(latest.first { $0.id == "placed" }?.takesScreen, true)
        XCTAssertEqual(latest.first { $0.id == "unplaced" }?.takesScreen, false, "it might be the folder of a kitten kept off your screen")
        XCTAssertEqual(latest.first { $0.id == "nowhere" }?.takesScreen, false)

        let picture = AgentAttachment(name: "screen.jpg", mimeType: "image/jpeg", data: Data("Picture-5ad1".utf8))
        let said = await outcome(of: both.forward(threadID: "unplaced", text: "this one", attachments: [picture], behavior: .queue))
        XCTAssertEqual(said, CatWords.screenStaysOnThisMac)
        XCTAssertEqual(sent(to: server), [])

        server.origins["unplaced"] = ThreadOrigin(title: "Work", projectPath: "/home/someone/kittens/clawde", startedBy: .person)
        let origin = await both.origin(of: "unplaced")
        XCTAssertEqual(origin?.startedBy, .unknown, "so a thread it started can't be traced clear through it")
    }

    func testTheLastCheckAsksTheSameRuleAsTheThreadItselfOnAProviderWithNoAutoOfItsOwn() async {
        both = BothMachines(mac: mac, server: server, sendsScreen: true)
        var onGrok = thread("grok", at: "/home/someone/kittens/steve", mode: .auto)
        onGrok.provider = "grok"
        onGrok.model = "grok-4"
        var onGeminiAuto = thread("gemini-auto", at: "/home/someone/kittens/steve", mode: .auto)
        onGeminiAuto.provider = "antigravity"
        onGeminiAuto.model = "gemini-4-neon"
        var onGeminiFull = thread("gemini-full", at: "/home/someone/kittens/steve", mode: .fullAccess)
        onGeminiFull.provider = "antigravity"
        onGeminiFull.model = "gemini-4-neon"
        let onClaude = thread("claude", at: "/home/someone/kittens/steve", mode: .auto)
        var lists = both.watchThreads().makeAsyncIterator()
        let showing = Task { [mac, server] in
            await until { mac!.isWatched && server!.isWatched }
            mac!.show([])
            server!.show([onGrok, onGeminiAuto, onGeminiFull, onClaude])
        }
        var latest: [AgentThread] = []
        while latest.count < 4, let next = await lists.next() { latest = next }
        await showing.value
        XCTAssertEqual(latest.first { $0.id == "grok" }?.takesScreen, false, "T3 allows everything in Auto there without asking")
        XCTAssertEqual(latest.first { $0.id == "gemini-auto" }?.takesScreen, false, "Antigravity only takes your screen in full access")
        XCTAssertEqual(latest.first { $0.id == "gemini-full" }?.takesScreen, true)

        let picture = AgentAttachment(name: "screen.jpg", mimeType: "image/jpeg", data: Data("Picture-5ad1".utf8))
        let toGrok = await outcome(of: both.forward(threadID: "grok", text: "this one", attachments: [picture], behavior: .queue))
        let toGeminiAuto = await outcome(of: both.forward(threadID: "gemini-auto", text: "this one", attachments: [picture], behavior: .queue))
        let toGeminiFull = await outcome(of: both.forward(threadID: "gemini-full", text: "this one", attachments: [picture], behavior: .queue))
        let toClaude = await outcome(of: both.forward(threadID: "claude", text: "this one", attachments: [picture], behavior: .queue))
        XCTAssertEqual(toGrok, CatWords.screenStaysOnThisMac)
        XCTAssertEqual(toGeminiAuto, CatWords.screenStaysOnThisMac)
        XCTAssertEqual(toGeminiFull, "sent")
        XCTAssertEqual(toClaude, "sent")
        XCTAssertEqual(sent(to: server), ["gemini-full", "claude"])
    }

    func testAServerThreadListedBeforeItsRepositoryIsKnownIsPlacedOnceItIs() async {
        let known = server.repositories
        server.repositories = [:]
        var lists = both.watchThreads().makeAsyncIterator()
        let showing = Task { [mac, server] in
            await until { mac!.isWatched && server!.isWatched }
            server!.show([thread("there", at: "/home/someone/kittens/steve")])
        }
        var latest: [AgentThread] = []
        while latest.isEmpty, let next = await lists.next() { latest = next }
        await showing.value
        XCTAssertEqual(latest.first?.projectPath, "/home/someone/kittens/steve", "not placed yet")

        server.repositories = known
        server.show([thread("there", at: "/home/someone/kittens/steve")])
        while latest.first?.projectPath != steve.folder, let next = await lists.next() { latest = next }
        XCTAssertTrue(latest.first.map { KittenBoard.belongs($0, to: steve) } == true, "the server passes its list on again once it knows")
    }

    func testAServerThreadListedBeforeThisMacKnowsItsRepositoriesIsPlacedOnceItDoes() async {
        let known = mac.repositories
        mac.repositories = [:]
        var lists = both.watchThreads().makeAsyncIterator()
        let showing = Task { [mac, server] in
            await until { mac!.isWatched && server!.isWatched }
            server!.show([thread("there", at: "/home/someone/kittens/steve")])
        }
        var latest: [AgentThread] = []
        while latest.isEmpty, let next = await lists.next() { latest = next }
        await showing.value
        let asked = server.repositoriesAsked.count

        mac.repositories = known
        mac.show([thread("here", at: steve.folder)])
        while latest.count < 2, let next = await lists.next() { latest = next }
        XCTAssertEqual(latest.first { $0.id == "there" }?.projectPath, steve.folder)
        XCTAssertEqual(server.repositoriesAsked.count, asked, "the server had already said which repository it is")
    }

    func testThisMacsUpdatesNeverAskTheServerAboutAThreadItCantPlaceOrWaitOnIt() async {
        var latest: [AgentThread] = []
        let lists = both.watchThreads()
        let reading = Task { for await next in lists { latest = next } }
        defer { reading.cancel() }
        await until { self.mac.isWatched && self.server.isWatched }
        server.show((0..<5).map { thread("elsewhere-\($0)", at: "/home/someone/code/app") })
        await until { latest.count == 5 }
        XCTAssertEqual(server.repositoriesAsked, ["/home/someone/code/app"], "once for the folder, not for each thread in it")

        server.neverSaysRepositories = true
        for update in 1...50 { mac.show([thread("here-\(update)", at: steve.folder)]) }
        let arrived = await until { latest.contains { $0.id == "here-50" } }
        XCTAssertTrue(arrived, "this Mac's threads wait for nobody")
        XCTAssertEqual(latest.count, 6)
        XCTAssertEqual(server.repositoriesAsked.count, 1, "each ask while the server's away is another try at reaching it")
    }

    func testAReplyToAThreadOnAServerThatsDownSaysSoAndGoesNowhere() async {
        _ = await listed()
        server.forwardError = URLError(.cannotConnectToHost)
        let said = await outcome(of: both.forward(threadID: "there", text: "one more thing", attachments: [], behavior: .queue))
        XCTAssertEqual(said, "I can't reach your server, where that thread lives, so this didn't go through. Try again once it's back.")
        XCTAssertEqual(sent(to: mac), [], "it never lands in a thread on this Mac instead")
    }

    func testAnswersArchivesReportsAndOpeningGoToTheThreadsOwnMachine() async throws {
        _ = await listed()
        server.reports["there"] = "Done there."
        try await both.respond(to: ApprovalRequest(id: "r1", threadID: "there", threadTitle: "t", kind: .command, summary: "ls", createdAt: clock), with: .accept)
        try await both.archive(threadID: "there")
        try await both.open(threadID: "there")
        let report = try await both.report(threadID: "there", run: nil)
        XCTAssertEqual(report, "Done there.")
        XCTAssertEqual(server.responses.map(\.0), ["r1"])
        XCTAssertEqual(server.archived, ["there"])
        XCTAssertEqual(server.opened, ["there"], "opened with the server's own environment")
        XCTAssertEqual(mac.responses.count + mac.archived.count + mac.opened.count, 0)

        try await both.archive(threadID: "here")
        XCTAssertEqual(mac.archived, ["here"])
    }

    func testAThreadJustStartedOnTheServerIsRepliedToThereBeforeAnyListNamesIt() async {
        let prompt = ServerPrompt(for: steve, words: "tailor my resume", correction: false, model: .frontier, runtimeMode: .auto, projectID: "server-steve")
        var started: String?
        do {
            for try await event in both.start(prompt) {
                if case .started(let id) = event { started = id }
            }
        } catch {
            XCTFail("\(error)")
        }
        let id = started ?? ""
        XCTAssertFalse(id.isEmpty)
        _ = await outcome(of: both.forward(threadID: id, text: "and the cover letter", attachments: [], behavior: .queue))
        XCTAssertEqual(sent(to: server), [id])
        XCTAssertEqual(sent(to: mac), [])
    }

    func testReadingEveryThreadNeverWaitsOnTheServerAndHasItsThreadsByTheNextRead() async {
        mac.listed = [thread("here", at: steve.folder)]
        server.neverGivesItsList = true
        let alone = await both.allThreads()
        XCTAssertEqual(alone?.map(\.id), ["here"], "this Mac's threads came back while the server said nothing")

        let answering = FakeBackend()
        answering.listed = [thread("there", at: "/home/someone/kittens/steve")]
        answering.repositories = server.repositories
        let together = BothMachines(mac: mac, server: answering)
        _ = await together.allThreads()
        await until { await together.allThreads()?.count == 2 }
        let all = await together.allThreads()
        XCTAssertEqual(all?.map(\.id), ["here", "there"])
        XCTAssertEqual(all?.last?.machine, .server)
        XCTAssertEqual(all?.last?.projectPath, steve.folder)
    }

    func testAServerThreadsOriginIsReadFromTheServerInThisMacsPaths() async {
        _ = await listed()
        server.origins["there"] = ThreadOrigin(title: "Work", projectPath: "/home/someone/kittens/steve", startedBy: .person)
        let origin = await both.origin(of: "there")
        XCTAssertEqual(origin?.projectPath, steve.folder)
    }

    func testCarryOnAndSwitchModelGoToTheThreadsOwnMachineAndNeverSendYourScreenToTheServer() async throws {
        _ = await listed()
        let carriedThere = try await both.carryOn(threadID: "there", after: "r1", text: "---\nCarry on.", on: .fallback)
        let carriedHere = try await both.carryOn(threadID: "here", after: "r2", text: "---\nCarry on.", on: .fallback)
        XCTAssertTrue(carriedThere)
        XCTAssertTrue(carriedHere)
        XCTAssertEqual(server.carriedOn, [.init(threadID: "there", run: "r1", model: .fallback)])
        XCTAssertEqual(mac.carriedOn, [.init(threadID: "here", run: "r2", model: .fallback)])

        let screen = "---\n" + Prompts.forwarded(words: "carry on", snapshot: ScreenBoundaryTests.screen, screenshotPath: nil, screenLeftOut: false)
        do {
            _ = try await both.carryOn(threadID: "there", after: "r3", text: screen, on: .fallback)
            XCTFail("screen text reached server carryOn")
        } catch {
            XCTAssertEqual(error.localizedDescription, CatWords.screenStaysOnThisMac)
        }
        XCTAssertEqual(server.carriedOn.count, 1)

        let switchedThere = try await both.switchModel(of: "there", to: .model(.fallback))
        let switchedHere = try await both.switchModel(of: "here", to: .model(.frontier))
        XCTAssertTrue(switchedThere)
        XCTAssertTrue(switchedHere)
        XCTAssertEqual(server.switched, ["there": .model(.fallback)])
        XCTAssertEqual(mac.switched, ["here": .model(.frontier)])

        server.carryOnError = URLError(.cannotConnectToHost)
        do {
            _ = try await both.carryOn(threadID: "there", after: "r4", text: "---\nCarry on.", on: .fallback)
            XCTFail("unreachable server did not throw")
        } catch {
            XCTAssertEqual(error.localizedDescription, CatWords.serverOutOfReach)
        }
        XCTAssertEqual(mac.carriedOn.count, 1)
    }

    func testListedThreadsReadsTheThreadsOwnMachineAndScheduledTasksCombinesBothMachines() async {
        _ = await listed()
        mac.listed = [thread("here", at: steve.folder)]
        server.listed = [thread("there", at: "/home/someone/kittens/steve")]
        let serverList = await both.listedThreads(for: "there")
        let macList = await both.listedThreads(for: "here")
        XCTAssertEqual(serverList?.map(\.id), ["there"])
        XCTAssertEqual(macList?.map(\.id), ["here"])

        let macTask = ScheduledTask(title: "Mac routine", projectID: "mac-steve", runsAtSetTime: false, threadID: "here")
        let serverTask = ScheduledTask(title: "Server routine", projectID: "server-steve", runsAtSetTime: false, threadID: "there")
        mac.scheduled = [macTask]
        server.neverGivesItsSchedules = true
        let withoutWaiting = await both.scheduledTasks()
        XCTAssertEqual(withoutWaiting, [macTask])
        XCTAssertFalse(both.hasServerScheduledTasks)

        let answering = FakeBackend()
        answering.scheduled = [serverTask]
        let together = BothMachines(mac: mac, server: answering)
        _ = await together.scheduledTasks()
        await until { together.hasServerScheduledTasks }
        let combined = await together.scheduledTasks()
        var taggedServerTask = serverTask
        taggedServerTask.machine = .server
        XCTAssertEqual(combined, [macTask, taggedServerTask])

        answering.scheduled = nil
        _ = await together.scheduledTasks()
        let keptCached = await together.scheduledTasks()
        XCTAssertEqual(keptCached, [macTask, taggedServerTask])
    }

    func testRememberOnServerRoutesCommandsBeforeAnyThreadListArrives() async throws {
        both.rememberOnServer(["settled-on-server"])
        let switched = try await both.switchModel(of: "settled-on-server", to: .model(.frontier))
        XCTAssertTrue(switched)
        XCTAssertEqual(server.switched["settled-on-server"], .model(.frontier))
        XCTAssertNil(mac.switched["settled-on-server"])
    }

    func testAnAnswerSentOnceGoesToItsThreadsMachineUnderItsOwnIDAndSaysWhenTheServerIsOutOfReach() async throws {
        _ = await listed()
        _ = try await answer("a1", in: "here", text: "---\nYes.", behavior: .steer)
        _ = try await answer("a2", in: "there", text: "---\nNo.", behavior: .queue)
        XCTAssertEqual(mac.answersTried, ["a1"])
        XCTAssertEqual(server.answersTried, ["a2"])
        XCTAssertEqual(server.sent.last?.behavior, .queue)

        for (problem, mayHaveArrived) in [(URLError(.cannotConnectToHost) as Error, false), (T3Error.notRunning, false), (T3Error.connectionLost, true), (T3Error.timedOut, true)] {
            server.forwardError = problem
            do {
                _ = try await answer("a3", in: "there", text: "---\nYes.", behavior: .steer)
                XCTFail("unreachable server did not throw")
            } catch {
                XCTAssertEqual(error.localizedDescription, CatWords.serverOutOfReach)
                XCTAssertEqual((error as? ServerOutOfReach)?.mayHaveArrived, mayHaveArrived, "\(problem)")
            }
        }
        do {
            _ = try await answer("a4", in: "there", text: "<screen>\nwords\n</screen>", behavior: .steer)
            XCTFail("a screen went to the server")
        } catch {
            XCTAssertTrue(error is ScreenStaysOnThisMac)
        }
        XCTAssertEqual(mac.answersTried, ["a1"], "never to this Mac instead")
    }

    func testStopRunAndContinueRunRouteToTheThreadsOwnMachineAndKeepScreenOffTheServer() async throws {
        _ = await listed()
        let stoppedHere = try await both.stopRun(threadID: "here", runID: "r-mac")
        let stoppedThere = try await both.stopRun(threadID: "there", runID: "r-srv")
        XCTAssertTrue(stoppedHere)
        XCTAssertTrue(stoppedThere)
        XCTAssertEqual(mac.stoppedRuns, [.init(threadID: "here", runID: "r-mac")])
        XCTAssertEqual(server.stoppedRuns, [.init(threadID: "there", runID: "r-srv")])

        let note = Prompts.manualCarryOn()
        let continuedHere = try await both.continueRun(threadID: "here", after: "r-mac", text: note)
        let continuedThere = try await both.continueRun(threadID: "there", after: "r-srv", text: note)
        XCTAssertTrue(continuedHere)
        XCTAssertTrue(continuedThere)
        XCTAssertEqual(mac.continuedRuns, [.init(threadID: "here", after: "r-mac", text: note)])
        XCTAssertEqual(server.continuedRuns, [.init(threadID: "there", after: "r-srv", text: note)])

        let withScreen = "<screen>Private</screen>"
        do {
            _ = try await both.continueRun(threadID: "there", after: "r-srv", text: withScreen)
            XCTFail("screen text was sent to the server")
        } catch {
            XCTAssertEqual(error.localizedDescription, CatWords.screenStaysOnThisMac)
        }
        XCTAssertEqual(server.continuedRuns.count, 1)
    }

    func testEnvironmentIDReadsEachMachinesOwnEnvironmentWithoutWaitingOnAnUnresponsiveServer() async {
        mac.environment = "mac-env"
        server.environment = "server-env"
        let macEnv = await both.environmentID(for: .mac)
        let serverEnv = await both.environmentID(for: .server)
        XCTAssertEqual(macEnv, "mac-env")
        XCTAssertEqual(serverEnv, "server-env")

        func makeController(backend: AgentBackend) -> AppController {
            var settings = Settings()
            settings.phone = true
            let controller = AppController(
                dependencies: AppDependencies(
                    backend: backend,
                    context: FakeContext(log: Log()),
                    voice: FakeVoice(),
                    inserter: FakeInserter(),
                    keys: FakeKeys(),
                    settings: settings,
                    saveSettings: { _ in },
                    kittens: { [self.steve] },
                    routerFolder: { "/shades/router" },
                    inbox: Inbox(since: .distantPast),
                    saveInbox: { _ in },
                    phoneKeys: MemoryPhoneKeys(),
                    servePhone: { _ in "https://mac.example.ts.net:4797" },
                    stopServingPhone: {},
                    sendPush: { _ in 201 }
                ),
                stage: FakeStage(log: Log()),
                now: { self.clock }
            )
            controller.threadListWait = 0
            controller.reportDelay = 0
            return controller
        }

        let bothReady = makeController(backend: both)
        defer { bothReady.stopPhone() }
        bothReady.startPhone()
        let loadedBoth = await until { bothReady.phone?.t3 == [.mac: "mac-env", .server: "server-env"] }
        XCTAssertTrue(loadedBoth, "phone link loads both Mac and server environment IDs")

        let silentServer = FakeBackend()
        silentServer.neverGivesEnvironment = true
        let macOnlyReady = makeController(backend: BothMachines(mac: mac, server: silentServer))
        defer { macOnlyReady.stopPhone() }
        macOnlyReady.startPhone()
        let loadedMac = await until { macOnlyReady.phone?.t3 == [.mac: "mac-env"] }
        XCTAssertTrue(loadedMac, "Mac environment ID loads even if the server never answers")
    }

    func testAttachmentsAndPicturesRouteToTheMachineTheirThreadLivesOn() async {
        _ = await listed()
        mac.attachments["here:a-mac"] = DownloadedAttachment(id: "a-mac", mimeType: "application/json", data: Data("{\"on\":\"mac\"}".utf8))
        server.attachments["there:a-srv"] = DownloadedAttachment(id: "a-srv", mimeType: "application/json", data: Data("{\"on\":\"server\"}".utf8))
        mac.keptPictures["here:p-mac"] = Data("mac-img".utf8)
        server.keptPictures["there:p-srv"] = Data("srv-img".utf8)

        let macAtt = await both.attachment(threadID: "here", id: "a-mac", maxBytes: 1024)
        let srvAtt = await both.attachment(threadID: "there", id: "a-srv", maxBytes: 1024)
        XCTAssertEqual(macAtt?.data, Data("{\"on\":\"mac\"}".utf8))
        XCTAssertEqual(srvAtt?.data, Data("{\"on\":\"server\"}".utf8))
        XCTAssertEqual(mac.attachmentsRequested.map(\.id), ["a-mac"])
        XCTAssertEqual(server.attachmentsRequested.map(\.id), ["a-srv"])

        let macPic = await both.picture(threadID: "here", attachmentID: "p-mac")
        let srvPic = await both.picture(threadID: "there", attachmentID: "p-srv")
        XCTAssertEqual(macPic, Data("mac-img".utf8))
        XCTAssertEqual(srvPic, Data("srv-img".utf8))
        XCTAssertEqual(mac.picturesRequested.map(\.attachmentID), ["p-mac"])
        XCTAssertEqual(server.picturesRequested.map(\.attachmentID), ["p-srv"])
    }
}
