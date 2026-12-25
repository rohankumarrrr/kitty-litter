import AppKit
import ShadesContext
import ShadesCore

final class ShadesChannelView: QuietView, SpeechComposerTarget {
    private static let topBarHeight = Opal.Space.section
    private static let overscan: CGFloat = Opal.Space.section * 3

    var onOpenThread: ((String, ChannelID) -> Void)?
    var onOpenNewThread: ((String, ChannelPlace, Bool) -> Void)?
    var onAction: ((MessagesAction) -> Void)?
    var onTogglePin: ((String) -> Void)?
    var onMarkThreadRead: ((String) -> Void)?
    var onMarkThreadUnread: ((String) -> Void)?
    var onMarkAllRead: (() -> Void)?
    var onOpenInT3: ((String) -> Void)?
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

    let sidebarButton: QuietButton = {
        let button = QuietButton("", style: .quiet, size: .icon, leadingSymbol: "sidebar.leading")
        button.setAccessibilityLabel("Show sidebar")
        button.toolTip = "Show sidebar (⌘B)"
        button.isHidden = true
        return button
    }()

    let shell = PageShell()
    private let columnView = PageDocumentView()
    let headerView = ShadesChannelHeader()
    let composer = ChannelComposer()
    private(set) var routeCards: [ShadesRouteCardView] = []
    private(set) var recentRows: [PageFlatRow] = []
    private(set) var loadOlderButton: QuietButton?

