import Foundation
import ShadesCore

enum T3Wire {
    static let protocolVersion = 2
    static let protocolQueryItem = URLQueryItem(name: "orchestrationProtocol", value: "2")
    static let scopes = ["orchestration:read", "orchestration:operate", "filesystem:read"]
    static let mintsSessions = "access:write"
    static let readsUsage = "diagnostics:read"

    enum Route {
        static let environment = "/.well-known/t3/environment"
        static let session = "/api/auth/session"
        static let pairingToken = "/api/auth/pairing-token"
        static let token = "/oauth/token"
        static let revokeClient = "/api/auth/clients/revoke"
        static let socket = "/ws"
    }

    enum Method {
        static let launchThread = "orchestration.launchThread"
        static let dispatchCommand = "orchestration.dispatchCommand"
        static let subscribeShell = "orchestration.subscribeShell"
        static let subscribeThread = "orchestration.subscribeThread"
        static let getTurnItem = "orchestration.getTurnItem"
        static let getThreadProjection = "orchestration.getThreadProjection"
        static let searchThreads = "orchestration.searchThreads"
        static let ensureScratch = "projects.ensureScratch"
        static let mutateProject = "projects.mutate"
        static let readFile = "projects.readFile"
        static let createUploadURL = "attachments.createUploadUrl"
        static let createAssetURL = "assets.createUrl"
        static let subscribeScheduledTasks = "scheduledTasks.subscribe"
        static let serverGetConfig = "server.getConfig"
        static let serverGetUsageSummary = "server.getUsageSummary"
        static let setScheduledTaskEnabled = "scheduledTasks.setEnabled"
        static let runScheduledTaskNow = "scheduledTasks.runNow"
    }

    static func threadLink(environmentID: String, threadID: String) -> URL? {
        URL(string: "t3code://threads/\(encodeComponent(environmentID))/\(encodeComponent(threadID))")
    }

    static let maxImageBytes = AgentAttachment.maxImageBytes
    static let maxFileBytes = AgentAttachment.maxFileBytes
    static let imageTypes = AgentAttachment.imageTypes

    static func attachmentKind(for mimeType: String) -> String {
        imageTypes.contains(mimeType.lowercased()) ? "image" : "file"
    }

