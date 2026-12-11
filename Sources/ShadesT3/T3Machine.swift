import Foundation
import ShadesCore

enum T3Command: Sendable, Equatable {
    case issueSession(ttl: String, label: String, scopes: [String])
    case revokeSession(id: String)

    var arguments: [String] {
        switch self {
        case let .issueSession(ttl, label, scopes):
            return ["auth", "session", "issue", "--ttl", ttl, "--label", label, "--json"] + scopes.flatMap { ["--scope", $0] }
        case let .revokeSession(id):
            return ["auth", "session", "revoke", id]
        }
    }
}

struct T3Machine: Sendable {
    var origin: @Sendable () throws -> URL
    var run: @Sendable (T3Command) async throws -> Data
    var onlyEnvironment: String?
    var savedEnvironmentID: @Sendable () -> String?
    var scratchRoot: String?
    var probeTimeout: TimeInterval = 5
    var quickestRetry: Double = 0.2
    var slowestRetry: Double = 5
    var waitsAfterAFailedSignIn: TimeInterval = 0
    var scopes = T3Wire.scopes
    var renewsOverHTTPS = false
    var usesADueSignInUntilItEnds = false
    var serverWaits: ServerWaits?

    static func thisMac(home: URL) -> T3Machine {
        T3Machine(
            origin: {
                let file = home.appendingPathComponent("userdata/server-runtime.json")
                guard let data = try? Data(contentsOf: file),
                      let info = try? T3Wire.decoder().decode(T3Wire.RuntimeInfo.self, from: data),
                      let origin = URL(string: info.origin)
                else { throw T3Error.notRunning }
                return origin
            },
            run: { command in
                let tool = home.appendingPathComponent("bin/t3")
                guard FileManager.default.isExecutableFile(atPath: tool.path) else { throw T3Error.commandLineToolMissing }
                var environment = ProcessInfo.processInfo.environment
                environment["T3CODE_HOME"] = home.path
                do {
                    return try await Tool.output(of: tool, command.arguments, environment: environment, within: 30)
                } catch {
                    throw T3Error.signInFailed
                }
            },
            savedEnvironmentID: {
                let file = home.appendingPathComponent("userdata/environment-id")
                return (try? String(contentsOf: file, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
            },
            scratchRoot: home.appendingPathComponent("scratch", isDirectory: true).standardizedFileURL.path,
            scopes: T3Wire.scopes + [T3Wire.readsUsage]
        )
    }

    static func server(_ server: Server, ssh: URL = SecureShell.tool, takesPlainHTTPToThisMac: Bool = false) -> T3Machine {
        T3Machine(
            origin: {
                guard server.address.isSafeForASignIn || (takesPlainHTTPToThisMac && server.address.isPlainHTTPToThisMac) else { throw T3Error.serverAddressNotSecure }
                return server.address
            },
            run: { command in
                let arguments = try SecureShell.arguments(for: command, on: server.signInHost)
                do {
                    return try await Tool.output(of: ssh, arguments, environment: ProcessInfo.processInfo.environment, within: SecureShell.limit)
                } catch let failure as Tool.Failure {
                    throw failure.status == SecureShell.couldntConnect || failure.ranOutOfTime ? T3Error.serverOutOfReachBySSH : T3Error.serverSignInFailed
                }
            },
            onlyEnvironment: server.environmentID,
            savedEnvironmentID: { server.environmentID },
            scratchRoot: nil,
            probeTimeout: 4,
            slowestRetry: 30,
            waitsAfterAFailedSignIn: 6 * 60 * 60,
            scopes: T3Wire.scopes + [T3Wire.mintsSessions],
            renewsOverHTTPS: true,
            usesADueSignInUntilItEnds: true,
            serverWaits: .measured
        )
    }
}

enum SecureShell {
    static let tool = URL(fileURLWithPath: "/usr/bin/ssh")
    static let limit: TimeInterval = 20
    // Outside the repo: ssh exits 255 for its own failures, and with the remote command's status otherwise.
    static let couldntConnect: Int32 = 255
    private static let options = ["-o", "BatchMode=yes", "-o", "ConnectTimeout=5", "-T"]
    private static let remoteTool = #"PATH="$HOME/.local/bin:$HOME/.t3/bin:$PATH" t3"#

    static func arguments(for command: T3Command, on host: String) throws -> [String] {
        guard isPlainHostName(host) else { throw T3Error.serverSignInHostRefused }
        let words = try command.arguments.map { word -> String in
            guard isPlainWord(word) else { throw T3Error.signInFailed }
            return "'\(word)'"
        }
        return options + ["--", host, ([remoteTool] + words).joined(separator: " ")]
    }

    static func isPlainHostName(_ host: String) -> Bool {
        guard let first = host.unicodeScalars.first, host.count <= 253 else { return false }
        return isLetterOrDigit(first) && host.unicodeScalars.allSatisfy { isLetterOrDigit($0) || $0 == "." || $0 == "-" || $0 == "_" }
    }

    private static func isPlainWord(_ word: String) -> Bool {
        !word.isEmpty && word.unicodeScalars.allSatisfy { isLetterOrDigit($0) || " .:_-".unicodeScalars.contains($0) }
    }

    private static func isLetterOrDigit(_ scalar: Unicode.Scalar) -> Bool {
        ("a"..."z").contains(scalar) || ("A"..."Z").contains(scalar) || ("0"..."9").contains(scalar)
    }
}

public extension Server {
    var problem: T3Error? {
        if !address.isSafeForASignIn { return .serverAddressNotSecure }
        if !SecureShell.isPlainHostName(signInHost) { return .serverSignInHostRefused }
        return environmentID.isEmpty ? .wrongServer : nil
    }
}

extension URL {
    var isSafeForASignIn: Bool {
        scheme == "https" && host() != nil && user() == nil && password() == nil
    }

    var isPlainHTTPToThisMac: Bool {
        scheme == "http" && user() == nil && password() == nil && ["127.0.0.1", "localhost", "::1"].contains(host() ?? "")
    }
}

enum Tool {
    struct Failure: Error {
        var status: Int32
        var ranOutOfTime = false
    }

    static func output(of tool: URL, _ arguments: [String], environment: [String: String], within limit: TimeInterval) async throws -> Data {
        try await Task.detached {
            let process = Process()
            let output = Pipe()
            process.executableURL = tool
            process.arguments = arguments
            process.environment = environment
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            process.standardInput = FileHandle.nullDevice
            do { try process.run() } catch { throw Failure(status: -1) }
            let timeout = DispatchWorkItem { process.terminate() }
            DispatchQueue.global().asyncAfter(deadline: .now() + limit, execute: timeout)
            defer { timeout.cancel() }
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                throw Failure(status: process.terminationStatus, ranOutOfTime: process.terminationReason == .uncaughtSignal)
            }
            return data
        }.value
    }
}