    var isResizing = false {
        didSet {
            guard isResizing != oldValue else { return }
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

    private let notificationsMenu = NotificationsMenu()
    private var book: ChannelBook?
    private var savedDraft: ChannelPane.Draft?
    private var spokenTarget: MessageTarget?
    private var isShowing = false
    private var isLayingOut = false
    private var snapshot: Snapshot?
    private var snapshotAt = Date.distantPast
    private var sectionViews: [NSView] = []
    private var sectionFrames: [NSRect] = []
    private var lastComposerHeight: CGFloat = -1
    private var rowCache: [String: PageFlatRow] = [:]
    private var lastLayoutWidth: CGFloat = -1
    private var lastColumnWidth: CGFloat = -1
    private var lastContentHeight: CGFloat = 0
    private var lastShowsSidebarButton = false

    struct ChipEntry: Equatable {
        var id: String
        var name: String
        var slug: String
        var role: String
        var state: KittenStatus.State
        var jacket: UInt32?
    }

    private struct Snapshot: Equatable {
        var muted: Bool
        var chips: [ChipEntry]
        var routes: [ShadesRouteCardView.Content]
        var recent: [PageFlatRow.Content]
        var isCut: Bool

        var withoutAges: Snapshot {
            var copy = self
            for index in copy.routes.indices { copy.routes[index].age = "" }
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
            persistDraft(text: composer.textView.string, target: target, flush: true)
        } else {
            draftStore.flush()
        }
    }

    @discardableResult
    func reveal(route id: String) -> Bool {
        layoutSubtreeIfNeeded()
        guard let index = sectionViews.firstIndex(where: { ($0 as? ShadesRouteCardView)?.content.id == id }),
              sectionFrames.indices.contains(index)
        else { return false }
        let clip = shell.scroll.contentView
        let furthest = max(shell.document.frame.height - clip.bounds.height, 0)
        clip.scroll(to: NSPoint(x: 0, y: min(max(sectionFrames[index].midY - clip.bounds.height / 2, 0), furthest)))
        shell.scroll.reflectScrolledClipView(clip)
        return true
    }

    func refreshTimes() {
        guard let book, !isHiddenOrHasHiddenAncestor else { return }
        snapshotAt = .distantPast
        show(in: book, isNewSelection: false)
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        if let book { show(in: book, isNewSelection: false) }
    }

    func restyle() {
        composer.restyle()
        snapshot = nil
        rowCache = [:]
        if let book { show(in: book, isNewSelection: false) }
        needsDisplay = true
    }

    func startSpeaking() {
        spokenTarget = composer.target
    }

    func streamDictation(_ text: String) {
        guard spokenTarget != nil else { return }
        composer.streamDictation(text)
    }

    func finishDictation(_ text: String) {
        spokenTarget = nil
        composer.finishDictation(finalText: text)
        layoutDocument()
    }

    func spoke(_ text: String) {
        let target = spokenTarget
        spokenTarget = nil
        let words = composer.takeDictation(adding: text)
        guard let target, let book, target.isReady, target.isStill(in: book),
              !words.isEmpty || !composer.attachments.isEmpty
        else {
            composer.textView.string = words
            if let current = composer.target {
                persistDraft(text: words, target: current, flush: true)
            }
            layoutDocument()
            NSSound.beep()
            return
        }
        let files = composer.takeAttachments()
        composer.showDraft("")
        clearDraft()
        handleSend(words: words, target: target, files: files)
    }

    func stopSpeaking() {
        spokenTarget = nil
        composer.cancelDictation()
        layoutDocument()
    }

    func insertMention(slug: String) {
        let prefix = "@\(slug) "
        let current = composer.textView.string
        let updated: String
        if current.hasPrefix("@") {
            let first = current.prefix { !$0.isWhitespace }
            let rest = current.dropFirst(first.count).drop(while: { $0 == " " })
            updated = rest.isEmpty ? prefix : "\(prefix)\(rest)"
        } else if current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            updated = prefix
        } else {
            updated = "\(prefix)\(current)"
        }
        composer.textView.string = updated
        composer.textView.setSelectedRange(NSRange(location: (updated as NSString).length, length: 0))
        composer.textDidChange(Notification(name: NSText.didChangeNotification, object: composer.textView))
        focusComposer()
        layoutDocument()
    }

    func show(in book: ChannelBook, isNewSelection: Bool) {
        let fresh = self.book == nil
        let currentNow = now()
        if !fresh, self.book == book, snapshot != nil, currentNow.timeIntervalSince(snapshotAt) < KittenPageView.agesKeep {
            if isNewSelection {
                shell.scroll.contentView.scroll(to: .zero)
                shell.scroll.reflectScrolledClipView(shell.scroll.contentView)
            }
            let targetComposerHeight = composer.target != nil ? composer.height : 0
            if abs(bounds.width - lastLayoutWidth) >= 0.5
                || abs(targetComposerHeight - lastComposerHeight) >= 0.5
                || lastColumnWidth < 0
            {
                layoutDocument()
            }
            return
        }
        isShowing = true
        self.book = book

        let target = MessageTarget.standard(for: .channel(.shades), in: book)
        let hadTarget = composer.target != nil
        if fresh || (!hadTarget && !composer.hasDraft && target != nil) {
            restoreDraft(target: target)
        }
        composer.isWorking = false
        composer.isHeld = false
        composer.show(target, label: nil, alsoSendTo: nil, mentionable: book.mentionable, replyToName: CatWords.shades)
        isShowing = false

        let next = makeSnapshot(in: book, currentNow: currentNow)
        snapshotAt = currentNow
        let rebuilt = next.withoutAges != snapshot?.withoutAges
        snapshot = next
        if rebuilt {
            rebuild(from: next, in: book)
        } else {
            showAges(in: next)
        }
        if isNewSelection || fresh {
            shell.scroll.contentView.scroll(to: .zero)
            shell.scroll.reflectScrolledClipView(shell.scroll.contentView)
        }
        let targetComposerHeight = composer.target != nil ? composer.height : 0
        if rebuilt
            || isNewSelection
            || fresh
            || abs(bounds.width - lastLayoutWidth) >= 0.5
            || abs(targetComposerHeight - lastComposerHeight) >= 0.5
        {
            layoutDocument()
        }
    }

    private func handleSend(words: String, target: MessageTarget, files: [Drop]) {
        let named = target == .router && book?.waiting.lockdown == nil ? MessageTarget.mentioned(in: words, among: book?.mentionable ?? []) : nil
        clearDraft()
        switch named.map(MessageTarget.newThread) ?? target {
        case .newThread(let kitten):
            let topic = "sent-\(UUID().uuidString)"
            let typing = window?.firstResponder === composer.textView
            onAction?(.startTopic(words, with: kitten, id: topic, files: files))
            onOpenNewThread?(topic, .channel(.shades), typing)
        default:
            onAction?(.send(words, to: target, shownIn: .shades, files: files))
        }
    }

    private func draftChanged(_ text: String) {
        guard !isShowing, let target = composer.target else { return }
        savedDraft = composer.hasDraft ? ChannelPane.Draft(text: text, attachments: composer.attachments, target: target) : nil
        persistDraft(text: text, target: target, flush: false)
    }

    private func restoreDraft(target: MessageTarget?) {
        if let memory = savedDraft {
            savedDraft = nil
            composer.showDraft(memory.text, attachments: memory.attachments, for: target ?? memory.target)
            return
        }
        let box = ChannelPane.Box.place(.channel(.shades))
        if target != nil, let saved = draftStore?.draft(for: box) {
            composer.showDraft(saved.text, attachments: [])
            return
        }
        composer.showDraft("", attachments: [])
    }

    private func persistDraft(text: String, target: MessageTarget, flush: Bool) {
        guard let draftStore else { return }
        let box = ChannelPane.Box.place(.channel(.shades))
        guard text.contains(where: { !$0.isWhitespace }) else {
            draftStore.set(nil, for: box, flush: flush)
            return
        }
        draftStore.set(SavedDraft(text: text, updatedAt: now()), for: box, flush: flush)
    }

    private func clearDraft() {
        savedDraft = nil
        draftStore?.set(nil, for: .place(.channel(.shades)), flush: true)
    }

    private static func statusStyle(for waiting: WaitingOn?) -> OpalBadge.Style {
        switch waiting {
        case .you: .warning
        case .pullRequest(_, checking: false): .outlined
        default: .neutral
        }
    }

    private func makeSnapshot(in book: ChannelBook, currentNow: Date) -> Snapshot {
        let notifications = book.waiting.notifications[ChannelID.shades.settingsKey] ?? ChannelNotifications()
        let chips = book.waiting.lockdown == nil ? book.statuses.filter { !$0.kitten.planned }.map { status in
            ChipEntry(
                id: status.kitten.id,
                name: status.kitten.name,
                slug: ChannelBook.slug(status.kitten.name),
                role: status.kitten.role,
                state: status.state,
                jacket: ChannelSpeakerLook.color(of: status.kitten)
            )
        } : []
        let routes = book.shadesRoutes.reversed().map { route -> ShadesRouteCardView.Content in
            let kitten = route.kittenID.flatMap { book.kitten($0) }
            let kittenName = kitten?.name ?? route.kittenName
            let jacket = kitten.flatMap(ChannelSpeakerLook.color(of:))
            let liveTitle = route.threadID.map { book.title(ofThread: $0) }.flatMap { $0.isEmpty ? nil : $0 }
            let title = liveTitle ?? route.threadTitle
            let destinationHome: ChannelID? = route.threadID.map { id in
                book.home(ofThread: id) ?? kitten.map(ChannelID.of) ?? .shades
            }
            let canOpen = route.threadID.map { book.knows(thread: $0) } ?? false
            let waiting = route.threadID.flatMap { book.waitingOn[$0] }
            let statusText: String? = switch waiting {
            case .you: CatWords.needsYouLabel
            case .working: CatWords.workingOnIt
            default: nil
            }
            return ShadesRouteCardView.Content(
                id: route.id,
                asked: route.asked,
                age: SidebarAge.short(from: route.at, now: currentNow),
                kind: route.kind,
                action: CatWords.routeAction(route, kittenName: kittenName),
                answer: route.displayAnswer,
                kittenName: kittenName,
                jacket: jacket,
                threadID: route.threadID,
                threadHome: destinationHome,
                threadTitle: title,
                note: CatWords.routeNote(route),
                statusText: statusText,
                statusStyle: Self.statusStyle(for: waiting),
                canOpen: canOpen,
                canRetry: route.canRetry
            )
        }

        let coveredTalks = Set(book.shadesRoutes.compactMap(\.talkThreadID))
        let coveredThreads = Set(book.shadesRoutes.compactMap(\.threadID))
        let allForShades = SidebarThreadEntry.forChannel(.shades, in: book)
            .filter { !coveredTalks.contains($0.id) && !coveredThreads.contains($0.id) }
        var recent: [PageFlatRow.Content] = allForShades.map { entry in
            PageFlatRow.Content(
                id: entry.id,
                title: entry.title,
                preview: KittenPageView.newestPreview(for: entry.id, in: book),
                age: SidebarAge.short(from: entry.updatedAt, now: currentNow),
                statusText: entry.statusText,
                statusStyle: Self.statusStyle(for: book.waitingOn[entry.id]),
                isUnread: entry.isUnread,
                isPinned: entry.isPinned,
                showsDivider: true,
                canOpenInT3: entry.canOpenInT3,
                anyUnread: entry.anyUnread
            )
        }
        if !recent.isEmpty { recent[recent.count - 1].showsDivider = false }
        let isCut = book.channel(.shades)?.isCut ?? false
        return Snapshot(muted: notifications.muted, chips: chips, routes: routes, recent: recent, isCut: isCut)
    }

    private func showAges(in snap: Snapshot) {
        for (card, content) in zip(routeCards, snap.routes) { card.show(age: content.age) }
        for (row, content) in zip(recentRows, snap.recent) { row.update(content: content) }
    }

    private func rebuild(from snap: Snapshot, in book: ChannelBook) {
        headerView.configure(
            muted: snap.muted,
            chips: snap.chips,
            onMention: { [weak self] slug in self?.insertMention(slug: slug) },
            onNotifications: { [weak self] anchor in
                guard let self, let book = self.book else { return }
                let current = book.waiting.notifications[ChannelID.shades.settingsKey] ?? ChannelNotifications()
                self.notificationsMenu.show(current, phone: book.waiting.phone, under: anchor) { [weak self] updated in
                    self?.onAction?(.notifications(.shades, updated))
                }
            }
        )

        sectionViews.forEach { $0.removeFromSuperview() }
        sectionViews = []
        sectionFrames = []
        lastColumnWidth = -1
        routeCards = []
        recentRows = []
        loadOlderButton = nil

        if !snap.routes.isEmpty {
            let header = PageSectionHeader(title: "Routing", count: snap.routes.count)
            sectionViews.append(header)
            for item in snap.routes {
                let card = ShadesRouteCardView(content: item)
                card.onOpen = { [weak self] threadID, home in
                    self?.onOpenThread?(threadID, home)
                }
                card.onRetry = { [weak self] id in
                    self?.onAction?(.tryAgain(id))
                }
                routeCards.append(card)
                sectionViews.append(card)
            }
        }

        var nextRowCache: [String: PageFlatRow] = [:]
        if !snap.recent.isEmpty {
            let header = PageSectionHeader(title: "Recent", count: snap.recent.count)
            sectionViews.append(header)
            for item in snap.recent {
                let row: PageFlatRow
                if let cached = rowCache[item.id] {
                    cached.update(content: item)
                    row = cached
                } else {
                    row = PageFlatRow(content: item)
                }
                row.menuHost = menuHost
                row.onOpen = { [weak self] in self?.onOpenThread?(item.id, .shades) }
                row.onTogglePin = { [weak self] in self?.onTogglePin?(item.id) }
                row.onMarkRead = { [weak self] in self?.onMarkThreadRead?(item.id) }
                row.onMarkUnread = { [weak self] in self?.onMarkThreadUnread?(item.id) }
                row.onMarkAllRead = { [weak self] in self?.onMarkAllRead?() }
                row.onOpenInT3 = { [weak self] in self?.onOpenInT3?(item.id) }
                nextRowCache[item.id] = row
                recentRows.append(row)
                sectionViews.append(row)
            }
            if snap.isCut {
                let button = QuietButton(CatWords.loadOlder, style: .text, size: .small) { [weak self] in
                    self?.onAction?(.older(.shades))
                }
                loadOlderButton = button
                sectionViews.append(button)
            }
        } else if snap.routes.isEmpty {
            let empty = OpalEmptyState(
                symbol: "arrow.triangle.branch",
                title: "Ask Shades anything",
                message: CatWords.shadesEmpty
            )
            sectionViews.append(empty)
        }
        rowCache = nextRowCache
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
            if shell.document.frame != docFrame { shell.document.frame = docFrame }
            var nextColumnFrame = columnView.frame
            nextColumnFrame.size.height = totalHeight
            if columnView.frame != nextColumnFrame { columnView.frame = nextColumnFrame }
            attachVisibleSections()
            return
        }
        layoutDocument()
    }

