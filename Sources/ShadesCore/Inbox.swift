import Foundation

public struct InboxEntry: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        case decision, shipped, note
    }

    public var id: String
    public var kind: Kind
    public var text: String
    public var threadID: String
    public var threadTitle: String
    public var at: Date
    public var repliedAt: Date?
    public var answer: String?
    public var earlierAnswers: [String]?
    public var isEarlier: Bool?
    public var questionID: String?
    public var change: ChangeRequest?
    public var ask: AskRequest?
    public var choice: ChoiceRequest?
    public var raisedAt: Date?
    public var turnSeenAt: Date?
    public var pullRequest: Int?
    public var saidInBubble: Bool?
    public var answerFailedAt: Date?
    public var askedIn: String?
    var sharesAskedIn: [String: String]?
    var answeredAt: Date?

    public init(
        id: String,
        kind: Kind,
        text: String,
        threadID: String,
        threadTitle: String,
        at: Date,
        repliedAt: Date? = nil,
        answer: String? = nil,
        questionID: String? = nil,
        change: ChangeRequest? = nil,
        ask: AskRequest? = nil,
        choice: ChoiceRequest? = nil,
        raisedAt: Date? = nil,
        turnSeenAt: Date? = nil,
        pullRequest: Int? = nil,
        saidInBubble: Bool? = nil,
        askedIn: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.text = text
        self.threadID = threadID
        self.threadTitle = threadTitle
        self.at = at
        self.repliedAt = repliedAt
        self.answer = answer
        self.questionID = questionID
        self.change = change
        self.ask = ask
        self.choice = choice
        self.raisedAt = raisedAt
        self.turnSeenAt = turnSeenAt
        self.pullRequest = pullRequest
        self.saidInBubble = saidInBubble
        self.askedIn = askedIn
    }

    public var needsYou: Bool { kind == .decision && repliedAt == nil }

    public var saysSomethingNewerThanItsText: Bool { kind != .decision && (answer != nil || isEarlier == true) }

    public var isStanding: Bool { change != nil || ask?.readFromWords == false || choice != nil }

    public var newsAt: Date { [at, raisedAt, answeredAt].compactMap { $0 }.max()! }

    func isAsked(by thread: String) -> Bool {
        threadID == thread || change?.alsoAskedIn.contains(thread) == true
    }

    func asksForSame(as other: InboxEntry) -> Bool {
        if let change, let asked = other.change {
            return !change.file.isEmpty && (change.file, change.replace) == (asked.file, asked.replace)
        }
        return isStanding && other.isStanding && change == nil && other.change == nil && mark(in: threadID) == other.mark(in: threadID)
    }

    var followsItsThread: Bool { kind == .decision && !isStanding }

    public var requests: [(id: String, thread: String)] {
        ([threadID] + (change?.alsoAskedIn ?? [])).compactMap { thread in request(sharedBy: thread).map { ($0, thread) } }
    }

    mutating func noteShare(_ thread: String, askedIn run: String?) {
        var runs = sharesAskedIn ?? [:]
        runs[thread] = run
        sharesAskedIn = runs.isEmpty ? nil : runs
    }
}

public struct UnsentAnswer: Codable, Hashable, Sendable {
    public var id: String
    public var threadID: String
    public var text: String
    public var at: Date
    public var isOnServer: Bool

    public init(id: String, threadID: String, text: String, at: Date, isOnServer: Bool) {
        self.id = id
        self.threadID = threadID
        self.text = text
        self.at = at
        self.isOnServer = isOnServer
    }
}

public struct Inbox: Codable, Equatable, Sendable {
    public private(set) var entries: [InboxEntry] = []
    private var since: Date
    private var handled: [String: String] = [:]
    private var read: [String: String]?
    private var readTo: [String: String]?
    private var markedUnread: Set<String>?
    private var corrections: Set<String>?
    private var general: [String: Date]?
    private var withShades: [String: Date]?
    private var answeredInGeneral: [String: Date]?
    private var alsoShownInGeneral: [String: ShownInGeneral]?
    private var missed: [Missed]?
    private var alsoShown: [String: Date]?
    private var shownOnPhone: [String: Date]?
    private var reacted: [String: Reacted]?
    private var forYou: [String: Date]?
    private var requests: FiledRequests?
    private var upward: [String: PassedUp]?
    private var readingsAreChecked: Bool?
    private var toServer: SentToServer?
    private var pinned: [String: Date]?
    private var routes: [ShadesRoute]?
    private var stoppedByYou: [String: String]?
    private var storedIdeas: [IdeaEntry]?
    private var dismissedIdeas: [SuppressedIdea]?
    private var appRelays: [String: AppRelay]?
    private var onServer: [String]?
    private var unsent: [UnsentAnswer]?
    private var settled: [String: SettledRequest]?
    private var refused: [String: Int]?
    public private(set) var yourThreadsSince: Date?
    public var record = WaitingRecord()
    private var appWrites: [String: [Date]] = [:]

    private enum CodingKeys: String, CodingKey {
        case entries, since, handled, read, readTo, markedUnread, corrections, general, withShades, answeredInGeneral
        case alsoShownInGeneral, missed, alsoShown, shownOnPhone, reacted, forYou, requests, upward, readingsAreChecked, toServer, pinned, routes, stoppedByYou, storedIdeas, dismissedIdeas, appRelays, onServer, unsent, settled, refused, yourThreadsSince
    }

    public static let placesKept = 300
    public static let routesKept = 100
    public static let maxIdeasPerKitten = 6
    public static let ideaSuppressionDays: TimeInterval = 30 * 86_400
    public static let unsentAnswersKept = 100

    public var ideas: [IdeaEntry] { storedIdeas ?? [] }
    public var suppressedIdeas: [SuppressedIdea] { dismissedIdeas ?? [] }

    public init(since: Date) {
        self.since = since
        requests = FiledRequests(since: since)
        readingsAreChecked = true
    }

    public var messagesThreads: [String: Date] {
        get { general ?? [:] }
        set { general = Self.newest(newValue) }
    }

