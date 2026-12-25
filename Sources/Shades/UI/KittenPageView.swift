import AppKit
import ShadesContext
import ShadesCore

@MainActor
protocol SpeechComposerTarget: AnyObject {
    var composer: ChannelComposer { get }
    func startSpeaking()
    func streamDictation(_ text: String)
    func finishDictation(_ text: String)
    func spoke(_ text: String)
    func stopSpeaking()
}

extension SpeechComposerTarget {
    func keepDictation(_ text: String) {
        composer.onlyKeepWords()
        finishDictation(text)
    }
}

final class KittenPageView: QuietView, SpeechComposerTarget {
    private static let tileSide = Opal.Space.block + Opal.Space.small
    private static let topBarHeight = Opal.Space.section

    var onOpenThread: ((String, ChannelID) -> Void)?
    var onOpenNewThread: ((String, ChannelPlace, Bool) -> Void)?
    var onAction: ((MessagesAction) -> Void)?
    var onTogglePin: ((String) -> Void)?
    var onMarkThreadRead: ((String) -> Void)?
    var onMarkThreadUnread: ((String) -> Void)?
    var onMarkAllRead: (() -> Void)?
    var onOpenInT3: ((String) -> Void)?
    var onIssues: (() -> Void)?
    var onBacklog: ((String) -> Void)?
    var onAllRoutines: (() -> Void)?
    var onShowSidebar: (() -> Void)?
    var onAttach: ((ChannelComposer, NSView) -> Void)?
    var onMic: (() -> Void)?
    var onFinishDictation: (() -> Void)?
    var onStopListening: (() -> Void)?
    var onStopDictationAndSend: (() -> Void)?
    var onEscape: (() -> Void)?
    var now: () -> Date = Date.init
    weak var menuHost: NSView?

    var draftStore: DraftStore? {
        didSet {
            if draftStore != nil {
                composer.onDraftChanged = { [weak self] text, _ in
                    self?.draftChanged(text)
                }
            } else {
                composer.onDraftChanged = nil
            }
        }
    }

    var showsSidebarButton = false {
        didSet {
            guard showsSidebarButton != oldValue else { return }
            sidebarButton.isHidden = !showsSidebarButton
            needsLayout = true
        }
    }

    var backlogs: [String: Backlog] = [:] {
        didSet {
            guard backlogs != oldValue else { return }
            snapshot = nil
            guard let book else { return }
            show(channelID, in: book, isNewSelection: false)
        }
    }

    let sidebarButton: QuietButton = {
        let button = QuietButton("", style: .quiet, size: .icon, leadingSymbol: "sidebar.leading")
        button.setAccessibilityLabel("Show sidebar")
        button.toolTip = "Show sidebar (⌘B)"
        button.isHidden = true
        return button
    }()

    let shell = PageShell()
    private let columnView = PageDocumentView()
    let headerView = KittenPageHeader()
    let composer = ChannelComposer()
    private(set) var channelID: ChannelID = .shades
    private(set) var inProgressRows: [PageFlatRow] = []
    private(set) var routineRows: [RoutineRowView] = []
    private(set) var allRoutinesButton: QuietButton?
    private(set) var recentRows: [PageFlatRow] = []
    private(set) var backlogRows: [KittenBacklogRow] = []
    private(set) var loadOlderButton: QuietButton?

    private static let overscan: CGFloat = 160
    static let agesKeep: TimeInterval = 60

    var isResizing = false {
        didSet {
            guard isResizing != oldValue else { return }
            headerView.drawsQuickly = isResizing
            for row in inProgressRows { row.drawsQuickly = isResizing }
            for row in recentRows { row.drawsQuickly = isResizing }
            if isResizing {
                if !isHidden { attachVisibleSections() }
            } else {
                if !isHidden {
                    layoutDocument(forceMeasure: true)
                } else {
                    lastColumnWidth = -1
                }
            }
        }
    }

    private struct SpokenChannel {
        let id: ChannelID
        let target: MessageTarget
        var leftWith: DictationDraft?
    }

    private let notificationsMenu = NotificationsMenu()
    private var book: ChannelBook?
    private var drafts: [ChannelID: ChannelPane.Draft] = [:]
    private var spokenChannel: SpokenChannel?
    private var isShowing = false
    private var isLayingOut = false
    private var snapshot: Snapshot?
    private var snapshotAt = Date.distantPast
    private var sectionViews: [NSView] = []
    private var sectionFrames: [NSRect] = []
    private var lastComposerHeight: CGFloat = -1
    private var rowCache: [String: PageFlatRow] = [:]
    private var routineRowCache: [String: RoutineRowView] = [:]
    private var lastLayoutWidth: CGFloat = -1
    private var lastColumnWidth: CGFloat = -1
    private var lastContentHeight: CGFloat = 0
    private var lastShowsSidebarButton = false

    private struct Snapshot: Equatable {
        var channelID: ChannelID
        var title: String
        var subtitle: String
        var state: KittenStatus.State?
        var jacket: UInt32?
        var muted: Bool
        var issueCount: Int
        var inProgress: [PageFlatRow.Content]
        var routines: [RoutineEntry]
        var totalRoutines: Int
        var recent: [PageFlatRow.Content]
        var isCut: Bool
        var backlog: Backlog