    private func layoutDocument(forceMeasure: Bool = false) {
        let width = bounds.width
        let column = PageShell.column(in: width)
        let pad = Opal.Space.large
        let composerHeight = composer.target != nil ? composer.height : 0

        if !forceMeasure,
           abs(column.width - lastColumnWidth) < 0.5,
           showsSidebarButton == lastShowsSidebarButton,
           sectionFrames.count == sectionViews.count,
           abs(composerHeight - lastComposerHeight) < 0.5
        {
            lastLayoutWidth = width
            let totalHeight = max(lastContentHeight + PageShell.bottomPadding, shell.bounds.height)
            let docFrame = NSRect(x: 0, y: 0, width: width, height: totalHeight)
            if shell.document.frame != docFrame { shell.document.frame = docFrame }
            let colFrame = NSRect(x: column.minX - pad, y: 0, width: column.width + pad * 2, height: totalHeight)
            if columnView.frame != colFrame { columnView.frame = colFrame }
            return
        }

        var y: CGFloat = showsSidebarButton ? Self.topBarHeight + Opal.Space.large : PageShell.topPadding

        let headerHeight = headerView.naturalHeight(width: column.width)
        let nextHeaderFrame = NSRect(x: pad, y: y, width: column.width, height: headerHeight)
        if headerView.frame != nextHeaderFrame { headerView.frame = nextHeaderFrame }
        y += headerHeight + Opal.Space.large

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
                y += height + Opal.Space.small
            } else if let card = view as? ShadesRouteCardView {
                let height = reuse ? sectionFrames[index].height : card.naturalHeight(width: column.width)
                nextFrames.append(NSRect(x: pad, y: y, width: column.width, height: height))
                y += height + Opal.Space.medium
            } else if let row = view as? PageFlatRow {
                let outset = PageFlatRow.horizontalOutset
                let height = reuse ? sectionFrames[index].height : row.naturalHeight(columnWidth: column.width)
                nextFrames.append(NSRect(x: pad - outset, y: y, width: column.width + outset * 2, height: height))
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
        if shell.document.frame != docFrame { shell.document.frame = docFrame }
        let colFrame = NSRect(x: column.minX - pad, y: 0, width: column.width + pad * 2, height: totalHeight)
        if columnView.frame != colFrame { columnView.frame = colFrame }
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
            layoutDocument()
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

final class ShadesChannelHeader: QuietView {
    private static let tileSide = Opal.Space.block + Opal.Space.small
    private static let catInset = Opal.Space.tight
    private static let chipGap = Opal.Space.small

    private(set) var notificationsButton: QuietButton?
    private(set) var kittenChips: [ShadesKittenChip] = []
    private let routerBadge = OpalBadge("Router", style: .neutral)

    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(routerBadge)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(
        muted: Bool,
        chips: [ShadesChannelView.ChipEntry],
        onMention: @escaping (String) -> Void,
        onNotifications: @escaping (NSView) -> Void
    ) {
        notificationsButton?.removeFromSuperview()
        kittenChips.forEach { $0.removeFromSuperview() }
        kittenChips = []

        let bell = QuietButton("", style: .quiet, size: .icon, leadingSymbol: muted ? "bell.slash" : "bell")
        bell.setAccessibilityLabel("Notifications")
        bell.toolTip = "Notifications"
        bell.onPress = { [weak bell] in
            guard let bell else { return }
            onNotifications(bell)
        }
        notificationsButton = bell
        addSubview(bell)

        for entry in chips {
            let chip = ShadesKittenChip(entry: entry)
            chip.onPress = { onMention(entry.slug) }
            kittenChips.append(chip)
            addSubview(chip)
        }

        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("\(CatWords.shades), \(CatWords.shadesSubtitle)")
        needsLayout = true
        needsDisplay = true
    }

    func naturalHeight(width: CGFloat) -> CGFloat {
        let textLeft = Self.tileSide + Opal.Space.large
        let bellWidth = notificationsButton?.frame.width ?? 0
        let textWidth = max(width - textLeft - bellWidth - Opal.Space.small, Opal.Space.section)
        let subtitleHeight = TypeRole.body.measureHeight(CatWords.shadesSubtitle, width: textWidth)
        let topHeight = max(Self.tileSide, TypeRole.page.line + Opal.Space.tight + subtitleHeight)
        guard !kittenChips.isEmpty else { return topHeight }
        let chipsHeight = layoutChips(in: width, startY: topHeight + Opal.Space.medium, apply: false)
        return topHeight + Opal.Space.medium + chipsHeight
    }

    @discardableResult
    private func layoutChips(in width: CGFloat, startY: CGFloat, apply: Bool) -> CGFloat {
        guard !kittenChips.isEmpty else { return 0 }
        var x: CGFloat = 0
        var y = startY
        let rowHeight = ShadesKittenChip.height
        for chip in kittenChips {
            let chipWidth = min(chip.naturalWidth, width)
            if x > 0 && x + chipWidth > width {
                x = 0
                y += rowHeight + Self.chipGap
            }
            if apply {
                chip.frame = NSRect(x: x, y: y, width: chipWidth, height: rowHeight)
            }
            x += chipWidth + Self.chipGap
        }
        return (y - startY) + rowHeight
    }

    override func layout() {
        super.layout()
        let textLeft = Self.tileSide + Opal.Space.large
        let titleWidth = TypeRole.page.words(CatWords.shades, MessagesInk.strong).size().width.rounded(.up)
        let badgeSize = routerBadge.frame.size
        routerBadge.frame = NSRect(
            x: textLeft + titleWidth + Opal.Space.small,
            y: ((TypeRole.page.line - badgeSize.height) / 2).rounded(),
            width: badgeSize.width,
            height: badgeSize.height
        )
        if let bell = notificationsButton {
            bell.frame.origin = NSPoint(
                x: max(bounds.width - bell.frame.width, 0),
                y: ((Self.tileSide - bell.frame.height) / 2).rounded()
            )
        }
        let bellWidth = notificationsButton?.frame.width ?? 0
        let textWidth = max(bounds.width - textLeft - bellWidth - Opal.Space.small, Opal.Space.section)
        let subtitleHeight = TypeRole.body.measureHeight(CatWords.shadesSubtitle, width: textWidth)
        let topHeight = max(Self.tileSide, TypeRole.page.line + Opal.Space.tight + subtitleHeight)
        layoutChips(in: bounds.width, startY: topHeight + Opal.Space.medium, apply: true)
    }

    override func draw(_ dirtyRect: NSRect) {
        let tileRect = NSRect(x: 0, y: 0, width: Self.tileSide, height: Self.tileSide)
        Opal.tile(in: tileRect, light: .shades)
        CatStamp.draw(CatPose(frame: .sit), jacket: nil, in: tileRect.insetBy(dx: Self.catInset, dy: Self.catInset), on: self)

        let textLeft = Self.tileSide + Opal.Space.large
        let bellWidth = notificationsButton?.frame.width ?? 0
        let badgeRight = routerBadge.frame.maxX
        let titleMaxWidth = max(bounds.width - textLeft - bellWidth - routerBadge.frame.width - Opal.Space.large, 0)
        TypeRole.page.words(CatWords.shades, MessagesInk.strong, cut: .byTruncatingTail)
            .draw(in: NSRect(x: textLeft, y: 0, width: min(max(badgeRight - textLeft, titleMaxWidth), titleMaxWidth), height: TypeRole.page.line))

        let subtitleWidth = max(bounds.width - textLeft - bellWidth - Opal.Space.small, 0)
        let subtitleHeight = TypeRole.body.measureHeight(CatWords.shadesSubtitle, width: subtitleWidth)
        TypeRole.body.words(CatWords.shadesSubtitle, MessagesInk.soft)
            .draw(in: NSRect(x: textLeft, y: TypeRole.page.line + Opal.Space.tight, width: subtitleWidth, height: subtitleHeight))
    }
}

final class ShadesKittenChip: SettingsControl {
    static var height: CGFloat { max(Opal.Space.row + Opal.Space.tight, TypeRole.label.line + Opal.Space.medium) }
    private static let catSide = Opal.Space.large

    let entry: ShadesChannelView.ChipEntry
    var onPress: (() -> Void)?

    init(entry: ShadesChannelView.ChipEntry) {
        self.entry = entry
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Mention \(entry.name)")
        toolTip = "Route straight to \(entry.name) (@\(entry.slug))"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var naturalWidth: CGFloat {
        let textWidth = TypeRole.label.words(entry.name, MessagesInk.text).size().width.rounded(.up)
        return Opal.Space.small + Self.catSide + Opal.Space.snug + textWidth + Opal.Space.medium
    }

    override func press(at point: NSPoint?) { onPress?() }

    override func draw(_ dirtyRect: NSRect) {
        let fill = isHovered ? MessagesInk.controlHover : MessagesInk.raised
        let edge = isHovered ? MessagesInk.fieldEdge : MessagesInk.line
        Opal.surface(bounds, .group, fill: fill, edge: edge)
        let catRect = NSRect(
            x: Opal.Space.small,
            y: ((bounds.height - Self.catSide) / 2).rounded(),
            width: Self.catSide,
            height: Self.catSide
        )
        CatStamp.draw(CatPose(frame: .sit), jacket: entry.jacket, in: catRect, on: self)
        let textX = catRect.maxX + Opal.Space.snug
        TypeRole.label.words(entry.name, isHovered ? MessagesInk.strong : MessagesInk.text, cut: .byTruncatingTail)
            .draw(in: NSRect(
                x: textX,
                y: ((bounds.height - TypeRole.label.line) / 2).rounded(),
                width: max(bounds.width - textX - Opal.Space.medium, 0),
                height: TypeRole.label.line
            ))
        if showsFocus { QuietFocus.rowRing(bounds, .group) }
    }
}

final class ShadesRouteCardView: QuietView {
    struct Content: Equatable {
        var id: String
        var asked: String
        var age: String
        var kind: ShadesRoute.Kind
        var action: String
        var answer: String?
        var kittenName: String?
        var jacket: UInt32?
        var threadID: String?
        var threadHome: ChannelID?
        var threadTitle: String?
        var note: String?
        var statusText: String?
        var statusStyle: OpalBadge.Style
        var canOpen: Bool
        var canRetry: Bool
    }

    private(set) var content: Content
    var onOpen: ((String, ChannelID) -> Void)?
    var onRetry: ((String) -> Void)?

    private(set) var destinationButton: ShadesRouteDestinationButton?
    private(set) var retryButton: QuietButton?

    init(content: Content) {
        self.content = content
        super.init(frame: .zero)
        if content.kind == .failed {
            if content.canRetry {
                let button = QuietButton("Try again", style: .outlined, size: .small) { [weak self] in
                    guard let self else { return }
                    self.onRetry?(self.content.id)
                }
                retryButton = button
                addSubview(button)
            }
        } else if content.kind != .routing, content.kind != .answered {
            let dest = ShadesRouteDestinationButton(content: content)
            dest.onPress = { [weak self] in
                guard let self, self.content.canOpen, let threadID = self.content.threadID else { return }
                self.onOpen?(threadID, self.content.threadHome ?? .shades)
            }
            destinationButton = dest
            addSubview(dest)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(age: String) {
        guard age != content.age else { return }
        content.age = age
        needsDisplay = true
    }

    func naturalHeight(width: CGFloat) -> CGFloat {
        let inner = max(width - Opal.Space.large * 2, Opal.Space.section)
        let askHeight = TypeRole.body.measureHeight(content.asked, width: inner)
        let headerHeight = TypeRole.caption.line + Opal.Space.tight + askHeight
        let bodyHeight: CGFloat
        if let dest = destinationButton {
            bodyHeight = dest.naturalHeight(width: inner)
        } else if content.kind == .routing {
            bodyHeight = max(Opal.Space.row, TypeRole.name.line)
        } else if content.kind == .answered, let answer = content.answer {
            bodyHeight = TypeRole.caption.line + Opal.Space.tight + TypeRole.said.measureHeight(answer, width: inner)
        } else if content.kind == .failed {
            let noteHeight = content.note.map { TypeRole.caption.measureHeight($0, width: inner) } ?? 0
            let buttonHeight = retryButton?.frame.height ?? 0
            bodyHeight = noteHeight + (noteHeight > 0 && buttonHeight > 0 ? Opal.Space.small : 0) + buttonHeight
        } else {
            bodyHeight = 0
        }
        return Opal.Space.medium + headerHeight + Opal.Space.medium + bodyHeight + Opal.Space.medium
    }

    override func layout() {
        super.layout()
        let inner = max(bounds.width - Opal.Space.large * 2, Opal.Space.section)
        let askHeight = TypeRole.body.measureHeight(content.asked, width: inner)
        let bodyY = Opal.Space.medium + TypeRole.caption.line + Opal.Space.tight + askHeight + Opal.Space.medium
        if let dest = destinationButton {
            dest.frame = NSRect(x: Opal.Space.large, y: bodyY, width: inner, height: dest.naturalHeight(width: inner))
        }
        if let retry = retryButton {
            let noteHeight = content.note.map { TypeRole.caption.measureHeight($0, width: inner) } ?? 0
            let y = bodyY + noteHeight + (noteHeight > 0 ? Opal.Space.small : 0)
            retry.frame.origin = NSPoint(x: Opal.Space.large, y: y)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        Opal.surface(bounds, .card, fill: MessagesInk.raised, edge: MessagesInk.line)
        let pad = Opal.Space.large
        let inner = max(bounds.width - pad * 2, 0)
        var y = Opal.Space.medium

        let youWords = TypeRole.caption.words(CatWords.you, MessagesInk.soft)
        let ageWords = TypeRole.time.words(content.age, MessagesInk.dim)
        let ageWidth = ageWords.size().width.rounded(.up)
        youWords.draw(in: NSRect(x: pad, y: y, width: max(inner - ageWidth - Opal.Space.small, 0), height: TypeRole.caption.line))
        ageWords.draw(in: NSRect(x: pad + max(inner - ageWidth, 0), y: y, width: ageWidth, height: TypeRole.time.line))
        y += TypeRole.caption.line + Opal.Space.tight

        let askHeight = TypeRole.body.measureHeight(content.asked, width: inner)
        TypeRole.body.words(content.asked, MessagesInk.text)
            .draw(in: NSRect(x: pad, y: y, width: inner, height: askHeight))
        y += askHeight + Opal.Space.medium

        if content.kind == .routing {
            let catRect = NSRect(x: pad, y: y, width: Opal.Space.row, height: Opal.Space.row)
            CatStamp.draw(CatPose(frame: .bat1), jacket: nil, in: catRect, on: self)
            let labelX = catRect.maxX + Opal.Space.small
            TypeRole.name.words(CatWords.routing, MessagesInk.link)
                .draw(in: NSRect(x: labelX, y: y + ((Opal.Space.row - TypeRole.name.line) / 2).rounded(), width: max(inner - Opal.Space.row - Opal.Space.small, 0), height: TypeRole.name.line))
        } else if content.kind == .answered, let answer = content.answer {
            let catSide = Opal.Space.large
            let catRect = NSRect(x: pad, y: y, width: catSide, height: catSide)
            CatStamp.draw(CatPose(frame: .sit), jacket: nil, in: catRect, on: self)
            TypeRole.label.words(CatWords.shades, MessagesInk.link)
                .draw(in: NSRect(x: catRect.maxX + Opal.Space.snug, y: y, width: max(inner - catSide - Opal.Space.snug, 0), height: TypeRole.label.line))
            y += TypeRole.caption.line + Opal.Space.tight
            let answerHeight = TypeRole.said.measureHeight(answer, width: inner)
            TypeRole.said.words(answer, MessagesInk.strong)
                .draw(in: NSRect(x: pad, y: y, width: inner, height: answerHeight))
        } else if content.kind == .failed, let note = content.note {
            let noteHeight = TypeRole.caption.measureHeight(note, width: inner)
            TypeRole.caption.words(note, MessagesInk.danger)
                .draw(in: NSRect(x: pad, y: y, width: inner, height: noteHeight))
        }
    }
}

final class ShadesRouteDestinationButton: SettingsControl {
    private static let tileSide = Opal.Space.block
    private static let catInset = Opal.Space.tight

    let content: ShadesRouteCardView.Content
    var onPress: (() -> Void)?
    private let statusBadge: OpalBadge?

    init(content: ShadesRouteCardView.Content) {
        self.content = content
        statusBadge = content.statusText.map { OpalBadge($0, style: content.statusStyle) }
        super.init(frame: .zero)
        if let statusBadge { addSubview(statusBadge) }
        setAccessibilityElement(true)
        setAccessibilityRole(content.canOpen ? .button : .group)
        setAccessibilityLabel([content.action, content.threadTitle, content.note].compactMap { $0 }.joined(separator: ", "))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var light: Opal.Light {
        content.jacket.map(Opal.Light.of) ?? .shades
    }

    func naturalHeight(width: CGFloat) -> CGFloat {
        let textLeft = Opal.Space.medium + Self.tileSide + Opal.Space.medium
        let rightAllowance = content.canOpen ? Opal.Space.row + Opal.Space.medium : Opal.Space.medium
        let textWidth = max(width - textLeft - rightAllowance, Opal.Space.section)
        var textHeight = TypeRole.name.line
        if let title = content.threadTitle, !title.isEmpty {
            textHeight += Opal.Space.hair + min(TypeRole.body.measureHeight(title, width: textWidth), TypeRole.body.line * 2)
        }
        if let note = content.note, !note.isEmpty {
            textHeight += Opal.Space.hair + TypeRole.caption.measureHeight(note, width: textWidth)
        }
        return Opal.Space.medium + max(Self.tileSide, textHeight) + Opal.Space.medium
    }

    override func press(at point: NSPoint?) {
        guard content.canOpen else { return }
        onPress?()
    }

    override func layout() {
        super.layout()
        guard let badge = statusBadge else { return }
        let size = badge.frame.size
        let textLeft = Opal.Space.medium + Self.tileSide + Opal.Space.medium
        let actionWidth = TypeRole.name.words(content.action, MessagesInk.strong).size().width.rounded(.up)
        let rightLimit = bounds.width - (content.canOpen ? Opal.Space.row + Opal.Space.medium : Opal.Space.medium)
        let x = min(textLeft + actionWidth + Opal.Space.small, max(rightLimit - size.width, textLeft))
        badge.frame = NSRect(
            x: x,
            y: Opal.Space.medium + ((TypeRole.name.line - size.height) / 2).rounded(),
            width: size.width,
            height: size.height
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        Opal.card(in: bounds, corner: .control, light: light)
        if content.canOpen && isHovered {
            MessagesInk.tintHover.setFill()
            NSBezierPath(bounds, .control).fill()
        }

        let tileRect = NSRect(
            x: Opal.Space.medium,
            y: ((bounds.height - Self.tileSide) / 2).rounded(),
            width: Self.tileSide,
            height: Self.tileSide
        )
        Opal.tile(in: tileRect, light: light)
        CatStamp.draw(CatPose(frame: .sit), jacket: content.jacket, in: tileRect.insetBy(dx: Self.catInset, dy: Self.catInset), on: self)

        let textLeft = tileRect.maxX + Opal.Space.medium
        let chevronSpace = content.canOpen ? Opal.Space.row : 0
        let textWidth = max(bounds.width - textLeft - chevronSpace - Opal.Space.medium, 0)
        let actionWidth = statusBadge.map { max($0.frame.minX - textLeft - Opal.Space.small, 0) } ?? textWidth

        var y = Opal.Space.medium
        TypeRole.name.words(content.action, MessagesInk.strong, cut: .byTruncatingTail)
            .draw(in: NSRect(x: textLeft, y: y, width: actionWidth, height: TypeRole.name.line))
        y += TypeRole.name.line

        if let title = content.threadTitle, !title.isEmpty {
            y += Opal.Space.hair
            let titleHeight = min(TypeRole.body.measureHeight(title, width: textWidth), TypeRole.body.line * 2)
            TypeRole.body.words(title, MessagesInk.text, cut: .byTruncatingTail)
                .draw(in: NSRect(x: textLeft, y: y, width: textWidth, height: titleHeight))
            y += titleHeight
        }

        if let note = content.note, !note.isEmpty {
            y += Opal.Space.hair
            let noteHeight = TypeRole.caption.measureHeight(note, width: textWidth)
            TypeRole.caption.words(note, MessagesInk.soft)
                .draw(in: NSRect(x: textLeft, y: y, width: textWidth, height: noteHeight))
        }

        if content.canOpen {
            let chevronRect = NSRect(
                x: bounds.width - Opal.Space.medium - Opal.Space.large,
                y: ((bounds.height - Opal.Space.large) / 2).rounded(),
                width: Opal.Space.large,
                height: Opal.Space.large
            )
            Icon.small.draw("chevron.right", isHovered ? MessagesInk.strong : MessagesInk.soft, in: chevronRect)
        }
        if showsFocus { QuietFocus.rowRing(bounds, .control) }
    }
}

private extension TypeRole {
    func measureHeight(_ text: String, width: CGFloat) -> CGFloat {
        let bounds = words(text, MessagesInk.text).boundingRect(
            with: NSSize(width: max(width, Opal.Space.block), height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        return max(ceil(bounds.height), line)
    }
}
