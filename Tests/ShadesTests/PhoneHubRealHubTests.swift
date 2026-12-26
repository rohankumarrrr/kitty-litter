import Foundation
@testable import Shades
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class PhoneHubRealHubTests: XCTestCase {
    func testARealHubGetsOneWholeSnapshotThenOnlyWhatChangedAndACrashNeverBringsBackWhatWasTakenAway() async throws {
        let (hub, mac) = try await connected()
        XCTAssertEqual(mac.traffic.snapshots.map(\.type), ["snapshot_sync"])
        let whole = mac.traffic.snapshots[0].bytes
        let firstWrite = try hub.lastWrite()

        for _ in 0..<24 { try await mac.syncs { $0.threeAgentsWork() } }
        let deltas = mac.traffic.snapshots.dropFirst()
        XCTAssertEqual(deltas.map(\.type), Array(repeating: "snapshot_delta", count: 24))
        XCTAssertLessThan(deltas.map(\.bytes).reduce(0, +) * 20, whole, "24 changes cost less than a twentieth of one whole snapshot")
        XCTAssertEqual(try hub.lastWrite(), firstWrite, "a reply still being written waits for the hub's clock")

        try await mac.syncs { $0.finishARun(0) }
        try await mac.syncs { $0.archive(199) }
        XCTAssertNotNil(try hub.saved().allow, "the report is on the disk, and offers Allow")
        try await mac.syncs { $0.takeBackTheAllow(0) }
        XCTAssertEqual(try hub.saved().reports, 1)
        XCTAssertNil(try hub.saved().allow, "the same report, without it")
        try await mac.syncs { $0.rename(4, to: "Mochi: Another name") }
        XCTAssertEqual(try hub.saved().title(of: mac.load.threadID(4)), "Mochi: Another name")

        try await mac.syncs { $0.privateFolders = [PhoneHubScenes.pip.folder] }
        hub.crash()
        let left = try hub.saved()
        XCTAssertNil(left.allow)
        XCTAssertEqual(left.threadsWithWords, mac.load.contents.threads.filter { !$0.value.messages.isEmpty }.map(\.key).sorted())
        XCTAssertEqual(left.threadsWithWords.count, 100, "half the threads are in the folder that turned private")

        try await hub.start()
        await until(seconds: 20) { mac.traffic.snapshots.last?.type == "snapshot_sync" && mac.traffic.isAnswered }
        XCTAssertEqual(mac.traffic.snapshots.filter { $0.type == "snapshot_sync" }.count, 2, "a new connection starts with a whole one")

        try await mac.syncs { $0.threeAgentsWork() }
        let beforeSleep = try hub.lastWrite()
        mac.client.willSleep()
        await until(seconds: 20) { (try? hub.lastWrite()) != beforeSleep }
        hub.crash()
        XCTAssertEqual(try hub.saved().syncedAt, mac.load.contents.syncedAt, "all the Mac had is on the disk while it sleeps")
        try await assertHoldsWhatAFreshHubWould(hub, mac.load)
    }

    func testARealHubKeepsEveryPrivacyAnswerLockdownAndRequestYouDealtWithAndAFreshHubWouldHoldTheSame() async throws {
        let (hub, mac) = try await connected()
        let onServer = mac.load.threadID(2)
        XCTAssertEqual(try hub.saved().mayBeRead(onServer), true)
        for step in 1...130 { try await mac.syncs { $0.work(step: step) } }
        XCTAssertEqual(mac.traffic.snapshots.dropFirst().filter { $0.type != "snapshot_delta" }.count, 0)

        try await mac.syncs { $0.finishARun(2) }
        try await mac.syncs { $0.dealWithTheReport(2) }
        let settled = mac.load.book.waiting.settled.filter { $0.value == onServer }.keys.sorted()
        XCTAssertGreaterThan(settled.count, 1)
        XCTAssertEqual(try hub.saved().settled, settled, "the newest is there at once, and none was lost on the way")

        try await mac.syncs { $0.book.listed[onServer]?.isPrivateOnServer = true }
        XCTAssertEqual(try hub.saved().mayBeRead(onServer), false)
        try await mac.syncs { $0.lockdown = Lockdown(kitten: PhoneHubScenes.mochi.id) }
        XCTAssertNotNil(try hub.saved().lockdown)
        try await mac.syncs { $0.threeAgentsWork() }
        hub.crash()
        XCTAssertEqual(try hub.saved().mayBeRead(onServer), false)
        XCTAssertEqual(try hub.saved().settled, settled)
        XCTAssertNotNil(try hub.saved().lockdown)

        try await hub.start()
        await until(seconds: 20) { mac.traffic.snapshots.last?.type == "snapshot_sync" && mac.traffic.isAnswered }
        try await mac.syncs { $0.privateFolders = nil }
        XCTAssertNil(try hub.saved().mayBeRead(mac.load.threadID(6)), "with no list there's no answer, not an old yes")
        try await mac.syncs { $0.privateFolders = [] }
        try await mac.syncs { $0.lockdown = nil }
        let beforeSleep = try hub.lastWrite()
        try await mac.syncs { $0.threeAgentsWork() }
        mac.client.willSleep()
        await until(seconds: 20) { (try? hub.lastWrite()) != beforeSleep }
        try await assertHoldsWhatAFreshHubWould(hub, mac.load)
    }

    func testARealHubForgetsEveryWordWhenThePhonePageIsTurnedOffAndHoldsThemAllOnceItsOnAgain() async throws {
        let (hub, mac) = try await connected()
        XCTAssertEqual(try hub.saved().threadsWithWords.count, 200)
        XCTAssertTrue(try hub.everythingSaved().contains("Made-up thread 0"))
        mac.client.stop()
        var isForgotten = false
        mac.client.startForgettingPhones { isForgotten = true }
        await until(seconds: 20) { isForgotten }
        XCTAssertTrue(isForgotten)
        for when in ["once it said so", "after a restart"] {
            XCTAssertFalse(try hub.everythingSaved().contains("Made-up"), when)
            hub.crash()
            try await hub.start()
        }
        let sent = mac.traffic.snapshots.count
        mac.client.start()
        await until(seconds: 20) { mac.traffic.snapshots.count > sent && mac.traffic.isAnswered }
        XCTAssertEqual(mac.traffic.snapshots.last?.type, "snapshot_sync")
        try await assertHoldsWhatAFreshHubWould(hub, mac.load)
    }

    private func assertHoldsWhatAFreshHubWould(_ hub: RealHub, _ load: PhoneHubLoad) async throws {
        let (fresh, _) = try await connected(load)
        let held = try hub.saved().snapshot
        let whole = try fresh.saved().snapshot
        for key in Set(held.keys).union(whole.keys).sorted() {
            XCTAssertEqual(held[key] as? NSObject, whole[key] as? NSObject, "\(key) isn't what a whole snapshot gives")
        }
    }

    private func connected(_ load: PhoneHubLoad? = nil) async throws -> (RealHub, CountedMac) {
        let hub = try RealHub()
        addTeardownBlock { @MainActor in hub.end() }
        try await hub.start()
        let mac = try CountedMac(hub, load: load ?? PhoneHubLoad(threads: 200, messages: 8))
        addTeardownBlock { @MainActor in mac.client.stop() }
        mac.client.start()
        await until(seconds: 20) { mac.traffic.isAnswered }
        XCTAssertTrue(mac.traffic.isAnswered, "the first whole snapshot never reached the hub")
        return (hub, mac)
    }
}

