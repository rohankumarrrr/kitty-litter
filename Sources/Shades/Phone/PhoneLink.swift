import AppKit
import ShadesContext
import ShadesCore

@MainActor
final class PhoneLink {
    enum VoiceResult: Equatable, Sendable {
        case transcribed(String)
        case notReady
        case unreadable
        case unavailable
        case timedOut
        case failed
    }

    static let port: UInt16 = 4797

    private final class Watcher {
        let stream: PhoneStream
        let page: String?
        var key: String
        var shown: PhoneView?
        var opening: Bool
        var newFrom: [String: String] = [:]

        init(stream: PhoneStream, page: String?, key: String) {
            self.stream = stream
            self.page = page
            self.key = key
            opening = PhonePlace.thread(in: key) != nil
        }
    }

    let door: PhoneDoor
    let pushes: PhonePushes
    var onPaired: (() -> Void)?
    var onAuthChanged: (() -> Void)?
    var onWatching: ((Set<String>) -> Void)?
    var textSize = TextSize.standard
    var t3: [Machine: String] = [:]
    var readPriorities: ([Kitten]) -> Priorities = { _ in Priorities() }
    var takesFiles: (MessageTarget) -> Bool = { $0.takesFiles }
    var usageLine: () -> String? = { nil }
    var fetchWorkspaceFile: (String, String) async -> WorkspaceFileData? = { _, _ in nil }
    var transcribeVoice: (Data, String?) async -> VoiceResult = { _, _ in .unavailable }
    var voiceTimeout: TimeInterval = 30
    var refreshEvery: TimeInterval = 60
    private var priorities = Priorities()
    private var prioritiesRead: Date?
    private let server = PhoneServer()
    private let hold: () -> ChannelBook?
    private let release: () -> Void
    private let act: (MessagesAction) -> Void
    private let now: () -> Date
    private let grace: TimeInterval
    private var watchers: [Watcher] = []
    private var lastWatched: Set<String> = []
    private var book: ChannelBook?
    private var letting: Task<Void, Never>?
    private var clock: Task<Void, Never>?
    private var files: [String: (file: Drop, at: Date)] = [:]
    private let plainWords: PlainWords
    private static let filesKept = Drop.mostAtOnce
    private static let fileMinutes: TimeInterval = 10

    init(
        keys: PhoneKeyStoring,
        grace: TimeInterval,
        hold: @escaping () -> ChannelBook?,
        release: @escaping () -> Void,
        act: @escaping (MessagesAction) -> Void,
        sendPush: @escaping (URLRequest) async -> Int?,
        now: @escaping () -> Date,
        plainWords: PlainWords = PlainWords()
    ) {
        door = PhoneDoor(keys: keys)
        pushes = PhonePushes(keys: keys, send: sendPush)
        self.grace = grace
        self.hold = hold
        self.release = release
        self.act = act
        self.now = now
        self.plainWords = plainWords
        server.respond = { [weak self] in self?.respond(to: $0) ?? .status(404) }
    }

    func start(port: UInt16) async throws -> UInt16 {
        try await server.start(port: port)
    }

    func stop() {
        files = [:]
        server.stop()
        watchers.forEach { $0.stream.close() }
        watchers.removeAll()
        lastWatched = []
        onWatching?([])
        clock?.cancel()
        clock = nil
        letting?.cancel()
        forget()
    }

    var isWatched: Bool { !watchers.isEmpty }

    var isHolding: Bool { book != nil }


    func publish(_ book: ChannelBook) {
        guard self.book != nil else { return }
        self.book = book
        plainWords.readAhead(book)
        watchers.forEach { show(book, to: $0) }
        notifyWatching(onlyIfChanged: true)
    }

    func refreshUsage() {
        guard let book, !watchers.isEmpty else { return }
        watchers.forEach { show(book, to: $0) }
    }

    private func show(_ book: ChannelBook, to watcher: Watcher) {
        let place = PhonePlace(watcher.key, in: book)
        watcher.newFrom.merge(book.newFrom) { _, now in now }
        let view = PhoneView(place, in: book, now: now(), newFrom: watcher.newFrom, t3: t3, priorities: priorities(for: book), takesFiles: takesFiles, usage: usageLine())
        if place.selection?.thread != nil { watcher.opening = false }
        if !watcher.opening { watcher.key = view.key }
        guard view != watcher.shown else { return }
        let parts = view.since(watcher.shown).parts()
        guard !parts.isEmpty else { return }
        watcher.shown = view
        watcher.stream.send(parts)
    }

