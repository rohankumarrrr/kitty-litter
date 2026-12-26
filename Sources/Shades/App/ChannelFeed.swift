import Foundation
import os
import ShadesCore

@MainActor
final class ChannelFeed {
    private static let logger = Logger(subsystem: "dev.shades.app", category: "loading")
    private static let slowPassThreshold: Duration = .milliseconds(500)
    private static let newestReadPerKitten = 30
    static let readsAtOnce = 8
    private static let quietGaps = 5
    private static let showEvery: TimeInterval = 0.15
    private static let workIsOldAfter: TimeInterval = 60
    private static let sentKept = 100
    private static let foundAtOnce = 8
    private static let foundKept = 30

    var onChange: ((ChannelBook) -> Void)?
    var waiting: () -> Waiting = { Waiting() }
    var isUnread: (AgentThread) -> Bool = { _ in false }
    var firstNew: (AgentThread, [ChannelMessage]) -> String? = { _, _ in nil }
    var messagesThreads: () -> [String: Date] = { [:] }
    var isWithShades: (AgentThread) -> Bool = { _ in false }
    var isCatsWork: (AgentThread) -> Bool = { _ in false }
    var onPhone: () -> Set<String> = { [] }
    var shadesRoutes: () -> [ShadesRoute] = { [] }
    var hasPhone: () -> Bool = { false }
    var pinnedThreads: () -> Set<String> = { [] }
    var userStoppedRuns: () -> [String: String] = { [:] }
    var stoppedChildren: () -> [String: [String]] = { [:] }
    var alsoSent: () -> Set<String> = { [] }
    var reactions: () -> [String: [Reaction]] = { [:] }
    var keepAlsoSent: ([String: ChannelBook.HeardAlsoSent]) -> Void = { _ in }
    var readRecord: ([AgentThread]) async -> WorkRecord = { _ in WorkRecord() }
    var lookingAt: ChannelSelection? {
        didSet {
            guard lookingAt?.thread != oldValue?.thread else { return }
            readViewedIfNeeded()
        }
    }

    private let backend: AgentBackend
    private let kittens: () -> [Kitten]
    private let gap: Duration
    private let now: () -> Date

    private var threads: [AgentThread] = []
    private var lastKnownThreads: [AgentThread] = []
    private var transcripts: [String: [Exchange]] = [:]
    private var fullTranscripts: Set<String> = []
    private var runs: [String: [RunWork]] = [:]
    private var readingActivity: [String: (updatedAt: Date, isFull: Bool)] = [:]
    private var readingMoved: Set<String> = []
    private var pendingActivity: [(thread: AgentThread, full: Bool)] = []
    private var pendingConfirmations: Set<String> = []
    private var confirmingReads: Set<String> = []
    private var queuedConfirmThreads: [String: AgentThread] = [:]
    private var wantedThreads: Set<String> = []
    private var phoneSelections: Set<ChannelSelection> = []
    private var whenOpened: [UUID: () -> Void] = [:]
    private var listedAt: Date?
    private var steady = SteadyLines()
    private var readStamps: [String: Date] = [:]
    private var record = WorkRecord()
    private var unreadNew: Set<String> = []
    private var couldntRead: Set<String> = []
    private var sent: [SentMessage] = []
    private var passedOn: [String: String] = [:]
    private var olderPages: [ChannelID: Int] = [:]
    private var loadingOlder: Set<ChannelID> = []
    private var found: [String] = []
    private var searching: (words: String, task: Task<Void, Never>)?
    private var hasRead = false
    private var unreadable = 0
    private var cantReachT3 = false
    private var isDirty = true
    private var wantsWarm = false
    private var quiet = 0
    private var loop: Task<Void, Never>?
    private var nap: Task<Void, Never>?
    private var published: ChannelBook?
    private var gathering: ChannelBook.Gathering?
    private var said: [String: String?] = [:]

    private(set) var isOpen = false
    private(set) var passes = 0

    let pictures: PictureShelf

    init(backend: AgentBackend, kittens: @escaping () -> [Kitten], gap: Duration = .seconds(3), now: @escaping () -> Date = Date.init, web: @escaping @Sendable (URL) async -> Data? = { await WebPicture.fetch($0) }) {
        self.backend = backend
        self.kittens = kittens
        self.gap = gap
        self.now = now
        pictures = PictureShelf(backend: backend, web: web)
        pictures.onChange = { [weak self] in self?.refresh() }
    }

    var threadsHeld: Int { transcripts.count }
    var knownLaunchers: [String: String] { record.launchers }

    func listed(_ id: String) -> AgentThread? {
        threads.first { $0.id == id }
    }

    func freshReply(for thread: AgentThread) -> String?? {
        guard readStamps[thread.id] == thread.updatedAt,
              let exchanges = transcripts[thread.id]
        else { return nil }
        return .some(exchanges.reversed().compactMap(\.reply).first)
    }

