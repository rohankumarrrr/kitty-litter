import AppKit
import ShadesCore

final class KittensPanel: QuietView {
    static let topClearance = Opal.Space.block
    static let defaultVisibleThreads = 5
    private static let defaultExpandedCount = 3
    static var rowHeight: CGFloat { max(Opal.Space.block + Opal.Space.tight, TypeRole.body.line + Opal.Space.large) }
    static var featuredRowHeight: CGFloat { max(Opal.Space.section + Opal.Space.tight, TypeRole.name.line + TypeRole.caption.line + Opal.Space.large) }
    private static var actionRowHeight: CGFloat { max(Opal.Space.row + Opal.Space.tight, TypeRole.body.line + Opal.Space.small) }
    private static let hangingIndent = Opal.Space.roomy

    var onSelectKitten: ((ChannelID) -> Void)?
    var onNewThread: ((ChannelID) -> Void)?
    var onOpenThread: ((String, ChannelID) -> Void)?
    var onTogglePin: ((String) -> Void)?
    var onMarkRead: ((ChannelID) -> Void)?
    var onMarkThreadRead: ((String) -> Void)?
    var onMarkThreadUnread: ((String) -> Void)?
    var onMarkAllRead: (() -> Void)?
    var onOpenInT3: ((String) -> Void)?
    var onExpandedChanged: ((Set<String>) -> Void)?
    var now: () -> Date = Date.init
    weak var menuHost: NSView?

    let titleBar = SectionPanelTitleBar(title: CatWords.kittensTitle)
    let searchField = OpalSearchField(placeholder: "Search kittens", corner: .group, surfaceFill: MessagesInk.paper)
    private(set) var kittenButtons: [ChannelID: KittenRowButton] = [:]
    private(set) var caretButtons: [ChannelID: KittenCaretButton] = [:]
    private(set) var threadRows: [SidebarThreadRow] = []

    private let scroll = QuietScrollView()
    private let list = PageDocumentView()
    private var currentBook: ChannelBook?
    private var selectedPlace: ChannelPlace = .activity
    private var selectedThread: String?
    private var expandedKeys: Set<String> = []
    private var hasInitializedExpansion = false
    private var visibleLimits: [ChannelID: Int] = [:]
    private var query = ""
    private var foldedInSearch: Set<ChannelID> = []
    private var snapshot: Snapshot?
    private var lastLayoutWidth: CGFloat = -1
    private var listNeedsLayout = true
    var isResizing = false {
        didSet {
            guard isResizing != oldValue else { return }
            if !isResizing {
                listNeedsLayout = true
                if !isHidden { layoutList() }
            }
        }
    }

    private struct KittenEntry: Equatable {
        var id: ChannelID
        var key: String
        var title: String
        var status: KittenStatus?
        var jacket: UInt32?
        var needsYou: Int
        var unread: Int
        var anyUnread: Bool
        var isExpanded: Bool
        var threads: [SidebarThreadEntry]
        var hasMore: Bool
    }

    private struct Snapshot: Equatable {
        var items: [KittenEntry]
        var query: String
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        searchField.onChange = { [weak self] text in
            guard let self else { return }
            self.search(text)
        }
        searchField.onEscape = { [weak self] in
            guard let self else { return }
            self.searchField.text = ""
            self.search("")
            self.window?.makeFirstResponder(nil)
        }
        scroll.documentView = list
        addSubview(titleBar)
        addSubview(searchField)
        addSubview(scroll)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }

    func restoreExpanded(_ keys: Set<String>?) {
        guard let keys else { return }
        expandedKeys = keys
        hasInitializedExpansion = true
        rebuild(force: true)
    }

    private var searchWords: [String] {
        MessageSearch.words(in: query).map { $0.lowercased() }
    }

    private func search(_ text: String) {
        if text != query { foldedInSearch = [] }
        query = text
        rebuild(force: false)
    }

