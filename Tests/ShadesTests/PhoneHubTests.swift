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
        let mochi = Kitten(name: "Mochi", role: "Builder", covers: "app", folder: mochiDir.path, color: 0xB9A6FF, seesScreen: false, usesInbox: true, runsOn: .mac, usesFallback: true, takesAttachedFiles: true)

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
            now: noon
        )

        let snapshot = PhoneHubSnapshot.build(
            book: book,
            kittens: [steve, mochi],
            priorities: Priorities(focus: "Ship mobile hub", backlogs: [mochi.id: Backlog(items: [Backlog.Item(level: .doing, what: "Wave 2")])]),
            config: config
        )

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
                reports: [repliedDecision, activeDecision, unlistedReport]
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
        let snapshot = PhoneHubSnapshot.build(book: book, kittens: [steve], priorities: Priorities(), config: config)
        let waiting = try XCTUnwrap(snapshot["waiting"] as? [String: Any])
        let reports = try XCTUnwrap(waiting["reports"] as? [[String: Any]])
        let approvals = try XCTUnwrap(waiting["approvals"] as? [[String: Any]])

        XCTAssertEqual(reports.compactMap { $0["id"] as? String }, ["rep-active"])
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
        inbox.ask(InboxEntry(id: "rep-1", kind: .decision, text: "Approve?", threadID: "t-1", threadTitle: "Check", at: noon), startedBy: .you, held: false)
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
            openSSE: { link.openBridgeStream(key: $0, page: $1) },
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

        client.stop(revokingAuth: false)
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
            openSSE: { link.openBridgeStream(key: $0, page: $1) },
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

        reconnectedClient.syncSnapshotNow()
        reconnectedClient.stop(revokingAuth: true)

        let authRevokedOnHub = await until(seconds: 5) {
            let file = stateDir.appendingPathComponent("auth.json")
            guard let data = try? Data(contentsOf: file),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let hashes = obj["pairedHashes"] as? [String]
            else { return false }
            return hashes.isEmpty
        }
        XCTAssertTrue(authRevokedOnHub, "stop(revokingAuth: true) must flush empty auth_sync before closing socket")

        var revokedReq = URLRequest(url: try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/events?key=routines")))
        revokedReq.setValue("Bearer \(phoneToken)", forHTTPHeaderField: "Authorization")
        let (_, revokedResp) = try await session.data(for: revokedReq)
        XCTAssertEqual((revokedResp as? HTTPURLResponse)?.statusCode, 401)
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