@MainActor
final class RealHub {
    struct Saved {
        var snapshot: [String: Any]

        private var waiting: [String: Any]? { snapshot["waiting"] as? [String: Any] }
        private var rows: [[String: Any]] { waiting?["reports"] as? [[String: Any]] ?? [] }
        var reports: Int { rows.count }
        var allow: Any? { rows.first?["ask"] }
        var settled: [String]? { waiting?["settled"] as? [String] }
        var lockdown: [String: Any]? { waiting?["lockdown"] as? [String: Any] }
        func mayBeRead(_ thread: String) -> Bool? { (snapshot["listed"] as? [String: [String: Any]])?[thread]?["mayBeRead"] as? Bool }
        func title(of thread: String) -> String? { (snapshot["listed"] as? [String: [String: Any]])?[thread]?["title"] as? String }
        var syncedAt: Double? { snapshot["syncedAt"] as? Double }
        var threadsWithWords: [String] {
            let threads = snapshot["threads"] as? [String: [String: Any]] ?? [:]
            return threads.filter { ($0.value["messages"] as? [Any])?.isEmpty == false }.map(\.key).sorted()
        }
    }

    let token = "made-up-\(UUID().uuidString)"
    private(set) var port = 0
    private let folder: URL
    private let node: String
    private var file: URL { folder.appendingPathComponent("snapshot.json") }
    private var process: Process?

