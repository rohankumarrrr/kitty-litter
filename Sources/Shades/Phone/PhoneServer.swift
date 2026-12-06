import CryptoKit
import Foundation
import Network
import ShadesCore

@MainActor
final class PhoneServer {
    struct StaticAsset {
        let type: String
        let body: Data
        let gzipped: Data?
        let etag: String

        init(type: String, body: Data) {
            self.type = type
            self.body = body
            self.gzipped = body.count > 1024 && type.hasPrefix("text/") ? Gzip.whole(body) : nil
            let digest = SHA256.hash(data: body)
            self.etag = "\"\(digest.prefix(8).map { String(format: "%02x", $0) }.joined())\""
        }
    }

    struct Request {
        var method: String
        var path: String
        var query: [String: String]
        var headers: [String: String]
        var body: Data
        var keepAlive: Bool = false

        var takesGzip: Bool {
            headers["accept-encoding"]?.split(separator: ",").contains { coding in
                let parts = coding.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                return parts.first == "gzip" && !parts.dropFirst().contains { $0.hasPrefix("q=") && Double($0.dropFirst(2)) == 0 }
            } == true
        }
    }

    enum Response {
        case full(status: Int, type: String, body: Data)
        case asset(StaticAsset)
        case download(status: Int, type: String, body: Data, safeFilename: String)
        case stream(PhoneStream)
        case async(@MainActor () async -> Response)

        static func download(status: Int, type: String, body: Data, filename: String, kind: WorkspaceFileKind) -> Response {
            .download(status: status, type: type, body: body, safeFilename: WorkspaceFile.safeAttachmentName(filename, kind: kind))
        }

        static func status(_ status: Int) -> Response {
            .full(status: status, type: "text/plain; charset=utf-8", body: Data())
        }

        static func json(_ value: some Encodable, status: Int = 200) -> Response {
            .full(status: status, type: "application/json", body: (try? JSONEncoder().encode(value)) ?? Data())
        }
    }

    private enum Parsed {
        case incomplete
        case bad
        case request(Request, consumed: Int)
    }

    private static let biggestRequest = 64 * 1024
    static let biggestFile = AgentAttachment.maxFileBytes + 64 * 1024
    static let biggestVoice = 10 * 1024 * 1024
    private static let requestChunk = 16 * 1024
    private static let fileChunk = 256 * 1024
    private static let fileRequest = Data("POST /file ".utf8)
    private static let voiceRequest = Data("POST /voice ".utf8)
    private static let mostConnections = 32
    private nonisolated static let requestSeconds: TimeInterval = 10
    private nonisolated static let fileSeconds: TimeInterval = 180

    private let requestTimeout: TimeInterval
    private let fileTimeout: TimeInterval
    var respond: (Request) -> Response = { _ in .status(404) }
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var streaming: Set<ObjectIdentifier> = []
    private var sendingFiles: Set<ObjectIdentifier> = []
    private var pendingTasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var idleGenerations: [ObjectIdentifier: UInt64] = [:]

    init(requestTimeout: TimeInterval = PhoneServer.requestSeconds, fileTimeout: TimeInterval = PhoneServer.fileSeconds) {
        self.requestTimeout = requestTimeout
        self.fileTimeout = fileTimeout
    }
    private var starting: CheckedContinuation<UInt16, Error>?

