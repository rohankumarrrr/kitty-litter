import AppKit
import ShadesCore

enum SidebarAge {
    static func short(from date: Date, now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        if seconds < 60 { return "now" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes)m" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours)h" }
        let days = hours / 24
        if days < 7 { return "\(days)d" }
        return "\(days / 7)w"
    }
}

struct SidebarThreadEntry: Equatable {
    var id: String
    var title: String
    var home: ChannelID
    var jacket: UInt32?
    var updatedAt: Date
    var isUnread: Bool
    var isPinned: Bool
    var statusText: String?
    var canOpenInT3: Bool
    var anyUnread: Bool

    static func status(of id: String, in book: ChannelBook) -> String? {
        if let waiting = book.waitingOn[id] {
            switch waiting {
            case .working, .backgroundTask: return "Working"
            case .you: return "Needs you"
            case .claude: return "Waiting for Claude"
            case .pullRequest(let number, checking: true): return "CI #\(number)"
            case .pullRequest(let number, checking: false): return "PR #\(number)"
            case .worker: return "Waiting"
            case .schedule: return "Scheduled"
            case .nothing: return nil
            }
        }
        if book.threads[id]?.isGoing == true || book.listed[id]?.isWorking == true {
            return "Working"
        }
        return nil
    }

    private static func jacketsByKitten(in book: ChannelBook) -> [String: UInt32] {
        var jackets: [String: UInt32] = [:]
        jackets.reserveCapacity(book.statuses.count)
        for status in book.statuses {
            jackets[status.kitten.id] = ChannelSpeakerLook.color(of: status.kitten)
        }
        return jackets
    }