    func open(threads: [AgentThread]) -> ChannelBook {
        if isOpen, let published { return published }
        if !isOpen {
            isOpen = true
            isDirty = true
            steady = SteadyLines()
            if !hasRead { self.threads = threads }
            nap?.cancel()
            run()
            whenOpened.values.forEach { $0() }
        }
        let book = book()
        published = book
        return book
    }

    func warm(threads: [AgentThread]) {
        guard !hasRead, !isOpen else { return }
        self.threads = threads
        wantsWarm = true
        run()
    }

    func snapshot(threads: [AgentThread]) -> ChannelBook {
        if !isOpen || !hasRead {
            return book(using: threads)
        }
        return book()
    }

    func close() {
        isOpen = false
    }

    func threadsChanged(_ threads: [AgentThread]) {
        lastKnownThreads = threads
        if !hasRead, isOpen {
            self.threads = threads
            publish()
        } else if isOpen, hasPendingSends {
            var merged = false
            var toConfirm: [AgentThread] = []
            for thread in threads where hasPendingSend(for: thread.id) {
                if mergeThread(thread) { merged = true }
                if readStamps[thread.id] != thread.updatedAt || transcripts[thread.id] == nil || !isPendingSendEchoed(for: thread.id) {
                    toConfirm.append(thread)
                }
            }
            if !toConfirm.isEmpty {
                for thread in toConfirm {
                    wantedThreads.insert(thread.id)
                    startConfirmRead(for: thread.id, updatedThread: thread)
                }
            } else if merged {
                publish()
            }
        }
        isDirty = true
    }

    func confirmSent(in threadID: String) {
        guard !threadID.isEmpty else { return }
        isDirty = true
        guard isOpen else { return }
        pendingConfirmations.insert(threadID)
        let latest = lastKnownThreads.first { $0.id == threadID }
        if let latest { _ = mergeThread(latest) }
        startConfirmRead(for: threadID, updatedThread: latest ?? threads.first { $0.id == threadID })
    }

    @discardableResult
    private func mergeThread(_ thread: AgentThread) -> Bool {
        if let index = threads.firstIndex(where: { $0.id == thread.id }) {
            guard threads[index] != thread else { return false }
            threads[index] = thread
            return true
        }
        threads.insert(thread, at: 0)
        return true
    }

    func refresh() {
        if isOpen { publish() }
    }

    func phoneLookingAt(_ selections: Set<ChannelSelection>) {
        let before = watchedThreads
        phoneSelections = selections
        guard watchedThreads != before else { return }
        readViewedIfNeeded()
    }

    func refreshSchedules() {
        isDirty = true
        if isOpen { nap?.cancel() }
    }

    func wake() {
        isDirty = true
        if isOpen { nap?.cancel() }
    }

    func updateScheduledTask(_ task: ScheduledTask) {
        var list = record.schedules ?? []
        if let index = list.firstIndex(where: { $0.id == task.id && $0.machine == task.machine }) {
            list[index] = task
        } else {
            list.append(task)
        }
        record.schedules = list
        isDirty = true
        publish()
    }

    func sent(_ message: ChannelMessage, in channel: ChannelID, startsThread: Bool = false, alsoSent: Bool = false, isReply: Bool = false, target: MessageTarget? = nil) {
        sent.removeAll { $0.message.exchangeID == message.exchangeID }
        sent.append(SentMessage(channel: channel, message: message, startsThread: startsThread, alsoSent: alsoSent, isReply: isReply, target: target))
        sent = sent.suffix(Self.sentKept)
        isDirty = true
        publish()
    }

    func failed(_ exchangeID: String, because reason: String) {
        guard let index = sent.firstIndex(where: { $0.message.exchangeID == exchangeID }) else { return }
        let threadID = sent[index].message.threadID
        sent[index].message.failure = reason
        sent[index].message.isSending = false
        if !threadID.isEmpty, !sent.contains(where: { $0.message.threadID == threadID && $0.message.failure == nil && $0.message.isSending }) {
            pendingConfirmations.remove(threadID)
        }
        isDirty = true
        publish()
    }

    func delivered(_ exchangeID: String) {
        guard let index = sent.firstIndex(where: { $0.message.exchangeID == exchangeID }), sent[index].message.isSending else { return }
        sent[index].message.isSending = false
        publish()
    }

    func passedOn(_ talk: String, to thread: String) {
        passedOn[talk] = thread
        isDirty = true
        publish()
    }

    func toTryAgain(_ exchangeID: String) -> SentMessage? {
        sent.first { $0.message.exchangeID == exchangeID && $0.message.canTryAgain && $0.target != nil }
    }

