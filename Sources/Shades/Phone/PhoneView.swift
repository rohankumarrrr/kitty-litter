import Foundation
import ShadesCore

struct PhonePlace: Equatable {
    var selection: ChannelSelection?
    var target: MessageTarget?
    var key: String
    var backlog: String?
    var routines: String?
    var isRoutines = false
    var isUsage = false

    static let home = "home"
    static let allRoutines = "routines"
    static let usage = "usage"

    init(_ key: String, in book: ChannelBook) {
        if key == Self.usage {
            self.init(selection: nil, target: nil, key: Self.usage)
            isUsage = true
            return
        }
        if key == Self.allRoutines {
            self.init(selection: nil, target: nil, key: Self.allRoutines)
            isRoutines = true
            return
        }
        if key.hasPrefix("rt:") {
            guard let kitten = Self.unescape(key.dropFirst(3)), book.kitten(kitten)?.planned == false else {
                self.init(selection: nil, in: book)
                return
            }
            self.init(selection: nil, target: nil, key: Self.routines(of: kitten))
            routines = kitten
            isRoutines = true
            return
        }
        if key.hasPrefix("b:") {
            guard let kitten = Self.unescape(key.dropFirst(2)), book.kitten(kitten)?.planned == false else {
                self.init(selection: nil, in: book)
                return
            }
            self.init(selection: nil, target: nil, key: Self.backlog(of: kitten))
            backlog = kitten
            return
        }
        if key.hasPrefix("r:") {
            guard let id = Self.unescape(key.dropFirst(2).prefix { $0 != "@" }), let entry = book.waiting.reports.first(where: { $0.id == id && $0.change == nil }), !Self.staysOnMac(entry, in: book) else {
                self.init(selection: .activity, in: book)
                return
            }
            let title = book.title(ofThread: entry.threadID)
            let target = MessageTarget.thread(id: entry.threadID, title: title.isEmpty ? entry.threadTitle : title, report: entry.id)
            self.init(selection: .thread(entry.threadID, in: .activity), target: target, key: Self.reply(to: entry))
            return
        }
        guard var selection = Self.selection(key), !Self.staysOnMac(selection, in: book), Self.exists(selection.place, in: book) else {
            self.init(selection: nil, in: book)
            return
        }
        if let thread = selection.thread, let started = book.started[thread] { selection.thread = started }
        if let starting = selection.thread.flatMap({ book.threads[$0] }), starting.isStarting { selection = .thread(starting.id, in: .channel(starting.home)) }
        guard !Self.staysOnMac(selection, in: book) else {
            self.init(selection: nil, in: book)
            return
        }
        if let thread = selection.thread, !Self.leadsTo(thread, from: selection.place, in: book) {
            self.init(selection: selection.closed, target: nil, key: Self.key(selection.closed))
            return
        }
        self.init(selection: selection, in: book)
    }

    static func staysOnMac(_ selection: ChannelSelection, in book: ChannelBook) -> Bool {
        if let thread = selection.thread,
           selection.channelID == .shades || book.talks.contains(thread) || book.catsWork.contains(thread) || book.home(ofThread: thread) == .shades {
            return !book.onPhone.contains(thread)
        }
        return false
    }

    static func staysOnMac(_ entry: InboxEntry, in book: ChannelBook) -> Bool {
        let threads = [entry.threadID] + (entry.change?.alsoAskedIn ?? [])
        return threads.contains { staysOnMac(.thread($0, in: .activity), in: book) }
    }

    private static func exists(_ place: ChannelPlace, in book: ChannelBook) -> Bool {
        if case .channel(.kitten(let kitten)) = place { return book.kitten(kitten) != nil }
        return true
    }

    static func leadsTo(_ id: String, from place: ChannelPlace, in book: ChannelBook) -> Bool {
        switch place {
        case .channel(.shades):
            return book.onPhone.contains(id)
        case .channel(let channel):
            return book.channel(channel)?.posts.contains { post in
                switch post {
                case .thread(let thread), .alsoSent(_, let thread): return thread == id
                case .message: return false
                }
            } == true
        case .threads:
            return book.yours.contains { $0.id == id }
        case .activity:
            return ChannelRows.activityThreads(in: book).contains(id)
        }
    }

    init(selection: ChannelSelection?, in book: ChannelBook) {
        var target = selection.flatMap { selection in
            selection.thread.map { MessageTarget.reply(in: $0, of: book) } ?? MessageTarget.standard(for: selection.place, in: book)
        }
        if case .question = target { target = nil }
        self.init(selection: selection, target: target, key: selection.map(Self.key) ?? Self.home)
    }

    private init(selection: ChannelSelection?, target: MessageTarget?, key: String) {
        self.selection = selection
        self.target = target
        self.key = key
    }

    static func opening(_ selection: ChannelSelection, in book: ChannelBook) -> ChannelSelection? {
        let tries = [selection] + (selection.thread.map { [ChannelSelection.thread($0, in: .threads)] } ?? [])
        return tries.first { PhonePlace(key($0), in: book).selection == $0 }
    }

    func alsoSendTo(in book: ChannelBook) -> ChannelID? {
        guard case .thread(let id, _, _)? = target, let home = book.home(ofThread: id), home != .shades else { return nil }
        return home
    }

    static func key(_ selection: ChannelSelection) -> String {
        let place = key(selection.place)
        guard let thread = selection.thread else { return place }
        return "\(box(ofThread: thread))@\(place)"
    }

    static let startingPrefix = "sent-"

    static func box(ofThread id: String) -> String {
        "t:\(escape(id))"
    }

    static func thread(in key: String) -> String? {
        selection(key)?.thread
    }

    static func reply(to entry: InboxEntry) -> String {
        "r:\(escape(entry.id))@\(escape(entry.threadID))"
    }

    static func backlog(of kitten: String) -> String {
        "b:\(escape(kitten))"
    }

    static func routines(of kitten: String) -> String {
        "rt:\(escape(kitten))"
    }

    private static func key(_ place: ChannelPlace) -> String {
        switch place {
        case .activity: return "activity"
        case .threads: return "threads"
        case .channel(.shades): return "shades"
        case .channel(.kitten(let kitten)): return "c:\(escape(kitten))"
        }
    }

    private static func selection(_ key: String) -> ChannelSelection? {
        if key.hasPrefix("t:"), let at = key.lastIndex(of: "@"), at > key.index(key.startIndex, offsetBy: 2),
           let id = unescape(key[key.index(key.startIndex, offsetBy: 2)..<at]),
           let place = place(String(key[key.index(after: at)...])) {
            return .thread(id, in: place)
        }
        return place(key).map { ChannelSelection($0) }
    }

    private static func place(_ key: String) -> ChannelPlace? {
        switch key {
        case "activity", "needs": return .activity
        case "threads": return .threads
        case "shades", "general", "everyone": return .channel(.shades)
        default: return key.hasPrefix("c:") ? unescape(key.dropFirst(2)).map { .channel(.kitten($0)) } : nil
        }
    }

    private static let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")

    private static func isPlainByte(_ byte: UInt8) -> Bool {
        (byte >= 0x30 && byte <= 0x39)
            || (byte >= 0x41 && byte <= 0x5A)
            || (byte >= 0x61 && byte <= 0x7A)
            || byte == 0x2D
            || byte == 0x5F
    }

    private static func escape(_ text: String) -> String {
        if text.utf8.allSatisfy(isPlainByte) { return text }
        return text.addingPercentEncoding(withAllowedCharacters: plain) ?? ""
    }

    private static func unescape(_ text: Substring) -> String? {
        let text = text.removingPercentEncoding
        return text?.isEmpty == false ? text : nil
    }
}

enum PhoneWorkspaceFiles {
    static func mayShow(threadID: String, in book: ChannelBook) -> Bool {
        guard !threadID.isEmpty,
              !book.talks.contains(threadID),
              !book.catsWork.contains(threadID),
              case .kitten(let kittenID) = book.home(ofThread: threadID),
              book.kitten(kittenID) != nil
        else { return false }
        return true
    }

