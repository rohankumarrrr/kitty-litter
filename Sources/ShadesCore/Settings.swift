import Foundation

public enum TextSize: String, Codable, Sendable, CaseIterable {
    case small, standard, large, larger
}

public enum FollowUpBehavior: String, Codable, Sendable, CaseIterable {
    case steer, queue

    public var other: FollowUpBehavior { self == .steer ? .queue : .steer }
}

public enum FinishedNotifications: String, Codable, Sendable, CaseIterable {
    case off, whenAway, on

    public init(from decoder: Decoder) throws {
        let single = try decoder.singleValueContainer()
        if let on = try? single.decode(Bool.self) {
            self = on ? .on : .off
            return
        }
        let raw = try single.decode(String.self)
        guard let value = Self(rawValue: raw) else {
            throw DecodingError.dataCorruptedError(in: single, debugDescription: "Unknown FinishedNotifications value: \(raw)")
        }
        self = value
    }
}

public struct Lockdown: Codable, Sendable, Equatable {
    public var kitten: String
    public var thread: String?

    public init(kitten: String, thread: String? = nil) {
        self.kitten = kitten
        self.thread = thread
    }
}

public struct Server: Codable, Sendable, Equatable {
    public var address: URL
    public var environmentID: String
    public var signInHost: String
    public var sendsScreen: Bool

    public init(address: URL, environmentID: String, signInHost: String, sendsScreen: Bool = false) {
        self.address = address
        self.environmentID = environmentID
        self.signInHost = signInHost
        self.sendsScreen = sendsScreen
    }

    private enum CodingKeys: String, CodingKey {
        case address, environmentID, signInHost, sendsScreen
    }

    public init(from decoder: Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        address = try saved.decode(URL.self, forKey: .address)
        environmentID = try saved.decode(String.self, forKey: .environmentID)
        signInHost = try saved.decode(String.self, forKey: .signInHost)
        sendsScreen = (try? saved.decodeIfPresent(Bool.self, forKey: .sendsScreen)) ?? false
    }
}

public struct PhoneHubSettings: Codable, Sendable, Equatable {
    public var address: URL

    public init(address: URL) {
        self.address = address
    }

    public var isSecureAddress: Bool {
        address.scheme == "https" && address.host() != nil && address.user() == nil && address.password() == nil
    }

    public var isLoopbackHTTP: Bool {
        address.scheme == "http" && address.user() == nil && address.password() == nil && ["127.0.0.1", "localhost", "::1"].contains(address.host() ?? "")
    }

    public func bridgeURL(allowsLoopbackHTTP: Bool = false) -> URL? {
        guard isSecureAddress || (allowsLoopbackHTTP && isLoopbackHTTP) else { return nil }
        guard var parts = URLComponents(url: address, resolvingAgainstBaseURL: false) else { return nil }
        parts.scheme = address.scheme == "https" ? "wss" : "ws"
        let base = parts.path.hasSuffix("/") ? String(parts.path.dropLast()) : parts.path
        parts.path = base + "/bridge"
        parts.query = nil
        parts.fragment = nil
        return parts.url
    }

    public var publicAddress: String {
        address.absoluteString.hasSuffix("/") ? String(address.absoluteString.dropLast()) : address.absoluteString
    }
}

public struct Settings: Codable, Sendable, Equatable {
    public var quickModel: ModelChoice
    public var frontierModel: ModelChoice
    public var fallbackModel: ModelChoice
    public var summaryModel: ModelChoice
    public var quickMode: RuntimeMode
    public var frontierMode: RuntimeMode
    public var privateApps: [String]
    public var vocabulary: [String]
    public var talkKey: HoldKey
    public var dictateKey: HoldKey
    public var phone: Bool
    public var notifyFinished: FinishedNotifications
    public var doNotDisturb: Bool
    public var channelNotifications: [String: ChannelNotifications]
    public var textSize: TextSize
    public var openInMessages: Bool
    public var messagesFont: String?
    public var followUpBehavior: FollowUpBehavior
    public var lockdown: Lockdown?
    public var server: Server?
    public var phoneHub: PhoneHubSettings?
    public var syncCommand: [String]?
    public var privateFolders: PrivateFolders?
    private let defaultModelsWhenSaved = Settings.defaultModels

    public var summaryStandIn: ModelChoice {
        ModelChoice(provider: quickModel.provider, model: quickModel.model, effort: "low")
    }