    func isExpanded(_ id: ChannelID) -> Bool {
        searchWords.isEmpty ? expandedKeys.contains(id.settingsKey) : !foldedInSearch.contains(id)
    }

    func toggleExpanded(_ id: ChannelID) {
        let hadKeyboard = caretButtons[id].map { window?.firstResponder === $0 } ?? false
        if searchWords.isEmpty {
            expandedKeys.formSymmetricDifference([id.settingsKey])
            onExpandedChanged?(expandedKeys)
        } else {
            foldedInSearch.formSymmetricDifference([id])
        }
        rebuild(force: true)
        if hadKeyboard { window?.makeFirstResponder(caretButtons[id]) }
    }

    func kittenButton(for id: ChannelID) -> KittenRowButton? {
        kittenButtons[id]
    }

    func caretButton(for id: ChannelID) -> KittenCaretButton? {
        caretButtons[id]
    }

    func threadRow(for id: String) -> SidebarThreadRow? {
        threadRows.first { $0.entry.id == id }
    }

    func select(_ selection: ChannelSelection) {
        selectedPlace = selection.place
        selectedThread = selection.thread
        updateSelection()
    }

    func show(_ book: ChannelBook, selection: ChannelSelection) {
        let sameBook = currentBook == book
        currentBook = book
        selectedPlace = selection.place
        selectedThread = selection.thread
        if !hasInitializedExpansion {
            let ordered = orderedIDs(in: book)
            expandedKeys = Set(ordered.prefix(Self.defaultExpandedCount).map(\.settingsKey))
            hasInitializedExpansion = true
        }
        if sameBook, snapshot != nil {
            updateSelection()
            return
        }
        rebuild(force: false)
    }

    func restyle() {
        rebuild(force: true)
    }

    private func orderedIDs(in book: ChannelBook) -> [ChannelID] {
        [.shades] + book.statuses.filter { !$0.kitten.planned }.map { .of($0.kitten) }
    }

    private func entries(in book: ChannelBook) -> [KittenEntry] {
        let terms = searchWords
        let ordered = orderedIDs(in: book)
        let neededHomes: Set<ChannelID>? = terms.isEmpty
            ? Set(ordered.filter { expandedKeys.contains($0.settingsKey) })
            : nil
        let byHome = SidebarThreadEntry.byHome(in: book, onlyHomes: neededHomes)
        let anyUnread = !book.unreadThreads.isEmpty
        var unreadByHome: [ChannelID: Int] = [:]
        if anyUnread {
            for id in book.unreadThreads {
                if let thread = book.threads[id], thread.isPosted {
                    unreadByHome[thread.home, default: 0] += 1
                }
            }
        }
        var statusByKitten: [String: KittenStatus] = [:]
        statusByKitten.reserveCapacity(book.statuses.count)
        for status in book.statuses { statusByKitten[status.kitten.id] = status }

        return ordered.compactMap { id in
            let title = book.name(of: id)
            let status: KittenStatus? = switch id {
            case .shades: nil
            case .kitten(let kittenID): statusByKitten[kittenID]
            }
            let jacket: UInt32? = status.flatMap { ChannelSpeakerLook.color(of: $0.kitten) }
            let needsYou = id == .shades ? 0 : book.badge(of: id)
            let unread = unreadByHome[id] ?? 0
            let expanded = isExpanded(id)
            let raw = expanded || !terms.isEmpty ? (byHome[id] ?? []) : []
            let matchingThreads: [SidebarThreadEntry]
            if terms.isEmpty {
                matchingThreads = raw
            } else {
                let nameMatches = terms.allSatisfy { title.lowercased().contains($0) }
                matchingThreads = nameMatches ? raw : raw.filter { entry in
                    let lower = entry.title.lowercased()
                    return terms.allSatisfy { lower.contains($0) }
                }
                if !nameMatches && matchingThreads.isEmpty { return nil }
            }
            let limit = visibleLimits[id] ?? Self.defaultVisibleThreads
            let shown = Array(matchingThreads.prefix(limit))
            return KittenEntry(
                id: id,
                key: id.settingsKey,
                title: title,
                status: status,
                jacket: jacket,
                needsYou: needsYou,
                unread: unread,
                anyUnread: anyUnread,
                isExpanded: expanded,
                threads: expanded ? shown : [],
                hasMore: expanded && matchingThreads.count > limit
            )
        }
    }