    static func allowedRef(threadID: String, path: String, in book: ChannelBook) -> WorkspaceFileRef? {
        guard mayShow(threadID: threadID, in: book),
              let validated = WorkspaceFile.validate(path),
              let thread = book.threads[threadID]
        else { return nil }
        let referenced = thread.messages.contains { message in
            message.kind == .reply && message.allWorkspaceFiles.contains(validated)
        }
        return referenced ? validated : nil
    }
}

enum PhoneRemoteFiles {
    static func allowedURL(threadID: String, url: URL, in book: ChannelBook) -> URL? {
        guard PhoneWorkspaceFiles.mayShow(threadID: threadID, in: book),
              RemoteFilePreview.previewableKind(for: url) != nil,
              let thread = book.threads[threadID]
        else { return nil }
        let referenced = thread.messages.contains { message in
            guard let text = message.text else { return false }
            return Markup.webLinks(in: text).contains(url)
        }
        return referenced ? url : nil
    }
}

enum PhoneAttachments {
    static func allowedFile(threadID: String, attachmentID: String, in book: ChannelBook) -> ChannelFile? {
        guard PhoneWorkspaceFiles.mayShow(threadID: threadID, in: book),
              !attachmentID.isEmpty,
              let thread = book.threads[threadID]
        else { return nil }
        for message in thread.messages {
            if let found = message.files.first(where: { $0.attachmentID == attachmentID }) {
                return found
            }
        }
        return nil
    }
}

struct PhoneView: Encodable, Equatable {
    struct Place: Encodable, Equatable {
        var key: String
        var title: String
        var group: String?
        var count: Int?
        var unread: Int?
        var cat: String?
        var state: String?
        var dot: String?
        var icon: String?
        var featured: Bool?
    }

    struct KittenChip: Encodable, Equatable {
        var slug: String
        var name: String
        var cat: String
    }

    struct Link: Encodable, Equatable {
        var label: String
        var open: String
    }

    struct Face: Encodable, Equatable {
        var cat: String?
        var color: String?
    }

    struct File: Encodable, Equatable {
        var name: String
        var picture: String?
        var web: String?
        var failed: Bool?
        var id: String?
        var thread: String?
        var mime: String?
        var size: Int?
    }

    struct WorkspaceFileItem: Encodable, Equatable {
        var thread: String
        var path: String
        var name: String
        var kind: String
        var folder: String?
        var mime: String
    }

    struct Box: Encodable, Equatable {
        var label: String
        var placeholder: String
        var ready = true
        var also: String?
        var files = true
        var stoppable: Bool?
        var threadID: String?
    }

    struct Reply: Encodable, Equatable {
        var name: String
        var text: String?
        var color: String?
        var cat: String?
        var at: Double
    }

    struct Choice: Encodable, Equatable {
        var label: String
        var value: String
        var does: String? = nil
    }

    struct Part: Encodable, Equatable {
        var text: String
        var choices: [Choice]
        var words: Bool
        var several = false
    }

    struct Row: Encodable, Equatable {
        var kind: String
        var id: String?
        var title: String?
        var name: String?
        var detail: String?
        var text: String?
        var answer: String?
        var footer: String?
        var color: String?
        var faded: Bool?
        var cat: String?
        var dot: String?
        var mine: Bool?
        var working: String?
        var steps: [String]?
        var failure: String?
        var sending: Bool?
        var failedAt: Double?
        var retry: Bool?
        var at: Double?
        var open: String?
        var thread: String?
        var clear: String?
        var done: Bool?
        var choices: [Choice]?
        var parts: [Part]?
        var context: String?
        var replies: Int?
        var lastReply: String?
        var faces: [Face]?
        var waiting: Bool?
        var reply: Reply?
        var more: Int?
        var unread: Bool?
        var files: [File]?
        var workspaceFiles: [WorkspaceFileItem]?
        var markup: [Markup.Block]?
        var reactions: [Choice]?
        var t3: String?
        var stalled: Bool?
        var stop: String?
        var carryOn: String?
        var carryOnAll: Int?
        var stopChildren: [String]?
        var quiet: Bool?
        var group: String?
        var shown: String?
    }

    var key: String
    var newThreads: [String: String]?
    var title: String
    var subtitle: String?
    var cat: String?
    var home: String?
    var link: Link?
    var back: String?
    var backTitle: String?
    var places: [Place]
    var rows: [Row]
    var box: Box?
    var unread: String?
    var cantReachT3: Bool
    var you: String?
    var marks = Reaction.allCases.map { Choice(label: $0.emoji, value: $0.rawValue) }
    var t3: String?
    var backlog: Link?
    var kittens: [KittenChip]?
    var usage: String?
    var dashboard: PhoneUsage?
    var routines: Link?
    var macAsleep: Bool?
    var macNotice: String?
    var stood: [String: String]?

    init(_ place: PhonePlace, in book: ChannelBook, now: Date, newFrom: [String: String] = [:], t3 environments: [Machine: String] = [:], priorities: Priorities = Priorities(), takesFiles: (MessageTarget) -> Bool = { $0.takesFiles }, usage: String? = nil, dashboard: PhoneUsage? = nil) {
        key = place.key
        let routineGroups = RoutineBoard.forPhone(in: book, now: now)
        places = Self.places(in: book, routineGroups: routineGroups, usage: dashboard)
        cantReachT3 = book.cantReachT3
        self.usage = usage
        let mayBeSaid = book.waiting.stood.filter { !PhonePlace.staysOnMac(.thread($0.value.threadID, in: .activity), in: book) }
        stood = mayBeSaid.isEmpty ? nil : mayBeSaid.mapValues { $0.button?.value ?? "" }
        newThreads = Self.boxesOfNewThreads(in: book)
        let also = place.alsoSendTo(in: book).map { CatWords.alsoSendTo(book.name(of: $0)) }
        box = place.target.map { target in
            var label = CatWords.target(target)
            var stoppable: Bool?
            var threadID: String?
            if case .thread(let id, _, let report) = target {
                if book.home(ofThread: id) == .shades {
                    label = CatWords.target(.thread(id: id, title: "", report: report))
                }
                if book.canStop(thread: id),
                   !PhonePlace.staysOnMac(.thread(id, in: place.selection?.place ?? .activity), in: book) {
                    stoppable = true
                    threadID = id
                }
            }
            return Box(label: label, placeholder: CatWords.placeholder(target), ready: target.isReady, also: also, files: takesFiles(target), stoppable: stoppable, threadID: threadID)
        }
        if place.isUsage {
            title = UsageWords.title
            subtitle = UsageWords.subtitle
            back = PhonePlace.home
            backTitle = CatWords.appName
            rows = []
            self.dashboard = dashboard
            return
        }
        if place.isRoutines {
            if let kitten = place.routines {
                let name = book.name(of: ChannelID.kitten(kitten))
                let groups = routineGroups.filter { $0.kitten?.id == kitten }
                title = CatWords.routinesTitle
                subtitle = name
                cat = Self.cat(of: .kitten(kitten), in: book)
                back = PhonePlace.key(.channel(.kitten(kitten)))
                backTitle = name
                rows = Self.routineRows(from: groups, in: book, includeGroupHeaders: false)
            } else {
                title = CatWords.routinesTitle
                subtitle = CatWords.routinesSubtitle
                back = PhonePlace.home
                backTitle = CatWords.appName
                rows = Self.routineRows(from: routineGroups, in: book, includeGroupHeaders: true)
            }
            return
        }
        if let kitten = place.backlog {
            let name = book.name(of: ChannelID.kitten(kitten))
            title = CatWords.backlogTitle
            subtitle = CatWords.backlogKeeper(name)
            cat = Self.cat(of: .kitten(kitten), in: book)
            back = PhonePlace.key(.channel(.kitten(kitten)))
            backTitle = name
            rows = Self.rows(of: priorities.backlogs[kitten] ?? Backlog())
            return
        }
        guard let selection = place.selection else {
            title = CatWords.appName
            subtitle = priorities.focus
            rows = []
            return
        }
        you = MessagesInk.pictureDataURI
        if let thread = selection.thread {
            (title, subtitle) = ChannelHeader.words(forThread: thread, in: book)
            if book.home(ofThread: thread) == .shades { subtitle = book.name(of: .shades) }
            cat = book.home(ofThread: thread).flatMap { Self.cat(of: $0, in: book) }
            home = book.home(ofThread: thread).map { PhonePlace.key(.channel($0)) }
            back = PhonePlace.key(selection.closed)
            backTitle = ChannelHeader.words(for: selection.place, in: book).title
            t3 = Self.t3(environments, thread: thread, in: book)
            rows = Self.rows(selection, in: book, now: now, newFrom: newFrom, t3: environments)
            if book.canMarkUnread(thread), let found = book.threads[thread] {
                if let first = newFrom[thread],
                   (found.parent.id == first && !found.parent.isSending) || found.replies.contains(where: { !$0.isSending && $0.id == first }) {
                    unread = first
                } else {
                    unread = found.replies.last(where: { !$0.isSending && $0.speaker != .you })?.id
                        ?? (!found.parent.isSending && found.parent.speaker != .you ? found.parent.id : nil)
                        ?? found.replies.last(where: { !$0.isSending })?.id
                        ?? (!found.parent.isSending ? found.parent.id : nil)
                }
            }
        } else {
            (title, subtitle) = ChannelHeader.words(for: selection.place, in: book)
            cat = selection.channelID.flatMap { Self.cat(of: $0, in: book) }
            if case .channel(.kitten(let kitten)) = selection.place, let count = book.issues.first(where: { $0.kitten.id == kitten })?.threads.count, count > 0 {
                link = Link(label: CatWords.issues(count), open: PhonePlace.key(.activity))
            }
            if case .channel(.kitten(let kitten)) = selection.place, let count = priorities.backlogs[kitten]?.items.count, count > 0 {
                backlog = Link(label: CatWords.backlog(count), open: PhonePlace.backlog(of: kitten))
            }
            if case .channel(.kitten(let kitten)) = selection.place,
               let group = routineGroups.first(where: { $0.kitten?.id == kitten }),
               !group.entries.isEmpty {
                routines = Link(label: CatWords.routineCount(group.entries.count), open: PhonePlace.routines(of: kitten))
            }
            back = PhonePlace.home
            backTitle = CatWords.appName
            if selection.place == .channel(.shades) {
                subtitle = CatWords.shadesOnPhone
                let list = book.waiting.lockdown == nil ? book.mentionable.map { kitten in
                    KittenChip(
                        slug: ChannelBook.slug(kitten.name),
                        name: kitten.name,
                        cat: PhoneCat.key(.sit, jacket: ChannelSpeakerLook.color(of: kitten))
                    )
                } : []
                kittens = list.isEmpty ? nil : list
            }
            rows = Self.rows(selection, in: book, now: now, newFrom: newFrom, t3: environments)
        }
    }

