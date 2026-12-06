import Foundation
import ShadesCore

@MainActor
final class PhoneHubClient {
    enum Status: Equatable, Sendable {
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

    static let maxFrameBytes = 80 * 1024 * 1024

    let settings: PhoneHubSettings
    let allowsLoopbackHTTP: Bool
    var quickestRetry: TimeInterval = 0.5
    var slowestRetry: TimeInterval = 30
    var heartbeatInterval: TimeInterval = 10
    var heartbeatTimeout: TimeInterval = 25
    var snapshotDebounce: TimeInterval = 1.0

    var onStatusChange: ((Status) -> Void)?
    var readToken: () -> String?
    var respondHTTP: (PhoneServer.Request) -> PhoneServer.Response
    var openSSE: (String, String?) -> PhoneStream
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

    private var session: URLSession?
    private let delegate = RedirectRefusingDelegate()
    private var runner: Task<Void, Never>?
    private var retryDelay: Task<Void, Never>?
    private var heartbeatTask: Task<Void, Never>?
    private var snapshotTask: Task<Void, Never>?
    private var connectingSocket: URLSessionWebSocketTask?
    private var activeSocket: URLSessionWebSocketTask?
    private var lastFrameAt = Date()
    private var isStopped = false
    private var isSleeping = false
    private var bridgeStreams: [String: PhoneStream] = [:]
    private var httpTasks: [String: Task<Void, Never>] = [:]

    init(
        settings: PhoneHubSettings,
        allowsLoopbackHTTP: Bool = false,
        readToken: @escaping () -> String?,
        respondHTTP: @escaping (PhoneServer.Request) -> PhoneServer.Response,
        openSSE: @escaping (String, String?) -> PhoneStream,
        buildAssets: @escaping () -> [AssetEntry],
        buildAuth: @escaping () -> AuthPayload,
        buildSnapshot: @escaping () -> [String: Any]?,
        applyReconcile: @escaping ([[String: Any]]) -> [String],
        now: @escaping () -> Date = Date.init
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
        session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
    }

    var isConnected: Bool { status == .connected }

    func start() {
        guard runner == nil else { return }
        isStopped = false
        runner = Task { [weak self] in await self?.run() }
    }

    func stop(revokingAuth: Bool = false, sendingSleep: Bool = false) {
        isStopped = true
        let socket = activeSocket
        let connecting = connectingSocket
        let closingSession = session
        activeSocket = nil
        connectingSocket = nil
        session = nil
        snapshotTask?.cancel()
        snapshotTask = nil
        heartbeatTask?.cancel()
        heartbeatTask = nil
        retryDelay?.cancel()
        retryDelay = nil
        runner?.cancel()
        runner = nil
        closeAllStreams()
        cancelAllHTTPTasks()
        connecting?.cancel(with: .normalClosure, reason: nil)
        status = .disconnected(nil)

        let finalFrame: [String: Any]? = if revokingAuth {
            [
                "type": "auth_sync",
                "pairedHashes": [],
                "pushSubscriptions": [],
            ]
        } else if sendingSleep {
            ["type": "mac_sleeping"]
        } else {
            nil
        }

        if let socket, let finalFrame {
            let text = encodeJSON(finalFrame)
            Task {
                let timeout = Task {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    guard !Task.isCancelled else { return }
                    socket.cancel(with: .normalClosure, reason: nil)
                }
                try? await socket.send(.string(text))
                timeout.cancel()
                socket.cancel(with: .normalClosure, reason: nil)
                closingSession?.invalidateAndCancel()
            }
        } else {
            socket?.cancel(with: .normalClosure, reason: nil)
            closingSession?.invalidateAndCancel()
        }
    }

    func willSleep() {
        if snapshotTask != nil {
            syncSnapshotNow()
        }
        isSleeping = true
        if let socket = activeSocket {
            sendJSON(["type": "mac_sleeping"], on: socket)
        }
        closeAllStreams()
        cancelAllHTTPTasks()
    }

