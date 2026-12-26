import CryptoKit
import Foundation
import Network

public final class LocalT3: @unchecked Sendable {
    public struct Asked {
        public var method: String
        public var path: String
        public var authorization: String?
        public var body: String

        public init(method: String, path: String, authorization: String?, body: String) {
            self.method = method
            self.path = path
            self.authorization = authorization
            self.body = body
        }
    }

    private let lock = NSLock()
    private var _asked: [Asked] = []
    private var connections: [NWConnection] = []
    private var listener: NWListener!
    private let queue = DispatchQueue(label: "local-t3")
    public private(set) var port: UInt16 = 0
    public var answer: (Asked) -> (Int, [String: String], String)
    public var reply: ((String) -> String?)?
    public var holds: (Asked) -> Bool = { _ in false }
    private var held: [() -> Void] = []
    public var asked: [Asked] { lock.withLock { _asked } }
    public var holding: Int { lock.withLock { held.count } }

    public func letGo() {
        let answers = lock.withLock {
            defer { held = [] }
            return held
        }
        queue.sync { answers.forEach { $0() } }
    }

    public init(answer: @escaping (Asked) -> (Int, [String: String], String)) async throws {
        self.answer = answer
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] in self?.take($0) }
        port = await withCheckedContinuation { done in
            listener.stateUpdateHandler = { state in
                if case .ready = state { done.resume(returning: listener.port!.rawValue); listener.stateUpdateHandler = nil }
                if case .failed = state { done.resume(returning: 0); listener.stateUpdateHandler = nil }
            }
            listener.start(queue: queue)
        }
    }

    public var origin: String { "http://127.0.0.1:\(port)" }
    public func drop() { lock.withLock { connections }.forEach { $0.cancel() } }
    public func stop() { listener.cancel(); lock.withLock { connections }.forEach { $0.cancel() } }

    public static func rpc(_ handle: @escaping (_ frame: String, _ request: [String: Any], _ id: String, _ tag: String) -> String?) -> (String) -> String? {
        { frame in
            if frame.contains("Ping") { return #"{"_tag":"Pong"}"# }
            guard let request = try? JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [String: Any],
                  let id = request["id"] as? String,
                  let tag = request["tag"] as? String
            else { return nil }
            return handle(frame, request, id, tag)
        }
    }

    public func push(_ text: String) {
        let bytes = Data(text.utf8)
        let packet = Self.head(of: bytes.count) + bytes
        for connection in lock.withLock({ connections }) {
            connection.send(content: packet, completion: .contentProcessed { _ in })
        }
    }

    private static func head(of length: Int) -> Data {
        if length < 126 { return Data([0x82, UInt8(length)]) }
        if length <= Int(UInt16.max) { return Data([0x82, 126, UInt8(length >> 8), UInt8(length & 255)]) }
        return Data([0x82, 127]) + withUnsafeBytes(of: UInt64(length).bigEndian) { Data($0) }
    }

    private func take(_ connection: NWConnection) {
        lock.withLock { connections.append(connection) }
        connection.start(queue: queue)
        http(connection, Data())
    }

    private func http(_ connection: NWConnection, _ held: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, _, error in
            guard let self, let data, error == nil else { return }
            let all = held + data
            guard let split = all.range(of: Data("\r\n\r\n".utf8)) else { return self.http(connection, all) }
            let lines = String(decoding: all[..<split.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
            var headers: [String: String] = [:]
            for line in lines.dropFirst() {
                let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                if parts.count == 2 { headers[parts[0].lowercased()] = parts[1] }
            }
            let body = all[split.upperBound...]
            if body.count < Int(headers["content-length"] ?? "0")! { return self.http(connection, all) }
            let first = lines[0].split(separator: " ")
            let request = Asked(method: String(first[0]), path: String(first[1].split(separator: "?")[0]), authorization: headers["authorization"], body: String(decoding: body, as: UTF8.self))
            self.lock.withLock { self._asked.append(request) }
            let (status, extra, text) = self.answer(request)
            if status == 200, let key = headers["sec-websocket-key"] {
                let accept = Data(Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))).base64EncodedString()
                connection.send(content: Data("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(accept)\r\n\r\n".utf8), completion: .contentProcessed { _ in })
                return self.frames(connection)
            }
            let hasType = extra.keys.contains { $0.lowercased() == "content-type" }
            let base = hasType
                ? ["HTTP/1.1 \(status) X", "Content-Length: \(text.utf8.count)", "Connection: close"]
                : ["HTTP/1.1 \(status) X", "Content-Type: application/json", "Content-Length: \(text.utf8.count)", "Connection: close"]
            let head = (base + extra.map { "\($0): \($1)" }).joined(separator: "\r\n")
            let respond = { connection.send(content: Data((head + "\r\n\r\n" + text).utf8), completion: .contentProcessed { _ in connection.cancel() }) }
            if self.holds(request) {
                self.lock.withLock { self.held.append(respond) }
            } else {
                respond()
            }
        }
    }

    private static func unmasked(_ data: [UInt8]) -> [String] {
        var found: [String] = []
        var at = 0
        while at + 6 <= data.count {
            var length = Int(data[at + 1] & 127)
            var start = at + 2
            if length == 126 { length = Int(data[at + 2]) << 8 | Int(data[at + 3]); start = at + 4 }
            guard start + 4 + length <= data.count else { break }
            let mask = Array(data[start..<start + 4])
            found.append(String(decoding: (0..<length).map { data[start + 4 + $0] ^ mask[$0 % 4] }, as: UTF8.self))
            at = start + 4 + length
        }
        return found
    }

    private func frames(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, _, error in
            guard let self, let data, error == nil else { return }
            if let reply = self.reply {
                for frame in Self.unmasked([UInt8](data)) {
                    guard let text = reply(frame) else { continue }
                    let bytes = Data(text.utf8)
                    connection.send(content: Self.head(of: bytes.count) + bytes, completion: .contentProcessed { _ in })
                }
            }
            self.frames(connection)
        }
    }
}