    private static func boxesOfNewThreads(in book: ChannelBook) -> [String: String]? {
        var boxes: [String: String] = [:]
        for thread in book.threads.values where thread.isStarting && thread.home != .shades {
            boxes[PhonePlace.box(ofThread: thread.id)] = PhonePlace.key(.thread(thread.id, in: .channel(thread.home)))
        }
        for (topic, thread) in book.started where topic.hasPrefix(PhonePlace.startingPrefix) {
            boxes[PhonePlace.box(ofThread: topic)] = PhonePlace.box(ofThread: thread)
        }
        return boxes.isEmpty ? nil : boxes
    }

    private static func routineRows(from groups: [RoutineGroup], in book: ChannelBook, includeGroupHeaders: Bool) -> [Row] {
        guard !groups.isEmpty else {
            return [Row(kind: "note", text: CatWords.routinesEmptyMessage), Row(kind: "note", text: CatWords.routinesNote)]
        }
        var rows: [Row] = []
        for group in groups {
            if includeGroupHeaders {
                rows.append(Row(kind: "section", title: "\(group.title) · \(CatWords.routineCount(group.entries.count))"))
            }
            for entry in group.entries {
                let openKey: String?
                if let threadID = entry.task.threadID,
                   let kitten = group.kitten,
                   PhonePlace.leadsTo(threadID, from: .channel(.kitten(kitten.id)), in: book),
                   !PhonePlace.staysOnMac(.thread(threadID, in: .channel(.kitten(kitten.id))), in: book) {
                    openKey = PhonePlace.key(.thread(threadID, in: .channel(.kitten(kitten.id))))
                } else {
                    openKey = nil
                }
                rows.append(Row(
                    kind: "routine",
                    id: entry.id,
                    title: entry.title,
                    detail: entry.statusLine,
                    text: entry.state.rawValue,
                    working: entry.state == .running ? entry.statusLine : nil,
                    open: openKey,
                    stalled: entry.state == .warning ? true : nil
                ))
            }
        }
        rows.append(Row(kind: "note", text: CatWords.routinesNote))
        return rows
    }

    private static func rows(of backlog: Backlog) -> [Row] {
        Backlog.Level.allCases.flatMap { level -> [Row] in
            let items = backlog.items.filter { $0.level == level }
            guard !items.isEmpty else { return [Row(kind: "section", title: level.rawValue), Row(kind: "note", text: CatWords.backlogEmpty)] }
            return [Row(kind: "section", title: level.rawValue)] + items.map { item in
                let about = [item.date, item.words.map { "\u{201C}\($0)\u{201D}" }].compactMap { $0 }.joined(separator: " · ")
                return Row(kind: "backlog", title: item.what, detail: about.isEmpty ? nil : about)
            }
        }
    }

    private struct RowBuildContext {
        struct SpeakerCache {
            var look: ChannelSpeakerLook
            var colorHex: String?
            var catSit: String?
            var catWork: String?
        }

        var speakers: [Speaker: SpeakerCache] = [:]
        var showsWordsByThread: [String: Bool] = [:]
        var isShadesHomeByThread: [String: Bool] = [:]
        var mayShowFilesByThread: [String: Bool] = [:]
        var runsByThread: [String: (active: RunWork?, byExchange: [String: RunWork])] = [:]

        mutating func speaker(_ speaker: Speaker, in book: ChannelBook) -> SpeakerCache {
            if let cached = speakers[speaker] { return cached }
            let look = ChannelSpeakerLook(speaker, in: book)
            let built = SpeakerCache(
                look: look,
                colorHex: look.bubble.map(PhoneView.hex),
                catSit: PhoneView.cat(of: look, .sit),
                catWork: PhoneView.cat(of: look, .work)
            )
            speakers[speaker] = built
            return built
        }

        mutating func look(for speaker: Speaker, in book: ChannelBook) -> ChannelSpeakerLook {
            self.speaker(speaker, in: book).look
        }

        mutating func showsWords(_ threadID: String, at place: ChannelPlace, in book: ChannelBook) -> Bool {
            if let cached = showsWordsByThread[threadID] { return cached }
            let value = PhoneView.showsWords(threadID, at: place, in: book)
            showsWordsByThread[threadID] = value
            return value
        }

        mutating func isShadesHome(_ threadID: String, in book: ChannelBook) -> Bool {
            if let cached = isShadesHomeByThread[threadID] { return cached }
            let value = book.home(ofThread: threadID) == .shades
            isShadesHomeByThread[threadID] = value
            return value
        }

        mutating func mayShowWorkspaceFiles(_ threadID: String, in book: ChannelBook) -> Bool {
            if let cached = mayShowFilesByThread[threadID] { return cached }
            let value = PhoneWorkspaceFiles.mayShow(threadID: threadID, in: book)
            mayShowFilesByThread[threadID] = value
            return value
        }