    private func priorities(for book: ChannelBook) -> Priorities {
        if prioritiesRead.map({ now().timeIntervalSince($0) >= 60 }) ?? true {
            priorities = readPriorities(book.statuses.map(\.kitten).filter { !$0.planned })
            prioritiesRead = now()
        }
        return priorities
    }

    private static let htmlAsset = PhoneServer.StaticAsset(type: "text/html; charset=utf-8", body: Data(PhonePage.html.utf8))
    private static let scriptAsset = PhoneServer.StaticAsset(type: "text/javascript; charset=utf-8", body: Data(PhonePage.script.utf8))
    private static let manifestAsset = PhoneServer.StaticAsset(type: "application/manifest+json", body: Data(PhonePage.manifest.utf8))
    private static let workerAsset = PhoneServer.StaticAsset(type: "text/javascript; charset=utf-8", body: Data(PhonePage.worker.utf8))
    private static let iconAsset = PhoneServer.StaticAsset(type: "image/png", body: PhoneLink.icon)
    private static var styleAssets: [TextSize: PhoneServer.StaticAsset] = [:]

    private static func styleAsset(for size: TextSize) -> PhoneServer.StaticAsset {
        if let cached = styleAssets[size] { return cached }
        let built = PhoneServer.StaticAsset(type: "text/css; charset=utf-8", body: Data((PhonePage.style + PhonePage.colors + PhonePage.size(size)).utf8))
        styleAssets[size] = built
        return built
    }

    func respond(to request: PhoneServer.Request) -> PhoneServer.Response {
        switch (request.method, request.path) {
        case ("GET", "/"):
            return .asset(Self.htmlAsset)
        case ("GET", "/app.js"):
            return .asset(Self.scriptAsset)
        case ("GET", "/app.css"):
            return .asset(Self.styleAsset(for: textSize))
        case ("GET", "/manifest.json"):
            return .asset(Self.manifestAsset)
        case ("GET", "/sw.js"):
            return .asset(Self.workerAsset)
        case ("GET", "/icon.png"):
            return .asset(Self.iconAsset)
        // Outside the repo: a browser's image request can't carry the key's header.
        case ("GET", let path) where path.hasPrefix("/cat/"):
            return cat(at: path)
        case ("GET", "/hello"):
            return door.admits(request) ? .status(204) : .status(401)
        case ("POST", "/pair"):
            return pair(request)
        case ("GET", "/events"):
            return door.admits(request) ? watch(request.query["key"] ?? PhonePlace.home, page: request.query["page"]) : .status(401)
        case ("POST", "/act"):
            return door.admits(request) ? perform(request) : .status(401)
        case ("POST", "/file"):
            return door.admits(request) ? keep(request) : .status(401)
        case ("POST", "/voice"):
            return door.admits(request) ? transcribe(request) : .status(401)
        case ("POST", "/workspace-file"):
            return door.admits(request) ? workspaceFile(request) : .status(401)
        case ("POST", "/search"):
            return door.admits(request) ? search(request) : .status(401)
        case ("GET", "/push"):
            return door.admits(request) ? .json(["key": pushes.publicKey]) : .status(401)
        case ("POST", "/push"):
            return door.admits(request) ? subscribe(request) : .status(401)
        case (_, "/"), (_, "/hello"), (_, "/pair"), (_, "/events"), (_, "/act"), (_, "/file"), (_, "/voice"), (_, "/workspace-file"), (_, "/push"), (_, "/search"):
            return .status(405)
        default:
            return .status(404)
        }
    }

    // Outside the repo: another site's page can't send this header or a JSON body without a CORS preflight, which this server never allows.
    private static func isFromPage(_ request: PhoneServer.Request) -> Bool {
        request.headers["x-shades"] == "1" && request.headers["content-type"]?.hasPrefix("application/json") == true
    }

    private struct Code: Decodable {
        var code: String
    }

    private struct Paired: Encodable {
        var key: String
    }

    private func pair(_ request: PhoneServer.Request) -> PhoneServer.Response {
        guard Self.isFromPage(request), let code = try? JSONDecoder().decode(Code.self, from: request.body) else { return .status(400) }
        guard let key = door.pair(code.code, now: now()) else { return .status(403) }
        onPaired?()
        onAuthChanged?()
        return .json(Paired(key: key))
    }

