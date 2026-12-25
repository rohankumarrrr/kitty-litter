import AppKit
import Foundation
import ShadesContext
import ShadesCore
import ShadesT3

@MainActor
enum DevFlags {
    static var wantsFlow: Bool { ["--ask", "--hand-off", "--fix"].contains { value(after: $0) != nil } }

    static func staysOffstage(_ arguments: [String] = CommandLine.arguments) -> Bool {
        let tryingOut = ["--demo", "--ask", "--hand-off", "--fix"].contains(where: arguments.contains)
        return tryingOut && !arguments.contains("--show")
    }

    static func staysBehind(_ arguments: [String] = CommandLine.arguments) -> Bool {
        ["--demo", "--channels-check"].contains(where: arguments.contains)
            || ["--ask", "--hand-off", "--fix", "--picture", "--draw-icon"].contains { value(after: $0, in: arguments) != nil }
    }

    static func signInService(bundlePath: String = Bundle.main.bundlePath, isTryingAFlow: Bool? = nil) -> String {
        isInstalledApp(bundlePath: bundlePath, isTryingAFlow: isTryingAFlow) ? KeychainCredentialStore.defaultService : KeychainCredentialStore.defaultService + ".trial"
    }

    static func serverSignInService(bundlePath: String = Bundle.main.bundlePath, isTryingAFlow: Bool? = nil) -> String {
        isInstalledApp(bundlePath: bundlePath, isTryingAFlow: isTryingAFlow) ? KeychainCredentialStore.serverService : KeychainCredentialStore.serverService + ".trial"
    }

    static func phoneHubService(bundlePath: String = Bundle.main.bundlePath, isTryingAFlow: Bool? = nil) -> String {
        isInstalledApp(bundlePath: bundlePath, isTryingAFlow: isTryingAFlow) ? KeychainPhoneHubTokens.defaultService : KeychainPhoneHubTokens.defaultService + ".trial"
    }

    static func isInstalledApp(bundlePath: String = Bundle.main.bundlePath, isTryingAFlow: Bool? = nil) -> Bool {
        FolderPath.standard(bundlePath) == "/Applications/Shades.app" && !(isTryingAFlow ?? wantsFlow)
    }
    static var wantsChannels: Bool { CommandLine.arguments.contains("--channels") }
    static var wantsChannelsCheck: Bool { CommandLine.arguments.contains("--channels-check") }
    static var channelsImageFolder: String? { value(after: "--channels-image") }
    static var commandsFile: String? { value(after: "--commands") }
    static var pictureFile: String? { value(after: "--picture") }
    static var iconFolder: String? { value(after: "--draw-icon") }
    static var reducesMotion: Bool { CommandLine.arguments.contains("--reduce-motion") }
    static var lockdownKitten: String? { value(after: "--lockdown") }

    static var serverWords: [String]? {
        guard let flag = CommandLine.arguments.firstIndex(of: "--server") else { return nil }
        return Array(CommandLine.arguments.dropFirst(flag + 1).prefix(3))
    }

    static var mailWords: [String]? {
        CommandLine.arguments.firstIndex(of: "--mail").map { Array(CommandLine.arguments.dropFirst($0 + 1)) }
    }

    static var phoneHubWords: [String]? {
        guard let flag = CommandLine.arguments.firstIndex(of: "--phone-hub") else { return nil }
        return Array(CommandLine.arguments.dropFirst(flag + 1).prefix(3))
    }

    enum ServerFlagProblem: LocalizedError {
        case usage, settingsUnreadable, screenUsage, syncUsage, privateFoldersUsage, phoneHubUsage, phoneHubTokenUnreadable, phoneHubKeychainFailed

        var errorDescription: String? {
            switch self {
            case .usage: "Give me its https address, its T3 environment id and its ssh name, or the one word off."
            case .settingsUnreadable: "I couldn't read settings.json, so I left it as it was."
            case .screenUsage: "Say on or off, once a server is set with --server."
            case .syncUsage: "Give me the command as words, starting with the full path of what to run, or the one word off."
            case .privateFoldersUsage: "Give me the full path of each folder to keep private, all of them folders that are there, or the one word none or off."
            case .phoneHubUsage: "Give me its https address and bridge token file (or pipe the token on stdin), or the one word off."
            case .phoneHubTokenUnreadable: "I couldn't read a valid bridge token from that file or stdin."
            case .phoneHubKeychainFailed: "I couldn't save the phone hub bridge token in your Keychain."
            }
        }
    }