        mutating func run(for message: ChannelMessage, in book: ChannelBook) -> RunWork? {
            let indexed: (active: RunWork?, byExchange: [String: RunWork])
            if let cached = runsByThread[message.threadID] {
                indexed = cached
            } else if let runs = book.runs[message.threadID], !runs.isEmpty {
                var active: RunWork?
                var byExchange: [String: RunWork] = [:]
                byExchange.reserveCapacity(runs.count)
                for run in runs {
                    if run.endedAt == nil { active = run }
                    if let exchangeID = run.exchangeID { byExchange[exchangeID] = run }
                }
                indexed = (active, byExchange)
                runsByThread[message.threadID] = indexed
            } else {
                indexed = (nil, [:])
                runsByThread[message.threadID] = indexed
            }
            if message.isStillGoing {
                return indexed.active ?? indexed.byExchange[message.exchangeID]
            } else if message.kind == .reply {
                return indexed.byExchange[message.exchangeID]
            }
            return nil
        }
    }

    private static func rows(_ selection: ChannelSelection, in book: ChannelBook, now: Date, newFrom: [String: String], t3 environments: [Machine: String]) -> [Row] {
        var buildContext = RowBuildContext()
        var built = shown(selection, in: book, newFrom: newFrom).map { shown in
            var row = Self.row(shown, at: selection.place, in: book, now: now, context: &buildContext)
            let thread: String?
            var isCard = false
            switch shown {
            case .approval(let request):
                thread = book.thread(holding: request.id, else: request.threadID)
                isCard = true
            case .question(let question):
                thread = book.thread(holding: question.id, else: question.threadID)
                isCard = true
            case .report(let entry):
                thread = entry.threadID
                isCard = true
            case .issue(let issue, _):
                thread = row.open == nil ? issue.id : nil
            default:
                thread = nil
            }
            if selection.place == .activity, selection.thread == nil, isCard, let thread, Self.canOpen(thread, at: .activity, in: book) {
                row.thread = PhonePlace.key(.thread(thread, in: .activity))
            }
            row.t3 = thread.flatMap { t3(environments, thread: $0, in: book) }
            return row
        }
        if let threadID = selection.thread, !PhonePlace.staysOnMac(selection, in: book) {
            let isUserStopped = book.isUserStopped(thread: threadID)
            let canCarryOn = book.canCarryOn(thread: threadID, at: now)
            var lastFailure: String?
            if isUserStopped,
               let lastIndex = built.lastIndex(where: { $0.kind == "message" && $0.failure != nil && $0.text == nil && ($0.files?.isEmpty ?? true) }) {
                built.remove(at: lastIndex)
            } else if canCarryOn,
                      let lastIndex = built.lastIndex(where: { $0.kind == "message" && $0.failure != nil && $0.text == nil && ($0.files?.isEmpty ?? true) && $0.retry != true }) {
                lastFailure = built[lastIndex].failure
                built.remove(at: lastIndex)
            }
            if canCarryOn {
                let text = isUserStopped ? CatWords.stopped : (lastFailure ?? CatWords.failedWithoutReport)
                built.append(Row(
                    kind: "stopped",
                    id: "stopped:\(threadID):\(book.listed[threadID]?.lastRunID ?? "")",
                    text: text,
                    carryOn: threadID,
                    quiet: isUserStopped ? true : nil
                ))
            }
            if let children = book.stoppedChildren[threadID]?.filter({ !PhonePlace.staysOnMac(.thread($0, in: .activity), in: book) }), !children.isEmpty {
                let names = children.prefix(2).map { book.title(ofThread: $0) }.filter { !$0.isEmpty }
                let lead = CatWords.stoppedChildrenNotice(children.count)
                let suffix = names.isEmpty ? "" : " " + names.joined(separator: ", ") + (children.count > 2 ? "…" : "")
                let firstChild = children[0]
                let openKey = Self.canOpen(firstChild, at: .activity, in: book) ? PhonePlace.key(.thread(firstChild, in: .activity)) : nil
                built.append(Row(
                    kind: "stopped",
                    id: "stopped-children:\(threadID):\(children.joined(separator: ","))",
                    detail: CatWords.stopChildren(children.count),
                    text: lead + suffix,
                    open: openKey,
                    thread: threadID,
                    stopChildren: children,
                    quiet: true
                ))
            }
        }
        if selection.place == .activity, selection.thread == nil {
            built.append(contentsOf: ideaRows(in: book, t3: environments))
        }
        return built
    }

    private static func ideaRows(in book: ChannelBook, t3 environments: [Machine: String]) -> [Row] {
        let visible = book.waiting.ideas.filter { !PhonePlace.staysOnMac(.thread($0.threadID, in: .activity), in: book) }
        guard !visible.isEmpty else { return [] }
        let kittenOrder = Dictionary(uniqueKeysWithValues: book.statuses.enumerated().map { ($0.element.kitten.id, $0.offset) })
        var order: [String] = []
        var grouped: [String: [IdeaEntry]] = [:]
        for entry in visible {
            let kitten = entry.kittenID.flatMap { book.kitten($0) }
                ?? book.listed[entry.threadID].flatMap { KittenBoard.owner(of: $0, among: book.statuses.map(\.kitten)) }
            let key = kitten?.id ?? "shades"
            if grouped[key] == nil { order.append(key) }
            grouped[key, default: []].append(entry)
        }
        order.sort { lhs, rhs in
            let leftRank = kittenOrder[lhs] ?? Int.max
            let rightRank = kittenOrder[rhs] ?? Int.max
            if leftRank != rightRank { return leftRank < rightRank }
            return lhs < rhs
        }
        var rows: [Row] = [Row(kind: "section", title: CatWords.ideasTitle)]
        for key in order {
            let sorted = (grouped[key] ?? []).sorted { ($0.at, $0.id) > ($1.at, $1.id) }
            for entry in sorted {
                let kitten = entry.kittenID.flatMap { book.kitten($0) }
                    ?? book.listed[entry.threadID].flatMap { KittenBoard.owner(of: $0, among: book.statuses.map(\.kitten)) }
                let cleanTitle = kitten.map { ChannelBook.title(of: entry.threadTitle, owner: $0) } ?? entry.threadTitle
                let detail = [kitten?.name, entry.idea.size, cleanTitle.isEmpty ? nil : cleanTitle].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                let canOpen = Self.canOpen(entry.threadID, at: .activity, in: book)
                rows.append(Row(
                    kind: "idea",
                    id: entry.id,
                    title: entry.idea.idea,
                    name: kitten?.name ?? CatWords.shades,
                    detail: detail.isEmpty ? nil : detail,
                    text: entry.idea.why,
                    answer: entry.idea.review,
                    cat: Self.cat(of: kitten.map(ChannelID.of) ?? .shades, in: book),
                    sending: book.waiting.sendingIdeas.contains(entry.id) ? true : nil,
                    at: Self.millis(entry.at),
                    thread: canOpen ? PhonePlace.key(.thread(entry.threadID, in: .activity)) : nil,
                    t3: t3(environments, thread: entry.threadID, in: book),
                    group: key,
                    shown: entry.shown.proof
                ))
            }
        }
        return rows
    }

    private static func t3(_ environments: [Machine: String], thread: String, in book: ChannelBook) -> String? {
        guard let listed = book.listed[thread], book.home(ofThread: thread) != .shades,
              let environment = environments[listed.machine], !environment.isEmpty, !thread.isEmpty
        else { return nil }
        // Outside the repo: T3 Code builds its thread links with JavaScript's encodeURIComponent, which leaves these unescaped.
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()")
        guard let place = environment.addingPercentEncoding(withAllowedCharacters: plain), let id = thread.addingPercentEncoding(withAllowedCharacters: plain) else { return nil }
        return "/\(place)/\(id)"
    }

    static func shown(_ selection: ChannelSelection, in book: ChannelBook, newFrom: [String: String] = [:]) -> [ChannelRow] {
        if let thread = selection.thread { return ChannelRows.thread(thread, in: book, newFrom: newFrom) }
        if selection.place == .channel(.shades) { return shownOnPhone(in: book) }
        return ChannelRows.rows(selection.place, in: book, newFrom: newFrom)
    }

