import CryptoKit
import Darwin
import Foundation
@testable import Shades
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class PhoneHubTests: XCTestCase {
    private final class FakePhoneKeychain: PhoneKeychain, @unchecked Sendable {
        var stored: [(account: String, data: Data?)] = []
        var deleted: [String] = []
        var addSucceeds = true

        func items() -> [(account: String, data: Data?)] {
            stored
        }

        func add(account: String, data: Data, label: String) -> Bool {
            guard addSucceeds else { return false }
            stored.insert((account, data), at: 0)
            return true
        }

        func delete(account: String) {
            deleted.append(account)
            stored.removeAll { $0.account == account }
        }
    }

    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("shades-phone-hub-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    func testPhoneHubSettingsRejectsInsecureAddressesAndBuildsBridgeURL() throws {
        let httpsHub = PhoneHubSettings(address: try XCTUnwrap(URL(string: "https://hub.example.ts.net:4798/")))
        XCTAssertTrue(httpsHub.isSecureAddress)
        XCTAssertEqual(httpsHub.publicAddress, "https://hub.example.ts.net:4798")
        XCTAssertEqual(httpsHub.bridgeURL()?.absoluteString, "wss://hub.example.ts.net:4798/bridge")

        let plainRemote = PhoneHubSettings(address: try XCTUnwrap(URL(string: "http://hub.example.ts.net:4798")))
        XCTAssertFalse(plainRemote.isSecureAddress)
        XCTAssertNil(plainRemote.bridgeURL())
        XCTAssertNil(plainRemote.bridgeURL(allowsLoopbackHTTP: true))

        let loopback = PhoneHubSettings(address: try XCTUnwrap(URL(string: "http://127.0.0.1:4798")))
        XCTAssertFalse(loopback.isSecureAddress)
        XCTAssertTrue(loopback.isLoopbackHTTP)
        XCTAssertNil(loopback.bridgeURL())
        XCTAssertEqual(loopback.bridgeURL(allowsLoopbackHTTP: true)?.absoluteString, "ws://127.0.0.1:4798/bridge")

        let withUser = PhoneHubSettings(address: try XCTUnwrap(URL(string: "https://user:pass@hub.example.ts.net:4798")))
        XCTAssertFalse(withUser.isSecureAddress)
        XCTAssertNil(withUser.bridgeURL())
    }

    func testPhoneHubCLISavesOnlyAddressInSettingsAndTokenInKeychain() throws {
        let dir = try tempDir()
        let settingsFile = dir.appendingPathComponent("settings.json")
        let tokenFile = dir.appendingPathComponent("bridge-token")
        let secret = "bridge-secret-token-value-123456"
        try Data("\(secret)\n".utf8).write(to: tokenFile)
        let tokens = MemoryPhoneHubTokens()

        let savedMsg = try DevFlags.keepPhoneHub(
            ["https://hub.example.ts.net:4798", tokenFile.path],
            in: settingsFile,
            tokens: tokens,
            readFile: { try? Data(contentsOf: URL(fileURLWithPath: $0)) },
            readStdin: { nil }
        )
        XCTAssertTrue(savedMsg.contains("Saved your phone hub"))
        XCTAssertEqual(tokens.load(), secret)

        let rawSettings = try String(contentsOf: settingsFile, encoding: .utf8)
        XCTAssertFalse(rawSettings.contains(secret))
        let loaded = Settings.load(from: settingsFile)
        XCTAssertEqual(loaded.phoneHub?.address.absoluteString, "https://hub.example.ts.net:4798")

        var edited = loaded
        edited.phoneHub = nil
        edited.doNotDisturb = true
        try edited.saveKeepingWhatOnlyTheFlagsSet(to: settingsFile)
        XCTAssertEqual(Settings.load(from: settingsFile).phoneHub?.address.absoluteString, "https://hub.example.ts.net:4798")

        let stdinSecret = "stdin-secret-token-value-987654"
        _ = try DevFlags.keepPhoneHub(
            ["https://hub2.example.ts.net:4798"],
            in: settingsFile,
            tokens: tokens,
            readFile: { _ in nil },
            readStdin: { Data("\(stdinSecret)\n".utf8) }
        )
        XCTAssertEqual(tokens.load(), stdinSecret)
        XCTAssertEqual(Settings.load(from: settingsFile).phoneHub?.address.absoluteString, "https://hub2.example.ts.net:4798")

        XCTAssertThrowsError(try DevFlags.keepPhoneHub(
            ["http://hub.example.ts.net:4798", tokenFile.path],
            in: settingsFile,
            tokens: tokens,
            readFile: { try? Data(contentsOf: URL(fileURLWithPath: $0)) },
            readStdin: { nil }
        ))
        XCTAssertThrowsError(try DevFlags.keepPhoneHub(
            ["https://hub.example.ts.net:4798"],
            in: settingsFile,
            tokens: tokens,
            readFile: { _ in nil },
            readStdin: { Data("bad token with spaces".utf8) }
        ))

        let offMsg = try DevFlags.keepPhoneHub(
            ["off"],
            in: settingsFile,
            tokens: tokens,
            readFile: { _ in nil },
            readStdin: { nil }
        )
        XCTAssertTrue(offMsg.contains("Took your phone hub out"))
        XCTAssertNil(Settings.load(from: settingsFile).phoneHub)
        XCTAssertNil(tokens.load())
    }

    func testKeychainPhoneHubTokensNeverDeletesAnotherBuildsUnreadableItem() {
        let keychain = FakePhoneKeychain()
        keychain.stored = [("token.other-build", nil)]
        let store = KeychainPhoneHubTokens(keychain: keychain)

        XCTAssertNil(store.load())
        XCTAssertTrue(store.cantRead)

        XCTAssertTrue(store.save("fresh-token-1"))
        XCTAssertFalse(store.cantRead)
        XCTAssertEqual(store.load(), "fresh-token-1")
        XCTAssertEqual(keychain.deleted, [])
        XCTAssertTrue(keychain.stored.contains { $0.account == "token.other-build" })

        XCTAssertTrue(store.save("fresh-token-2"))
        XCTAssertEqual(store.load(), "fresh-token-2")
        XCTAssertEqual(keychain.deleted.count, 1)
        XCTAssertFalse(keychain.deleted.contains("token.other-build"))

        store.delete()
        XCTAssertTrue(keychain.stored.contains { $0.account == "token.other-build" })
        XCTAssertNil(store.load())
        XCTAssertTrue(store.cantRead)

        XCTAssertEqual(DevFlags.phoneHubService(bundlePath: "/Applications/Shades.app", isTryingAFlow: false), "dev.shades.phone-hub")
        XCTAssertEqual(DevFlags.phoneHubService(bundlePath: "/tmp/Shades.app", isTryingAFlow: false), "dev.shades.phone-hub.trial")
    }

    func testSnapshotFiltersDesktopTalksPrivateFoldersScreenBlocksAndCaptures() throws {
        let dir = try tempDir()
        let privateDir = dir.appendingPathComponent("secret-work", isDirectory: true)
        let publicDir = dir.appendingPathComponent("open-work", isDirectory: true)
        let steveDir = dir.appendingPathComponent("steve", isDirectory: true)
        let mochiDir = dir.appendingPathComponent("mochi", isDirectory: true)
        for folder in [privateDir, publicDir, steveDir, mochiDir] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }

        let noon = Date(timeIntervalSince1970: 1_750_000_000)
        let steve = Kitten(name: "Steve", role: "Helper", covers: "general", folder: steveDir.path, color: 0x7FD6FF, seesScreen: true, usesInbox: true, runsOn: .server)
        let mochi = Kitten(name: "Mochi", role: "Builder", covers: "app", folder: mochiDir.path, color: 0xB9A6FF, seesScreen: false, usesInbox: true, runsOn: .mac, usesFallback: true, takesAttachedFiles: true, seesAppWindow: true)

        let talkThread = AgentThread(id: "talk-1", title: "Desktop ask", projectTitle: "Shades router", status: .completed, model: "m", updatedAt: noon, projectPath: "/tmp/router")
        let catsWorkThread = AgentThread(id: "cats-1", title: "Cats work", projectTitle: "Scratch", status: .completed, model: "m", updatedAt: noon, projectPath: publicDir.path)
        var privateThread = AgentThread(id: "priv-1", title: "Private doc", projectTitle: "Secret", status: .completed, model: "m", updatedAt: noon, projectPath: privateDir.path)
        privateThread.folders = [privateDir.path]
        var publicOwnedThread = AgentThread(id: "steve-1", title: "Steve: Check build", projectTitle: "Steve", status: .completed, model: "m", updatedAt: noon, projectPath: steveDir.path)
        publicOwnedThread.folders = [steveDir.path]
        var macThread = AgentThread(id: "mochi-1", title: "Mochi: Ship fix", projectTitle: "Mochi", status: .completed, model: "m", updatedAt: noon, projectPath: mochiDir.path)
        macThread.folders = [mochiDir.path]

        let transcripts: [String: [Exchange]] = [
            "talk-1": [Exchange(id: "e-talk", asker: .you, askedAt: noon, ask: "SECRET DESKTOP TALK", reply: "desktop answer", repliedAt: noon)],
            "cats-1": [Exchange(id: "e-cats", asker: .you, askedAt: noon, ask: "SECRET CATS WORK", reply: "cats answer", repliedAt: noon)],
            "priv-1": [Exchange(id: "e-priv", asker: .you, askedAt: noon, ask: "TOP SECRET PRIVATE FOLDER TEXT", reply: "PRIVATE REPLY", repliedAt: noon)],
            "steve-1": [Exchange(
                id: "e-steve",
                asker: .you,
                askedAt: noon,
                ask: "Check this\n<screen>\nCONFIDENTIAL SCREEN TEXT\n</screen>\nsee ~/Library/Application Support/shades/captures/shot-123.png",
                reply: "Checked it.",
                repliedAt: noon,
                files: [
                    ExchangeFile(name: "captures/shot-123.png"),
                    ExchangeFile(name: "notes.pdf"),
                ]
            )],
            "mochi-1": [Exchange(id: "e-mochi", asker: .you, askedAt: noon, ask: "Status?", reply: "Ready.", repliedAt: noon)],
        ]

        let macSchedule = ScheduledTask(id: "sched-mac", title: "Mochi: Morning check", projectID: "p-mac", projectPath: mochiDir.path, enabled: true, schedule: .interval(everyMs: 3_600_000), threadID: "mochi-1", machine: .mac)
        let serverSchedule = ScheduledTask(id: "sched-srv", title: "Steve: Hourly check", projectID: "p-srv", projectPath: steveDir.path, enabled: true, schedule: .interval(everyMs: 3_600_000), threadID: "steve-1", machine: .server)

        var book = ChannelBook.build(
            kittens: [steve, mochi],
            threads: [talkThread, catsWorkThread, privateThread, publicOwnedThread, macThread],
            transcripts: transcripts,
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            withShades: ["talk-1"],
            catsWork: ["cats-1"]
        )
        book.schedules = [macSchedule, serverSchedule]

        let config = PhoneHubSnapshot.Config(
            macEnvironmentID: "mac-env-1",
            serverSendsScreen: false,
            privateFolders: PrivateFolders([privateDir.path]),
            quickModel: .quick,
            frontierModel: .frontier,
            fallbackModel: .fallback,
            workMode: .fullAccess,
            channelNotifications: [:],
            notifyFinished: .whenAway,
            doNotDisturb: false,
            followUpBehavior: .steer,
            lockdown: nil,
            usageLine: "Claude usage is at 85%",
            claudeFallbackResetAt: nil,
            you: nil,
            userStoppedRuns: [:],
            repositoryByPath: [FolderPath.standard(steveDir.path): "github.com/example/steve"],
            now: noon,
            timeZone: try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        )

        let snapshot = PhoneHubSnapshot.build(
            book: book,
            kittens: [steve, mochi],
            priorities: Priorities(focus: "Ship mobile hub", backlogs: [mochi.id: Backlog(items: [Backlog.Item(level: .doing, what: "Wave 2")])]),
            config: config
        ).object

        let data = try JSONSerialization.data(withJSONObject: snapshot)
        let serialized = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(serialized.contains("SECRET DESKTOP TALK"))
        XCTAssertFalse(serialized.contains("SECRET CATS WORK"))
        XCTAssertFalse(serialized.contains("TOP SECRET PRIVATE FOLDER TEXT"))
        XCTAssertFalse(serialized.contains("PRIVATE REPLY"))
        XCTAssertFalse(serialized.contains("CONFIDENTIAL SCREEN TEXT"))
        XCTAssertFalse(serialized.contains("shot-123.png"))
        XCTAssertTrue(serialized.contains("notes.pdf"))
        XCTAssertTrue(serialized.contains("Checked it."))

        let encodedKittens = try XCTUnwrap(snapshot["kittens"] as? [[String: Any]])
        let encodedMochi = try XCTUnwrap(encodedKittens.first { $0["name"] as? String == "Mochi" })
        XCTAssertEqual(encodedMochi["seesAppWindow"] as? Bool, true)
        let encodedSteve = try XCTUnwrap(encodedKittens.first { $0["name"] as? String == "Steve" })
        XCTAssertEqual(encodedSteve["seesAppWindow"] as? Bool, false)

        let listed = try XCTUnwrap(snapshot["listed"] as? [String: [String: Any]])
        XCTAssertNil(listed["talk-1"])
        XCTAssertNil(listed["cats-1"])
        XCTAssertNotNil(listed["steve-1"])
        XCTAssertNotNil(listed["mochi-1"])

        let threads = try XCTUnwrap(snapshot["threads"] as? [String: [String: Any]])
        let privMessages = (threads["priv-1"]?["messages"] as? [[String: Any]]) ?? []
        XCTAssertTrue(privMessages.isEmpty)

        let schedules = try XCTUnwrap(snapshot["schedules"] as? [[String: Any]])
        XCTAssertEqual(schedules.count, 1)
        XCTAssertEqual(schedules.first?["id"] as? String, "sched-mac")
        XCTAssertEqual(schedules.first?["machine"] as? String, "mac")

        XCTAssertEqual(snapshot["macEnvironmentId"] as? String, "mac-env-1")
        XCTAssertEqual(snapshot["timeZone"] as? String, "Asia/Tokyo")
        XCTAssertEqual(snapshot["serverSendsScreen"] as? Bool, false)
        XCTAssertEqual(snapshot["usageLine"] as? String, "Claude usage is at 85%")
        XCTAssertEqual(PhoneHubClient.maxFrameBytes, 80 * 1024 * 1024)
    }

    func testSnapshotWaitingFailsClosedAndExcludesRepliedDecisions() throws {
        let dir = try tempDir()
        let privateDir = dir.appendingPathComponent("secret-work", isDirectory: true)
        let steveDir = dir.appendingPathComponent("steve", isDirectory: true)
        try FileManager.default.createDirectory(at: privateDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: steveDir, withIntermediateDirectories: true)

        let noon = Date(timeIntervalSince1970: 1_750_000_000)
        let steve = Kitten(name: "Steve", role: "Helper", covers: "general", folder: steveDir.path, color: 0x7FD6FF, seesScreen: true, usesInbox: true, runsOn: .server)
        var publicThread = AgentThread(id: "steve-1", title: "Steve: Check", projectTitle: "Steve", status: .completed, model: "m", updatedAt: noon, projectPath: steveDir.path)
        publicThread.folders = [steveDir.path]
        let reviewThread = AgentThread(id: "review-1", title: "Shades review: Check", projectTitle: "Shades router", status: .running, model: "m", updatedAt: noon, projectPath: "/tmp/router")

        var repliedDecision = InboxEntry(id: "rep-replied", kind: .decision, text: "Already answered?", threadID: "steve-1", threadTitle: "Check", at: noon)
        repliedDecision.repliedAt = noon
        let activeDecision = InboxEntry(id: "rep-active", kind: .decision, text: "Still waiting?", threadID: "steve-1", threadTitle: "Check", at: noon)
        let answeredReport = InboxEntry(id: "rep-answered", kind: .shipped, text: "The photos won't restart.", threadID: "steve-1", threadTitle: "Check", at: noon, answer: "The photos restart on Monday.")
        let unlistedReport = InboxEntry(id: "rep-unlisted", kind: .decision, text: "SECRET UNLISTED REPORT", threadID: "pruned-private-thread", threadTitle: "Secret", at: noon)
        let reviewApproval = ApprovalRequest(id: "ap-review", threadID: "review-1", threadTitle: "Shades review: Check", kind: .command, summary: "SECRET ROUTER CMD", createdAt: noon)
        let publicApproval = ApprovalRequest(id: "ap-public", threadID: "steve-1", threadTitle: "Check", kind: .command, summary: "Run tests", createdAt: noon)

        let book = ChannelBook.build(
            kittens: [steve],
            threads: [publicThread, reviewThread],
            transcripts: [:],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            waiting: Waiting(
                approvals: [reviewApproval, publicApproval],
                reports: [repliedDecision, activeDecision, answeredReport, unlistedReport]
            )
        )
        let config = PhoneHubSnapshot.Config(
            macEnvironmentID: "mac-1",
            serverSendsScreen: false,
            privateFolders: PrivateFolders([privateDir.path]),
            quickModel: .quick,
            frontierModel: .frontier,
            fallbackModel: .fallback,
            workMode: .fullAccess,
            channelNotifications: [:],
            notifyFinished: .off,
            doNotDisturb: false,
            followUpBehavior: .steer,
            lockdown: nil,
            usageLine: nil,
            claudeFallbackResetAt: nil,
            you: nil,
            userStoppedRuns: [:],
            repositoryByPath: [:],
            now: noon
        )
        let snapshot = PhoneHubSnapshot.build(book: book, kittens: [steve], priorities: Priorities(), config: config).object
        let waiting = try XCTUnwrap(snapshot["waiting"] as? [String: Any])
        let reports = try XCTUnwrap(waiting["reports"] as? [[String: Any]])
        let approvals = try XCTUnwrap(waiting["approvals"] as? [[String: Any]])

        XCTAssertEqual(reports.compactMap { $0["id"] as? String }, ["rep-active", "rep-answered"])
        XCTAssertEqual(reports.last?["text"] as? String, "Earlier: The photos won't restart.")
        XCTAssertEqual(reports.last?["answer"] as? String, "The photos restart on Monday.")
        XCTAssertEqual(approvals.compactMap { $0["id"] as? String }, ["ap-public"])
    }

    func testChannelFeedSnapshotReflectsLatestThreadsWhenClosedAfterWarm() async {
        let noon = Date(timeIntervalSince1970: 1_750_000_000)
        let steve = Kitten(name: "Steve", role: "Helper", covers: "help", folder: "/k/steve", runsOn: .server)
        let initial = AgentThread(id: "t-1", title: "Steve: Running", projectTitle: "Steve", status: .running, model: "m", updatedAt: noon, projectPath: steve.folder)
        let backend = FakeBackend()
        backend.listed = [initial]
        let feed = ChannelFeed(backend: backend, kittens: { [steve] }, now: { noon })
        feed.warm(threads: [initial])
        let warmed = await until(seconds: 5) { feed.passes > 0 }
        XCTAssertTrue(warmed)

        let finished = AgentThread(id: "t-1", title: "Steve: Running", projectTitle: "Steve", status: .completed, model: "m", updatedAt: noon.addingTimeInterval(30), projectPath: steve.folder)
        let brandNew = AgentThread(id: "t-2", title: "Steve: New", projectTitle: "Steve", status: .completed, model: "m", updatedAt: noon.addingTimeInterval(40), projectPath: steve.folder)
        let snap = feed.snapshot(threads: [finished, brandNew])
        XCTAssertEqual(snap.listed["t-1"]?.status, AgentStatus.completed)
        XCTAssertNotNil(snap.listed["t-2"])
    }

    func testReconcileDefersUnknownReadsIgnoresUnsyncedApprovalsAndPreservesUnrelatedIdeas() {
        let noon = Date(timeIntervalSince1970: 1_750_000_000)
        let log = Log()
        let stage = FakeStage(log: log)
        let steve = Kitten(name: "Steve", role: "Helper", covers: "help", folder: "/k/steve", runsOn: .server)
        var inbox = Inbox(since: noon.addingTimeInterval(-3600))
        _ = inbox.fileIdea(IdeaEntry(id: "idea-existing", idea: IdeaRequest(idea: "Keep me", why: "Useful", size: "small"), threadID: "t-1", threadTitle: "Check", kittenID: steve.id, at: noon), at: noon)

        let controller = AppController(
            dependencies: AppDependencies(
                backend: FakeBackend(),
                context: FakeContext(log: log),
                voice: FakeVoice(),
                inserter: FakeInserter(),
                keys: FakeKeys(),
                settings: Settings(),
                saveSettings: { _ in },
                kittens: { [steve] },
                inbox: inbox,
                phoneKeys: MemoryPhoneKeys(),
                phoneHubTokens: MemoryPhoneHubTokens(token: "tok")
            ),
            stage: stage,
            now: { noon }
        )

        let applied = controller.applyPhoneHubReconcile([
            ["id": "act-seen-future", "kind": "seen", "threadId": "srv-new", "at": noon.addingTimeInterval(60).timeIntervalSince1970 * 1000],
            ["id": "ap-future", "kind": "ignoreApproval", "threadId": "srv-new"],
            ["id": "server:t-1:r1:0", "kind": "ideaAction", "value": "no", "threadId": "t-1"],
        ])
        XCTAssertEqual(applied, ["act-seen-future", "ap-future", "server:t-1:r1:0"])
        XCTAssertTrue(controller.inbox.ideas.contains { $0.id == "idea-existing" }, "unknown server idea ID must not wipe unrelated ideas on the same thread")
        XCTAssertFalse(controller.inbox.isIdeaSuppressed("Keep me", by: steve.id, at: noon))

        var syncedThread = AgentThread(
            id: "srv-new",
            title: "Steve: Created while asleep",
            projectTitle: "Steve",
            status: .completed,
            model: "m",
            updatedAt: noon.addingTimeInterval(30),
            projectPath: steve.folder,
            lastRunID: "run-sleep",
            lastRunEndedAt: noon.addingTimeInterval(30)
        )
        syncedThread.pendingApprovals = [
            ApprovalRequest(id: "ap-future", threadID: "srv-new", threadTitle: "Created while asleep", kind: .command, summary: "ls", createdAt: noon),
        ]
        controller.threadsChanged([syncedThread])
        XCTAssertFalse(controller.inbox.isUnread(syncedThread), "deferred seen reconcile marks newly synced server thread read")
        XCTAssertTrue(controller.approvals.pending.isEmpty, "pre-ignored server approval must not resurface once T3 syncs")

        let newerRun = AgentThread(
            id: "srv-new",
            title: "Steve: Created while asleep",
            projectTitle: "Steve",
            status: .completed,
            model: "m",
            updatedAt: noon.addingTimeInterval(120),
            projectPath: steve.folder,
            lastRunID: "run-after-read",
            lastRunEndedAt: noon.addingTimeInterval(120)
        )
        controller.threadsChanged([newerRun])
        XCTAssertTrue(controller.inbox.isUnread(newerRun), "a run finishing after the phone read timestamp stays unread")
    }

    func testTheHubHearsWhatYouAnsweredOnYourMacAndOnlyForServerThreadsItMayKnowOf() throws {
        let noon = Date(timeIntervalSince1970: 1_750_000_000)
        let steve = Kitten(name: "Steve", role: "Helper", covers: "help", folder: "/k/steve", runsOn: .server)
        func thread(_ id: String, _ machine: Machine, at folder: String = "/k/steve") -> AgentThread {
            var thread = AgentThread(id: id, title: "Steve: Check", projectTitle: "Steve", status: .completed, model: "m", updatedAt: noon, projectPath: folder)
            thread.folders = [folder]
            thread.machine = machine
            return thread
        }
        let ask = InboxEntry(id: "change-1", kind: .decision, text: "row", threadID: "srv", threadTitle: "Check", at: noon, ask: AskRequest(ask: "Merge it", readFromWords: false), askedIn: "run-1")
        let idea = IdeaEntry(id: "idea-1", idea: IdeaRequest(idea: "Sort by date", why: "Faster", size: "small"), threadID: "srv", threadTitle: "Check", at: noon, askedIn: "run-1")
        var waiting = Waiting(reports: [ask], ideas: [idea])
        waiting.settled = ["on-server": "srv", "on-mac": "mac", "in-private": "secret", "unlisted": "gone"]
        let book = ChannelBook.build(
            kittens: [steve], threads: [thread("srv", .server), thread("mac", .mac), thread("secret", .server, at: "/secret")],
            transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false, waiting: waiting
        )
        let config = PhoneHubSnapshot.Config(
            macEnvironmentID: "mac-1", serverSendsScreen: false, privateFolders: PrivateFolders(["/secret"]), quickModel: .quick, frontierModel: .frontier,
            fallbackModel: .fallback, workMode: .fullAccess, channelNotifications: [:], notifyFinished: .off, doNotDisturb: false, followUpBehavior: .steer,
            lockdown: nil, usageLine: nil, claudeFallbackResetAt: nil, you: nil, userStoppedRuns: [:], repositoryByPath: [:], now: noon
        )
        let sent = try XCTUnwrap(PhoneHubSnapshot.build(book: book, kittens: [steve], priorities: Priorities(), config: config).rest["waiting"] as? [String: Any])
        XCTAssertEqual(sent["settled"] as? [String], ["on-server"])
        XCTAssertEqual((sent["reports"] as? [[String: Any]])?.map { $0["request"] as? String }, [ask.request])
        XCTAssertEqual((sent["ideas"] as? [[String: Any]])?.map { $0["request"] as? String }, [idea.request])
    }

    private func hearing(_ inbox: Inbox, at noon: Date) -> AppController {
        AppController(
            dependencies: AppDependencies(
                backend: FakeBackend(), context: FakeContext(log: Log()), voice: FakeVoice(), inserter: FakeInserter(), keys: FakeKeys(),
                settings: Settings(), saveSettings: { _ in }, inbox: inbox
            ),
            stage: FakeStage(log: Log()),
            now: { noon }
        )
    }

    func testARequestTheHubReadItselfAndYouDismissedOnYourPhoneIsNeverFiledByYourMacUnlessTheHubIsTooOldToNameIt() throws {
        let noon = Date(timeIntervalSince1970: 1_750_000_000)
        func card(change: ChangeRequest? = nil, ask: AskRequest? = nil, choice: ChoiceRequest? = nil) -> InboxEntry {
            InboxEntry(id: "on-the-mac", kind: .decision, text: "row", threadID: "srv", threadTitle: "Check", at: noon, change: change, ask: ask, choice: choice, askedIn: "run-1")
        }
        let options = [ChoiceRequest.Option(label: "Tonight", does: "Ship it tonight."), ChoiceRequest.Option(label: "Monday", does: "Wait for Monday.")]
        let cards = [
            "ignoreAsk": card(ask: AskRequest(ask: "Merge it", readFromWords: false)),
            "ignoreChoose": card(choice: ChoiceRequest(choose: "When?", options: options, why: "Both work.")),
            "dismissChange": card(change: ChangeRequest(file: "~/k/.claude/settings.json", replace: "x", with: "y", why: nil)),
        ]
        for (kind, card) in cards {
            for hubNamesRequests in [true, false] {
                let controller = hearing(Inbox(since: .distantPast), at: noon)
                var action: [String: Any] = ["id": "server:srv:run-1:1", "kind": kind, "value": "ignore"]
                if hubNamesRequests { action.merge(["request": try XCTUnwrap(card.request), "threadId": "srv"]) { $1 } }
                XCTAssertEqual(controller.applyPhoneHubReconcile([action]), ["server:srv:run-1:1"])
                controller.inbox.ask(card, startedBy: .you, held: false)
                XCTAssertEqual(controller.inbox.entries.map(\.id), hubNamesRequests ? [] : ["on-the-mac"], kind)
            }
        }

        let idea = IdeaEntry(id: "idea-1", idea: IdeaRequest(idea: "Sort by date", why: "Faster", size: "small"), threadID: "srv", threadTitle: "Check", kittenID: "/k/steve", at: noon, askedIn: "run-1")
        for hubNamesRequests in [true, false] {
            let controller = hearing(Inbox(since: .distantPast), at: noon)
            var action: [String: Any] = ["id": "server:srv:run-1:1", "kind": "ideaAction", "value": "no", "threadId": "srv"]
            if hubNamesRequests { action["request"] = idea.request }
            _ = controller.applyPhoneHubReconcile([action])
            XCTAssertEqual(controller.inbox.fileIdea(idea, at: noon), !hubNamesRequests)
            XCTAssertEqual(controller.inbox.isIdeaSuppressed("Sort by date", by: "/k/steve", at: noon.addingTimeInterval(29 * 86_400)), hubNamesRequests, "a No holds for 30 days")
        }
    }

    func testAHubIgnoreWithMismatchedShownOrDifferentWordsLeavesChangedCardsOnYourMac() throws {
        let noon = Date(timeIntervalSince1970: 1_750_000_000)
        let oldAsk = InboxEntry(id: "ask-1", kind: .decision, text: "row", threadID: "srv", threadTitle: "Check", at: noon, ask: AskRequest(ask: "Merge it", why: "Old reason.", readFromWords: false), askedIn: "run-1")
        let newAsk = InboxEntry(id: "ask-1", kind: .decision, text: "row", threadID: "srv", threadTitle: "Check", at: noon, ask: AskRequest(ask: "Merge it", why: "New reason.", readFromWords: false), askedIn: "run-1")
        let oldIdea = IdeaEntry(id: "idea-1", idea: IdeaRequest(idea: "Sort by date", why: "Faster", size: "small"), threadID: "srv", threadTitle: "Check", kittenID: "/k/steve", at: noon, askedIn: "run-1")
        let newIdea = IdeaEntry(id: "idea-1", idea: IdeaRequest(idea: "Sort by date", why: "Faster", size: "large"), threadID: "srv", threadTitle: "Check", kittenID: "/k/steve", at: noon, askedIn: "run-1")

        var inbox = Inbox(since: .distantPast)
        inbox.ask(newAsk, startedBy: .you, held: false)
        inbox.fileIdea(newIdea, at: noon)
        let controller = hearing(inbox, at: noon)

        let mismatchedAsk: [String: Any] = [
            "id": newAsk.id, "kind": "ignoreAsk", "value": "ignore",
            "request": try XCTUnwrap(oldAsk.request), "threadId": "srv",
            "shown": oldAsk.shown.proof, "words": try XCTUnwrap(oldAsk.wordsMark),
        ]
        let mismatchedIdea: [String: Any] = [
            "id": newIdea.id, "kind": "ideaAction", "value": "ignore",
            "request": oldIdea.request, "threadId": "srv",
            "shown": oldIdea.shown.proof, "words": oldIdea.wordsMark,
        ]
        _ = controller.applyPhoneHubReconcile([mismatchedAsk, mismatchedIdea])
        XCTAssertEqual(controller.inbox.entries.map(\.id), ["ask-1"])
        XCTAssertEqual(controller.inbox.ideas.map(\.id), ["idea-1"])
        XCTAssertFalse(controller.inbox.isSettled(oldAsk.request))
        XCTAssertFalse(controller.inbox.isSettled(oldIdea.request))

        let fresh = hearing(Inbox(since: .distantPast), at: noon)
        let hubIgnore: [String: Any] = [
            "id": "server:srv:run-1:1", "kind": "ignoreAsk", "value": "ignore",
            "request": try XCTUnwrap(oldAsk.request), "threadId": "srv",
            "shown": "hub-proof", "words": try XCTUnwrap(oldAsk.wordsMark),
        ]
        _ = fresh.applyPhoneHubReconcile([hubIgnore])
        XCTAssertTrue(fresh.waiting.settled.isEmpty)
        fresh.inbox.ask(oldAsk, startedBy: .you, held: false)
        XCTAssertEqual(fresh.inbox.entries.map(\.id), [])
        fresh.inbox.ask(newAsk, startedBy: .you, held: false)
        XCTAssertEqual(fresh.inbox.entries.map(\.id), ["ask-1"])

        let unseenApproval: [String: Any] = [
            "id": "ap-unseen", "kind": "ignoreApproval", "value": "ignore",
            "threadId": "srv", "shown": "hub-proof",
        ]
        _ = fresh.applyPhoneHubReconcile([unseenApproval])
        var approvalThread = AgentThread(id: "srv", title: "Check", projectTitle: "Steve", status: .waitingForApproval, model: "m", updatedAt: noon)
        approvalThread.pendingApprovals = [
            ApprovalRequest(id: "ap-unseen", threadID: "srv", threadTitle: "Check", kind: .command, summary: "npm test", createdAt: noon),
        ]
        fresh.threadsChanged([approvalThread])
        XCTAssertEqual(fresh.approvals.pending.map(\.id), ["ap-unseen"])
    }

    func testAHubReconcileSettlesReaskedIgnoreAndRecordsMatchingWaitingExit() throws {
        let noon = Date(timeIntervalSince1970: 1_750_000_000)
        let firstAsk = InboxEntry(id: "ask-1", kind: .decision, text: "row", threadID: "srv", threadTitle: "Check", at: noon, ask: AskRequest(ask: "Merge it", why: "Tests pass.", readFromWords: false), askedIn: "run-1")
        let reaskedAsk = InboxEntry(id: "ask-2", kind: .decision, text: "row", threadID: "srv", threadTitle: "Check", at: noon, ask: AskRequest(ask: "Merge it", why: "Tests pass.", readFromWords: false), askedIn: "run-2")
        let firstIdea = IdeaEntry(id: "idea-1", idea: IdeaRequest(idea: "Sort by date", why: "Faster", size: "small"), threadID: "srv", threadTitle: "Check", kittenID: "/k/steve", at: noon, askedIn: "run-1")
        let reaskedIdea = IdeaEntry(id: "idea-2", idea: IdeaRequest(idea: "Sort by date", why: "Faster", size: "small"), threadID: "srv", threadTitle: "Check", kittenID: "/k/steve", at: noon, askedIn: "run-2")

        var inbox = Inbox(since: .distantPast)
        inbox.ask(firstAsk, startedBy: .you, held: false)
        inbox.fileIdea(firstIdea, at: noon)
        let controller = hearing(inbox, at: noon)

        let reaskIgnore: [String: Any] = [
            "id": firstAsk.id, "kind": "ignoreAsk", "value": "ignore",
            "request": try XCTUnwrap(reaskedAsk.request), "threadId": "srv",
            "shown": reaskedAsk.shown.proof, "words": try XCTUnwrap(reaskedAsk.wordsMark),
        ]
        let reaskIdeaIgnore: [String: Any] = [
            "id": firstIdea.id, "kind": "ideaAction", "value": "ignore",
            "request": reaskedIdea.request, "threadId": "srv",
            "shown": reaskedIdea.shown.proof, "words": reaskedIdea.wordsMark,
        ]
        _ = controller.applyPhoneHubReconcile([reaskIgnore, reaskIdeaIgnore])
        XCTAssertEqual(controller.inbox.entries.map(\.id), ["ask-1"])
        XCTAssertEqual(controller.inbox.ideas.map(\.id), ["idea-1"])
        controller.inbox.ask(reaskedAsk, startedBy: .you, held: false)
        XCTAssertEqual(controller.inbox.entries.map(\.id), [], "re-asked run ignored on hub supersedes the old card and must not re-file on wake")
        XCTAssertFalse(controller.inbox.fileIdea(reaskedIdea, at: noon))

        let options = [ChoiceRequest.Option(label: "Tonight", does: "Ship it."), ChoiceRequest.Option(label: "Monday", does: "Wait.")]
        let allowedCard = InboxEntry(id: "allow-1", kind: .decision, text: "row", threadID: "srv", threadTitle: "Check", at: noon, ask: AskRequest(ask: "Ship A", readFromWords: false), askedIn: "run-3")
        let deniedCard = InboxEntry(id: "deny-1", kind: .decision, text: "row", threadID: "srv", threadTitle: "Check", at: noon, ask: AskRequest(ask: "Ship B", readFromWords: false), askedIn: "run-4")
        let chosenCard = InboxEntry(id: "choose-1", kind: .decision, text: "row", threadID: "srv", threadTitle: "Check", at: noon, choice: ChoiceRequest(choose: "When?", options: options, why: "Pick."), askedIn: "run-5")
        var exitsInbox = Inbox(since: .distantPast)
        for card in [allowedCard, deniedCard, chosenCard] {
            exitsInbox.ask(card, startedBy: .you, held: false)
        }
        let exitsController = hearing(exitsInbox, at: noon)
        _ = exitsController.applyPhoneHubReconcile([
            ["id": allowedCard.id, "kind": "ignoreAsk", "value": "accept", "request": try XCTUnwrap(allowedCard.request), "threadId": "srv", "shown": allowedCard.shown.proof],
            ["id": deniedCard.id, "kind": "ignoreAsk", "value": "decline", "request": try XCTUnwrap(deniedCard.request), "threadId": "srv", "shown": deniedCard.shown.proof],
            ["id": chosenCard.id, "kind": "ignoreChoose", "value": "0", "request": try XCTUnwrap(chosenCard.request), "threadId": "srv", "shown": chosenCard.shown.proof],
        ])
        let exits = Dictionary(uniqueKeysWithValues: exitsController.inbox.record.visits.map { ($0.row, $0.exit) })
        XCTAssertEqual(exits[allowedCard.id], .allowed)
        XCTAssertEqual(exits[deniedCard.id], .denied)
        XCTAssertEqual(exits[chosenCard.id], .chosen)
    }

    func testPhoneHubHealthIsAlwaysAdviceAndNeverBreaksOverallHealth() {
        let disconnected = HealthCheck.findings(from: HealthFacts(phoneHub: .disconnected("offline")))
        let finding = disconnected.first { $0.check == HealthCheck.phoneHub }
        XCTAssertNotNil(finding)
        XCTAssertEqual(finding?.ok, false)
        XCTAssertEqual(finding?.advice, true)
        XCTAssertTrue(HealthCheck.report(disconnected, pid: 1, version: "v", at: Date()).ok)

        let connected = HealthCheck.findings(from: HealthFacts(phoneHub: .connected("https://hub.example.ts.net:4798")))
        let okFinding = connected.first { $0.check == HealthCheck.phoneHub }
        XCTAssertEqual(okFinding?.ok, true)
        XCTAssertEqual(okFinding?.advice, true)
        XCTAssertEqual(okFinding?.note, "Connected to your phone hub at https://hub.example.ts.net:4798.")

        let none = HealthCheck.findings(from: HealthFacts(phoneHub: nil))
        XCTAssertNil(none.first { $0.check == HealthCheck.phoneHub })
    }

    func testPairingCardUsesHubAddressAndReconcileMergesStandbyActions() async throws {
        let noon = Date(timeIntervalSince1970: 1_750_000_000)
        let log = Log()
        let stage = FakeStage(log: log)
        let steve = Kitten(name: "Steve", role: "Helper", covers: "help", folder: "/k/steve", runsOn: .server)
        let thread = AgentThread(id: "t-1", title: "Steve: Check", projectTitle: "Steve", status: .completed, model: "m", updatedAt: noon, projectPath: steve.folder, lastRunID: "run-1")
        var settings = Settings()
        settings.phone = true
        settings.phoneHub = PhoneHubSettings(address: try XCTUnwrap(URL(string: "https://hub.example.ts.net:4798")))

        var inbox = Inbox(since: noon.addingTimeInterval(-3600))
        inbox.file(SortedReport(decision: "Approve?"), from: thread, startedBy: .you, at: noon, id: { "rep-1" })
        _ = inbox.fileIdea(IdeaEntry(id: "idea-1", idea: IdeaRequest(idea: "Add shortcut", why: "Faster", size: "small"), threadID: "t-1", threadTitle: "Check", kittenID: steve.id, at: noon), at: noon)

        let controller = AppController(
            dependencies: AppDependencies(
                backend: FakeBackend(),
                context: FakeContext(log: log),
                voice: FakeVoice(),
                inserter: FakeInserter(),
                keys: FakeKeys(),
                settings: settings,
                saveSettings: { _ in },
                kittens: { [steve] },
                inbox: inbox,
                phoneKeys: MemoryPhoneKeys(),
                phoneHubTokens: MemoryPhoneHubTokens(token: "tok")
            ),
            stage: stage,
            now: { noon }
        )
        controller.latestThreads = [thread]
        controller.phone = PhoneLink(
            keys: MemoryPhoneKeys(),
            grace: 20,
            hold: { nil },
            release: {},
            act: { _ in },
            sendPush: { _ in 201 },
            now: { noon }
        )
        controller.pairPhone()
        await until { (stage.pairings.last ?? nil) != nil }
        XCTAssertEqual((stage.pairings.last ?? nil)?.address, "https://hub.example.ts.net:4798")

        XCTAssertEqual(controller.inbox.entries.map(\.id), ["rep-1"])
        XCTAssertEqual(controller.inbox.ideas.map(\.id), ["idea-1"])

        let applied = controller.applyPhoneHubReconcile([
            ["id": "act-seen", "kind": "seen", "threadId": "t-1"],
            ["id": "rep-1", "kind": "doneReport"],
            ["id": "idea-1", "kind": "ideaAction", "value": "no", "threadId": "t-1"],
            [
                "id": "act-route",
                "kind": "shadesRoute",
                "route": [
                    "id": "route-srv-1",
                    "asked": "Status?",
                    "at": noon.timeIntervalSince1970 * 1000,
                    "updatedAt": noon.timeIntervalSince1970 * 1000,
                    "kind": "answered",
                    "answer": "All clear.",
                ],
            ],
        ])
        XCTAssertEqual(applied, ["act-seen", "rep-1", "idea-1", "act-route"])
        XCTAssertFalse(controller.inbox.isUnread(thread))
        XCTAssertFalse(controller.inbox.entries.contains { $0.id == "rep-1" })
        XCTAssertFalse(controller.inbox.ideas.contains { $0.id == "idea-1" })
        XCTAssertTrue(controller.inbox.isIdeaSuppressed("Add shortcut", by: steve.id, at: noon))
        XCTAssertTrue(controller.inbox.shadesRoutes.contains { $0.id == "route-srv-1" && $0.answer == "All clear." })
    }

    private func controllerWithNewsWhileAsleep(at noon: Date, stage: FakeStage, withdrew: @escaping ([String]) -> Void = { _ in }) -> AppController {
        let steve = Kitten(name: "Steve", role: "Helper", covers: "help", folder: "/k/steve", usesInbox: true)
        func thread(_ id: String, at date: Date) -> AgentThread {
            AgentThread(id: id, title: "Steve: Work \(id)", projectTitle: "Steve", status: .completed, model: "m", updatedAt: date, projectPath: steve.folder, lastRunID: "run-\(id)", lastRunEndedAt: date)
        }
        var inbox = Inbox(since: noon.addingTimeInterval(-3600))
        let threads = [("before", -600.0), ("after", 600.0), ("asks", 600.0)].map { thread($0.0, at: noon.addingTimeInterval($0.1)) }
        inbox.file(SortedReport(shipped: "The header is in."), from: threads[0], startedBy: .you, at: noon.addingTimeInterval(-600), id: { "row-before" })
        inbox.file(SortedReport(shipped: "The footer is in."), from: threads[1], startedBy: .you, at: noon.addingTimeInterval(600), id: { "row-after" })
        inbox.file(SortedReport(decision: "Merge it?"), from: threads[2], startedBy: .you, at: noon.addingTimeInterval(600), id: { "row-asks" })
        let controller = AppController(
            dependencies: AppDependencies(
                backend: FakeBackend(),
                context: FakeContext(log: Log()),
                voice: FakeVoice(),
                inserter: FakeInserter(),
                keys: FakeKeys(),
                settings: Settings(),
                saveSettings: { _ in },
                kittens: { [steve] },
                inbox: inbox,
                withdrawNotifications: withdrew,
                phoneKeys: MemoryPhoneKeys(),
                phoneHubTokens: MemoryPhoneHubTokens()
            ),
            stage: stage,
            now: { noon.addingTimeInterval(600) }
        )
        controller.threadsChanged(threads)
        return controller
    }

    func testClearingOnYourPhoneWhileTheMacSleptLeavesWhatCameInAfterYouPressedIt() {
        let noon = Date(timeIntervalSince1970: 1_750_000_000)
        let controller = controllerWithNewsWhileAsleep(at: noon, stage: FakeStage(log: Log()))
        XCTAssertEqual(controller.inbox.entries.map(\.id), ["row-before", "row-after", "row-asks"])
        _ = controller.applyPhoneHubReconcile([["id": "act-clear", "kind": "clearInbox", "inboxKind": "shipped", "at": noon.timeIntervalSince1970 * 1000]])
        XCTAssertEqual(controller.inbox.entries.map(\.id), ["row-after", "row-asks"], "you hadn't seen that one")

        controller.inboxAction(.clear(.shipped))
        XCTAssertEqual(controller.inbox.entries.map(\.id), ["row-asks"], "Clear on the Mac still takes them all")
    }

    func testClearingOnYourPhoneTakesTheRowsItShowedWhateverTheClocksSay() {
        let noon = Date(timeIntervalSince1970: 1_750_000_000)
        for hours in [-1.0, 1] {
            let controller = controllerWithNewsWhileAsleep(at: noon, stage: FakeStage(log: Log()))
            let shown = ["row-before", "row-asks"].map { ["id": $0, "shown": controller.card($0).proof] }
            let rows = shown + [["id": "row-after", "shown": "what it said before"], ["id": "row-gone"]]
            let pressed = noon.addingTimeInterval(hours * 3600).timeIntervalSince1970 * 1000
            _ = controller.applyPhoneHubReconcile([["id": "act-clear", "kind": "clearInbox", "inboxKind": "shipped", "rows": rows, "at": pressed]])
            XCTAssertEqual(controller.inbox.entries.map(\.id), ["row-after", "row-asks"], "one says something newer, and one was never news")
        }
    }

    func testWhatYouHandledOnYourPhoneTakesARowOnlyIfItSaysWhatItSaidThen() throws {
        let noon = Date(timeIntervalSince1970: 1_750_000_000)
        let millis = { (seconds: Double) in noon.addingTimeInterval(seconds).timeIntervalSince1970 * 1000 }
        for (isTheSame, says) in [(true, "the words it showed"), (false, "other words")] {
            let controller = controllerWithNewsWhileAsleep(at: noon, stage: FakeStage(log: Log()))
            let shown = isTheSame ? controller.card("row-asks").proof : "another"
            let action: [String: Any] = ["id": "row-asks", "key": "press-1", "kind": "doneReport", "shown": shown, "at": millis(601)]
            XCTAssertEqual(controller.applyPhoneHubReconcile([action]), ["press-1"], "it's done with either way")
            XCTAssertEqual(controller.inbox.entries.contains { $0.id == "row-asks" }, !isTheSame, says)
        }
        for (pressed, goes) in [(601.0, true), (300.0, false)] {
            let controller = controllerWithNewsWhileAsleep(at: noon, stage: FakeStage(log: Log()))
            _ = controller.applyPhoneHubReconcile([["id": "row-asks", "kind": "doneReport", "at": millis(pressed)]])
            XCTAssertEqual(controller.inbox.entries.contains { $0.id == "row-asks" }, !goes, "a hub that doesn't say what it showed goes by when you pressed")
        }
    }

    func testWhatYouHandledOnYourPhoneWhileTheMacSleptTakesTheBadgeAndItsNotificationAway() {
        let noon = Date(timeIntervalSince1970: 1_750_000_000)
        let stage = FakeStage(log: Log())
        var withdrawn: [String] = []
        let controller = controllerWithNewsWhileAsleep(at: noon, stage: stage) { withdrawn += $0 }
        XCTAssertEqual(stage.needsYouBadge, 1)
        XCTAssertEqual(withdrawn, [])
        _ = controller.applyPhoneHubReconcile([["id": "row-asks", "kind": "doneReport", "at": noon.addingTimeInterval(601).timeIntervalSince1970 * 1000]])
        XCTAssertEqual(stage.needsYouBadge, 0)
        XCTAssertEqual(withdrawn, ["row-asks"])
    }

    func testEndToEndBridgeWithRealNodeHubDaemon() async throws {
        let nodePaths = ["/usr/local/bin/node", "/opt/homebrew/bin/node", "/usr/bin/node"]
        guard let nodeBin = nodePaths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw XCTSkip("Node.js binary not available")
        }

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let hubScript = repoRoot.appendingPathComponent("hub/bin/shades-hub.mjs")
        XCTAssertTrue(FileManager.default.fileExists(atPath: hubScript.path))

        let stateDir = try tempDir()
        let tokenFile = stateDir.appendingPathComponent("bridge-token")
        let bridgeToken = "e2e-bridge-token-\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
        try Data("\(bridgeToken)\n".utf8).write(to: tokenFile)

        let probe = Process()
        probe.executableURL = URL(fileURLWithPath: nodeBin)
        let port = try findFreeLoopbackPort()
        probe.arguments = [
            hubScript.path,
            "--host", "127.0.0.1",
            "--port", "\(port)",
            "--state-dir", stateDir.path,
            "--bridge-token-file", tokenFile.path,
            "--t3-origin", "http://127.0.0.1:1",
            "--kittens-dir", stateDir.appendingPathComponent("empty-kittens").path,
        ]
        probe.standardOutput = FileHandle.nullDevice
        probe.standardError = FileHandle.nullDevice
        try probe.run()
        addTeardownBlock {
            if probe.isRunning {
                probe.terminate()
                probe.waitUntilExit()
            }
        }

        let baseURL = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)"))
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }

        let hubReady = await until(seconds: 10) {
            guard let (data, response) = try? await session.data(from: baseURL.appendingPathComponent("healthz")),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { return false }
            return obj["ok"] as? Bool == true
        }
        XCTAssertTrue(hubReady, "hub daemon did not become ready on /healthz")

        let noon = Date(timeIntervalSince1970: 1_750_000_000)
        let macKitten = Kitten(name: "Mochi", role: "Builder", covers: "app", folder: "/k/mochi", color: 0xB9A6FF, seesScreen: false, usesInbox: true, runsOn: .mac)
        let serverKitten = Kitten(name: "Steve", role: "Helper", covers: "help", folder: "/k/steve", color: 0x7FD6FF, seesScreen: true, usesInbox: true, runsOn: .server)
        var macThread = AgentThread(id: "mac-t1", title: "Mochi: Build", projectTitle: "Mochi", status: .completed, model: "m", updatedAt: noon, projectPath: macKitten.folder)
        macThread.machine = .mac
        let macRoutine = ScheduledTask(id: "mac-r1", title: "Mochi: Nightly check", projectID: "p1", projectPath: macKitten.folder, enabled: true, schedule: .interval(everyMs: 3_600_000), threadID: "mac-t1", machine: .mac)

        var book = ChannelBook.build(
            kittens: [macKitten, serverKitten],
            threads: [macThread],
            transcripts: ["mac-t1": [Exchange(id: "e1", asker: .you, askedAt: noon, ask: "Build it", reply: "Built.", repliedAt: noon)]],
            isReading: false,
            unreadable: 0,
            cantReachT3: false
        )
        book.schedules = [macRoutine]

        var reconciledBatches: [[[String: Any]]] = []
        let keys = MemoryPhoneKeys()
        let link = PhoneLink(
            keys: keys,
            grace: 20,
            hold: { book },
            release: {},
            act: { _ in },
            sendPush: { _ in 201 },
            now: { noon }
        )
        link.t3 = [.mac: "mac-env-e2e"]

        let client = PhoneHubClient(
            settings: PhoneHubSettings(address: baseURL),
            allowsLoopbackHTTP: true,
            readToken: { bridgeToken },
            respondHTTP: { link.respond(to: $0) },
            openSSE: { link.openBridgeStream(key: $0, page: $1, sendsProof: $2) },
            buildAssets: {
                link.staticAssets(for: [macKitten, serverKitten]).map {
                    PhoneHubClient.AssetEntry(path: $0.path, type: $0.type, body: $0.body)
                }
            },
            buildAuth: {
                PhoneHubClient.AuthPayload(
                    pairedHashes: link.door.pairedHashes,
                    vapidPrivateKey: link.pushes.privateKey,
                    vapidPublicKey: link.pushes.publicKey,
                    pushSubscriptions: link.pushes.savedSubscriptions
                )
            },
            buildSnapshot: {
                PhoneHubSnapshot.build(
                    book: book,
                    kittens: [macKitten, serverKitten],
                    priorities: Priorities(),
                    config: PhoneHubSnapshot.Config(
                        macEnvironmentID: "mac-env-e2e",
                        serverSendsScreen: false,
                        privateFolders: nil,
                        quickModel: .quick,
                        frontierModel: .frontier,
                        fallbackModel: .fallback,
                        workMode: .fullAccess,
                        channelNotifications: [:],
                        notifyFinished: .off,
                        doNotDisturb: false,
                        followUpBehavior: .steer,
                        lockdown: nil,
                        usageLine: nil,
                        claudeFallbackResetAt: nil,
                        you: nil,
                        userStoppedRuns: [:],
                        repositoryByPath: [:],
                        now: noon
                    )
                )
            },
            applyReconcile: { actions in
                reconciledBatches.append(actions)
                return actions.compactMap { $0["id"] as? String }
            },
            now: { noon }
        )
        client.quickestRetry = 0.1
        client.snapshotDebounce = 0.05
        link.onAuthChanged = { [weak client] in client?.syncAuthNow() }
        defer {
            client.stop()
            link.stop()
        }
        client.start()

        let connected = await until(seconds: 10) {
            guard client.isConnected,
                  let (data, _) = try? await session.data(from: baseURL.appendingPathComponent("healthz")),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { return false }
            return obj["macAwake"] as? Bool == true && obj["cachedSnapshotAt"] is Double
        }
        XCTAssertTrue(connected, "bridge did not sync snapshot and mark macAwake")

        let savedSnapshot = stateDir.appendingPathComponent("snapshot.json")
        func diskHas(_ words: String) -> Bool { (try? String(contentsOf: savedSnapshot, encoding: .utf8))?.contains(words) == true }
        XCTAssertTrue(diskHas("Built."), "the first whole snapshot is on the hub's disk")
        let wholeBook = book
        book.listed["mac-t1"] = nil
        book.threads["mac-t1"] = nil
        client.scheduleSnapshotSync()
        let isOffTheHubsDisk = await until(seconds: 10) { !diskHas("Built.") }
        XCTAssertTrue(isOffTheHubsDisk, "a thread gone from the Mac leaves the real hub's disk at once")
        XCTAssertTrue(diskHas("Nightly check"), "and the rest stays")
        book = wholeBook
        client.scheduleSnapshotSync()

        let (cssData, cssResp) = try await session.data(from: baseURL.appendingPathComponent("app.css"))
        XCTAssertEqual((cssResp as? HTTPURLResponse)?.statusCode, 200)
        let defaultHubCSS = String(decoding: cssData, as: UTF8.self)
        XCTAssertTrue(defaultHubCSS.contains("#macstatus"))
        XCTAssertTrue(defaultHubCSS.contains(#"--font: "Avenir Next", -apple-system, BlinkMacSystemFont, "Helvetica Neue", sans-serif;"#))

        link.fontFamily = "SF Pro"
        client.syncAssetsNow()
        let updatedFont = await until(seconds: 5) {
            guard let (data, _) = try? await session.data(from: baseURL.appendingPathComponent("app.css")) else { return false }
            return String(decoding: data, as: UTF8.self).contains(#":root { --font: -apple-system, BlinkMacSystemFont, "Helvetica Neue", sans-serif; }"#)
        }
        XCTAssertTrue(updatedFont, "hub did not serve updated font in /app.css after syncAssetsNow")

        link.fontFamily = nil
        client.syncAssetsNow()
        let restoredDefault = await until(seconds: 5) {
            guard let (data, _) = try? await session.data(from: baseURL.appendingPathComponent("app.css")) else { return false }
            return !String(decoding: data, as: UTF8.self).contains(#":root { --font: -apple-system, BlinkMacSystemFont, "Helvetica Neue", sans-serif; }"#)
        }
        XCTAssertTrue(restoredDefault, "hub did not restore default Avenir Next /app.css after syncAssetsNow")

        let pairing = link.door.openPairing(now: noon)
        var pairReq = URLRequest(url: baseURL.appendingPathComponent("pair"))
        pairReq.httpMethod = "POST"
        pairReq.setValue("1", forHTTPHeaderField: "X-Shades")
        pairReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        pairReq.httpBody = try JSONSerialization.data(withJSONObject: ["code": pairing.shown])
        let (pairData, pairResp) = try await session.data(for: pairReq)
        XCTAssertEqual((pairResp as? HTTPURLResponse)?.statusCode, 200)
        let pairJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: pairData) as? [String: Any])
        let phoneToken = try XCTUnwrap(pairJSON["key"] as? String)

        var sseReq = URLRequest(url: try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/events?key=routines")))
        sseReq.setValue("Bearer \(phoneToken)", forHTTPHeaderField: "Authorization")
        let (sseBytes, sseResp) = try await session.bytes(for: sseReq)
        XCTAssertEqual((sseResp as? HTTPURLResponse)?.statusCode, 200)

        var receivedViews: [[String: Any]] = []
        let sseReader = Task {
            for try await line in sseBytes.lines {
                if line.hasPrefix("data: ") {
                    let payload = String(line.dropFirst(6))
                    if let data = payload.data(using: .utf8),
                       let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                        await MainActor.run { receivedViews.append(obj) }
                    }
                }
            }
        }
        defer { sseReader.cancel() }

        let gotAwakeView = await until(seconds: 5) {
            receivedViews.contains { ($0["key"] as? String) == "routines" && ($0["macAsleep"] as? Bool) != true }
        }
        XCTAssertTrue(gotAwakeView, "did not receive live proxied routines view while Mac awake")

        client.willSleep()

        let gotStandbyView = await until(seconds: 5) {
            receivedViews.contains { view in
                guard view["macAsleep"] as? Bool == true,
                      let rows = view["rows"] as? [[String: Any]]
                else { return false }
                return rows.contains {
                    ($0["kind"] as? String) == "routine"
                        && ($0["text"] as? String) == "offline"
                        && ($0["detail"] as? String) == "Paused · Mac asleep · Mac"
                }
            }
        }
        XCTAssertTrue(gotStandbyView, "did not switch to Standby-Live red offline routine on mac_sleeping")

        var clearReq = URLRequest(url: baseURL.appendingPathComponent("act"))
        clearReq.httpMethod = "POST"
        clearReq.setValue("Bearer \(phoneToken)", forHTTPHeaderField: "Authorization")
        clearReq.setValue("1", forHTTPHeaderField: "X-Shades")
        clearReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        clearReq.httpBody = try JSONSerialization.data(withJSONObject: ["act": "clear", "kind": "note"])
        let (_, clearResp) = try await session.data(for: clearReq)
        XCTAssertEqual((clearResp as? HTTPURLResponse)?.statusCode, 200)

        client.didWake()

        let reconciled = await until(seconds: 5) {
            reconciledBatches.flatMap { $0 }.contains { ($0["kind"] as? String) == "clearInbox" }
        }
        XCTAssertTrue(reconciled, "hub did not deliver reconcile action on mac_awake")

        let reconcileDrained = await until(seconds: 5) {
            let file = stateDir.appendingPathComponent("reconcile.json")
            guard let data = try? Data(contentsOf: file),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let actions = obj["actions"] as? [[String: Any]]
            else { return false }
            return actions.isEmpty
        }
        XCTAssertTrue(reconcileDrained, "reconcile_ack did not clear pending standby actions on hub")

        var snapshotUsageLine: String? = "Updated right before lid close"
        client.buildSnapshot = {
            PhoneHubSnapshot.build(
                book: book,
                kittens: [macKitten, serverKitten],
                priorities: Priorities(),
                config: PhoneHubSnapshot.Config(
                    macEnvironmentID: "mac-env-e2e",
                    serverSendsScreen: false,
                    privateFolders: nil,
                    quickModel: .quick,
                    frontierModel: .frontier,
                    fallbackModel: .fallback,
                    workMode: .fullAccess,
                    channelNotifications: [:],
                    notifyFinished: .off,
                    doNotDisturb: true,
                    followUpBehavior: .steer,
                    lockdown: nil,
                    usageLine: snapshotUsageLine,
                    claudeFallbackResetAt: nil,
                    you: nil,
                    userStoppedRuns: [:],
                    repositoryByPath: [:],
                    now: noon
                )
            )
        }
        client.snapshotDebounce = 30
        client.scheduleSnapshotSync()
        client.willSleep()

        let flushedBeforeSleep = await until(seconds: 5) {
            let file = stateDir.appendingPathComponent("snapshot.json")
            guard let data = try? Data(contentsOf: file),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { return false }
            return obj["doNotDisturb"] as? Bool == true && obj["usageLine"] as? String == "Updated right before lid close"
        }
        XCTAssertTrue(flushedBeforeSleep, "willSleep must flush pending debounced snapshot before sending mac_sleeping")
        snapshotUsageLine = nil

        client.stop()
        let droppedToStandby = await until(seconds: 5) {
            guard let (data, _) = try? await session.data(from: baseURL.appendingPathComponent("healthz")),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { return false }
            return obj["macAwake"] as? Bool == false
        }
        XCTAssertTrue(droppedToStandby)

        let viewsBeforeReconnect = receivedViews.count
        let reconnectedClient = PhoneHubClient(
            settings: PhoneHubSettings(address: baseURL),
            allowsLoopbackHTTP: true,
            readToken: { bridgeToken },
            respondHTTP: { link.respond(to: $0) },
            openSSE: { link.openBridgeStream(key: $0, page: $1, sendsProof: $2) },
            buildAssets: {
                link.staticAssets(for: [macKitten, serverKitten]).map {
                    PhoneHubClient.AssetEntry(path: $0.path, type: $0.type, body: $0.body)
                }
            },
            buildAuth: {
                PhoneHubClient.AuthPayload(
                    pairedHashes: link.door.pairedHashes,
                    vapidPrivateKey: link.pushes.privateKey,
                    vapidPublicKey: link.pushes.publicKey,
                    pushSubscriptions: link.pushes.savedSubscriptions
                )
            },
            buildSnapshot: { client.buildSnapshot() },
            applyReconcile: { _ in [] },
            now: { noon }
        )
        reconnectedClient.quickestRetry = 0.1
        reconnectedClient.snapshotDebounce = 0.05
        defer { reconnectedClient.stop() }
        reconnectedClient.start()

        let receivedInitialAwakeAfterReconnect = await until(seconds: 5) {
            receivedViews.dropFirst(viewsBeforeReconnect).contains { view in
                (view["key"] as? String) == "routines" && (view["macAsleep"] as? Bool) != true
            }
        }
        XCTAssertTrue(receivedInitialAwakeAfterReconnect, "reconnecting while /events is open must deliver initial awake view even when sse_open arrives before pong")

        let hashesOnHub = {
            let data = try? Data(contentsOf: stateDir.appendingPathComponent("auth.json"))
            let auth = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            return auth?["pairedHashes"] as? [String]
        }
        XCTAssertEqual(hashesOnHub(), link.door.pairedHashes)
        reconnectedClient.stop()

        let forgettingClient = PhoneHubClient(
            settings: PhoneHubSettings(address: baseURL),
            allowsLoopbackHTTP: true,
            readToken: { bridgeToken },
            respondHTTP: { _ in .status(503) },
            openSSE: { _, _, _ in PhoneStream() },
            buildAssets: { [] },
            buildAuth: { PhoneHubClient.AuthPayload(pairedHashes: [], vapidPrivateKey: "", vapidPublicKey: "", pushSubscriptions: []) },
            buildSnapshot: { nil },
            applyReconcile: { _ in [] },
            now: { noon }
        )
        forgettingClient.quickestRetry = 0.1
        defer { forgettingClient.stop() }
        let snapshotOnHub = {
            let data = try? Data(contentsOf: stateDir.appendingPathComponent("snapshot.json"))
            return data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        }
        var didForget = false
        var authExistsOnceForgotten: Bool?
        var hashesOnceForgotten: [String]?
        var snapshotOnceForgotten: [String: Any]?
        forgettingClient.startForgettingPhones {
            authExistsOnceForgotten = FileManager.default.fileExists(atPath: stateDir.appendingPathComponent("auth.json").path)
            hashesOnceForgotten = hashesOnHub()
            snapshotOnceForgotten = snapshotOnHub()
            didForget = true
        }
        let forgotten = await until(seconds: 5) { didForget }
        XCTAssertTrue(forgotten)
        XCTAssertEqual(authExistsOnceForgotten, false, "the hub has removed auth.json by the time it says it has forgotten")
        XCTAssertNil(hashesOnceForgotten)
        let threadsOnceForgotten = try XCTUnwrap(snapshotOnceForgotten?["threads"] as? [String: Any])
        let listedOnceForgotten = try XCTUnwrap(snapshotOnceForgotten?["listed"] as? [String: Any])
        XCTAssertTrue(threadsOnceForgotten.isEmpty, "the hub has cleared every thread's words by the time it says it has forgotten")
        XCTAssertTrue(listedOnceForgotten.isEmpty, "the hub has cleared every listed thread by the time it says it has forgotten")

        var revokedReq = URLRequest(url: try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/events?key=routines")))
        revokedReq.setValue("Bearer \(phoneToken)", forHTTPHeaderField: "Authorization")
        let (_, revokedResp) = try await session.bytes(for: revokedReq)
        XCTAssertEqual((revokedResp as? HTTPURLResponse)?.statusCode, 401)
    }

    private final class FakePhoneHubSocket: PhoneHubSocket, @unchecked Sendable {
        enum Behavior {
            case healthy
            case wedgedSend
            case wedgedReceive
            case connectThenWedgeReceive
            case failSend(Error)
        }

        private let lock = NSLock()
        let behavior: Behavior
        var httpStatusCode: Int?
        private(set) var resumed = false
        private(set) var closedCodes: [URLSessionWebSocketTask.CloseCode] = []
        private(set) var sentFrames: [[String: Any]] = []
        private var queuedReceives: [Result<PhoneHubSocketMessage, Error>] = []
        private var pendingReceive: (@Sendable (Result<PhoneHubSocketMessage, Error>) -> Void)?
        private var deliveredInitialPong = false

        init(behavior: Behavior) {
            self.behavior = behavior
        }

        var isClosed: Bool {
            lock.withLock { !closedCodes.isEmpty }
        }

        var frames: [[String: Any]] {
            lock.withLock { sentFrames }
        }

        var sentTypes: [String] {
            lock.withLock { sentFrames.compactMap { $0["type"] as? String } }
        }

        func resume() {
            lock.withLock { resumed = true }
        }

        func send(_ text: String, completion: @escaping @Sendable (Error?) -> Void) {
            var snapshotPing: String?
            if let data = text.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                lock.withLock { sentFrames.append(obj) }
                if obj["type"] as? String == "ping", let ts = obj["ts"] as? String, ts.hasPrefix("snapshot-") { snapshotPing = ts }
            }
            switch behavior {
            case .wedgedSend:
                return
            case .failSend(let error):
                completion(error)
            case .healthy:
                completion(nil)
                if let snapshotPing { deliver(.success(.string("{\"type\":\"pong\",\"ts\":\"\(snapshotPing)\"}"))) }
            case .wedgedReceive, .connectThenWedgeReceive:
                completion(nil)
            }
        }

        func receive(completion: @escaping @Sendable (Result<PhoneHubSocketMessage, Error>) -> Void) {
            let immediate: Result<PhoneHubSocketMessage, Error>? = lock.withLock {
                if !queuedReceives.isEmpty {
                    return queuedReceives.removeFirst()
                }
                switch behavior {
                case .wedgedReceive, .wedgedSend, .failSend:
                    return nil
                case .healthy:
                    if !deliveredInitialPong {
                        deliveredInitialPong = true
                        return .success(.string("{\"type\":\"pong\"}"))
                    }
                    pendingReceive = completion
                    return nil
                case .connectThenWedgeReceive:
                    if !deliveredInitialPong {
                        deliveredInitialPong = true
                        return .success(.string("{\"type\":\"pong\"}"))
                    }
                    return nil
                }
            }
            if let immediate {
                completion(immediate)
            }
        }

        func answer(_ text: String) {
            let waiter: (@Sendable (Result<PhoneHubSocketMessage, Error>) -> Void)? = lock.withLock {
                let current = pendingReceive
                pendingReceive = nil
                if current == nil {
                    queuedReceives.append(.success(.string(text)))
                }
                return current
            }
            waiter?(.success(.string(text)))
        }

        func drop(_ error: Error = URLError(.networkConnectionLost)) {
            deliver(.failure(error))
        }

        private func deliver(_ result: Result<PhoneHubSocketMessage, Error>) {
            let waiter: (@Sendable (Result<PhoneHubSocketMessage, Error>) -> Void)? = lock.withLock {
                let current = pendingReceive
                pendingReceive = nil
                if current == nil {
                    queuedReceives.append(result)
                }
                return current
            }
            waiter?(result)
        }

        func close(code: URLSessionWebSocketTask.CloseCode) {
            let waiter: (@Sendable (Result<PhoneHubSocketMessage, Error>) -> Void)? = lock.withLock {
                closedCodes.append(code)
                switch behavior {
                case .wedgedSend, .wedgedReceive, .connectThenWedgeReceive:
                    return nil
                case .healthy, .failSend:
                    let current = pendingReceive
                    pendingReceive = nil
                    return current
                }
            }
            waiter?(.failure(URLError(.cancelled)))
        }
    }

    private final class FakePathMonitor: PhoneHubPathMonitoring, @unchecked Sendable {
        private let lock = NSLock()
        private var handler: (@Sendable (PhoneHubNetworkPath) -> Void)?
        private(set) var started = false
        private(set) var stopped = false

        func start(onChange: @escaping @Sendable (PhoneHubNetworkPath) -> Void) {
            lock.withLock {
                started = true
                handler = onChange
            }
        }

        func stop() {
            lock.withLock {
                stopped = true
                handler = nil
            }
        }

        func emit(isSatisfied: Bool, interfaces: [String]) {
            let current = lock.withLock { handler }
            current?(PhoneHubNetworkPath(isSatisfied: isSatisfied, interfaces: interfaces))
        }
    }

    private final class HeldServer: ServerBackend, @unchecked Sendable {
        var asks = 0

        func signedInUntil(tryingAgain: Bool) async throws -> Date? {
            asks += 1
            return await withCheckedContinuation { (_: CheckedContinuation<Date?, Never>) in }
        }

        func projectID(forRepository repository: String) async throws -> String? { nil }
        func folder(forRepository repository: String) async throws -> String? { nil }
        func projectFolders() async -> [ProjectFolder] { [] }
        func start(_ prompt: ServerPrompt) -> AsyncThrowingStream<AgentReplyEvent, Error> { AsyncThrowingStream { $0.finish() } }
    }

    private func makeScriptedClient(
        sockets: [FakePhoneHubSocket],
        pathMonitor: FakePathMonitor = FakePathMonitor(),
        now: @escaping () -> Date = Date.init
    ) throws -> (PhoneHubClient, () -> [FakePhoneHubSocket]) {
        var remaining = sockets
        var opened: [FakePhoneHubSocket] = []
        let client = PhoneHubClient(
            settings: PhoneHubSettings(address: try XCTUnwrap(URL(string: "https://hub.example.ts.net:4798"))),
            readToken: { "test-bridge-token" },
            respondHTTP: { _ in .status(200) },
            openSSE: { _, _, _ in PhoneStream() },
            buildAssets: { [] },
            buildAuth: { PhoneHubClient.AuthPayload(pairedHashes: [], vapidPrivateKey: "", vapidPublicKey: "", pushSubscriptions: []) },
            buildSnapshot: { PhoneHubContents(rest: ["version": 1]) },
            applyReconcile: { _ in [] },
            now: now,
            makeSocket: { _ in
                let next = remaining.isEmpty ? FakePhoneHubSocket(behavior: .healthy) : remaining.removeFirst()
                opened.append(next)
                return next
            },
            pathMonitor: pathMonitor
        )
        client.quickestRetry = 0.02
        client.slowestRetry = 0.2
        client.wakeMaxRetry = 0.05
        client.heartbeatInterval = 0.05
        client.heartbeatTimeout = 0.08
        client.snapshotDebounce = 0.02
        return (client, { opened })
    }

    func testTheHubSaysWhetherAPhonesPageSendsWhatItShowed() async throws {
        let socket = FakePhoneHubSocket(behavior: .healthy)
        let (client, _) = try makeScriptedClient(sockets: [socket])
        client.heartbeatTimeout = 30
        defer { client.stop() }
        var asked: [String] = []
        client.openSSE = { key, _, sendsProof in
            asked.append("\(key) \(sendsProof)")
            return PhoneStream()
        }
        client.start()
        let isConnected = await until(seconds: 2) { client.isConnected }
        XCTAssertTrue(isConnected)
        for (key, proof) in [("new", ",\"proof\":true"), ("old", ",\"proof\":false"), ("unsaid", "")] {
            socket.answer("{\"type\":\"sse_open\",\"id\":\"\(key)\",\"key\":\"\(key)\"\(proof)}")
        }
        let opened = await until(seconds: 2) { asked.count == 3 }
        XCTAssertTrue(opened)
        XCTAssertEqual(asked, ["new true", "old false", "unsaid true"], "a hub that doesn't say is asked for nothing more")
    }

    func testWedgedSendContinuationDoesNotBlockVerifyTimeoutOrDidWakeRecovery() async throws {
        let wedged1 = FakePhoneHubSocket(behavior: .wedgedSend)
        let healthy = FakePhoneHubSocket(behavior: .healthy)
        let (client, opened) = try makeScriptedClient(sockets: [wedged1, healthy])
        defer { client.stop() }

        client.start()

        let recoveredByVerifyTimeout = await until(seconds: 2) {
            client.isConnected && opened().count == 2
        }
        XCTAssertTrue(recoveredByVerifyTimeout, "verifyOpen timeout must break out of a hung send continuation and open a fresh socket")
        XCTAssertTrue(wedged1.isClosed)
        XCTAssertTrue(healthy.sentTypes.contains("mac_awake"))
        XCTAssertTrue(healthy.sentTypes.contains("snapshot_sync"))

        let wedged2 = FakePhoneHubSocket(behavior: .wedgedSend)
        let recovered = FakePhoneHubSocket(behavior: .healthy)
        let (wakeClient, wakeOpened) = try makeScriptedClient(sockets: [wedged2, recovered])
        wakeClient.heartbeatTimeout = 30
        defer { wakeClient.stop() }

        wakeClient.start()
        let firstAttemptStarted = await until(seconds: 2) { wedged2.resumed }
        XCTAssertTrue(firstAttemptStarted)

        wakeClient.didWake()

        let recoveredImmediatelyOnWake = await until(seconds: 2) {
            wakeClient.isConnected && wakeOpened().count == 2
        }
        XCTAssertTrue(recoveredImmediatelyOnWake, "didWake must break out of a hung send continuation immediately without waiting for verifyOpen timeout")
        XCTAssertTrue(wedged2.isClosed)
        XCTAssertTrue(recovered.sentTypes.contains("mac_awake"))
        XCTAssertTrue(recovered.sentTypes.contains("snapshot_sync"))
    }

    func testWedgedReceiveContinuationDuringHandshakeAndHeartbeatRecoversCleanly() async throws {
        var clock = Date(timeIntervalSince1970: 1_750_000_000)
        let wedgedHandshake = FakePhoneHubSocket(behavior: .wedgedReceive)
        let wedgedPump = FakePhoneHubSocket(behavior: .connectThenWedgeReceive)
        let healthy = FakePhoneHubSocket(behavior: .healthy)
        let (client, opened) = try makeScriptedClient(sockets: [wedgedHandshake, wedgedPump, healthy], now: { clock })
        defer { client.stop() }

        client.start()

        let reachedSecondSocket = await until(seconds: 2) {
            opened().count == 2 && client.isConnected
        }
        XCTAssertTrue(reachedSecondSocket, "verifyOpen timeout must break out of a hung receive continuation")
        XCTAssertTrue(wedgedHandshake.isClosed)

        clock = clock.addingTimeInterval(60)

        let recoveredFromWedgedPump = await until(seconds: 2) {
            opened().count == 3 && client.isConnected
        }
        XCTAssertTrue(recoveredFromWedgedPump, "heartbeat timeout must break out of a hung receive continuation and reconnect cleanly")
        XCTAssertTrue(wedgedPump.isClosed)
        XCTAssertTrue(healthy.sentTypes.contains("mac_awake"))
        XCTAssertTrue(healthy.sentTypes.contains("snapshot_sync"))
    }

    func testDarkWakeDropDoesNotReconnectWhileSleepingAndLidWakeReconnectsWhenNetworkReturns() async throws {
        let initial = FakePhoneHubSocket(behavior: .healthy)
        let wakeNoRoute = FakePhoneHubSocket(behavior: .failSend(URLError(.notConnectedToInternet)))
        let wakeWifiOnly = FakePhoneHubSocket(behavior: .wedgedSend)
        let wakeTailscaleUp = FakePhoneHubSocket(behavior: .healthy)
        let pathMonitor = FakePathMonitor()
        let (client, opened) = try makeScriptedClient(
            sockets: [initial, wakeNoRoute, wakeWifiOnly, wakeTailscaleUp],
            pathMonitor: pathMonitor
        )
        client.quickestRetry = 20
        client.slowestRetry = 30
        client.wakeMaxRetry = 20
        client.heartbeatTimeout = 30
        defer { client.stop() }

        client.start()
        let initiallyConnected = await until(seconds: 2) { client.isConnected }
        XCTAssertTrue(initiallyConnected)
        pathMonitor.emit(isSatisfied: true, interfaces: ["en0", "utun4"])
        let sawInitialPath = await until(seconds: 2) { client.lastNetworkPath == PhoneHubNetworkPath(isSatisfied: true, interfaces: ["en0", "utun4"]) }
        XCTAssertTrue(sawInitialPath)

        client.willSleep()
        XCTAssertTrue(initial.sentTypes.contains("mac_sleeping"))

        pathMonitor.emit(isSatisfied: false, interfaces: [])
        initial.drop(URLError(.networkConnectionLost))
        let dropped = await until(seconds: 2) {
            !client.isConnected && client.lastNetworkPath == PhoneHubNetworkPath(isSatisfied: false, interfaces: [])
        }
        XCTAssertTrue(dropped)

        pathMonitor.emit(isSatisfied: true, interfaces: ["en0"])
        let sawDarkWakeWifi = await until(seconds: 2) {
            client.lastNetworkPath == PhoneHubNetworkPath(isSatisfied: true, interfaces: ["en0"])
        }
        XCTAssertTrue(sawDarkWakeWifi)
        XCTAssertEqual(opened().count, 1, "DarkWake socket drop and path changes while sleeping must never open a reconnect socket")

        pathMonitor.emit(isSatisfied: false, interfaces: [])
        let sawSleepPathDown = await until(seconds: 2) {
            client.lastNetworkPath == PhoneHubNetworkPath(isSatisfied: false, interfaces: [])
        }
        XCTAssertTrue(sawSleepPathDown)
        client.didWake()

        let wakeFailedAndWaiting = await until(seconds: 2) {
            opened().count == 2 && !client.isConnected && client.status != .connecting
        }
        XCTAssertTrue(wakeFailedAndWaiting)

        pathMonitor.emit(isSatisfied: true, interfaces: ["en0"])
        let retriedOnWifi = await until(seconds: 2) {
            opened().count == 3 && wakeWifiOnly.resumed && client.lastNetworkPath == PhoneHubNetworkPath(isSatisfied: true, interfaces: ["en0"])
        }
        XCTAssertTrue(retriedOnWifi, "path becoming satisfied must cancel long retry backoff and reconnect immediately")

        pathMonitor.emit(isSatisfied: true, interfaces: ["en0", "utun4"])
        let reconnectedOnTailscale = await until(seconds: 2) { client.isConnected && opened().count == 4 }
        XCTAssertTrue(reconnectedOnTailscale, "new Tailscale interface appearing during stuck handshake must immediately reconnect")
        XCTAssertTrue(wakeWifiOnly.isClosed)
        XCTAssertTrue(wakeTailscaleUp.sentTypes.contains("mac_awake"))
        XCTAssertTrue(wakeTailscaleUp.sentTypes.contains("snapshot_sync"))
    }

    func testDidWakeTearsDownStalePreSleepActiveSocketAndReconnectsFresh() async throws {
        let preSleep = FakePhoneHubSocket(behavior: .connectThenWedgeReceive)
        let fresh = FakePhoneHubSocket(behavior: .healthy)
        let (client, opened) = try makeScriptedClient(sockets: [preSleep, fresh])
        client.heartbeatTimeout = 30
        defer { client.stop() }

        client.start()
        let connected = await until(seconds: 2) { client.isConnected }
        XCTAssertTrue(connected)

        client.willSleep()
        XCTAssertTrue(preSleep.sentTypes.contains("mac_sleeping"))

        client.didWake()

        let reconnectedFresh = await until(seconds: 2) {
            opened().count == 2 && client.isConnected
        }
        XCTAssertTrue(reconnectedFresh, "didWake must tear down any stale pre-sleep socket and reconnect with a fresh session")
        XCTAssertTrue(preSleep.isClosed)
        XCTAssertTrue(fresh.sentTypes.contains("mac_awake"))
        XCTAssertTrue(fresh.sentTypes.contains("snapshot_sync"))
    }

    private func controller(phone: Bool, tokens: MemoryPhoneHubTokens = MemoryPhoneHubTokens(token: "tok"), sockets: [FakePhoneHubSocket]) throws -> (AppController, () -> Int) {
        var settings = Settings()
        settings.phone = phone
        settings.phoneHub = PhoneHubSettings(address: try XCTUnwrap(URL(string: "https://hub.example.ts.net:4798")))
        return try controller(settings: settings, tokens: tokens, sockets: sockets)
    }

    private func controller(settings: Settings, tokens: MemoryPhoneHubTokens = MemoryPhoneHubTokens(token: "tok"), sockets: [FakePhoneHubSocket]) throws -> (AppController, () -> Int) {
        let log = Log()
        var remaining = sockets
        var opened = 0
        let controller = AppController(
            dependencies: AppDependencies(
                backend: FakeBackend(),
                context: FakeContext(log: log),
                voice: FakeVoice(),
                inserter: FakeInserter(),
                keys: FakeKeys(),
                settings: settings,
                saveSettings: { _ in },
                routerFolder: { "/shades/router" },
                phoneKeys: MemoryPhoneKeys(),
                phoneHubTokens: tokens,
                openPhoneHubSocket: { _ in
                    opened += 1
                    return remaining.isEmpty ? FakePhoneHubSocket(behavior: .healthy) : remaining.removeFirst()
                }
            ),
            stage: FakeStage(log: log)
        )
        return (controller, { opened })
    }

    private func forgetPing(_ socket: FakePhoneHubSocket) -> String? {
        guard let asked = socket.frames.lastIndex(where: { $0["type"] as? String == "auth_sync" }), asked > 0,
              socket.frames[asked]["forgetEverything"] as? Bool == true,
              socket.frames[asked]["pairedHashes"] as? [String] == [],
              (socket.frames[asked]["pushSubscriptions"] as? [Any])?.isEmpty == true,
              socket.frames[asked - 1]["type"] as? String == "snapshot_sync",
              (socket.frames[asked - 1]["snapshot"] as? [String: Any])?.isEmpty == true
        else { return nil }
        return socket.frames[asked...].lazy.compactMap { $0["type"] as? String == "ping" ? $0["ts"] as? String : nil }.first
    }

    private func saysItForgot(_ socket: FakePhoneHubSocket, _ forgotten: Bool = true) throws {
        let ping = try XCTUnwrap(forgetPing(socket))
        socket.answer("{\"type\":\"pong\",\"ts\":\"\(ping)\",\"forgotten\":\(forgotten)}")
    }

    func testTurningThePhonePageOffKeepsAskingYourHubToForgetYourPhonesAndYourThreadsUntilItSaysItHas() async throws {
        let dropped = FakePhoneHubSocket(behavior: .healthy)
        let answered = FakePhoneHubSocket(behavior: .healthy)
        let (controller, opened) = try controller(phone: true, sockets: [dropped, answered])
        defer { controller.phoneHubForgetting?.stop() }

        controller.stopPhone()
        let asked = await until(seconds: 5) { self.forgetPing(dropped) != nil }
        XCTAssertTrue(asked)
        dropped.drop()

        let askedAgain = await until(seconds: 10) { self.forgetPing(answered) != nil }
        XCTAssertTrue(askedAgain, "a connection that drops before the hub answers isn't an answer")
        XCTAssertNotNil(controller.phoneHubForgetting)

        answered.answer("{\"type\":\"pong\",\"ts\":\"something else\",\"forgotten\":true}")
        answered.answer("{\"type\":\"ping\",\"ts\":1}")
        let heardBoth = await until(seconds: 5) { answered.sentTypes.contains("pong") }
        XCTAssertTrue(heardBoth)
        XCTAssertNotNil(controller.phoneHubForgetting, "only the answer to what it asked counts")

        try saysItForgot(answered)
        let forgotten = await until(seconds: 5) { controller.phoneHubForgetting == nil }
        XCTAssertTrue(forgotten)
        XCTAssertTrue(answered.isClosed)
        XCTAssertEqual(opened(), 2)
        for socket in [dropped, answered] {
            XCTAssertTrue(Set(socket.sentTypes).isSubset(of: ["ping", "pong", "auth_sync", "snapshot_sync"]), "nothing else goes to a hub you've turned off: \(socket.sentTypes)")
            XCTAssertEqual(socket.sentTypes.filter { $0 == "snapshot_sync" }.count, 1, "and that one is empty")
        }
    }

    func testAHubThatCouldntForgetIsAskedAgainAndOneTooOldToSayNeverCounts() async throws {
        let old = FakePhoneHubSocket(behavior: .healthy)
        let updated = FakePhoneHubSocket(behavior: .healthy)
        let (controller, opened) = try controller(phone: true, sockets: [old, updated])
        defer { controller.phoneHubForgetting?.stop() }
        controller.stopPhone()
        controller.phoneHubForgetting?.heartbeatInterval = 0.05
        let asked = await until(seconds: 5) { self.forgetPing(old) != nil }
        XCTAssertTrue(asked)
        let pingsBefore = old.sentTypes.filter { $0 == "ping" }.count
        old.answer("{\"type\":\"pong\",\"ts\":\"\(try XCTUnwrap(forgetPing(old)))\"}")
        let beats = await until(seconds: 5) { old.sentTypes.filter { $0 == "ping" }.count > pingsBefore + 2 }
        XCTAssertTrue(beats)
        XCTAssertNotNil(controller.phoneHubForgetting, "it only knows about keys")
        XCTAssertEqual(old.sentTypes.filter { $0 == "auth_sync" }.count, 1, "asking it over and over would change nothing")

        old.drop()
        let askedAgain = await until(seconds: 10) { self.forgetPing(updated) != nil }
        XCTAssertTrue(askedAgain, "an update restarts it, so it hears the ask then")
        let first = try XCTUnwrap(forgetPing(updated))
        try saysItForgot(updated, false)
        let askedOnceMore = await until(seconds: 5) { self.forgetPing(updated).map { $0 != first } ?? false }
        XCTAssertTrue(askedOnceMore, "its disk wouldn't let go, so it's asked again")
        XCTAssertNotNil(controller.phoneHubForgetting)
        try saysItForgot(updated)
        let forgotten = await until(seconds: 5) { controller.phoneHubForgetting == nil }
        XCTAssertTrue(forgotten)
        XCTAssertEqual(opened(), 2)
    }

    func testWhatYouLastDidOnYourPhoneStillReachesTheMacBeforeItsHubForgets() async throws {
        let socket = FakePhoneHubSocket(behavior: .healthy)
        let (controller, _) = try controller(phone: true, sockets: [socket])
        defer { controller.phoneHubForgetting?.stop() }
        controller.stopPhone()
        let asked = await until(seconds: 5) { self.forgetPing(socket) != nil }
        XCTAssertTrue(asked)
        let route = #"{"id":"from-the-phone","asked":"Where is the ladder?","at":1750000000000,"kind":"answered"}"#
        socket.answer(#"{"type":"reconcile","actions":[{"id":"from-the-phone","key":"made-up","kind":"shadesRoute","at":1750000000000,"route":\#(route)}]}"#)
        let taken = await until(seconds: 5) { socket.sentTypes.contains("reconcile_ack") }
        XCTAssertTrue(taken)
        XCTAssertEqual(controller.inbox.shadesRoutes.map(\.id), ["from-the-phone"])
    }

    func testTurningThePhonePageOffWhileYourHubIsOutOfReachAndTheMacSleepsStillAsksOnceBothAreBack() async throws {
        let away = FakePhoneHubSocket(behavior: .failSend(URLError(.cannotConnectToHost)))
        let back = FakePhoneHubSocket(behavior: .healthy)
        let (controller, _) = try controller(phone: true, sockets: [away, back])
        defer { controller.phoneHubForgetting?.stop() }
        controller.stopPhone()
        let tried = await until(seconds: 5) { away.isClosed }
        XCTAssertTrue(tried)
        controller.macWillSleep()
        XCTAssertEqual(controller.phoneHubForgetting?.isConnected, false)
        controller.macDidWake()
        let asked = await until(seconds: 5) { self.forgetPing(back) != nil }
        XCTAssertTrue(asked)
        try saysItForgot(back)
        let forgotten = await until(seconds: 5) { controller.phoneHubForgetting == nil }
        XCTAssertTrue(forgotten)
    }

    func testYourHubIsToldNothingYourThreadsSayUntilAPhoneIsPairedAndEverythingOnceOneIs() async throws {
        let socket = FakePhoneHubSocket(behavior: .healthy)
        var settings = Settings()
        settings.phoneHub = PhoneHubSettings(address: try XCTUnwrap(URL(string: "https://hub.example.ts.net:4798")))
        settings.lockdown = Lockdown(kitten: "/made-up/mochi")
        let (controller, _) = try controller(settings: settings, sockets: [socket])
        controller.latestThreads = [
            AgentThread(id: "shed", title: "Paint the shed", projectTitle: "Garden", status: .completed, model: "made-up", updatedAt: Date()),
        ]
        let link = PhoneLink(keys: MemoryPhoneKeys(), grace: 0, hold: { nil }, release: {}, act: { _ in }, sendPush: { _ in nil }, now: { Date() })
        controller.startPhoneHub(settings: try XCTUnwrap(controller.settings.phoneHub), link: link)
        defer { controller.stopPhoneHub() }
        controller.phoneHub?.snapshotDebounce = 0.01
        func told() -> [[String: Any]] {
            socket.frames.filter { $0["type"] as? String == "snapshot_sync" }.compactMap { $0["snapshot"] as? [String: Any] }
        }
        func threads(_ snapshot: [String: Any]?) -> [String]? {
            (snapshot?["listed"] as? [String: Any])?.keys.sorted()
        }
        let connected = await until(seconds: 5) { !told().isEmpty }
        XCTAssertTrue(connected)
        controller.phoneHub?.syncSnapshotNow()
        XCTAssertEqual(told().map { threads($0) }, [[], []])
        XCTAssertFalse("\(socket.frames)".contains("Paint the shed"))
        let lockdown = (told().last?["waiting"] as? [String: Any])?["lockdown"] as? [String: Any]
        XCTAssertEqual(lockdown?["kitten"] as? String, "/made-up/mochi", "it still knows what to hold back")

        let code = link.door.openPairing(now: Date()).code
        let headers = ["x-shades": "1", "content-type": "application/json"]
        _ = link.respond(to: PhoneServer.Request(method: "POST", path: "/pair", query: [:], headers: headers, body: Data("{\"code\":\"\(code)\"}".utf8)))
        XCTAssertTrue(link.door.hasPhones)
        let toldAll = await until(seconds: 5) { threads(told().last) == ["shed"] }
        XCTAssertTrue(toldAll)
        XCTAssertEqual(socket.frames.last { $0["type"] as? String == "auth_sync" }?["pairedHashes"] as? [String], link.door.pairedHashes)
    }

    func testAnAppThatStartsWithThePhonePageOffAsksYourHubToForgetYourPhones() async throws {
        let socket = FakePhoneHubSocket(behavior: .healthy)
        let (off, _) = try controller(phone: false, sockets: [socket])
        defer { off.phoneHubForgetting?.stop() }
        off.start()
        let asked = await until(seconds: 5) { self.forgetPing(socket) != nil }
        XCTAssertTrue(asked, "one that quit before the hub answered asks again the next time it starts")
    }

    func testACopyWithNoTokenForYourHubNeverAsksItToForgetYourPhones() throws {
        let (trial, opened) = try controller(phone: false, tokens: MemoryPhoneHubTokens(), sockets: [])
        trial.start()
        XCTAssertNil(trial.phoneHubForgetting)
        XCTAssertNil(trial.currentPhoneHubHealth())
        XCTAssertEqual(opened(), 0)
    }

    func testAPhoneSettingThatCouldntBeReadNeverUnpairsYourPhones() throws {
        let hub = Data(#"{"phone":"later","phoneHub":{"address":"https://hub.example.ts.net:4798"}}"#.utf8)
        let settings = try JSONDecoder().decode(Settings.self, from: hub)
        XCTAssertFalse(settings.phone)
        XCTAssertNotNil(settings.phoneHub)
        let (controller, opened) = try controller(settings: settings, sockets: [])
        controller.start()
        XCTAssertNil(controller.phoneHubForgetting)
        XCTAssertEqual(opened(), 0)
    }

    func testTheSelfCheckSaysWhileYourHubMayStillKnowYourPhones() async throws {
        let socket = FakePhoneHubSocket(behavior: .healthy)
        let (controller, _) = try controller(phone: true, sockets: [socket])
        var off = controller.settings
        off.phone = false
        controller.apply(off)
        XCTAssertEqual(controller.currentPhoneHubHealth(), .mayKnowPhones)
        XCTAssertTrue(HealthCheck.phoneHubFinding(.mayKnowPhones).advice)
        let asked = await until(seconds: 5) { self.forgetPing(socket) != nil }
        XCTAssertTrue(asked)
        try saysItForgot(socket)
        let forgotten = await until(seconds: 5) { controller.phoneHubForgetting == nil }
        XCTAssertTrue(forgotten)
        XCTAssertNil(controller.currentPhoneHubHealth())

        let (locked, opened) = try self.controller(phone: false, tokens: MemoryPhoneHubTokens(unreadable: true), sockets: [])
        locked.start()
        XCTAssertEqual(opened(), 0)
        XCTAssertEqual(locked.currentPhoneHubHealth(), .mayKnowPhones, "it can't ask, so it says so")
    }

    func testAnAddressAForgottenPhoneLeftOnTheHubIsNeverTakenBack() throws {
        let left: [String: Any] = [
            "id": "left", "kind": "pushSubscribe",
            "subscription": [
                "endpoint": "https://web.push.apple.com/a-forgotten-phone",
                "p256dh": WebPush.string(P256.KeyAgreement.PrivateKey().publicKey.x963Representation),
                "auth": WebPush.string(Data(repeating: 7, count: 16)),
            ],
        ]
        for hasPhones in [false, true] {
            let (controller, _) = try controller(phone: false, sockets: [])
            let keys = MemoryPhoneKeys()
            if hasPhones { keys.save(PhoneKeys.paired, ["a-phone"]) }
            let link = PhoneLink(keys: keys, grace: 0, hold: { nil }, release: {}, act: { _ in }, sendPush: { _ in nil }, now: { Date() })
            controller.phone = link
            XCTAssertEqual(controller.applyPhoneHubReconcile([left]), ["left"], "taken off the hub's list all the same")
            XCTAssertEqual(link.pushes.savedSubscriptions.count, hasPhones ? 1 : 0)
        }
    }

    func testSleepingPartwayNeverLosesThatYourHubWasToForgetYourPhones() async throws {
        let before = FakePhoneHubSocket(behavior: .healthy)
        let after = FakePhoneHubSocket(behavior: .healthy)
        let (controller, _) = try controller(phone: true, sockets: [before, after])
        defer { controller.phoneHubForgetting?.stop() }
        controller.stopPhone()
        let asked = await until(seconds: 5) { self.forgetPing(before) != nil }
        XCTAssertTrue(asked)
        controller.macWillSleep()
        controller.macDidWake()
        let askedAgain = await until(seconds: 5) { self.forgetPing(after) != nil }
        XCTAssertTrue(askedAgain)
        XCTAssertNotNil(controller.phoneHubForgetting)
    }

    func testTurningThePhonePageBackOnStopsAskingYourHubToForgetYourPhones() async throws {
        let forgetting = FakePhoneHubSocket(behavior: .healthy)
        let (controller, _) = try controller(phone: true, sockets: [forgetting])
        controller.stopPhone()
        let asked = await until(seconds: 5) { self.forgetPing(forgetting) != nil }
        XCTAssertTrue(asked)

        let link = PhoneLink(keys: MemoryPhoneKeys(), grace: 0, hold: { nil }, release: {}, act: { _ in }, sendPush: { _ in nil }, now: { Date() })
        controller.startPhoneHub(settings: try XCTUnwrap(controller.settings.phoneHub), link: link)
        defer { controller.stopPhoneHub() }
        XCTAssertNil(controller.phoneHubForgetting)
        XCTAssertTrue(forgetting.isClosed)
    }

    func testPhoneHubStatusChangesRefreshHealthWithoutWaitingOnServer() async throws {
        let noon = Date(timeIntervalSince1970: 1_750_000_000)
        let log = Log()
        let stage = FakeStage(log: log)
        let heldServer = HeldServer()
        var reported: [[HealthFinding]] = []
        var settings = Settings()
        settings.phone = true
        settings.phoneHub = PhoneHubSettings(address: try XCTUnwrap(URL(string: "https://hub.example.ts.net:4798")))

        let controller = AppController(
            dependencies: AppDependencies(
                backend: FakeBackend(),
                server: heldServer,
                context: FakeContext(log: log),
                voice: FakeVoice(),
                inserter: FakeInserter(),
                keys: FakeKeys(),
                settings: settings,
                saveSettings: { _ in },
                routerFolder: { "/shades/router" },
                reportHealth: { findings, _ in reported.append(findings) },
                phoneKeys: MemoryPhoneKeys(),
                phoneHubTokens: MemoryPhoneHubTokens(token: "tok")
            ),
            stage: stage,
            now: { noon }
        )
        controller.threadListWait = 0
        controller.threadListArrived = true

        let s1 = FakePhoneHubSocket(behavior: .healthy)
        let s2 = FakePhoneHubSocket(behavior: .healthy)
        var queue = [s1, s2]
        let pathMonitor = FakePathMonitor()
        let client = PhoneHubClient(
            settings: try XCTUnwrap(settings.phoneHub),
            readToken: { "tok" },
            respondHTTP: { _ in .status(200) },
            openSSE: { _, _, _ in PhoneStream() },
            buildAssets: { [] },
            buildAuth: { PhoneHubClient.AuthPayload(pairedHashes: [], vapidPrivateKey: "", vapidPublicKey: "", pushSubscriptions: []) },
            buildSnapshot: { PhoneHubContents(rest: ["version": 1]) },
            applyReconcile: { _ in [] },
            now: { noon },
            makeSocket: { _ in queue.isEmpty ? FakePhoneHubSocket(behavior: .healthy) : queue.removeFirst() },
            pathMonitor: pathMonitor
        )
        client.quickestRetry = 20
        client.slowestRetry = 30
        controller.phoneHubHealthDebounce = 0.02
        client.onStatusChange = { [weak controller] next in
            controller?.phoneHubStatusChanged(next)
        }
        controller.phoneHub = client
        defer { client.stop() }

        await controller.runHealthCheck(asksServer: false)
        XCTAssertEqual(reported.last?.first(where: { $0.check == HealthCheck.phoneHub })?.ok, false)
        let asksBeforeStatusChange = heldServer.asks

        client.start()
        let reportedConnected = await until(seconds: 2) {
            reported.last?.first(where: { $0.check == HealthCheck.phoneHub })?.ok == true
        }
        XCTAssertTrue(reportedConnected, "connecting to the phone hub must refresh health.json")
        XCTAssertEqual(heldServer.asks, asksBeforeStatusChange, "phone hub health refresh must never wait on or query the server")

        s1.drop(URLError(.networkConnectionLost))
        let reportedDisconnected = await until(seconds: 2) {
            reported.last?.first(where: { $0.check == HealthCheck.phoneHub })?.ok == false
        }
        XCTAssertTrue(reportedDisconnected, "disconnecting from the phone hub must refresh health.json")
        XCTAssertTrue(HealthCheck.report(try XCTUnwrap(reported.last), pid: 1, version: "v", at: noon).ok)

        client.didWake()
        let reportedReconnected = await until(seconds: 2) {
            reported.last?.first(where: { $0.check == HealthCheck.phoneHub })?.ok == true
        }
        XCTAssertTrue(reportedReconnected, "reconnecting to the phone hub must refresh health.json back to ok")
        XCTAssertEqual(heldServer.asks, asksBeforeStatusChange)
    }

    func testSanitizeRedactsAllCaptureFormsWithoutCatastrophicBacktracking() {
        let cases: [(input: String, expected: String)] = [
            ("~/Library/Application Support/shades/captures/shot-123.png", "[capture]"),
            ("~/Library/Application Support/shades/captures", "[capture]"),
            ("/Users/alice/Library/Application Support/shades/captures/shot-123.png", "[capture]"),
            ("~/shades/captures/shot.png", "[capture]"),
            ("~/nested/path/shades/captures/shot.png", "[capture]"),
            ("/shades/captures/shot.png", "[capture]"),
            ("shades/captures/shot.png", "[capture]"),
            ("shades/captures", "[capture]"),
            ("shades/captures/", "[capture]"),
            ("SHADES/CAPTURES/IMG.PNG", "[capture]"),
            ("see \"/Users/alice/Library/Application Support/shades/captures/a.png\" and 'shades/captures/b.png'", "see \"[capture]\" and '[capture]'"),
            ("[img](~/Library/Application Support/shades/captures/a.png)", "[img]([capture]"),
            ("before <screen>\nSECRET\n</screen> after ~/shades/captures/shot.png", "before  after [capture]"),
            ("first shades/captures/1.png then /tmp/shades/captures/2.png end", "first [capture] then [capture] end"),
            ("~/shades/captures/\u{200D}secret.png", "[capture]"),
            ("~/shades/captures/\u{0301}secret.png", "[capture]"),
            ("~/shades/captures/\u{FE0E}secret.png", "[capture]"),
            ("/Users/alice/Library/Application Support/shades/captures\u{200D}/secret.png", "[capture]\u{200D}/secret.png"),
            ("\u{0600}shades/captures/secret.png", "\u{0600}[capture]"),
            ("/\u{0301}shades/captures/secret.png", "[capture]"),
            ("plain text without captures", "plain text without captures"),
        ]
        for item in cases {
            XCTAssertEqual(PhoneHubSnapshot.sanitize(item.input), item.expected, item.input)
        }

        let probe = String(repeating: "/seg", count: 27) + "/tail"
        let probeStart = SuspendingClock.now
        let probeOut = PhoneHubSnapshot.sanitize(probe)
        let probeElapsed = SuspendingClock.now - probeStart
        XCTAssertEqual(probeOut, probe)
        if probeElapsed >= .milliseconds(250) {
            XCTFail("PhoneHubSnapshot.sanitize backtracked on 27 slashes in \(probeElapsed)")
            return
        }

        let manySlashes = "https://example.com" + String(repeating: "/part", count: 60) + "/end"
        let withCapturesBeside = manySlashes + " and ~/Library/Application Support/shades/captures/shot-9.png"
        let deepCapture = String(repeating: "/dir", count: 500) + "/Library/Application Support/shades/captures/shot-500.png"

        let linearStart = SuspendingClock.now
        XCTAssertEqual(PhoneHubSnapshot.sanitize(manySlashes), manySlashes)
        XCTAssertEqual(PhoneHubSnapshot.sanitize(withCapturesBeside), manySlashes + " and [capture]")
        XCTAssertEqual(PhoneHubSnapshot.sanitize(deepCapture), "[capture]")
        let linearElapsed = SuspendingClock.now - linearStart
        XCTAssertLessThan(linearElapsed, .milliseconds(250), "linear capture redaction took \(linearElapsed)")
    }

    func testSnapshotSyncDeduplicatesUnchangedContentAndResendsOnChangeOrReconnect() async throws {
        var clock = Date(timeIntervalSince1970: 1_750_000_000)
        var doNotDisturb = false
        var builds = 0
        let firstSocket = FakePhoneHubSocket(behavior: .healthy)
        let secondSocket = FakePhoneHubSocket(behavior: .healthy)
        var remaining = [firstSocket, secondSocket]

        let client = PhoneHubClient(
            settings: PhoneHubSettings(address: try XCTUnwrap(URL(string: "https://hub.example.ts.net:4798"))),
            readToken: { "test-bridge-token" },
            respondHTTP: { _ in .status(200) },
            openSSE: { _, _, _ in PhoneStream() },
            buildAssets: { [] },
            buildAuth: { PhoneHubClient.AuthPayload(pairedHashes: [], vapidPrivateKey: "", vapidPublicKey: "", pushSubscriptions: []) },
            buildSnapshot: {
                builds += 1
                return PhoneHubContents(
                    syncedAt: (clock.timeIntervalSince1970 * 1000).rounded(),
                    rest: ["doNotDisturb": doNotDisturb, "usageLine": "steady"]
                )
            },
            applyReconcile: { _ in [] },
            now: { clock },
            makeSocket: { _ in remaining.isEmpty ? FakePhoneHubSocket(behavior: .healthy) : remaining.removeFirst() },
            pathMonitor: FakePathMonitor()
        )
        client.quickestRetry = 0.02
        client.slowestRetry = 0.2
        client.wakeMaxRetry = 0.05
        client.heartbeatInterval = 5
        client.heartbeatTimeout = 10
        client.snapshotDebounce = 0.02
        defer { client.stop() }

        client.start()
        let connected = await until(seconds: 2) { client.isConnected && builds == 1 }
        XCTAssertTrue(connected)
        XCTAssertEqual(firstSocket.sentTypes.filter { $0 == "snapshot_sync" }.count, 1)

        clock = clock.addingTimeInterval(5)
        client.scheduleSnapshotSync()
        let ranUnchanged = await until(seconds: 2) { builds == 2 }
        XCTAssertTrue(ranUnchanged)
        XCTAssertEqual(
            firstSocket.sentTypes.filter { $0 == "snapshot_sync" }.count,
            1,
            "unchanged snapshot content with only a newer syncedAt must not send a duplicate snapshot_sync"
        )

        doNotDisturb = true
        clock = clock.addingTimeInterval(5)
        client.scheduleSnapshotSync()
        let ranChanged = await until(seconds: 2) { builds == 3 }
        XCTAssertTrue(ranChanged)
        let snapshotFrames = firstSocket.sentFrames.filter { ($0["type"] as? String) == "snapshot_sync" }
        XCTAssertEqual(snapshotFrames.count, 2)
        let latestSnapshot = try XCTUnwrap(snapshotFrames.last?["snapshot"] as? [String: Any])
        XCTAssertEqual(latestSnapshot["doNotDisturb"] as? Bool, true)
        XCTAssertEqual(latestSnapshot["syncedAt"] as? Double, (clock.timeIntervalSince1970 * 1000).rounded())

        client.syncSnapshotNow()
        XCTAssertEqual(builds, 4)
        XCTAssertEqual(firstSocket.sentTypes.filter { $0 == "snapshot_sync" }.count, 3)

        client.willSleep()
        client.didWake()
        let reconnected = await until(seconds: 2) {
            client.isConnected && secondSocket.sentTypes.contains("snapshot_sync")
        }
        XCTAssertTrue(reconnected, "reconnect must always send a fresh snapshot_sync")
        XCTAssertEqual(secondSocket.sentTypes.filter { $0 == "snapshot_sync" }.count, 1)
    }

    func testSnapshotSyncMaxWaitPreventsStarvationUnderContinuousUpdates() async throws {
        var version = 1
        var builds = 0
        let socket = FakePhoneHubSocket(behavior: .healthy)
        let client = PhoneHubClient(
            settings: PhoneHubSettings(address: try XCTUnwrap(URL(string: "https://hub.example.ts.net:4798"))),
            readToken: { "test-bridge-token" },
            respondHTTP: { _ in .status(200) },
            openSSE: { _, _, _ in PhoneStream() },
            buildAssets: { [] },
            buildAuth: { PhoneHubClient.AuthPayload(pairedHashes: [], vapidPrivateKey: "", vapidPublicKey: "", pushSubscriptions: []) },
            buildSnapshot: {
                builds += 1
                return PhoneHubContents(rest: ["version": version])
            },
            applyReconcile: { _ in [] },
            now: { Date(timeIntervalSince1970: 1_750_000_000) },
            makeSocket: { _ in socket },
            pathMonitor: FakePathMonitor()
        )
        XCTAssertLessThan(client.snapshotDebounce, 3.0, "default snapshotDebounce must not starve under ChannelFeed's 3s cadence")
        XCTAssertLessThanOrEqual(client.snapshotMaxWait, 10.0)
        client.quickestRetry = 0.02
        client.heartbeatInterval = 5
        client.heartbeatTimeout = 10
        client.snapshotDebounce = 0.12
        client.snapshotMaxWait = 0.2
        defer { client.stop() }

        client.start()
        let connected = await until(seconds: 2) { client.isConnected && builds == 1 }
        XCTAssertTrue(connected)

        let started = SuspendingClock.now
        let synced = await until(seconds: 2) {
            if builds == 1 {
                version += 1
                client.scheduleSnapshotSync()
            }
            return socket.sentTypes.filter { $0 == "snapshot_sync" }.count >= 2
        }
        XCTAssertTrue(synced, "continuous scheduleSnapshotSync calls must flush once snapshotMaxWait elapses")
        XCTAssertLessThan(SuspendingClock.now - started, .seconds(1))
    }

    private func findFreeLoopbackPort() throws -> UInt16 {
        let sock = socket(AF_INET, SOCK_STREAM, 0)
        guard sock >= 0 else { throw URLError(.cannotOpenFile) }
        defer { close(sock) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        addr.sin_port = 0
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else { throw URLError(.cannotOpenFile) }
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(sock, $0, &len)
            }
        }
        return UInt16(bigEndian: addr.sin_port)
    }
}
