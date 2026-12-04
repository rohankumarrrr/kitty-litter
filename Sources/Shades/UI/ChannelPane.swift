import AppKit
import ShadesCore

final class ChannelPane: QuietView {
    enum Role {
        case place
        case thread
    }

    static let page = 60
    static let pageWhileScrolling = page / 4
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
    var backlogs: [String: Backlog] = [:] {
        didSet {
            guard backlogs != oldValue, role == .place, let book else { return }
            header.show(selection.place, in: book, backlogs: backlogs)
        }
    }
    var parts = PartAnswers()

    let now: () -> Date = Date.init
    private let header = ChannelHeader()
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
    var spokenTo: (selection: ChannelSelection, target: MessageTarget, answered: Int)?
    var drafts: [Box: Draft] = [:]
    var held: MessageTarget?
    private(set) var shown: [ChannelRow] = []
    private(set) var items: [PaneRow] = [] {
        didSet { newLine = items.indices.lazy.compactMap { index in if case .channel(.new(let count)) = self.items[index] { (index, count) } else { nil } }.first }
    }
    private(set) var newLine: (index: Int, count: Int)?
    var views: [ChannelRowView] = []
    var frames: [NSRect] = []
    var intro: ConversationIntroRow?
    var introFrame = NSRect.zero
    private(set) var lightbox: ImageLightbox?
    var first = 0
    var words: [String: MessageWords] = [:]
    private(set) var pulls: [String: String] = [:]
    var expanded: Set<String> = []
    var expandedRuns: Set<String> = []
    var dismissedFailures: Set<String> = []
    private var newFrom: [String: String] = [:]
    var jump: QuietButton?
    var stackedSize = NSSize.zero
    var stackedFrames: [ObjectIdentifier: NSRect] = [:]
    var isPaging = false
    private(set) var isShowing = false

    var document: MessageList { list }

    init(role: Role) {
        self.role = role
        super.init(frame: .zero)
        scroll.documentView = document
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
        linkBar.onShowPicture = { [weak self] link in
            self?.showLink(nil)
            self?.onAction?(.showPicture(link))
        }
        linkBar.onCancel = { [weak self] in self?.showLink(nil) }
        header.onIssues = { [weak self] in self?.onSelect?(.activity) }
        header.onClose = { [weak self] in self?.onClose?() }
        header.onNotifications = { [weak self] in self?.onAction?(.notifications($0, $1)) }
        header.onBacklog = { [weak self] in self?.onBacklog?($0) }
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
                self.onAction?(.startTopic(words, with: kitten, id: topic, files: files))
                self.onOpen?(topic, nil, typing, nil)
            case .thread(let id, _, _):
                let alsoSent = self.composer.alsoSends
                self.composer.alsoSends = false
                self.onAction?(.send(words, to: target, shownIn: self.book?.home(ofThread: id) ?? .shades, alsoSent: alsoSent, files: files, alternate: alternate))
                self.updateComposer()
                self.arrange(force: true)
            default:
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
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        arrange()
        showJump()
    }

