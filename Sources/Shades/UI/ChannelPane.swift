import AppKit
import ShadesCore

final class ChannelPane: QuietView, SpeechComposerTarget {
    enum Role {
        case place
        case thread
    }

    static let page = 60
    static let pageWhileScrolling = 8
    private var firstPage: Int { role == .thread ? Self.page / 2 : Self.page }
    static let reuseReach = 64
    private static let wordsKept = 2_000

    let role: Role
    var onOpenThread: ((String) -> Void)?
    var onCopy: ((String) -> Void)?
    var onSelect: ((ChannelSelection) -> Void)?
    var onOpen: ((_ thread: String, _ place: ChannelPlace?, _ typing: Bool, _ report: InboxEntry?) -> Void)?
    var onClose: (() -> Void)?
    var onAction: ((MessagesAction) -> Void)?
    var onMarkUnread: ((_ thread: String, _ message: String) -> Void)?
    var onMarkRead: (([String]) -> Void)?
    var onOpenLink: ((URL) -> Void)?
    var onShowOnPhone: ((String) -> Void)?
    var onAttach: ((ChannelComposer, NSView) -> Void)?
    var onBacklog: ((String) -> Void)?
    var fetchWorkspaceFile: ((_ threadID: String, _ path: String) async -> WorkspaceFileData?)?
    var fetchAttachment: ((_ threadID: String, _ attachmentID: String, _ maxBytes: Int) async -> DownloadedAttachment?)?
    var fetchRemoteFile: ((URL) async -> RemoteFilePreview.Downloaded?)? = { await RemoteFilePreview.fetch($0) }
    var onOpenExternalAttachment: ((_ name: String, _ data: Data, _ mimeType: String?) -> Void)?
    var onShowSidebar: (() -> Void)? {
        didSet { header.onShowSidebar = onShowSidebar }
    }
    var showsSidebarButton: Bool {
        get { header.showsSidebarButton }
        set { header.showsSidebarButton = newValue }
    }
    var backlogs: [String: Backlog] = [:] {
        didSet {
            guard backlogs != oldValue, role == .place, let book else { return }
            header.show(selection.place, in: book, backlogs: backlogs)
        }
    }
    var parts = PartAnswers()

    let now: () -> Date = Date.init
    let header = ChannelHeader()
    let scroll = QuietScrollView()
    let list = MessageList()
    weak var current: ChannelRowView? {
        didSet {
            guard current !== oldValue else { return }
            oldValue?.isFocused = false
            oldValue?.isCurrent = false
            current?.isCurrent = true
            current?.isFocused = window?.firstResponder === list
        }
    }
    let composer = ChannelComposer()
    let linkBar = LinkBar()
    private(set) var selection: ChannelSelection = .activity
    private(set) var book: ChannelBook?
    var replyingTo: InboxEntry?
    var spokenTo: SpokenBox?
    var drafts: [Box: Draft] = [:]
    var parkedQueues: [Box: [QueuedMessage]] = [:]
    var held: MessageTarget?
    private(set) var shown: [ChannelRow] = []
    private(set) var items: [PaneRow] = [] {
        didSet { newLine = items.indices.lazy.compactMap { index in if case .channel(.new(let count)) = self.items[index] { (index, count) } else { nil } }.first }
    }
    private(set) var newLine: (index: Int, count: Int)?
    static let cachedConversationsLimit = 20

    var views: [ChannelRowView] = []
    var frames: [NSRect] = []
    var attachedRange: Range<Int> = 0..<0
    var lastAttachedOffset: CGFloat = -.greatestFiniteMagnitude
    weak var attachedTyping: ChannelRowView?
    var intro: ConversationIntroRow?
    var introFrame = NSRect.zero
    private(set) var lightbox: ImageLightbox?
    private(set) var filePreview: FilePreviewOverlay?
    private var filePreviewTask: Task<Void, Never>?
    private weak var filePreviewReturnFocus: NSResponder?
    var first = 0
    var words: [String: MessageWords] = [:]
    private(set) var pulls: [String: String] = [:]
    var expanded: Set<String> = []
    var expandedRuns: Set<String> = []
    var dismissedFailures: Set<String> = []
    var answeredDecisions: [String: [AnsweredDecisionRecord]] = [:]
    private var newFrom: [String: String] = [:]
    var jump: QuietButton?
    var bottomFade: BottomFadeView?
    var scrollBottomButton: ScrollToBottomButton?
    var transcriptRail: TranscriptRail?
    var railPreview: TranscriptRailPreview?
    var cachedUserTurns: [(index: Int, turn: TranscriptRail.Turn)] = []
    var cachedRailTurns: [TranscriptRail.Turn] = []
    var cachedRailTurnsVersion = 0
    var skeletonView: OpeningSkeletonView?
    var isFollowing = true
    var isProgrammaticScroll = false
    var lastScrollOffset: CGFloat = 0
    var rawContentHeight: CGFloat = 0
    var tailRoom: CGFloat = 0
    var pendingSendSelection: Box?
    var sentAnchorMessageID: String?
    private(set) var visitedConversations: [Box] = []
    private var awaitingFirstLoad = false
    var reveals: [String: StreamingReveal] = [:]
    private var revealTimer: Timer?
    var stackedSize = NSSize.zero
    var stackedFrames: [ObjectIdentifier: NSRect] = [:]
    var isPaging = false
    private(set) var isShowing = false