    private static func shownOnPhone(in book: ChannelBook) -> [ChannelRow] {
        var dated: [(at: Date, order: Int, row: ChannelRow)] = []
        var sequence = 0
        let routedThreadIDs = Set(book.shadesRoutes.compactMap(\.threadID))
        for route in book.shadesRoutes {
            if route.answersAboutMacFiles { continue }
            let ask = ChannelMessage(
                exchangeID: "route-ask:\(route.id)",
                kind: .ask,
                speaker: .you,
                text: route.asked,
                at: route.at,
                threadID: "",
                threadTitle: "",
                failure: route.kind == .failed ? (route.note ?? CatWords.noReply) : nil,
                isSending: route.kind == .routing,
                retryable: route.canRetry
            )
            dated.append((route.at, sequence, .message(ask)))
            sequence += 1
            switch route.kind {
            case .routing:
                let state = ChannelMessage(
                    exchangeID: "route-state:\(route.id)",
                    kind: .reply,
                    speaker: .cat,
                    text: nil,
                    at: route.updatedAt,
                    threadID: "",
                    threadTitle: "",
                    isStillGoing: true
                )
                dated.append((route.at, sequence, .message(state)))
                sequence += 1
            case .answered:
                let reply = ChannelMessage(
                    exchangeID: "route-reply:\(route.id)",
                    kind: .reply,
                    speaker: .cat,
                    text: route.displayAnswer,
                    at: route.updatedAt,
                    threadID: "",
                    threadTitle: ""
                )
                dated.append((route.at, sequence, .message(reply)))
                sequence += 1
            case .failed:
                break
            case .kitten, .session, .busySession, .correction, .handoff, .directMention, .lockdown:
                dated.append((route.at, sequence, .routed(route)))
                sequence += 1
            }
        }
        for row in ChannelRows.rows(.channel(.shades), in: book) {
            if case .parent(let post) = row, book.onPhone.contains(post.threadID), !routedThreadIDs.contains(post.threadID) {
                dated.append((post.parent.at, sequence, row))
                sequence += 1
            }
        }
        guard !dated.isEmpty else { return [.note(CatWords.shadesEmpty)] }
        dated.sort { lhs, rhs in
            if lhs.at != rhs.at { return lhs.at < rhs.at }
            return lhs.order < rhs.order
        }
        var rows: [ChannelRow] = []
        var lastDay = Date.distantPast
        for item in dated {
            let day = Calendar.current.startOfDay(for: item.at)
            if day > lastDay {
                rows.append(.day(day))
                lastDay = day
            }
            rows.append(item.row)
        }
        return rows
    }

    static func unreadThreads(in place: ChannelPlace, of book: ChannelBook) -> [String] {
        book.unreadThreads(in: place).filter { book.home(ofThread: $0) != .shades || book.onPhone.contains($0) }
    }

    private static func places(in book: ChannelBook, routineGroups: [RoutineGroup], usage: PhoneUsage?) -> [Place] {
        var threadsUnread = 0
        var channelUnread: [ChannelID: Int] = [:]
        for id in book.unreadThreads {
            guard let thread = book.threads[id] else { continue }
            let allowed = book.home(ofThread: id) != .shades || book.onPhone.contains(id)
            guard allowed else { continue }
            if thread.isPosted {
                channelUnread[thread.home, default: 0] += 1
                if thread.hasYou, !book.talks.contains(id), !book.catsWork.contains(id) {
                    threadsUnread += 1
                }
            }
        }
        var result: [Place] = []
        result.reserveCapacity(book.statuses.count + 4)
        let activityBadge = book.waiting.count
        result.append(Place(key: "activity", title: CatWords.activityTitle, group: nil, count: activityBadge > 0 ? activityBadge : nil, unread: nil, cat: nil, state: nil, dot: nil, icon: "activity", featured: nil))
        result.append(Place(key: "threads", title: CatWords.threadsTitle, group: nil, count: nil, unread: threadsUnread > 0 ? threadsUnread : nil, cat: nil, state: nil, dot: nil, icon: "threads", featured: nil))
        let shadesUnread = channelUnread[.shades] ?? 0
        result.append(Place(key: "shades", title: CatWords.shades, group: CatWords.kittensHeading, count: nil, unread: shadesUnread > 0 ? shadesUnread : nil, cat: PhoneCat.key(.sit, jacket: nil), state: CatWords.shadesSidebarSubtitle, dot: nil, icon: nil, featured: true))
        if !routineGroups.isEmpty {
            result.append(Place(key: PhonePlace.allRoutines, title: CatWords.routinesTitle, group: nil, state: RoutineBoard.summary(in: routineGroups), icon: "routines"))
        }
        if let usage {
            result.append(Place(key: PhonePlace.usage, title: UsageWords.title, group: nil, state: usage.meter.map { "Claude: \($0) this week" } ?? UsageWords.phoneState, icon: "usage"))
        }
        for status in book.statuses where !status.kitten.planned {
            let id = ChannelID.of(status.kitten)
            let badge = book.badge(of: id)
            let unread = channelUnread[id] ?? 0
            let dot = badge > 0 ? nil : status.state.dot
            result.append(Place(
                key: PhonePlace.key(ChannelSelection(.channel(id))),
                title: status.kitten.name,
                group: CatWords.kittensHeading,
                count: badge > 0 ? badge : nil,
                unread: unread > 0 ? unread : nil,
                cat: PhoneCat.key(PhoneCat.Pose(status.state), jacket: ChannelSpeakerLook.color(of: status.kitten)),
                state: CatWords.kittenState(status.state),
                dot: dot.map(hex),
                icon: nil,
                featured: nil
            ))
        }
        return result
    }

    private static func cat(of channel: ChannelID, in book: ChannelBook) -> String? {
        switch channel {
        case .shades:
            return PhoneCat.key(.sit, jacket: nil)
        case .kitten(let kitten):
            guard book.kitten(kitten) != nil else { return nil }
            return cat(of: ChannelSpeakerLook(.kitten(kitten), in: book))
        }
    }

    private static func cat(of look: ChannelSpeakerLook, _ pose: PhoneCat.Pose = .sit) -> String? {
        look.hasCat ? PhoneCat.key(pose, jacket: look.jacket) : nil
    }

    private static func steps(of run: RunWork) -> [String]? {
        let lines = RunWork.Kind.allCases.compactMap { kind -> String? in
            guard let count = run.taken[kind], count > 0 else { return nil }
            switch kind {
            case .read: return count == 1 ? "Read 1 file" : "Read \(count) files"
            case .search: return count == 1 ? "1 search" : "\(count) searches"
            case .edit: return count == 1 ? "1 edit" : "\(count) edits"
            case .command: return count == 1 ? "1 command" : "\(count) commands"
            case .subtask: return count == 1 ? "1 subtask" : "\(count) subtasks"
            case .tool: return count == 1 ? "1 tool" : "\(count) tools"
            }
        }
        return lines.isEmpty ? nil : lines
    }

    private static func markupBlocks(
        for text: String,
        pulls: [String: String],
        workspaceRoots: [String] = [],
        isServer: Bool = false,
        allowWorkspaceFiles: Bool = false
    ) -> [Markup.Block]? {
        if Markup.isPlainText(text) { return nil }
        let blocks = Markup(
            text,
            pulls: pulls,
            workspaceRoots: workspaceRoots,
            isServer: isServer,
            allowWorkspaceFiles: allowWorkspaceFiles
        ).blocks
        if blocks.count == 1, blocks[0].kind == .paragraph, let spans = blocks[0].spans, spans.count == 1 {
            let span = spans[0]
            if span.bold == nil, span.italic == nil, span.code == nil, span.strike == nil, span.link == nil, span.pull == nil, span.file == nil, span.text == text {
                return nil
            }
        }
        return blocks
    }