    static func savePhoneHub(_ words: [String]) -> Never {
        let tokens = KeychainPhoneHubTokens(service: phoneHubService())
        do {
            print(try keepPhoneHub(
                words,
                in: Settings.fileURL,
                tokens: tokens,
                readFile: { try? Data(contentsOf: URL(fileURLWithPath: NSString(string: $0).expandingTildeInPath)) },
                readStdin: { FileHandle.standardInput.readDataToEndOfFile() }
            ))
            exit(0)
        } catch {
            print(error.localizedDescription)
            exit(1)
        }
    }

    static func keepPhoneHub(
        _ words: [String],
        in file: URL,
        tokens: PhoneHubTokenStoring,
        readFile: (String) -> Data?,
        readStdin: () -> Data?
    ) throws -> String {
        var settings = try savedSettings(in: file)
        if words == ["off"] {
            settings.phoneHub = nil
            try settings.save(to: file)
            tokens.delete()
            return "Took your phone hub out. Your phone uses this Mac directly from my next start."
        }
        guard let rawAddress = words.first, let address = URL(string: rawAddress) else { throw ServerFlagProblem.phoneHubUsage }
        let hub = PhoneHubSettings(address: address)
        guard hub.isSecureAddress else { throw ServerFlagProblem.phoneHubUsage }
        let rawTokenData: Data?
        if words.count == 1 {
            rawTokenData = readStdin()
        } else if words.count == 2 {
            rawTokenData = readFile(words[1])
        } else if words.count == 3, words[1] == "--token-file" {
            rawTokenData = readFile(words[2])
        } else {
            throw ServerFlagProblem.phoneHubUsage
        }
        guard let rawTokenData else { throw ServerFlagProblem.phoneHubTokenUnreadable }
        let token = String(decoding: rawTokenData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty, !token.unicodeScalars.contains(where: { $0.value <= 0x20 || $0.value >= 0x7F }) else {
            throw ServerFlagProblem.phoneHubTokenUnreadable
        }
        guard tokens.save(token) else { throw ServerFlagProblem.phoneHubKeychainFailed }
        settings.phoneHub = hub
        try settings.save(to: file)
        return "Saved your phone hub. I connect from my next start."
    }

    static func saveServer(_ words: [String]) -> Never {
        do {
            print(try keepServer(words, in: Settings.fileURL))
            exit(0)
        } catch {
            print(error.localizedDescription)
            exit(1)
        }
    }

    static var serverScreenWord: String? { value(after: "--server-screen") }

    static var syncCommandWords: [String]? {
        guard let flag = CommandLine.arguments.firstIndex(of: "--sync-command") else { return nil }
        return Array(CommandLine.arguments.dropFirst(flag + 1))
    }

    static func saveSyncCommand(_ words: [String]) -> Never {
        do {
            print(try keepSyncCommand(words, in: Settings.fileURL))
            exit(0)
        } catch {
            print(error.localizedDescription)
            exit(1)
        }
    }

    static func keepSyncCommand(_ words: [String], in file: URL) throws -> String {
        var settings = try savedSettings(in: file)
        if words == ["off"] {
            settings.syncCommand = nil
            try settings.save(to: file)
            return "From my next start, nothing runs before a thread falls back to this Mac."
        }
        guard let tool = words.first, NSString(string: tool).expandingTildeInPath.hasPrefix("/") else { throw ServerFlagProblem.syncUsage }
        settings.syncCommand = words
        try settings.save(to: file)
        return "Saved. From my next start, I run it with a kitten's folder name before a thread of theirs falls back to this Mac."
    }

    static var privateFolderWords: [String]? {
        guard let flag = CommandLine.arguments.firstIndex(of: "--private-folders") else { return nil }
        return Array(CommandLine.arguments.dropFirst(flag + 1))
    }

    static func savePrivateFolders(_ words: [String]) -> Never {
        do {
            print(try keepPrivateFolders(words, in: Settings.fileURL))
            exit(0)
        } catch {
            print(error.localizedDescription)
            exit(1)
        }
    }

    static func keepPrivateFolders(_ words: [String], in file: URL) throws -> String {
        var settings = try savedSettings(in: file)
        if words == ["off"] {
            settings.privateFolders = nil
            try settings.save(to: file)
            return "From my next start, I don't read threads no kitten owns."
        }
        guard !words.isEmpty, let kept = PrivateFolders(words == ["none"] ? [] : words), let folders = kept.folders, folders.allSatisfy(isFolder) else { throw ServerFlagProblem.privateFoldersUsage }
        settings.privateFolders = kept
        try settings.save(to: file)
        return "Saved \(folders.count) private folder\(folders.count == 1 ? "" : "s"). From my next start, I read your own threads for what waits on you, and never one in there."
    }

    private static func isFolder(_ path: String) -> Bool {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) && isFolder.boolValue
    }