    var document: MessageList { list }

    init(role: Role) {
        self.role = role
        super.init(frame: .zero)
        composer.isHidden = true
        scroll.documentView = document
        scroll.onScrollWheel = { [weak self] in self?.handleScrollWheel($0) }
        scroll.onScrollerDrag = { [weak self] in self?.handleScrollerDrag() }
        list.onFocus = { [weak self] in self?.listFocused($0) }
        list.onStep = { [weak self] in self?.step($0) }
        list.onSpace = { [weak self] in
            guard let row = self?.current, row.isPressable else { return NSSound.beep() }
            row.press()
        }
        list.onCopy = { [weak self] in (self?.current as? MessageRowView)?.copyMessage() ?? false }
        list.onKeyChange = { [weak self] in self?.current?.focusChanged() }
        addSubview(scroll)
        addSubview(header)
        addSubview(composer)
        addSubview(linkBar)
        linkBar.onOpen = { [weak self] link in
            self?.showLink(nil)
            if Markup.opens(link) { self?.onOpenLink?(link) }
        }
        linkBar.onPreview = { [weak self] link in
            self?.showLink(nil)
            guard RemoteFilePreview.previewableKind(for: link) != nil else { return }
            self?.showFilePreview(.remote(url: link))
        }
        linkBar.onShowPicture = { [weak self] link in
            self?.showLink(nil)
            self?.onAction?(.showPicture(link))
        }
        linkBar.onCancel = { [weak self] in self?.showLink(nil) }
        header.onIssues = { [weak self] in self?.onSelect?(.activity) }
        header.onClose = { [weak self] in self?.onClose?() }
        header.onNotifications = { [weak self] in self?.onAction?(.notifications($0, $1)) }
        header.onBacklog = { [weak self] in self?.onBacklog?($0) }
        header.onTogglePin = { [weak self] in
            guard let self, let id = self.selection.thread else { return }
            self.onAction?(.togglePin(id))
        }
        header.onOpen = { [weak self] in
            guard let self, let id = self.selection.thread else { return }
            self.onOpenThread?(id)
        }
        header.onPhone = { [weak self] in
            guard let self, let id = self.selection.thread else { return }
            self.onShowOnPhone?(id)
        }
        composer.onSend = { [weak self] words, target, files, alternate in
            guard let self else { return }
            let named = target == .router ? MessageTarget.mentioned(in: words, among: self.book?.mentionable ?? []) : nil
            switch named.map(MessageTarget.newThread) ?? target {
            case .question(let question):
                guard self.part(of: question)?.part.takesOwnWords == true else {
                    NSSound.beep()
                    self.composer.textView.string = words
                    return
                }
                self.answer(question, with: [words])
            case .newThread(let kitten):
                let topic = "sent-\(UUID().uuidString)"
                let typing = self.window?.firstResponder === self.composer.textView
                self.noteUserSend()
                self.onAction?(.startTopic(words, with: kitten, id: topic, files: files))
                self.onOpen?(topic, nil, typing, nil)
            case .thread(let id, _, _):
                let alsoSent = self.composer.alsoSends
                self.composer.alsoSends = false
                self.noteUserSend()
                self.onAction?(.send(words, to: target, shownIn: self.book?.home(ofThread: id) ?? .shades, alsoSent: alsoSent, files: files, alternate: alternate))
                self.updateComposer()
                self.arrange(force: true)
            default:
                self.noteUserSend()
                self.onAction?(.send(words, to: target, shownIn: self.selection.channelID, files: files))
                self.updateComposer()
                self.arrange(force: true)
            }
        }
        composer.onResize = { [weak self] in self?.typed() }
        composer.onAttach = { [weak self] anchor in
            guard let self else { return }
            self.onAttach?(self.composer, anchor)
        }
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        NotificationCenter.default.addObserver(self, selector: #selector(handleSelectionChange), name: NSTextView.didChangeSelectionNotification, object: nil)
    }

    override var wantsUpdateLayer: Bool { true }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            revealTimer?.invalidate()
            revealTimer = nil
            filePreviewTask?.cancel()
            filePreviewTask = nil
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        arrange()
        showJump()
    }