    private func rebuild(force: Bool) {
        guard let book = currentBook else { return }
        let items = entries(in: book)
        let next = Snapshot(items: items, query: query)
        if !force, next == snapshot {
            updateSelection()
            return
        }
        snapshot = next

        list.subviews.forEach { $0.removeFromSuperview() }
        kittenButtons = [:]
        caretButtons = [:]
        threadRows = []

        for item in items {
            let button = KittenRowButton(
                id: item.id,
                title: item.title,
                status: item.status,
                jacket: item.jacket,
                needsYou: item.needsYou,
                unread: item.unread,
                anyUnread: item.anyUnread
            )
            button.menuHost = menuHost
            button.onPress = { [weak self] in self?.onSelectKitten?(item.id) }
            button.onNewThread = { [weak self] in self?.onNewThread?(item.id) }
            button.onMarkRead = { [weak self] in self?.onMarkRead?(item.id) }
            button.onMarkAllRead = { [weak self] in self?.onMarkAllRead?() }
            list.addSubview(button)
            kittenButtons[item.id] = button

            let caret = KittenCaretButton(title: item.title, isExpanded: item.isExpanded)
            caret.onPress = { [weak self] in self?.toggleExpanded(item.id) }
            list.addSubview(caret)
            caretButtons[item.id] = caret

            if item.isExpanded {
                let hanging = HangingThreadGroup(kittenID: item.id)
                let newRow = QuietTextActionRow(title: CatWords.newThread) { [weak self] in self?.onNewThread?(item.id) }
                hanging.addRow(newRow)
                if item.threads.isEmpty {
                    hanging.addRow(HangingEmptyNote("No threads yet."))
                } else {
                    for thread in item.threads {
                        let row = SidebarThreadRow(entry: thread, showsAvatar: false, now: now)
                        row.menuHost = menuHost
                        row.onOpen = { [weak self] in self?.onOpenThread?(thread.id, item.id) }
                        row.onTogglePin = { [weak self] in self?.onTogglePin?(thread.id) }
                        row.onMarkRead = { [weak self] in self?.onMarkThreadRead?(thread.id) }
                        row.onMarkUnread = { [weak self] in self?.onMarkThreadUnread?(thread.id) }
                        row.onMarkAllRead = { [weak self] in self?.onMarkAllRead?() }
                        row.onOpenInT3 = { [weak self] in self?.onOpenInT3?(thread.id) }
                        hanging.addRow(row)
                        threadRows.append(row)
                    }
                    if item.hasMore {
                        let more = QuietTextActionRow(title: "Show more") { [weak self] in
                            guard let self else { return }
                            self.visibleLimits[item.id, default: Self.defaultVisibleThreads] += Self.defaultVisibleThreads
                            self.rebuild(force: true)
                        }
                        hanging.addRow(more)
                    }
                }
                list.addSubview(hanging)
            }
            if item.id == .shades, items.count > 1 {
                list.addSubview(KittensSectionDivider())
            }
        }
        updateSelection()
        listNeedsLayout = true
        layoutList()
    }

    private func updateSelection() {
        for (id, button) in kittenButtons {
            button.isSelected = selectedThread == nil && selectedPlace == .channel(id)
        }
        for row in threadRows {
            row.isSelected = row.entry.id == selectedThread
        }
    }

