import CryptoKit
import Network
import ShadesCore
@testable import ShadesT3
import XCTest

final class LocalT3: @unchecked Sendable {
    struct Asked { var method: String; var path: String; var authorization: String?; var body: String }
    private let lock = NSLock()
    private var _asked: [Asked] = []
    private var connections: [NWConnection] = []
    private var listener: NWListener!
    private let queue = DispatchQueue(label: "local-t3")
    private(set) var port: UInt16 = 0
    var answer: (Asked) -> (Int, [String: String], String)
    var pongs = Int.max
    var asked: [Asked] { lock.withLock { _asked } }

    init(answer: @escaping (Asked) -> (Int, [String: String], String)) async throws {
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

    var origin: String { "http://127.0.0.1:\(port)" }
    func drop() { lock.withLock { connections }.forEach { $0.cancel() } }
    func stop() { listener.cancel(); lock.withLock { connections }.forEach { $0.cancel() } }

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
                return self.frames(connection, 0)
            }
            let head = (["HTTP/1.1 \(status) X", "Content-Type: application/json", "Content-Length: \(text.utf8.count)", "Connection: close"] + extra.map { "\($0): \($1)" }).joined(separator: "\r\n")
            connection.send(content: Data((head + "\r\n\r\n" + text).utf8), completion: .contentProcessed { _ in connection.cancel() })
        }
    }

    private func frames(_ connection: NWConnection, _ count: Int) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, _, error in
            guard let self, data != nil, error == nil else { return }
            if count < self.pongs {
                let pong = Data(#"{"_tag":"Pong"}"#.utf8)
                connection.send(content: Data([0x82, UInt8(pong.count)]) + pong, completion: .contentProcessed { _ in })
            }
            self.frames(connection, count + 1)
        }
    }
}

