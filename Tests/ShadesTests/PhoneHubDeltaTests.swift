import Foundation
@testable import Shades
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class PhoneHubDeltaTests: XCTestCase {
    func testTheHubsTestsRunOnTheVeryFramesThisMacSends() throws {
        let scenes = PhoneHubScenes.all
        var whole: [[String: Any]] = []
        var deltas: [[String: Any]] = []
        for from in scenes {
            var start = PhoneHubFrames(makeEpoch: { "recorded" })
            let first = try XCTUnwrap(start.next(from.contents, asDelta: true))
            for words in PhoneHubScenes.neverSent { XCTAssertFalse(first.contains(words), "\(from.name) sends \(words)") }
            whole.append(["name": from.name, "frame": try object(first)])
            for to in scenes where to.name != from.name {
                var frames = start
                deltas.append(["from": from.name, "to": to.name, "frame": try object(XCTUnwrap(frames.next(to.contents, asDelta: true)))])
            }
        }
        let sent: [String: [[String: Any]]] = ["whole": whole, "deltas": deltas]
        let recording = PhoneHubScript.repo.appendingPathComponent("hub/test/fixtures/snapshot-frames.json")
        let recorded = (try? Data(contentsOf: recording)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? NSDictionary }
        if recorded?.isEqual(to: sent) == true { return }
        let fresh = FileManager.default.temporaryDirectory.appendingPathComponent("snapshot-frames.json")
        try Data(oneFrameALine(sent).utf8).write(to: fresh)
        XCTFail("The frames the Mac sends changed, so hub/test/snapshot-delta.test.mjs is testing old ones. Copy \(fresh.path) over hub/test/fixtures/snapshot-frames.json, then run the hub's tests.")
    }

    func testAnHourOfThreeAgentsAtWorkSendsWhatTheySaidAndNotEveryThreadAgain() throws {
        for (threads, messages) in [(200, 8), (1_000, 8)] {
            var load = PhoneHubLoad(threads: threads, messages: messages)
            var frames = PhoneHubFrames()
            let whole = try XCTUnwrap(frames.next(load.contents, asDelta: true)).utf8.count
            var sent = 0
            for _ in 0..<12 {
                load.threeAgentsWork()
                sent += try XCTUnwrap(frames.next(load.contents, asDelta: true)).utf8.count
            }
            XCTAssertGreaterThan(whole * 12, sent * 50, "12 syncs of \(threads) threads sent \(sent) bytes, where whole snapshots are \(whole) each")
        }
    }

    func testOnlyWhatChangedInAThreadIsSent() throws {
        var load = PhoneHubLoad(threads: 3, messages: 6)
        var frames = PhoneHubFrames()
        _ = frames.next(load.contents, asDelta: true)
        let id = load.threadID(1)
        let thread = try XCTUnwrap(load.book.threads[id])
        load.book.threads[id]?.replies = Array(thread.replies.dropFirst(2)) + [message("new", "A new line")]
        let delta = try object(XCTUnwrap(frames.next(load.contents, asDelta: true)))
        let threads = try XCTUnwrap((delta["threads"] as? [String: Any])?["set"] as? [String: [String: Any]])
        XCTAssertEqual(Array(threads.keys), [id])
        let change = try XCTUnwrap(threads[id]?["messages"] as? [String: Any])
        XCTAssertEqual(change["of"] as? Int, 6)
        let parts = try XCTUnwrap(change["parts"] as? [Any])
        XCTAssertEqual(parts.count, 3)
        XCTAssertEqual(parts[0] as? [Int], [0, 1])
        XCTAssertEqual(parts[1] as? [Int], [3, 3])
        XCTAssertEqual((parts[2] as? [String: Any])?["text"] as? String, "A new line")
        XCTAssertEqual((delta["listed"] as? [String: Any])?["set"] as? NSDictionary, [:])
    }

    func testMessagesThatChangePlacesStillReachTheHubInTheirNewOrder() throws {
        var load = PhoneHubLoad(threads: 1, messages: 6)
        let id = load.threadID(0)
        let replies = try XCTUnwrap(load.book.threads[id]?.replies)
        let backwards: [ChannelMessage] = replies.reversed()
        let fewer = [replies[2], replies[0], replies[3]]
        let withOneMore = [replies[4], replies[1], message("new", "A new line"), replies[2]]
        for order in [backwards, fewer, withOneMore] {
            load.book.threads[id]?.replies = replies
            let before = load.contents
            load.book.threads[id]?.replies = order
            XCTAssertEqual(try taken(from: before, to: load.contents), try PhoneHubScript().tidied(load.contents.object))
        }
    }

    func testAThreadAtTheMostTheMacSendsIsTakenAsItsOldestMessagesSlideOff() throws {
        var load = PhoneHubLoad(threads: 1, messages: 100)
        let id = load.threadID(0)
        for number in 0..<3 {
            let before = load.contents
            XCTAssertEqual(before.threads[id]?.messages.count, 80)
            load.book.threads[id]?.replies.append(message("new \(number)", "A new line"))
            XCTAssertEqual(try taken(from: before, to: load.contents), try PhoneHubScript().tidied(load.contents.object))
        }
    }

    func testTheLastPhoneGoingTakesEveryWordOffTheHubAndTheNextOneBringsThemAllBack() throws {
        for scene in PhoneHubScenes.all {
            let settings = scene.contents.withoutWords
            let left = try XCTUnwrap(try taken(from: scene.contents, to: settings))
            XCTAssertEqual(left, try PhoneHubScript().tidied(settings.object), scene.name)
            XCTAssertEqual(PhoneHubScenes.words.filter { left.contains($0) }, [], scene.name)
            for title in scene.contents.listed.values.map(\.thread.title) { XCTAssertFalse(left.contains(title), "\(scene.name): \(title)") }
            let kept = try waiting(in: left)
            let before = try XCTUnwrap(scene.contents.rest["waiting"] as? [String: Any])
            XCTAssertEqual(kept["lockdown"] as? NSObject, before["lockdown"] as? NSObject, scene.name)
            XCTAssertEqual(kept["settled"] as? [String], before["settled"] as? [String], scene.name)
            XCTAssertEqual(try taken(from: settings, to: scene.contents), try PhoneHubScript().tidied(scene.contents.object), scene.name)
        }
    }

    private func taken(from before: PhoneHubContents, to after: PhoneHubContents) throws -> String? {
        let hub = try PhoneHubScript()
        var frames = PhoneHubFrames(makeEpoch: { "one" })
        _ = frames.next(before, asDelta: true)
        let delta = try XCTUnwrap(frames.next(after, asDelta: true))
        let snapshot = hub.call("taken", "one", 0, try hub.tidied(before.object), delta)
        XCTAssertEqual(hub.errors, [])
        return snapshot.isArray ? snapshot.atIndex(0)?.toString() : nil
    }

    func testAChangeTheHubNeverSeesSendsNothing() throws {
        var load = PhoneHubLoad(threads: 3, messages: 6)
        var frames = PhoneHubFrames()
        _ = frames.next(load.contents, asDelta: true)
        let id = load.threadID(1)
        load.book.threads[id]?.parent.reactions = []
        load.book.threads[id]?.parent.threadTitle = "Renamed"
        load.book.listed[id]?.lastVisitedAt = PhoneHubScenes.noon
        load.now += 60
        XCTAssertNil(frames.next(load.contents, asDelta: true))
    }

    func testAThreadThatMayNoLongerBeReadIsSentAtOnceAndOneWithNoAnswerNeverKeepsAnOldYes() throws {
        let before = PhoneHubScenes.all[0].contents
        XCTAssertEqual(before.listed["ferry"]?.mayBeRead, true)
        for answer in [false, nil] {
            var after = before
            after.listed["ferry"]?.mayBeRead = answer
            var frames = PhoneHubFrames()
            _ = frames.next(before, asDelta: true)
            let delta = try object(XCTUnwrap(frames.next(after, asDelta: true), "the answer changing is a change"))
            let rows = try XCTUnwrap((delta["listed"] as? [String: Any])?["set"] as? [String: [String: Any]])
            XCTAssertEqual(Array(rows.keys), ["ferry"])
            XCTAssertEqual(rows["ferry"]?["mayBeRead"] as? Bool, answer)
            let hub = try XCTUnwrap(try taken(from: before, to: after))
            XCTAssertEqual(hub, try PhoneHubScript().tidied(after.object))
            XCTAssertEqual(try mayBeRead("ferry", in: hub), answer)
        }
    }

    func testEveryPairOfScenesLeavesTheHubWithTheNewestAnswerForEachThread() throws {
        let scenes = PhoneHubScenes.all
        var changed = 0
        for from in scenes {
            for to in scenes where to.name != from.name {
                let hub = try XCTUnwrap(try taken(from: from.contents, to: to.contents))
                let ids = Set(from.contents.listed.keys).union(to.contents.listed.keys)
                for id in ids {
                    let now = to.contents.listed[id]?.mayBeRead
                    XCTAssertEqual(try mayBeRead(id, in: hub), now, "\(id), from \(from.name) to \(to.name)")
                    if from.contents.listed[id]?.mayBeRead == true, now != true { changed += 1 }
                }
            }
        }
        XCTAssertGreaterThan(changed, 40, "too few threads lost a yes to mean anything")
    }

    func testARequestYouDealWithOnYourMacIsInTheNextDeltaAndStaysOnTheHub() throws {
        let noon = PhoneHubScenes.noon
        let pip = PhoneHubScenes.pip
        var thread = AgentThread(id: "srv", title: "Pip: Check", projectTitle: "Pip", status: .completed, model: "m", updatedAt: noon, projectPath: pip.folder, lastRunID: "run-1")
        thread.machine = .server
        let card = InboxEntry(id: "change-1", kind: .decision, text: "row", threadID: "srv", threadTitle: "Check", at: noon, ask: AskRequest(ask: "Merge it", readFromWords: false), askedIn: "run-1")
        let request = try XCTUnwrap(card.request)
        var inbox = Inbox(since: .distantPast)
        inbox.ask(card, startedBy: .you, held: false)
        let log = Log()
        let controller = AppController(
            dependencies: AppDependencies(
                backend: FakeBackend(), context: FakeContext(log: log), voice: FakeVoice(), inserter: FakeInserter(), keys: FakeKeys(),
                settings: Settings(), saveSettings: { _ in }, kittens: { [pip] }, inbox: inbox
            ),
            stage: FakeStage(log: log),
            now: { noon }
        )
        controller.latestThreads = [thread]
        let asked = controller.buildPhoneHubSnapshot()
        controller.inbox.remove("change-1", because: .ignored, at: noon)
        let dismissed = controller.buildPhoneHubSnapshot()
        controller.latestThreads[0].title = "Pip: Another name"
        let renamed = controller.buildPhoneHubSnapshot()
        let neverOnTheMac = "\(request)-in-a-later-run"
        _ = controller.applyPhoneHubReconcile([["id": "server:srv:run-2:1", "kind": "ignoreAsk", "value": "ignore", "request": neverOnTheMac, "threadId": "srv"]])
        let heardFromThePhone = controller.buildPhoneHubSnapshot()

        var frames = PhoneHubFrames(makeEpoch: { "one" })
        let hub = try PhoneHubScript()
        _ = frames.next(asked, asDelta: true)
        let first = try XCTUnwrap(frames.next(dismissed, asDelta: true))
        let said = try XCTUnwrap((try object(first)["set"] as? [String: Any])?["waiting"] as? [String: Any])
        XCTAssertEqual(said["settled"] as? [String], [request])
        XCTAssertEqual((said["reports"] as? [Any])?.count, 0)
        let second = try XCTUnwrap(frames.next(renamed, asDelta: true))
        XCTAssertFalse(second.contains(request), "said once is enough")
        let third = try XCTUnwrap(frames.next(heardFromThePhone, asDelta: true), "a request dealt with is a change on its own, with no card gone")

        let after = try XCTUnwrap(hub.call("taken", "one", 0, try hub.tidied(asked.object), first))
        XCTAssertTrue(after.atIndex(1).toBool(), "it's on the hub's disk at once")
        let last = try XCTUnwrap(hub.call("taken", "one", 1, after.atIndex(0).toString()!, second))
        XCTAssertEqual(last.atIndex(0).toString(), try hub.tidied(renamed.object))
        XCTAssertEqual(try waiting(in: last.atIndex(0).toString())["settled"] as? [String], [request])
        let both = try XCTUnwrap(hub.call("taken", "one", 2, last.atIndex(0).toString()!, third))
        XCTAssertTrue(both.atIndex(1).toBool(), "it's on the hub's disk at once")
        XCTAssertEqual(try waiting(in: both.atIndex(0).toString())["settled"] as? [String], [request, neverOnTheMac])
        XCTAssertEqual(hub.errors, [])
    }

    private func mayBeRead(_ thread: String, in snapshot: String) throws -> Bool? {
        (try object(snapshot)["listed"] as? [String: [String: Any]])?[thread]?["mayBeRead"] as? Bool
    }

    private func waiting(in snapshot: String) throws -> [String: Any] {
        try XCTUnwrap(try object(snapshot)["waiting"] as? [String: Any])
    }

    func testANewHubGetsOneWholeSnapshotAndThenOnlyWhatChanged() async throws {
        let hub = StandInHub(accepts: ["snapshot_delta"])
        let mac = try connected(to: hub)
        defer { mac.client.stop() }
        await until { mac.client.isConnected && hub.types.contains("ping") }
        XCTAssertEqual(hub.snapshots.map(\.type), ["snapshot_sync"])
        mac.load.threeAgentsWork()
        mac.client.scheduleSnapshotSync()
        await until { hub.snapshots.count == 2 }
        let last = try XCTUnwrap(hub.snapshots.last)
        XCTAssertEqual(last.type, "snapshot_delta")
        XCTAssertEqual(last.frame["epoch"] as? String, hub.snapshots[0].frame["epoch"] as? String)
        XCTAssertEqual(last.frame["base"] as? Int, 0)
        XCTAssertEqual(last.frame["revision"] as? Int, 1)
    }

    func testAnOldHubIsNeverSentADelta() async throws {
        let hub = StandInHub(accepts: nil)
        let mac = try connected(to: hub)
        defer { mac.client.stop() }
        await until { hub.snapshots.count == 1 }
        mac.load.threeAgentsWork()
        mac.client.scheduleSnapshotSync()
        await until { hub.snapshots.count == 2 }
        XCTAssertEqual(hub.snapshots.map(\.type), ["snapshot_sync", "snapshot_sync"])
    }

    func testChangesOnASlowLinkWaitForTheOneOnItsWayAndThenGoAsOne() async throws {
        let hub = StandInHub(accepts: ["snapshot_delta"])
        hub.isSlow = true
        let mac = try connected(to: hub)
        defer { mac.client.stop() }
        await until { hub.snapshots.count == 1 }
        let builds = mac.builds
        for _ in 0..<5 {
            mac.load.threeAgentsWork()
            mac.client.scheduleSnapshotSync()
            await until { mac.client.isSnapshotDue }
        }
        XCTAssertEqual(hub.snapshots.count, 1, "nothing queued up behind the first")
        XCTAssertEqual(mac.builds, builds, "and nothing was built for a snapshot that couldn't go")
        hub.isSlow = false
        await until { hub.snapshots.count == 2 }
        XCTAssertEqual(hub.snapshots.last?.frame["revision"] as? Int, 1, "five changes went as one")
        XCTAssertEqual(hub.snapshots.last?.frame["syncedAt"] as? Double, mac.load.contents.syncedAt, "the newest one")
    }

    func testAHubThatCouldntUseADeltaGetsAWholeSnapshotOnce() async throws {
        let hub = StandInHub(accepts: ["snapshot_delta"])
        let mac = try connected(to: hub)
        defer { mac.client.stop() }
        await until { hub.snapshots.count == 1 }
        let epoch = try XCTUnwrap(hub.snapshots[0].frame["epoch"] as? String)
        hub.say(["type": "snapshot_wanted", "epoch": epoch])
        hub.say(["type": "snapshot_wanted", "epoch": epoch])
        hub.say(["type": "ping", "ts": 7])
        await until { hub.types.contains("pong") }
        XCTAssertEqual(hub.snapshots.map(\.type), ["snapshot_sync", "snapshot_sync"], "asking twice about the same one gets one answer")
        XCTAssertNotEqual(hub.snapshots[1].frame["epoch"] as? String, epoch)
    }

    func testTheMacsLastChangeGoesBeforeItSaysItSleepsAndNothingFollows() async throws {
        let hub = StandInHub(accepts: ["snapshot_delta"])
        hub.isSlow = true
        let mac = try connected(to: hub)
        defer { mac.client.stop() }
        await until { hub.snapshots.count == 1 }
        mac.load.threeAgentsWork()
        mac.client.scheduleSnapshotSync()
        await until { mac.client.isSnapshotDue }
        mac.client.willSleep()
        XCTAssertEqual(hub.types.suffix(3), ["snapshot_delta", "ping", "mac_sleeping"])
        let said = hub.types.count
        hub.isSlow = false
        hub.say(["type": "snapshot_wanted", "epoch": hub.snapshots[0].frame["epoch"] as? String ?? ""])
        mac.load.threeAgentsWork()
        mac.client.scheduleSnapshotSync()
        hub.say(["type": "ping", "ts": 7])
        await until { hub.types.contains("pong") }
        XCTAssertEqual(hub.types.dropFirst(said), ["pong"], "asleep, the Mac answers a ping and sends nothing else")
    }

    func testQuittingSendsTheLastChangeToANewHubFirst() async throws {
        let hub = StandInHub(accepts: ["snapshot_delta"])
        let mac = try connected(to: hub)
        await until { hub.snapshots.count == 1 }
        mac.client.snapshotDebounce = 60
        mac.client.snapshotMaxWait = 60
        mac.load.threeAgentsWork()
        mac.client.scheduleSnapshotSync()
        mac.client.stop(sendingSleep: true)
        XCTAssertEqual(hub.types.suffix(3), ["snapshot_delta", "ping", "mac_sleeping"])
    }

    private func oneFrameALine(_ sent: [String: [[String: Any]]]) throws -> String {
        let lists = try sent.sorted { $0.key < $1.key }.map { name, frames in
            let lines = try frames.map { frame in
                String(decoding: try JSONSerialization.data(withJSONObject: frame, options: [.sortedKeys, .withoutEscapingSlashes]), as: UTF8.self)
            }
            return "\"\(name)\":[\n" + lines.joined(separator: ",\n") + "\n]"
        }
        return "{" + lists.joined(separator: ",\n") + "}\n"
    }

    private func object(_ frame: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [String: Any])
    }

    private func message(_ exchange: String, _ text: String) -> ChannelMessage {
        ChannelMessage(exchangeID: exchange, kind: .reply, speaker: .kitten(PhoneHubScenes.mochi.id), text: text, at: PhoneHubScenes.noon, threadID: "", threadTitle: "")
    }

    private func connected(to hub: StandInHub) throws -> ConnectedMac {
        let mac = try ConnectedMac(hub)
        mac.client.start()
        return mac
    }
}