    override func cancelOperation(_ sender: Any?) {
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
        for view in views.reversed() {
            if let stopped = view as? StoppedNoticeRow {
                dismissFailure(stopped.noticeID)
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

    var isResizing = false {
        didSet {
            guard isResizing != oldValue else { return }
            views.compactMap { $0 as? MessageRowView }.forEach { $0.drawsQuickly = isResizing }
            if !isResizing {
                stackedSize = .zero
                arrange()
            }
        }
    }

    func arrange(force: Bool = false) {
        let box = composer.height
        let bar = min(linkBar.height(for: bounds.width), max(bounds.height - ChannelHeader.height - box, 0))
        header.frame = NSRect(x: 0, y: 0, width: bounds.width, height: ChannelHeader.height)
        scroll.frame = NSRect(x: 0, y: ChannelHeader.height, width: bounds.width, height: max(bounds.height - ChannelHeader.height - box - bar, 0))
        linkBar.frame = NSRect(x: 0, y: bounds.height - box - bar, width: bounds.width, height: bar)
        composer.frame = NSRect(x: 0, y: bounds.height - box, width: bounds.width, height: box)
        lightbox?.frame = bounds
        if force { composer.needsLayout = true }
        guard stackedSize != scroll.contentSize else { return }
        let wasAtBottom = isNearBottom
        let anchors = inSight.filter { $0.above <= 0 }.reversed() + inSight
        stack()
        if wasAtBottom, followsLatest { scrollToBottom() } else { keep(anchors) }
        attach()
    }

    func show(_ selection: ChannelSelection, in book: ChannelBook, isNewSelection: Bool) {
        isShowing = true
        defer { isShowing = false }
        let isNewSelection = isNewSelection || shows(selection) != shows(self.selection)
        if let thread = selection.thread, thread == replyingTo?.threadID {} else { replyingTo = nil }
        parts.answers = parts.answers.filter { id, _ in book.waiting.questions.contains { $0.id == id } }
        parts.picked = parts.picked.filter { id, _ in book.waiting.questions.contains { $0.id == id } }
        for (topic, thread) in book.started {
            if let draft = drafts.removeValue(forKey: .thread(topic)) { drafts[.thread(thread)] = draft }
        }
        let isNewBox = box(of: selection, in: book) != box(of: self.selection, in: book)
        let restored = isNewBox ? swapDraft(for: selection, in: book) : nil
        self.selection = selection
        self.book = book
        if isNewSelection {
            linkBar.show(nil)
            dismissLightbox()
        }
        updateComposer(keepingDraft: !isNewBox, typedFor: restored)
        arrange()
        newFrom = isNewSelection ? book.newFrom : newFrom.merging(book.newFrom) { _, now in now }
        let rows: [ChannelRow]
        switch role {
        case .place:
            header.show(selection.place, in: book, backlogs: backlogs)
            rows = ChannelRows.rows(selection.place, in: book, newFrom: newFrom)
        case .thread:
            guard let thread = selection.thread else { return }
            header.show(thread: thread, in: book)
            rows = ChannelRows.thread(thread, in: book, newFrom: newFrom)
        }
        let pullsChanged = book.pulls != pulls
        pulls = book.pulls
        let nextItems = paneRows(from: rows, in: book)
        if pullsChanged, !isNewSelection, nextItems == items {
            shown = rows
            return restyle()
        }
        guard isNewSelection || nextItems != items else {
            shown = rows
            fadeSeenNewLine(in: book)
            return
        }

        let wasAtBottom = isNearBottom
        let had = isNewSelection ? nil : Set(items.compactMap(\.messageID))
        let anchors = isNewSelection ? [] : inSight
        let start = followsLatest ? (isNewSelection || wasAtBottom ? max(nextItems.count - firstPage, 0) : refreshedStart(in: nextItems)) : 0
        var old: [(row: PaneRow, view: ChannelRowView?)] = isNewSelection ? [] : zip(items[first...], views).map { ($0, $1) }
        var cursor = nextItems.indices.contains(start) ? old.firstIndex { $0.row == nextItems[start] } ?? 0 : 0
        let previous = views
        views = nextItems[start...].map { row in
            if let match = old[cursor..<min(cursor + Self.reuseReach, old.count)].firstIndex(where: { $0.row == row }), let kept = old[match].view {
                old[match].view = nil
                cursor = match + 1
                return kept
            }
            return view(for: row, in: book, among: nextItems)
        }
        let kept = Set(views.map(ObjectIdentifier.init))
        let replaced = previous.filter { !kept.contains(ObjectIdentifier($0)) }
        let arriving = replaced.compactMap { $0 as? MessageRowView }.map { ($0.message, Motion.flight(of: $0)) }.filter { !$0.1.isEmpty }
        replaced.forEach { $0.removeFromSuperview() }
        first = start
        shown = rows
        items = nextItems
        updateConversationRows(in: book)
        updateIntro(in: book)
        if words.count > Self.wordsKept {
            let showing = Set(nextItems.compactMap(\.messageID))
            words = words.filter { showing.contains($0.key) }
        }
        stack()

        if isNewSelection {
            scrollOffset = followsLatest ? bottomOffset : 0
        } else if wasAtBottom, followsLatest {
            scrollToBottom()
        } else if followsLatest, !anchors.isEmpty {
            keep(anchors)
        }
        attach()
        pageIfNeeded()
        if pullsChanged, !isNewSelection { restyle() }
        if wasAtBottom, followsLatest, let had { arrive(after: had) }
        for (message, flight) in arriving {
            let heir = views.last { view in (view as? MessageRowView).map { $0.message.speaker == message.speaker && $0.message.text == message.text } == true }
            if let heir { Motion.carry(flight, on: heir) }
        }
        fadeSeenNewLine(in: book)
        keepCurrent()
        showJump()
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
        showLink(link)
    }

    func ask(toShowPicture link: URL) {
        guard Markup.opens(link) else { return NSSound.beep() }
        showLink(link, picture: true)
    }

    private func showLink(_ link: URL?, picture: Bool = false) {
        linkBar.show(link, picture: picture)
        arrange()
    }

    func restyle() {
        composer.restyle()
        header.needsDisplay = true
        jump?.removeFromSuperview()
        jump = nil
        intro?.removeFromSuperview()
        intro = nil
        introFrame = .zero
        if isHidden {
            views.forEach { $0.removeFromSuperview() }
            views = []
            frames = []
            shown = []
            items = []
            first = 0
            showJump()
            return
        }
        guard let book else { return }
        let offset = scrollOffset
        views.forEach { $0.removeFromSuperview() }
        views = items[first...].map { view(for: $0, in: book, among: items) }
        updateConversationRows(in: book)
        updateIntro(in: book)
        stack()
        scrollOffset = offset
        attach()
        keepCurrent()
        showJump()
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
}