    private static func containsPullPath(_ text: String) -> Bool {
        let needle: [UInt8] = [0x2F, 0x70, 0x75, 0x6C, 0x6C, 0x2F]
        return text.utf8.withContiguousStorageIfAvailable { bytes -> Bool in
            let count = bytes.count
            guard count >= 6 else { return false }
            let limit = count - 6
            var i = 0
            while i <= limit {
                if bytes[i] == 0x2F,
                   bytes[i + 1] == needle[1],
                   bytes[i + 2] == needle[2],
                   bytes[i + 3] == needle[3],
                   bytes[i + 4] == needle[4],
                   bytes[i + 5] == needle[5] {
                    return true
                }
                i += 1
            }
            return false
        } ?? text.contains("/pull/")
    }

    private static func message(_ message: ChannelMessage, at place: ChannelPlace, in book: ChannelBook, now: Date, context: inout RowBuildContext) -> Row {
        let speaker = context.speaker(message.speaker, in: book)
        let look = speaker.look
        let isLiveWorking = message.isStillGoing && message.text == nil
        let showsWords = context.showsWords(message.threadID, at: place, in: book)
        let working: String?
        if isLiveWorking {
            if message.exchangeID.hasPrefix("route-state:") {
                working = CatWords.routing
            } else if case .working(let on)? = book.waitingOn[message.threadID] {
                working = CatWords.workingOn(on, sayingItsWords: showsWords, now: now)
            } else {
                working = CatWords.workingOn(nil, sayingItsWords: false, now: now)
            }
        } else {
            working = nil
        }
        let run: RunWork? = !look.isYou && showsWords ? context.run(for: message, in: book) : nil
        let steps = run.flatMap(Self.steps(of:))
        let text = message.text
        let files = context.isShadesHome(message.threadID, in: book) ? [] : message.files
        let mayShowFiles = message.kind == .reply && context.mayShowWorkspaceFiles(message.threadID, in: book)
        let catKey = isLiveWorking ? speaker.catWork : speaker.catSit
        let atMillis = millis(message.at)
        let colorHex = speaker.colorHex
        let mineFlag: Bool? = look.isYou ? true : nil

        let hasRemoteHTTPS = text?.range(of: "https://", options: .caseInsensitive) != nil
        if !message.isStillGoing, !message.isSending, !message.canTryAgain, working == nil, message.failure == nil, files.isEmpty, message.workspaceFiles.isEmpty, !hasRemoteHTTPS, let text {
            let relevantPulls = !book.pulls.isEmpty && Self.containsPullPath(text) ? book.pulls : [:]
            let cacheKey = PhoneRowCache.Key(
                id: message.id,
                text: text,
                at: atMillis,
                name: look.name,
                color: colorHex,
                cat: catKey,
                mine: look.isYou,
                earlierNotes: message.earlierNotes,
                reactions: message.reactions,
                steps: steps,
                pulls: relevantPulls
            )
            if let cached = PhoneRowCache.shared.get(cacheKey) { return cached }
            let built = Row(
                kind: "message",
                id: message.id,
                name: look.name,
                detail: message.earlierNotes > 0 ? CatWords.earlierNotes(message.earlierNotes) : nil,
                text: text,
                color: colorHex,
                faded: nil,
                cat: catKey,
                mine: mineFlag,
                working: nil,
                steps: steps,
                failure: nil,
                sending: nil,
                retry: nil,
                at: atMillis,
                files: nil,
                workspaceFiles: nil,
                markup: Self.markupBlocks(for: text, pulls: book.pulls),
                reactions: message.reactions?.map { Choice(label: $0.emoji, value: $0.rawValue) }
            )
            PhoneRowCache.shared.set(cacheKey, row: built)
            return built
        }

        let canPreviewAttachments = context.mayShowWorkspaceFiles(message.threadID, in: book)
        let workspaceFiles = mayShowFiles ? message.workspaceFiles : []
        let exposesThread = (mayShowFiles && !workspaceFiles.isEmpty) || (canPreviewAttachments && hasRemoteHTTPS)
        return Row(
            kind: "message",
            id: message.id,
            name: look.name,
            detail: message.earlierNotes > 0 ? CatWords.earlierNotes(message.earlierNotes) : nil,
            text: text,
            color: colorHex,
            faded: message.isStillGoing || message.isSending ? true : nil,
            cat: catKey,
            mine: mineFlag,
            working: working,
            steps: steps,
            failure: message.failure,
            sending: message.isSending ? true : nil,
            retry: message.canTryAgain ? true : nil,
            at: atMillis,
            thread: exposesThread ? message.threadID : nil,
            files: files.isEmpty ? nil : files.map { file in
                let exposeID = canPreviewAttachments ? file.attachmentID : nil
                return File(
                    name: file.name,
                    picture: file.thumbnail.map { "data:image/jpeg;base64,\($0.base64EncodedString())" },
                    web: file.thumbnail == nil ? file.source?.webAddress?.absoluteString : nil,
                    failed: file.couldntShow ? true : nil,
                    id: exposeID,
                    thread: exposeID != nil ? message.threadID : nil,
                    mime: exposeID != nil ? file.mimeType : nil,
                    size: exposeID != nil ? file.byteCount : nil
                )
            },
            workspaceFiles: workspaceFiles.isEmpty ? nil : workspaceFiles.map { file in
                WorkspaceFileItem(
                    thread: message.threadID,
                    path: file.path,
                    name: WorkspaceFile.safeAttachmentName(file.name, kind: file.kind),
                    kind: file.displayLabel,
                    folder: file.folder,
                    mime: file.mediaType
                )
            },
            markup: text.flatMap {
                Self.markupBlocks(
                    for: $0,
                    pulls: book.pulls,
                    workspaceRoots: mayShowFiles ? message.workspaceRoots : [],
                    isServer: mayShowFiles && message.isOnServer,
                    allowWorkspaceFiles: mayShowFiles
                )
            },
            reactions: message.reactions?.map { Choice(label: $0.emoji, value: $0.rawValue) }
        )
    }

    private static func canOpen(_ thread: String, at place: ChannelPlace, in book: ChannelBook) -> Bool {
        book.knows(thread: thread) && !PhonePlace.staysOnMac(.thread(thread, in: place), in: book)
    }

    private static func showsWords(_ thread: String, at place: ChannelPlace, in book: ChannelBook) -> Bool {
        book.threads[thread] != nil && !PhonePlace.staysOnMac(.thread(thread, in: place), in: book)
    }