    public var catsWork: [String: Date] {
        get { withShades ?? [:] }
        set { withShades = Self.newest(newValue) }
    }

    public var onPhone: [String: Date] {
        get { shownOnPhone ?? [:] }
        set { shownOnPhone = Self.newest(newValue) }
    }

    public var shadesRoutes: [ShadesRoute] {
        get { routes ?? [] }
        set {
            var ordered = newValue
            ordered.sort { $0.at < $1.at }
            let trimmed = Array(ordered.suffix(Self.routesKept))
            routes = trimmed.isEmpty ? nil : trimmed
        }
    }

    public mutating func recordRoute(_ route: ShadesRoute) {
        var list = shadesRoutes
        if let index = list.firstIndex(where: { $0.id == route.id }) {
            list[index] = route
        } else {
            list.append(route)
        }
        shadesRoutes = list
    }

    public mutating func updateRoute(_ id: String, at date: Date, _ change: (inout ShadesRoute) -> Void) {
        var list = shadesRoutes
        guard let index = list.firstIndex(where: { $0.id == id }) else { return }
        change(&list[index])
        list[index].updatedAt = date
        shadesRoutes = list
    }

    @discardableResult
    public mutating func failInterruptedRoutes(at date: Date, note: String) -> Bool {
        var list = shadesRoutes
        var changed = false
        for index in list.indices where list[index].kind == .routing {
            list[index].kind = .failed
            list[index].note = list[index].note ?? note
            list[index].updatedAt = date
            changed = true
        }
        if changed { shadesRoutes = list }
        return changed
    }

    public var away: [Missed] {
        get { missed ?? [] }
        set { missed = newValue.filter { if case .line = $0 { false } else { true } } }
    }

    public var alsoSent: [String: Date] {
        get { alsoShown ?? [:] }
        set { alsoShown = Self.newest(newValue) }
    }

    public var reactions: [String: [Reaction]] {
        (reacted ?? [:]).compactMapValues { kept in
            let reactions = kept.reactions.compactMap(Reaction.init(rawValue:))
            return reactions.isEmpty ? nil : reactions
        }
    }

    public mutating func react(_ reaction: Reaction, to message: String, at date: Date) {
        var reacted = self.reacted ?? [:]
        var kept = reacted[message] ?? Reacted(reactions: [], at: date)
        if kept.reactions.contains(reaction.rawValue) {
            kept.reactions.removeAll { $0 == reaction.rawValue }
        } else {
            kept.reactions.append(reaction.rawValue)
            kept.at = date
        }
        reacted[message] = kept.reactions.isEmpty ? nil : kept
        self.reacted = Self.newest(reacted) { $0.at }
    }

    private struct Reacted: Codable, Equatable, Sendable {
        var reactions: [String]
        var at: Date
    }

    private struct ShownInGeneral: Codable, Equatable, Sendable {
        var thread: String
        var at: Date
    }

    private struct AppRelay: Codable, Equatable, Sendable {
        var started: Date
        var ended: Date
    }

    public static let relayClockSlack: TimeInterval = 30

    private static func newest(_ ids: [String: Date]) -> [String: Date] {
        newest(ids) { $0 }
    }

    private static func newest<Kept>(_ ids: [String: Kept], at: (Kept) -> Date) -> [String: Kept] {
        guard ids.count > placesKept else { return ids }
        let kept = ids.sorted { (at($0.value), $0.key) > (at($1.value), $1.key) }.prefix(placesKept)
        return Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
    }

    public func owes(_ thread: AgentThread) -> Bool {
        guard thread.status == .completed || thread.status == .failed || thread.turnEnded,
              let run = thread.lastRunID,
              handled[thread.id] != run
        else { return false }
        return (thread.lastRunEndedAt ?? thread.updatedAt) >= since
    }

    public mutating func readYourThreads(_ isOn: Bool, from date: Date) {
        yourThreadsSince = isOn ? yourThreadsSince ?? date : nil
    }

    public func owesYours(_ thread: AgentThread) -> Bool {
        guard let start = yourThreadsSince else { return false }
        return owes(thread) && (thread.lastRunEndedAt ?? thread.updatedAt) >= start
    }

    public func unreadRuns(in ended: [EndedRun], before thread: AgentThread, at date: Date, since reach: Date? = nil) -> [EndedRun] {
        let earlier = ended.prefix { $0.id != thread.lastRunID }
        guard let last = handled[thread.id] else {
            let start = max(since, reach ?? date.addingTimeInterval(-Self.newThreadReach))
            return earlier.filter { ($0.endedAt ?? .distantPast) >= start }
        }
        return earlier.lastIndex { $0.id == last }.map { Array(earlier[($0 + 1)...]) } ?? []
    }

    private static let newThreadReach: TimeInterval = 24 * 3600

    public var passedUp: [String: PassedUp] { upward ?? [:] }

    public mutating func passUp(_ threadID: String, _ passed: PassedUp?) {
        var upward = passedUp
        upward[threadID] = passed
        self.upward = upward.isEmpty ? nil : upward
    }

    public func isAskingYou(_ threadID: String) -> Bool {
        entries.contains { $0.threadID == threadID && $0.followsItsThread && $0.needsYou }
    }

    public func needsYou(_ threadID: String) -> Bool {
        entries.contains { $0.needsYou && $0.isAsked(by: threadID) }
    }

    public func askedYou(_ threadID: String, since date: Date) -> Bool {
        entries.contains { $0.threadID == threadID && $0.followsItsThread && ($0.raisedAt ?? $0.at) >= date }
    }

    public mutating func stoppedAsking(_ threadID: String, at date: Date) {
        let before = waiting
        entries.removeAll { $0.threadID == threadID && $0.followsItsThread && $0.needsYou }
        log(since: before, at: date, leaving: .reportDidntAsk)
    }