    static func saveServerScreen(_ word: String) -> Never {
        do {
            print(try keepServerScreen(word, in: Settings.fileURL))
            exit(0)
        } catch {
            print(error.localizedDescription)
            exit(1)
        }
    }

    static func keepServerScreen(_ word: String, in file: URL) throws -> String {
        var settings = try savedSettings(in: file)
        guard ["on", "off"].contains(word), settings.server != nil else { throw ServerFlagProblem.screenUsage }
        settings.server?.sendsScreen = word == "on"
        try settings.save(to: file)
        return word == "on"
            ? "From my next start, your screen goes to your server with what you ask a kitten that runs there. T3 Code keeps those pictures there and never deletes them."
            : "From my next start, nothing from your screen goes to your server."
    }

    private static func savedSettings(in file: URL) throws -> Settings {
        guard let saved = try? Data(contentsOf: file) else { return Settings() }
        guard let read = try? JSONDecoder().decode(Settings.self, from: saved) else { throw ServerFlagProblem.settingsUnreadable }
        return read
    }

    static func keepServer(_ words: [String], in file: URL) throws -> String {
        var settings = try savedSettings(in: file)
        if words == ["off"] {
            settings.server = nil
            try settings.save(to: file)
            return "Took your server out. Every kitten runs on this Mac from my next start."
        }
        guard words.count == 3, let address = URL(string: words[0]) else { throw ServerFlagProblem.usage }
        let server = Server(address: address, environmentID: words[1], signInHost: words[2], sendsScreen: settings.server?.sendsScreen ?? false)
        if let problem = server.problem { throw problem }
        settings.server = server
        try settings.save(to: file)
        return "Saved your server. I use it from my next start."
    }

    static func savePicture(from path: String) -> Never {
        do {
            try YourPicture.save(from: URL(fileURLWithPath: (path as NSString).expandingTildeInPath))
            print("Saved your picture. It shows from the app's next start.")
            exit(0)
        } catch {
            print("Couldn't use that as your picture. Try a photo or picture file.")
            exit(1)
        }
    }