    func noteUserSend() {
        pendingSendSelection = shows(selection)
        isFollowing = true
    }

    override func cancelOperation(_ sender: Any?) {
        if filePreview != nil {
            dismissFilePreview()
            return
        }
        if lightbox != nil {
            dismissLightbox()
            return
        }
        if !(window?.firstResponder is NSTextView), dismissNewestFailure() {
            return
        }
        nextResponder?.tryToPerform(#selector(cancelOperation(_:)), with: sender)
    }

    @discardableResult
    func dismissNewestFailure() -> Bool {
        for (view, _) in inSight {
            if let stopped = view as? StoppedNoticeRow, let dismiss = stopped.onDismiss {
                dismiss()
                return true
            }
            if let row = view as? MessageRowView, row.hasVisibleFailure {
                dismissFailure(row.message.id)
                return true
            }
        }
        return false
    }

    func dismissFailure(_ id: String) {
        guard dismissedFailures.insert(id).inserted else { return }
        if let row = shownMessageRows.first(where: { $0.message.id == id }) {
            row.isFailureDismissed = true
            let anchors = inSight
            stack()
            if !anchors.isEmpty { keep(anchors) }
            attach()
            return
        }
        if let book {
            show(selection, in: book, isNewSelection: false)
        }
    }

    func showLightbox(picture: NSImage, name: String) {
        dismissFilePreview()
        dismissLightbox()
        let overlay = ImageLightbox(picture: picture, name: name) { [weak self] in
            self?.dismissLightbox()
        }
        overlay.frame = bounds
        addSubview(overlay)
        lightbox = overlay
        Motion.show(overlay, .dialog)
        window?.makeFirstResponder(overlay)
    }

    func dismissLightbox() {
        guard let overlay = lightbox else { return }
        lightbox = nil
        let hadFocus = (window?.firstResponder as? NSView)?.isDescendant(of: overlay) == true
        Motion.remove(overlay, .dialog)
        if hadFocus { window?.makeFirstResponder(list) }
    }

    func showFilePreview(_ request: FilePreviewRequest) {
        let previousFocus = window?.firstResponder
        dismissLightbox()
        dismissFilePreview(restoreFocus: false)
        filePreviewReturnFocus = previousFocus

        let overlay = FilePreviewOverlay(request: request) { [weak self] in
            self?.dismissFilePreview()
        }
        overlay.onCopy = { [weak self] in self?.onCopy?($0) }
        overlay.onOpenLink = { [weak self] url in
            self?.dismissFilePreview()
            self?.ask(toOpen: url)
        }
        overlay.onRetry = { [weak self, weak overlay] in
            guard let self, let overlay else { return }
            self.loadFilePreview(request, into: overlay)
        }
        overlay.onOpenExternal = { [weak self] data, name, workspaceFile, mimeType in
            guard let self else { return }
            if let workspaceFile {
                self.onAction?(.openWorkspaceFile(threadID: request.threadID, file: workspaceFile))
            } else {
                self.onOpenExternalAttachment?(name, data, mimeType)
            }
        }
        overlay.onOpenRemote = { [weak self] url in
            self?.dismissFilePreview()
            if Markup.opens(url) { self?.onOpenLink?(url) }
        }
        overlay.frame = bounds
        addSubview(overlay)
        filePreview = overlay
        Motion.show(overlay, .dialog)
        window?.makeFirstResponder(overlay)
        loadFilePreview(request, into: overlay)
    }

    private func loadFilePreview(_ request: FilePreviewRequest, into overlay: FilePreviewOverlay) {
        filePreviewTask?.cancel()
        filePreviewTask = Task { @MainActor [weak self, weak overlay] in
            guard let self, let overlay else { return }
            switch request {
            case .workspace(let threadID, let file):
                guard let fetch = self.fetchWorkspaceFile else {
                    overlay.showError(CatWords.couldntPreviewFile)
                    return
                }
                let fetched = await fetch(threadID, file.path)
                guard !Task.isCancelled, self.filePreview === overlay else { return }
                guard let fetched else {
                    overlay.showError(CatWords.couldntPreviewFile)
                    return
                }
                let loaded = await Task.detached(priority: .userInitiated) {
                    FilePreviewOverlay.Loaded(
                        name: fetched.ref.name,
                        data: fetched.data,
                        mimeType: fetched.ref.mediaType,
                        folder: fetched.ref.folder,
                        workspaceFile: fetched.ref
                    )
                }.value
                guard !Task.isCancelled, self.filePreview === overlay else { return }
                overlay.showLoaded(loaded)
            case .attachment(let threadID, let file):
                guard let attachmentID = file.attachmentID, let fetch = self.fetchAttachment else {
                    overlay.showError(CatWords.couldntPreviewFile)
                    return
                }
                let kind = FilePreviewKind.classify(name: file.name, mimeType: file.mimeType)
                let fetched = await fetch(threadID, attachmentID, kind.maxPreviewBytes)
                guard !Task.isCancelled, self.filePreview === overlay else { return }
                guard let fetched else {
                    overlay.showError(CatWords.couldntPreviewFile)
                    return
                }
                let fileName = file.name
                let resolvedMime = fetched.mimeType ?? file.mimeType
                let loaded = await Task.detached(priority: .userInitiated) {
                    FilePreviewOverlay.Loaded(
                        name: fileName,
                        data: fetched.data,
                        mimeType: resolvedMime,
                        folder: nil,
                        workspaceFile: nil
                    )
                }.value
                guard !Task.isCancelled, self.filePreview === overlay else { return }
                overlay.showLoaded(loaded)
            case .remote(let url):
                guard let fetch = self.fetchRemoteFile else {
                    overlay.showError(CatWords.couldntPreviewFile)
                    return
                }
                let fetched = await fetch(url)
                guard !Task.isCancelled, self.filePreview === overlay else { return }
                guard let fetched else {
                    overlay.showError(CatWords.couldntPreviewFile)
                    return
                }
                let loaded = await Task.detached(priority: .userInitiated) {
                    FilePreviewOverlay.Loaded(
                        name: fetched.name,
                        data: fetched.data,
                        mimeType: fetched.mimeType,
                        folder: fetched.url.host,
                        workspaceFile: nil,
                        explicitKind: fetched.kind
                    )
                }.value
                guard !Task.isCancelled, self.filePreview === overlay else { return }
                overlay.showLoaded(loaded)
            }
        }
    }

    func dismissFilePreview(restoreFocus: Bool = true) {
        filePreviewTask?.cancel()
        filePreviewTask = nil
        guard let overlay = filePreview else { return }
        filePreview = nil
        let previousFocus = filePreviewReturnFocus
        filePreviewReturnFocus = nil
        let hadFocus = (window?.firstResponder as? NSView)?.isDescendant(of: overlay) == true
        Motion.remove(overlay, .dialog)
        guard restoreFocus, hadFocus else { return }
        if let previousView = previousFocus as? NSView, previousView.window === window, !previousView.isHiddenOrHasHiddenAncestor {
            window?.makeFirstResponder(previousView)
        } else {
            window?.makeFirstResponder(list)
        }
    }

    var isResizing = false {
        didSet {
            guard isResizing != oldValue else { return }
            if isResizing {
                stackedFrames = Dictionary(uniqueKeysWithValues: zip(views.map(ObjectIdentifier.init), frames))
            } else {
                stackedFrames = [:]
            }
            for view in views {
                (view as? MessageRowView)?.drawsQuickly = isResizing
            }
            if !isResizing {
                stackedSize = .zero
                if !isHidden { arrange() }
            }
        }
    }

    func layoutChrome(force: Bool = false) {
        let box = composer.height
        let bar = min(linkBar.height(for: bounds.width), max(bounds.height - ChannelHeader.height - box, 0))
        let headerFrame = NSRect(x: 0, y: 0, width: bounds.width, height: ChannelHeader.height)
        let scrollFrame = NSRect(x: 0, y: ChannelHeader.height, width: bounds.width, height: max(bounds.height - ChannelHeader.height - box - bar, 0))
        let linkBarFrame = NSRect(x: 0, y: bounds.height - box - bar, width: bounds.width, height: bar)
        let composerFrame = NSRect(x: 0, y: bounds.height - box, width: bounds.width, height: box)
        if header.frame != headerFrame { header.frame = headerFrame }
        if scroll.frame != scrollFrame { scroll.frame = scrollFrame }
        if linkBar.frame != linkBarFrame { linkBar.frame = linkBarFrame }
        if composer.frame != composerFrame { composer.frame = composerFrame }
        if let skeletonView, skeletonView.frame != scrollFrame { skeletonView.frame = scrollFrame }
        if let lightbox, lightbox.frame != bounds { lightbox.frame = bounds }
        if let filePreview, filePreview.frame != bounds { filePreview.frame = bounds }
        if force { composer.needsLayout = true }
    }

    func arrange(force: Bool = false) {
        layoutChrome(force: force)
        guard stackedSize != scroll.contentSize else {
            updateScrollToBottom()
            updateTranscriptRail()
            return
        }
        let shouldFollow = followsLatest && isFollowing && (isNearBottom || sentAnchorMessageID != nil)
        let anchors = inSight.filter { $0.above <= 0 }.reversed() + inSight
        stack()
        if shouldFollow { scrollToBottom() } else { keep(anchors) }
        attach()
        updateScrollToBottom()
        updateTranscriptRail()
    }

    func show(_ selection: ChannelSelection, in book: ChannelBook, isNewSelection: Bool) {
        isShowing = true
        defer { isShowing = false }
        let sameSelection = shows(selection) == shows(self.selection)
        let isNewSelection = isNewSelection || !sameSelection
        let selectionKey = shows(selection)
        let wasCached = isConversationCached(selectionKey)
        if let thread = selection.thread, thread == replyingTo?.threadID {} else { replyingTo = nil }
        if !parts.answers.isEmpty {
            parts.answers = parts.answers.filter { card, _ in book.waiting.questions.contains { $0.shown == card } }
        }
        if !parts.picked.isEmpty {
            parts.picked = parts.picked.filter { card, _ in book.waiting.questions.contains { $0.shown == card } }
        }
        for (topic, thread) in book.started {
            if let draft = drafts.removeValue(forKey: .thread(topic)) { drafts[.thread(thread)] = draft }
            if let queue = parkedQueues.removeValue(forKey: .thread(topic)) { parkedQueues[.thread(thread)] = queue }
        }
        let isNewBox = box(of: selection, in: book) != box(of: self.selection, in: book)
        let restored = isNewBox ? swapDraft(for: selection, in: book) : nil
        self.selection = selection
        self.book = book
        if isNewSelection {
            linkBar.show(nil)
            dismissLightbox()
            dismissFilePreview(restoreFocus: false)
            isFollowing = true
            sentAnchorMessageID = nil
            tailRoom = 0
            if pendingSendSelection != selectionKey { pendingSendSelection = nil }
            clearStreamingReveals()
            awaitingFirstLoad = false
        }
        showParkedQueue()
        updateComposer(keepingDraft: !isNewBox, typedFor: restored)
        layoutChrome()
        newFrom = isNewSelection ? book.newFrom : newFrom.merging(book.newFrom) { _, now in now }
        let rows: [ChannelRow]
        switch role {
        case .place:
            header.extraTrailingActions = []
            header.show(selection.place, in: book, backlogs: backlogs)
            rows = ChannelRows.rows(selection.place, in: book, newFrom: newFrom)
        case .thread:
            guard let thread = selection.thread else { return }
            header.extraTrailingActions = book.canStop(thread: thread) ? [
                ChannelHeader.ExtraAction(CatWords.stop, symbol: "stop.fill") { [weak self] in
                    self?.onAction?(.stopThread(thread))
                },
            ] : []
            header.show(thread: thread, in: book)
            rows = ChannelRows.thread(thread, in: book, newFrom: newFrom)
        }
        let pullsChanged = book.pulls != pulls
        pulls = book.pulls
        let nextItems = paneRows(from: rows, in: book)
        let isReadingHere = book.isReading || selection.thread.map { book.readingThreads.contains($0) } == true
        let isReadingPlaceholder = followsLatest && isReadingHere && (nextItems.isEmpty || (nextItems.count == 1 && nextItems[0] == .channel(.note(CatWords.readingMessages))))
        let showSkeleton = isReadingPlaceholder && !wasCached
        if showSkeleton { awaitingFirstLoad = true }
        updateOpeningSkeleton(shown: showSkeleton)
        if !followsLatest, sameSelection, nextItems == items, !views.isEmpty, first == 0 {
            shown = rows
            if pullsChanged {
                restyle()
                return
            }
            if stackedSize != scroll.contentSize {
                arrange()
            } else if isNewSelection {
                isProgrammaticScroll = true
                scrollOffset = 0
                isProgrammaticScroll = false
                lastScrollOffset = 0
                attach()
                updateScrollToBottom()
                updateTranscriptRail()
            }
            fadeSeenNewLine(in: book)
            return
        }
        if pullsChanged, !isNewSelection, nextItems == items {
            shown = rows
            return restyle()
        }
        guard isNewSelection || nextItems != items else {
            shown = rows
            if stackedSize != scroll.contentSize {
                arrange()
            } else {
                updateScrollToBottom()
                updateTranscriptRail()
            }
            fadeSeenNewLine(in: book)
            return
        }

        let shouldFollow = followsLatest && isFollowing && (isNearBottom || sentAnchorMessageID != nil)
        let wasReadingPlaceholder = items.isEmpty || (items.count == 1 && items[0] == .channel(.note(CatWords.readingMessages)))
        let had = isNewSelection ? nil : Set(items.compactMap(\.messageID))
        let before = isNewSelection ? [] : items
        let anchors = isNewSelection ? [] : inSight
        let start = followsLatest ? (isNewSelection || shouldFollow ? max(nextItems.count - firstPage, 0) : refreshedStart(in: nextItems)) : 0
        var old: [(row: PaneRow, view: ChannelRowView?)] = isNewSelection ? [] : zip(items[first...], views).map { ($0, $1) }
        var cursor = nextItems.indices.contains(start) ? old.firstIndex { $0.row == nextItems[start] } ?? 0 : 0
        let previous = views
        let isLoneChannelRow = rows.count == 1
        let primary = primarySpeaker(in: book)
        var lookCache: [Speaker: ChannelSpeakerLook] = [:]
        views = nextItems[start...].map { row in
            if let match = old[cursor..<min(cursor + Self.reuseReach, old.count)].firstIndex(where: { $0.row == row }), let kept = old[match].view {
                old[match].view = nil
                cursor = match + 1
                return kept
            }
            return view(for: row, in: book, isLoneChannelRow: isLoneChannelRow, primarySpeaker: primary, lookCache: &lookCache)
        }
        let replaced: [ChannelRowView]
        if isNewSelection {
            replaced = previous
        } else {
            let kept = Set(views.map(ObjectIdentifier.init))
            replaced = previous.filter { !kept.contains(ObjectIdentifier($0)) }
        }
        let arriving = isNewSelection ? [] : replaced.compactMap { $0 as? MessageRowView }.map { ($0.message, Motion.flight(of: $0)) }.filter { !$0.1.isEmpty }
        replaced.forEach { $0.removeFromSuperview() }
        attachedRange = 0..<0
        attachedTyping = nil
        first = start
        shown = rows
        items = nextItems
        rebuildUserTurns()
        updateConversationRows(in: book)
        updateIntro(in: book)
        syncStreamingReveals(isNewSelection: isNewSelection, before: before)
        if words.count > Self.wordsKept {
            let showing = Set(nextItems.compactMap(\.messageID))
            words = words.filter { showing.contains($0.key) }
        }
        if let anchorID = sentAnchorMessageID,
           !views.contains(where: { ($0 as? MessageRowView)?.message.id == anchorID }),
           let oldAnchor = replaced.compactMap({ $0 as? MessageRowView }).first(where: { $0.message.id == anchorID }),
           let heir = views.last(where: { ($0 as? MessageRowView).map { $0.message.speaker == oldAnchor.message.speaker && $0.message.text == oldAnchor.message.text } == true }) as? MessageRowView {
            sentAnchorMessageID = heir.message.id
        }
        stack()

        var sentGlideID: String?
        if !isNewSelection, followsLatest, pendingSendSelection == selectionKey, let had {
            if let newUserRow = views.reversed().compactMap({ $0 as? MessageRowView }).first(where: { $0.isYours && !had.contains($0.message.id) }) {
                pendingSendSelection = nil
                if rawContentHeight > visibleHeight {
                    sentAnchorMessageID = newUserRow.message.id
                    sentGlideID = newUserRow.message.id
                    stack()
                }
            }
        }

        if isNewSelection {
            isProgrammaticScroll = true
            scrollOffset = followsLatest ? bottomOffset : 0
            isProgrammaticScroll = false
            lastScrollOffset = scrollOffset
        } else if let sentGlideID {
            glideToSentAnchor(sentGlideID)
        } else if shouldFollow, followsLatest {
            scrollToBottom()
        } else if followsLatest, !anchors.isEmpty {
            keep(anchors)
        }
        attach()
        pageIfNeeded()
        if pullsChanged, !isNewSelection { restyle() }

        let arrivedFirstContent = !isReadingPlaceholder && !nextItems.isEmpty && awaitingFirstLoad
        if !isReadingPlaceholder && !nextItems.isEmpty {
            awaitingFirstLoad = false
            recordVisited(selectionKey)
        }

        if arrivedFirstContent && followsLatest && !wasCached && !Motion.isReduced {
            let seen = scroll.contentView.bounds
            let visible = zip(views, frames).filter { $0.0.superview === document && $0.1.intersects(seen) }.map(\.0)
            Motion.openList(visible)
        } else if !wasReadingPlaceholder, shouldFollow, followsLatest, let had, sentGlideID == nil {
            arrive(after: had)
        }
        for (message, flight) in arriving {
            let heir = views.last { view in (view as? MessageRowView).map { $0.message.speaker == message.speaker && $0.message.text == message.text } == true }
            if let heir { Motion.carry(flight, on: heir) }
        }
        fadeSeenNewLine(in: book)
        keepCurrent()
        showJump()
        updateScrollToBottom()
        updateTranscriptRail()
    }

    func isConversationCached(_ key: Box?) -> Bool {
        guard let key else { return false }
        return visitedConversations.contains(key)
    }

    private func recordVisited(_ key: Box?) {
        guard let key else { return }
        visitedConversations.removeAll { $0 == key }
        visitedConversations.append(key)
        if visitedConversations.count > Self.cachedConversationsLimit {
            visitedConversations.removeFirst(visitedConversations.count - Self.cachedConversationsLimit)
        }
    }

    private func updateOpeningSkeleton(shown: Bool) {
        guard shown else {
            skeletonView?.removeFromSuperview()
            skeletonView = nil
            return
        }
        if let skeletonView {
            skeletonView.frame = scroll.frame
            return
        }
        let view = OpeningSkeletonView(frame: scroll.frame)
        addSubview(view, positioned: .above, relativeTo: scroll)
        skeletonView = view
    }

    private func syncStreamingReveals(isNewSelection: Bool, before: [PaneRow]) {
        let currentNow = now()
        var active: [String: StreamingReveal] = [:]
        for row in shownMessageRows where !row.isYours {
            guard let fullText = row.message.text else { continue }
            let id = row.message.id
            let isGoing = row.message.isStillGoing
            let known = reveals[id]
            guard isGoing || known != nil else { continue }
            let reveal = known ?? StreamingReveal(
                initialText: fullText,
                isHistory: isNewSelection,
                alreadyShown: Self.alreadyShown(of: fullText, in: id, before: before),
                now: currentNow
            )
            reveal.append(fullText: fullText, finished: !isGoing, now: currentNow)
            showRevealed(reveal, in: row)
            if isGoing || !reveal.isCaughtUp { active[id] = reveal }
        }
        reveals = active
        updateRevealTimer()
    }

    private static func alreadyShown(of text: String, in messageID: String, before: [PaneRow]) -> Int {
        for case .channel(.message(let message)) in before where message.id == messageID {
            return zip(message.text ?? "", text).prefix { $0 == $1 }.count
        }
        return 0
    }

    private func showRevealed(_ reveal: StreamingReveal, in row: MessageRowView) {
        let laidOut = words[row.message.id]
        guard !reveal.isCaughtUp || laidOut?.isPartShown == true else { return }
        laidOut?.isPartShown = !reveal.isCaughtUp
        row.updateStreamedText(reveal.shownText, pulls: pulls)
    }

    func tickStreamingReveals() {
        let currentNow = now()
        var changed = false
        for (id, reveal) in reveals {
            guard reveal.tick(now: currentNow) else { continue }
            changed = true
            if let row = shownMessageRows.first(where: { $0.message.id == id }) { showRevealed(reveal, in: row) }
        }
        reveals = reveals.filter { !$0.value.isFinished || !$0.value.isCaughtUp }
        if changed {
            let shouldFollow = followsLatest && isFollowing && (isNearBottom || sentAnchorMessageID != nil)
            let anchors = inSight
            stack()
            if shouldFollow { scrollToBottom() } else if !anchors.isEmpty { keep(anchors) }
            attach()
            updateScrollToBottom()
            updateTranscriptRail()
        }
        updateRevealTimer()
    }

    private func updateRevealTimer() {
        let needsTimer = !Motion.isReduced && reveals.values.contains { !$0.isCaughtUp }
        guard needsTimer else {
            revealTimer?.invalidate()
            revealTimer = nil
            return
        }
        guard revealTimer == nil else { return }
        revealTimer = Timer.scheduledTimer(withTimeInterval: StreamingReveal.fallbackInterval / 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tickStreamingReveals() }
        }
    }