    public func mayHoldMissingRequests(_ thread: AgentThread, at date: Date, lastRan: Date = .distantPast) -> Bool {
        let start = filedRequests.start(at: date)
        if thread.status.isActive { return start <= date }
        return (thread.lastRunEndedAt ?? thread.updatedAt) >= max(start, lastRan.addingTimeInterval(-Self.lookBack))
    }

    public func missingRequests(in ended: [EndedRun], at date: Date) -> [EndedRun] {
        filedRequests.missing(from: ended, at: date)
    }

    public mutating func filedRequests(of run: EndedRun, at date: Date) {
        var requests = filedRequests
        requests.file(run, at: date)
        self.requests = requests
    }

    public mutating func sendsBack(_ run: EndedRun, of threadID: String, unreadable: Bool, at date: Date) -> Bool {
        var requests = filedRequests
        defer { self.requests = requests }
        return requests.sendsBack(run, of: threadID, unreadable: unreadable, at: date)
    }

    public mutating func didntSendBack(to threadID: String, at date: Date) {
        var requests = filedRequests
        requests.didntSendBack(to: threadID, at: date)
        self.requests = requests
    }

    public var sentToServer: SentToServer {
        get { toServer ?? SentToServer() }
        set { toServer = newValue }
    }

    private static let lookBack: TimeInterval = 3600

    private var filedRequests: FiledRequests { requests ?? FiledRequests(since: since) }

    private var waiting: [InboxEntry] { entries.filter(\.needsYou) }

    private mutating func log(
        since before: [InboxEntry],
        at date: Date,
        leaving exit: WaitingVisit.Exit,
        exits: [String: WaitingVisit.Exit] = [:],
        entering: (startedBy: WaitingVisit.Starter, held: Bool, source: WaitingVisit.Source)? = nil
    ) {
        let now = waiting
        let still = Set(now.map(\.id))
        let was = Set(before.map(\.id))
        for entry in before where !still.contains(entry.id) { record.left(entry.id, exits[entry.id] ?? exit, at: date) }
        guard let entering else { return }
        for entry in now where !was.contains(entry.id) {
            record.entered(entry, startedBy: entering.startedBy, held: entering.held, source: entering.source, at: date)
        }
    }

    private static func raised(_ thread: AgentThread, filedAt date: Date) -> Date {
        min(date, thread.lastRunEndedAt ?? date)
    }

    private static func openPullRequest(of thread: AgentThread) -> Int? {
        thread.pullRequest.flatMap { $0.isOpen ? $0.number : nil }
    }

    @discardableResult
    public mutating func file(_ sorted: SortedReport, from thread: AgentThread, startedBy: WaitingVisit.Starter, at: Date, id: () -> String) -> Bool {
        guard let run = thread.lastRunID, handled[thread.id] != run else { return false }
        handled[thread.id] = run
        let before = waiting

        func add(_ kind: InboxEntry.Kind, _ text: String) {
            entries.append(InboxEntry(
                id: id(), kind: kind, text: text, threadID: thread.id, threadTitle: thread.title, at: at,
                raisedAt: Self.raised(thread, filedAt: at), pullRequest: Self.openPullRequest(of: thread)
            ))
        }
        guard sorted.decision != nil || sorted.shipped != nil else {
            guard let note = sorted.note else { return false }
            newerWordsCame(from: thread.id)
            if let row = rowYouAskedOn(from: thread.id) {
                answer(row, with: note, youAsked: true, at: at)
                entries[row].repliedAt = nil
                entries[row].answerFailedAt = nil
                entries[row].raisedAt = Self.raised(thread, filedAt: at)
                log(since: before, at: at, leaving: .reportDidntAsk, entering: (startedBy, thread.turnEnded, .answerToYou))
                return true
            }
            if !sorted.isOpening { entries.removeAll { $0.threadID == thread.id && $0.followsItsThread } }
            if let row = entries.lastIndex(where: { $0.threadID == thread.id && $0.kind != .decision && !$0.isStanding && $0.ask == nil }) {
                answer(row, with: note, youAsked: false, at: at)
            } else {
                add(.note, note)
            }
            log(since: before, at: at, leaving: .reportDidntAsk)
            return false
        }

        newerWordsCame(from: thread.id)
        let asking = sorted.decision.map { [$0, sorted.note].compactMap { $0 }.joined(separator: " ") }
        if let asking, let open = entries.firstIndex(where: { $0.threadID == thread.id && $0.followsItsThread && $0.needsYou }) {
            update(open, to: asking, from: thread, at: at)
            if let shipped = sorted.shipped { add(.shipped, shipped) }
            return false
        }
        entries.removeAll { $0.threadID == thread.id && $0.followsItsThread }
        for index in entries.indices where entries[index].threadID == thread.id {
            entries[index].repliedAt = nil
        }
        if let asking { add(.decision, asking) }
        if let shipped = sorted.shipped { add(.shipped, [shipped, sorted.decision == nil ? sorted.note : nil].compactMap { $0 }.joined(separator: " ")) }
        let source: WaitingVisit.Source = thread.status == .failed ? .failedRun : .sorter
        log(since: before, at: at, leaving: .superseded, entering: (startedBy, thread.turnEnded, source))
        return true
    }