    private func layoutList() {
        let width = bounds.width
        lastLayoutWidth = width
        listNeedsLayout = false
        let rowWidth = max(width - Opal.Space.small * 2, 0)
        let caretSide = Self.rowHeight
        let buttonWidth = max(rowWidth - caretSide - Opal.Space.tight, 0)
        let clip = scroll.contentView.bounds
        let limitToVisible = isResizing && clip.height > 0
        var y: CGFloat = 0

        let items = snapshot?.items ?? []
        var hangingByID: [ChannelID: HangingThreadGroup] = [:]
        var shadesDivider: KittensSectionDivider?
        for subview in list.subviews {
            if let group = subview as? HangingThreadGroup {
                hangingByID[group.kittenID] = group
            } else if let divider = subview as? KittensSectionDivider {
                shadesDivider = divider
            }
        }

        for item in items {
            let itemHeight = item.id == .shades ? Self.featuredRowHeight : Self.rowHeight
            let rowVisible = !limitToVisible || (y + itemHeight >= clip.minY && y <= clip.maxY)
            if rowVisible {
                if let button = kittenButtons[item.id] {
                    let next = NSRect(x: Opal.Space.small, y: y, width: buttonWidth, height: itemHeight)
                    if button.frame != next { button.frame = next }
                }
                if let caret = caretButtons[item.id] {
                    let next = NSRect(
                        x: Opal.Space.small + buttonWidth + Opal.Space.tight,
                        y: y + ((itemHeight - caretSide) / 2).rounded(),
                        width: caretSide,
                        height: caretSide
                    )
                    if caret.frame != next { caret.frame = next }
                }
            }
            y += itemHeight + Opal.Space.hair
            if let hanging = hangingByID[item.id] {
                let hangingX = Opal.Space.small + Self.hangingIndent
                let hangingWidth = max(width - hangingX - Opal.Space.small, 0)
                let height = hanging.naturalHeight
                if !limitToVisible || (y + height >= clip.minY && y <= clip.maxY) {
                    _ = hanging.layoutRows(width: hangingWidth)
                    let next = NSRect(x: hangingX, y: y, width: hangingWidth, height: height)
                    if hanging.frame != next { hanging.frame = next }
                }
                y += height + Opal.Space.tight
            }
            if item.id == .shades, let divider = shadesDivider {
                y += Opal.Space.tight
                let next = NSRect(x: Opal.Space.medium, y: y, width: max(width - Opal.Space.medium * 2, 0), height: Opal.line)
                if divider.frame != next { divider.frame = next }
                y += Opal.line + Opal.Space.small
            }
        }
        let nextListFrame = NSRect(x: 0, y: 0, width: width, height: max(y + Opal.Space.medium, scroll.bounds.height))
        if list.frame != nextListFrame { list.frame = nextListFrame }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if point.y < Self.topClearance {
            window?.performDrag(with: event)
        }
    }

    override func layout() {
        super.layout()
        let nextTitle = NSRect(x: 0, y: Self.topClearance, width: bounds.width, height: SectionPanelTitleBar.height)
        if titleBar.frame != nextTitle { titleBar.frame = nextTitle }
        let nextSearch = NSRect(
            x: Opal.Space.small,
            y: titleBar.frame.maxY,
            width: max(bounds.width - Opal.Space.small * 2, 0),
            height: OpalSearchField.height
        )
        if searchField.frame != nextSearch { searchField.frame = nextSearch }
        let scrollTop = searchField.frame.maxY + Opal.Space.small
        let nextScroll = NSRect(x: 0, y: scrollTop, width: bounds.width, height: max(bounds.height - scrollTop, 0))
        if scroll.frame != nextScroll { scroll.frame = nextScroll }
        if listNeedsLayout || bounds.width != lastLayoutWidth {
            layoutList()
        } else if list.frame.height < scroll.bounds.height {
            list.frame.size.height = scroll.bounds.height
        }
    }
}

final class KittenRowButton: SettingsControl {
    private static let catSide = Opal.Space.row