        var withoutAges: Snapshot {
            var copy = self
            for index in copy.inProgress.indices { copy.inProgress[index].age = nil }
            for index in copy.routines.indices { copy.routines[index].statusLine = "" }
            for index in copy.recent.indices { copy.recent[index].age = nil }
            return copy
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        sidebarButton.onPress = { [weak self] in self?.onShowSidebar?() }
        addSubview(shell)
        addSubview(sidebarButton)
        shell.document.addSubview(columnView)
        columnView.addSubview(headerView)
        columnView.addSubview(composer)
        shell.scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(scrolled),
            name: NSView.boundsDidChangeNotification,
            object: shell.scroll.contentView
        )

        composer.onSend = { [weak self] words, target, files, _ in
            self?.handleSend(words: words, target: target, files: files)
        }
        composer.onResize = { [weak self] in
            self?.composerHeightChanged()
        }
        composer.onAttach = { [weak self] anchor in
            guard let self else { return }
            self.onAttach?(self.composer, anchor)
        }
        composer.onMic = { [weak self] in
            self?.focusComposer()
            self?.onMic?()
        }
        composer.onFinishDictation = { [weak self] in
            self?.onFinishDictation?()
        }
        composer.onStopListening = { [weak self] in
            self?.onStopListening?()
        }
        composer.onStopDictationAndSend = { [weak self] in
            self?.onStopDictationAndSend?()
        }
        composer.onEscape = { [weak self] in
            self?.onEscape?()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }

    func focusComposer() {
        guard composer.target != nil else { return }
        window?.makeKey()
        window?.makeFirstResponder(composer.textView)
    }

    func flushDraft() {
        guard let draftStore else { return }
        if let target = composer.target {
            persistDraft(text: composer.textView.string, target: target, for: channelID, flush: true)
        } else {
            draftStore.flush()
        }
    }

    func refreshTimes() {
        guard let book, !isHiddenOrHasHiddenAncestor else { return }
        snapshotAt = .distantPast
        show(channelID, in: book, isNewSelection: false)
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        if let book { show(channelID, in: book, isNewSelection: false) }
    }

    func restyle() {
        composer.restyle()
        snapshot = nil
        rowCache = [:]
        routineRowCache = [:]
        if let book { show(channelID, in: book, isNewSelection: false) }
        needsDisplay = true
    }

    func startSpeaking() {
        spokenChannel = composer.target.map { SpokenChannel(id: channelID, target: $0) }
    }

    private func finishedElsewhere(_ text: String, for spot: SpokenChannel) -> Bool {
        guard spot.id != channelID else { return false }
        composer.clearDictationState()
        var draft = drafts[spot.id] ?? ChannelPane.Draft(text: "", target: spot.target)
        draft.text = (spot.leftWith ?? DictationDraft(typed: draft.text)).finished(with: text)
        drafts[spot.id] = draft.isEmpty ? nil : draft
        persistDraft(text: draft.text, target: draft.target, for: spot.id, flush: true)
        NSSound.beep()
        return true
    }

    func streamDictation(_ text: String) {
        guard let spot = spokenChannel, spot.id == channelID else { return }
        composer.streamDictation(text)
    }

    func finishDictation(_ text: String) {
        let spot = spokenChannel
        spokenChannel = nil
        if let spot, finishedElsewhere(text, for: spot) { return }
        composer.finishDictation(finalText: text)
        layoutDocument()
    }

    func spoke(_ text: String) {
        let spot = spokenChannel
        spokenChannel = nil
        if let spot, finishedElsewhere(text, for: spot) { return }
        let words = composer.takeDictation(adding: text)
        guard let spot, spot.id == channelID, let book, spot.target.isReady, spot.target.isStill(in: book),
              !words.isEmpty || !composer.attachments.isEmpty
        else {
            composer.textView.string = words
            if let target = composer.target {
                persistDraft(text: words, target: target, for: channelID, flush: true)
            }
            layoutDocument()
            NSSound.beep()
            return
        }
        let files = composer.takeAttachments()
        composer.showDraft("")
        clearDraft(for: channelID)
        handleSend(words: words, target: spot.target, files: files)
    }

    func stopSpeaking() {
        spokenChannel = nil
        composer.cancelDictation()
        layoutDocument()
    }

    func show(_ id: ChannelID, in book: ChannelBook, isNewSelection: Bool) {
        let switching = id != channelID || self.book == nil
        let currentNow = now()
        let sameBook = !switching && self.book == book && snapshot != nil && currentNow.timeIntervalSince(snapshotAt) < Self.agesKeep
        if sameBook {
            if isNewSelection {
                shell.scroll.contentView.scroll(to: .zero)
                shell.scroll.reflectScrolledClipView(shell.scroll.contentView)
            }
            let targetComposerHeight = composer.target != nil ? composer.height : 0
            if abs(bounds.width - lastLayoutWidth) >= 0.5
                || abs(targetComposerHeight - lastComposerHeight) >= 0.5
                || lastColumnWidth < 0
            {
                layoutDocument(knownComposerHeight: targetComposerHeight)
            }
            return
        }
        isShowing = true
        if switching, self.book != nil {
            if spokenChannel?.id == channelID { spokenChannel?.leftWith = composer.dictationSoFar }
            saveCurrentDraft(for: channelID, flush: true)
        }
        channelID = id
        self.book = book

        let target = MessageTarget.standard(for: .channel(id), in: book)
        let hadTarget = composer.target != nil
        if switching || (!hadTarget && !composer.hasDraft && target != nil) {
            restoreDraft(for: id, target: target)
        }
        composer.isWorking = false
        composer.isHeld = false
        composer.show(target, label: nil, alsoSendTo: nil, mentionable: book.mentionable, replyToName: book.name(of: id))
        isShowing = false

        let next = makeSnapshot(for: id, in: book, currentNow: currentNow)
        snapshotAt = currentNow
        let rebuilt = next.withoutAges != snapshot?.withoutAges
        snapshot = next
        if rebuilt {
            rebuild(from: next, in: book)
        } else {
            showAges(in: next)
        }
        if isNewSelection || switching {
            shell.scroll.contentView.scroll(to: .zero)
            shell.scroll.reflectScrolledClipView(shell.scroll.contentView)
        }
        let targetComposerHeight = composer.target != nil ? composer.height : 0
        if rebuilt
            || isNewSelection
            || switching
            || abs(bounds.width - lastLayoutWidth) >= 0.5
            || abs(targetComposerHeight - lastComposerHeight) >= 0.5
        {
            layoutDocument()
        }
    }