    public mutating func fileSaid(_ sorted: SortedReport, from thread: AgentThread, at: Date, id: () -> String) -> Bool {
        func bumped(_ text: String) -> Bool {
            guard let row = entries.lastIndex(where: { $0.threadID == thread.id && ($0.answer ?? $0.text) == text }) else { return false }
            entries[row].at = at
            entries[row].isEarlier = nil
            return true
        }
        let askedOn = sorted.decision == nil ? rowYouAskedOn(from: thread.id) : nil
        if let shipped = sorted.shipped {
            newerWordsCame(from: thread.id)
            let text = [shipped, sorted.decision == nil ? sorted.note : nil].compactMap { $0 }.joined(separator: " ")
            if let askedOn {
                if entries[askedOn].followsItsThread { entries.remove(at: askedOn) } else { entries[askedOn].repliedAt = nil }
            }
            if !bumped(text) {
                entries.append(InboxEntry(id: id(), kind: .shipped, text: text, threadID: thread.id, threadTitle: thread.title, at: at, saidInBubble: true))
            }
            return true
        }
        guard sorted.decision == nil, let note = sorted.note else { return false }
        newerWordsCame(from: thread.id)
        if let row = askedOn {
            if entries[row].followsItsThread {
                entries[row].kind = .note
                entries[row].saidInBubble = true
            }
            answer(row, with: note, youAsked: true, at: at)
            entries[row].repliedAt = nil
        } else if bumped(note) {
            return true
        } else if let row = entries.lastIndex(where: { $0.threadID == thread.id && $0.kind != .decision && !$0.isStanding && $0.ask == nil }) {
            answer(row, with: note, youAsked: false, at: at)
        } else {
            entries.append(InboxEntry(id: id(), kind: .note, text: note, threadID: thread.id, threadTitle: thread.title, at: at, saidInBubble: true))
        }
        return true
    }

    @discardableResult
    public mutating func flag(_ decision: String, from thread: AgentThread, startedBy: WaitingVisit.Starter, at: Date, id: String) -> String {
        newerWordsCame(from: thread.id)
        if let open = entries.firstIndex(where: { $0.threadID == thread.id && $0.followsItsThread && $0.needsYou }) {
            update(open, to: decision, from: thread, at: at)
            return entries[open].id
        }
        let before = waiting
        entries.removeAll { $0.threadID == thread.id && $0.followsItsThread }
        entries.append(InboxEntry(
            id: id, kind: .decision, text: decision, threadID: thread.id, threadTitle: thread.title, at: at,
            raisedAt: Self.raised(thread, filedAt: at), pullRequest: Self.openPullRequest(of: thread)
        ))
        log(since: before, at: at, leaving: .superseded, entering: (startedBy, thread.turnEnded, .sorter))
        return id
    }

    private mutating func newerWordsCame(from threadID: String) {
        for index in entries.indices where entries[index].threadID == threadID && entries[index].kind != .decision {
            entries[index].isEarlier = true
        }
    }

    private mutating func answer(_ index: Int, with note: String, youAsked: Bool, at date: Date) {
        let before = youAsked ? [] : [entries[index].answer].compactMap { $0 } + (entries[index].earlierAnswers ?? [])
        entries[index].earlierAnswers = before.isEmpty ? nil : before
        entries[index].answer = note
        entries[index].answeredAt = date
        entries[index].isEarlier = nil
    }

    private mutating func update(_ index: Int, to text: String, from thread: AgentThread, at date: Date) {
        entries[index].text = text
        entries[index].ask = nil
        entries[index].answer = nil
        entries[index].answerFailedAt = nil
        entries[index].raisedAt = Self.raised(thread, filedAt: date)
        entries[index].pullRequest = Self.openPullRequest(of: thread)
        record.updated(entries[index].id, to: text)
    }

    public mutating func ask(_ entry: InboxEntry, startedBy: WaitingVisit.Starter, held: Bool, title: (String) -> String? = { _ in nil }) {
        var before = waiting
        let again = entries.first { $0.needsYou && $0.threadID == entry.threadID && $0.asksForSame(as: entry) }?.id
        add(asked: entry, title: title)
        if let again, !entries.contains(where: { $0.id == again }), entries.contains(where: { $0.id == entry.id && $0.needsYou }) {
            record.renamed(again, to: entry.id)
            before = before.map { $0.id == again ? entry : $0 }
        }
        log(since: before, at: entry.at, leaving: .superseded, entering: (startedBy, held, .requestCard))
    }

    private mutating func add(asked entry: InboxEntry, title: (String) -> String?) {
        guard entry.isStanding, !entries.contains(where: { $0.id == entry.id }) else { return }
        for index in entries.indices.reversed() where entries[index].isAsked(by: entry.threadID) && entries[index].asksForSame(as: entry) {
            leave(index, by: entry.threadID, title: title)
        }
        guard !isSettled(entry.request, words: entry.wordsMark) else { return }
        guard let change = entry.change else { return entries.append(entry) }
        let same = entries.firstIndex { other in
            guard let asked = other.change, asked.problem == nil, change.problem == nil else { return false }
            return (asked.file, asked.replace, asked.with) == (change.file, change.replace, change.with)
        }
        guard let same else { return entries.append(entry) }
        if entries[same].threadID != entry.threadID, entries[same].change?.alsoAskedIn.contains(entry.threadID) == false {
            entries[same].change?.alsoAskedIn.append(entry.threadID)
            entries[same].noteShare(entry.threadID, askedIn: entry.askedIn)
        }
    }

    public mutating func withdraw(_ asked: String, file: String?, by thread: String, at date: Date, title: (String) -> String? = { _ in nil }) {
        let before = waiting
        for index in entries.indices.reversed() where entries[index].isAsked(by: thread) {
            let entry = entries[index]
            let named = entry.change.map { !$0.file.isEmpty && ($0.file == asked || $0.file == file) }
                ?? (entry.isStanding && (entry.ask.map { AnswerID.sameText($0.ask, asked) } == true || entry.choice.map { AnswerID.sameText($0.choose, asked) } == true))
            if named { leave(index, by: thread, title: title) }
        }
        log(since: before, at: date, leaving: .withdrawn)
        withdrawIdea(asked, by: thread)
    }

    public func isIdeaSuppressed(_ idea: String, by ownerKey: String, at date: Date) -> Bool {
        let fp = IdeaRequest.fingerprint(of: idea)
        guard !fp.isEmpty else { return false }
        return suppressedIdeas.contains { $0.kittenID == ownerKey && $0.fingerprint == fp && $0.until > date }
    }

