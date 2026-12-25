import Foundation
@testable import Shades
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class ServerPrivacyTests: XCTestCase {
    private var home: URL!
    private var mac: FakeBackend!
    private var server: FakeBackend!
    private let readings = Readings()
    private var clock = Date(timeIntervalSince1970: 1_795_723_200)

    private final class Readings: @unchecked Sendable {
        private let lock = NSLock()
        private var _count = 0
        private var _at = Date(timeIntervalSince1970: 0)
        var count: Int { lock.withLock { _count } }
        var at: Date { get { lock.withLock { _at } } set { lock.withLock { _at = newValue } } }
        func add() { lock.withLock { _count += 1 } }
    }

    private lazy var steve = Kitten(name: "Steve", role: "The website", covers: "", folder: home.path + "/steve", runsOn: .server)
    private lazy var pantry = Kitten(name: "Pantry", role: "Food", covers: "", folder: home.path + "/pantry", runsOn: .server)

    override func setUp() async throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("server-privacy-\(UUID().uuidString)")
        try repository(at: "steve", "steve")
        try repository(at: "pantry", "pantry")
        try repository(at: "kettle", "teapot")
        try FileManager.default.createDirectory(at: home.appendingPathComponent("pantry/tins"), withIntermediateDirectories: true)
        mac = FakeBackend()
        server = FakeBackend()
        mac.projects = [steve.folder: "mac-steve", pantry.folder: "mac-pantry"]
        mac.repositories = [steve.folder: Self.key("steve"), pantry.folder: Self.key("pantry")]
        server.projects = ["/srv/steve": "server-steve"]
        server.repositories = ["/srv/steve": Self.key("steve"), "/srv/pantry": Self.key("pantry")]
        readings.at = clock
    }

    override func tearDown() async throws {
        try FileManager.default.removeItem(at: home)
    }

    private static func key(_ name: String) -> String { "github.com/someone/\(name)" }

    private func repository(at folder: String, _ name: String) throws {
        let git = home.appendingPathComponent(folder + "/.git")
        try FileManager.default.createDirectory(at: git, withIntermediateDirectories: true)
        try Data("[remote \"origin\"]\n\turl = git@github.com:someone/\(name).git\n".utf8).write(to: git.appendingPathComponent("config"))
    }

    private func thread(_ id: String, at path: String?, _ repositories: String..., title: String? = nil) -> AgentThread {
        var thread = AgentThread(
            id: id, title: title ?? "Steve: \(id)", projectTitle: nil, status: .completed, model: "claude-opus-5-5", updatedAt: clock, runtimeMode: .fullAccess,
            projectPath: path, lastRunID: "\(id)-1", lastRunEndedAt: clock, lastWordsFromYouAt: clock
        )
        thread.folders = [path].compactMap { $0 }
        thread.project = path.map { ProjectFolder(path: $0, repositories: repositories.map(Self.key)) }
        return thread
    }

    private func machines(_ folders: [String]?, sendsScreen: Bool = false) -> BothMachines {
        let list = folders.flatMap { PrivateFolders($0.map { home.path + "/" + $0 }) }
        return BothMachines(mac: mac, server: server, sendsScreen: sendsScreen, privacy: ServerPrivacy(list, read: { [readings] in
            readings.add()
            return PrivateMarks($0)
        }, now: { [readings] in readings.at }))
    }

    private func listed(_ threads: [AgentThread], by both: BothMachines) async -> [String: AgentThread] {
        var lists = both.watchThreads().makeAsyncIterator()
        let showing = Task { [mac, server] in
            await until { mac!.isWatched && server!.isWatched }
            server!.show(threads)
        }
        let latest = await lists.next() ?? []
        await showing.value
        return Dictionary(latest.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
    }

    private func makeController(_ backend: BothMachines, _ folders: [String]?) -> (AppController, FakeStage) {
        let stage = FakeStage(log: Log())
        mac.projects["/shades/router"] = "project-router"
        var settings = Settings()
        settings.privateFolders = folders.flatMap { PrivateFolders($0.map { home.path + "/" + $0 }) }
        let controller = AppController(
            dependencies: AppDependencies(
                backend: backend, context: FakeContext(log: Log()), voice: FakeVoice(), inserter: FakeInserter(), keys: FakeKeys(), settings: settings,
                saveSettings: { _ in }, kittens: { [steve, pantry] in [steve, pantry] }, home: NSTemporaryDirectory(), routerFolder: { "/shades/router" },
                inbox: Inbox(since: .distantPast), saveInbox: { _ in }
            ),
            stage: stage,
            now: { [clock] in clock }
        )
        controller.threadListWait = 0
        controller.reportDelay = 0
        return (controller, stage)
    }

    private lazy var everyThread = [
        thread("steves-own", at: "/srv/steve", "steve"),
        thread("pantrys-own", at: "/srv/pantry", "pantry", title: "Pantry: Stock up"),
        thread("one-of-two-copies", at: "/srv/garden", "garden"),
        thread("one-of-three-copies", at: "/srv/garden-3", "garden"),
        thread("a-private-copy", at: "/srv/copy", "teapot"),
        thread("another-private-copy", at: "/srv/copy-2", "teapot"),
        thread("a-private-forks-copy", at: "/srv/copy-3", "upstream", "teapot"),
        thread("a-copy-of-one-called-the-same", at: "/srv/copy-4", "kettle"),
        thread("kept-in-another-repository", at: "/srv/garden/Kettle", "garden"),
        thread("only-starts-the-same", at: "/srv/kettle-notes", "garden"),
        thread("no-repository", at: "/srv/helpers"),
        thread("no-project", at: nil),
    ]

    func testWhichServerThreadsGiveTheirWordsWithAPrivateFolder() async {
        let both = machines(["kettle"])
        let threads = await listed(everyThread, by: both)
        let (controller, _) = makeController(both, ["kettle"])
        let read = threads.values.filter { controller.mayRead($0, by: controller.kitten(of: $0)) }.map(\.id).sorted()
        XCTAssertEqual(read, ["one-of-three-copies", "one-of-two-copies", "only-starts-the-same", "pantrys-own", "steves-own"])
        XCTAssertEqual(threads.values.filter(controller.isPrivate).map(\.id).sorted(), ["a-copy-of-one-called-the-same", "a-private-copy", "a-private-forks-copy", "another-private-copy", "kept-in-another-repository"])
        XCTAssertEqual(threads.values.filter { controller.mayRead($0, by: nil) }.map(\.id).sorted(), ["pantrys-own", "steves-own"], "with no kitten, only one in a folder on this Mac, as ever")
    }

    func testAPrivateFolderInsideAPlacedOneHoldsBackItsWholeRepository() async {
        let both = machines(["pantry/tins"])
        let threads = await listed(everyThread, by: both)
        let (controller, _) = makeController(both, ["pantry/tins"])
        XCTAssertEqual(threads["pantrys-own"].map(controller.isPrivate), true)
        XCTAssertEqual(threads["steves-own"].map { controller.mayRead($0, by: steve) }, true)
    }

    func testWithNoListOrAnEmptyOneAKittensThreadsGiveTheirWordsAsBefore() async {
        for folders in [nil, []] as [[String]?] {
            let both = machines(folders)
            let threads = await listed(everyThread, by: both)
            let (controller, _) = makeController(both, folders)
            XCTAssertEqual(threads.values.filter { controller.mayRead($0, by: controller.kitten(of: $0)) }.count, everyThread.count, "\(String(describing: folders))")
        }
    }

    func testTheAnswerNeverChangesAThreadsFolderItsKittenOrWhatItMayBeSent() async {
        let plain = await listed(everyThread, by: BothMachines(mac: mac, server: server, sendsScreen: true))
        let answered = await listed(everyThread, by: machines(["kettle"], sendsScreen: true))
        XCTAssertEqual(answered.count, everyThread.count)
        for (id, thread) in answered {
            XCTAssertEqual(thread.projectPath, plain[id]?.projectPath, id)
            XCTAssertEqual(thread.folders, plain[id]?.folders, id)
            XCTAssertEqual(KittenBoard.owner(of: thread, among: [steve, pantry]), plain[id].flatMap { KittenBoard.owner(of: $0, among: [steve, pantry]) }, id)
            XCTAssertEqual(thread.mayBeSentScreen, plain[id]?.mayBeSentScreen, id)
            XCTAssertEqual(thread.takesScreen, ["steves-own", "pantrys-own"].contains(id), id)
        }
    }

    func testTheRouterGetsNoLastWordsOfAServerThreadThisMacCantTell() async {
        let both = machines(["kettle"])
        let words = Dictionary(uniqueKeysWithValues: everyThread.map { ($0.id, "Words of \($0.id).") })
        server.reports = words
        let threads = await listed(everyThread, by: both)
        let (controller, stage) = makeController(both, ["kettle"])
        let mayBeTold = ["one-of-three-copies", "one-of-two-copies", "only-starts-the-same", "pantrys-own", "steves-own"]
        let ordered = threads.values.sorted { $0.id < $1.id }
        let briefs = await controller.briefs(for: ordered)
        XCTAssertEqual(zip(ordered, briefs).filter { $1.lastSaid != nil }.map(\.0.id), mayBeTold)
        XCTAssertEqual(briefs.map(\.title), ordered.map(\.title), "their titles still show")

        controller.threadsChanged(ordered)
        await controller.beginAsk()
        stage.type("how is it going?")
        await controller.replyTask?.value
        XCTAssertTrue(mac.sent.contains { $0.prompt.projectID == "project-router" && $0.prompt.text.contains("Words of ") })
        let kept = words.filter { !mayBeTold.contains($0.key) }.values
        XCTAssertFalse(mac.sent.contains { sent in kept.contains(where: sent.prompt.text.contains) }, "nor does any other model")
    }

    func testAnUnlistedLaunchersWordsAreReadOnlyWhenItsFolderIsnt() async {
        let both = machines(["kettle"])
        let threads = await listed(everyThread, by: both)
        let (controller, _) = makeController(both, ["kettle"])
        for thread in everyThread {
            server.origins[thread.id] = ThreadOrigin(title: thread.title, projectPath: thread.projectPath, startedBy: .person, project: thread.project)
            let may = await controller.mayReadLauncher(thread.id)
            XCTAssertEqual(may, threads[thread.id].map { controller.mayRead($0, by: controller.kitten(of: $0)) }, thread.id)
        }
    }

    func testAThreadArchivedOnTheServerGoesByTheSameAnswerAsBefore() async {
        let both = machines(["kettle"])
        let (controller, _) = makeController(both, ["kettle"])
        let archived = everyThread.filter { ["a-private-copy", "kept-in-another-repository", "one-of-two-copies"].contains($0.id) }
        let lists = both.watchThreads()
        let reading = Task { for await next in lists { controller.threadsChanged(next) } }
        defer { reading.cancel() }
        await until { self.mac.isWatched && self.server.isWatched }
        server.show(everyThread)
        await until { controller.latestThreads.count == self.everyThread.count }
        server.show(everyThread.filter { thread in !archived.contains { $0.id == thread.id } })
        await until { controller.latestThreads.count == self.everyThread.count - archived.count }

        var read: [String] = []
        for thread in archived {
            server.origins[thread.id] = ThreadOrigin(title: thread.title, projectPath: thread.projectPath, startedBy: .person, project: thread.project)
            if await controller.mayReadLauncher(thread.id) { read.append(thread.id) }
        }
        XCTAssertEqual(read, ["one-of-two-copies"])
    }

    func testAnArchivedLaunchersWordsAreHeldBackWhenItsWorktreeIsPrivateOnEitherMachine() async {
        let both = machines(["kettle"])
        let garden = ProjectFolder(path: "/srv/garden", repositories: [Self.key("garden")])
        both.rememberOnServer(["there"])
        let (controller, _) = makeController(both, ["kettle"])
        for (worktree, mayRead) in [nil: true, "/srv/worktrees/garden": true, "/srv/worktrees/kettle/one": false] as [String?: Bool] {
            server.origins["there"] = ThreadOrigin(title: "Steve: Launch", projectPath: garden.path, worktreePath: worktree, startedBy: .person, project: garden)
            let may = await controller.mayReadLauncher("there")
            XCTAssertEqual(may, mayRead, "on the server, \(worktree ?? "with none")")
        }
        for (worktree, mayRead) in [nil: true, "pantry": true, "kettle/worktrees/one": false] as [String?: Bool] {
            mac.origins["here"] = ThreadOrigin(title: "Steve: Launch", projectPath: steve.folder, worktreePath: worktree.map { home.path + "/" + $0 }, startedBy: .person)
            let may = await controller.mayReadLauncher("here")
            XCTAssertEqual(may, mayRead, "on this Mac, \(worktree ?? "with none")")
        }
    }

    func testTheHubIsToldOfAProjectOnTheServerWithNoThreadLeftInIt() async throws {
        let both = machines(["kettle"])
        let (controller, _) = makeController(both, ["kettle"])
        let lists = both.watchThreads()
        let reading = Task { for await next in lists { controller.threadsChanged(next) } }
        defer { reading.cancel() }
        await until { self.mac.isWatched && self.server.isWatched }
        func readable() throws -> [String] {
            let folders = try XCTUnwrap(controller.buildPhoneHubSnapshot()["readableServerFolders"] as? [[String: Any]])
            return folders.compactMap { $0["path"] as? String }
        }
        server.foldersThere = everyThread.compactMap(\.project)
        server.show([everyThread[0]])
        await until { controller.latestThreads.count == 1 }
        let expected = ["/srv/garden", "/srv/garden-3", "/srv/kettle-notes", "/srv/pantry", "/srv/steve"]
        XCTAssertEqual(try readable(), expected)
        XCTAssertEqual(readings.count, 1, "one look for all of them")

        server.show(everyThread)
        await until { controller.latestThreads.count == self.everyThread.count }
        XCTAssertEqual(try readable(), expected, "the same with their threads back")
        server.foldersThere = []
        server.show([])
        await until { controller.latestThreads.isEmpty }
        XCTAssertEqual(try readable(), [], "and none once the server has none")
    }

    func testThePrivateFoldersAreLookedThroughOnceUntilANewServerFolderShowsUpOrTenMinutesPass() async {
        let both = machines(["kettle"])
        var latest: [AgentThread] = []
        let lists = both.watchThreads()
        let reading = Task { for await next in lists { latest = next } }
        defer { reading.cancel() }
        await until { self.mac.isWatched && self.server.isWatched }
        for update in 1...20 {
            server.show(everyThread + [thread("update-\(update)", at: "/srv/steve", "steve")])
            mac.show([thread("here-\(update)", at: steve.folder)])
            await until { latest.contains { $0.id == "update-\(update)" } && latest.contains { $0.id == "here-\(update)" } }
        }
        XCTAssertEqual(readings.count, 1)

        try? repository(at: "kettle/lid", "lid")
        server.show([thread("new", at: "/srv/lid", "lid")])
        await until { latest.contains { $0.id == "new" } }
        XCTAssertEqual(readings.count, 2)
        XCTAssertEqual(latest.first { $0.id == "new" }?.isPrivateOnServer, true, "with what's there by then")

        readings.at = clock.addingTimeInterval(ServerPrivacy.longestKept + 1)
        server.show([thread("later", at: "/srv/lid", "lid")])
        await until { self.readings.count == 3 }
        XCTAssertEqual(readings.count, 3)
    }

    func testTheSelfCheckNoticesAPrivateFolderThatsGoneAsAdvice() async throws {
        let (controller, _) = makeController(machines(["kettle"]), ["kettle"])
        let before = await controller.runHealthCheck()
        XCTAssertFalse(before.contains { $0.check == HealthCheck.privateFolderGone.check })
        try FileManager.default.removeItem(at: home.appendingPathComponent("kettle"))
        let after = await controller.runHealthCheck()
        let finding = try XCTUnwrap(after.first { $0.check == HealthCheck.privateFolderGone.check })
        XCTAssertEqual(finding.problem, HealthCheck.privateFolderGone.problem)
        XCTAssertTrue(finding.advice)
    }

    func testAWindowOnAServersPrivateThreadIsNeverCaptured() async {
        let both = machines(["kettle"])
        let threads = await listed(everyThread, by: both)
        let (controller, stage) = makeController(both, ["kettle"])
        controller.threadsChanged(Array(threads.values))
        stage.isChannelsOnSettingsOrCustomSection = false
        for (id, mayCapture) in ["steves-own": true, "one-of-two-copies": true, "a-private-copy": false, "kept-in-another-repository": false, "no-repository": false, "no-project": false] {
            controller.channelsPressed(selecting: .thread(id, in: .channel(.of(steve))))
            XCTAssertEqual(controller.mayCaptureChannelsWindow(), mayCapture, id)
        }
    }
}