    func openBridgeStream(key: String, page: String?) -> PhoneStream {
        guard case .stream(let stream) = watch(key, page: page) else {
            return PhoneStream()
        }
        return stream
    }

    func staticAssets(for kittens: [Kitten]) -> [(path: String, type: String, body: Data)] {
        var list: [(path: String, type: String, body: Data)] = [
            ("/", Self.htmlAsset.type, Self.htmlAsset.body),
            ("/app.js", Self.scriptAsset.type, Self.scriptAsset.body),
            ("/app.css", Self.styleAsset(for: textSize).type, Self.styleAsset(for: textSize).body),
            ("/manifest.json", Self.manifestAsset.type, Self.manifestAsset.body),
            ("/sw.js", Self.workerAsset.type, Self.workerAsset.body),
            ("/icon.png", Self.iconAsset.type, Self.iconAsset.body),
        ]
        var names: [String] = ["shades"]
        var seen: Set<String> = ["shades"]
        for kitten in kittens where !kitten.planned {
            if let color = ChannelSpeakerLook.color(of: kitten) {
                let name = String(Opal.hex(color).dropFirst()).lowercased()
                if seen.insert(name).inserted { names.append(name) }
            }
        }
        for theme in ["dark", "light"] {
            for pose in PhoneCat.Pose.allCases {
                for name in names {
                    let path = "/cat/\(theme)/\(pose.rawValue)/\(name).png"
                    if let png = PhoneCat.png(at: path) {
                        list.append((path, "image/png", png))
                    }
                }
            }
        }
        return list
    }

    private func watch(_ key: String, page: String?) -> PhoneServer.Response {
        if let page { watchers.filter { $0.page == page }.forEach { $0.stream.close() } }
        let stream = PhoneStream()
        let watcher = Watcher(stream: stream, page: page, key: key)
        letting?.cancel()
        letting = nil
        book = hold()
        if let book { plainWords.readAhead(book) }
        watchers.append(watcher)
        startClock()
        stream.onClose = { [weak self, weak watcher] in
            guard let self else { return }
            self.watchers.removeAll { $0 === watcher }
            self.notifyWatching()
            guard self.watchers.isEmpty else { return }
            self.clock?.cancel()
            self.clock = nil
            self.letting = Task { [weak self, grace] in
                try? await Task.sleep(nanoseconds: UInt64(grace * 1_000_000_000))
                guard !Task.isCancelled, let self, self.watchers.isEmpty else { return }
                self.forget()
            }
        }
        notifyWatching()
        if let book { show(book, to: watcher) }
        return .stream(stream)
    }

    private func notifyWatching(onlyIfChanged: Bool = false) {
        guard let onWatching else { return }
        let threads: Set<String> = if let book {
            Set(watchers.compactMap { PhonePlace($0.key, in: book).selection?.thread })
        } else {
            []
        }
        if onlyIfChanged, threads == lastWatched { return }
        lastWatched = threads
        onWatching(threads)
    }