    @discardableResult
    public mutating func fileIdea(_ entry: IdeaEntry, at date: Date) -> Bool {
        pruneSuppressedIdeas(at: date)
        let fp = IdeaRequest.fingerprint(of: entry.idea.idea)
        guard !fp.isEmpty else { return false }
        let owner = entry.ownerKey
        if settledRequests[entry.request]?.saidNo == true { suppress(.init(entry), at: date) }
        guard !isSettled(entry.request, words: entry.wordsMark), !isIdeaSuppressed(entry.idea.idea, by: owner, at: date) else { return false }
        var list = ideas
        if let same = list.firstIndex(where: { $0.ownerKey == owner && IdeaRequest.isSame($0.idea.idea, entry.idea.idea) }) {
            guard entry.asksAgain(for: list[same]) else { return false }
            list.remove(at: same)
        }
        list.append(entry)
        let owned = list.enumerated().filter { $0.element.ownerKey == owner }
        if owned.count > Self.maxIdeasPerKitten {
            let keepIDs = Set(
                owned
                    .sorted { ($0.element.at, $0.offset) > ($1.element.at, $1.offset) }
                    .prefix(Self.maxIdeasPerKitten)
                    .map(\.element.id)
            )
            list.removeAll { $0.ownerKey == owner && !keepIDs.contains($0.id) }
        }
        storedIdeas = list.isEmpty ? nil : list
        return list.contains { $0.id == entry.id }
    }

    @discardableResult
    public mutating func removeIdea(_ id: String, suppressForDays: Bool = false, ignoredWords: String? = nil, at date: Date) -> IdeaEntry? {
        var list = ideas
        guard let index = list.firstIndex(where: { $0.id == id }) else { return nil }
        let removed = list.remove(at: index)
        storedIdeas = list.isEmpty ? nil : list
        let idea = SettledRequest.Idea(removed)
        keepSettled(removed.request, in: removed.threadID, saidNo: suppressForDays, idea: idea, ignoredWords: ignoredWords, at: date)
        if suppressForDays { suppress(idea, at: date) }
        return removed
    }

    private mutating func suppress(_ idea: SettledRequest.Idea, at date: Date) {
        pruneSuppressedIdeas(at: date)
        guard !idea.fingerprint.isEmpty else { return }
        var suppressed = suppressedIdeas
        suppressed.removeAll { $0.kittenID == idea.owner && $0.fingerprint == idea.fingerprint }
        suppressed.append(SuppressedIdea(kittenID: idea.owner, fingerprint: idea.fingerprint, until: date.addingTimeInterval(Self.ideaSuppressionDays)))
        dismissedIdeas = suppressed
    }

    public mutating func withdrawIdea(_ written: String, by thread: String) {
        var list = ideas
        guard !list.isEmpty else { return }
        let asked = ChangeRequests.clipped(written, to: ChangeRequests.ideaLimit)
        list.removeAll { entry in
            entry.threadID == thread && (entry.idea.idea == asked || IdeaRequest.isSame(entry.idea.idea, written))
        }
        storedIdeas = list.isEmpty ? nil : list
    }

    private mutating func pruneSuppressedIdeas(at date: Date) {
        guard var suppressed = dismissedIdeas else { return }
        suppressed.removeAll { $0.until <= date }
        dismissedIdeas = suppressed.isEmpty ? nil : suppressed
    }

    public mutating func cantBeMade(_ id: String, because reason: String, row: String) {
        guard let index = entries.firstIndex(where: { $0.id == id }), entries[index].change?.problem == nil else { return }
        entries[index].change?.problem = reason
        entries[index].change?.review = nil
        entries[index].text = row
    }

    private mutating func leave(_ index: Int, by thread: String, title: (String) -> String?) {
        guard var change = entries[index].change, !change.alsoAskedIn.isEmpty else {
            entries.remove(at: index)
            return
        }
        if let share = change.alsoAskedIn.firstIndex(of: thread) {
            change.alsoAskedIn.remove(at: share)
            entries[index].noteShare(thread, askedIn: nil)
        } else {
            let next = change.alsoAskedIn.removeFirst()
            entries[index].threadID = next
            entries[index].threadTitle = title(next) ?? entries[index].threadTitle
            entries[index].askedIn = entries[index].sharesAskedIn?[next]
            entries[index].noteShare(next, askedIn: nil)
        }
        entries[index].change = change
    }

    @discardableResult
    public mutating func attach(_ ask: AskRequest, to asked: InboxEntry, askedIn run: String?) -> Bool {
        guard let index = entries.firstIndex(where: { $0.id == asked.id }), entries[index].kind == .decision, !entries[index].isStanding,
              entries[index].text == asked.text, entries[index].raisedAt == asked.raisedAt,
              entries[index].ask == nil, entries[index].repliedAt == nil, entries[index].answer == nil else { return false }
        entries[index].ask = ask
        entries[index].askedIn = run
        return true
    }

    @discardableResult
    public mutating func takeBackReading(of id: String) -> Bool {
        guard let index = entries.firstIndex(where: { $0.id == id }), entries[index].ask?.readFromWords == true else { return false }
        entries[index].ask = nil
        return true
    }

    private func rowYouAskedOn(from threadID: String) -> Int? {
        entries.indices
            .filter { entries[$0].threadID == threadID && !entries[$0].isStanding && entries[$0].ask == nil && entries[$0].repliedAt != nil }
            .max { entries[$0].repliedAt! < entries[$1].repliedAt! }
    }