    private func handleSend(words: String, target: MessageTarget, files: [Drop]) {
        let named = target == .router ? MessageTarget.mentioned(in: words, among: book?.mentionable ?? []) : nil
        clearDraft(for: channelID)
        switch named.map(MessageTarget.newThread) ?? target {
        case .newThread(let kitten):
            let topic = "sent-\(UUID().uuidString)"
            let typing = window?.firstResponder === composer.textView
            onAction?(.startTopic(words, with: kitten, id: topic, files: files))
            onOpenNewThread?(topic, .channel(channelID), typing)
        default:
            onAction?(.send(words, to: target, shownIn: channelID, files: files))
        }
    }

    private func draftChanged(_ text: String) {
        guard !isShowing, let target = composer.target else { return }
        persistDraft(text: text, target: target, for: channelID, flush: false)
    }

    private func saveCurrentDraft(for id: ChannelID, flush: Bool) {
        guard let target = composer.target else {
            drafts[id] = nil
            if flush { draftStore?.flush() }
            return
        }
        let text = composer.typedText
        let hasDraft = text.contains { !$0.isWhitespace } || !composer.attachments.isEmpty
        drafts[id] = hasDraft ? ChannelPane.Draft(text: text, attachments: composer.attachments, target: target) : nil
        persistDraft(text: text, target: target, for: id, flush: flush)
    }

    private func restoreDraft(for id: ChannelID, target: MessageTarget?) {
        let said = spokenChannel?.id == id ? spokenChannel?.leftWith : nil
        if let memory = drafts.removeValue(forKey: id) {
            composer.showDraft(memory.text, attachments: memory.attachments, for: target ?? memory.target, hearing: said)
            return
        }
        let box = ChannelPane.Box.place(.channel(id))
        if target != nil, let saved = draftStore?.draft(for: box) {
            composer.showDraft(saved.text, attachments: [], hearing: said)
            return
        }
        composer.showDraft("", attachments: [], hearing: said)
    }

    private func persistDraft(text: String, target: MessageTarget, for id: ChannelID, flush: Bool) {
        guard let draftStore else { return }
        let box = ChannelPane.Box.place(.channel(id))
        guard text.contains(where: { !$0.isWhitespace }) else {
            draftStore.set(nil, for: box, flush: flush)
            return
        }
        draftStore.set(SavedDraft(text: text, updatedAt: now()), for: box, flush: flush)
    }

    private func clearDraft(for id: ChannelID) {
        drafts[id] = nil
        draftStore?.set(nil, for: .place(.channel(id)), flush: true)
    }

    private struct PreviewKey: Hashable {
        var threadID: String
        var latestID: String
        var latestLength: Int
        var replyCount: Int
    }

    private static var previewCache: [PreviewKey: String?] = [:]
    private static let previewCacheLimit = 2_000
    private static let previewLines = 3

    static func newestPreview(for threadID: String, in book: ChannelBook) -> String? {
        guard let thread = book.threads[threadID] else { return nil }
        let latest = thread.latest
        let key = PreviewKey(
            threadID: threadID,
            latestID: latest.id,
            latestLength: latest.text?.count ?? -1,
            replyCount: thread.replies.count
        )
        if let cached = previewCache[key] { return cached }
        var found: String?
        for message in thread.replies.reversed() {
            guard let raw = message.text else { continue }
            let cleaned = cleanPreview(raw)
            if !cleaned.isEmpty {
                found = cleaned
                break
            }
        }
        if found == nil, let raw = thread.parent.text {
            let cleaned = cleanPreview(raw)
            if !cleaned.isEmpty { found = cleaned }
        }
        if previewCache.count >= previewCacheLimit {
            previewCache.removeAll(keepingCapacity: true)
        }
        previewCache[key] = found
        return found
    }