    func didWake() {
        isSleeping = false
        if let socket = activeSocket {
            sendJSON(["type": "mac_awake"], on: socket)
            syncAuthNow()
            syncSnapshotNow()
        } else {
            connectingSocket?.cancel(with: .goingAway, reason: nil)
            retryDelay?.cancel()
        }
    }

    func syncAuthNow() {
        guard let socket = activeSocket, !isStopped else { return }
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
        guard let socket = activeSocket, !isStopped else { return }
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
        guard activeSocket != nil, !isStopped, !isSleeping else { return }
        snapshotTask?.cancel()
        let delay = snapshotDebounce
        snapshotTask = Task { [weak self] in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
            guard !Task.isCancelled else { return }
            self?.syncSnapshotNow()
        }
    }

    func syncSnapshotNow() {
        snapshotTask?.cancel()
        snapshotTask = nil
        guard let socket = activeSocket, !isStopped, !isSleeping else { return }
        guard let snapshot = buildSnapshot() else { return }
        sendJSON(["type": "snapshot_sync", "snapshot": snapshot], on: socket)
    }

    private func run() async {
        var delay = quickestRetry

        while !Task.isCancelled && !isStopped {
            guard let bridgeURL = settings.bridgeURL(allowsLoopbackHTTP: allowsLoopbackHTTP) else {
                status = .disconnected("Hub address must use https.")
                return
            }
            guard let token = readToken(), !token.isEmpty else {
                status = .disconnected("Missing bridge token.")
                await waitBeforeRetrying(delay)
                delay = min(delay * 2, slowestRetry)
                continue
            }

            status = .connecting
            var request = URLRequest(url: bridgeURL)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let activeSession = session ?? URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
            session = activeSession
            let socket = activeSession.webSocketTask(with: request)
            socket.maximumMessageSize = Self.maxFrameBytes
            connectingSocket = socket
            socket.resume()

            do {
                let earlyFrames = try await verifyOpen(socket)
                if connectingSocket === socket { connectingSocket = nil }
                delay = quickestRetry
                didConnect(socket)
                for frame in earlyFrames {
                    handleFrame(frame, on: socket)
                }
                let heartbeat = Task<Void, Never> { [weak self] in await self?.runHeartbeat(socket) }
                heartbeatTask = heartbeat
                defer {
                    heartbeat.cancel()
                    if heartbeatTask == heartbeat { heartbeatTask = nil }
                }
                try await pump(socket)
                didDisconnect(socket, reason: nil)
            } catch {
                if connectingSocket === socket { connectingSocket = nil }
                let code = (socket.response as? HTTPURLResponse)?.statusCode
                let reason = code == 401 ? "Bridge token was rejected." : error.localizedDescription
                socket.cancel(with: .goingAway, reason: nil)
                didDisconnect(socket, reason: reason)
            }

            if Task.isCancelled || isStopped { return }
            await waitBeforeRetrying(delay)
            delay = min(delay * 2, slowestRetry)
        }
    }

    // Outside the repo: URLSession only reports WebSocket handshake success or HTTP rejection once the first frame exchange runs.
    private func verifyOpen(_ socket: URLSessionWebSocketTask) async throws -> [[String: Any]] {
        let timeoutSeconds = max(heartbeatTimeout, 0.05)
        let timeout = Task<Void, Never> {
            try? await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            socket.cancel(with: .goingAway, reason: nil)
        }
        defer { timeout.cancel() }
        let pingText = encodeJSON(["type": "ping", "ts": millis(now())])
        try await socket.send(.string(pingText))
        var earlyFrames: [[String: Any]] = []
        while true {
            let message = try await socket.receive()
            lastFrameAt = now()
            let text: String
            switch message {
            case .string(let s): text = s
            case .data(let d): text = String(decoding: d, as: UTF8.self)
            @unknown default: continue
            }
            guard let object = parseJSON(text) else { continue }
            if object["type"] as? String == "pong" {
                return earlyFrames
            }
            earlyFrames.append(object)
        }
    }