    private static func row(_ row: ChannelRow, at place: ChannelPlace, in book: ChannelBook, now: Date, context: inout RowBuildContext) -> Row {
        switch row {
        case .day(let date):
            return Row(kind: "day", text: CatWords.day(date, now: now))
        case .message(let message):
            return self.message(message, at: place, in: book, now: now, context: &context)
        case .parent(let post):
            var row = message(post.parent, at: place, in: book, now: now, context: &context)
            row.kind = "parent"
            row.open = PhonePlace.key(.thread(post.threadID, in: place))
            row.replies = post.replies
            row.lastReply = post.replies > 0 ? post.lastReply.map { CatWords.lastReply($0, now: now) } : nil
            row.faces = post.repliers.prefix(4).map { speaker in
                let look = context.look(for: speaker, in: book)
                return Face(cat: cat(of: look), color: look.hasCat ? nil : look.bubble.map(hex))
            }
            row.waiting = post.needsYou ? true : nil
            row.unread = post.isUnread ? true : nil
            row.working = post.isGoing ? CatWords.workingOn(post.workingOn, sayingItsWords: context.showsWords(post.threadID, at: place, in: book), now: now) : nil
            row.steps = nil
            return row
        case .alsoSent(let message, let threadID, let parent):
            var row = self.message(message, at: place, in: book, now: now, context: &context)
            row.context = CatWords.repliedToThread(parent)
            row.open = PhonePlace.key(.thread(threadID, in: place))
            return row
        case .digest(let digest):
            let look = context.look(for: digest.parent.speaker, in: book)
            let reply = digest.latest.map { latest in
                let look = context.look(for: latest.speaker, in: book)
                return Reply(name: look.name, text: latest.text ?? latest.failure, color: look.bubble.map(hex), cat: cat(of: look), at: millis(latest.at))
            }
            let hidden = PhonePlace.staysOnMac(.thread(digest.threadID, in: place), in: book)
            let title = hidden ? book.name(of: .shades) : (digest.channel.map(book.name) ?? Self.title(ofThread: digest.threadID, book.title(ofThread: digest.threadID), in: book))
            return Row(
                kind: "digest",
                id: digest.threadID,
                title: title,
                name: look.name,
                text: hidden ? Self.title(ofThread: digest.threadID, "", in: book) : digest.parent.text,
                color: look.bubble.map(hex),
                cat: cat(of: look),
                at: millis(digest.parent.at),
                open: hidden ? nil : PhonePlace.key(.thread(digest.threadID, in: place)),
                reply: hidden ? nil : reply,
                more: hidden || digest.more == 0 ? nil : digest.more,
                unread: digest.isUnread
            )
        case .replies(let count):
            return Row(kind: "replies", text: CatWords.replies(count))
        case .new(let count):
            return Row(kind: "new", detail: CatWords.jumpToNew(count), text: CatWords.new)
        case .section(let title, let kind):
            let carryOnAll: Int? = if place == .activity, title == CatWords.inProgress {
                {
                    let count = book.carryOnAllEligible(at: now)
                        .filter { !PhonePlace.staysOnMac(.thread($0.id, in: .activity), in: book) }
                        .count
                    return count >= 2 ? count : nil
                }()
            } else {
                nil
            }
            return Row(kind: "section", title: title, clear: kind?.rawValue, carryOnAll: carryOnAll)
        case .heading(let status):
            return Row(
                kind: "heading",
                name: status.kitten.name,
                detail: "\(status.kitten.role) · \(CatWords.kittenState(status.state))",
                cat: PhoneCat.key(PhoneCat.Pose(status.state), jacket: ChannelSpeakerLook.color(of: status.kitten))
            )
        case .issue(let thread, let waiting):
            let canOpen = Self.canOpen(thread.id, at: .activity, in: book)
            let showsWords = Self.showsWords(thread.id, at: .activity, in: book)
            let isUserStopped = book.isUserStopped(thread)
            let hidden = PhonePlace.staysOnMac(.thread(thread.id, in: .activity), in: book)
            let stopID = !hidden && book.canStop(thread: thread.id) ? thread.id : nil
            let carryOnID = !hidden && stopID == nil && book.canCarryOn(thread, at: now) ? thread.id : nil
            return Row(
                kind: "issue",
                title: Self.title(ofThread: thread.id, thread.title, in: book),
                detail: CatWords.details(thread, waiting, now: now).joined(separator: " · "),
                text: isUserStopped ? CatWords.stopped : waiting.map { CatWords.waitingOn($0, sayingItsWords: showsWords, now: now) },
                dot: isUserStopped ? nil : thread.dot(waiting).map(hex),
                open: canOpen ? PhonePlace.key(.thread(thread.id, in: .activity)) : nil,
                stalled: (!isUserStopped && waiting == .nothing) ? true : nil,
                stop: stopID,
                carryOn: carryOnID
            )
        case .approval(let request):
            let kitten = book.kitten(of: request.id)
            var choices = [Choice(label: "Deny", value: ApprovalDecision.decline.rawValue), Choice(label: "Allow", value: ApprovalDecision.accept.rawValue)]
            if ApprovalPolicy.offersSessionAllow(request.kind) {
                choices.append(Choice(label: "Allow for this session", value: ApprovalDecision.acceptForSession.rawValue))
            }
            choices.append(Self.ignore)
            let title = Self.title(ofThread: book.thread(holding: request.id, else: request.threadID), request.threadTitle, in: book)
            return card("approval", request.shown, kitten: kitten, title: title, text: request.summary, at: request.createdAt, in: book) {
                $0.choices = choices
                $0.footer = CatWords.ignoreLeavesItWaiting
            }
        case .question(let question):
            let kitten = book.kitten(of: question.id)
            let parts = (question.form?.parts ?? []).map { part in
                Part(text: part.text, choices: zip(part.options, part.values).map { Choice(label: $0, value: $1) }, words: part.takesOwnWords, several: part.picksSeveral)
            }
            let text = question.text.isEmpty ? CatWords.unreadableQuestion : question.text
            let title = Self.title(ofThread: book.thread(holding: question.id, else: question.threadID), question.threadTitle, in: book)
            return card("question", question.shown, kitten: kitten, title: title, text: text, at: nil, in: book) {
                $0.parts = parts
                $0.footer = question.form == nil ? CatWords.answerInT3 : nil
            }
        case .report(let entry) where PhonePlace.staysOnMac(entry, in: book):
            return card("report", entry.shown, kitten: nil, title: CatWords.shades, text: CatWords.decisionIsOnMac, at: entry.at, in: book) {
                if entry.change == nil, entry.ask == nil, entry.choice == nil { $0.done = true }
            }
        case .report(let entry) where entry.choice != nil:
            let kitten = book.kitten(of: entry.id)
            let choice = entry.choice!
            let text = CatWords.choiceRow(choice, by: kitten?.name ?? "it")
            return card("choose", entry.shown, kitten: kitten, title: choice.choose, text: text, at: entry.at, in: book) {
                $0.answer = choice.review
                $0.footer = CatWords.whereYourAnswerIs(entry)
                $0.sending = book.waiting.sendingAnswers.contains(entry.id) ? true : nil
                $0.failedAt = entry.answerFailedAt.map(millis)
                $0.open = PhonePlace.reply(to: entry)
                $0.choices = choice.options.enumerated().map { index, option in
                    Choice(label: option.label, value: String(index), does: option.does)
                }
            }
        case .report(let entry) where entry.change == nil && entry.ask != nil:
            let kitten = book.kitten(of: entry.id)
            let ask = entry.ask!
            let text = CatWords.askRow(ask, decision: ask.readFromWords ? entry.text : nil, by: kitten?.name ?? "it")
            return card("ask", entry.shown, kitten: kitten, title: entry.threadTitle, text: text, at: entry.at, in: book) {
                $0.answer = ask.review
                $0.footer = CatWords.whereYourAnswerIs(entry)
                $0.sending = book.waiting.sendingAnswers.contains(entry.id) ? true : nil
                $0.failedAt = entry.answerFailedAt.map(millis)
                $0.open = ask.readFromWords ? PhonePlace.reply(to: entry) : nil
                $0.choices = [Choice(label: "Deny", value: ApprovalDecision.decline.rawValue), Choice(label: "Allow", value: ApprovalDecision.accept.rawValue)]
                    + (ask.readFromWords ? [Choice(label: "Reply", value: Self.replyChoice)] : []) + [Self.ignore]
            }
        case .report(let entry) where entry.change != nil:
            let kitten = book.kitten(of: entry.id)
            let change = entry.change!
            let title = CatWords.changeTitle(change)
            let detail = CatWords.changeCard(change, by: kitten?.name ?? "The kitten")
            return card("change", entry.shown, kitten: kitten, title: title, text: detail, at: entry.at, in: book) {
                $0.markup = Self.markupBlocks(for: detail, pulls: [:])
                $0.answer = change.problem == nil ? (change.review ?? CatWords.notReviewed) : nil
                var choices = [Choice(label: "Deny", value: ApprovalDecision.decline.rawValue, does: "Decline this settings change.")]
                if change.problem == nil {
                    choices.append(Choice(label: "Allow", value: ApprovalDecision.accept.rawValue, does: "Apply this change to the settings file."))
                }
                choices.append(Choice(label: CatWords.ignore, value: Self.ignore.value, does: "Dismiss this card without changing the file."))
                $0.choices = choices
            }
        case .report(let entry):
            let kitten = book.kitten(of: entry.id)
            return card("report", entry.shown, kitten: kitten, title: entry.threadTitle, text: CatWords.reportText(entry), at: entry.at, in: book) {
                $0.answer = CatWords.reportAnswer(entry)
                $0.footer = entry.repliedAt == nil ? nil : CatWords.inboxSent
                $0.done = entry.kind == .decision
                $0.open = PhonePlace.reply(to: entry)
                $0.choices = [Choice(label: entry.kind == .decision ? "Reply" : "Ask", value: Self.replyChoice)]
            }
        case .routed(let route):
            let kitten = route.kittenID.flatMap { book.kitten($0) }
            let kittenName = kitten?.name ?? route.kittenName
            let catKey = kitten.map { PhoneCat.key(.sit, jacket: ChannelSpeakerLook.color(of: $0)) } ?? PhoneCat.key(.sit, jacket: nil)
            let open: String? = route.threadID.flatMap { threadID in
                let home: ChannelPlace = (book.home(ofThread: threadID) ?? kitten.map(ChannelID.of)).map(ChannelPlace.channel) ?? .channel(.shades)
                return PhonePlace.opening(.thread(threadID, in: home), in: book).map(PhonePlace.key)
            }
            let title: String?
            if let threadID = route.threadID {
                if open != nil {
                    let liveTitle = Self.title(ofThread: threadID, book.title(ofThread: threadID), in: book)
                    title = liveTitle.isEmpty ? route.threadTitle : liveTitle
                } else {
                    title = ChannelRows.firstWords(of: route.asked)
                }
            } else {
                title = route.threadTitle
            }
            let detail = CatWords.routeNote(route) ?? (open == nil && route.threadID != nil ? CatWords.routeOnMacNote : nil)
            return Row(
                kind: "routed",
                id: "route-card:\(route.id)",
                title: title,
                name: CatWords.routeAction(route, kittenName: kittenName),
                detail: detail,
                cat: catKey,
                at: millis(route.updatedAt),
                open: open
            )
        case .note(let text):
            return Row(kind: "note", text: text)
        case .older(let isLoading):
            return Row(kind: "older", text: isLoading ? CatWords.loadingOlder : CatWords.loadOlder, done: isLoading)
        }
    }