    public init(
        quickModel: ModelChoice = .quick,
        frontierModel: ModelChoice = .frontier,
        fallbackModel: ModelChoice = .fallback,
        summaryModel: ModelChoice = .summary,
        quickMode: RuntimeMode = .auto,
        frontierMode: RuntimeMode = .fullAccess,
        privateApps: [String] = Settings.defaultPrivateApps,
        vocabulary: [String] = [],
        talkKey: HoldKey = .rightOption,
        dictateKey: HoldKey = .fn,
        phone: Bool = false,
        notifyFinished: FinishedNotifications = .off,
        doNotDisturb: Bool = false,
        channelNotifications: [String: ChannelNotifications] = [:],
        textSize: TextSize = .standard,
        openInMessages: Bool = true,
        messagesFont: String? = nil,
        followUpBehavior: FollowUpBehavior = .steer,
        lockdown: Lockdown? = nil,
        server: Server? = nil,
        phoneHub: PhoneHubSettings? = nil,
        syncCommand: [String]? = nil,
        privateFolders: PrivateFolders? = nil
    ) {
        self.quickModel = quickModel
        self.frontierModel = frontierModel
        self.fallbackModel = fallbackModel
        self.summaryModel = summaryModel
        self.quickMode = quickMode
        self.frontierMode = frontierMode
        self.privateApps = privateApps
        self.vocabulary = vocabulary
        self.talkKey = talkKey
        self.dictateKey = dictateKey
        self.phone = phone
        self.notifyFinished = notifyFinished
        self.doNotDisturb = doNotDisturb
        self.channelNotifications = channelNotifications
        self.textSize = textSize
        self.openInMessages = openInMessages
        self.messagesFont = messagesFont
        self.followUpBehavior = followUpBehavior
        self.lockdown = lockdown
        self.server = server
        self.phoneHub = phoneHub
        self.syncCommand = syncCommand
        self.privateFolders = privateFolders
    }

    private enum CodingKeys: String, CodingKey {
        case quickModel, frontierModel, fallbackModel, summaryModel, quickMode, frontierMode, privateApps, vocabulary, talkKey, dictateKey, phone, notifyFinished, doNotDisturb, channelNotifications, textSize, openInMessages, messagesFont, followUpBehavior, lockdown, server, phoneHub, syncCommand, privateFolders, defaultModelsWhenSaved
    }

    public init(from decoder: Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Settings()
        let oldDefaults = (try? saved.decodeIfPresent([String: ModelChoice].self, forKey: .defaultModelsWhenSaved)) ?? Self.defaultModelsBeforeTheyWereSaved
        func model(_ key: CodingKeys, default current: ModelChoice) throws -> ModelChoice {
            guard let model = try saved.decodeIfPresent(ModelChoice.self, forKey: key) else { return current }
            guard let old = oldDefaults[key.stringValue], model.provider == old.provider, model.model == old.model else { return model }
            return ModelChoice(provider: current.provider, model: current.model, effort: model.effort == old.effort ? current.effort : model.effort)
        }
        quickModel = try model(.quickModel, default: defaults.quickModel)
        frontierModel = try model(.frontierModel, default: defaults.frontierModel)
        fallbackModel = try model(.fallbackModel, default: defaults.fallbackModel)
        summaryModel = try model(.summaryModel, default: defaults.summaryModel)
        quickMode = try saved.decodeIfPresent(RuntimeMode.self, forKey: .quickMode) ?? defaults.quickMode
        frontierMode = try saved.decodeIfPresent(RuntimeMode.self, forKey: .frontierMode) ?? defaults.frontierMode
        privateApps = try saved.decodeIfPresent([String].self, forKey: .privateApps) ?? defaults.privateApps
        vocabulary = try saved.decodeIfPresent([String].self, forKey: .vocabulary) ?? defaults.vocabulary
        talkKey = try saved.decodeIfPresent(HoldKey.self, forKey: .talkKey) ?? defaults.talkKey
        dictateKey = try saved.decodeIfPresent(HoldKey.self, forKey: .dictateKey) ?? defaults.dictateKey
        phone = try saved.decodeIfPresent(Bool.self, forKey: .phone) ?? defaults.phone
        notifyFinished = try saved.decodeIfPresent(FinishedNotifications.self, forKey: .notifyFinished) ?? defaults.notifyFinished
        doNotDisturb = try saved.decodeIfPresent(Bool.self, forKey: .doNotDisturb) ?? defaults.doNotDisturb
        channelNotifications = try saved.decodeIfPresent([String: ChannelNotifications].self, forKey: .channelNotifications) ?? defaults.channelNotifications
        textSize = try saved.decodeIfPresent(TextSize.self, forKey: .textSize) ?? defaults.textSize
        openInMessages = try saved.decodeIfPresent(Bool.self, forKey: .openInMessages) ?? defaults.openInMessages
        messagesFont = try saved.decodeIfPresent(String.self, forKey: .messagesFont)
        followUpBehavior = try saved.decodeIfPresent(FollowUpBehavior.self, forKey: .followUpBehavior) ?? defaults.followUpBehavior
        lockdown = try saved.decodeIfPresent(Lockdown.self, forKey: .lockdown)
        server = (try? saved.decodeIfPresent(Server.self, forKey: .server)) ?? nil
        phoneHub = (try? saved.decodeIfPresent(PhoneHubSettings.self, forKey: .phoneHub)) ?? nil
        syncCommand = (try? saved.decodeIfPresent([String].self, forKey: .syncCommand)) ?? nil
        privateFolders = try saved.decodeIfPresent(PrivateFolders.self, forKey: .privateFolders)
    }