    private static func cleanPreview(_ text: String) -> String {
        var linesSaid = 0
        var end = text.startIndex
        while linesSaid < previewLines, end < text.endIndex {
            let lineEnd = text[end...].firstIndex(where: \.isNewline) ?? text.endIndex
            let line = MessageSearch.plain(String(text[end..<lineEnd]))
            if !line.allSatisfy(\.isWhitespace) { linesSaid += 1 }
            end = lineEnd < text.endIndex ? text.index(after: lineEnd) : lineEnd
        }
        let said = MessageSearch.plain(String(text[..<end]))
        return said.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func statusStyle(for waiting: WaitingOn?) -> OpalBadge.Style {
        switch waiting {
        case .you: .warning
        case .pullRequest(_, checking: false): .outlined
        default: .neutral
        }
    }

    private func makeSnapshot(for id: ChannelID, in book: ChannelBook, currentNow: Date) -> Snapshot {
        let title = book.name(of: id)
        let status: KittenStatus? = switch id {
        case .shades: nil
        case .kitten(let kittenID): book.statuses.first { $0.kitten.id == kittenID }
        }
        let subtitle: String = switch id {
        case .shades:
            CatWords.shadesSubtitle
        case .kitten:
            if let status {
                if status.state == .idle {
                    status.kitten.role
                } else {
                    "\(status.kitten.role) · \(CatWords.kittenState(status.state))"
                }
            } else {
                ""
            }
        }
        let jacket = status.flatMap { ChannelSpeakerLook.color(of: $0.kitten) }
        let notifications = book.waiting.notifications[id.settingsKey] ?? ChannelNotifications()
        let issueCount: Int = switch id {
        case .shades: 0
        case .kitten(let kittenID): book.issues.first(where: { $0.kitten.id == kittenID })?.threads.count ?? 0
        }
        let backlog: Backlog = switch id {
        case .shades: Backlog()
        case .kitten(let kittenID): backlogs[kittenID] ?? Backlog()
        }

        let allForKitten = SidebarThreadEntry.forChannel(id, in: book)

        var inProgress: [PageFlatRow.Content] = []
        var recent: [PageFlatRow.Content] = []
        for entry in allForKitten {
            let preview = Self.newestPreview(for: entry.id, in: book)
            let age = SidebarAge.short(from: entry.updatedAt, now: currentNow)
            let waiting = book.waitingOn[entry.id]
            let content = PageFlatRow.Content(
                id: entry.id,
                title: entry.title,
                preview: preview,
                age: age,
                statusText: entry.statusText,
                statusStyle: Self.statusStyle(for: waiting),
                isUnread: entry.isUnread,
                isPinned: entry.isPinned,
                showsDivider: true,
                canOpenInT3: entry.canOpenInT3,
                anyUnread: entry.anyUnread
            )
            if entry.statusText != nil {
                inProgress.append(content)
            } else {
                recent.append(content)
            }
        }
        if !inProgress.isEmpty { inProgress[inProgress.count - 1].showsDivider = false }
        if !recent.isEmpty { recent[recent.count - 1].showsDivider = false }

        let isCut = book.channel(id)?.isCut ?? false
        let allRoutines: [RoutineEntry] = switch id {
        case .shades: []
        case .kitten(let kittenID): RoutineBoard.entries(forKitten: kittenID, in: book, now: currentNow)
        }
        let shownRoutines = Array(allRoutines.prefix(RoutineBoard.kittenPageLimit))

        return Snapshot(
            channelID: id,
            title: title,
            subtitle: subtitle,
            state: status?.state,
            jacket: jacket,
            muted: notifications.muted,
            issueCount: issueCount,
            inProgress: inProgress,
            routines: shownRoutines,
            totalRoutines: allRoutines.count,
            recent: recent,
            isCut: isCut,
            backlog: backlog
        )
    }

    private func showAges(in snap: Snapshot) {
        for (row, content) in zip(inProgressRows, snap.inProgress) { row.update(content: content) }
        for (row, entry) in zip(routineRows, snap.routines) { row.show(statusLine: entry.statusLine) }
        for (row, content) in zip(recentRows, snap.recent) { row.update(content: content) }
    }

    private func rebuild(from snap: Snapshot, in book: ChannelBook) {
        let status: KittenStatus? = switch snap.channelID {
        case .shades: nil
        case .kitten(let kittenID): book.statuses.first { $0.kitten.id == kittenID }
        }
        headerView.configure(
            title: snap.title,
            subtitle: snap.subtitle,
            status: status,
            jacket: snap.jacket,
            muted: snap.muted,
            issueCount: snap.issueCount,
            backlogCount: snap.backlog.items.count,
            onNotifications: { [weak self] anchor in
                guard let self, let book = self.book else { return }
                let id = self.channelID
                let current = book.waiting.notifications[id.settingsKey] ?? ChannelNotifications()
                self.notificationsMenu.show(current, phone: book.waiting.phone, under: anchor) { [weak self] updated in
                    self?.onAction?(.notifications(id, updated))
                }
            },
            onIssues: { [weak self] in self?.onIssues?() },
            onBacklog: { [weak self] in
                guard let self, case .kitten(let kittenID) = self.channelID else { return }
                self.onBacklog?(kittenID)
            }
        )

        sectionViews.forEach { $0.removeFromSuperview() }
        sectionViews = []
        sectionFrames = []
        lastColumnWidth = -1
        inProgressRows = []
        routineRows = []
        allRoutinesButton = nil
        recentRows = []
        backlogRows = []
        loadOlderButton = nil
        var nextRowCache: [String: PageFlatRow] = [:]
        var nextRoutineCache: [String: RoutineRowView] = [:]

        if !snap.inProgress.isEmpty {
            let header = PageSectionHeader(title: "In progress", count: snap.inProgress.count)
            addSectionView(header)
            for item in snap.inProgress {
                let row = reuseOrMakeThreadRow(item, home: snap.channelID, nextCache: &nextRowCache)
                inProgressRows.append(row)
                addSectionView(row)
            }
        }

        if !snap.routines.isEmpty {
            let routinesHeader = PageSectionHeader(title: CatWords.routinesTitle, count: snap.totalRoutines)
            addSectionView(routinesHeader)
            for (index, entry) in snap.routines.enumerated() {
                let showsDivider = index + 1 < snap.routines.count
                let row: RoutineRowView
                if let cached = routineRowCache[entry.id], cached.entry == entry, cached.showsDivider == showsDivider {
                    row = cached
                } else {
                    row = RoutineRowView(entry: entry, showsDivider: showsDivider)
                    row.onOpenThread = { [weak self] threadID, home in
                        self?.onOpenThread?(threadID, home ?? snap.channelID)
                    }
                    row.onToggleEnabled = { [weak self] enabled in
                        self?.onAction?(.setRoutineEnabled(id: entry.task.id, enabled: enabled, machine: entry.task.machine))
                    }
                    row.onRunNow = { [weak self] in
                        self?.onAction?(.runRoutineNow(id: entry.task.id, machine: entry.task.machine))
                    }
                }
                nextRoutineCache[entry.id] = row
                routineRows.append(row)
                addSectionView(row)
            }
            if snap.totalRoutines > RoutineBoard.kittenPageLimit {
                let button = QuietButton(CatWords.allRoutines(snap.totalRoutines), style: .text, size: .small) { [weak self] in
                    self?.onAllRoutines?()
                }
                allRoutinesButton = button
                addSectionView(button)
            }
        }

        let recentHeader = PageSectionHeader(title: "Recent", count: snap.recent.count)
        addSectionView(recentHeader)
        if snap.recent.isEmpty && snap.inProgress.isEmpty {
            let empty = OpalEmptyState(
                symbol: "bubble.left.and.bubble.right",
                title: "No threads yet",
                message: "Send a message above to start one with \(snap.title)."
            )
            addSectionView(empty)
        } else if snap.recent.isEmpty {
            let empty = OpalEmptyState(
                symbol: "clock",
                title: "No finished threads yet",
                message: "Finished conversations with \(snap.title) will appear here."
            )
            addSectionView(empty)
        } else {
            for item in snap.recent {
                let row = reuseOrMakeThreadRow(item, home: snap.channelID, nextCache: &nextRowCache)
                recentRows.append(row)
                addSectionView(row)
            }
            if snap.isCut {
                let button = QuietButton(CatWords.loadOlder, style: .text, size: .small) { [weak self] in
                    guard let self else { return }
                    self.onAction?(.older(self.channelID))
                }
                loadOlderButton = button
                addSectionView(button)
            }
        }

        if !snap.backlog.items.isEmpty {
            let backlogHeader = PageSectionHeader(title: CatWords.backlogTitle, count: snap.backlog.items.count)
            addSectionView(backlogHeader)
            for level in Backlog.Level.allCases {
                let items = snap.backlog.items.filter { $0.level == level }
                guard !items.isEmpty else { continue }
                addSectionView(PageGroupLabel(level.rawValue))
                for (index, item) in items.enumerated() {
                    let row = KittenBacklogRow(item: item, showsDivider: index + 1 < items.count)
                    backlogRows.append(row)
                    addSectionView(row)
                }
            }
        }
        rowCache = nextRowCache
        routineRowCache = nextRoutineCache
    }

    private func addSectionView(_ view: NSView) {
        sectionViews.append(view)
    }

    private func reuseOrMakeThreadRow(_ content: PageFlatRow.Content, home: ChannelID, nextCache: inout [String: PageFlatRow]) -> PageFlatRow {
        let row: PageFlatRow
        if let cached = rowCache[content.id] {
            cached.update(content: content)
            row = cached
        } else {
            row = PageFlatRow(content: content)
        }
        row.menuHost = menuHost
        row.onOpen = { [weak self] in self?.onOpenThread?(content.id, home) }
        row.onTogglePin = { [weak self] in self?.onTogglePin?(content.id) }
        row.onMarkRead = { [weak self] in self?.onMarkThreadRead?(content.id) }
        row.onMarkUnread = { [weak self] in self?.onMarkThreadUnread?(content.id) }
        row.onMarkAllRead = { [weak self] in self?.onMarkAllRead?() }
        row.onOpenInT3 = { [weak self] in self?.onOpenInT3?(content.id) }
        nextCache[content.id] = row
        return row
    }

    @objc private func scrolled(_ notification: Notification) {
        guard !isLayingOut else { return }
        attachVisibleSections()
    }

    private func composerHeightChanged() {
        guard composer.target != nil else { return }
        let nextHeight = composer.height
        guard abs(nextHeight - lastComposerHeight) >= 0.5 else { return }
        if abs(bounds.width - lastLayoutWidth) < 0.5,
           lastComposerHeight >= 0,
           sectionFrames.count == sectionViews.count
        {
            let delta = nextHeight - lastComposerHeight
            lastComposerHeight = nextHeight
            var nextComposerFrame = composer.frame
            nextComposerFrame.size.height = nextHeight
            composer.frame = nextComposerFrame
            for index in sectionFrames.indices {
                sectionFrames[index].origin.y += delta
            }
            lastContentHeight += delta
            let totalHeight = max(lastContentHeight + PageShell.bottomPadding, shell.bounds.height)
            let docFrame = NSRect(x: 0, y: 0, width: bounds.width, height: totalHeight)
            if shell.document.frame != docFrame {
                shell.document.frame = docFrame
            }
            var nextColumnFrame = columnView.frame
            nextColumnFrame.size.height = totalHeight
            if columnView.frame != nextColumnFrame {
                columnView.frame = nextColumnFrame
            }
            attachVisibleSections()
            return
        }
        layoutDocument()
    }

    private func layoutDocument(forceMeasure: Bool = false, knownComposerHeight: CGFloat? = nil) {
        let width = bounds.width
        let column = PageShell.column(in: width)
        let pad = Opal.Space.large
        let composerHeight = knownComposerHeight ?? (composer.target != nil ? composer.height : 0)

        if !forceMeasure,
           abs(column.width - lastColumnWidth) < 0.5,
           showsSidebarButton == lastShowsSidebarButton,
           sectionFrames.count == sectionViews.count,
           abs(composerHeight - lastComposerHeight) < 0.5
        {
            lastLayoutWidth = width
            let totalHeight = max(lastContentHeight + PageShell.bottomPadding, shell.bounds.height)
            let docFrame = NSRect(x: 0, y: 0, width: width, height: totalHeight)
            if shell.document.frame != docFrame {
                shell.document.frame = docFrame
            }
            let colFrame = NSRect(x: column.minX - pad, y: 0, width: column.width + pad * 2, height: totalHeight)
            if columnView.frame != colFrame {
                columnView.frame = colFrame
            }
            return
        }

        var y: CGFloat = showsSidebarButton ? Self.topBarHeight + Opal.Space.large : PageShell.topPadding

        let headerHeight = (isResizing && !forceMeasure && headerView.frame.height > 0)
            ? headerView.frame.height
            : headerView.naturalHeight(width: column.width)
        let nextHeaderFrame = NSRect(x: pad, y: y, width: column.width, height: headerHeight)
        if headerView.frame != nextHeaderFrame { headerView.frame = nextHeaderFrame }
        y += headerHeight + Opal.Space.row

        lastComposerHeight = composerHeight
        lastLayoutWidth = width
        lastColumnWidth = column.width
        if composer.target != nil {
            composer.isHidden = false
            let nextComposerFrame = NSRect(x: 0, y: y, width: column.width + pad * 2, height: composerHeight)
            if composer.frame != nextComposerFrame { composer.frame = nextComposerFrame }
            y += composerHeight + PageShell.sectionGap
        } else {
            composer.isHidden = true
            y += Opal.Space.large
        }

        let reuse = isResizing && !forceMeasure && sectionFrames.count == sectionViews.count
        var nextFrames: [NSRect] = []
        nextFrames.reserveCapacity(sectionViews.count)
        var isFirstSection = true
        for (index, view) in sectionViews.enumerated() {
            if let sectionHeader = view as? PageSectionHeader {
                if !isFirstSection { y += PageShell.sectionGap }
                isFirstSection = false
                let height = sectionHeader.naturalHeight
                nextFrames.append(NSRect(x: pad, y: y, width: column.width, height: height))
                y += height + Opal.Space.tight
            } else if let group = view as? PageGroupLabel {
                let height = group.naturalHeight
                nextFrames.append(NSRect(x: pad, y: y, width: column.width, height: height))
                y += height
            } else if let row = view as? PageFlatRow {
                let outset = PageFlatRow.horizontalOutset
                let height = reuse ? sectionFrames[index].height : row.naturalHeight(columnWidth: column.width)
                nextFrames.append(NSRect(x: pad - outset, y: y, width: column.width + outset * 2, height: height))
                y += height
            } else if let routineRow = view as? RoutineRowView {
                let outset = RoutineRowView.horizontalOutset
                let height = reuse ? sectionFrames[index].height : routineRow.naturalHeight(columnWidth: column.width)
                nextFrames.append(NSRect(x: pad - outset, y: y, width: column.width + outset * 2, height: height))
                y += height
            } else if let backlogRow = view as? KittenBacklogRow {
                let height = reuse ? sectionFrames[index].height : backlogRow.naturalHeight(width: column.width)
                nextFrames.append(NSRect(x: pad, y: y, width: column.width, height: height))
                y += height
            } else if let empty = view as? OpalEmptyState {
                let height = reuse ? sectionFrames[index].height : empty.naturalHeight(width: column.width)
                let frame = NSRect(x: pad, y: y + Opal.Space.small, width: column.width, height: height)
                nextFrames.append(frame)
                y = frame.maxY + Opal.Space.small
            } else if let button = view as? QuietButton {
                let frame = NSRect(x: pad, y: y + Opal.Space.small, width: button.frame.width, height: button.frame.height)
                nextFrames.append(frame)
                y = frame.maxY + Opal.Space.small
            } else {
                nextFrames.append(.zero)
            }
        }
        sectionFrames = nextFrames
        lastContentHeight = y
        lastShowsSidebarButton = showsSidebarButton

        let totalHeight = max(y + PageShell.bottomPadding, shell.bounds.height)
        let docFrame = NSRect(x: 0, y: 0, width: width, height: totalHeight)
        if shell.document.frame != docFrame {
            shell.document.frame = docFrame
        }
        let colFrame = NSRect(x: column.minX - pad, y: 0, width: column.width + pad * 2, height: totalHeight)
        if columnView.frame != colFrame {
            columnView.frame = colFrame
        }
        attachVisibleSections()
    }

    private func attachVisibleSections() {
        let clip = shell.scroll.contentView.bounds
        let attachAll = clip.height <= 0
        let margin = isResizing ? 0 : Self.overscan
        let minY = clip.minY - margin
        let maxY = clip.maxY + margin
        let responder = window?.firstResponder as? NSView
        for (view, frame) in zip(sectionViews, sectionFrames) {
            let wanted = attachAll
                || view === loadOlderButton
                || view === allRoutinesButton
                || (frame.maxY >= minY && frame.minY <= maxY)
                || (responder?.isDescendant(of: view) == true)
            if wanted {
                if view.frame != frame { view.frame = frame }
                if view.superview !== columnView { columnView.addSubview(view) }
            } else if view.superview === columnView {
                view.removeFromSuperview()
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if point.y < Self.topBarHeight {
            window?.performDrag(with: event)
        }
    }

    override func layout() {
        isLayingOut = true
        defer { isLayingOut = false }
        super.layout()
        if shell.frame != bounds { shell.frame = bounds }
        if showsSidebarButton {
            let origin = NSPoint(
                x: Opal.Space.large,
                y: ((Self.topBarHeight - sidebarButton.frame.height) / 2).rounded()
            )
            if sidebarButton.frame.origin != origin { sidebarButton.frame.origin = origin }
        }
        let targetComposerHeight = composer.target != nil ? composer.height : 0
        if abs(bounds.width - lastLayoutWidth) >= 0.5
            || showsSidebarButton != lastShowsSidebarButton
            || sectionFrames.count != sectionViews.count
            || abs(targetComposerHeight - lastComposerHeight) >= 0.5
        {
            layoutDocument(knownComposerHeight: targetComposerHeight)
        } else {
            let totalHeight = max(lastContentHeight + PageShell.bottomPadding, shell.bounds.height)
            let docFrame = NSRect(x: 0, y: 0, width: bounds.width, height: totalHeight)
            if shell.document.frame != docFrame { shell.document.frame = docFrame }
            var colFrame = columnView.frame
            colFrame.size.height = totalHeight
            if columnView.frame != colFrame { columnView.frame = colFrame }
            attachVisibleSections()
        }
    }
}

final class KittenPageHeader: QuietView {
    private static let tileSide = Opal.Space.block + Opal.Space.small
    private static let catInset = Opal.Space.tight

    private var title = ""
    private var subtitle = ""
    private var jacket: UInt32?
    private var catView: SidebarCat?
    private var buttons: [QuietButton] = []
    private(set) var notificationsButton: QuietButton?
    private var cachedSubtitleHeight: (width: CGFloat, textSize: TextSize, height: CGFloat)?
    var drawsQuickly = false {
        didSet { if drawsQuickly != oldValue { needsDisplay = true } }
    }

    func configure(
        title: String,
        subtitle: String,
        status: KittenStatus?,
        jacket: UInt32?,
        muted: Bool,
        issueCount: Int,
        backlogCount: Int,
        onNotifications: @escaping (NSView) -> Void,
        onIssues: @escaping () -> Void,
        onBacklog: @escaping () -> Void
    ) {
        self.title = title
        self.subtitle = subtitle
        self.jacket = jacket
        cachedSubtitleHeight = nil

        catView?.removeFromSuperview()
        catView = status.map { SidebarCat(status: $0, jacket: jacket) }
        if let catView { addSubview(catView) }

        buttons.forEach { $0.removeFromSuperview() }
        buttons = []
        notificationsButton = nil

        if issueCount > 0 {
            buttons.append(QuietButton(CatWords.issues(issueCount), style: .quiet, size: .small, onPress: onIssues))
        }
        if backlogCount > 0 {
            buttons.append(QuietButton(CatWords.backlog(backlogCount), style: .quiet, size: .small, onPress: onBacklog))
        }
        let bell = QuietButton(
            muted ? CatWords.muted : CatWords.notifications,
            style: .outlined,
            size: .small,
            leadingSymbol: muted ? "bell.slash" : "bell"
        )
        bell.opensMenu = true
        bell.onPress = { [weak bell] in
            guard let bell else { return }
            onNotifications(bell)
        }
        notificationsButton = bell
        buttons.append(bell)
        buttons.forEach(addSubview)

        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel([title, subtitle].filter { !$0.isEmpty }.joined(separator: ", "))
        needsLayout = true
        needsDisplay = true
    }

    private func buttonsWidth() -> CGFloat {
        guard !buttons.isEmpty else { return 0 }
        let sum = buttons.reduce(CGFloat(0)) { $0 + $1.frame.width }
        return sum + Opal.Space.snug * CGFloat(buttons.count - 1)
    }

    private func subtitleHeight(width: CGFloat) -> CGFloat {
        guard !subtitle.isEmpty, width > 0 else { return 0 }
        let size = MessagesInk.textSize
        if let cached = cachedSubtitleHeight, cached.textSize == size, (drawsQuickly || abs(cached.width - width) < 0.5) {
            return cached.height
        }
        let attributed = TypeRole.body.words(subtitle, MessagesInk.soft)
        let measured = ceil(attributed.boundingRect(
            with: NSSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        ).height)
        let height = min(measured, ceil(TypeRole.body.line * 2))
        cachedSubtitleHeight = (width, size, height)
        return height
    }

    private func wrapsControls(width: CGFloat) -> Bool {
        let minIdentityWidth: CGFloat = Self.tileSide + Opal.Space.medium + Opal.Space.section * 4
        return width < minIdentityWidth + buttonsWidth() + Opal.Space.medium
    }

    func naturalHeight(width: CGFloat) -> CGFloat {
        let wrapped = wrapsControls(width: width)
        let textLeft = Self.tileSide + Opal.Space.medium
        let textWidth = wrapped
            ? max(width - textLeft, 0)
            : max(width - textLeft - buttonsWidth() - Opal.Space.medium, 0)
        let textHeight = TypeRole.intro.line + (subtitle.isEmpty ? 0 : Opal.Space.tight + subtitleHeight(width: textWidth))
        let topHeight = max(Self.tileSide, textHeight)
        if wrapped, let buttonHeight = buttons.first?.frame.height {
            return topHeight + Opal.Space.medium + buttonHeight
        }
        return topHeight
    }

    override func layout() {
        super.layout()
        let tile = NSRect(x: 0, y: Opal.Space.hair, width: Self.tileSide, height: Self.tileSide)
        catView?.frame = tile.insetBy(dx: Self.catInset, dy: Self.catInset)

        let wrapped = wrapsControls(width: bounds.width)
        if wrapped {
            let textLeft = Self.tileSide + Opal.Space.medium
            let textWidth = max(bounds.width - textLeft, 0)
            let textHeight = TypeRole.intro.line + (subtitle.isEmpty ? 0 : Opal.Space.tight + subtitleHeight(width: textWidth))
            let rowY = max(Self.tileSide, textHeight) + Opal.Space.medium
            var x: CGFloat = 0
            for button in buttons {
                button.frame.origin = NSPoint(x: x, y: rowY)
                x = button.frame.maxX + Opal.Space.snug
            }
        } else {
            var right = bounds.width
            for button in buttons.reversed() {
                right -= button.frame.width
                button.frame.origin = NSPoint(x: right, y: ((TypeRole.intro.line - button.frame.height) / 2).rounded())
                right -= Opal.Space.snug
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let tile = NSRect(x: 0, y: Opal.Space.hair, width: Self.tileSide, height: Self.tileSide)
        Opal.tile(in: tile, light: jacket.map(Opal.Light.of) ?? .shades)
        if catView == nil {
            CatStamp.draw(CatPose(frame: .sit), jacket: jacket, in: tile.insetBy(dx: Self.catInset, dy: Self.catInset), on: self)
        }

        let left = tile.maxX + Opal.Space.medium
        let wrapped = wrapsControls(width: bounds.width)
        let right = wrapped ? bounds.width : (buttons.first.map { $0.frame.minX - Opal.Space.medium } ?? bounds.width)
        let textWidth = max(right - left, 0)

        TypeRole.intro.words(title, MessagesInk.strong, cut: .byTruncatingTail)
            .draw(in: NSRect(x: left, y: 0, width: textWidth, height: TypeRole.intro.line))

        if !subtitle.isEmpty {
            let height = subtitleHeight(width: textWidth)
            TypeRole.body.words(subtitle, MessagesInk.soft).draw(
                with: NSRect(x: left, y: TypeRole.intro.line + Opal.Space.tight, width: textWidth, height: height),
                options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine]
            )
        }
    }
}

final class KittenBacklogRow: QuietView {
    private static let verticalPadding = Opal.Space.small
    private static let maxAboutLines: CGFloat = 2

    let item: Backlog.Item
    let showsDivider: Bool

    init(item: Backlog.Item, showsDivider: Bool) {
        self.item = item
        self.showsDivider = showsDivider
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(BacklogList.spoken(item))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var aboutLine: String? {
        let joined = [item.date, item.words.map { "\u{201C}\($0)\u{201D}" }].compactMap { $0 }.joined(separator: " · ")
        return joined.isEmpty ? nil : joined
    }

    private func measure(_ text: NSAttributedString, width: CGFloat, maxLines: CGFloat? = nil) -> CGFloat {
        guard width > 0 else { return 0 }
        let needed = ceil(text.boundingRect(
            with: NSSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        ).height)
        return maxLines.map { min(needed, ceil(TypeRole.caption.line * $0)) } ?? needed
    }

    func naturalHeight(width: CGFloat) -> CGFloat {
        let whatHeight = measure(TypeRole.body.words(item.what, MessagesInk.text), width: width)
        let aboutHeight = aboutLine.map { measure(TypeRole.caption.words($0, MessagesInk.soft), width: width, maxLines: Self.maxAboutLines) + Opal.Space.hair } ?? 0
        return Self.verticalPadding * 2 + whatHeight + aboutHeight
    }

    override func draw(_ dirtyRect: NSRect) {
        let width = bounds.width
        let what = TypeRole.body.words(item.what, MessagesInk.text)
        let whatHeight = measure(what, width: width)
        what.draw(
            with: NSRect(x: 0, y: Self.verticalPadding, width: width, height: whatHeight),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        if let line = aboutLine {
            let about = TypeRole.caption.words(line, MessagesInk.soft)
            let aboutHeight = measure(about, width: width, maxLines: Self.maxAboutLines)
            about.draw(
                with: NSRect(x: 0, y: Self.verticalPadding + whatHeight + Opal.Space.hair, width: width, height: aboutHeight),
                options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine]
            )
        }
        if showsDivider {
            MessagesInk.line.setFill()
            NSRect(x: 0, y: bounds.height - Opal.line, width: width, height: Opal.line).fill()
        }
    }
}