    @discardableResult
    public mutating func follow(_ threads: [AgentThread], at date: Date) -> Bool {
        guard !threads.isEmpty else { return false }
        let listed = Dictionary(threads.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let before = waiting
        let rows = entries
        var exits: [String: WaitingVisit.Exit] = [:]
        let forgot = toServer?.forgetOld(at: date) == true
        for index in entries.indices.reversed() where !entries[index].isStanding {
            let entry = entries[index]
            guard let thread = listed[entry.threadID] else {
                letGo(index)
                exits[entry.id] = .archived
                continue
            }
            switch Self.moved(entry, thread, appWroteAt: appWrites[entry.threadID]?.min()) {
            case nil:
                continue
            case .left(let exit):
                letGo(index)
                exits[entry.id] = exit
            case .answered(let words):
                entries[index].turnSeenAt = words
                guard entry.followsItsThread, entry.repliedAt == nil else { break }
                entries[index].repliedAt = date
                exits[entry.id] = .replied
            case .notYours(let seen):
                entries[index].turnSeenAt = seen
                if entry.repliedAt != nil { letGo(index) }
            }
        }
        for (threadID, wrote) in appWrites {
            let waiting = wrote.filter { $0 >= listed[threadID]?.lastRunStartedAt ?? .distantPast }
            appWrites[threadID] = waiting.isEmpty ? nil : waiting
        }
        log(since: before, at: date, leaving: .settled, exits: exits)
        return forgot || entries != rows
    }

    private mutating func letGo(_ index: Int) {
        if entries[index].followsItsThread {
            entries.remove(at: index)
        } else if entries[index].repliedAt != nil {
            entries[index].repliedAt = nil
        }
    }

    enum Move: Equatable {
        case left(WaitingVisit.Exit)
        case answered(Date)
        case notYours(Date)
    }

    static func moved(_ entry: InboxEntry, _ thread: AgentThread, appWroteAt: Date? = nil) -> Move? {
        let raised = entry.raisedAt ?? entry.at
        let since = max(raised, entry.turnSeenAt ?? raised)
        if let number = entry.pullRequest, let pull = thread.pullRequest, pull.number == number {
            if pull.state == "merged" { return .left(.pullRequestMerged) }
            if pull.state == "closed" { return .left(.pullRequestClosed) }
        }
        if let settled = thread.settledAt, settled > raised { return .left(.settled) }
        if let words = thread.lastWordsFromYouAt, words > since {
            if let wrote = appWroteAt, words >= wrote { return .notYours(words) }
            return .answered(words)
        }
        guard entry.repliedAt != nil, let started = thread.lastRunStartedAt, started > since,
              let latest = thread.lastMessageAt, latest > since
        else { return nil }
        return .notYours(latest)
    }

    public mutating func appWillWrite(to threadID: String, at date: Date) {
        guard !isExpectingAppWrite(to: threadID, at: date) else { return }
        appWrites[threadID, default: []].append(date)
    }

    public func isExpectingAppWrite(to threadID: String, at date: Date) -> Bool {
        appWrites[threadID]?.contains(date) == true
    }

    public mutating func appDidntWrite(to threadID: String, at date: Date) {
        appWrites[threadID]?.removeAll { $0 == date }
    }

    public mutating func noteAppRelay(to threadID: String, started: Date, ended: Date) {
        var relays = appRelays ?? [:]
        relays[threadID] = AppRelay(started: started, ended: max(started, ended))
        appRelays = Self.newest(relays) { $0.ended }
    }

    @discardableResult
    public mutating func clearAppRelay(for threadID: String) -> Bool {
        guard appRelays?[threadID] != nil else { return false }
        appRelays?[threadID] = nil
        if appRelays?.isEmpty == true { appRelays = nil }
        return true
    }

    public func isAppWrite(to threadID: String, at date: Date) -> Bool {
        if appWrites[threadID]?.contains(where: { date >= $0 }) == true { return true }
        guard let relay = appRelays?[threadID] else { return false }
        return date >= relay.started && date <= relay.ended.addingTimeInterval(Self.relayClockSlack)
    }

    public mutating func startedForYou(_ threadID: String, at date: Date) {
        var marks = forYou ?? [:]
        marks[threadID] = date
        forYou = Self.newest(marks)
    }

    public func wasStartedForYou(_ threadID: String) -> Bool {
        forYou?[threadID] != nil
    }

    public func isUnread(_ thread: AgentThread) -> Bool {
        guard !thread.status.isActive || thread.turnEnded else { return false }
        if markedUnread?.contains(thread.id) == true { return true }
        guard let run = thread.lastRunID, read?[thread.id] != run, !thread.wasSeenInT3 else { return false }
        return (thread.lastRunEndedAt ?? thread.updatedAt) >= since
    }

    public mutating func markRead(_ threads: [AgentThread], upTo last: (String) -> String? = { _ in nil }) -> Bool {
        var changed = false
        for thread in threads {
            if isUnread(thread) {
                var marks = read ?? [:]
                marks[thread.id] = thread.lastRunID
                read = marks
                markedUnread?.remove(thread.id)
                changed = true
            }
            if let message = last(thread.id), readTo?[thread.id] != message {
                var marks = readTo ?? [:]
                marks[thread.id] = message
                readTo = marks
                changed = true
            }
        }
        return changed
    }

    public var pinnedThreads: Set<String> { Set((pinned ?? [:]).keys) }

    public mutating func togglePin(_ threadID: String, at date: Date) {
        var current = pinned ?? [:]
        if current[threadID] != nil {
            current[threadID] = nil
        } else {
            current[threadID] = date
        }
        pinned = current.isEmpty ? nil : Self.newest(current)
    }

    public mutating func markThreadUnread(_ threadID: String) {
        read?[threadID] = nil
        readTo?[threadID] = nil
        markedUnread = (markedUnread ?? []).union([threadID])
    }

    public mutating func markUnread(_ threadID: String, from message: String, of messages: [String]) {
        guard let index = messages.firstIndex(of: message) else { return }
        if index == 0 {
            readTo?[threadID] = nil
            read?[threadID] = nil
        } else {
            var marks = readTo ?? [:]
            marks[threadID] = messages[index - 1]
            readTo = marks
        }
        markedUnread = (markedUnread ?? []).union([threadID])
    }

    public func firstNew(in thread: AgentThread, among messages: [(id: String, isYours: Bool)]) -> String? {
        guard isUnread(thread), let latest = messages.last else { return nil }
        let new: ArraySlice<(id: String, isYours: Bool)>
        if let seen = readTo?[thread.id] {
            new = messages.firstIndex { $0.id == seen }.map { messages[($0 + 1)...] } ?? [latest]
        } else if read?[thread.id] == nil {
            new = messages[...]
        } else {
            new = [latest]
        }
        let marked = markedUnread?.contains(thread.id) == true
        return new.first { marked || !$0.isYours }?.id
    }

    public mutating func noteCorrection(in threadID: String) {
        corrections = (corrections ?? []).union([threadID])
    }

    public mutating func forgetCorrection(in threadID: String) {
        corrections?.remove(threadID)
    }

    public func wasCorrected(_ threadID: String) -> Bool {
        corrections?.contains(threadID) == true
    }

    public mutating func skip(_ thread: AgentThread) {
        if let run = thread.lastRunID { handled[thread.id] = run }
    }

    public var userStoppedRuns: [String: String] { stoppedByYou ?? [:] }

    public mutating func noteStopped(_ threadID: String, run: String) {
        var current = stoppedByYou ?? [:]
        current[threadID] = run
        stoppedByYou = current
        handled[threadID] = run
    }

    public mutating func clearStopped(_ threadID: String, run: String? = nil) {
        guard var current = stoppedByYou, let stored = current[threadID], run == nil || stored == run else { return }
        current[threadID] = nil
        stoppedByYou = current.isEmpty ? nil : current
        if let run, handled[threadID] == run { handled[threadID] = nil }
    }

    public func wasStoppedByYou(_ thread: AgentThread) -> Bool {
        guard let run = stoppedByYou?[thread.id] else { return false }
        if let lastRun = thread.lastRunID { return lastRun == run }
        return thread.activeRunID == nil && thread.status == .interrupted
    }

    @discardableResult
    public mutating func clearMovedStopped(in threads: [AgentThread]) -> Bool {
        guard var current = stoppedByYou, !current.isEmpty else { return false }
        var changed = false
        for thread in threads {
            guard let run = current[thread.id] else { continue }
            let startedNew = thread.activeRunID.map { $0 != run } ?? false
            let finishedNew = thread.lastRunID.map { $0 != run } ?? false
            if startedNew || finishedNew {
                current[thread.id] = nil
                changed = true
            }
        }
        if changed { stoppedByYou = current.isEmpty ? nil : current }
        return changed
    }

    public mutating func markReplied(_ id: String, at date: Date?) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        let before = waiting
        entries[index].repliedAt = date
        if date != nil, entries[index].ask?.readFromWords == true { entries[index].ask = nil }
        if let date {
            log(since: before, at: date, leaving: .replied)
        } else if entries[index].needsYou {
            record.cameBack(id)
        }
    }