    private func clearStreamingReveals() {
        reveals.removeAll()
        revealTimer?.invalidate()
        revealTimer = nil
    }

    func fadeSeenNewLine(in book: ChannelBook) {
        guard let line = newLine, views.indices.contains(line.index - first),
              let newView = views[line.index - first] as? NewRowView,
              !newView.isFaded
        else { return }
        let isStillUnread: Bool
        switch role {
        case .thread:
            isStillUnread = selection.thread.map { book.newFrom[$0] != nil } ?? false
        case .place:
            isStillUnread = selection.channelID.map { channel in
                book.newFrom.keys.contains { book.home(ofThread: $0) == channel }
            } ?? false
        }
        guard !isStillUnread, frames.indices.contains(line.index - first),
              frames[line.index - first].intersects(scroll.contentView.bounds)
        else { return }
        newView.fadeOut()
    }

    private func arrive(after had: Set<String>) {
        let messages = zip(items[first...], views).filter { $0.0.messageID != nil }
        let new = messages.filter { !had.contains($0.0.messageID ?? "") }.count
        let gone = had.subtracting(items.compactMap(\.messageID)).count
        for (row, view) in messages.suffix(max(new - gone, 0)) where !had.contains(row.messageID ?? "") && view.superview != nil {
            Motion.show(view, .arriving)
        }
    }