@MainActor
private final class ConnectedMac {
    var load = PhoneHubLoad(threads: 4, messages: 4)
    private(set) var builds = 0
    private(set) var client: PhoneHubClient!

    init(_ hub: StandInHub) throws {
        client = PhoneHubClient(
            settings: PhoneHubSettings(address: try XCTUnwrap(URL(string: "https://hub.example.ts.net:4798"))),
            readToken: { "made-up-token" },
            respondHTTP: { _ in .status(200) },
            openSSE: { _, _, _ in PhoneStream() },
            buildAssets: { [] },
            buildAuth: { PhoneHubClient.AuthPayload(pairedHashes: [], vapidPrivateKey: "", vapidPublicKey: "", pushSubscriptions: []) },
            buildSnapshot: { [weak self] in
                self?.builds += 1
                return self?.load.contents
            },
            applyReconcile: { _ in [] },
            makeSocket: { _ in hub },
            pathMonitor: StillPath()
        )
        client.snapshotDebounce = 0.01
        client.snapshotMaxWait = 0.02
    }
}

private final class StillPath: PhoneHubPathMonitoring {
    func start(onChange: @escaping @Sendable (PhoneHubNetworkPath) -> Void) {}
    func stop() {}
}

private final class StandInHub: PhoneHubSocket, @unchecked Sendable {
    private let accepts: [String]?
    private(set) var frames: [[String: Any]] = []
    private var heldBack: [[String: Any]] = []
    private var unread: [String] = []
    private var reader: (@Sendable (Result<URLSessionWebSocketTask.Message, Error>) -> Void)?
    var httpStatusCode: Int?