    init() throws {
        let places = ["/usr/local/bin/node", "/opt/homebrew/bin/node", "/usr/bin/node"]
        guard let node = places.first(where: FileManager.default.isExecutableFile(atPath:)) else { throw XCTSkip("Node.js isn't here") }
        self.node = node
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("shades-real-hub-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("\(token)\n".utf8).write(to: folder.appendingPathComponent("bridge-token"))
    }

    func start() async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: node)
        process.arguments = [
            PhoneHubScript.repo.appendingPathComponent("hub/bin/shades-hub.mjs").path,
            "--host", "127.0.0.1",
            "--port", "\(port)",
            "--state-dir", folder.path,
            "--t3-origin", "http://127.0.0.1:1",
            "--kittens-dir", folder.appendingPathComponent("no-kittens").path,
        ]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        self.process = process
        for try await line in output.fileHandleForReading.bytes.lines {
            port = try XCTUnwrap(line.split(separator: ":").last.flatMap { Int($0) })
            break
        }
    }

    func crash() {
        guard let process, process.isRunning else { return }
        kill(process.processIdentifier, SIGKILL)
        process.waitUntilExit()
    }

    func end() {
        crash()
        try? FileManager.default.removeItem(at: folder)
    }

    func saved() throws -> Saved {
        let snapshot = try JSONSerialization.jsonObject(with: Data(contentsOf: file))
        return Saved(snapshot: try XCTUnwrap(snapshot as? [String: Any]))
    }

    func everythingSaved() throws -> String {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey])?.compactMap { $0 as? URL } ?? []
        return try files.filter { try $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true }
            .map { String(decoding: try Data(contentsOf: $0), as: UTF8.self) }
            .joined(separator: "\n")
    }

    func lastWrite() throws -> String {
        let about = try FileManager.default.attributesOfItem(atPath: file.path)
        return "\(about[.systemFileNumber] ?? "") \((about[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)"
    }
}

@MainActor
final class CountedMac {
    var load: PhoneHubLoad
    let traffic = Traffic()
    private(set) var client: PhoneHubClient!

    init(_ hub: RealHub, load: PhoneHubLoad) throws {
        self.load = load
        let counted = self.traffic
        client = PhoneHubClient(
            settings: PhoneHubSettings(address: try XCTUnwrap(URL(string: "http://127.0.0.1:\(hub.port)"))),
            allowsLoopbackHTTP: true,
            readToken: { hub.token },
            respondHTTP: { _ in .status(200) },
            openSSE: { _, _, _ in PhoneStream() },
            buildAssets: { [] },
            buildAuth: { PhoneHubClient.AuthPayload(pairedHashes: [], vapidPrivateKey: "", vapidPublicKey: "", pushSubscriptions: []) },
            buildSnapshot: { [weak self] in self?.load.contents },
            applyReconcile: { _ in [] },
            makeSocket: { CountedSocket(PhoneHubClient.systemSocket(for: $0), counted) }
        )
        client.quickestRetry = 0.05
        client.slowestRetry = 0.2
        client.snapshotDebounce = 0.001
        client.snapshotMaxWait = 0.002
    }

    func syncs(_ change: (inout PhoneHubLoad) -> Void) async throws {
        change(&load)
        let sent = traffic.snapshots.count
        client.scheduleSnapshotSync()
        await until(seconds: 20) { traffic.snapshots.count > sent && traffic.isAnswered }
        XCTAssertEqual(traffic.snapshots.count, sent + 1)
        XCTAssertTrue(traffic.isAnswered)
    }
}

final class Traffic: @unchecked Sendable {
    struct Snapshot {
        var type: String
        var bytes: Int
    }

    private let lock = NSLock()
    private var sent: [Snapshot] = []
    private var awaited: String?

    var snapshots: [Snapshot] { lock.withLock { sent } }
    var isAnswered: Bool { lock.withLock { !sent.isEmpty && awaited == nil } }

    func sending(_ text: String) {
        lock.withLock {
            if let type = ["snapshot_sync", "snapshot_delta"].first(where: { text.contains("\"type\":\"\($0)\"") }) {
                sent.append(Snapshot(type: type, bytes: text.utf8.count))
                awaited = "its ping"
            } else if awaited != nil, let ts = Self.stamp(on: text, ofType: "ping") {
                awaited = ts
            }
        }
    }

    func heard(_ text: String) {
        lock.withLock {
            if let ts = Self.stamp(on: text, ofType: "pong"), ts == awaited { awaited = nil }
        }
    }

    private static func stamp(on text: String, ofType type: String) -> String? {
        guard text.utf8.count < 200, let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { return nil }
        return object["type"] as? String == type ? object["ts"] as? String : nil
    }
}

private final class CountedSocket: PhoneHubSocket, @unchecked Sendable {
    private let socket: PhoneHubSocket
    private let traffic: Traffic

    init(_ socket: PhoneHubSocket, _ traffic: Traffic) {
        self.socket = socket
        self.traffic = traffic
    }

    var httpStatusCode: Int? { socket.httpStatusCode }
    func resume() { socket.resume() }
    func close(code: URLSessionWebSocketTask.CloseCode) { socket.close(code: code) }

    func send(_ text: String, completion: @escaping @Sendable (Error?) -> Void) {
        traffic.sending(text)
        socket.send(text, completion: completion)
    }

    func receive(completion: @escaping @Sendable (Result<URLSessionWebSocketTask.Message, Error>) -> Void) {
        socket.receive { [traffic] result in
            if case .success(.string(let text)) = result { traffic.heard(text) }
            completion(result)
        }
    }
}