    func started(_ exchangeID: String, in threadID: String?, title: String = "", alsoSent: Bool? = nil, refresh: Bool = true) {
        guard let index = sent.firstIndex(where: { $0.message.exchangeID == exchangeID }) else { return }
        let startsThread = sent[index].startsThread
        sent[index].message.isSending = false
        if let threadID {
            sent[index].message.threadID = threadID
            sent[index].message.threadTitle = title
            if let alsoSent { sent[index].alsoSent = alsoSent }
        } else if startsThread {
            sent[index].message.failure = CatWords.didntStart
        }
        isDirty = true
        if refresh { publish() }
        if startsThread, let threadID { confirmSent(in: threadID) }
    }

    func older(in channel: ChannelID) {
        guard !loadingOlder.contains(channel), published?.channel(channel)?.isCut == true else { return }
        olderPages[channel, default: 0] += 1
        loadingOlder.insert(channel)
        isDirty = true
        nap?.cancel()
        publish()
    }

    func find(_ words: String) {
        searching?.task.cancel()
        searching = nil
        guard !MessageSearch.words(in: words).isEmpty else { return publish() }
        let task = Task { [weak self, backend] in
            let named = await backend.threads(matching: words) ?? []
            guard let self, !Task.isCancelled else { return }
            let shows = self.shows(KittenBoard.Owners(self.kittens()))
            let new = Array(named.compactMap { id in self.threads.first { $0.id == id } }
                .filter { self.transcripts[$0.id] == nil && shows($0) }
                .prefix(Self.foundAtOnce))
            self.found = Array((self.found.filter { id in !new.contains { $0.id == id } } + new.map(\.id)).suffix(Self.foundKept))
            _ = await self.read(new, full: { _ in true }) { thread, transcript, isFull in
                if let transcript { self.keep(transcript, of: thread, isFull: isFull) }
            }
            guard !Task.isCancelled else { return }
            self.searching = nil
            self.publish()
        }
        searching = (words, task)
        publish()
    }

    private func shows(_ owners: KittenBoard.Owners) -> (AgentThread) -> Bool {
        let mine = messagesThreads()
        return { [isWithShades, isCatsWork] thread in
            isWithShades(thread) ? !thread.isLiveTest : owners.of(thread) != nil || mine[thread.id] != nil || isCatsWork(thread)
        }
    }

    func threads(in selection: ChannelSelection) -> [AgentThread] {
        guard let book = published else { return [] }
        guard selection.thread != nil || selection.channelID != nil else { return [] }
        var shown: Set<String> = []
        if let open = selection.thread, book.threads[open] != nil { shown.insert(open) }
        var hasQuietCandidates = false
        if let id = selection.channelID, let channel = book.channel(id) {
            if case .kitten = id {
                hasQuietCandidates = transcripts.keys.contains { book.threads[$0] == nil }
            }
            for post in channel.posts {
                switch post {
                case .thread(let thread):
                    if book.threads[thread]?.replies.isEmpty == true { shown.insert(thread) }
                case .alsoSent(let message, let thread):
                    if book.threads[thread]?.latest.id == message.id { shown.insert(thread) }
                case .message:
                    break
                }
            }
        }
        if !hasQuietCandidates {
            guard !shown.isEmpty else { return [] }
            var result: [AgentThread] = []
            result.reserveCapacity(shown.count)
            for id in shown {
                guard let thread = book.listed[id], readStamps[id] == thread.updatedAt, !isWithShades(thread) else { continue }
                result.append(thread)
            }
            return result
        }
        let owners = KittenBoard.Owners(kittens())
        let kittenID: String? = if case .kitten(let kitten)? = selection.channelID { kitten } else { nil }
        return threads.filter { thread in
            guard readStamps[thread.id] == thread.updatedAt, !isWithShades(thread) else { return false }
            if shown.contains(thread.id) { return true }
            guard let kittenID, book.threads[thread.id] == nil, transcripts[thread.id] != nil else { return false }
            return owners.of(thread)?.id == kittenID
        }
    }

    func messages(in thread: String) -> [ChannelMessage] {
        published?.threads[thread]?.messages ?? []
    }

    private func run() {
        guard loop == nil else { return }
        loop = Task { [weak self, gap] in
            while await self?.step() == true {
                let nap = Task { _ = try? await Task.sleep(for: gap) }
                self?.nap = nap
                await nap.value
            }
        }
    }

    private func step() async -> Bool {
        if wantsWarm || isOpen && (isDirty || quiet >= Self.quietGaps) {
            wantsWarm = false
            isDirty = false
            quiet = 0
            await pass()
        } else if isOpen, steady.isHoldingOneBack {
            publish()
        }
        quiet += 1
        guard isOpen else {
            loop = nil
            return false
        }
        return true
    }