    var isSlow = false {
        didSet {
            guard !isSlow else { return }
            let late = heldBack
            heldBack = []
            late.forEach(say)
        }
    }

    init(accepts: [String]?) {
        self.accepts = accepts
    }

    var types: [String] { frames.compactMap { $0["type"] as? String } }
    var snapshots: [(type: String, frame: [String: Any])] {
        frames.compactMap { frame in
            guard let type = frame["type"] as? String, type.hasPrefix("snapshot_") else { return nil }
            return (type, frame)
        }
    }

    func resume() {}
    func close(code: URLSessionWebSocketTask.CloseCode) {}

    func send(_ text: String, completion: @escaping @Sendable (Error?) -> Void) {
        completion(nil)
        guard let frame = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else { return }
        frames.append(frame)
        guard frame["type"] as? String == "ping" else { return }
        var pong: [String: Any] = ["type": "pong", "ts": frame["ts"] ?? 0]
        pong["accepts"] = accepts
        if isSlow, frame["ts"] is String { heldBack.append(pong) } else { say(pong) }
    }

    func say(_ message: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: message) else { return }
        unread.append(String(decoding: data, as: UTF8.self))
        deliver()
    }

    func receive(completion: @escaping @Sendable (Result<URLSessionWebSocketTask.Message, Error>) -> Void) {
        reader = completion
        deliver()
    }

    private func deliver() {
        guard !unread.isEmpty, let reader else { return }
        self.reader = nil
        reader(.success(.string(unread.removeFirst())))
    }
}