    public var unsentAnswers: [UnsentAnswer] { unsent ?? [] }

    public mutating func keepUnsent(_ answers: [UnsentAnswer]) {
        unsent = Array((unsentAnswers + answers).suffix(Self.unsentAnswersKept))
    }

    public mutating func sentAtLast(_ answer: UnsentAnswer) {
        let left = unsentAnswers.filter { $0.id != answer.id }
        unsent = left.isEmpty ? nil : left
    }

    public func triesRefused(of request: String) -> Int { refused?[request] ?? 0 }

    public mutating func refusedTry(_ number: Int, of request: String) {
        let open = Set(entries.flatMap(\.requests).map(\.id) + ideas.map(\.request) + unsentAnswers.map(\.id))
        refused = (refused ?? [:]).filter { open.contains($0.key) }.merging([request: number]) { $1 }
    }

    public mutating func answerDidntGo(_ id: String, at date: Date) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].answerFailedAt = date
    }

    public func stillAsks(_ entry: InboxEntry) -> Bool {
        entries.contains { $0.shown == entry.shown && $0.raisedAt == entry.raisedAt }
    }

    public var threadsOnServer: [String] { onServer ?? [] }

    public mutating func rememberMachines(of threads: [AgentThread]) {
        let asking = Set(entries.filter(\.needsYou).flatMap { [$0.threadID] + ($0.change?.alsoAskedIn ?? []) } + ideas.map(\.threadID))
        let known = Set(threadsOnServer)
        let new = threads.filter { $0.machine == .server && asking.contains($0.id) && !known.contains($0.id) }.map(\.id)
        guard !new.isEmpty else { return }
        onServer = Array((threadsOnServer + new).suffix(Self.placesKept))
    }

    public mutating func remove(_ id: String, because exit: WaitingVisit.Exit, ignoredWords: String? = nil, at date: Date) {
        let before = waiting
        for entry in entries where entry.id == id {
            for (request, thread) in entry.requests { keepSettled(request, in: thread, ignoredWords: ignoredWords, at: date) }
        }
        entries.removeAll { $0.id == id }
        log(since: before, at: date, leaving: exit)
    }

    public var settledRequests: [String: SettledRequest] { settled ?? [:] }

    public func isSettled(_ request: String?, words: String? = nil) -> Bool {
        guard let request, let settled = settledRequests[request] else { return false }
        guard let ignoredWords = settled.ignoredWords, let words else { return true }
        return ignoredWords == words
    }

    @discardableResult
    public mutating func settle(
        _ request: String,
        in threadID: String,
        saidNo: Bool = false,
        ignoredWords: String? = nil,
        at date: Date,
        title: (String) -> String? = { _ in nil }
    ) -> Bool {
        if let known = settledRequests[request] {
            if known.ignoredWords == nil {
                guard saidNo, !known.saidNo else { return false }
                settled?[request]?.saidNo = true
                if let idea = known.idea { suppress(idea, at: date) }
                return true
            }
            if let ignoredWords, known.ignoredWords == ignoredWords { return false }
        }
        let matchesWords: (String?) -> Bool = { words in ignoredWords == nil || words == ignoredWords }
        for index in entries.indices.reversed() where entries[index].request(sharedBy: threadID) == request && entries[index].isAsked(by: threadID) && matchesWords(entries[index].wordsMark) {
            if entries[index].requests.count > 1 { leave(index, by: threadID, title: title) } else { remove(entries[index].id, because: .ignored, ignoredWords: ignoredWords, at: date) }
        }
        ideas.filter { $0.request == request && matchesWords($0.wordsMark) }.forEach { removeIdea($0.id, suppressForDays: saidNo, ignoredWords: ignoredWords, at: date) }
        if let known = settledRequests[request] {
            if ignoredWords == nil {
                keepSettled(request, in: threadID, saidNo: saidNo || known.saidNo, idea: known.idea, ignoredWords: nil, at: date)
                if saidNo, let idea = known.idea { suppress(idea, at: date) }
            } else if known.ignoredWords != ignoredWords {
                keepSettled(request, in: threadID, saidNo: known.saidNo, idea: known.idea, ignoredWords: ignoredWords, at: date)
            }
        } else {
            keepSettled(request, in: threadID, saidNo: saidNo, ignoredWords: ignoredWords, at: date)
        }
        return true
    }

    private mutating func keepSettled(_ request: String?, in threadID: String, saidNo: Bool = false, idea: SettledRequest.Idea? = nil, ignoredWords: String? = nil, at date: Date) {
        guard let request else { return }
        var kept = settledRequests.filter { $0.value.at >= date.addingTimeInterval(-SettledRequest.kept) }
        kept[request] = SettledRequest(threadID: threadID, at: date, saidNo: saidNo, idea: idea, ignoredWords: ignoredWords)
        settled = kept
    }

    public mutating func clear(_ kind: InboxEntry.Kind, thereAt pressed: Date = .distantFuture, at date: Date) {
        clear(at: date) { $0.kind == kind && $0.newsAt <= pressed }
    }

    public mutating func clear(_ kind: InboxEntry.Kind, showing proofs: Set<String>, at date: Date) {
        clear(at: date) { $0.kind == kind && proofs.contains($0.shown.proof) }
    }

    private mutating func clear(at date: Date, where isCleared: (InboxEntry) -> Bool) {
        let before = waiting
        entries.removeAll(where: isCleared)
        log(since: before, at: date, leaving: .done)
    }

    public static func panelOrder(_ entries: [InboxEntry]) -> [InboxEntry] {
        func rank(_ entry: InboxEntry) -> Int {
            switch entry.kind {
            case .decision: return entry.needsYou ? 0 : 1
            case .shipped: return 2
            case .note: return 3
            }
        }
        return entries.enumerated()
            .sorted { (rank($0.element), $1.element.at, $1.offset) < (rank($1.element), $0.element.at, $0.offset) }
            .map(\.element)
    }

    public static func load(from file: URL, now: Date) -> Inbox {
        var inbox = read(from: file, now: now)
        inbox.record = WaitingRecord.load(beside: file)
        return inbox
    }

    public static func lastSaved(in file: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
    }

    private static func read(from file: URL, now: Date) -> Inbox {
        let manager = FileManager.default
        guard manager.fileExists(atPath: file.path) else { return Inbox(since: now) }
        let written = lastSaved(in: file)
        if let data = try? Data(contentsOf: file), var inbox = try? JSONDecoder().decode(Inbox.self, from: data) {
            if inbox.requests == nil { inbox.requests = FiledRequests(since: written ?? now) }
            if inbox.readingsAreChecked != true {
                for entry in inbox.entries { inbox.takeBackReading(of: entry.id) }
                inbox.readingsAreChecked = true
            }
            for entry in inbox.entries where entry.askedIn == nil { inbox.takeBackReading(of: entry.id) }
            return inbox
        }

        let broken = file.deletingLastPathComponent().appendingPathComponent("inbox.broken.json")
        try? manager.removeItem(at: broken)
        try? manager.moveItem(at: file, to: broken)
        return Inbox(since: written ?? now)
    }

    public func save(to file: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try PrivateFile.write(try encoder.encode(self), to: file)
        try record.save(beside: file)
    }
}