    func start(port: UInt16) async throws -> UInt16 {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: port) ?? .any)
        parameters.allowLocalEndpointReuse = true
        let listener = try NWListener(using: parameters)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in
            MainActor.assumeIsolated { self?.accept(connection) }
        }
        return try await withCheckedThrowingContinuation { continuation in
            starting = continuation
            listener.stateUpdateHandler = { [weak self] state in
                MainActor.assumeIsolated {
                    guard let self, let starting = self.starting else { return }
                    switch state {
                    case .ready:
                        starting.resume(returning: listener.port?.rawValue ?? port)
                    case .failed(let error), .waiting(let error):
                        listener.cancel()
                        starting.resume(throwing: error)
                    case .cancelled:
                        starting.resume(throwing: CancellationError())
                    default:
                        return
                    }
                    self.starting = nil
                }
            }
            listener.start(queue: .main)
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        pendingTasks.values.forEach { $0.cancel() }
        pendingTasks = [:]
        connections.values.forEach { $0.cancel() }
        connections = [:]
        idleGenerations = [:]
    }

    private func accept(_ connection: NWConnection) {
        guard connections.count < Self.mostConnections else { return connection.cancel() }
        let id = ObjectIdentifier(connection)
        connections[id] = connection
        idleGenerations[id] = 0
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                MainActor.assumeIsolated {
                    self?.connections[id] = nil
                    self?.streaming.remove(id)
                    self?.sendingFiles.remove(id)
                    self?.idleGenerations[id] = nil
                    self?.pendingTasks.removeValue(forKey: id)?.cancel()
                }
            default:
                break
            }
        }
        connection.start(queue: .main)
        read(connection, Data())
        scheduleIdleTimeout(on: connection, after: requestTimeout) { [weak self] in
            self?.sendingFiles.contains(id) != true && self?.pendingTasks[id] == nil
        }
    }

    private func bumpGeneration(for id: ObjectIdentifier) -> UInt64 {
        let next = (idleGenerations[id] ?? 0) &+ 1
        idleGenerations[id] = next
        return next
    }

    private func scheduleIdleTimeout(on connection: NWConnection, after seconds: TimeInterval, unless: @escaping () -> Bool = { true }) {
        let id = ObjectIdentifier(connection)
        let generation = bumpGeneration(for: id)
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self, weak connection] in
            MainActor.assumeIsolated {
                guard let self, let connection, self.connections[id] != nil, self.idleGenerations[id] == generation, !self.streaming.contains(id), unless() else { return }
                connection.cancel()
            }
        }
    }

    private func read(_ connection: NWConnection, _ buffer: Data) {
        if !buffer.isEmpty {
            let isFile = buffer.starts(with: Self.fileRequest)
            let isVoice = buffer.starts(with: Self.voiceRequest)
            let limit = isFile ? Self.biggestFile : (isVoice ? Self.biggestVoice : Self.biggestRequest)
            guard buffer.count <= limit else { return send(.status(413), for: nil, remaining: Data(), on: connection) }
            switch Self.parse(buffer) {
            case .request(let request, let consumed):
                let remaining = consumed < buffer.count ? Data(buffer[(buffer.startIndex + consumed)...]) : Data()
                answer(request, remaining: remaining, on: connection)
                return
            case .bad:
                send(.status(400), for: nil, remaining: Data(), on: connection)
                return
            case .incomplete:
                break
            }
        }
        let chunkSize = buffer.starts(with: Self.fileRequest) || buffer.starts(with: Self.voiceRequest) ? Self.fileChunk : Self.requestChunk
        connection.receive(minimumIncompleteLength: 1, maximumLength: chunkSize) { [weak self] data, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                if data == nil, buffer.isEmpty, isComplete || error != nil {
                    connection.cancel()
                    return
                }
                var buffer = buffer
                if let data { buffer.append(data) }
                let isFile = buffer.starts(with: Self.fileRequest)
                let isVoice = buffer.starts(with: Self.voiceRequest)
                if isFile || isVoice, self.sendingFiles.insert(ObjectIdentifier(connection)).inserted {
                    self.scheduleIdleTimeout(on: connection, after: self.fileTimeout)
                }
                let limit = isFile ? Self.biggestFile : (isVoice ? Self.biggestVoice : Self.biggestRequest)
                guard buffer.count <= limit else { return self.send(.status(413), for: nil, remaining: Data(), on: connection) }
                switch Self.parse(buffer) {
                case .request(let request, let consumed):
                    let remaining = consumed < buffer.count ? Data(buffer[(buffer.startIndex + consumed)...]) : Data()
                    self.answer(request, remaining: remaining, on: connection)
                case .bad:
                    self.send(.status(400), for: nil, remaining: Data(), on: connection)
                case .incomplete where isComplete || error != nil:
                    connection.cancel()
                case .incomplete:
                    self.read(connection, buffer)
                }
            }
        }
    }

    private func answer(_ request: Request, remaining: Data, on connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        _ = bumpGeneration(for: id)
        switch respond(request) {
        case .stream(let stream):
            streaming.insert(id)
            stream.attach(connection, gzip: request.takesGzip)
        case .async(let produce):
            if sendingFiles.insert(id).inserted {
                scheduleIdleTimeout(on: connection, after: fileTimeout)
            }
            pendingTasks[id] = Task { @MainActor [weak self, weak connection] in
                let response = await produce()
                guard !Task.isCancelled, let self, let connection, self.connections[id] != nil else { return }
                self.pendingTasks[id] = nil
                self.send(response, for: request, remaining: remaining, on: connection)
            }
        case let response:
            send(response, for: request, remaining: remaining, on: connection)
        }
    }

    private func send(_ response: Response, for request: Request?, remaining: Data, on connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        let gzip = request?.takesGzip == true
        let keepAlive = request?.keepAlive == true
        switch response {
        case .asset(let asset):
            let matched = Self.matchesETag(request?.headers["if-none-match"], asset.etag)
            let connectionHeader = keepAlive ? "Connection: keep-alive\r\nKeep-Alive: timeout=\(Int(requestTimeout))\r\n\r\n" : "Connection: close\r\n\r\n"
            let payload: Data
            if matched {
                let head = "HTTP/1.1 304 Not Modified\r\nETag: \(asset.etag)\r\nCache-Control: no-cache\r\nVary: Accept-Encoding\r\n" + Self.securityHeaders + connectionHeader
                payload = Data(head.utf8)
            } else {
                let packed = gzip ? asset.gzipped : nil
                let body = packed ?? asset.body
                var head = "HTTP/1.1 200 OK\r\n"
                if packed != nil { head += "Content-Encoding: gzip\r\n" }
                head += "Content-Type: \(asset.type)\r\nContent-Length: \(body.count)\r\nETag: \(asset.etag)\r\nCache-Control: no-cache\r\nVary: Accept-Encoding\r\n"
                head += Self.securityHeaders + connectionHeader
                payload = Data(head.utf8) + body
            }
            finishSend(payload, keepAlive: keepAlive, remaining: remaining, on: connection, id: id)
        case .full(let status, let type, var body):
            let canKeepAlive = keepAlive && status != 400 && status != 413
            var head = "HTTP/1.1 \(status) \(Self.reason(status))\r\n"
            if gzip, body.count > 1024, type.hasPrefix("text/") {
                body = Gzip.whole(body)
                head += "Content-Encoding: gzip\r\n"
            }
            head += "Content-Type: \(type)\r\nContent-Length: \(body.count)\r\n"
            head += Self.commonHeaders
            head += canKeepAlive ? "Connection: keep-alive\r\nKeep-Alive: timeout=\(Int(requestTimeout))\r\n\r\n" : "Connection: close\r\n\r\n"
            finishSend(Data(head.utf8) + body, keepAlive: canKeepAlive, remaining: remaining, on: connection, id: id)
        case .download(let status, let type, let body, let safe):
            if sendingFiles.insert(id).inserted {
                scheduleIdleTimeout(on: connection, after: fileTimeout)
            }
            var head = "HTTP/1.1 \(status) \(Self.reason(status))\r\n"
            head += "Content-Type: \(type)\r\n"
            head += "Content-Length: \(body.count)\r\n"
            head += "Content-Disposition: attachment; filename=\"\(safe)\"\r\n"
            head += Self.baseHeaders
            head += "Content-Security-Policy: default-src 'none'; sandbox\r\n"
            head += "Connection: close\r\n\r\n"
            connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
        case .stream, .async:
            connection.cancel()
        }
    }

    private func finishSend(_ payload: Data, keepAlive: Bool, remaining: Data, on connection: NWConnection, id: ObjectIdentifier) {
        if keepAlive {
            connection.send(content: payload, completion: .contentProcessed { [weak self, weak connection] error in
                MainActor.assumeIsolated {
                    guard let self, let connection, error == nil, self.connections[id] != nil else {
                        connection?.cancel()
                        return
                    }
                    self.sendingFiles.remove(id)
                    self.scheduleIdleTimeout(on: connection, after: self.requestTimeout) { [weak self] in
                        self?.sendingFiles.contains(id) != true && self?.pendingTasks[id] == nil
                    }
                    self.read(connection, remaining)
                }
            })
        } else {
            connection.send(content: payload, completion: .contentProcessed { _ in connection.cancel() })
        }
    }

    private static func matchesETag(_ header: String?, _ etag: String) -> Bool {
        guard let header, !header.isEmpty else { return false }
        for part in header.split(separator: ",") {
            let trimmed = part.trimmingCharacters(in: .whitespaces)
            if trimmed == "*" || trimmed == etag || trimmed == "W/\(etag)" { return true }
        }
        return false
    }

    private static let baseSecurityHeaders = """
        X-Content-Type-Options: nosniff\r
        Referrer-Policy: no-referrer\r
        X-Frame-Options: DENY\r

        """

    private static let cspHeader = """
        Content-Security-Policy: default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; img-src 'self' data:; media-src blob:; manifest-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'\r

        """

    private static let securityHeaders = baseSecurityHeaders + cspHeader

    private static let baseHeaders = "Cache-Control: no-store\r\n" + baseSecurityHeaders

    static let commonHeaders = baseHeaders + cspHeader

    private static func reason(_ status: Int) -> String {
        switch status {
        case 200: return "OK"
        case 304: return "Not Modified"
        case 400: return "Bad Request"
        case 401: return "Unauthorized"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 405: return "Method Not Allowed"
        case 409: return "Conflict"
        case 413: return "Payload Too Large"
        case 429: return "Too Many Requests"
        case 500: return "Internal Server Error"
        case 503: return "Service Unavailable"
        case 504: return "Gateway Timeout"
        default: return "Error"
        }
    }

    private static func parse(_ buffer: Data) -> Parsed {
        guard let end = buffer.range(of: Data("\r\n\r\n".utf8)) else { return .incomplete }
        let lines = String(decoding: buffer[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let start = lines[0].split(separator: " ")
        guard start.count == 3, start[2].hasPrefix("HTTP/1.") else { return .bad }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { return .bad }
            let name = line[..<colon].lowercased()
            if name == "content-length", headers[name] != nil { return .bad }
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        guard headers["transfer-encoding"] == nil else { return .bad }
        let length = headers["content-length"].map { Int($0) } ?? 0
        guard let length, length >= 0 else { return .bad }
        let body = buffer[end.upperBound...]
        guard body.count >= length else { return .incomplete }
        guard let target = URLComponents(string: String(start[1])) else { return .bad }
        let query = (target.queryItems ?? []).reduce(into: [String: String]()) { $0[$1.name] = $1.value ?? "" }
        let connectionTokens = headers["connection"]?.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? []
        let keepAlive = start[2] == "HTTP/1.1" ? !connectionTokens.contains("close") : connectionTokens.contains("keep-alive")
        let consumed = end.upperBound - buffer.startIndex + length
        return .request(Request(method: String(start[0]), path: target.path, query: query, headers: headers, body: Data(body.prefix(length)), keepAlive: keepAlive), consumed: consumed)
    }
}

@MainActor
final class PhoneStream {
    private static let pingSeconds: UInt64 = 10

    var onClose: (() -> Void)?
    private var connection: NWConnection?
    private var sink: ((String) -> Void)?
    private var sinkEnded: (() -> Void)?
    private var gzip: Gzip?
    private var waiting: [[Data]] = []
    private var isClosed = false
    private var pings: Task<Void, Never>?
    private var nudge: Task<Void, Never>?

    fileprivate func attach(_ connection: NWConnection, gzip: Bool) {
        guard !isClosed else { return connection.cancel() }
        self.connection = connection
        self.gzip = gzip ? Gzip() : nil
        let packed = gzip ? "Content-Encoding: gzip\r\n" : ""
        let head = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\n\(packed)Transfer-Encoding: chunked\r\n" + PhoneServer.commonHeaders + "\r\n"
        connection.send(content: Data(head.utf8), completion: .idempotent)
        let queued = waiting
        waiting = []
        queued.forEach(writeSSE)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1024) { [weak self] _, _, _, _ in
            MainActor.assumeIsolated { self?.close() }
        }
        pings = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: Self.pingSeconds * 1_000_000_000)
                self?.ping()
            }
        }
    }

    func attach(sink: @escaping (String) -> Void, onEnd: @escaping () -> Void) {
        guard !isClosed else {
            onEnd()
            return
        }
        self.sink = sink
        self.sinkEnded = onEnd
        let queued = waiting
        waiting = []
        for parts in queued {
            sink(Self.joined(parts))
        }
    }

    func send(_ parts: [Data]) {
        guard !isClosed, !parts.isEmpty else { return }
        if let sink {
            sink(Self.joined(parts))
        } else if connection != nil {
            writeSSE(parts)
        } else {
            waiting.append(parts)
        }
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        pings?.cancel()
        nudge?.cancel()
        let last = gzip.map { Self.chunk($0.finished()) } ?? Data()
        connection?.send(content: last + Data("0\r\n\r\n".utf8), completion: .contentProcessed { [connection] _ in connection?.cancel() })
        let endSink = sinkEnded
        sink = nil
        sinkEnded = nil
        endSink?()
        onClose?()
        onClose = nil
    }

    private func writeSSE(_ parts: [Data]) {
        var event = parts
        event[0] = Data("data: ".utf8) + event[0]
        event[event.count - 1] += Data("\n\n".utf8)
        write(event)
    }

    private static func joined(_ parts: [Data]) -> String {
        String(decoding: parts.reduce(Data(), +), as: UTF8.self)
    }

    private func write(_ parts: [Data]) {
        write(gzip.map { $0.packed(parts) } ?? parts.reduce(Data(), +))
        // Outside the repo: WebKit can hold back the end of a long gzipped event until more of the stream comes.
        guard gzip != nil else { return }
        nudge?.cancel()
        nudge = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 25_000_000)
            guard !Task.isCancelled else { return }
            self?.ping()
        }
    }

    private func ping() {
        let ping = Data(": ping\n\n".utf8)
        write(gzip.map { $0.flushed(ping) } ?? ping)
    }

    private func write(_ bytes: Data) {
        guard let connection, !isClosed else { return }
        let chunk = Self.chunk(bytes)
        connection.send(content: chunk, completion: .contentProcessed { [weak self] error in
            guard error != nil else { return }
            MainActor.assumeIsolated { self?.close() }
        })
    }

    private static func chunk(_ data: Data) -> Data {
        Data("\(String(data.count, radix: 16))\r\n".utf8) + data + Data("\r\n".utf8)
    }
}