    static func forChannel(_ target: ChannelID, in book: ChannelBook) -> [SidebarThreadEntry] {
        let anyUnread = !book.unreadThreads.isEmpty
        let jacket: UInt32? = switch target {
        case .kitten(let kitten): book.kitten(kitten).flatMap(ChannelSpeakerLook.color(of:))
        case .shades: nil
        }
        var seen: Set<String> = []
        var items: [SidebarThreadEntry] = []

        func append(_ id: String, title: String, updatedAt: Date) {
            guard seen.insert(id).inserted else { return }
            let cleanTitle = title.isEmpty ? CatWords.newThread : title
            items.append(SidebarThreadEntry(
                id: id,
                title: cleanTitle,
                home: target,
                jacket: jacket,
                updatedAt: updatedAt,
                isUnread: book.unreadThreads.contains(id),
                isPinned: book.pinnedThreads.contains(id),
                statusText: status(of: id, in: book),
                canOpenInT3: book.knows(thread: id),
                anyUnread: anyUnread
            ))
        }

        for thread in book.threads.values where thread.isPosted && thread.home == target {
            let updatedAt = max(thread.latest.at, book.listed[thread.id]?.updatedAt ?? .distantPast)
            append(thread.id, title: thread.title, updatedAt: updatedAt)
        }
        for (id, home) in book.listedHomes where home == target && !seen.contains(id) {
            guard let listed = book.listed[id], !listed.isLiveTest else { continue }
            append(id, title: listed.title, updatedAt: listed.updatedAt)
        }
        return items.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
            return (lhs.updatedAt, lhs.id) > (rhs.updatedAt, rhs.id)
        }
    }

    static func byHome(in book: ChannelBook, onlyHomes: Set<ChannelID>?) -> [ChannelID: [SidebarThreadEntry]] {
        let anyUnread = !book.unreadThreads.isEmpty
        let jackets = jacketsByKitten(in: book)
        var seen: Set<String> = []
        var grouped: [ChannelID: [SidebarThreadEntry]] = [:]

        func append(_ id: String, title: String, home: ChannelID, updatedAt: Date) {
            if let onlyHomes, !onlyHomes.contains(home) { return }
            guard seen.insert(id).inserted else { return }
            let jacket: UInt32? = switch home {
            case .kitten(let kitten): jackets[kitten]
            case .shades: nil
            }
            let cleanTitle = title.isEmpty ? CatWords.newThread : title
            grouped[home, default: []].append(SidebarThreadEntry(
                id: id,
                title: cleanTitle,
                home: home,
                jacket: jacket,
                updatedAt: updatedAt,
                isUnread: book.unreadThreads.contains(id),
                isPinned: book.pinnedThreads.contains(id),
                statusText: status(of: id, in: book),
                canOpenInT3: book.knows(thread: id),
                anyUnread: anyUnread
            ))
        }

        for thread in book.threads.values where thread.isPosted {
            let updatedAt = max(thread.latest.at, book.listed[thread.id]?.updatedAt ?? .distantPast)
            append(thread.id, title: thread.title, home: thread.home, updatedAt: updatedAt)
        }
        for (id, home) in book.listedHomes where !seen.contains(id) {
            if let onlyHomes, !onlyHomes.contains(home) { continue }
            guard let listed = book.listed[id], !listed.isLiveTest else { continue }
            append(id, title: listed.title, home: home, updatedAt: listed.updatedAt)
        }
        for home in grouped.keys {
            grouped[home]?.sort { lhs, rhs in
                if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
                return (lhs.updatedAt, lhs.id) > (rhs.updatedAt, rhs.id)
            }
        }
        return grouped
    }

    static func all(in book: ChannelBook) -> [SidebarThreadEntry] {
        let anyUnread = !book.unreadThreads.isEmpty
        let jackets = jacketsByKitten(in: book)
        let estimated = book.threads.count + book.listedHomes.count
        var seen: Set<String> = []
        seen.reserveCapacity(estimated)
        var items: [SidebarThreadEntry] = []
        items.reserveCapacity(estimated)

        func append(_ id: String, title: String, home: ChannelID, updatedAt: Date) {
            guard seen.insert(id).inserted else { return }
            let jacket: UInt32? = switch home {
            case .kitten(let kitten): jackets[kitten]
            case .shades: nil
            }
            let cleanTitle = title.isEmpty ? CatWords.newThread : title
            items.append(SidebarThreadEntry(
                id: id,
                title: cleanTitle,
                home: home,
                jacket: jacket,
                updatedAt: updatedAt,
                isUnread: book.unreadThreads.contains(id),
                isPinned: book.pinnedThreads.contains(id),
                statusText: status(of: id, in: book),
                canOpenInT3: book.knows(thread: id),
                anyUnread: anyUnread
            ))
        }

        for thread in book.threads.values where thread.isPosted {
            let updatedAt = max(thread.latest.at, book.listed[thread.id]?.updatedAt ?? .distantPast)
            append(thread.id, title: thread.title, home: thread.home, updatedAt: updatedAt)
        }
        for (id, home) in book.listedHomes where !seen.contains(id) {
            guard let listed = book.listed[id], !listed.isLiveTest else { continue }
            append(id, title: listed.title, home: home, updatedAt: listed.updatedAt)
        }
        return items.sorted { ($0.updatedAt, $0.id) > ($1.updatedAt, $1.id) }
    }
}

final class SidebarThreadRow: SettingsControl {
    static var height: CGFloat { max(Opal.Space.block, TypeRole.thread.line + Opal.Space.medium) }
    private static let avatarBox = Opal.Space.roomy
    private static let catSide = Opal.Space.large
    private static let statusShare: CGFloat = 0.4

    private(set) var entry: SidebarThreadEntry
    let showsAvatar: Bool
    var now: () -> Date = Date.init
    var isSelected = false {
        didSet {
            guard isSelected != oldValue else { return }
            setAccessibilityValue(isSelected ? 1 : 0)
            needsDisplay = true
        }
    }
    var onOpen: (() -> Void)?
    var onTogglePin: (() -> Void)?
    var onMarkRead: (() -> Void)?
    var onMarkUnread: (() -> Void)?
    var onMarkAllRead: (() -> Void)?
    var onOpenInT3: (() -> Void)?
    weak var menuHost: NSView?