    private func pass() async {
        let passStart = ContinuousClock.now
        guard let listed = await backend.allThreads() else {
            cantReachT3 = true
            isDirty = true
            publish()
            return
        }
        let listElapsed = ContinuousClock.now - passStart
        listedAt = now()

        let listedKittens = kittens()
        let owners = KittenBoard.Owners(listedKittens)
        let talks = listed.filter(isWithShades)
        let mine = messagesThreads()
        let nonTalks = listed.filter { !isWithShades($0) }
        let byOwner = Dictionary(grouping: nonTalks) { owners.of($0)?.id }
        let loading = loadingOlder
        func newest(_ threads: [AgentThread], in channel: ChannelID) -> [AgentThread] {
            let pages = (olderPages[channel] ?? 0) + 1
            return Array(threads.sorted { $0.updatedAt > $1.updatedAt }.prefix(Self.newestReadPerKitten * pages))
        }
        let kittenThreads: [AgentThread] = byOwner.flatMap { owner, threads in owner.map { newest(threads, in: .kitten($0)) } ?? [] }
        var owned: [AgentThread] = kittenThreads
            + newest((byOwner[nil] ?? []).filter { isCatsWork($0) || mine[$0.id] != nil }, in: .shades)
            + newest(talks.filter { !$0.isLiveTest }, in: .shades)
        let reading = Set(owned.map(\.id))
        owned += listed.filter { found.contains($0.id) && !reading.contains($0.id) }
        let ownedIDs = Set(owned.map(\.id))
        let viewing = viewingThreads
        let viewedUnowned = listed.filter { viewing.contains($0.id) && !ownedIDs.contains($0.id) && (!isWithShades($0) || !$0.isLiveTest) }
        let priorityOf = priority(owners)
        let moved = owned
            .filter { readStamps[$0.id] != $0.updatedAt || (viewing.contains($0.id) && !fullTranscripts.contains($0.id)) }
            .sorted { (priorityOf($0), $1.updatedAt) < (priorityOf($1), $0.updatedAt) }
        let movedIDs = Set(moved.map(\.id))

        wantedThreads.formUnion(ownedIDs)
        wantedThreads.formUnion(viewedUnowned.map(\.id))
        threads = listed
        unreadNew = Set(moved.map(\.id)).subtracting(transcripts.keys)
        cantReachT3 = false

        let readRecord = readRecord
        let recordStart = ContinuousClock.now
        let recordState = PassRecordState()
        let recordTask = Task { @MainActor [weak self] in
            let fresh = await readRecord(listed)
            guard let self, !recordState.applied else { return }
            recordState.applied = true
            recordState.elapsed = ContinuousClock.now - recordStart
            let recordChanged = fresh != self.record
            self.record = fresh
            let activityIDs = self.activityThreadIDs(in: listed, nonTalks: nonTalks, kittens: listedKittens, owners: owners, mine: mine)
            recordState.activityIDs = activityIDs
            self.wantedThreads.formUnion(activityIDs)
            let currentViewing = self.viewingThreads
            let onlyInActivity = listed
                .filter { !ownedIDs.contains($0.id) && activityIDs.contains($0.id) }
                .sorted { (currentViewing.contains($0.id) ? 0 : 1, $1.updatedAt) < (currentViewing.contains($0.id) ? 0 : 1, $0.updatedAt) }
            recordState.onlyInActivity = onlyInActivity
            let toReadActivity = onlyInActivity.filter {
                !movedIDs.contains($0.id)
                    && (self.readStamps[$0.id] != $0.updatedAt || (currentViewing.contains($0.id) && !self.fullTranscripts.contains($0.id)))
                    && self.readingActivity[$0.id] == nil
                    && !self.readingMoved.contains($0.id)
            }
            self.readActivity(of: toReadActivity)
            if self.isOpen, recordChanged || !toReadActivity.isEmpty {
                self.publish()
            }
        }

        let readsStart = ContinuousClock.now
        var lastShown = Date()
        let read = await read(moved, whatsOnScreenFirst: owners, full: { [weak self] thread in
            self?.viewingThreads.contains(thread.id) == true
        }) { thread, transcript, isFull in
            unreadNew.remove(thread.id)
            if let transcript {
                keep(transcript, of: thread, isFull: isFull)
                if !isFull, isOpen, viewingThreads.contains(thread.id) {
                    startActivityReads([thread], priority: true, full: true)
                }
            }
            if viewingThreads.contains(thread.id) || Date().timeIntervalSince(lastShown) >= Self.showEvery {
                lastShown = Date()
                publish()
            }
        }
        let readsElapsed = ContinuousClock.now - readsStart
        await recordTask.value
        let activityIDs = recordState.applied ? recordState.activityIDs : activityThreadIDs(in: listed, nonTalks: nonTalks, kittens: listedKittens, owners: owners, mine: mine)
        let currentViewing = viewingThreads
        let allowedViewing = currentViewing.intersection(Set(listed.filter { !isWithShades($0) || !$0.isLiveTest }.map(\.id)))
        let wanted = ownedIDs.union(activityIDs).union(allowedViewing).union(pendingConfirmations).union(confirmingReads)
        wantedThreads = wanted
        let onlyInActivity: [AgentThread] = recordState.applied
            ? recordState.onlyInActivity
            : listed
                .filter { !ownedIDs.contains($0.id) && activityIDs.contains($0.id) }
                .sorted { (currentViewing.contains($0.id) ? 0 : 1, $1.updatedAt) < (currentViewing.contains($0.id) ? 0 : 1, $0.updatedAt) }
        pendingActivity.removeAll { !wanted.contains($0.thread.id) }
        transcripts = transcripts.filter { wanted.contains($0.key) }
        fullTranscripts = fullTranscripts.filter { wanted.contains($0) }
        runs = runs.filter { wanted.contains($0.key) }
        readStamps = readStamps.filter { wanted.contains($0.key) }
        threads = listed
        unreadNew = []
        hasRead = true
        loadingOlder.subtract(loading)
        passes += 1
        unreadable = moved.count - read
        couldntRead = Set(moved.map(\.id)).subtracting(transcripts.keys)
        if unreadable > 0 { isDirty = true }
        readActivity(of: onlyInActivity.filter {
            (readStamps[$0.id] != $0.updatedAt || (currentViewing.contains($0.id) && !fullTranscripts.contains($0.id)))
                && readingActivity[$0.id] == nil
        })
        let totalElapsed = ContinuousClock.now - passStart
        if totalElapsed >= Self.slowPassThreshold {
            let listMs = Self.milliseconds(listElapsed)
            let recordMs = Self.milliseconds(recordState.elapsed ?? .zero)
            let readsMs = Self.milliseconds(readsElapsed)
            let totalMs = Self.milliseconds(totalElapsed)
            let movedCount = moved.count
            let activityCount = onlyInActivity.count
            let listedCount = listed.count
            let passNumber = passes
            Self.logger.info(
                "slow channel pass #\(passNumber, privacy: .public): total=\(totalMs, privacy: .public)ms list=\(listMs, privacy: .public)ms record=\(recordMs, privacy: .public)ms reads=\(readsMs, privacy: .public)ms moved=\(movedCount, privacy: .public) activity=\(activityCount, privacy: .public) listed=\(listedCount, privacy: .public)"
            )
        }
        publish()
        readViewedIfNeeded()
    }