    private func startClock() {
        guard clock == nil, refreshEvery > 0 else { return }
        let every = UInt64(refreshEvery * 1_000_000_000)
        clock = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: every)
                guard !Task.isCancelled, let self, !self.watchers.isEmpty else { break }
                if let book = self.book { self.watchers.forEach { self.show(book, to: $0) } }
            }
        }
    }

    private func forget() {
        guard book != nil else { return }
        book = nil
        priorities = Priorities()
        prioritiesRead = nil
        release()
    }

    private func subscribe(_ request: PhoneServer.Request) -> PhoneServer.Response {
        guard Self.isFromPage(request), let subscription = try? JSONDecoder().decode(WebPush.Subscription.self, from: request.body) else { return .status(400) }
        guard pushes.subscribe(subscription) else { return .status(400) }
        onAuthChanged?()
        return .status(204)
    }

    private func cat(at path: String) -> PhoneServer.Response {
        guard let drawn = PhoneCat.png(at: path) else { return .status(404) }
        return .full(status: 200, type: "image/png", body: drawn)
    }

    static let icon = AppIcon.phone

    private struct Opened: Encodable {
        var open: String?
    }

    private func perform(_ request: PhoneServer.Request) -> PhoneServer.Response {
        guard Self.isFromPage(request), let ask = try? JSONDecoder().decode(PhoneAsk.self, from: request.body) else { return .status(400) }
        if ask.act == "unattach" {
            if let id = ask.id { files[id] = nil }
            return .status(204)
        }
        guard let book else { return .status(503) }
        guard let (action, opens) = ask.action(in: book, newTopic: { "\(PhonePlace.startingPrefix)\(UUID().uuidString)" }, file: { [files] in files[$0]?.file }, now: now) else { return .status(409) }
        for id in ask.files ?? [] { files[id] = nil }
        act(action)
        return .json(Opened(open: opens))
    }

    private struct Search: Decodable {
        var words: String
    }

    private func search(_ request: PhoneServer.Request) -> PhoneServer.Response {
        guard Self.isFromPage(request), let search = try? JSONDecoder().decode(Search.self, from: request.body) else { return .status(400) }
        guard let book else { return .status(503) }
        return .json(PhoneFound(search.words, in: book, now: now(), reading: plainWords))
    }

    private struct Kept: Encodable {
        var id: String
    }

    private func keep(_ request: PhoneServer.Request) -> PhoneServer.Response {
        guard request.headers["x-shades"] == "1", !request.body.isEmpty else { return .status(400) }
        guard request.body.count <= AgentAttachment.maxFileBytes else { return .status(413) }
        let named = request.headers["x-name"]?.removingPercentEncoding?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let name = named.isEmpty ? CatWords.aFile : String(named.prefix(120))
        files = files.filter { now().timeIntervalSince($0.value.at) < Self.fileMinutes * 60 }
        while files.count >= Self.filesKept, let oldest = files.min(by: { $0.value.at < $1.value.at })?.key { files[oldest] = nil }
        let id = UUID().uuidString
        files[id] = (.bytes(request.body, name: name), now())
        return .json(Kept(id: id))
    }

    private struct WorkspaceFileRequest: Decodable {
        var thread: String
        var path: String
    }

    private func workspaceFile(_ request: PhoneServer.Request) -> PhoneServer.Response {
        guard Self.isFromPage(request),
              let ask = try? JSONDecoder().decode(WorkspaceFileRequest.self, from: request.body),
              !ask.thread.isEmpty,
              WorkspaceFile.validate(ask.path) != nil
        else { return .status(400) }
        guard let book else { return .status(503) }
        guard PhoneWorkspaceFiles.mayShow(threadID: ask.thread, in: book) else { return .status(403) }
        guard let ref = PhoneWorkspaceFiles.allowedRef(threadID: ask.thread, path: ask.path, in: book) else { return .status(404) }
        let fetch = fetchWorkspaceFile
        let threadID = ask.thread
        return .async {
            guard let fetched = await fetch(threadID, ref.path),
                  WorkspaceFile.isValidContent(fetched.data, for: ref.kind)
            else { return .status(404) }
            return .download(status: 200, type: ref.kind.contentType, body: fetched.data, filename: ref.name, kind: ref.kind)
        }
    }

    private struct Spoken: Encodable {
        var text: String
    }

    private struct VoiceProblem: Encodable {
        var error: String
    }

    private func transcribe(_ request: PhoneServer.Request) -> PhoneServer.Response {
        guard request.headers["x-shades"] == "1", !request.body.isEmpty else { return .status(400) }
        guard request.body.count <= PhoneServer.biggestVoice else { return .status(413) }
        let run = transcribeVoice
        let body = request.body
        let contentType = request.headers["content-type"]
        let timeout = voiceTimeout
        return .async {
            let outcome = await Self.withTimeout(timeout) { await run(body, contentType) }
            switch outcome {
            case .transcribed(let text):
                return .json(Spoken(text: text))
            case .notReady:
                return .json(VoiceProblem(error: "not_ready"), status: 503)
            case .unreadable:
                return .json(VoiceProblem(error: "unreadable"), status: 400)
            case .unavailable:
                return .json(VoiceProblem(error: "unavailable"), status: 503)
            case .timedOut:
                return .json(VoiceProblem(error: "timed_out"), status: 504)
            case .failed:
                return .json(VoiceProblem(error: "failed"), status: 500)
            }
        }
    }

    private static func withTimeout(_ seconds: TimeInterval, _ work: @escaping () async -> VoiceResult) async -> VoiceResult {
        guard seconds > 0 else { return await work() }
        return await withTaskGroup(of: VoiceResult.self) { group in
            group.addTask { await work() }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                return .timedOut
            }
            let first = await group.next() ?? .failed
            group.cancelAll()
            return first
        }
    }
}