    init(entry: SidebarThreadEntry, showsAvatar: Bool, now: @escaping () -> Date = Date.init) {
        self.entry = entry
        self.showsAvatar = showsAvatar
        self.now = now
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityValue(0)
        updateAccessibility()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func update(entry next: SidebarThreadEntry) {
        guard next != entry else { return }
        entry = next
        updateAccessibility()
        needsDisplay = true
    }

    private var showsUnread: Bool { entry.isUnread && !isSelected }

    private func updateAccessibility() {
        var parts = [entry.title]
        if let status = entry.statusText {
            parts.append(status)
        } else {
            parts.append(SidebarAge.short(from: entry.updatedAt, now: now()))
        }
        if entry.isPinned { parts.append("pinned") }
        if showsUnread { parts.append(CatWords.unreadLabel) }
        setAccessibilityLabel(parts.joined(separator: ", "))
    }

    override func press(at point: NSPoint?) { onOpen?() }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        var actions: [NSAccessibilityCustomAction] = [
            NSAccessibilityCustomAction(name: entry.isPinned ? "Unpin" : "Pin") { [weak self] in
                self?.onTogglePin?()
                return true
            },
        ]
        if entry.isUnread {
            actions.append(NSAccessibilityCustomAction(name: CatWords.markRead) { [weak self] in
                self?.onMarkRead?()
                return true
            })
        } else {
            actions.append(NSAccessibilityCustomAction(name: CatWords.markUnread) { [weak self] in
                self?.onMarkUnread?()
                return true
            })
        }
        if entry.anyUnread {
            actions.append(NSAccessibilityCustomAction(name: CatWords.markAllRead) { [weak self] in
                self?.onMarkAllRead?()
                return true
            })
        }
        if entry.canOpenInT3 {
            actions.append(NSAccessibilityCustomAction(name: CatWords.openInT3) { [weak self] in
                self?.onOpenInT3?()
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
                title: entry.isPinned ? "Unpin" : "Pin",
                symbol: entry.isPinned ? "pin.slash" : "pin",
                run: { [weak self] in self?.onTogglePin?() }
            )),
        ]
        if entry.isUnread {
            entries.append(.action(.init(
                title: CatWords.markRead,
                symbol: "checkmark.circle",
                run: { [weak self] in self?.onMarkRead?() }
            )))
        } else {
            entries.append(.action(.init(
                title: CatWords.markUnread,
                symbol: "circle.fill",
                run: { [weak self] in self?.onMarkUnread?() }
            )))
        }
        if entry.anyUnread {
            entries.append(.action(.init(
                title: CatWords.markAllRead,
                symbol: "checkmark.circle.badge.xmark",
                run: { [weak self] in self?.onMarkAllRead?() }
            )))
        }
        if entry.canOpenInT3 {
            entries.append(.separator)
            entries.append(.action(.init(
                title: CatWords.openInT3,
                symbol: "arrow.up.forward.app",
                run: { [weak self] in self?.onOpenInT3?() }
            )))
        }
        let menu = OpalMenuView(entries, density: .context)
        menu.present(at: point, in: host)
        return menu
    }