    @objc func ask(toOpen link: URL) {
        guard Markup.opens(link) else { return NSSound.beep() }
        showLink(link, canPreview: RemoteFilePreview.previewableKind(for: link) != nil)
    }

    func ask(toShowPicture link: URL) {
        guard Markup.opens(link) else { return NSSound.beep() }
        showLink(link, picture: true)
    }

    private func showLink(_ link: URL?, picture: Bool = false, canPreview: Bool = false) {
        linkBar.show(link, picture: picture, canPreview: canPreview)
        arrange()
    }

    func restyle() {
        composer.restyle()
        header.needsDisplay = true
        jump?.removeFromSuperview()
        jump = nil
        bottomFade?.removeFromSuperview()
        bottomFade = nil
        scrollBottomButton?.removeFromSuperview()
        scrollBottomButton = nil
        transcriptRail?.removeFromSuperview()
        transcriptRail = nil
        railPreview?.removeFromSuperview()
        railPreview = nil
        intro?.removeFromSuperview()
        intro = nil
        introFrame = .zero
        if isHidden {
            views.forEach { $0.removeFromSuperview() }
            views = []
            frames = []
            attachedRange = 0..<0
            attachedTyping = nil
            shown = []
            items = []
            cachedUserTurns = []
            cachedRailTurns = []
            cachedRailTurnsVersion &+= 1
            first = 0
            showJump()
            updateScrollToBottom()
            updateTranscriptRail()
            return
        }
        guard let book else { return }
        let offset = scrollOffset
        views.forEach { $0.removeFromSuperview() }
        attachedRange = 0..<0
        attachedTyping = nil
        let isLoneChannelRow = shown.count == 1
        let primary = primarySpeaker(in: book)
        var lookCache: [Speaker: ChannelSpeakerLook] = [:]
        views = items[first...].map { view(for: $0, in: book, isLoneChannelRow: isLoneChannelRow, primarySpeaker: primary, lookCache: &lookCache) }
        updateConversationRows(in: book)
        updateIntro(in: book)
        for row in shownMessageRows {
            if let reveal = reveals[row.message.id] { showRevealed(reveal, in: row) }
        }
        stack()
        scrollOffset = offset
        attach()
        keepCurrent()
        showJump()
        updateScrollToBottom()
        updateTranscriptRail()
    }

    func refreshTimes() {
        document.subviews.forEach { $0.needsDisplay = true }
    }

    var longMessageRow: MessageRowView? {
        shownMessageRows.first(where: \.isCut)
    }

    var shownMessageRows: [MessageRowView] {
        views.compactMap { $0 as? MessageRowView }
    }

    var shownWorkRows: [WorkStepRow] {
        views.compactMap { $0 as? WorkStepRow }
    }

    var shownStoppedRows: [StoppedNoticeRow] {
        views.compactMap { $0 as? StoppedNoticeRow }
    }

    var shownDecisionCards: [DecisionCardView] {
        views.compactMap { $0 as? DecisionCardView }
    }

    @discardableResult
    func pickNewestDecisionKey(_ digit: Int) -> Bool {
        guard let newest = shownDecisionCards.last(where: \.isWaiting) else { return false }
        return newest.pickNumberKey(digit)
    }
}
