@testable import Shades
import ShadesContext
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class ServerLaunchTests: XCTestCase {
    private var stage: FakeStage!
    private var backend: FakeBackend!
    private var server: FakeServerBackend!
    private var controller: AppController!
    private var claudeIsOut = false
    private var sendsScreen = false
    private var frontierMode = RuntimeMode.autoAcceptEdits
    private var syncCommand: [String]?
    private var synced: Synced!

    final class Synced: @unchecked Sendable {
        private let lock = NSLock()
        private var runs: [[String]] = []
        private var starts: [Int] = []
        private let never = AsyncStream<Void>.makeStream()
        var neverEnds = false
        var startsSoFar: @Sendable () -> Int = { 0 }

        var all: [[String]] { lock.withLock { runs } }
        var startsWhenSynced: [Int] { lock.withLock { starts } }

        func run(_ words: [String]) async {
            let started = startsSoFar()
            lock.withLock {
                runs.append(words)
                starts.append(started)
            }
            if neverEnds { for await _ in never.stream {} }
        }
    }
    private let clock = Date(timeIntervalSince1970: 1_795_723_200)
    private var steve = Kitten(name: "Steve Pawsniak", role: "Professional", covers: "their career", folder: "/k/steve", runsOn: .server)

    override func setUp() async throws {
        setUpServerAndBackend()
        claudeIsOut = false
        sendsScreen = false
        frontierMode = .autoAcceptEdits
        syncCommand = nil
    }

    private func setUpServerAndBackend() {
        backend = FakeBackend()
        backend.projects = ["/k/steve": "mac-steve", "/code/site": "mac-site"]
        backend.repositories = ["/k/steve": "github.com/someone/kitten-steve"]
        server = FakeServerBackend()
        server.projects = ["github.com/someone/kitten-steve": "server-steve"]
        synced = Synced()
        synced.startsSoFar = { [backend] in backend!.sent.count }
    }

    private func start(_ words: String = "tailor my resume", snapshot: ScreenSnapshot? = nil) async {
        await give(words, snapshot: snapshot)
        await controller.flow?.value
        await controller.frontierTask?.value
        await until { self.controller.frontierTask == nil || !self.backend.sent.isEmpty || !self.server.started.isEmpty }
        await controller.frontierTask?.value
    }

    private func give(_ words: String = "tailor my resume", snapshot: ScreenSnapshot? = nil) async {
        let log = Log()
        stage = FakeStage(log: log)
        let kitten = steve
        let clock = clock
        var settings = Settings()
        settings.frontierMode = frontierMode
        settings.server = Server(address: URL(string: "https://box.example.ts.net")!, environmentID: "e", signInHost: "box", sendsScreen: sendsScreen)
        settings.syncCommand = syncCommand
        let synced = synced!
        controller = AppController(
            dependencies: AppDependencies(
                backend: backend,
                server: server,
                runSync: { await synced.run($0) },
                context: FakeContext(log: log),
                voice: FakeVoice(),
                inserter: FakeInserter(),
                keys: FakeKeys(),
                settings: settings,
                saveSettings: { _ in },
                kittens: { [kitten] },
                routerFolder: { "/shades/router" },
                claudeLimit: ClaudeUsageLimit(resetAt: claudeIsOut ? clock.addingTimeInterval(3600) : nil)
            ),
            stage: stage,
            now: { clock }
        )
        controller.serverWait = 0.05
        controller.syncWait = 0.05
        controller.give(words, to: kitten, snapshot: snapshot)
    }

    private var startedOnThisMac: [AgentPrompt] { backend.sent.filter { $0.mode == .start }.map(\.prompt) }

    private var catSaid: [String] {
        stage.bubbles.compactMap { bubble in
            switch bubble {
            case .line(let text, _), .notice(_, let text, _, _), .reply(let text, _, _, _, _): text
            default: nil
            }
        }
    }

    func testAKittenSetToRunOnTheServerStartsThereWithYourWordsAndNothingStartsHere() async {
        await start()
        XCTAssertEqual(server.started.count, 1)
        XCTAssertEqual(server.started.first?.projectID, "server-steve", "the project there with the same repository")
        XCTAssertEqual(server.started.first?.model, .frontier, "the same model and provider as here")
        XCTAssertEqual(server.started.first?.runtimeMode, .autoAcceptEdits)
        XCTAssertEqual(Prompts.ownWords(in: server.started.first?.text ?? ""), "tailor my resume")
        XCTAssertEqual(startedOnThisMac.count, 0)
        XCTAssertFalse(catSaid.contains { $0.contains("on this Mac") })
    }

    func testAKittenThatIsntSetToRunThereStartsHereAndTheServerIsNeverAsked() async {
        steve.runsOn = .mac
        await start()
        XCTAssertEqual(server.lookups, 0)
        XCTAssertEqual(server.started.count, 0)
        XCTAssertEqual(startedOnThisMac.map(\.projectID), ["mac-steve"])
    }

    func testWithTheServerDownItStartsHereOnTheSameModelAndSaysSoQuietly() async {
        server.isDown = true
        await start()
        XCTAssertEqual(server.started.count, 0)
        XCTAssertEqual(startedOnThisMac.map(\.projectID), ["mac-steve"])
        XCTAssertEqual(startedOnThisMac.first?.model, .frontier, "the server being down never moves a kitten to another model")
        XCTAssertEqual(catSaid.last, "Steve Pawsniak has this, on this Mac, since I couldn't reach your server.")
    }

    func testAServerThatDoesntAnswerInTimeIsntWaitedOn() async {
        server.neverAnswers = true
        await start()
        XCTAssertEqual(server.started.count, 0)
        XCTAssertEqual(startedOnThisMac.map(\.projectID), ["mac-steve"])
        XCTAssertEqual(catSaid.last, "Steve Pawsniak has this, on this Mac, since I couldn't reach your server.")
    }

    func testWhateverKeptTheServerFromStartingItStartsHereOnceAndTheCatSaysWhich() async {
        let said: [(ServerNotStarted.Reason, String)] = [
            (.noAnswer, "Steve Pawsniak has this, on this Mac, since I couldn't reach your server."),
            (.tooSlowToSend, "Steve Pawsniak has this, on this Mac, since what you showed me took too long to send to your server."),
            (.refused, "Steve Pawsniak has this, on this Mac, since your server turned it down."),
        ]
        for (reason, words) in said {
            setUpServerAndBackend()
            server.notStarted = reason
            await start()
            XCTAssertEqual(server.started.count, 1, "\(reason): it was tried there")
            XCTAssertEqual(startedOnThisMac.map(\.projectID), ["mac-steve"], "\(reason): and started here once")
            XCTAssertEqual(catSaid.last, words)
        }
    }

    func testAServerSlowerToStartThanItHasToAnswerStillStartsThereAndNothingStartsHere() async {
        server.holdsTheLaunch = true
        await give()
        await until { self.server.started.count == 1 }
        let ranHere = await until(seconds: 0.5) { !self.startedOnThisMac.isEmpty }
        server.letGo()
        await controller.frontierTask?.value
        XCTAssertFalse(ranHere, "the server's \(controller.serverWait) seconds to answer were up before it started, and it was started here too")
        XCTAssertEqual(server.started.count, 1)
        XCTAssertEqual(startedOnThisMac.count, 0)
        XCTAssertFalse(catSaid.contains { $0.contains("on this Mac") })
    }

    func testALaunchTheServerTookButNeverAnsweredIsntStartedHereToo() async {
        sendsScreen = true
        server.dropsTheLaunch = true
        await start(snapshot: ScreenBoundaryTests.screen)
        XCTAssertEqual(server.started.count, 1, "it was sent there")
        XCTAssertEqual(startedOnThisMac.count, 0, "it may be running there, so it never runs here as well")
        XCTAssertEqual(catSaid.last, "I sent this to Steve Pawsniak on your server and didn't hear back, so I didn't start it here too.")
    }

    func testClaudeRunningOutWhileTheServerIsAskedStartsHere() async {
        let clock = clock
        server.whileLookingUp = { [unowned self] in
            await MainActor.run { self.controller.noteClaudeUsageLimit(resetAt: clock.addingTimeInterval(3600), message: "limit") }
        }
        await start()
        XCTAssertEqual(server.started.count, 0, "nothing starts there with Claude out")
        XCTAssertEqual(startedOnThisMac.first?.model, .fallback)
    }

    func testWorkClaudesLimitStopsOnTheServerIsSaidSinceNothingHereCarriesItOn() async {
        server.reply = .usageLimited(message: "Claude usage limit reached.", resetAt: clock.addingTimeInterval(3600))
        await start()
        XCTAssertEqual(server.started.count, 1)
        XCTAssertEqual(catSaid.last, "Claude usage limit reached.")
        XCTAssertEqual(startedOnThisMac.count, 0, "what it already did there isn't done again here")
    }

    func testWordsThatPointAtYourScreenStillHearItRanHere() async {
        server.isDown = true
        await start("what's on my screen?")
        XCTAssertEqual(startedOnThisMac.count, 1)
        guard case .notice(let caption, _, _, _)? = stage.bubble else { return XCTFail("no notice") }
        XCTAssertEqual(caption, "Steve Pawsniak has this, on this Mac, since I couldn't reach your server.")
    }

    func testAKittenWithNoProjectOnTheServerYetJustRunsHere() async {
        server.projects = [:]
        await start()
        XCTAssertEqual(server.started.count, 0)
        XCTAssertEqual(startedOnThisMac.map(\.projectID), ["mac-steve"])
        XCTAssertFalse(catSaid.contains { $0.contains("on this Mac") }, "nothing went wrong, so nothing is said about it")
    }

    func testAKittenWhoseFolderHasNoRepositoryHereRunsHere() async {
        backend.repositories = [:]
        await start()
        XCTAssertEqual(server.lookups, 0)
        XCTAssertEqual(startedOnThisMac.map(\.projectID), ["mac-steve"])
    }

    func testAKittenThatWorksInAnotherProjectStartsInThatProjectThereAndIsToldWhereItsFolderIsOnTheServer() async {
        steve.project = "/code/site"
        backend.repositories["/code/site"] = "github.com/someone/site"
        server.projects["github.com/someone/site"] = "server-site"
        server.folders["github.com/someone/kitten-steve"] = "/home/someone/kittens/steve"
        await start()
        XCTAssertEqual(server.started.map(\.projectID), ["server-site"])
        let text = server.started.first?.text ?? ""
        XCTAssertTrue(text.contains("are in /home/someone/kittens/steve. Read its CLAUDE.md before anything else."), "its instructions are named by the server's path")
        XCTAssertFalse(text.contains("/k/steve"), "this Mac's path means nothing there")
        XCTAssertEqual(startedOnThisMac.count, 0)
    }

    func testAKittenThatWorksInAnotherProjectStartsHereUnlessBothItsProjectAndItsFolderAreOnTheServer() async {
        steve.project = "/code/site"
        backend.repositories["/code/site"] = "github.com/someone/site"
        server.projects["github.com/someone/site"] = "server-site"
        await start()
        XCTAssertEqual(server.started.count, 0, "its own folder isn't on the server")
        XCTAssertEqual(startedOnThisMac.map(\.projectID), ["mac-site"])

        server.folders["github.com/someone/kitten-steve"] = "/home/someone/kittens/steve"
        server.projects["github.com/someone/site"] = nil
        await start()
        XCTAssertEqual(server.started.count, 0, "its project isn't on the server")

        server.projects["github.com/someone/site"] = "server-site"
        backend.repositories["/k/steve"] = nil
        await start()
        XCTAssertEqual(server.started.count, 0, "its own folder has no repository on this Mac")
    }

    func testBeforeAThreadFallsBackToThisMacTheSyncCommandBringsTheKittensFolderLevel() async {
        server.isDown = true
        syncCommand = ["/usr/bin/python3", "-I", "/opt/sync/kitten-sync.py", "--only"]
        await start()
        XCTAssertEqual(synced.all, [["/usr/bin/python3", "-I", "/opt/sync/kitten-sync.py", "--only", "steve"]], "the folder's name is its last word")
        XCTAssertEqual(startedOnThisMac.map(\.projectID), ["mac-steve"])
        XCTAssertEqual(synced.startsWhenSynced, [0], "the sync ran before anything started here")
    }

    func testTheSyncIsOffUnlessItsSetAndNeverRunsForAThreadThatDidntFallBack() async {
        server.isDown = true
        await start()
        XCTAssertEqual(synced.all, [], "no command set")

        server.isDown = false
        syncCommand = ["/usr/bin/true"]
        await start()
        XCTAssertEqual(server.started.count, 1)
        XCTAssertEqual(synced.all, [], "it started on the server")

        steve.runsOn = .mac
        await start()
        XCTAssertEqual(synced.all, [], "a kitten that runs here anyway")
    }

    func testASyncThatNeverEndsDoesntHoldTheThread() async {
        server.isDown = true
        syncCommand = ["/usr/bin/true"]
        synced.neverEnds = true
        await start()
        XCTAssertEqual(startedOnThisMac.map(\.projectID), ["mac-steve"])
    }

    func testAFolderNameThatCouldBeReadAsAnOptionIsNeverHandedToTheSync() async {
        server.isDown = true
        syncCommand = ["/usr/bin/true"]
        steve = Kitten(name: "Steve Pawsniak", role: "Professional", covers: "their career", folder: "/k/--all", runsOn: .server)
        backend.projects["/k/--all"] = "mac-steve"
        backend.repositories["/k/--all"] = "github.com/someone/kitten-steve"
        await start()
        XCTAssertEqual(synced.all, [])
        XCTAssertEqual(startedOnThisMac.count, 1)
    }

    func testWithYourScreenTurnedOnAnAskThatCarriesItStartsOnTheServerInFullAccessWithThePictureAttached() async {
        sendsScreen = true
        frontierMode = .fullAccess
        await start(snapshot: ScreenBoundaryTests.screen)
        let prompt = server.started.first
        XCTAssertEqual(server.started.count, 1)
        XCTAssertEqual(startedOnThisMac.count, 0)
        XCTAssertEqual(prompt?.runtimeMode, .fullAccess, "Frontier is full access, and a thread that carries your screen stays in full access")
        XCTAssertEqual(prompt?.attachments.map(\.name), ["screen.jpg"], "the picture goes as an attachment")
        XCTAssertTrue(prompt?.text.contains("<screen>") == true && prompt?.text.contains("Page-5ad1") == true, "marked as data, as it is here")
        XCTAssertFalse(prompt?.text.contains("Screenshot file:") == true, "never as a path on this Mac")
    }

    func testAFileYouDroppedGoesToTheServerByItsNameNeverByItsPathOnThisMac() async {
        sendsScreen = true
        await start(snapshot: ScreenBoundaryTests.dropped)
        let text = server.started.first?.text ?? ""
        XCTAssertEqual(server.started.count, 1)
        XCTAssertTrue(text.contains("statement-5ad1.pdf"), "its name goes")
        XCTAssertFalse(text.contains("file://") || text.contains("/files/"), "where it sits on this Mac doesn't")
    }

    func testWithYourScreenTurnedOnAServerThatsDownMeansTheSameScreenStartsHere() async {
        sendsScreen = true
        server.isDown = true
        await start(snapshot: ScreenBoundaryTests.screen)
        XCTAssertEqual(server.started.count, 0)
        XCTAssertEqual(startedOnThisMac.count, 1)
        XCTAssertTrue(startedOnThisMac.first?.text.contains("Page-5ad1") == true)
        XCTAssertEqual(startedOnThisMac.first?.attachments.map(\.name), ["screen.jpg"])
    }

    func testAScreenTooSlowToSendToTheServerStartsHereWithTheSameScreen() async {
        sendsScreen = true
        server.notStarted = .tooSlowToSend
        await start(snapshot: ScreenBoundaryTests.screen)
        XCTAssertEqual(server.started.count, 1)
        XCTAssertEqual(startedOnThisMac.count, 1)
        XCTAssertTrue(startedOnThisMac.first?.text.contains("Page-5ad1") == true)
        XCTAssertEqual(startedOnThisMac.first?.attachments.map(\.name), ["screen.jpg"])
    }

    func testWithYourScreenTurnedOnAKittenKeptOffItStillStartsHereWithoutIt() async {
        sendsScreen = true
        steve.seesScreen = false
        await start(snapshot: ScreenBoundaryTests.screen)
        XCTAssertEqual(server.lookups, 0)
        XCTAssertEqual(startedOnThisMac.count, 1)
        XCTAssertFalse(startedOnThisMac.first?.text.contains("Page-5ad1") == true)
        XCTAssertEqual(ServerPrompt(for: steve, words: "hi", screen: ScreenBoundaryTests.screen, correction: false, model: .frontier, frontierMode: .auto, projectID: "p")?.text, nil, "no prompt with a screen can be made for it at all")
    }

    func testAnAppOnThePrivacyListSendsNoPictureAndNoneOfItsWords() {
        var hidden = ScreenBoundaryTests.screen
        hidden.isPrivate = true
        let prompt = ServerPrompt(for: steve, words: "hi", screen: hidden, correction: false, model: .frontier, frontierMode: .auto, projectID: "p")
        XCTAssertEqual(prompt?.attachments.count, 0)
        XCTAssertFalse(prompt?.text.contains("5ad1") == true)
    }

    func testWhatCarriesYourScreenStartsHereWhateverTheKittenSays() async {
        await start(snapshot: ScreenBoundaryTests.screen)
        XCTAssertEqual(server.lookups, 0, "the server isn't even asked")
        XCTAssertEqual(server.started.count, 0)
        XCTAssertEqual(startedOnThisMac.count, 1)
        XCTAssertTrue(startedOnThisMac.first?.text.contains("Page-5ad1") == true)
    }

    func testAKittenKeptOffYourScreenStartsHere() async {
        steve.seesScreen = false
        await start()
        XCTAssertEqual(server.lookups, 0)
        XCTAssertEqual(startedOnThisMac.map(\.projectID), ["mac-steve"])
    }

    func testWhileClaudeIsOutEverythingStartsHereAsItDidBefore() async {
        claudeIsOut = true
        await start()
        XCTAssertEqual(server.lookups, 0)
        XCTAssertEqual(server.started.count, 0)
        XCTAssertEqual(startedOnThisMac.first?.model, .fallback)
    }
}