    public func notifications(for channel: String) -> ChannelNotifications {
        channelNotifications[channel] ?? ChannelNotifications()
    }

    public mutating func setNotifications(_ notifications: ChannelNotifications, for channel: String) {
        channelNotifications[channel] = notifications == ChannelNotifications() ? nil : notifications
    }

    private static let defaultModels: [String: ModelChoice] = [
        "quickModel": .quick,
        "frontierModel": .frontier,
        "fallbackModel": .fallback,
        "summaryModel": .summary,
    ]

    private static let defaultModelsBeforeTheyWereSaved: [String: ModelChoice] = [
        "quickModel": ModelChoice(provider: "claudeAgent", model: "claude-opus-5-5", effort: "xhigh"),
        "frontierModel": ModelChoice(provider: "claudeAgent", model: "claude-opus-5-5", effort: "xhigh"),
    ]

    public static let defaultMessagesFont = "Avenir Next"

    public static let defaultPrivateApps = [
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.bitwarden.desktop",
        "com.apple.keychainaccess",
        "com.apple.Passwords",
    ]

    public static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("shades", isDirectory: true)
    }

    public static var fileURL: URL { directory.appendingPathComponent("settings.json") }

    public static func load(from file: URL = fileURL) -> Settings {
        let data = try? Data(contentsOf: file)
        if let data, let settings = try? JSONDecoder().decode(Settings.self, from: data) { return settings }
        var settings = Settings()
        if FileManager.default.fileExists(atPath: file.path) { settings.privateFolders = .unreadable(keepingWhatsIn: data) }
        return settings
    }

    public static func moveKittensToFullAccessOnce(in folder: URL = directory) {
        let moved = folder.appendingPathComponent("kittens-moved-to-full-access")
        let file = folder.appendingPathComponent("settings.json")
        guard !FileManager.default.fileExists(atPath: moved.path) else { return }
        if let data = try? Data(contentsOf: file) {
            guard var saved = try? JSONDecoder().decode(Settings.self, from: data) else { return }
            if saved.frontierMode == .auto {
                saved.frontierMode = .fullAccess
                guard (try? saved.save(to: file)) != nil else { return }
            }
        }
        try? Data().write(to: moved)
    }

    public static func saveModelsMovedToNewDefaults(in file: URL = fileURL) {
        struct Saved: Decodable { var defaultModelsWhenSaved: [String: ModelChoice]? }
        guard let data = try? Data(contentsOf: file),
              let settings = try? JSONDecoder().decode(Settings.self, from: data),
              (try? JSONDecoder().decode(Saved.self, from: data))?.defaultModelsWhenSaved != defaultModels
        else { return }
        try? settings.save(to: file)
    }

    public func save(to file: URL = fileURL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoded().write(to: file, options: .atomic)
    }

    public func saveKeepingWhatOnlyTheFlagsSet(to file: URL = fileURL) throws {
        var next = self
        if let saved = try? Data(contentsOf: file), let onDisk = try? JSONDecoder().decode(Settings.self, from: saved) {
            next.server = onDisk.server
            next.phoneHub = onDisk.phoneHub
            next.syncCommand = onDisk.syncCommand
            next.privateFolders = onDisk.privateFolders
        } else if FileManager.default.fileExists(atPath: file.path) {
            next.privateFolders = Self.load(from: file).privateFolders
        }
        try next.save(to: file)
    }

    private func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }
}