    @MainActor
    private final class PassRecordState {
        var applied = false
        var elapsed: Duration?
        var onlyInActivity: [AgentThread] = []
        var activityIDs: Set<String> = []
    }

    private static func milliseconds(_ duration: Duration) -> Int {
        let components = duration.components
        return Int(components.seconds * 1_000 + components.attoseconds / 1_000_000_000_000_000)
    }

    private var watchedThreads: Set<String> {
        Set(phoneSelections.compactMap(\.thread))
    }

    private var viewingThreads: Set<String> {
        lookingAt?.thread.map { watchedThreads.union([$0]) } ?? watchedThreads
    }

    private var macViewingThreads: Set<String> {
        lookingAt?.thread.map { [$0] } ?? []
    }

    private func activityThreadIDs(in listed: [AgentThread], nonTalks: [AgentThread], kittens: [Kitten], owners: KittenBoard.Owners, mine: [String: Date]) -> Set<String> {
        let normalized = ChannelBook.normalized(nonTalks)
        let nonTalkByID = Dictionary(normalized.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let unfinished = UnfinishedWork(nonTalkByID, record: record)
        let kittenIDs = Set(kittens.map(\.id))
        var ids = waiting().threadIDs.union(macViewingThreads)
        for thread in normalized where unfinished.contains(thread) {
            if owners.of(thread) != nil {
                ids.insert(thread.id)
            } else if !thread.isLiveTest, mine[thread.id] == nil, !isCatsWork(thread) {
                let assigned = unfinished.launcher(of: thread) { owners.of($0) != nil }.flatMap(owners.of)?.id ?? record.doing[thread.id]
                if let assigned, kittenIDs.contains(assigned) { ids.insert(thread.id) }
            }
        }
        let allowed = Set(listed.filter { !isWithShades($0) || !$0.isLiveTest }.map(\.id))
        return ids.intersection(allowed)
    }

    private func readViewedIfNeeded() {
        guard isOpen else { return }
        let viewed = viewingThreads
        let needed = viewed.compactMap { id -> AgentThread? in
            guard readingActivity[id] == nil, !readingMoved.contains(id),
                  let thread = threads.first(where: { $0.id == id }),
                  !isWithShades(thread) || !thread.isLiveTest,
                  readStamps[id] != thread.updatedAt || !fullTranscripts.contains(id)
            else { return nil }
            return thread
        }
        if !needed.isEmpty {
            wantedThreads.formUnion(needed.map(\.id))
            startActivityReads(needed, priority: true, full: true)
            publish()
            return
        }
        let queued = Set(pendingActivity.map(\.thread.id))
        let inFlight = viewed.intersection(Set(readingActivity.keys).union(queued))
        if !inFlight.isEmpty, published.map({ !inFlight.isSubset(of: $0.readingThreads) }) ?? true {
            publish()
        }
    }

    private func readActivity(of threads: [AgentThread]) {
        let queued = Set(pendingActivity.map(\.thread.id))
        let fresh = threads.filter { readingActivity[$0.id] == nil && !queued.contains($0.id) }
        guard !fresh.isEmpty else { return }
        startActivityReads(fresh, priority: false, full: false)
    }

    private func startActivityReads(_ threads: [AgentThread], priority: Bool, full: Bool) {
        let items = threads.map { (thread: $0, full: full || viewingThreads.contains($0.id)) }
        if priority {
            let ids = Set(threads.map(\.id))
            pendingActivity = items + pendingActivity.filter { !ids.contains($0.thread.id) }
        } else {
            pendingActivity.append(contentsOf: items)
        }
        drainActivityReads()
    }

    private func drainActivityReads() {
        while readingActivity.count < Self.readsAtOnce, !pendingActivity.isEmpty {
            let item = pendingActivity.removeFirst()
            let thread = item.thread
            let needsFull = item.full || viewingThreads.contains(thread.id)
            let isFresh = readStamps[thread.id] == thread.updatedAt && (!needsFull || fullTranscripts.contains(thread.id))
            guard wantedThreads.contains(thread.id), readingActivity[thread.id] == nil, !readingMoved.contains(thread.id), !isFresh else { continue }
            readingActivity[thread.id] = (thread.updatedAt, needsFull)
            Task { [weak self, backend] in
                let transcript = needsFull
                    ? await backend.transcript(threadID: thread.id)
                    : await backend.latestTranscript(threadID: thread.id)
                self?.finishActivityRead(transcript, of: thread, isFull: needsFull)
            }
        }
    }

    private var hasPendingSends: Bool {
        !pendingConfirmations.isEmpty || sent.contains { !$0.message.threadID.isEmpty && $0.message.failure == nil }
    }

    private func isPendingSendEchoed(for threadID: String) -> Bool {
        let pending = sent.filter { $0.message.threadID == threadID && $0.message.failure == nil && $0.message.speaker == .you }
        guard !pending.isEmpty else { return true }
        guard let exchanges = transcripts[threadID] else { return false }
        var claimed: Set<String> = []
        for item in pending {
            guard let match = exchanges.first(where: {
                !claimed.contains($0.id) && $0.asker == .you && $0.ask == item.message.text && $0.askedAt >= item.message.at.addingTimeInterval(-60)
            }) else { return false }
            claimed.insert(match.id)
        }
        return true
    }

    private func hasPendingSend(for threadID: String) -> Bool {
        if pendingConfirmations.contains(threadID) { return true }
        let pending = sent.filter { $0.message.threadID == threadID && $0.message.failure == nil && $0.message.speaker == .you }
        guard !pending.isEmpty else { return false }
        return !isPendingSendEchoed(for: threadID)
    }

    private func startConfirmRead(for threadID: String, updatedThread: AgentThread?) {
        guard isOpen else { return }
        if confirmingReads.contains(threadID) {
            if let updatedThread { queuedConfirmThreads[threadID] = updatedThread }
            return
        }
        confirmingReads.insert(threadID)
        wantedThreads.insert(threadID)
        let stampBefore = readStamps[threadID]
        let readAt = updatedThread?.updatedAt
        Task { [weak self, backend] in
            let transcript = await backend.latestTranscript(threadID: threadID)
            self?.finishConfirmRead(transcript, for: threadID, readAt: readAt, stampBefore: stampBefore)
        }
    }

    private func finishConfirmRead(_ transcript: ThreadTranscript?, for threadID: String, readAt: Date?, stampBefore: Date?) {
        confirmingReads.remove(threadID)
        let queued = queuedConfirmThreads.removeValue(forKey: threadID)
        if let queued {
            _ = mergeThread(queued)
        } else if !threads.contains(where: { $0.id == threadID }), let known = lastKnownThreads.first(where: { $0.id == threadID }) {
            _ = mergeThread(known)
        }
        if let transcript {
            if listedAt == nil { listedAt = now() }
            let existing = transcripts[threadID]
            let keptFull = fullTranscripts.contains(threadID) && existing != nil && {
                guard let firstLatest = transcript.exchanges.first else { return false }
                return existing!.contains { $0.id == firstLatest.id }
            }()
            let mergedExchanges = Self.mergeExchanges(existing: existing, latest: transcript.exchanges)
            transcripts[threadID] = mergedExchanges
            if !keptFull { fullTranscripts.remove(threadID) }
            if !transcript.runs.isEmpty {
                runs[threadID] = transcript.runs.suffix(ChannelBook.keptExchanges)
            }
            if let readAt, readAt != stampBefore {
                readStamps[threadID] = readAt
            }
            if isPendingSendEchoed(for: threadID) {
                pendingConfirmations.remove(threadID)
            }
            if isOpen { publish() }
        }
        if let queued, isOpen, hasPendingSend(for: threadID) {
            startConfirmRead(for: threadID, updatedThread: queued)
        }
    }

    private static func mergeExchanges(existing: [Exchange]?, latest: [Exchange]) -> [Exchange] {
        let combined: [Exchange]
        if let existing, !existing.isEmpty, let firstLatest = latest.first {
            if let overlap = existing.firstIndex(where: { $0.id == firstLatest.id }) {
                combined = Array(existing[..<overlap]) + latest
            } else if latest.count < existing.count {
                combined = Array(existing.prefix(1)) + latest
            } else {
                combined = latest
            }
        } else {
            combined = latest
        }
        return combined.count > ChannelBook.keptExchanges
            ? Array(combined.prefix(1) + combined.suffix(ChannelBook.keptExchanges - 1))
            : combined
    }

    private func finishActivityRead(_ transcript: ThreadTranscript?, of thread: AgentThread, isFull: Bool) {
        readingActivity.removeValue(forKey: thread.id)
        let isStale = readStamps[thread.id].map { $0 > thread.updatedAt } == true
            || (readStamps[thread.id] == thread.updatedAt && transcripts[thread.id] != nil && (!isFull || fullTranscripts.contains(thread.id)))
        if let transcript, wantedThreads.contains(thread.id), threads.contains(where: { $0.id == thread.id }), !isStale {
            if listedAt == nil { listedAt = now() }
            unreadNew.remove(thread.id)
            keep(transcript, of: thread, isFull: isFull)
        }
        drainActivityReads()
        if !isFull, wantedThreads.contains(thread.id), viewingThreads.contains(thread.id) {
            readViewedIfNeeded()
        }
        refresh()
    }

    private func knowsWhatItsOn(_ thread: AgentThread) -> Bool {
        guard let listedAt, let read = readStamps[thread.id] else { return false }
        return now().timeIntervalSince(listedAt) < Self.workIsOldAfter && thread.updatedAt.timeIntervalSince(read) < Self.workIsOldAfter
    }

    private func keep(_ transcript: ThreadTranscript, of thread: AgentThread, isFull: Bool) {
        let exchanges: [Exchange]
        if isFull {
            exchanges = transcript.exchanges.count > ChannelBook.keptExchanges
                ? Array(transcript.exchanges.prefix(1) + transcript.exchanges.suffix(ChannelBook.keptExchanges - 1))
                : transcript.exchanges
            fullTranscripts.insert(thread.id)
        } else {
            let existing = transcripts[thread.id]
            let keptFull = fullTranscripts.contains(thread.id) && existing != nil && {
                guard let firstLatest = transcript.exchanges.first else { return false }
                return existing!.contains { $0.id == firstLatest.id }
            }()
            exchanges = Self.mergeExchanges(existing: existing, latest: transcript.exchanges)
            if !keptFull { fullTranscripts.remove(thread.id) }
        }
        transcripts[thread.id] = exchanges
        runs[thread.id] = transcript.runs.isEmpty ? nil : transcript.runs.suffix(ChannelBook.keptExchanges)
        readStamps[thread.id] = thread.updatedAt
    }

    private var selections: Set<ChannelSelection> {
        lookingAt.map { phoneSelections.union([$0]) } ?? phoneSelections
    }

    private func priority(_ owners: KittenBoard.Owners) -> (AgentThread) -> Int {
        let viewing = viewingThreads
        let isOnScreen = isOnScreen(owners)
        return { viewing.contains($0.id) ? 0 : isOnScreen($0) ? 1 : 2 }
    }

    private func isOnScreen(_ owners: KittenBoard.Owners) -> (AgentThread) -> Bool {
        let isWithShades = isWithShades
        let isCatsWork = isCatsWork
        let mine = messagesThreads()
        let places = Set(selections.map(\.place))
        return { thread in
            places.contains { place in
                switch place {
                case .channel(.shades):
                    isWithShades(thread) || owners.of(thread) == nil && (isCatsWork(thread) || mine[thread.id] != nil)
                case .channel(.kitten(let kitten)):
                    owners.of(thread)?.id == kitten
                case .threads:
                    !isWithShades(thread)
                case .activity:
                    false
                }
            }
        }
    }

    private enum ReadStep {
        case opened
        case landed(AgentThread, ThreadTranscript?, isFull: Bool)
    }

    private func read(_ threads: [AgentThread], whatsOnScreenFirst owners: KittenBoard.Owners? = nil, full: (AgentThread) -> Bool, landed: (AgentThread, ThreadTranscript?, Bool) -> Void) async -> Int {
        let backend = backend
        let (openings, opening) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        let reader = UUID()
        whenOpened[reader] = { opening.yield() }
        defer { whenOpened[reader] = nil }
        return await withTaskGroup(of: ReadStep.self) { group in
            var waiting = Array(threads.reversed())
            var orderedFor = selections
            var reading = 0
            var read = 0
            var skippedAlreadyRead = 0
            @MainActor func waitToBeOpened() {
                group.addTask {
                    for await _ in openings { break }
                    return .opened
                }
            }
            @MainActor func readMore() {
                if let owners, orderedFor != selections {
                    orderedFor = selections
                    let priorityOf = priority(owners)
                    waiting = waiting
                        .map { (thread: $0, priority: priorityOf($0)) }
                        .sorted { ($1.priority, $0.thread.updatedAt) < ($0.priority, $1.thread.updatedAt) }
                        .map(\.thread)
                }
                let atOnce = isOpen ? Self.readsAtOnce : 1
                while reading < atOnce, !Task.isCancelled, let thread = waiting.popLast() {
                    let wantsFull = full(thread)
                    if readStamps[thread.id] == thread.updatedAt, (!wantsFull || fullTranscripts.contains(thread.id)) {
                        skippedAlreadyRead += 1
                        continue
                    }
                    if let inFlight = readingActivity[thread.id],
                       inFlight.updatedAt >= thread.updatedAt,
                       (!wantsFull || inFlight.isFull) {
                        skippedAlreadyRead += 1
                        continue
                    }
                    reading += 1
                    readingMoved.insert(thread.id)
                    group.addTask {
                        let transcript = wantsFull
                            ? await backend.transcript(threadID: thread.id)
                            : await backend.latestTranscript(threadID: thread.id)
                        return .landed(thread, transcript, isFull: wantsFull)
                    }
                }
            }
            waitToBeOpened()
            readMore()
            while reading > 0, let step = await group.next() {
                switch step {
                case .opened:
                    if !Task.isCancelled { waitToBeOpened() }
                case .landed(let thread, let transcript, let isFull):
                    reading -= 1
                    readingMoved.remove(thread.id)
                    if transcript != nil { read += 1 }
                    landed(thread, transcript, isFull)
                }
                readMore()
            }
            group.cancelAll()
            return read + skippedAlreadyRead
        }
    }

    private func gather(_ sources: ChannelBook.Sources) -> ChannelBook.Gathering {
        var said = self.said
        defer { self.said = said }
        return ChannelBook.gather(sources, reusing: gathering) { reply in
            let words = said[reply] ?? ChannelBook.said(reply)
            said[reply] = words
            return words
        }
    }

    private func publish() {
        let book = book()
        if !book.alsoSentHeard.isEmpty { keepAlsoSent(book.alsoSentHeard) }
        guard book != published else { return }
        published = book
        onChange?(book)
    }

    private func book(using overrideThreads: [AgentThread]? = nil) -> ChannelBook {
        let waiting = waiting()
        let activeThreads = overrideThreads ?? threads
        let sources = ChannelBook.Sources(
            kittens: kittens(),
            threads: activeThreads,
            transcripts: transcripts,
            messagesThreads: messagesThreads(),
            withShades: Set(activeThreads.filter(isWithShades).map(\.id)),
            catsWork: Set(activeThreads.filter(isCatsWork).map(\.id)),
            couldntRead: couldntRead,
            reactions: reactions(),
            record: record,
            activityThreads: waiting.threadIDs.union(macViewingThreads),
            pendingReads: overrideThreads == nil ? unreadNew : []
        )
        let gathering = gathering.flatMap { $0.sources == sources ? $0 : nil } ?? gather(sources)
        self.gathering = gathering
        var book = ChannelBook.build(
            gathering,
            runs: runs,
            knowsWhatItsOn: knowsWhatItsOn,
            isReading: !hasRead,
            readingThreads: unreadNew.union(readingActivity.keys).union(pendingActivity.map(\.thread.id)),
            unreadable: unreadable,
            cantReachT3: cantReachT3,
            waiting: waiting,
            sent: sent,
            passedOn: passedOn,
            isUnread: isUnread,
            firstNew: firstNew,
            onPhone: onPhone(),
            shadesRoutes: shadesRoutes(),
            hasPhone: hasPhone(),
            pinnedThreads: pinnedThreads(),
            userStoppedRuns: userStoppedRuns(),
            stoppedChildren: stoppedChildren(),
            alsoSent: alsoSent(),
            olderPages: olderPages,
            loadingOlder: loadingOlder,
            searchingT3: searching?.words,
            now: now()
        )
        steady.hold(&book.waitingOn, now: now())
        pictures.fill(&book)
        return book
    }
}