    let id: ChannelID
    let title: String
    let status: KittenStatus?
    let jacket: UInt32?
    let needsYou: Int
    let unread: Int
    let anyUnread: Bool
    var isSelected = false {
        didSet {
            guard isSelected != oldValue else { return }
            setAccessibilityValue(isSelected ? 1 : 0)
            needsDisplay = true
        }
    }
    var onPress: (() -> Void)?
    var onNewThread: (() -> Void)?
    var onMarkRead: (() -> Void)?
    var onMarkAllRead: (() -> Void)?
    weak var menuHost: NSView?

    private let catView: SidebarCat?

    init(id: ChannelID, title: String, status: KittenStatus?, jacket: UInt32?, needsYou: Int, unread: Int, anyUnread: Bool) {
        self.id = id
        self.title = title
        self.status = status
        self.jacket = jacket
        self.needsYou = needsYou
        self.unread = unread
        self.anyUnread = anyUnread
        self.catView = status.map { SidebarCat(status: $0, jacket: jacket) }
        super.init(frame: .zero)
        if let catView { addSubview(catView) }
        setAccessibilityElement(true)
        setAccessibilityRole(.radioButton)
        setAccessibilityValue(0)
        setAccessibilityLabel(accessibilityWords)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var isLive: Bool { catView?.moves ?? false }
    private var showsNeedsYouDot: Bool { needsYou > 0 || status?.state == .needsYou }

    private var accessibilityWords: String {
        var parts = [title]
        if let status { parts.append(CatWords.kittenState(status.state)) }
        if needsYou > 0 { parts.append("\(needsYou) waiting") }
        if unread > 0 { parts.append(CatWords.unread(unread)) }
        return parts.joined(separator: ", ")
    }

    override func press(at point: NSPoint?) { onPress?() }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        var actions: [NSAccessibilityCustomAction] = [
            NSAccessibilityCustomAction(name: CatWords.newThread) { [weak self] in
                self?.onNewThread?()
                return true
            },
        ]
        if unread > 0 {
            actions.append(NSAccessibilityCustomAction(name: CatWords.markRead) { [weak self] in
                self?.onMarkRead?()
                return true
            })
        }
        if anyUnread {
            actions.append(NSAccessibilityCustomAction(name: CatWords.markAllRead) { [weak self] in
                self?.onMarkAllRead?()
                return true
            })
        }
        return actions
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let host = menuHost ?? window?.contentView else { return }
        let point = host.convert(event.locationInWindow, from: nil)
        openContextMenu(at: point, in: host)
    }

    @discardableResult
    func openContextMenu(at point: NSPoint, in host: NSView) -> OpalMenuView {
        var entries: [OpalMenu.Entry] = [
            .action(.init(
                title: CatWords.newThread,
                symbol: "square.and.pencil",
                run: { [weak self] in self?.onNewThread?() }
            )),
        ]
        if unread > 0 {
            entries.append(.action(.init(
                title: CatWords.markRead,
                symbol: "checkmark.circle",
                run: { [weak self] in self?.onMarkRead?() }
            )))
        }
        if anyUnread {
            entries.append(.action(.init(
                title: CatWords.markAllRead,
                symbol: "checkmark.circle.badge.xmark",
                run: { [weak self] in self?.onMarkAllRead?() }
            )))
        }
        let menu = OpalMenuView(entries, density: .context)
        menu.present(at: point, in: host)
        return menu
    }

