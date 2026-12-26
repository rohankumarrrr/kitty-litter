import Foundation
@testable import Shades
import ShadesCore
import XCTest

@MainActor
final class PhoneHubPrivacyTests: XCTestCase {
    private let noon = Date(timeIntervalSince1970: 1_750_000_000)
    private var home: URL!
    private lazy var steve = Kitten(name: "Steve", role: "Helper", covers: "", folder: home.path + "/steve", runsOn: .server)
    private lazy var spout = Kitten(name: "Spout", role: "Pouring", covers: "", folder: home.path + "/kettle/spout")
    private lazy var later = Kitten(name: "Later", role: "Not yet", covers: "", folder: home.path + "/later", planned: true)

    override func setUp() async throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("hub-privacy-\(UUID().uuidString)")
        for name in ["steve", "kettle/spout", "garden"] {
            try FileManager.default.createDirectory(at: home.appendingPathComponent(name), withIntermediateDirectories: true)
        }
    }

    override func tearDown() async throws {
        try FileManager.default.removeItem(at: home)
    }

    private func onMac(_ id: String, in folder: String?, title: String) -> AgentThread {
        var thread = AgentThread(id: id, title: title, projectTitle: nil, status: .completed, model: "m", updatedAt: noon, projectPath: folder.map { home.path + "/" + $0 })
        thread.folders = [thread.projectPath].compactMap { $0 }
        return thread
    }

    private func onServer(_ id: String, at path: String, _ repository: String?, isPrivate: Bool?, folder: Bool?, on mac: String? = nil, title: String = "Steve: There") -> AgentThread {
        var thread = onMac(id, in: mac, title: title)
        thread.machine = .server
        thread.projectPath = thread.projectPath ?? path
        thread.isPrivateOnServer = isPrivate
        thread.project = ProjectFolder(path: path, repositories: [repository].compactMap { $0 })
        thread.project?.isPrivate = folder
        return thread
    }

    private lazy var threads = [
        onMac("steves", in: "steve", title: "Steve: Here"),
        onMac("spouts", in: "kettle/spout", title: "Spout: Pour"),
        onMac("yours", in: "garden", title: "Water plan"),
        onMac("gone", in: "removed", title: "Steve: Gone"),
        onServer("placed", at: "/srv/steve", "example.com/steve", isPrivate: false, folder: false, on: "steve"),
        onServer("placed-and-shared", at: "/srv/steve-2", "example.com/kettle", isPrivate: true, folder: true, on: "steve"),
        onServer("private-copy", at: "/srv/copy", "example.com/kettle", isPrivate: true, folder: true),
        onServer("private-worktree", at: "/srv/garden", "example.com/garden", isPrivate: true, folder: false),
        onServer("untold", at: "/srv/helpers", nil, isPrivate: nil, folder: nil),
        onServer("readable", at: "/srv/garden", "example.com/garden", isPrivate: false, folder: false),
        onServer("nobodys", at: "/srv/shed", "example.com/shed", isPrivate: false, folder: false, title: "Seed list"),
        onServer("placed-in-private", at: "/srv/spout", "example.com/spout", isPrivate: false, folder: false, on: "kettle/spout", title: "Spout: There"),
    ]

    private func project(_ path: String, _ repositories: String..., otherFolders: [String]? = [], isPrivate: Bool?) -> ProjectFolder {
        var project = ProjectFolder(path: path, repositories: repositories, otherFolders: otherFolders)
        project.isPrivate = isPrivate
        return project
    }

    private lazy var serverFolders = [
        project("/srv/pond", "example.com/pond", "example.com/fork", isPrivate: false),
        project("/srv/orchard", "example.com/orchard", otherFolders: ["/srv/more"], isPrivate: nil),
        project("/srv/unread", "example.com/unread", otherFolders: nil, isPrivate: false),
        project("/srv/lid", "example.com/kettle", isPrivate: true),
        project("/srv/steve", "example.com/steve", isPrivate: nil),
        project("/srv/copy", "example.com/kettle", isPrivate: false),
    ]

    private func build(_ privateFolders: PrivateFolders?, schedules: [ScheduledTask] = []) throws -> [String: Any] {
        let kittens = [steve, spout, later]
        var book = ChannelBook.build(
            kittens: kittens,
            threads: threads,
            transcripts: Dictionary(uniqueKeysWithValues: threads.map { ($0.id, [Exchange(id: "e-\($0.id)", asker: .you, askedAt: noon, ask: "Go on", reply: "Words of \($0.id).", repliedAt: noon)]) }),
            isReading: false, unreadable: 0, cantReachT3: false
        )
        book.schedules = schedules
        let config = PhoneHubSnapshot.Config(
            macEnvironmentID: "mac", serverSendsScreen: false, privateFolders: privateFolders, quickModel: .quick, frontierModel: .frontier, fallbackModel: .fallback,
            workMode: .fullAccess, channelNotifications: [:], notifyFinished: .off, doNotDisturb: false, followUpBehavior: .steer, lockdown: nil, usageLine: nil,
            claudeFallbackResetAt: nil, you: nil, userStoppedRuns: [:],
            repositoryByPath: [steve.folder: "example.com/steve", home.path + "/copy-of-steve": "example.com/steve", spout.folder: "example.com/spout"], serverFolders: serverFolders, now: noon
        )
        let built = PhoneHubSnapshot.build(book: book, kittens: kittens, priorities: Priorities(), config: config).object
        let data = try JSONSerialization.data(withJSONObject: built)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func whatItAnswers(in snapshot: [String: Any]) throws -> [String: Bool] {
        try XCTUnwrap(snapshot["listed"] as? [String: [String: Any]]).compactMapValues { $0["mayBeRead"] as? Bool }
    }

    private func words(in snapshot: [String: Any]) throws -> [String] {
        try XCTUnwrap(snapshot["threads"] as? [String: [String: Any]]).filter { ($0.value["messages"] as? [Any])?.isEmpty == false }.keys.sorted()
    }

    func testTheHubIsToldOfEachThreadAndServerFolderWhetherItMayBeRead() throws {
        let snapshot = try build(PrivateFolders([home.path + "/kettle"]))
        let answers = try whatItAnswers(in: snapshot)
        XCTAssertEqual(answers.count, threads.count, "one for every thread")
        XCTAssertEqual(answers.filter(\.value).keys.sorted(), ["nobodys", "placed", "readable", "steves", "yours"])
        let readable: [[String: Any]] = [
            ["path": "/srv/garden", "repositories": ["example.com/garden"], "otherFolders": [String]()],
            ["path": "/srv/pond", "repositories": ["example.com/pond", "example.com/fork"], "otherFolders": [String]()],
            ["path": "/srv/shed", "repositories": ["example.com/shed"], "otherFolders": [String]()],
            ["path": "/srv/steve", "repositories": ["example.com/steve"], "otherFolders": [String]()],
        ]
        XCTAssertEqual(snapshot["readableServerFolders"] as? NSArray, readable as NSArray)
    }

    func testOfAPrivateFoldersRepositoriesOnlyAKittensOwnGoesToTheHub() throws {
        let snapshot = try build(PrivateFolders([home.path + "/kettle"]))
        let kittens = try XCTUnwrap(snapshot["kittens"] as? [[String: Any]])
        XCTAssertEqual(kittens.map { $0["folderRepositoryKey"] as? String }, ["example.com/steve", "example.com/spout", nil], "the hub knows a kitten's threads by it")
        let sent = String(decoding: try JSONSerialization.data(withJSONObject: snapshot, options: .withoutEscapingSlashes), as: UTF8.self)
        XCTAssertTrue(sent.contains("example.com/spout"))
        XCTAssertFalse(sent.contains("example.com/kettle"), "and no other private folder's")
    }

    func testWithAnEmptyListTheHubMayReadEveryProjectItCanTellApart() throws {
        let readable = try XCTUnwrap(try build(PrivateFolders([]))["readableServerFolders"] as? [[String: Any]])
        XCTAssertEqual(
            readable.compactMap { $0["path"] as? String },
            ["/srv/copy", "/srv/garden", "/srv/helpers", "/srv/lid", "/srv/orchard", "/srv/pond", "/srv/shed", "/srv/spout", "/srv/steve", "/srv/steve-2"]
        )
        XCTAssertEqual(readable.first { $0["path"] as? String == "/srv/orchard" }?["otherFolders"] as? [String], ["/srv/more"])
    }

    func testYourPhonesMessagesAreTheSameWithTheAnswersAsWithout() throws {
        let list = PrivateFolders([home.path + "/kettle"])
        let answered = try build(list)
        XCTAssertEqual(try words(in: answered), ["placed", "placed-and-shared", "steves"], "one a model mayn't read still shows on your phone")
        for index in threads.indices {
            threads[index].isPrivateOnServer = nil
            threads[index].project = nil
        }
        let before = try build(list)
        XCTAssertEqual(answered["threads"] as? NSDictionary, before["threads"] as? NSDictionary)
        XCTAssertEqual(answered["waiting"] as? NSDictionary, before["waiting"] as? NSDictionary)
        XCTAssertEqual(answered["privateFolders"] as? NSArray, before["privateFolders"] as? NSArray)
        func withoutAnswers(_ snapshot: [String: Any]) -> NSDictionary {
            ((snapshot["listed"] as? [String: [String: Any]]) ?? [:]).mapValues { $0.filter { $0.key != "mayBeRead" } } as NSDictionary
        }
        XCTAssertEqual(withoutAnswers(answered), withoutAnswers(before))
    }

    func testAListThatCantBeReadIsSentAsNoListAndWithNoAnswers() throws {
        let none = try build(nil), unreadable = try build(.unreadable)
        XCTAssertNil(unreadable["privateFolders"])
        XCTAssertNil(unreadable["readableServerFolders"])
        XCTAssertEqual(try whatItAnswers(in: unreadable), [:])
        XCTAssertEqual(unreadable as NSDictionary, none as NSDictionary)
    }

    func testOnlyAKittensRoutinesGoToTheHubAndOnlyWhatThePhoneShowsOfThem() throws {
        func routine(_ id: String, _ title: String, at folder: String?, thread: String? = nil) -> ScheduledTask {
            ScheduledTask(
                id: id, title: title, projectID: "p", projectPath: folder.map { home.path + "/" + $0 }, enabled: id != "paused", schedule: .fixedTime(timeOfDay: "09:00", weekdays: nil),
                threadID: thread, nextRunAt: noon, lastRunAt: noon, lastRunStatus: .failed, lastRunError: "The list is locked.", blockedByPolicy: "No."
            )
        }
        let schedules = [
            routine("by-title", "Steve: Morning check", at: nil), routine("by-small-title", "steve: evening check", at: nil), routine("by-folder", "Tidy", at: "steve"),
            routine("by-repository", "Tidy the copy", at: "copy-of-steve"), routine("by-thread", "Weekly", at: nil, thread: "steves"), routine("paused", "Spout: Descale", at: "kettle/spout"),
            routine("nobodys", "Count the money", at: "kettle"), routine("yours", "Water", at: "garden", thread: "yours"), routine("not-yet", "Later: Start", at: "later"),
        ]
        let sent = try XCTUnwrap(try build(PrivateFolders([home.path + "/kettle"]), schedules: schedules)["schedules"] as? [[String: Any]])
        XCTAssertEqual(sent.compactMap { $0["id"] as? String }, ["by-title", "by-small-title", "by-folder", "by-repository", "by-thread", "paused"])
        XCTAssertEqual(Set(sent.flatMap(\.keys)), ["id", "title", "enabled", "machine", "projectPath", "repositoryKey", "threadID"])
        XCTAssertEqual(sent.last?["enabled"] as? Bool, false)
    }

    func testTheSelfCheckSaysWhenTheListCantBeReadAndNeverCallsItAFault() throws {
        XCTAssertFalse(HealthCheck.findings(from: HealthFacts()).contains { $0.check == HealthCheck.privateListUnreadable.check })
        let findings = HealthCheck.findings(from: HealthFacts(privateListUnreadable: true))
        let finding = try XCTUnwrap(findings.first { $0.check == HealthCheck.privateListUnreadable.check })
        XCTAssertTrue(finding.advice)
        XCTAssertTrue(HealthCheck.report(findings, pid: 1, version: "1", at: noon).ok)
    }

    func testTheSelfCheckSaysWhenAPrivateFolderIsGoneWithoutNamingIt() throws {
        let kettle = home.appendingPathComponent("kettle")
        let list = try XCTUnwrap(PrivateFolders([kettle.path]))
        XCTAssertTrue(list.areAllThere)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: kettle.path)
        XCTAssertFalse(list.areAllThere, "one it can't open")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: kettle.path)
        try FileManager.default.moveItem(at: kettle, to: home.appendingPathComponent("moved"))
        XCTAssertFalse(list.areAllThere)
        let report = HealthCheck.report(HealthCheck.findings(from: HealthFacts(privateFolderGone: true)), pid: 1, version: "1", at: noon)
        XCTAssertTrue(report.ok)
        let said = String(decoding: try JSONEncoder().encode(report), as: UTF8.self)
        XCTAssertTrue(said.contains("list of private folders is missing"))
        XCTAssertFalse(said.contains("kettle"))
    }
}