    override func draw(_ dirtyRect: NSRect) {
        if isSelected {
            MessagesInk.press.setFill()
            NSBezierPath(bounds, .group).fill()
        } else if isHovered {
            MessagesInk.tintHover.setFill()
            NSBezierPath(bounds, .group).fill()
        }

        var left = Opal.Space.cozy
        if showsAvatar {
            let box = NSRect(x: left, y: ((bounds.height - Self.avatarBox) / 2).rounded(), width: Self.avatarBox, height: Self.avatarBox)
            let cat = NSRect(
                x: (box.midX - Self.catSide / 2).rounded(),
                y: (box.midY - Self.catSide / 2).rounded(),
                width: Self.catSide,
                height: Self.catSide
            )
            CatStamp.draw(CatPose(frame: .sit), jacket: entry.jacket, in: cat, on: self)
            left = box.maxX + Opal.Space.small
        }

        var right = bounds.width - Opal.Space.cozy
        if entry.isPinned {
            let pinRect = NSRect(
                x: right - Icon.tiny.rawValue,
                y: ((bounds.height - Icon.tiny.rawValue) / 2).rounded(),
                width: Icon.tiny.rawValue,
                height: Icon.tiny.rawValue
            )
            Icon.tiny.draw("pin.fill", MessagesInk.soft, in: pinRect)
            right = pinRect.minX - Opal.Space.small
        }
        if showsUnread {
            let dotRect = NSRect(
                x: right - OpalDot.side,
                y: ((bounds.height - OpalDot.side) / 2).rounded(),
                width: OpalDot.side,
                height: OpalDot.side
            )
            OpalDot.Tone.unread.color.setFill()
            NSBezierPath(ovalIn: dotRect).fill()
            right = dotRect.minX - Opal.Space.small
        }

        let trailingText: String? = if let status = entry.statusText {
            status
        } else if isHovered || showsFocus {
            SidebarAge.short(from: entry.updatedAt, now: now())
        } else {
            nil
        }
        if let trailingText {
            let words = TypeRole.time.words(trailingText, MessagesInk.soft, cut: .byTruncatingTail)
            let maxWidth = (bounds.width * Self.statusShare).rounded()
            let width = min(ceil(words.size().width), maxWidth)
            let textRect = NSRect(
                x: right - width,
                y: ((bounds.height - TypeRole.time.line) / 2).rounded(),
                width: width,
                height: TypeRole.time.line
            )
            words.draw(in: textRect)
            right = textRect.minX - Opal.Space.small
        }

        let role: TypeRole = showsUnread ? .unread : .thread
        let ink = isSelected || showsUnread ? MessagesInk.strong : MessagesInk.text
        let titleWords = role.words(entry.title, ink, cut: .byTruncatingTail)
        titleWords.draw(in: NSRect(
            x: left,
            y: ((bounds.height - role.line) / 2).rounded(),
            width: max(right - left, 0),
            height: role.line
        ))

        if showsFocus { QuietFocus.rowRing(bounds, .group) }
    }
}

final class SectionPanelTitleBar: QuietView {
    static let height = Opal.Space.section

    let title: String
    var actionButtons: [QuietButton] = []

    init(title: String, actions: [QuietButton] = []) {
        self.title = title
        self.actionButtons = actions
        super.init(frame: .zero)
        actions.forEach(addSubview)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }

    override func layout() {
        super.layout()
        var right = bounds.width - Opal.Space.small
        for button in actionButtons.reversed() {
            right -= button.frame.width
            button.frame.origin = NSPoint(x: right, y: ((bounds.height - button.frame.height) / 2).rounded())
            right -= Opal.Space.hair
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let left = Opal.Space.large
        let right = actionButtons.first.map { $0.frame.minX - Opal.Space.small } ?? (bounds.width - Opal.Space.small)
        let words = TypeRole.panel.words(title, MessagesInk.strong, cut: .byTruncatingTail)
        words.draw(in: NSRect(
            x: left,
            y: ((bounds.height - TypeRole.panel.line) / 2).rounded(),
            width: max(right - left, 0),
            height: TypeRole.panel.line
        ))
    }
}

final class ThreadsPanel: QuietView {
    static let topClearance = Opal.Space.block
    private static let groupLabelHeight = Opal.Space.block
    private static let overscan: CGFloat = 200

    var onOpenThread: ((String, ChannelID) -> Void)?
    var onNewThread: (() -> Void)?
    var onTogglePin: ((String) -> Void)?
    var onMarkRead: ((String) -> Void)?
    var onMarkUnread: ((String) -> Void)?
    var onMarkAllRead: (() -> Void)?
    var onOpenInT3: ((String) -> Void)?
    var onLoadOlder: (() -> Void)?
    var onSearch: ((String) -> Void)?
    var now: () -> Date = Date.init
    weak var menuHost: NSView?

    let newButton: QuietButton
    let titleBar: SectionPanelTitleBar
    let searchField = OpalSearchField(placeholder: "Search threads", corner: .group, surfaceFill: MessagesInk.paper)
    private(set) var rows: [SidebarThreadRow] = []
    private(set) var loadOlderButton: QuietButton?