    override func layout() {
        super.layout()
        catView?.frame = NSRect(
            x: Opal.Space.cozy,
            y: ((bounds.height - Self.catSide) / 2).rounded(),
            width: Self.catSide,
            height: Self.catSide
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        if id == .shades {
            drawFeaturedShades()
            return
        }
        if isSelected {
            MessagesInk.press.setFill()
            NSBezierPath(bounds, .group).fill()
        } else if isHovered {
            MessagesInk.tintHover.setFill()
            NSBezierPath(bounds, .group).fill()
        }

        let catRect = NSRect(
            x: Opal.Space.cozy,
            y: ((bounds.height - Self.catSide) / 2).rounded(),
            width: Self.catSide,
            height: Self.catSide
        )
        if catView == nil {
            CatStamp.draw(CatPose(frame: .sit), jacket: jacket, in: catRect, on: self)
        }

        var right = bounds.width - Opal.Space.cozy
        if showsNeedsYouDot {
            let dot = NSRect(
                x: right - OpalDot.side,
                y: ((bounds.height - OpalDot.side) / 2).rounded(),
                width: OpalDot.side,
                height: OpalDot.side
            )
            OpalDot.Tone.warning.color.setFill()
            NSBezierPath(ovalIn: dot).fill()
            right = dot.minX - Opal.Space.small
        } else if unread > 0 {
            let dot = NSRect(
                x: right - OpalDot.side,
                y: ((bounds.height - OpalDot.side) / 2).rounded(),
                width: OpalDot.side,
                height: OpalDot.side
            )
            OpalDot.Tone.unread.color.setFill()
            NSBezierPath(ovalIn: dot).fill()
            right = dot.minX - Opal.Space.small
        }

        let left = catRect.maxX + Opal.Space.cozy
        let lit = unread > 0 || showsNeedsYouDot
        let role: TypeRole = lit ? .unread : isSelected ? .name : .body
        let ink = lit || isSelected ? MessagesInk.strong : MessagesInk.text
        let words = role.words(title, ink, cut: .byTruncatingTail)
        words.draw(in: NSRect(
            x: left,
            y: ((bounds.height - role.line) / 2).rounded(),
            width: max(right - left, 0),
            height: role.line
        ))

        if showsFocus { QuietFocus.rowRing(bounds, .group) }
    }

    private func drawFeaturedShades() {
        if isSelected {
            Opal.card(in: bounds, corner: .group, light: .shades)
        } else {
            let fill = isHovered ? MessagesInk.control : MessagesInk.raised
            Opal.surface(bounds, .group, fill: fill, edge: MessagesInk.line)
        }

        let tileSide = Opal.Space.block
        let tileRect = NSRect(
            x: Opal.Space.small,
            y: ((bounds.height - tileSide) / 2).rounded(),
            width: tileSide,
            height: tileSide
        )
        Opal.tile(in: tileRect, light: .shades)
        CatStamp.draw(CatPose(frame: .sit), jacket: nil, in: tileRect.insetBy(dx: Opal.Space.tight, dy: Opal.Space.tight), on: self)

        var right = bounds.width - Opal.Space.cozy
        if unread > 0 {
            let dot = NSRect(
                x: right - OpalDot.side,
                y: ((bounds.height - OpalDot.side) / 2).rounded(),
                width: OpalDot.side,
                height: OpalDot.side
            )
            OpalDot.Tone.unread.color.setFill()
            NSBezierPath(ovalIn: dot).fill()
            right = dot.minX - Opal.Space.small
        }

        let left = tileRect.maxX + Opal.Space.cozy
        let textWidth = max(right - left, 0)
        let titleRole: TypeRole = unread > 0 ? .unread : .name
        let totalHeight = titleRole.line + TypeRole.caption.line
        let topY = ((bounds.height - totalHeight) / 2).rounded()
        titleRole.words(title, MessagesInk.strong, cut: .byTruncatingTail)
            .draw(in: NSRect(x: left, y: topY, width: textWidth, height: titleRole.line))
        TypeRole.caption.words(CatWords.shadesSidebarSubtitle, MessagesInk.soft, cut: .byTruncatingTail)
            .draw(in: NSRect(x: left, y: topY + titleRole.line, width: textWidth, height: TypeRole.caption.line))

        if showsFocus { QuietFocus.rowRing(bounds, .group) }
    }
}

private final class KittensSectionDivider: QuietView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        MessagesInk.line.setFill()
        bounds.fill()
    }
}