    static func title(ofThread id: String, _ title: String, in book: ChannelBook) -> String {
        if book.home(ofThread: id).map({ $0 != .shades }) ?? (book.listed[id] != nil) { return title }
        guard let parent = book.threads[id]?.parent, parent.speaker == .you, let words = parent.text else { return CatWords.shades }
        return ChannelRows.firstWords(of: words)
    }

    static let ignore = Choice(label: CatWords.ignore, value: "ignore")
    static let replyChoice = "reply"

    private static func card(_ kind: String, _ shown: ShownCard, kitten: Kitten?, title: String, text: String, at: Date?, in book: ChannelBook, _ fill: (inout Row) -> Void) -> Row {
        let look = ChannelSpeakerLook(kitten.map { .kitten($0.id) } ?? .someoneElse, in: book)
        var row = Row(
            kind: kind,
            id: shown.id,
            title: kitten.map { "\($0.name) · \(ChannelBook.title(of: title, owner: $0))" } ?? title,
            name: look.name,
            text: text,
            cat: cat(of: look, .alert),
            at: at.map(millis),
            shown: shown.proof
        )
        fill(&row)
        return row
    }

    private static func millis(_ date: Date) -> Double {
        (date.timeIntervalSince1970 * 1000).rounded()
    }

    private static func hex(_ color: UInt32) -> String {
        Opal.hex(color)
    }
}

extension PhoneView {
    func since(_ shown: PhoneView?) -> PhoneView {
        guard let shown else { return self }
        var before: [String: Row] = [:]
        var twice: Set<String> = []
        for row in shown.rows {
            guard let id = row.id else { continue }
            if before.updateValue(row, forKey: id) != nil { twice.insert(id) }
        }
        var sent = self
        sent.rows = rows.map { row in
            guard let id = row.id, !twice.contains(id), before[id] == row else { return row }
            return Row(kind: "same", id: id)
        }
        return sent
    }

    func parts() -> [Data] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var bare = self
        bare.rows = []
        guard let whole = try? encoder.encode(bare), let at = whole.range(of: Data(#""rows":[]"#.utf8)) else { return [] }
        var parts: [Data] = []
        parts.reserveCapacity(rows.count + 2)
        parts.append(Data(whole[..<(at.upperBound - 1)]))
        var sameBatch = Data()
        for (index, row) in rows.enumerated() {
            if row.kind == "same", let id = row.id {
                Self.appendSameRow(id: id, leadingComma: index > 0, to: &sameBatch)
                continue
            }
            if !sameBatch.isEmpty {
                parts.append(sameBatch)
                sameBatch = Data()
            }
            guard var pieces = Self.pieces(of: row, encoder) else { return [] }
            if index > 0 { pieces[0] = Data(",".utf8) + pieces[0] }
            parts += pieces
        }
        if !sameBatch.isEmpty {
            parts.append(sameBatch)
        }
        parts.append(Data(whole[(at.upperBound - 1)...]))
        return parts
    }

    private static func appendSameRow(id: String, leadingComma: Bool, to buffer: inout Data) {
        if leadingComma { buffer.append(0x2C) }
        buffer.append(contentsOf: #"{"id":""#.utf8)
        for byte in id.utf8 {
            switch byte {
            case 0x22: buffer.append(contentsOf: #"\""#.utf8)
            case 0x5C: buffer.append(contentsOf: #"\\"#.utf8)
            case 0x2F: buffer.append(contentsOf: #"\/"#.utf8)
            case 0x08: buffer.append(contentsOf: #"\b"#.utf8)
            case 0x0C: buffer.append(contentsOf: #"\f"#.utf8)
            case 0x0A: buffer.append(contentsOf: #"\n"#.utf8)
            case 0x0D: buffer.append(contentsOf: #"\r"#.utf8)
            case 0x09: buffer.append(contentsOf: #"\t"#.utf8)
            case 0x00..<0x20:
                buffer.append(contentsOf: String(format: "\\u%04x", byte).utf8)
            default:
                buffer.append(byte)
            }
        }
        buffer.append(contentsOf: #"","kind":"same"}"#.utf8)
    }

    private static func pieces(of row: Row, _ encoder: JSONEncoder) -> [Data]? {
        let dropText = row.markup != nil && (row.kind == "message" || row.kind == "parent")
        if !dropText, row.title == nil, row.answer == nil, row.reply == nil, row.context == nil, row.working == nil {
            guard let body = try? encoder.encode(row) else { return nil }
            return [body]
        }
        var rest = row
        if dropText { rest.text = nil }
        (rest.title, rest.answer, rest.reply, rest.context, rest.working) = (nil, nil, nil, nil, nil)
        guard var body = try? encoder.encode(rest) else { return nil }
        var apart: [Data] = []
        for (key, value) in [("title", row.title), ("answer", row.answer), ("context", row.context), ("working", row.working)] {
            guard let value else { continue }
            guard let json = try? encoder.encode(value) else { return nil }
            apart.append(Data(",\"\(key)\":".utf8) + json)
        }
        if let reply = row.reply {
            guard let json = try? encoder.encode(reply) else { return nil }
            apart.append(Data(",\"reply\":".utf8) + json)
        }
        guard !apart.isEmpty else { return [body] }
        body.removeLast()
        apart[apart.count - 1] += Data("}".utf8)
        return [body] + apart
    }
}

private final class PhoneRowCache: @unchecked Sendable {
    struct Key: Hashable {
        var id: String
        var text: String
        var at: Double
        var name: String
        var color: String?
        var cat: String?
        var mine: Bool
        var earlierNotes: Int
        var reactions: [Reaction]?
        var steps: [String]?
        var pulls: [String: String]
    }

    static let shared = PhoneRowCache()
    private static let limit = 2048
    private let lock = NSLock()
    private var entries: [Key: PhoneView.Row] = [:]

    func get(_ key: Key) -> PhoneView.Row? {
        lock.withLock { entries[key] }
    }

    func set(_ key: Key, row: PhoneView.Row) {
        lock.withLock {
            if entries.count >= Self.limit { entries.removeAll(keepingCapacity: true) }
            entries[key] = row
        }
    }
}