    private let scroll = QuietScrollView()
    private let list = QuietView()
    private var currentBook: ChannelBook?
    private var selectedThread: String?
    private var query = ""
    private var renderedEntries: [SidebarThreadEntry] = []
    private var orderedEntries: [SidebarThreadEntry] = []
    private var rowYs: [CGFloat] = []
    private var pinnedHeader: SidebarGroupLabel?
    private var recentsHeader: SidebarGroupLabel?
    private var emptyView: OpalEmptyState?
    private var attachedRows: [Int: SidebarThreadRow] = [:]
    private var rowPool: [SidebarThreadRow] = []
    private var renderedHasOlder = false
    private var renderedQuery = ""
    private var renderedEmpty = false
    private var lastLayoutWidth: CGFloat = -1
    private var listNeedsLayout = true
    private var isLayingOut = false
    private var cachedBookKey: BookKey?
    private var cachedAllEntries: [SidebarThreadEntry] = []

    private struct BookKey: Equatable {
        var threadCount: Int
        var listedHomesCount: Int
        var unreadCount: Int
        var pinnedCount: Int
        var waitingOnCount: Int
        var latestAt: Date?
    }

    override init(frame: NSRect) {
        newButton = QuietButton("", style: .quiet, size: .icon, leadingSymbol: "square.and.pencil")
        newButton.setAccessibilityLabel(CatWords.newThread)
        newButton.toolTip = "\(CatWords.newThread) (⌘N)"
        titleBar = SectionPanelTitleBar(title: CatWords.threadsTitle, actions: [newButton])
        super.init(frame: frame)
        newButton.onPress = { [weak self] in self?.onNewThread?() }
        searchField.onChange = { [weak self] text in
            guard let self else { return }
            self.query = text
            self.rebuild(force: false)
            if text.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2 {
                self.onSearch?(text)
            }
        }
        searchField.onEscape = { [weak self] in
            guard let self else { return }
            self.searchField.text = ""
            self.query = ""
            self.rebuild(force: false)
            self.window?.makeFirstResponder(nil)
        }
        scroll.documentView = list
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(scrolled),
            name: NSView.boundsDidChangeNotification,
            object: scroll.contentView
        )
        addSubview(titleBar)
        addSubview(searchField)
        addSubview(scroll)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func row(for threadID: String) -> SidebarThreadRow? {
        if let found = rows.first(where: { $0.entry.id == threadID }) { return found }
        guard let index = orderedEntries.firstIndex(where: { $0.id == threadID }) else { return nil }
        let row = makeOrReuseRow(for: orderedEntries[index])
        if rowYs.indices.contains(index) {
            let rowWidth = max(bounds.width - Opal.Space.small * 2, 0)
            row.frame = NSRect(x: Opal.Space.small, y: rowYs[index], width: rowWidth, height: SidebarThreadRow.height)
        }
        list.addSubview(row)
        attachedRows[index] = row
        syncRowsArray()
        return row
    }

    func select(thread: String?) {
        selectedThread = thread
        for row in attachedRows.values {
            row.isSelected = row.entry.id == thread
        }
    }

    func show(_ book: ChannelBook, selectedThread: String?) {
        let sameBook = currentBook == book
        currentBook = book
        self.selectedThread = selectedThread
        if sameBook, !renderedEntries.isEmpty || renderedEmpty, query == renderedQuery {
            select(thread: selectedThread)
            return
        }
        rebuild(force: false)
    }

    func restyle() {
        for row in attachedRows.values { row.needsDisplay = true }
        rowPool.removeAll()
        rebuild(force: true)
    }

    private func filteredEntries(in book: ChannelBook) -> [SidebarThreadEntry] {
        let all = SidebarThreadEntry.all(in: book)
        let terms = MessageSearch.words(in: query).map { $0.lowercased() }
        guard !terms.isEmpty else { return all }
        var nameCache: [ChannelID: String] = [:]
        return all.filter { entry in
            let homeName = nameCache[entry.home] ?? {
                let n = book.name(of: entry.home).lowercased()
                nameCache[entry.home] = n
                return n
            }()
            let haystack = "\(entry.title.lowercased()) \(homeName)"
            return terms.allSatisfy { haystack.contains($0) }
        }
    }