public struct SortedReport: Equatable, Sendable {
    private static let lineLimit = 400

    public var shipped: String?
    public var decision: String?
    public var note: String?
    public var passedOn: Bool
    public var isOpening: Bool

    public init(shipped: String? = nil, decision: String? = nil, note: String? = nil, passedOn: Bool = false, isOpening: Bool = false) {
        self.shipped = shipped
        self.decision = decision
        self.note = note
        self.passedOn = passedOn
        self.isOpening = isOpening
    }

    public var hasLines: Bool { shipped != nil || decision != nil || note != nil }

    public init?(reply: String) {
        var found: [String: [String]] = [:]
        var current: String?
        for line in reply.components(separatedBy: .newlines) {
            var words = line.trimmingCharacters(in: .whitespaces)
            let markers = [Prompts.shippedMarker, Prompts.decisionMarker, Prompts.noteMarker, Prompts.passedMarker]
            if let marker = markers.first(where: { words.range(of: $0, options: [.anchored, .caseInsensitive]) != nil }) {
                current = marker
                words = String(words.dropFirst(marker.count)).trimmingCharacters(in: .whitespaces)
            }
            if let current, !words.isEmpty { found[current, default: []].append(words) }
        }
        func value(_ marker: String) -> String? {
            guard let text = found[marker]?.joined(separator: " ") else { return nil }
            if text.trimmingCharacters(in: CharacterSet(charactersIn: " .")).lowercased() == "none" { return nil }
            return text.count > Self.lineLimit ? String(text.prefix(Self.lineLimit - 1)) + "…" : text
        }
        self.init(
            shipped: value(Prompts.shippedMarker),
            decision: value(Prompts.decisionMarker),
            note: value(Prompts.noteMarker),
            passedOn: value(Prompts.passedMarker)?.lowercased().hasPrefix("yes") == true
        )
        if !hasLines, !passedOn { return nil }
    }
}

public enum Missed: Codable, Hashable, Sendable {
    case thread(String)
    case approval(String)
    case question(String)
    case line(String)
}

public enum Reaction: String, CaseIterable, Sendable {
    case thumbsUp, check, eyes, heart, laugh, tada

    public var emoji: String {
        switch self {
        case .thumbsUp: "👍"
        case .check: "✅"
        case .eyes: "👀"
        case .heart: "❤️"
        case .laugh: "😂"
        case .tada: "🎉"
        }
    }
}