final class KittenCaretButton: SettingsControl {
    let title: String
    var isExpanded: Bool {
        didSet {
            guard isExpanded != oldValue else { return }
            setAccessibilityValue(isExpanded ? 1 : 0)
            needsDisplay = true
        }
    }
    var onPress: (() -> Void)?

    init(title: String, isExpanded: Bool) {
        self.title = title
        self.isExpanded = isExpanded
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(isExpanded ? "Hide threads for \(title)" : "Show threads for \(title)")
        setAccessibilityValue(isExpanded ? 1 : 0)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func press(at point: NSPoint?) { onPress?() }

    override func draw(_ dirtyRect: NSRect) {
        if isHovered {
            MessagesInk.tintHover.setFill()
            NSBezierPath(bounds, .group).fill()
        }
        Icon.standard.draw(isExpanded ? "chevron.down" : "chevron.right", MessagesInk.soft, in: bounds)
        if showsFocus { QuietFocus.rowRing(bounds, .group) }
    }
}

private final class HangingThreadGroup: QuietView {
    private static let lineGap = Opal.Space.snug

    let kittenID: ChannelID
    private var rows: [NSView] = []

    init(kittenID: ChannelID) {
        self.kittenID = kittenID
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func addRow(_ row: NSView) {
        rows.append(row)
        addSubview(row)
    }

    var naturalHeight: CGFloat {
        rows.reduce(0) { sum, row in
            let height: CGFloat = switch row {
            case is SidebarThreadRow: SidebarThreadRow.height
            case is QuietTextActionRow: Opal.Space.row + Opal.Space.tight
            default: Opal.Space.row
            }
            return sum + height + Opal.line
        }
    }

    func layoutRows(width: CGFloat) -> CGFloat {
        let x = Opal.line + Self.lineGap
        let rowWidth = max(width - x, 0)
        var y: CGFloat = 0
        for row in rows {
            let height: CGFloat = switch row {
            case is SidebarThreadRow: SidebarThreadRow.height
            case is QuietTextActionRow: Opal.Space.row + Opal.Space.tight
            default: Opal.Space.row
            }
            let next = NSRect(x: x, y: y, width: rowWidth, height: height)
            if row.frame != next { row.frame = next }
            y += height + Opal.line
        }
        return y
    }

    override func draw(_ dirtyRect: NSRect) {
        MessagesInk.line.setFill()
        NSRect(x: 0, y: Opal.Space.tight, width: Opal.line, height: max(bounds.height - Opal.Space.small, 0)).fill()
    }
}

final class QuietTextActionRow: SettingsControl {
    let title: String
    var onPress: (() -> Void)?

    init(title: String, onPress: @escaping () -> Void) {
        self.title = title
        self.onPress = onPress
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func press(at point: NSPoint?) { onPress?() }

    override func draw(_ dirtyRect: NSRect) {
        if isHovered {
            MessagesInk.tintHover.setFill()
            NSBezierPath(bounds, .group).fill()
        }
        let words = TypeRole.body.words(title, isHovered ? MessagesInk.text : MessagesInk.soft, cut: .byTruncatingTail)
        words.draw(in: NSRect(
            x: Opal.Space.cozy,
            y: ((bounds.height - TypeRole.body.line) / 2).rounded(),
            width: max(bounds.width - Opal.Space.cozy * 2, 0),
            height: TypeRole.body.line
        ))
        if showsFocus { QuietFocus.rowRing(bounds, .group) }
    }
}

private final class HangingEmptyNote: QuietView {
    let text: String

    init(_ text: String) {
        self.text = text
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(text)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let words = TypeRole.caption.words(text, MessagesInk.soft, cut: .byTruncatingTail)
        words.draw(in: NSRect(
            x: Opal.Space.cozy,
            y: ((bounds.height - TypeRole.caption.line) / 2).rounded(),
            width: max(bounds.width - Opal.Space.cozy * 2, 0),
            height: TypeRole.caption.line
        ))
    }
}