    private func rebuild(force: Bool) {
        guard let book = currentBook else { return }
        let entries = filteredEntries(in: book)
        let hasOlder = query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && book.channels.contains(where: \.isCut)
        if !force, entries == renderedEntries, hasOlder == renderedHasOlder, query == renderedQuery, entries.isEmpty == renderedEmpty {
            select(thread: selectedThread)
            return
        }
        renderedEntries = entries
        renderedHasOlder = hasOlder
        renderedQuery = query
        renderedEmpty = entries.isEmpty

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let pinned = entries.filter(\.isPinned)
        let recents = entries.filter { !$0.isPinned }
        orderedEntries = pinned + recents

        for row in attachedRows.values {
            row.removeFromSuperview()
            if rowPool.count < 64 { rowPool.append(row) }
        }
        attachedRows.removeAll(keepingCapacity: true)
        rows = []

        pinnedHeader?.removeFromSuperview()
        pinnedHeader = nil
        recentsHeader?.removeFromSuperview()
        recentsHeader = nil
        emptyView?.removeFromSuperview()
        emptyView = nil
        loadOlderButton?.removeFromSuperview()
        loadOlderButton = nil

        if entries.isEmpty {
            let empty = OpalEmptyState(
                symbol: "bubble.left.and.bubble.right",
                title: trimmed.isEmpty ? "No threads yet" : "No matches",
                message: trimmed.isEmpty ? CatWords.threadsEmpty : "No threads match \"\(trimmed)\"."
            )
            emptyView = empty
            list.addSubview(empty)
        } else {
            if !pinned.isEmpty {
                let header = SidebarGroupLabel("Pinned")
                pinnedHeader = header
                list.addSubview(header)
            }
            if !recents.isEmpty {
                let header = SidebarGroupLabel("Recents")
                recentsHeader = header
                list.addSubview(header)
            }
            if hasOlder {
                let button = QuietButton("Load older", style: .text, size: .small) { [weak self] in self?.onLoadOlder?() }
                loadOlderButton = button
                list.addSubview(button)
            }
        }
        listNeedsLayout = true
        layoutList()
    }

    private func makeOrReuseRow(for entry: SidebarThreadEntry) -> SidebarThreadRow {
        let row: SidebarThreadRow
        if let reused = rowPool.popLast() {
            row = reused
            row.update(entry: entry)
            row.now = now
        } else {
            row = SidebarThreadRow(entry: entry, showsAvatar: true, now: now)
        }
        row.isSelected = entry.id == selectedThread
        row.menuHost = menuHost
        row.onOpen = { [weak self] in self?.onOpenThread?(entry.id, entry.home) }
        row.onTogglePin = { [weak self] in self?.onTogglePin?(entry.id) }
        row.onMarkRead = { [weak self] in self?.onMarkRead?(entry.id) }
        row.onMarkUnread = { [weak self] in self?.onMarkUnread?(entry.id) }
        row.onMarkAllRead = { [weak self] in self?.onMarkAllRead?() }
        row.onOpenInT3 = { [weak self] in self?.onOpenInT3?(entry.id) }
        return row
    }