    // Outside the repo: T3 builds its IDs with JavaScript's encodeURIComponent.
    static func encodeComponent(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: componentCharacters) ?? text
    }

    private static let componentCharacters = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()"
    )

    static func approvalItemID(requestID: String) -> String {
        "turn-item:runtime-request:\(encodeComponent(requestID))"
    }

    static func userMessageItemID(messageID: String) -> String {
        "turn-item:message:\(encodeComponent(messageID))"
    }

    static func providerItemID(_ ref: TurnItem.NativeRef) -> String {
        "turn-item:provider:\(encodeComponent(ref.driver)):native-item:\(encodeComponent(ref.nativeId))"
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            if let date = parseDate(text) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not a date"))
        }
        return decoder
    }

    static func parseDate(_ text: String) -> Date? {
        (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
            ?? (try? Date(text, strategy: Date.ISO8601FormatStyle()))
    }

    static func encode(_ value: some Encodable) -> Data {
        (try? JSONEncoder().encode(value)) ?? Data("{}".utf8)
    }

    struct Lossy<Value: Decodable>: Decodable {
        let value: Value?
        init(from decoder: Decoder) { value = try? Value(from: decoder) }
        init(_ value: Value) { self.value = value }
    }

    struct Ignored: Decodable, Equatable {}

    struct RuntimeInfo: Decodable {
        let origin: String
    }

    struct Environment: Decodable {
        let environmentId: String
        let serverVersion: String
        let orchestrationProtocolVersion: Int?

        var isCompatible: Bool { orchestrationProtocolVersion == protocolVersion }

        // Outside the repo: T3 0.1.13 renamed Antigravity's effort option from thinking_level to thought_level.
        var antigravityEffortOptionID: String? {
            guard let numbers = Self.versionNumbers(serverVersion) else { return nil }
            return numbers.lexicographicallyPrecedes([0, 1, 13]) ? "thinking_level" : "thought_level"
        }

        private static func versionNumbers(_ version: String) -> [Int]? {
            let parts = version.split(separator: ".")
            guard !parts.isEmpty else { return nil }
            var numbers: [Int] = []
            for part in parts {
                let digits = part.prefix(while: \.isNumber)
                guard let number = Int(digits) else { return nil }
                numbers.append(number)
            }
            return numbers
        }
    }

    struct SessionState: Decodable {
        let authenticated: Bool
        let scopes: [String]?
        let permissions: [String]?
        let expiresAt: Date?

        func grants(_ wanted: [String]) -> Bool {
            authenticated && Set(permissions ?? scopes ?? []).isSuperset(of: wanted)
        }
    }

    struct PairingRequest: Encodable {
        let label: String
        let scopes: [String]
    }

    struct PairingCredential: Decodable {
        let credential: String
    }

    struct AccessToken: Decodable {
        let access_token: String
        let expires_in: Double
    }

    struct RevokeClient: Encodable {
        let sessionId: String
    }

    struct SessionClaims: Decodable {
        let sid: String
        let kind: String
    }

    // Outside the repo: T3 writes a session token as its claims in base64url, a dot, then a signature.
    static func sessionID(inToken token: String) -> String? {
        guard let payload = token.split(separator: ".").first else { return nil }
        var base64 = payload.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard let claims = Data(base64Encoded: base64) else { return nil }
        guard let read = try? JSONDecoder().decode(SessionClaims.self, from: claims), read.kind == "session" else { return nil }
        return read.sid
    }

    static func tokenExchange(credential: String, scopes: [String], label: String) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let fields = [
            ("grant_type", "urn:ietf:params:oauth:grant-type:token-exchange"),
            ("subject_token", credential),
            ("subject_token_type", "urn:t3:params:oauth:token-type:environment-bootstrap"),
            ("requested_token_type", "urn:ietf:params:oauth:token-type:access_token"),
            ("scope", scopes.joined(separator: " ")),
            ("client_label", label),
            ("client_device_type", "bot"),
        ]
        return Data(fields.map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }.joined(separator: "&").utf8)
    }

    struct IssuedSession: Decodable {
        let sessionId: String
        let token: String
        let expiresAt: Date?
    }

    static func request(id: String, method: String, payload: Data) -> Data {
        var frame = Data(#"{"_tag":"Request","id":"#.utf8)
        frame.append(encode(id))
        frame.append(Data(#","tag":"#.utf8))
        frame.append(encode(method))
        frame.append(Data(#","payload":"#.utf8))
        frame.append(payload)
        frame.append(Data(#","headers":[]}"#.utf8))
        return frame
    }

    static func ack(requestID: String) -> Data { encode(Control(_tag: "Ack", requestId: requestID)) }
    static func interrupt(requestID: String) -> Data { encode(Control(_tag: "Interrupt", requestId: requestID)) }
    static let ping = Data(#"{"_tag":"Ping"}"#.utf8)

    private struct Control: Encodable {
        let _tag: String
        let requestId: String
    }

    struct FrameHeader: Decodable {
        let _tag: String
        let requestId: String?

        var isChunk: Bool { _tag == "Chunk" }
        var isExit: Bool { _tag == "Exit" }
    }

    // Outside the repo: T3 sends one frame at a time, but its serializer also allows a list.
    static func frames<Frame: Decodable>(_ type: Frame.Type, in data: Data) throws -> [Frame] {
        let decoder = decoder()
        if data.first == UInt8(ascii: "[") { return try decoder.decode([Frame].self, from: data) }
        return [try decoder.decode(Frame.self, from: data)]
    }

    static func frameHeaders(in data: Data) -> [FrameHeader]? {
        if let fast = fastSingleFrameHeader(in: data) { return [fast] }
        return try? frames(FrameHeader.self, in: data)
    }

    private static func fastSingleFrameHeader(in data: Data) -> FrameHeader? {
        data.withUnsafeBytes { raw -> FrameHeader? in
            let bytes = raw.bindMemory(to: UInt8.self)
            let count = bytes.count
            let limit = min(count, 256)
            var index = 0
            func skipWhitespace() {
                while index < limit {
                    let byte = bytes[index]
                    if byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D { index += 1 } else { break }
                }
            }
            func readPlainString() -> String? {
                guard index < limit, bytes[index] == UInt8(ascii: "\"") else { return nil }
                index += 1
                let start = index
                while index < limit {
                    let byte = bytes[index]
                    if byte == UInt8(ascii: "\\") { return nil }
                    if byte == UInt8(ascii: "\"") {
                        let slice = UnsafeBufferPointer(start: bytes.baseAddress?.advanced(by: start), count: index - start)
                        index += 1
                        return String(decoding: slice, as: UTF8.self)
                    }
                    index += 1
                }
                return nil
            }
            skipWhitespace()
            guard index < limit, bytes[index] == UInt8(ascii: "{") else { return nil }
            index += 1
            var tag: String?
            var requestId: String?
            while index < limit {
                skipWhitespace()
                guard let key = readPlainString() else { return nil }
                skipWhitespace()
                guard index < limit, bytes[index] == UInt8(ascii: ":") else { return nil }
                index += 1
                skipWhitespace()
                guard let value = readPlainString() else { return nil }
                if key == "_tag" { tag = value } else if key == "requestId" { requestId = value }
                if let tag, requestId != nil || tag == "Pong" {
                    return FrameHeader(_tag: tag, requestId: requestId)
                }
                skipWhitespace()
                guard index < limit, bytes[index] == UInt8(ascii: ",") else { return nil }
                index += 1
            }
            return nil
        }
    }

    struct ChunkFrame<Item: Decodable>: Decodable {
        let _tag: String
        let requestId: String?
        let values: [Lossy<Item>]?

        var items: [Item] { (values ?? []).compactMap(\.value) }
    }

    struct ExitFrame<Value: Decodable>: Decodable {
        let _tag: String
        let requestId: String?
        let exit: Exit<Value>?
    }

    struct Exit<Value: Decodable>: Decodable {
        let _tag: String
        let value: Value?
        let cause: [Cause]?

        var isSuccess: Bool { _tag == "Success" }
        var isInterruptOnly: Bool {
            guard let cause, !cause.isEmpty else { return false }
            return cause.allSatisfy { $0._tag == "Interrupt" }
        }
        var isProtocolMismatch: Bool {
            cause?.contains { cause in
                guard cause._tag == "Die", let defect = cause.defect?.value else { return false }
                return defect.hasPrefix("Unknown request tag") || defect.hasPrefix("Expected ")
            } ?? false
        }
        var failureMessage: String {
            cause?.lazy.compactMap(\.message).first ?? "T3 Code turned that down."
        }
    }

    struct Cause: Decodable {
        let _tag: String
        let error: CauseError?
        let defect: Lossy<String>?

        var message: String? {
            error?.detail ?? error?.message ?? error?._tag ?? defect?.value
        }
    }

    struct CauseError: Decodable {
        let _tag: String?
        let message: String?
        let detail: String?
    }

    struct Empty: Encodable {}

    struct ModelSelection: Codable, Equatable {
        struct Option: Codable, Equatable {
            enum Value: Codable, Equatable {
                case text(String), flag(Bool)

                init(from decoder: Decoder) throws {
                    let value = try decoder.singleValueContainer()
                    self = try (try? value.decode(Bool.self)).map(Value.flag) ?? .text(value.decode(String.self))
                }

                func encode(to encoder: Encoder) throws {
                    var container = encoder.singleValueContainer()
                    switch self {
                    case .text(let value): try container.encode(value)
                    case .flag(let value): try container.encode(value)
                    }
                }
            }

            let id: String
            let value: Value
        }
        let instanceId: String
        let model: String
        var options: [Option]?

        init(_ choice: ModelChoice, effortOptionID: String? = nil) {
            instanceId = choice.provider
            model = choice.model
            let optionID = effortOptionID ?? Self.defaultEffortOptionID(for: choice.provider)
            options = choice.effort.isEmpty ? nil : [Option(id: optionID, value: .text(choice.effort))]
        }

        static func defaultEffortOptionID(for provider: String) -> String {
            if provider.hasPrefix("codex") { return "reasoningEffort" }
            if provider == "antigravity" { return "thinking_level" }
            return "effort"
        }

        static func supportedEffortOptionID(in rejection: String) -> String? {
            guard let range = rejection.range(of: "supported options:", options: .caseInsensitive) else { return nil }
            let rest = rejection[range.upperBound...]
            return ["thought_level", "thinking_level", "reasoningEffort", "effort"].first { rest.contains($0) }
        }
    }

    struct ChatAttachment: Encodable {
        var type = "image"
        let id: String
        let name: String
        let mimeType: String
        let sizeBytes: Int
    }

    struct CreateUploadURL: Encodable {
        var type = "image"
        let name: String
        let mimeType: String
        let sizeBytes: Int
    }

    struct UploadTicket: Decodable {
        let attachmentId: String
        let relativeUrl: String
    }

    // Outside the repo: T3 looks up a thread's file itself and turns away any path that leads out of that folder.
    enum Asset: Encodable {
        case attachment(id: String)
        case workspaceFile(threadID: String, path: String)

        private enum Keys: String, CodingKey { case _tag, attachmentId, disposition, threadId, path }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: Keys.self)
            switch self {
            case .attachment(let id):
                try container.encode("attachment", forKey: ._tag)
                try container.encode(id, forKey: .attachmentId)
                try container.encode("inline", forKey: .disposition)
            case .workspaceFile(let threadID, let path):
                try container.encode("workspace-file", forKey: ._tag)
                try container.encode(threadID, forKey: .threadId)
                try container.encode(path, forKey: .path)
            }
        }
    }

    struct CreateAssetURL: Encodable {
        let resource: Asset
    }

    struct AssetURL: Decodable {
        let relativeUrl: String
    }

    struct ReadFile: Encodable {
        let cwd: String
        let relativePath: String
        var allowMissing = true
    }

    struct ReadFileResult: Decodable {
        let relativePath: String
        let contents: String
        let byteLength: Int
        let truncated: Bool
        let exists: Bool?
    }

    struct ScratchProject: Decodable {
        let projectId: String
    }

    struct CreateProject: Encodable {
        var type = "project.create"
        let commandId: String
        let projectId: String
        let title: String
        let workspaceRoot: String
    }

    struct Project: Decodable {
        let id: String
    }

    struct LaunchThread: Encodable {
        struct Workspace: Encodable { var type = "root" }
        struct Message: Encodable {
            let messageId: String
            let text: String
            let attachments: [ChatAttachment]
        }

        let commandId: String
        let threadId: String
        let projectId: String
        let title: String
        let generateTitle: Bool
        let modelSelection: ModelSelection
        let runtimeMode: String
        var interactionMode = "default"
        var workspaceStrategy = Workspace()
        let initialMessage: Message
    }

    struct LaunchResult: Decodable {
        let threadId: String
        let projection: Projection
        let sequence: Int?
    }

    struct DispatchResult: Decodable {
        let sequence: Int
    }

    struct DispatchMessage: Encodable {
        struct Mode: Encodable { var type = "start_immediately" }

        var type = "message.dispatch"
        var commandId: String
        let threadId: String
        let messageId: String
        let text: String
        let attachments: [ChatAttachment]
        var modelSelection: ModelSelection?
        var deliveryIntent: String?
        var manualContinuationOfRunId: String?
        var dispatchMode = Mode()
        var createdBy = "user"
        var creationSource = "web"
    }

    struct SetRuntimeMode: Encodable {
        var type = "thread.runtime-mode.set"
        let commandId: String
        let threadId: String
        let runtimeMode: String
    }

    struct SwitchModel: Encodable {
        var type = "provider.switch"
        let commandId: String
        let threadId: String
        let modelSelection: ModelSelection
    }

    struct InterruptRun: Encodable {
        var type = "run.interrupt"
        let commandId: String
        let threadId: String
        let runId: String
        var holdQueue = true
    }

    private static let carryOnPrefix = "shades-carry-on:"
    private static let continuePrefix = "shades-continue:"
    private static let relayPrefix = "shades-relay:"

    static func carryOnID(after run: String) -> String { carryOnPrefix + run }

    static func continueID(after run: String?) -> String {
        "\(continuePrefix)\(run ?? "latest"):\(UUID().uuidString.lowercased())"
    }

    static func relayID() -> String {
        "\(relayPrefix)\(UUID().uuidString.lowercased())"
    }

    static func isRelay(_ messageID: String?) -> Bool {
        messageID?.hasPrefix(relayPrefix) == true
    }

    // Outside the repo: T3 turns a command it once refused away for good, so this can't share the ID of one it refused while Claude was out.
    static func resumeID(after run: String) -> String { "shades-resume:" + run }

    static func runCarriedOn(by messageID: String?) -> String? {
        guard let messageID else { return nil }
        if messageID.hasPrefix(carryOnPrefix) {
            return String(messageID.dropFirst(carryOnPrefix.count))
        }
        guard messageID.hasPrefix(continuePrefix) else { return nil }
        let rest = messageID.dropFirst(continuePrefix.count)
        guard let separator = rest.lastIndex(of: ":") else { return rest.isEmpty ? nil : String(rest) }
        let run = rest[..<separator]
        return run.isEmpty ? nil : String(run)
    }

    struct RespondToRequest: Encodable {
        enum Answer: Encodable, Equatable {
            case one(String)
            case several([String])

            func encode(to encoder: Encoder) throws {
                var container = encoder.singleValueContainer()
                switch self {
                case .one(let value): try container.encode(value)
                case .several(let values): try container.encode(values)
                }
            }
        }

        var type = "runtime-request.respond"
        let commandId: String
        let threadId: String
        let requestId: String
        var decision: String?
        var answers: [String: Answer]?
    }

    struct ArchiveThread: Encodable {
        var type = "thread.archive"
        let commandId: String
        let threadId: String
    }

    struct SettleThread: Encodable {
        var type = "thread.settle"
        let commandId: String
        let threadId: String
    }

    struct SubscribeShell: Encodable {
        var requestCompletionMarker = true
        var omitIdleSubagents = true
        var omitOlderSettled = true

        static let everything = SubscribeShell(omitIdleSubagents: false, omitOlderSettled: false)
    }

    struct SubscribeThread: Encodable {
        let threadId: String
        let afterSequence: Int?
        var acceptBoundedSnapshot = true
        var requestCompletionMarker: Bool?

        static func whole(threadID: String) -> SubscribeThread {
            SubscribeThread(threadId: threadID, afterSequence: nil, acceptBoundedSnapshot: false)
        }

        // Outside the repo: T3 replays up to 128 events or 1 MB, and past either answers with the whole thread instead.
        static func rest(of threadID: String, after sequence: Int) -> SubscribeThread {
            SubscribeThread(threadId: threadID, afterSequence: sequence, acceptBoundedSnapshot: false, requestCompletionMarker: true)
        }
    }

    struct GetTurnItem: Encodable {
        let threadId: String
        let itemId: String
    }

    struct GetThreadProjection: Encodable {
        let threadId: String
    }

    struct SearchThreads: Encodable {
        let query: String
        var limit = 50
    }

    struct SetScheduledTaskEnabled: Encodable {
        let id: String
        let enabled: Bool
    }

    struct RunScheduledTaskNow: Encodable {
        let id: String
    }

    struct ScheduledTaskEntry: Decodable {
        struct Schedule: Decodable {
            let type: String
            let everyMs: Int?
            let timeOfDay: String?
            let weekdays: [Int]?
            let runAt: String?

            var value: ScheduledTask.Schedule {
                switch type {
                case "interval":
                    return everyMs.map(ScheduledTask.Schedule.interval) ?? .other(type)
                case "fixed_time":
                    return .fixedTime(timeOfDay: timeOfDay ?? "", weekdays: weekdays)
                case "once":
                    return .once(runAt: runAt.flatMap(T3Wire.parseDate))
                case "webhook":
                    return .webhook
                default:
                    return .other(type)
                }
            }
        }

        let id: String
        let title: String
        let enabled: Bool
        let schedule: Schedule
        let projectId: String
        let threadId: String?
        let nextRunAt: Date?
        let lastRunAt: Date?
        let lastRunStatus: String?
        let lastRunError: String?
        let blockedByPolicy: String?

        var scheduledTask: ScheduledTask {
            ScheduledTask(
                id: id,
                title: title,
                projectID: projectId,
                enabled: enabled,
                schedule: schedule.value,
                threadID: threadId,
                nextRunAt: nextRunAt,
                lastRunAt: lastRunAt,
                lastRunStatus: lastRunStatus.flatMap(ScheduledTask.RunStatus.init(rawValue:)) ?? .never,
                lastRunError: lastRunError,
                blockedByPolicy: blockedByPolicy
            )
        }
    }

    struct ScheduledTaskMutationResult: Decodable {
        let task: ScheduledTaskEntry
    }

    struct ScheduledTaskList: Decodable {
        let tasks: [Lossy<ScheduledTaskEntry>]

        var scheduledTasks: [ScheduledTask] {
            tasks.compactMap(\.value).map(\.scheduledTask)
        }
    }

    struct SearchResult: Decodable {
        struct Match: Decodable {
            let threadId: String
        }

        let matches: [Match]
    }

    struct TurnItemResult: Decodable {
        let item: TurnItem?
    }

    enum ShellItem: Decodable {
        case snapshot(threads: [ThreadShell], projects: [ProjectShell])
        case projectsOnly([ProjectShell])
        case threadUpdated(ThreadShell, isActive: Bool)
        case threadRemoved(id: String)
        case projectUpdated(ProjectShell)
        case projectRemoved(id: String)
        case other

        private enum Keys: String, CodingKey {
            case kind, snapshot, resolvedRepositoryIdentityRoots, location, thread, threadId, project, projectId
        }

        private struct Snapshot: Decodable {
            let threads: [Lossy<ThreadShell>]
            let projects: [Lossy<ProjectShell>]
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: Keys.self)
            switch try container.decode(String.self, forKey: .kind) {
            case "snapshot":
                let snapshot = try container.decode(Snapshot.self, forKey: .snapshot)
                let projects = snapshot.projects.compactMap(\.value)
                // Outside the repo: T3 follows its snapshot with ones that only refresh project details and name no threads.
                if container.contains(.resolvedRepositoryIdentityRoots) {
                    self = .projectsOnly(projects)
                } else {
                    self = .snapshot(threads: snapshot.threads.compactMap(\.value), projects: projects)
                }
            case "thread.updated":
                let location = try container.decodeIfPresent(String.self, forKey: .location)
                self = .threadUpdated(try container.decode(ThreadShell.self, forKey: .thread), isActive: location != "archive")
            case "thread.removed":
                self = .threadRemoved(id: try container.decode(String.self, forKey: .threadId))
            case "project.updated":
                self = .projectUpdated(try container.decode(ProjectShell.self, forKey: .project))
            case "project.removed":
                self = .projectRemoved(id: try container.decode(String.self, forKey: .projectId))
            default:
                self = .other
            }
        }
    }

    struct ProjectShell: Decodable {
        struct Repository: Decodable {
            struct Origin: Decodable {
                let canonicalKey: String
            }

            let canonicalKey: String
            let origin: Lossy<Origin>?
        }

        struct TrackedFolder: Decodable {
            let path: String
        }

        let id: String
        let title: String
        let workspaceRoot: String
        let repositoryIdentity: Lossy<Repository>?
        let trackedFolders: Lossy<[TrackedFolder]>?

        var folder: ProjectFolder {
            let repository = repositoryIdentity?.value
            return ProjectFolder(
                path: workspaceRoot,
                repositories: [repository?.canonicalKey, repository?.origin?.value?.canonicalKey].compactMap { $0 },
                otherFolders: trackedFolders.map { $0.value?.map(\.path) } ?? []
            )
        }
    }

    struct ThreadShell: Decodable {
        struct Lineage: Decodable {
            let parentThreadId: String?
            let relationshipToParent: String?
            let rootThreadId: String?
            let sideChat: Bool?
        }

        struct SelectedModel: Decodable, Equatable {
            let instanceId: String?
            let model: String
            let options: [Lossy<ModelSelection.Option>]?

            var effortOption: (id: String, value: String)? {
                for option in (options ?? []).compactMap(\.value) {
                    guard ["effort", "reasoningEffort", "thinking_level", "thought_level"].contains(option.id),
                          case .text(let value) = option.value
                    else { continue }
                    return (option.id, value)
                }
                return nil
            }

            var effort: String { effortOption?.value ?? "" }
        }

        struct PendingRequest: Decodable {
            let id: String
            let kind: String
            let createdAt: Date
            let blocking: Bool?
        }

        struct BackgroundTask: Decodable {
            let awaited: Bool?
        }

        struct PullRequest: Decodable {
            struct Snapshot: Decodable {
                let state: String
                let checksState: String?
                let reviewDecision: String?
            }
            let number: Int
            let url: String?
            let snapshot: Snapshot
            let watch: Lossy<Ignored>?
        }

        let id: String
        let projectId: String
        let title: String
        let status: String
        let providerInstanceId: String?
        let runtimeMode: String?
        let modelSelection: SelectedModel
        let lastErrorClass: String?
        let usageLimitResetAt: Date?
        let lineage: Lineage
        let pendingRuntimeRequest: PendingRequest?
        let pendingBackgroundTasks: [Lossy<BackgroundTask>]?
        let worktreePath: String?
        let latestRunId: String?
        let activeRunId: String?
        let latestRunStartedAt: Date?
        let latestRunCompletedAt: Date?
        let latestUserAuthoredMessageAt: Date?
        let latestUserMessageAt: Date?
        let createdBy: String?
        let updatedAt: Date
        let archivedAt: Date?
        let deletedAt: Date?
        let settledAt: Date?
        let lastVisitedAt: Date?
        let pullRequests: [Lossy<PullRequest>]?

        var latestPullRequest: ThreadPullRequest? {
            (pullRequests ?? []).compactMap(\.value).last.map {
                ThreadPullRequest(
                    number: $0.number,
                    state: $0.snapshot.state,
                    url: $0.url,
                    checks: $0.snapshot.checksState,
                    review: $0.snapshot.reviewDecision,
                    watched: $0.watch != nil
                )
            }
        }

        var watchedPullRequest: PullRequest? {
            (pullRequests ?? []).compactMap(\.value).last { $0.watch != nil && $0.snapshot.state == "open" }
        }

        var isListed: Bool {
            lineage.relationshipToParent != "subagent" && lineage.sideChat != true
                && archivedAt == nil && deletedAt == nil
        }

        var agentStatus: AgentStatus {
            if let pending = pendingRuntimeRequest, pending.blocking != false {
                if pending.kind == "user_input" { return .waitingForAnswer }
                if approvalKind(pending.kind) != nil { return .waitingForApproval }
            }
            switch status {
            case "preparing", "queued", "starting": return .starting
            case "running", "waiting": return .running
            case "completed": return .completed
            case "failed": return .failed
            case "interrupted", "cancelled", "rolled_back": return .interrupted
            default: return .idle
            }
        }
    }

    static func approvalKind(_ kind: String?) -> ApprovalKind? {
        switch kind {
        case "command": return .command
        case "file-read": return .fileRead
        case "file-change": return .fileChange
        case "mcp-elicitation": return .mcpElicitation
        case "permission": return .permission
        default: return nil
        }
    }

    enum ThreadItem: Decodable {
        case snapshot(Projection, sequence: Int)
        case event(ThreadEvent, sequence: Int)
        case other

        private enum Keys: String, CodingKey {
            case kind, sequence, snapshotSequence, projection, event
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: Keys.self)
            switch try container.decode(String.self, forKey: .kind) {
            case "snapshot":
                self = .snapshot(
                    try container.decode(Projection.self, forKey: .projection),
                    sequence: try container.decode(Int.self, forKey: .snapshotSequence)
                )
            case "event":
                self = .event(
                    try container.decode(ThreadEvent.self, forKey: .event),
                    sequence: try container.decode(Int.self, forKey: .sequence)
                )
            default:
                self = .other
            }
        }
    }

    enum ThreadEvent: Decodable {
        case run(Run)
        case turnItem(TurnItem)
        case renamed(String)
        case other

        private enum Keys: String, CodingKey {
            case type, payload
        }

        private struct TitledThread: Decodable {
            let title: String
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: Keys.self)
            switch try container.decode(String.self, forKey: .type) {
            case "run.created", "run.updated":
                self = .run(try container.decode(Run.self, forKey: .payload))
            case "turn-item.updated":
                self = .turnItem(try container.decode(TurnItem.self, forKey: .payload))
            case "thread.metadata-updated":
                self = .renamed(try container.decode(TitledThread.self, forKey: .payload).title)
            default:
                self = .other
            }
        }
    }

    enum ThreadNews: Decodable {
        case snapshot(Projection, sequence: Int)
        case change(ThreadChange, sequence: Int)
        case caughtUp
        case unknown

        private enum Keys: String, CodingKey {
            case kind, sequence, snapshotSequence, projection, event
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: Keys.self)
            switch try container.decode(String.self, forKey: .kind) {
            case "snapshot":
                let projection = try container.decode(Projection.self, forKey: .projection)
                self = .snapshot(projection, sequence: try container.decode(Int.self, forKey: .snapshotSequence))
            case "event":
                let change = try container.decode(ThreadChange.self, forKey: .event)
                self = .change(change, sequence: try container.decode(Int.self, forKey: .sequence))
            case "synchronized":
                self = .caughtUp
            default:
                self = .unknown
            }
        }
    }

    struct ThreadChange: Decodable {
        enum What {
            case thread(Projection.Thread)
            case run(Run)
            case turnItem(TurnItem)
            case plan(Plan)
            case nothingRead
            case unknown
        }

        let threadID: String
        let what: What

        private enum Keys: String, CodingKey {
            case type, threadId, payload
        }

        private struct Whose: Decodable {
            let id: String
            let threadId: String?
        }

        // Outside the repo: T3 0.1.13 stores each of these as the whole thread, replacing the one before it.
        private static let wholeThread: Set<String> = [
            "thread.metadata-updated", "thread.visited", "thread.marked-unread",
            "thread.settled", "thread.unsettled", "thread.pull-request-synced", "thread.issue-synced",
        ]

        // Outside the repo: in T3 0.1.13 none of these change a thread's items, runs, plans, title, folder, mode or model.
        private static let nothingRead: Set<String> = [
            "message.updated", "node.updated", "subagent.updated", "runtime-request.updated",
            "provider-turn.updated", "provider-thread.updated",
            "provider-session.attached", "provider-session.updated", "provider-session.detached",
            "run-attempt.created", "run-attempt.updated", "run.background-work-cancelled", "run.output-submitted",
            "checkpoint-scope.created", "checkpoint.captured",
            "context-handoff.updated", "context-transfer.created", "context-transfer.updated",
            "thread.visit-recorded", "thread.pull-request-link-updated",
        ]

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: Keys.self)
            let type = try container.decode(String.self, forKey: .type)
            let threadID = try container.decode(String.self, forKey: .threadId)
            self.threadID = threadID
            func isThisThreads() throws -> Bool {
                try container.decode(Whose.self, forKey: .payload).threadId == threadID
            }
            switch type {
            case "run.created", "run.updated":
                what = try isThisThreads() ? .run(container.decode(Run.self, forKey: .payload)) : .unknown
            case "turn-item.updated":
                what = try isThisThreads() ? .turnItem(container.decode(TurnItem.self, forKey: .payload)) : .unknown
            case "plan.updated":
                what = try isThisThreads() ? .plan(container.decode(Plan.self, forKey: .payload)) : .unknown
            case _ where Self.wholeThread.contains(type):
                let isThisThread = try container.decode(Whose.self, forKey: .payload).id == threadID
                what = isThisThread ? .thread(try container.decode(Projection.Thread.self, forKey: .payload)) : .unknown
            case _ where Self.nothingRead.contains(type):
                what = .nothingRead
            default:
                what = .unknown
            }
        }
    }

    struct Projection: Decodable, Equatable {
        struct Thread: Decodable, Equatable {
            let id: String?
            let title: String
            let runtimeMode: String?
            let projectId: String?
            let worktreePath: String?
            let createdBy: String?
            let modelSelection: ThreadShell.SelectedModel?
            let latestRunId: String?
        }

        let thread: Thread
        let runs: [Lossy<Run>]
        let turnItems: [Lossy<TurnItem>]
        let messages: [Lossy<Message>]?
        let plans: [Lossy<Plan>]?

        var isFromPerson: Bool { thread.createdBy == "user" }
        var isWorking: Bool { runs.compactMap(\.value).contains { $0.outcome == nil && $0.status != "queued" } }
        var hasDroppedItems: Bool {
            runs.contains { $0.value == nil }
                || turnItems.contains { $0.value == nil || $0.value?.textOmitted == true }
                || (messages ?? []).contains { $0.value == nil || $0.value?.textOmitted == true }
        }
        var hasIncompleteRunsOrSpoken: Bool {
            let decodedRuns = runs.compactMap(\.value)
            var ordinals: Set<Int> = []
            var runIDs: Set<String> = []
            for run in decodedRuns {
                guard let ordinal = run.ordinal, ordinal >= 1, ordinal <= decodedRuns.count, ordinals.insert(ordinal).inserted else { return true }
                guard runIDs.insert(run.id).inserted else { return true }
            }
            let spoken = T3Wire.ownItems(turnItems.compactMap(\.value)).filter(\.isSpoken)
            return spoken.contains { item in
                guard let runID = item.runId else { return true }
                return !runIDs.contains(runID)
            }
        }
        func matchesThread(_ threadID: String) -> Bool {
            guard thread.id == nil || thread.id == threadID else { return false }
            let fits: (String?) -> Bool = { $0 == nil || $0 == threadID }
            return runs.compactMap(\.value).allSatisfy { fits($0.threadId) }
                && (messages ?? []).compactMap(\.value).allSatisfy { fits($0.threadId) }
                && turnItems.compactMap(\.value).allSatisfy { fits($0.threadId) }
        }
        func isIncomplete(for threadID: String) -> Bool {
            guard matchesThread(threadID), let messages else { return true }
            if hasDroppedItems || hasIncompleteRunsOrSpoken { return true }
            let knownRuns = Set(runs.compactMap(\.value).map(\.id))
            let decodedItems = turnItems.compactMap(\.value)
            let decodedMessages = messages.compactMap(\.value)
            if decodedItems.contains(where: { item in
                guard item.streaming == true else { return false }
                guard item.isAssistantMessage, let runID = item.runId else { return true }
                return !knownRuns.contains(runID)
            }) { return true }
            if decodedMessages.contains(where: { message in
                if let runID = message.runId, !knownRuns.contains(runID) { return true }
                guard message.streaming == true else { return false }
                guard message.role == "assistant", let runID = message.runId else { return true }
                return !knownRuns.contains(runID)
            }) { return true }
            let messageCounts = Dictionary(decodedMessages.map { ($0.id, 1) }, uniquingKeysWith: +)
            let validUserMessageIDs = Set(decodedMessages.compactMap { message -> String? in
                guard message.role == nil || message.role == "user",
                      message.streaming != true,
                      message.textOmitted != true,
                      (messageCounts[message.id] ?? 0) == 1,
                      let text = message.text, !text.isEmpty
                else { return nil }
                return message.id
            })
            if decodedItems.contains(where: { item in
                guard item.isUserMessage, let messageID = item.messageId, AnswerID.parts(of: messageID) != nil else { return false }
                guard let runID = item.runId, knownRuns.contains(runID) else { return true }
                return !validUserMessageIDs.contains(messageID)
            }) { return true }
            let spokenItems = Set(T3Wire.ownItems(decodedItems).filter(\.isSpoken).compactMap { item -> String? in
                guard let messageID = item.messageId, let text = item.text else { return nil }
                return "\(messageID)\u{0}\(item.runId ?? "")\u{0}\(text)"
            })
            let spokenMessages = decodedMessages.filter {
                $0.role == "assistant" && $0.streaming != true && $0.text?.contains(where: { !$0.isWhitespace }) == true
            }
            return spokenMessages.contains { message in
                guard let text = message.text else { return true }
                return !spokenItems.contains("\(message.id)\u{0}\(message.runId ?? "")\u{0}\(text)")
            }
        }
        var latestRunID: String? {
            if let id = thread.latestRunId { return id }
            let valid = runs.compactMap(\.value)
            if let byOrdinal = valid.filter({ $0.ordinal != nil }).max(by: { ($0.ordinal ?? 0) < ($1.ordinal ?? 0) }) {
                return byOrdinal.id
            }
            return valid.last?.id
        }

        // Outside the repo: t3_thread_launch gives a thread's first message the thread's own ID, a restart points run 1 at its own message marked as a steer, and a long thread's projection leaves run 1 out.
        func firstMessageItemIDs(threadID: String) -> [String] {
            let launched = T3Wire.userMessageItemID(messageID: threadID)
            guard let first = runs.compactMap(\.value).first(where: { $0.ordinal == 1 }), first.userMessageId != threadID else { return [launched] }
            return [launched, T3Wire.userMessageItemID(messageID: first.userMessageId)]
        }

        func startedBy(firstMessage: TurnItem?) -> ThreadOrigin.Starter {
            if isFromPerson { return .person }
            guard let firstMessage, firstMessage.isUserMessage, firstMessage.inputIntent == "turn_start" else { return .unknown }
            return firstMessage.senderThreadId.map(ThreadOrigin.Starter.thread) ?? .unknown
        }
    }

    struct Message: Decodable, Equatable {
        let id: String
        let threadId: String?
        let runId: String?
        let role: String?
        let text: String?
        let textOmitted: Bool?
        let streaming: Bool?
    }

    struct Run: Decodable, Equatable {
        enum Outcome {
            case completed, failed, stopped
        }

        let id: String
        let threadId: String?
        let userMessageId: String
        let status: String
        let ordinal: Int?
        let startedAt: Date?
        let completedAt: Date?
        let modelSelection: Lossy<ModelSelection>?

        var outcome: Outcome? {
            switch status {
            case "completed": return .completed
            case "failed": return .failed
            case "interrupted", "cancelled", "rolled_back": return .stopped
            default: return nil
            }
        }
    }

    struct TurnItem: Decodable, Equatable {
        struct Failure: Decodable, Equatable {
            let message: String?
            let errorClass: String?
            let resetAt: Date?

            private enum CodingKeys: String, CodingKey {
                case message, resetAt
                case errorClass = "class"
            }
        }

        struct Question: Decodable, Equatable {
            struct Option: Decodable, Equatable {
                let label: String
                let value: String?
            }
            let id: String?
            let question: String
            let options: [Option]?
            let allowCustomAnswer: Bool?
            let multiSelect: Bool?
        }

        struct NativeRef: Decodable, Equatable {
            let driver: String
            let nativeId: String
        }

        struct Attachment: Decodable, Equatable {
            let id: String
            let name: String
            var mimeType: String?
            var sizeBytes: Int?
        }

        let id: String
        let threadId: String?
        let type: String
        let status: String
        let runId: String?
        let ordinal: Lossy<Int>?
        let parentItemId: String?
        let nativeItemRef: NativeRef?
        let startedAt: Date?
        let completedAt: Date?
        let updatedAt: Date?
        let title: String?
        let toolName: String?
        let messageId: String?
        let text: String?
        let textOmitted: Bool?
        let streaming: Bool?
        let requestId: String?
        let requestKind: String?
        let prompt: String?
        let reason: String?
        let appName: String?
        // Outside the repo: a command's input is words, but any other tool's is an object of its own shape.
        let input: Lossy<String>?
        let fileName: String?
        let failure: Failure?
        let questions: [Question]?
        let attachments: [Lossy<Attachment>]?
        let createdBy: String?
        let senderThreadId: String?
        let scheduledTaskId: String?
        let inputIntent: String?
        let idleCompaction: Lossy<Ignored>?
        let workflowScript: Lossy<Ignored>?

        var isUserMessage: Bool { type == "user_message" }
        var isAssistantMessage: Bool { type == "assistant_message" }
        var isError: Bool { type == "error" }
        // Outside the repo: T3 sends Claude's thinking as assistant messages too.
        var isSpoken: Bool {
            isAssistantMessage && !id.contains("thinking") && text?.contains(where: { !$0.isWhitespace }) == true
        }
        var isWrittenByT3: Bool { idleCompaction != nil || workflowScript != nil }
        var isFromPerson: Bool { createdBy == nil || createdBy == "user" }
        var agentSenderThreadID: String? { createdBy == "agent" ? senderThreadId : nil }
        var when: Date { startedAt ?? updatedAt ?? .distantPast }
        var isCommandOrFileChange: Bool { type == "command_execution" || type == "file_change" }
        var isOpenApproval: Bool {
            type == "approval_request" && !["completed", "failed", "cancelled"].contains(status)
        }
    }

    static func files(of item: TurnItem) -> [ExchangeFile] {
        let text = item.text ?? ""
        let names = Prompts.droppedNames(in: text)
        var kept = item.attachments?.compactMap(\.value) ?? []
        let hasScreen = Prompts.containsScreenBlock(text)
        if !names.isEmpty {
            if names.count == 1, kept.count == 1 {
                kept[0] = TurnItem.Attachment(id: kept[0].id, name: names[0], mimeType: kept[0].mimeType, sizeBytes: kept[0].sizeBytes)
            }
            var result = names.map { name -> ExchangeFile in
                guard let index = kept.firstIndex(where: { $0.name == name }) else { return ExchangeFile(name: name) }
                let matched = kept.remove(at: index)
                return ExchangeFile(name: name, attachmentID: matched.id, mimeType: matched.mimeType, byteCount: matched.sizeBytes)
            }
            if !hasScreen {
                result.append(contentsOf: kept.map {
                    ExchangeFile(name: $0.name, attachmentID: $0.id, mimeType: $0.mimeType, byteCount: $0.sizeBytes)
                })
            }
            return result
        }
        guard !hasScreen else { return [] }
        return kept.map {
            ExchangeFile(name: $0.name, attachmentID: $0.id, mimeType: $0.mimeType, byteCount: $0.sizeBytes)
        }
    }

    static let ultrathinkPrefix = "Ultrathink:"
    static let attachmentsOnly = "[User attached one or more files without additional text. Respond using the conversation context and the attached files.]"

    // Outside the repo: T3 marks what the coding tool behind an imported thread wrote as the user's, in tags like these.
    static let toolTags = [
        "system-reminder", "task-notification", "scheduled-task", "ci-monitor-event", "side-sessions-event",
        "bash-input", "bash-stdout", "bash-stderr", "command-name", "command-message", "command-args",
        "local-command-[a-z]+", "artifact-view-context", "cross-session-message", "sandbox_violations",
    ].joined(separator: "|")

    static func withoutToolBlocks(_ text: String) -> String {
        Prompts.withoutBlocks(named: toolTags, in: text)
    }

    static func ownItems(_ items: [TurnItem]) -> [TurnItem] {
        items.filter { $0.parentItemId == nil }.sorted { $0.when < $1.when }
    }

    static func finalReport(in items: [TurnItem], run: String? = nil) -> String? {
        let ordered = ownItems(items).filter { run == nil || $0.runId == run }
        let message = ordered.last(where: \.isSpoken)
        let lastRun = ordered.last { $0.runId != nil }?.runId
        let error = ordered.last { $0.isError && $0.runId == lastRun }?.failure?.message
        let parts = [error.map { "Error: \($0)" }, message?.text].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
    }

    static func endedRuns(in projection: Projection) -> [EndedRun] {
        let ended = Dictionary(projection.runs.compactMap(\.value).filter { $0.outcome != nil }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return turns(in: projection).compactMap { turn in
            turn.run.flatMap { ended[$0] }.map { run in
                EndedRun(id: run.id, report: turn.report, startedAt: run.startedAt, endedAt: run.completedAt, answers: turn.answers.filter { $0.text != nil })
            }
        }
    }

    // Outside the repo: T3 files one answer under each question ID, so questions sharing an ID take one answer.
    static func answerForm(_ questions: [TurnItem.Question]?) -> AnswerForm? {
        guard let questions, !questions.isEmpty else { return nil }
        var parts: [AnswerForm.Part] = []
        for question in questions {
            guard let key = question.id else { return nil }
            let options = question.options ?? []
            let part = AnswerForm.Part(
                key: key,
                text: question.question,
                options: options.map(\.label),
                values: options.map { $0.value ?? $0.label },
                takesOwnWords: question.allowCustomAnswer != false,
                picksSeveral: question.multiSelect == true
            )
            guard let shared = parts.firstIndex(where: { $0.key == key }) else {
                parts.append(part)
                continue
            }
            if parts[shared] != part {
                parts[shared] = AnswerForm.Part(key: key, text: parts[shared].text + "\n" + part.text, options: [], values: [], takesOwnWords: true)
            }
        }
        return AnswerForm(parts: parts)
    }

    static func answers(_ answers: [[String]], to form: AnswerForm) -> [String: RespondToRequest.Answer]? {
        guard answers.count == form.parts.count, zip(form.parts, answers).allSatisfy({ $0.takes($1) }) else { return nil }
        let filed = zip(form.parts, answers).map { part, answer in
            (part.key, part.picksSeveral && answer.allSatisfy(part.values.contains) ? RespondToRequest.Answer.several(answer) : .one(answer[0]))
        }
        return Dictionary(filed) { first, _ in first }
    }

    // Outside the repo: prompt says what would be done, and so does Codex's when its reason comes apart, in reason. An older T3 put Codex's reason in prompt, so with no reason there's no telling which it is.
    static func approvalSummary(kind: ApprovalKind, item: TurnItem?, related: TurnItem? = nil, provider: String = "") -> String {
        let said = shown(item?.prompt) ?? shown(item?.title)
        let isCodex = (item?.nativeItemRef?.driver ?? provider).hasPrefix("codex")
        let isEitherOne = isCodex && plainShown(item?.reason) == nil
        let wouldDo = isEitherOne ? nil : said
        let aside = isEitherOne ? said.map { "\nCodex says: \($0)" } ?? "" : ""
        switch kind {
        case .command:
            let command = shown(related?.input?.value)
            let act = isCodex ? unwrapped(wouldDo, around: command) : command ?? wouldDo
            return (act.map { "Run: \($0)" } ?? "Run a command") + aside
        case .fileChange:
            let file = shown(related?.fileName)
            return ((isCodex ? wouldDo ?? file : file ?? wouldDo).map { "Change: \($0)" } ?? "Change some files") + aside
        case .fileRead:
            let file = shown(related?.fileName)
            return ((isCodex ? wouldDo ?? file : file ?? wouldDo).map { "Read: \($0)" } ?? "Read a file") + aside
        case .mcpElicitation:
            let asker = shown(item?.appName) ?? "A tool"
            return said.map { "\(asker) asks: \($0)" } ?? "\(asker) has a question"
        case .permission:
            return said ?? shown(item?.reason) ?? "Get more permissions"
        }
    }

    // Outside the repo: Codex wraps a command as /bin/zsh -lc '...', and its prompt can go on after it with the folder and the network it wants.
    private static func unwrapped(_ prompt: String?, around command: String?) -> String? {
        guard let command else { return prompt.map(unwrappedCommand) }
        guard let prompt, prompt != command else { return unwrappedCommand(command) }
        return prompt.hasPrefix(command) ? unwrappedCommand(command) + prompt.dropFirst(command.count) : prompt
    }

    static func unwrappedCommand(_ input: String) -> String {
        let wrapped = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let match = wrapped.wholeMatch(of: #/(?:/usr)?/bin/(?:zsh|bash|sh) -l?c '((?s).*)'/#) else { return wrapped }
        let inner = String(match.1).replacingOccurrences(of: "'\\''", with: "\u{0}")
        guard !inner.contains("'") else { return wrapped }
        return inner.replacingOccurrences(of: "\u{0}", with: "'")
    }

    private static func shown(_ text: String?) -> String? {
        let whole = ChangeRequests.showingWhatHides(in: text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return whole.isEmpty ? nil : whole
    }

    private static func plainShown(_ text: String?) -> String? {
        let plain = ChangeRequests.withoutWhatHides(in: text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return plain.isEmpty ? nil : plain
    }

    struct ServerConfig: Decodable {
        struct Provider: Decodable {
            struct UsageLimits: Decodable {
                struct Window: Decodable {
                    let id: String
                    let kind: String
                    let label: String
                    let usedPercent: Double
                    let resetsAt: Date?
                    let modelIds: [String]?
                    let windowDurationMins: Double?

                    var window: UsageWindow? {
                        guard usedPercent.isFinite, !id.isEmpty else { return nil }
                        return UsageWindow(
                            id: id,
                            kind: UsageWindow.Kind(rawValue: kind) ?? .other,
                            label: label,
                            usedPercent: max(0, min(100, usedPercent)),
                            resetsAt: resetsAt,
                            modelIDs: modelIds,
                            duration: windowDurationMins.flatMap { $0.isFinite && $0 > 0 ? $0 * 60 : nil }
                        )
                    }
                }

                struct Unavailable: Decodable {
                    let reason: String
                    let message: String?
                }

                struct ResetCredits: Decodable {
                    struct Option: Decodable {
                        let label: String
                        let description: String?
                        let availableCount: Int
                        let expiresAt: Date?
                    }

                    let availableCount: Int
                    let nextExpiresAt: Date?
                    let options: [Lossy<Option>]?

                    var banked: [BankedReset] {
                        let options = options?.compactMap(\.value).filter { $0.availableCount > 0 } ?? []
                        guard options.isEmpty else {
                            return options.map { BankedReset(label: $0.label, detail: $0.description, count: $0.availableCount, expiresAt: $0.expiresAt) }
                        }
                        return availableCount > 0 ? [BankedReset(label: "Resets", count: availableCount, expiresAt: nextExpiresAt)] : []
                    }
                }

                struct ExternalUsage: Decodable {
                    let label: String
                    let url: String
                }

                let checkedAt: Date
                let windows: [Lossy<Window>]
                let unavailable: Unavailable?
                let resetCredits: Lossy<ResetCredits>?
                let externalUsage: Lossy<ExternalUsage>?
            }

            let instanceId: String
            let driver: String
            let displayName: String?
            let enabled: Bool?
            let installed: Bool?
            let usageLimits: UsageLimits?

            var isClaude: Bool {
                instanceId == ModelChoice.frontier.provider || driver == ModelChoice.frontier.provider
            }

            var limits: ProviderLimits? {
                guard enabled != false, installed != false,
                      let usageLimits, usageLimits.unavailable?.reason != "unsupported"
                else { return nil }
                let page = usageLimits.externalUsage?.value.flatMap { link -> ProviderLimits.UsagePage? in
                    guard let url = URL(string: link.url), url.scheme == "https" else { return nil }
                    return ProviderLimits.UsagePage(label: link.label, url: url)
                }
                let unavailable = usageLimits.unavailable.map { $0.message ?? "T3 couldn't check these limits." }
                return ProviderLimits(
                    id: instanceId,
                    driver: driver,
                    name: displayName ?? ProviderLimits.name(ofDriver: driver),
                    checkedAt: usageLimits.checkedAt,
                    windows: usageLimits.windows.compactMap { $0.value?.window },
                    banked: usageLimits.resetCredits?.value?.banked ?? [],
                    unavailable: unavailable,
                    usagePage: page
                )
            }
        }

        let providers: [Lossy<Provider>]

        var providerLimits: [ProviderLimits] {
            providers.compactMap { $0.value?.limits }
        }

        var usageLimits: UsageLimitsRead {
            UsageLimitsRead(providers: providerLimits, claude: claudeUsage)
        }

        var claudeUsage: ClaudeUsage? {
            let candidates = providers.compactMap(\.value).filter { provider in
                provider.isClaude && provider.enabled != false && provider.installed != false
            }
            let picked = candidates.first { $0.instanceId == ModelChoice.frontier.provider } ?? candidates.first
            guard let limits = picked?.usageLimits,
                  limits.unavailable?.reason != "unsupported"
            else { return nil }
            let windows = limits.windows.compactMap { $0.value?.window }
            guard !windows.isEmpty else { return nil }
            return ClaudeUsage(checkedAt: limits.checkedAt, windows: windows)
        }
    }

    struct UsageSummaryInput: Encodable {
        let sinceDay: String
        let untilDay: String
        let timeZone: String
        let provisional: Bool?

        init(_ query: UsageQuery) {
            sinceDay = query.sinceDay
            untilDay = query.untilDay
            timeZone = query.timeZone
            provisional = query.provisional ? true : nil
        }
    }

    struct UsageSummary: Decodable {
        struct Bucket: Decodable {
            struct Totals: Decodable {
                let uncachedInputTokens: Int
                let cachedInputTokens: Int
                let cacheCreationTokens: Int
                let outputTokens: Int
            }

            let day: String
            let provider: String
            let model: String
            let sourcePath: String?
            let totals: Totals
            let costUsd: Double
            let cacheSavingsUsd: Double
            let records: Int
            let unpricedRecords: Int
            let unpricedTokens: Int?
            let sessions: Int

            var bucket: UsageBucket? {
                guard costUsd.isFinite, cacheSavingsUsd.isFinite else { return nil }
                let tokens = UsageTokens(
                    uncachedInput: max(0, totals.uncachedInputTokens),
                    cachedInput: max(0, totals.cachedInputTokens),
                    cacheCreation: max(0, totals.cacheCreationTokens),
                    output: max(0, totals.outputTokens)
                )
                return UsageBucket(
                    day: day,
                    provider: provider,
                    model: model,
                    source: sourcePath,
                    tokens: tokens,
                    pricedUSD: max(0, costUsd),
                    cacheSavingsUSD: max(0, cacheSavingsUsd),
                    unpricedTokens: unpricedTokens ?? Self.share(of: tokens.total, unpricedRecords, of: records),
                    sessions: sessions
                )
            }

            // Outside the repo: T3 servers before unpricedTokens expect clients to estimate it from the unpriced share of records.
            static func share(of tokens: Int, _ part: Int, of whole: Int) -> Int {
                guard whole > 0, part > 0 else { return 0 }
                return Int((Double(tokens) * Double(min(part, whole)) / Double(whole)).rounded())
            }
        }

        struct Source: Decodable {
            let status: String
            let refreshing: Bool?
        }

        struct Pricing: Decodable {
            let status: String
            let source: String
            let fetchedAt: String?
        }

        let readAt: Date
        let timeZone: String
        let sinceDay: String
        let untilDay: String
        let buckets: [Lossy<Bucket>]
        let sources: [Lossy<Source>]
        let pricing: Pricing
        let scanDurationMs: Int

        var summary: ShadesCore.UsageSummary {
            let sources = sources.compactMap(\.value)
            return ShadesCore.UsageSummary(
                readAt: readAt,
                timeZone: timeZone,
                sinceDay: sinceDay,
                untilDay: untilDay,
                buckets: buckets.compactMap { $0.value?.bucket },
                pricing: .init(
                    status: ShadesCore.UsageSummary.Pricing.Status(rawValue: pricing.status) ?? .unavailable,
                    source: pricing.source,
                    fetchedAt: pricing.fetchedAt.flatMap(T3Wire.parseDate)
                ),
                isRefreshing: sources.contains { $0.refreshing == true },
                incompleteSources: sources.filter { $0.status == "partial" || $0.status == "failed" }.count,
                scanMilliseconds: max(0, scanDurationMs)
            )
        }
    }
}

extension T3Wire.Lossy: Equatable where Value: Equatable {}