    private func didConnect(_ socket: URLSessionWebSocketTask) {
        activeSocket = socket
        lastFrameAt = now()
        status = .connected
        syncAssetsNow()
        syncAuthNow()
        if isSleeping {
            sendJSON(["type": "mac_sleeping"], on: socket)
        } else {
            syncSnapshotNow()
        }
    }

    private func didDisconnect(_ socket: URLSessionWebSocketTask, reason: String?) {
        if activeSocket === socket {
            activeSocket = nil
        }
        snapshotTask?.cancel()
        snapshotTask = nil
        closeAllStreams()
        cancelAllHTTPTasks()
        if !isStopped {
            status = .disconnected(reason)
        }
    }

    private func waitBeforeRetrying(_ delay: TimeInterval) async {
        let wait = Task<Void, Never> {
            try? await Task.sleep(nanoseconds: UInt64(max(delay, 0) * 1_000_000_000))
        }
        retryDelay = wait
        await wait.value
        retryDelay = nil
    }

    private func runHeartbeat(_ socket: URLSessionWebSocketTask) async {
        while !Task.isCancelled && !isStopped {
            try? await Task.sleep(nanoseconds: UInt64(max(heartbeatInterval, 0.05) * 1_000_000_000))
            guard !Task.isCancelled, !isStopped, activeSocket === socket else { return }
            if now().timeIntervalSince(lastFrameAt) > heartbeatTimeout {
                socket.cancel(with: .goingAway, reason: nil)
                return
            }
            sendJSON(["type": "ping", "ts": millis(now())], on: socket)
        }
    }

    private func pump(_ socket: URLSessionWebSocketTask) async throws {
        while !Task.isCancelled && !isStopped {
            let message = try await socket.receive()
            lastFrameAt = now()
            let text: String
            switch message {
            case .string(let s): text = s
            case .data(let d): text = String(decoding: d, as: UTF8.self)
            @unknown default: continue
            }
            if let object = parseJSON(text) {
                handleFrame(object, on: socket)
            }
        }
    }

    private func handleFrame(_ msg: [String: Any], on socket: URLSessionWebSocketTask) {
        guard let type = msg["type"] as? String else { return }
        switch type {
        case "ping":
            let ts = msg["ts"] ?? millis(now())
            sendJSON(["type": "pong", "ts": ts], on: socket)
        case "pong":
            break
        case "http_req":
            handleHTTPRequest(msg, on: socket)
        case "sse_open":
            handleSSEOpen(msg, on: socket)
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

    private func handleHTTPRequest(_ msg: [String: Any], on socket: URLSessionWebSocketTask) {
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
                guard self.activeSocket === socket else { return }
                self.sendHTTPResponse(id: id, response: resolved, on: socket)
            }
        default:
            sendHTTPResponse(id: id, response: response, on: socket)
        }
    }

    private func sendHTTPResponse(id: String, response: PhoneServer.Response, on socket: URLSessionWebSocketTask) {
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

    private func handleSSEOpen(_ msg: [String: Any], on socket: URLSessionWebSocketTask) {
        guard let id = msg["id"] as? String else { return }
        let key = msg["key"] as? String ?? PhonePlace.home
        let page = msg["page"] as? String
        if let existing = bridgeStreams.removeValue(forKey: id) {
            existing.close()
        }
        let stream = openSSE(key, page)
        bridgeStreams[id] = stream
        stream.attach(
            sink: { [weak self] data in
                guard let self, self.activeSocket === socket, self.bridgeStreams[id] === stream else { return }
                self.sendJSON(["type": "sse_event", "id": id, "data": data], on: socket)
            },
            onEnd: { [weak self] in
                guard let self else { return }
                let wasTracked = self.bridgeStreams[id] === stream
                if wasTracked {
                    self.bridgeStreams.removeValue(forKey: id)
                    if self.activeSocket === socket {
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

    private func sendJSON(_ object: [String: Any], on socket: URLSessionWebSocketTask) {
        let text = encodeJSON(object)
        socket.send(.string(text)) { _ in }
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
}