    private func layoutList() {
        let width = bounds.width
        lastLayoutWidth = width
        listNeedsLayout = false
        let rowWidth = max(width - Opal.Space.small * 2, 0)
        var y: CGFloat = 0

        if let empty = emptyView {
            rowYs = []
            let height = empty.naturalHeight(width: rowWidth)
            empty.frame = NSRect(x: Opal.Space.small, y: Opal.Space.small, width: rowWidth, height: height)
            y = empty.frame.maxY + Opal.Space.large
        } else {
            var ys: [CGFloat] = []
            ys.reserveCapacity(orderedEntries.count)
            let rowStride = SidebarThreadRow.height + Opal.line
            var pinnedCount = 0
            for entry in orderedEntries where entry.isPinned { pinnedCount += 1 }
            let recentsCount = orderedEntries.count - pinnedCount

            if let header = pinnedHeader {
                header.frame = NSRect(x: Opal.Space.small, y: y, width: rowWidth, height: Self.groupLabelHeight)
                y += Self.groupLabelHeight
                for _ in 0..<pinnedCount {
                    ys.append(y)
                    y += rowStride
                }
            }
            if let header = recentsHeader {
                header.frame = NSRect(x: Opal.Space.small, y: y, width: rowWidth, height: Self.groupLabelHeight)
                y += Self.groupLabelHeight
                for _ in 0..<recentsCount {
                    ys.append(y)
                    y += rowStride
                }
            }
            rowYs = ys
            if let button = loadOlderButton {
                button.frame.origin = NSPoint(x: Opal.Space.large, y: y + Opal.Space.small)
                y = button.frame.maxY + Opal.Space.large
            }
        }

        let nextListFrame = NSRect(x: 0, y: 0, width: width, height: max(y + Opal.Space.medium, scroll.bounds.height))
        if list.frame != nextListFrame { list.frame = nextListFrame }
        attachVisibleRows()
    }

    private func attachVisibleRows() {
        let count = min(orderedEntries.count, rowYs.count)
        guard count > 0 else {
            if !attachedRows.isEmpty {
                for row in attachedRows.values {
                    row.removeFromSuperview()
                    if rowPool.count < 64 { rowPool.append(row) }
                }
                attachedRows.removeAll(keepingCapacity: true)
                rows = []
            }
            return
        }

        let rowWidth = max(bounds.width - Opal.Space.small * 2, 0)
        let rowHeight = SidebarThreadRow.height
        let clip = scroll.contentView.bounds
        let range: Range<Int>
        if clip.height <= 0 {
            range = 0..<min(count, 40)
        } else {
            let minY = clip.minY - Self.overscan
            let maxY = clip.maxY + Self.overscan
            var low = 0
            var high = count
            while low < high {
                let mid = (low + high) / 2
                if rowYs[mid] + rowHeight < minY {
                    low = mid + 1
                } else {
                    high = mid
                }
            }
            let start = low
            low = start
            high = count
            while low < high {
                let mid = (low + high) / 2
                if rowYs[mid] <= maxY {
                    low = mid + 1
                } else {
                    high = mid
                }
            }
            range = start..<low
        }

        var detached: [Int] = []
        for (index, row) in attachedRows where !range.contains(index) {
            row.removeFromSuperview()
            if rowPool.count < 64 { rowPool.append(row) }
            detached.append(index)
        }
        for index in detached { attachedRows.removeValue(forKey: index) }

        for index in range {
            let targetFrame = NSRect(x: Opal.Space.small, y: rowYs[index], width: rowWidth, height: rowHeight)
            if let existing = attachedRows[index] {
                if existing.frame != targetFrame { existing.frame = targetFrame }
            } else {
                let row = makeOrReuseRow(for: orderedEntries[index])
                row.frame = targetFrame
                list.addSubview(row)
                attachedRows[index] = row
            }
        }
        syncRowsArray()
    }

    private func syncRowsArray() {
        rows = attachedRows.keys.sorted().compactMap { attachedRows[$0] }
    }

    @objc private func scrolled(_ notification: Notification) {
        guard !isLayingOut else { return }
        attachVisibleRows()
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if point.y < Self.topClearance {
            window?.performDrag(with: event)
        }
    }

    override func layout() {
        isLayingOut = true
        defer { isLayingOut = false }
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
        } else {
            if list.frame.height < scroll.bounds.height {
                list.frame.size.height = scroll.bounds.height
            }
            attachVisibleRows()
        }
    }
}

final class SidebarGroupLabel: QuietView {
    let title: String

    init(_ title: String) {
        self.title = title
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let words = TypeRole.label.words(title, MessagesInk.panelLabel)
        words.draw(at: NSPoint(x: Opal.Space.cozy, y: ((bounds.height - words.size().height) / 2).rounded()))
    }
}
