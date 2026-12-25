import CryptoKit
import Foundation
import Network
import ShadesCore

@MainActor
final class PhoneHubClient {
    enum Status: Equatable, Hashable, Sendable {
        case disconnected(String?)
        case connecting
        case connected
    }

    struct AuthPayload {
        var pairedHashes: [String]
        var vapidPrivateKey: String
        var vapidPublicKey: String
        var pushSubscriptions: [WebPush.Subscription]
    }

    struct AssetEntry {
        var path: String
        var type: String
        var body: Data
    }

    private final class RedirectRefusingDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }

    private final class URLSessionPhoneHubSocket: PhoneHubSocket, @unchecked Sendable {
        private let session: URLSession
        private let task: URLSessionWebSocketTask
        private let lock = NSLock()
        private var closed = false

        init(request: URLRequest, maxFrameBytes: Int) {
            let delegate = RedirectRefusingDelegate()
            let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
            let task = session.webSocketTask(with: request)
            task.maximumMessageSize = maxFrameBytes
            self.session = session
            self.task = task
        }

        deinit {
            close(code: .goingAway)
        }

        var httpStatusCode: Int? {
            (task.response as? HTTPURLResponse)?.statusCode
        }

        func resume() {
            task.resume()
        }

        func send(_ text: String, completion: @escaping @Sendable (Error?) -> Void) {
            task.send(.string(text), completionHandler: completion)
        }

        func receive(completion: @escaping @Sendable (Result<PhoneHubSocketMessage, Error>) -> Void) {
            task.receive { result in
                switch result {
                case .success(.string(let text)):
                    completion(.success(.string(text)))
                case .success(.data(let data)):
                    completion(.success(.data(data)))
                case .success:
                    completion(.success(.string("")))
                case .failure(let error):
                    completion(.failure(error))
                }
            }
        }

        func close(code: URLSessionWebSocketTask.CloseCode) {
            let shouldClose = lock.withLock { () -> Bool in
                if closed { return false }
                closed = true
                return true
            }
            guard shouldClose else { return }
            task.cancel(with: code, reason: nil)
            session.invalidateAndCancel()
        }
    }

    private final class SystemPhoneHubPathMonitor: PhoneHubPathMonitoring, @unchecked Sendable {
        private let queue = DispatchQueue(label: "dev.shades.phone-hub.path-monitor")
        private let lock = NSLock()
        private var monitor: NWPathMonitor?

        deinit {
            stop()
        }

        func start(onChange: @escaping @Sendable (PhoneHubNetworkPath) -> Void) {
            stop()
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { path in
                let interfaces = path.availableInterfaces.map(\.name).sorted()
                onChange(PhoneHubNetworkPath(isSatisfied: path.status == .satisfied, interfaces: interfaces))
            }
            lock.withLock { self.monitor = monitor }
            monitor.start(queue: queue)
        }

        func stop() {
            let current = lock.withLock { () -> NWPathMonitor? in
                let old = monitor
                monitor = nil
                return old
            }
            current?.cancel()
        }
    }

    static let maxFrameBytes = 80 * 1024 * 1024

    let settings: PhoneHubSettings
    let allowsLoopbackHTTP: Bool
    var quickestRetry: TimeInterval = 0.5 {
        didSet { lifecycle.quickestRetryMs = Self.milliseconds(quickestRetry) }
    }
    var slowestRetry: TimeInterval = 30 {
        didSet { lifecycle.slowestRetryMs = Self.milliseconds(slowestRetry) }
    }
    var wakeMaxRetry: TimeInterval = 2 {
        didSet { lifecycle.wakeMaxRetryMs = Self.milliseconds(wakeMaxRetry) }
    }
    var heartbeatInterval: TimeInterval = 10
    var heartbeatTimeout: TimeInterval = 25
    var snapshotDebounce: TimeInterval = 1.5
    var snapshotMaxWait: TimeInterval = 5.0

    var onStatusChange: ((Status) -> Void)?
    var readToken: () -> String?
    var respondHTTP: (PhoneServer.Request) -> PhoneServer.Response
    var openSSE: (String, String?, Bool) -> PhoneStream
    var buildAssets: () -> [AssetEntry]
    var buildAuth: () -> AuthPayload
    var buildSnapshot: () -> [String: Any]?
    var applyReconcile: ([[String: Any]]) -> [String]
    var now: () -> Date

    private(set) var status: Status = .disconnected(nil) {
        didSet {
            if status != oldValue { onStatusChange?(status) }
        }
    }

    private var lifecycle: PhoneHubLifecycle
    private let makeSocket: (URLRequest) -> PhoneHubSocket
    private let pathMonitor: PhoneHubPathMonitoring
    private var sockets: [Int: PhoneHubSocket] = [:]
    private var earlyFrames: [[String: Any]] = []
    private var pendingEffects: [PhoneHubLifecycle.Effect] = []
    private var isApplyingEffects = false
    private var verifyTask: Task<Void, Never>?
    private var retryTask: Task<Void, Never>?
    private var heartbeatTask: Task<Void, Never>?
    private var snapshotTask: Task<Void, Never>?
    private var snapshotDeadline: SuspendingClock.Instant?
    private var lastSnapshotDigest: Data?
    private var lastFrameAt = Date()
    private var bridgeStreams: [String: PhoneStream] = [:]
    private var httpTasks: [String: Task<Void, Never>] = [:]
    private var onForgotten: (() -> Void)?
    private var forgettingID: String?

    init(
        settings: PhoneHubSettings,
        allowsLoopbackHTTP: Bool = false,
        readToken: @escaping () -> String?,
        respondHTTP: @escaping (PhoneServer.Request) -> PhoneServer.Response,
        openSSE: @escaping (String, String?, Bool) -> PhoneStream,
        buildAssets: @escaping () -> [AssetEntry],
        buildAuth: @escaping () -> AuthPayload,
        buildSnapshot: @escaping () -> [String: Any]?,
        applyReconcile: @escaping ([[String: Any]]) -> [String],
        now: @escaping () -> Date = Date.init,
        makeSocket: ((URLRequest) -> PhoneHubSocket)? = nil,
        pathMonitor: PhoneHubPathMonitoring? = nil
    ) {
        self.settings = settings
        self.allowsLoopbackHTTP = allowsLoopbackHTTP
        self.readToken = readToken
        self.respondHTTP = respondHTTP
        self.openSSE = openSSE
        self.buildAssets = buildAssets
        self.buildAuth = buildAuth
        self.buildSnapshot = buildSnapshot
        self.applyReconcile = applyReconcile
        self.now = now
        self.lifecycle = PhoneHubLifecycle(
            quickestRetryMs: Self.milliseconds(quickestRetry),
            slowestRetryMs: Self.milliseconds(slowestRetry),
            wakeMaxRetryMs: Self.milliseconds(wakeMaxRetry)
        )
        self.makeSocket = makeSocket ?? { request in
            URLSessionPhoneHubSocket(request: request, maxFrameBytes: Self.maxFrameBytes)
        }
        self.pathMonitor = pathMonitor ?? SystemPhoneHubPathMonitor()
    }

    var isConnected: Bool { status == .connected }
    var lastNetworkPath: PhoneHubNetworkPath? { lifecycle.lastNetworkPath }

    private var activeSocket: PhoneHubSocket? {
        guard let gen = lifecycle.activeGeneration else { return nil }
        return sockets[gen]
    }

    func start() {
        guard lifecycle.isStopped else { return }
        guard settings.bridgeURL(allowsLoopbackHTTP: allowsLoopbackHTTP) != nil else {
            status = .disconnected("Hub address must use https.")
            return
        }
        pathMonitor.start { [weak self] path in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.networkPathChanged(path)
                }
            }
        }
        apply(lifecycle.start())
    }

    func startForgettingPhones(then onForgotten: @escaping () -> Void) {
        self.onForgotten = onForgotten
        start()
    }

    // Outside the repo: URLSession can say a frame was sent and then drop it when its session is cancelled, so only the hub's answer to a ping sent after it says the hub has it.
    private func askToForgetPhones(on socket: PhoneHubSocket) {
        let id = UUID().uuidString
        forgettingID = id
        sendJSON(Self.noPhones, on: socket)
        sendJSON(["type": "ping", "ts": id], on: socket)
    }

    private static let noPhones: [String: Any] = ["type": "auth_sync", "pairedHashes": [], "pushSubscriptions": []]

    func stop(sendingSleep: Bool = false, forgettingPhones: Bool = false) {
        let activeForFinal: PhoneHubSocket? = if let gen = lifecycle.activeGeneration {
            sockets.removeValue(forKey: gen)
        } else {
            nil
        }
        pathMonitor.stop()
        apply(lifecycle.stop(deferClosingActive: activeForFinal != nil))
        for (_, socket) in sockets {
            socket.close(code: .normalClosure)
        }
        sockets.removeAll()
        earlyFrames.removeAll()
        snapshotDeadline = nil
        lastSnapshotDigest = nil

        let lastWords: [String: Any]? = if forgettingPhones {
            Self.noPhones
        } else if sendingSleep {
            ["type": "mac_sleeping"]
        } else {
            nil
        }
        if let socket = activeForFinal, let lastWords {
            let text = encodeJSON(lastWords)
            let timeout = Task {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard !Task.isCancelled else { return }
                socket.close(code: .normalClosure)
            }
            socket.send(text) { _ in
                timeout.cancel()
                socket.close(code: .normalClosure)
            }
        } else {
            activeForFinal?.close(code: .normalClosure)
        }
    }

    func willSleep() {
        if snapshotTask != nil {
            syncSnapshot(force: false)
        }
        apply(lifecycle.willSleep())
    }

    func didWake() {
        apply(lifecycle.didWake())
    }

    func networkPathChanged(_ path: PhoneHubNetworkPath) {
        apply(lifecycle.networkPathChanged(path))
    }

    func syncAuthNow() {
        guard let socket = activeSocket else { return }
        let auth = buildAuth()
        let subscriptions: [[String: String]] = auth.pushSubscriptions.map {
            ["endpoint": $0.endpoint, "p256dh": $0.p256dh, "auth": $0.auth]
        }
        sendJSON([
            "type": "auth_sync",
            "pairedHashes": auth.pairedHashes,
            "vapidPrivateKey": auth.vapidPrivateKey,
            "vapidPublicKey": auth.vapidPublicKey,
            "pushSubscriptions": subscriptions,
        ], on: socket)
    }

    func syncAssetsNow() {
        guard let socket = activeSocket else { return }
        let entries: [[String: Any]] = buildAssets().map { entry in
            [
                "path": entry.path,
                "type": entry.type,
                "bodyBase64": entry.body.base64EncodedString(),
            ]
        }
        guard !entries.isEmpty else { return }
        sendJSON(["type": "assets_sync", "assets": entries], on: socket)
    }

    func scheduleSnapshotSync() {
        guard activeSocket != nil else { return }
        let currentNow = SuspendingClock.now
        let maxWait = max(snapshotMaxWait, snapshotDebounce)
        let deadline = snapshotDeadline ?? currentNow.advanced(by: .seconds(maxWait))
        snapshotDeadline = deadline
        let remaining = currentNow.duration(to: deadline)
        if remaining <= .zero {
            syncSnapshot(force: false)
            return
        }
        let delay = min(Duration.seconds(max(snapshotDebounce, 0)), remaining)
        snapshotTask?.cancel()
        snapshotTask = Task { [weak self] in
            if delay > .zero {
                try? await Task.sleep(for: delay)
            }
            guard !Task.isCancelled else { return }
            self?.syncSnapshot(force: false)
        }
    }

    func syncSnapshotNow() {
        syncSnapshot(force: true)
    }

    private func syncSnapshot(force: Bool) {
        snapshotTask?.cancel()
        snapshotTask = nil
        snapshotDeadline = nil
        guard let socket = activeSocket else { return }
        autoreleasepool {
            guard let snapshot = buildSnapshot() else { return }
            guard let encoded = encodeSnapshotFrame(snapshot, force: force) else { return }
            lastSnapshotDigest = encoded.digest
            socket.send(encoded.frame) { _ in }
        }
    }

    private func encodeSnapshotFrame(_ snapshot: [String: Any], force: Bool) -> (frame: String, digest: Data)? {
        var comparable = snapshot
        let syncedAt = comparable.removeValue(forKey: "syncedAt")
        guard JSONSerialization.isValidJSONObject(comparable),
              let contentData = try? JSONSerialization.data(withJSONObject: comparable, options: [.sortedKeys])
        else { return nil }
        let digest = Data(SHA256.hash(data: contentData))
        if !force, digest == lastSnapshotDigest { return nil }

        var payload = Data(#"{"type":"snapshot_sync","snapshot":"#.utf8)
        if let syncedAt {
            let stamped = ["syncedAt": syncedAt]
            guard JSONSerialization.isValidJSONObject(stamped),
                  let syncedAtData = try? JSONSerialization.data(withJSONObject: stamped)
            else { return nil }
            if contentData.count == 2 {
                payload.append(syncedAtData)
            } else {
                payload.append(syncedAtData.dropLast())
                payload.append(UInt8(ascii: ","))
                payload.append(contentData.dropFirst())
            }
        } else {
            payload.append(contentData)
        }
        payload.append(UInt8(ascii: "}"))
        return (String(decoding: payload, as: UTF8.self), digest)
    }

    private func apply(_ effects: [PhoneHubLifecycle.Effect]) {
        pendingEffects.append(contentsOf: effects)
        guard !isApplyingEffects else { return }
        isApplyingEffects = true
        defer { isApplyingEffects = false }
        while !pendingEffects.isEmpty {
            let effect = pendingEffects.removeFirst()
            execute(effect)
        }
    }

    private func execute(_ effect: PhoneHubLifecycle.Effect) {
        switch effect {
        case .openSocket(let gen):
            openSocket(generation: gen)
        case .closeSocket(let gen, let reason):
            if let socket = sockets.removeValue(forKey: gen) {
                let closeCode: URLSessionWebSocketTask.CloseCode = reason == .normal ? .normalClosure : .goingAway
                socket.close(code: closeCode)
            }
        case .startVerifyTimer(let gen):
            startVerifyTimer(generation: gen)
        case .cancelVerifyTimer:
            verifyTask?.cancel()
            verifyTask = nil
        case .startHeartbeat(let gen):
            startHeartbeat(generation: gen)
        case .cancelHeartbeat:
            heartbeatTask?.cancel()
            heartbeatTask = nil
        case .scheduleRetry(let delayMs):
            scheduleRetry(delayMs: delayMs)
        case .cancelRetry:
            retryTask?.cancel()
            retryTask = nil
        case .sendSleeping(let gen):
            if let socket = sockets[gen] {
                sendJSON(["type": "mac_sleeping"], on: socket)
            }
        case .syncAwake(let gen):
            guard lifecycle.activeGeneration == gen, let socket = sockets[gen] else { return }
            lastFrameAt = now()
            lastSnapshotDigest = nil
            if onForgotten != nil { return askToForgetPhones(on: socket) }
            sendJSON(["type": "mac_awake"], on: socket)
            syncAssetsNow()
            syncAuthNow()
            syncSnapshotNow()
        case .clearLiveSessions:
            snapshotTask?.cancel()
            snapshotTask = nil
            snapshotDeadline = nil
            lastSnapshotDigest = nil
            earlyFrames.removeAll()
            closeAllStreams()
            cancelAllHTTPTasks()
        case .setStatus(let next):
            status = next
        }
    }

    // Outside the repo: URLSession only reports WebSocket handshake success or HTTP rejection once the first frame exchange runs, and its async send/receive continuations can hang forever across sleep or cancel.
    private func openSocket(generation gen: Int) {
        guard case .handshaking(gen) = lifecycle.phase else { return }
        guard let bridgeURL = settings.bridgeURL(allowsLoopbackHTTP: allowsLoopbackHTTP) else {
            apply(lifecycle.invalidAddress(generation: gen, reason: "Hub address must use https."))
            return
        }
        guard let token = readToken(), !token.isEmpty else {
            apply(lifecycle.attemptFailed(generation: gen, reason: "Missing bridge token."))
            return
        }

        var request = URLRequest(url: bridgeURL)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let socket = makeSocket(request)
        sockets[gen] = socket
        earlyFrames.removeAll()
        socket.resume()

        let pingText = encodeJSON(["type": "ping", "ts": millis(now())])
        socket.send(pingText) { [weak self] error in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.handleVerifySend(generation: gen, socket: socket, error: error)
                }
            }
        }
    }

    private func handleVerifySend(generation gen: Int, socket: PhoneHubSocket, error: Error?) {
        guard case .handshaking(gen) = lifecycle.phase, sockets[gen] === socket else { return }
        if let error {
            let reason = socket.httpStatusCode == 401 ? "Bridge token was rejected." : error.localizedDescription
            apply(lifecycle.attemptFailed(generation: gen, reason: reason))
            return
        }
        apply(lifecycle.verifySendSucceeded(generation: gen))
        receiveNext(generation: gen, socket: socket)
    }

    private func receiveNext(generation gen: Int, socket: PhoneHubSocket) {
        guard sockets[gen] === socket, isReceiving(generation: gen) else { return }
        socket.receive { [weak self] result in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.handleReceive(generation: gen, socket: socket, result: result)
                }
            }
        }
    }

    private func handleReceive(generation gen: Int, socket: PhoneHubSocket, result: Result<PhoneHubSocketMessage, Error>) {
        guard sockets[gen] === socket, isReceiving(generation: gen) else { return }
        switch result {
        case .failure(let error):
            let reason = socket.httpStatusCode == 401 ? "Bridge token was rejected." : error.localizedDescription
            apply(lifecycle.attemptFailed(generation: gen, reason: reason))
        case .success(let message):
            lastFrameAt = now()
            let text: String
            switch message {
            case .string(let s): text = s
            case .data(let d): text = String(decoding: d, as: UTF8.self)
            }
            let parsed = parseJSON(text)
            switch lifecycle.phase {
            case .awaitingPong(gen):
                if let object = parsed {
                    if object["type"] as? String == "pong" {
                        let buffered = earlyFrames
                        earlyFrames.removeAll()
                        apply(lifecycle.pongReceived(generation: gen))
                        for frame in buffered where lifecycle.activeGeneration == gen {
                            handleFrame(frame, on: socket, generation: gen)
                        }
                    } else {
                        earlyFrames.append(object)
                    }
                }
                receiveNext(generation: gen, socket: socket)
            case .connected(gen):
                if let object = parsed {
                    handleFrame(object, on: socket, generation: gen)
                }
                receiveNext(generation: gen, socket: socket)
            case .sleeping(holdingGeneration: gen):
                if let object = parsed, object["type"] as? String == "ping" {
                    let ts = object["ts"] ?? millis(now())
                    sendJSON(["type": "pong", "ts": ts], on: socket)
                }
                receiveNext(generation: gen, socket: socket)
            default:
                break
            }
        }
    }

    private func isReceiving(generation gen: Int) -> Bool {
        switch lifecycle.phase {
        case .awaitingPong(gen), .connected(gen), .sleeping(holdingGeneration: gen):
            return true
        default:
            return false
        }
    }

    private func startVerifyTimer(generation gen: Int) {
        verifyTask?.cancel()
        guard case .handshaking(gen) = lifecycle.phase else { return }
        let timeoutSeconds = max(heartbeatTimeout, 0.05)
        verifyTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            self.verifyTask = nil
            self.apply(self.lifecycle.attemptFailed(generation: gen, reason: "Connection timed out."))
        }
    }

    private func scheduleRetry(delayMs: Int) {
        retryTask?.cancel()
        guard case .waitingToRetry = lifecycle.phase else { return }
        retryTask = Task { [weak self] in
            if delayMs > 0 {
                try? await Task.sleep(nanoseconds: UInt64(delayMs) * 1_000_000)
            }
            guard let self, !Task.isCancelled else { return }
            self.retryTask = nil
            self.apply(self.lifecycle.retryTimerFired())
        }
    }

    private func startHeartbeat(generation gen: Int) {
        heartbeatTask?.cancel()
        guard lifecycle.activeGeneration == gen else { return }
        heartbeatTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                let interval = max(self.heartbeatInterval, 0.05)
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                guard !Task.isCancelled, self.lifecycle.activeGeneration == gen, let socket = self.sockets[gen] else { return }
                if self.now().timeIntervalSince(self.lastFrameAt) > self.heartbeatTimeout {
                    self.apply(self.lifecycle.attemptFailed(generation: gen, reason: "Heartbeat timed out."))
                    return
                }
                self.sendJSON(["type": "ping", "ts": self.millis(self.now())], on: socket)
            }
        }
    }

    private func handleFrame(_ msg: [String: Any], on socket: PhoneHubSocket, generation gen: Int) {
        guard let type = msg["type"] as? String else { return }
        switch type {
        case "ping":
            let ts = msg["ts"] ?? millis(now())
            sendJSON(["type": "pong", "ts": ts], on: socket)
        case "pong":
            guard let forgettingID, msg["ts"] as? String == forgettingID, let onForgotten else { return }
            self.forgettingID = nil
            self.onForgotten = nil
            stop()
            onForgotten()
        case "http_req":
            handleHTTPRequest(msg, on: socket, generation: gen)
        case "sse_open":
            handleSSEOpen(msg, on: socket, generation: gen)
        case "sse_close":
            if let id = msg["id"] as? String, let stream = bridgeStreams.removeValue(forKey: id) {
                stream.close()
            }
        case "reconcile":
            if let actions = msg["actions"] as? [[String: Any]], !actions.isEmpty {
                let ids = applyReconcile(actions)
                if !ids.isEmpty {
                    sendJSON(["type": "reconcile_ack", "ids": ids], on: socket)
                }
                scheduleSnapshotSync()
            }
        default:
            break
        }
    }

    private func handleHTTPRequest(_ msg: [String: Any], on socket: PhoneHubSocket, generation gen: Int) {
        guard let id = msg["id"] as? String,
              let method = msg["method"] as? String,
              let path = msg["path"] as? String
        else { return }
        let query = msg["query"] as? [String: String] ?? [:]
        let rawHeaders = msg["headers"] as? [String: String] ?? [:]
        var headers: [String: String] = [:]
        for (k, v) in rawHeaders { headers[k.lowercased()] = v }
        let bodyBase64 = msg["bodyBase64"] as? String ?? ""
        let body = bodyBase64.isEmpty ? Data() : (Data(base64Encoded: bodyBase64) ?? Data())
        let request = PhoneServer.Request(method: method, path: path, query: query, headers: headers, body: body)
        let response = respondHTTP(request)
        switch response {
        case .async(let produce):
            httpTasks[id]?.cancel()
            httpTasks[id] = Task { @MainActor [weak self] in
                let resolved = await produce()
                guard let self, !Task.isCancelled else { return }
                self.httpTasks[id] = nil
                guard self.lifecycle.activeGeneration == gen, self.sockets[gen] === socket else { return }
                self.sendHTTPResponse(id: id, response: resolved, on: socket)
            }
        default:
            sendHTTPResponse(id: id, response: response, on: socket)
        }
    }

    private func sendHTTPResponse(id: String, response: PhoneServer.Response, on socket: PhoneHubSocket) {
        let status: Int
        var headers: [String: String] = [:]
        let body: Data
        switch response {
        case .full(let code, let type, let data):
            status = code
            headers["Content-Type"] = type
            body = data
        case .asset(let asset):
            status = 200
            headers["Content-Type"] = asset.type
            headers["ETag"] = asset.etag
            headers["Cache-Control"] = "no-cache"
            body = asset.body
        case .download(let code, let type, let data, let safeFilename):
            status = code
            headers["Content-Type"] = type
            headers["Content-Disposition"] = "attachment; filename=\"\(safeFilename)\""
            headers["X-Content-Type-Options"] = "nosniff"
            headers["Content-Security-Policy"] = "default-src 'none'; sandbox"
            body = data
        case .stream, .async:
            status = 500
            headers["Content-Type"] = "text/plain; charset=utf-8"
            body = Data()
        }
        sendJSON([
            "type": "http_res",
            "id": id,
            "status": status,
            "headers": headers,
            "bodyBase64": body.isEmpty ? "" : body.base64EncodedString(),
        ], on: socket)
    }

    private func handleSSEOpen(_ msg: [String: Any], on socket: PhoneHubSocket, generation gen: Int) {
        guard let id = msg["id"] as? String else { return }
        let key = msg["key"] as? String ?? PhonePlace.home
        let page = msg["page"] as? String
        if let existing = bridgeStreams.removeValue(forKey: id) {
            existing.close()
        }
        let stream = openSSE(key, page, msg["proof"] as? Bool ?? true)
        bridgeStreams[id] = stream
        stream.attach(
            sink: { [weak self] data in
                guard let self, self.lifecycle.activeGeneration == gen, self.sockets[gen] === socket, self.bridgeStreams[id] === stream else { return }
                self.sendJSON(["type": "sse_event", "id": id, "data": data], on: socket)
            },
            onEnd: { [weak self] in
                guard let self else { return }
                let wasTracked = self.bridgeStreams[id] === stream
                if wasTracked {
                    self.bridgeStreams.removeValue(forKey: id)
                    if self.lifecycle.activeGeneration == gen, self.sockets[gen] === socket {
                        self.sendJSON(["type": "sse_end", "id": id], on: socket)
                    }
                }
            }
        )
    }

    private func closeAllStreams() {
        let streams = Array(bridgeStreams.values)
        bridgeStreams.removeAll()
        for stream in streams {
            stream.close()
        }
    }

    private func cancelAllHTTPTasks() {
        let tasks = Array(httpTasks.values)
        httpTasks.removeAll()
        for task in tasks {
            task.cancel()
        }
    }

    private func sendJSON(_ object: [String: Any], on socket: PhoneHubSocket) {
        let text = encodeJSON(object)
        socket.send(text) { _ in }
    }

    private func encodeJSON(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else {
            return "{}"
        }
        return String(decoding: data, as: UTF8.self)
    }

    private func parseJSON(_ text: String) -> [String: Any]? {
        guard let data = text.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return parsed
    }

    private func millis(_ date: Date) -> Double {
        (date.timeIntervalSince1970 * 1000).rounded()
    }

    private static func milliseconds(_ seconds: TimeInterval) -> Int {
        Int((max(seconds, 0) * 1000).rounded())
    }
}