    static func drawIcon(into path: String) -> Never {
        do {
            try AppIcon.save(to: URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true))
            print("Drew AppIcon.icns in \(path).")
            exit(0)
        } catch {
            print("Couldn't draw the icon: \(error.localizedDescription)")
            exit(1)
        }
    }

    static func run(on controller: AppController) {
        if let question = value(after: "--ask") {
            let asked = Date()
            controller.ask(question, capture: look(controller))
            Task {
                while controller.dispatchers.isEmpty { try? await Task.sleep(nanoseconds: 5_000_000) }
                print("in a thread after \(Int(Date().timeIntervalSince(asked) * 1000)) ms")
                fflush(stdout)
            }
            Task {
                while controller.reply?.done == false { try? await Task.sleep(nanoseconds: 200_000_000) }
                print(controller.reply?.pointingAt.map { "pointed at \(NSStringFromRect($0))" } ?? "didn't point")
                fflush(stdout)
            }
            if let next = value(after: "--then") {
                Task {
                    repeat {
                        try? await Task.sleep(nanoseconds: 15_000_000_000)
                    } while controller.watch.isBusy || controller.reply?.done == false
                    controller.ask(next, capture: look(controller))
                }
            }
        } else if let request = value(after: "--hand-off") {
            Task {
                controller.handOff(task: request, question: request, snapshot: await look(controller).value.snapshot)
            }
        } else if let description = value(after: "--fix") {
            Task {
                let region = CGRect(x: 200, y: 200, width: 400, height: 200)
                let capture = await look(controller, focusRegion: region).value
                controller.sendFix(description, snapshot: capture.snapshot ?? ScreenSnapshot(focusRegion: region))
            }
        }
    }

    static func checkChannels() -> Never {
        let mac = T3Backend(credentials: MemoryCredentialStore(), label: "Shades channels check", sessionTTL: "1h", renewBefore: 0)
        let server = Settings.load().server.map { T3Backend(server: $0, credentials: MemoryCredentialStore(), label: "Shades channels check", sessionTTL: "1h", renewBefore: 0) }
        let backend: AgentBackend = server.map { BothMachines(mac: mac, server: $0, sendsScreen: Settings.load().server?.sendsScreen == true) } ?? mac
        let feed = ChannelFeed(backend: backend, kittens: { Kittens.load() })
        let router = Settings.directory.appendingPathComponent("router", isDirectory: true).standardizedFileURL.path
        feed.isWithShades = { $0.projectPath.map { FolderPath.standard($0) } == router }
        let inbox = (try? Data(contentsOf: Settings.directory.appendingPathComponent("inbox.json"))).flatMap { try? JSONDecoder().decode(Inbox.self, from: $0) }
        feed.messagesThreads = { inbox?.messagesThreads ?? [:] }
        feed.isCatsWork = { AppController.isCatsWork($0, kept: inbox?.catsWork ?? [:]) }
        feed.alsoSent = { Set(inbox?.alsoSent.keys ?? [:].keys) }
        Task { @MainActor in
            func milliseconds(since start: Date) -> Int { Int(Date().timeIntervalSince(start) * 1000) }
            @MainActor func until(_ done: (ChannelBook) -> Bool) async -> ChannelBook {
                while true {
                    let book = feed.open(threads: [])
                    if done(book) || book.cantReachT3 { return book }
                    try? await Task.sleep(for: .milliseconds(5))
                }
            }
            let started = Date()
            _ = await until { !$0.threads.isEmpty }
            let firstWords = milliseconds(since: started)
            let book = await until { !$0.isReading }
            let cold = milliseconds(since: started)
            let held = feed.threadsHeld
            feed.close()
            try? await Task.sleep(for: .seconds(1))
            let passes = feed.passes
            let reopened = Date()
            _ = await until { !$0.isReading }
            let shown = milliseconds(since: reopened)
            _ = await until { _ in feed.passes > passes }
            let caughtUp = milliseconds(since: reopened)
            feed.close()
            print(checkLine(book, threadsRead: held, milliseconds: cold))
            print("first words: \(firstWords) ms\nreopened and shown: \(shown) ms\nreopened and caught up: \(caughtUp) ms")
            if server != nil {
                let all = await backend.allThreads() ?? []
                print("threads listed from both machines: \(all.count), on your server: \(all.filter { $0.machine == .server }.count)")
            }
            await server?.signOut()
            await server?.disconnect()
            await mac.signOut()
            await mac.disconnect()
            exit(book.cantReachT3 ? 1 : 0)
        }
        dispatchMain()
    }

    static func checkLine(_ book: ChannelBook, threadsRead: Int, milliseconds: Int) -> String {
        let threads = Array(book.threads.values)
        let all = threads.flatMap(\.messages)
        let asks = all.filter { $0.kind == .ask }
        let askIDs = Set(asks.map(\.exchangeID))
        let unasked = all.filter { $0.kind == .reply && !askIDs.contains($0.exchangeID) }
        func asked(by matches: (Speaker) -> Bool) -> Int { asks.filter { matches($0.speaker) }.count }
        return [
            "reached T3: \(!book.cantReachT3)",
            "threads read: \(threadsRead)",
            "unreadable: \(book.unreadable)",
            "channels with threads: \(book.channels.filter { !$0.posts.isEmpty }.count)",
            "threads: \(threads.count)",
            "replies: \(threads.reduce(0) { $0 + $1.replies.count })",
            "messages: \(all.count)",
            "asked by you: \(asked { $0 == .you })",
            "asked by a kitten: \(asked { if case .kitten = $0 { return true } else { return false } })",
            "asked by someone else: \(asked { $0 == .someoneElse })",
            "replies with no ask: \(unasked.count)",
            "issues: \(book.issueCount)",
            "posts with the cat: \(book.channel(.shades)?.posts.count ?? 0)",
            "the cat's own work with it: \(threads.filter { $0.home == .shades && !book.talks.contains($0.id) }.count)",
            "milliseconds: \(milliseconds)",
        ].joined(separator: "\n")
    }

    private static func look(_ controller: AppController, focusRegion: CGRect? = nil) -> Task<AppController.Capture, Never> {
        if let dropped = value(after: "--drop") {
            let drop = dropped.hasPrefix("http") ? URL(string: dropped).map(Drop.link) : .file(URL(fileURLWithPath: dropped))
            return Task.detached { AppController.Capture(snapshot: drop?.snapshot(), error: nil) }
        }
        guard let path = value(after: "--image") else {
            return controller.startLook(CaptureOptions(focusRegion: focusRegion))
        }
        let picture = try? Data(contentsOf: URL(fileURLWithPath: path))
        let snapshot = ScreenSnapshot(
            appName: "Test picture",
            selectedText: value(after: "--selection"),
            screenshotJPEG: picture,
            focusRegion: focusRegion,
            screenshotArea: NSScreen.screens.first?.frame
        )
        return Task { AppController.Capture(snapshot: snapshot, error: nil) }
    }

    private static func value(after flag: String, in arguments: [String] = CommandLine.arguments) -> String? {
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }
}
