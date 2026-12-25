import AppKit
import ShadesCore

enum MessagesShortcut: Hashable {
    case previousThread, nextThread
    case previousPlace, nextPlace
    case previousUnread, nextUnread
    case markAllRead
    case back, forward
    case place(Int)
    case jump
    case search
    case escape
    case threads, activity
    case compose
    case toggleSidebar
    case close
    case cheatsheet
    case settings

    private enum Key {
        static let leftBracket: UInt16 = 33
        static let rightBracket: UInt16 = 30
        static let up: UInt16 = 126
        static let down: UInt16 = 125
        static let escape: UInt16 = 53
        static let digits: [UInt16: Int] = [18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9]
    }

    init?(keyCode: UInt16, characters: String?, modifiers: NSEvent.ModifierFlags) {
        let held = modifiers.intersection([.command, .shift, .option, .control])
        let typed = characters?.lowercased() ?? ""
        switch held {
        case [.command, .shift]:
            switch (keyCode, typed) {
            case (Key.leftBracket, _): self = .previousThread
            case (Key.rightBracket, _): self = .nextThread
            case (_, "t"): self = .threads
            case (_, "m"): self = .activity
            default: return nil
            }
        case [.command]:
            if let number = Key.digits[keyCode] {
                self = .place(number)
                return
            }
            switch (keyCode, typed) {
            case (Key.leftBracket, _): self = .back
            case (Key.rightBracket, _): self = .forward
            case (_, "k"): self = .jump
            case (_, "f"): self = .search
            case (_, "n"): self = .compose
            case (_, "b"): self = .toggleSidebar
            case (_, "w"): self = .close
            case (_, "/"): self = .cheatsheet
            case (_, ","): self = .settings
            default: return nil
            }
        case [.option]:
            switch keyCode {
            case Key.up: self = .previousPlace
            case Key.down: self = .nextPlace
            default: return nil
            }
        case [.option, .shift]:
            switch keyCode {
            case Key.up: self = .previousUnread
            case Key.down: self = .nextUnread
            default: return nil
            }
        case []:
            guard keyCode == Key.escape else { return nil }
            self = .escape
        case [.shift]:
            guard keyCode == Key.escape else { return nil }
            self = .markAllRead
        default:
            return nil
        }
    }

    var movesInText: Bool {
        [.previousPlace, .nextPlace, .previousUnread, .nextUnread].contains(self)
    }
}

struct JumpItem: Equatable {
    enum Group: Int, CaseIterable, Equatable {
        case places
        case kittens
        case threads
        case messages

        var title: String {
            switch self {
            case .places: "Places"
            case .kittens: "Kittens"
            case .threads: "Threads"
            case .messages: "Messages"
            }
        }
    }

    enum IconKind: Equatable {
        case symbol(String)
        case cat(UInt32?)
    }

    enum Action: Equatable {
        case select(ChannelSelection)
        case settings
        case newThread
    }

    var group: Group
    var icon: IconKind
    var title: String
    var detail: String?
    var action: Action
    var found: FoundMessage?

    var selection: ChannelSelection {
        switch action {
        case .select(let selection): selection
        case .settings, .newThread: .activity
        }
    }

    init(
        group: Group = .places,
        icon: IconKind = .symbol("bubble.left"),
        title: String,
        detail: String? = nil,
        selection: ChannelSelection,
        found: FoundMessage? = nil
    ) {
        self.group = group
        self.icon = icon
        self.title = title
        self.detail = detail
        self.action = .select(selection)
        self.found = found
    }

    init(
        group: Group,
        icon: IconKind,
        title: String,
        detail: String? = nil,
        action: Action,
        found: FoundMessage? = nil
    ) {
        self.group = group
        self.icon = icon
        self.title = title
        self.detail = detail
        self.action = action
        self.found = found
    }
}

extension JumpItem {
    static let limit = 8
    static let defaultThreadLimit = 5
    static let messageLimit = 8

    init(_ found: FoundMessage, in book: ChannelBook, now: Date, threadTitle: ((String) -> String)? = nil) {
        let channel = (found.selection.thread.flatMap(book.home(ofThread:)) ?? found.selection.channelID).map(book.name(of:))
        let thread = found.selection.thread.map(threadTitle ?? book.title(ofThread:))
        let place = [thread, channel].compactMap { $0 }.filter { !$0.isEmpty }
        self.init(
            group: .messages,
            icon: .symbol("text.quote"),
            title: book.name(of: found.message.speaker),
            detail: (place + [CatWords.age(of: found.message.at, now: now)]).joined(separator: " · "),
            selection: found.selection,
            found: found
        )
    }

    static func places(in book: ChannelBook) -> [JumpItem] {
        [
            JumpItem(group: .places, icon: .symbol("square.and.pencil"), title: "New thread", detail: "⌘N", action: .newThread),
            JumpItem(group: .places, icon: .symbol("bell"), title: CatWords.activityTitle, detail: "⌘⇧M", selection: .activity),
            JumpItem(group: .places, icon: .symbol("bubble.left.and.bubble.right"), title: CatWords.threadsTitle, detail: "⌘⇧T", selection: .threads),
            JumpItem(group: .places, icon: .symbol("gearshape"), title: CatWords.settingsButton, detail: "⌘,", action: .settings),
        ]
    }

    static func kittens(in book: ChannelBook) -> [JumpItem] {
        var list: [JumpItem] = [
            JumpItem(group: .kittens, icon: .cat(nil), title: CatWords.shades, detail: nil, selection: .channel(.shades)),
        ]
        for status in book.statuses where !status.kitten.planned {
            let kitten = status.kitten
            list.append(JumpItem(
                group: .kittens,
                icon: .cat(ChannelSpeakerLook.color(of: kitten)),
                title: kitten.name,
                detail: nil,
                selection: .channel(.of(kitten))
            ))
        }
        return list
    }

    static func threads(in book: ChannelBook) -> [JumpItem] {
        book.threads.values
            .filter { !$0.isStarting }
            .sorted { ($0.latest.at, $0.id) > ($1.latest.at, $1.id) }
            .map { thread in
                let home = book.home(ofThread: thread.id)
                let place: ChannelPlace = home.map(ChannelPlace.channel) ?? .activity
                return JumpItem(
                    group: .threads,
                    icon: .symbol("bubble.left"),
                    title: book.title(ofThread: thread.id),
                    detail: home.map(book.name(of:)) ?? CatWords.activityTitle,
                    selection: .thread(thread.id, in: place)
                )
            }
    }

    static func all(in book: ChannelBook) -> [JumpItem] {
        let places = ChannelSidebarItem.groups(in: book).flatMap(\.items).map { item -> JumpItem in
            switch item.place {
            case .activity:
                return JumpItem(group: .places, icon: .symbol("bell"), title: item.title, detail: nil, selection: ChannelSelection(item.place))
            case .threads:
                return JumpItem(group: .places, icon: .symbol("bubble.left.and.bubble.right"), title: item.title, detail: nil, selection: ChannelSelection(item.place))
            case .channel(.shades):
                return JumpItem(group: .kittens, icon: .cat(nil), title: item.title, detail: nil, selection: ChannelSelection(item.place))
            case .channel(.kitten(let id)):
                let color = book.kitten(id).flatMap(ChannelSpeakerLook.color(of:))
                return JumpItem(group: .kittens, icon: .cat(color), title: item.title, detail: nil, selection: ChannelSelection(item.place))
            }
        }
        return places + threads(in: book)
    }

    struct Indexed {
        let item: JumpItem
        let titleLower: String
        let bareLower: String
        let searchLower: String
        let titleWords: [Substring]

        init(_ item: JumpItem) {
            self.item = item
            let title = item.title.lowercased()
            self.titleLower = title
            self.bareLower = title.hasPrefix("#") ? String(title.dropFirst()) : title
            if let detail = item.detail, !detail.isEmpty {
                self.searchLower = title + " " + detail.lowercased()
            } else {
                self.searchLower = title
            }
            self.titleWords = title.split(separator: " ")
        }
    }

    private static func filter(_ items: [Indexed], by query: String, limit: Int) -> [JumpItem] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return Array(items.prefix(limit).map(\.item)) }
        let typed = query.trimmingCharacters(in: .whitespaces).lowercased()
        var rank0: [JumpItem] = []
        var rank1: [JumpItem] = []
        var rank2: [JumpItem] = []
        rank0.reserveCapacity(limit)
        let firstWord = words[0]
        for entry in items {
            var matched = true
            for word in words {
                if !entry.searchLower.contains(word) {
                    matched = false
                    break
                }
            }
            guard matched else { continue }
            if entry.bareLower.hasPrefix(typed) || entry.titleLower.hasPrefix(typed) {
                rank0.append(entry.item)
                if rank0.count >= limit { return rank0 }
            } else if rank0.count + rank1.count < limit, entry.titleWords.contains(where: { $0.hasPrefix(firstWord) }) {
                rank1.append(entry.item)
            } else if rank0.count + rank1.count + rank2.count < limit {
                rank2.append(entry.item)
            }
        }
        var result = rank0
        if result.count < limit { result.append(contentsOf: rank1.prefix(limit - result.count)) }
        if result.count < limit { result.append(contentsOf: rank2.prefix(limit - result.count)) }
        return result
    }

    static func matching(_ query: String, in book: ChannelBook) -> [JumpItem] {
        filter(all(in: book).map(Indexed.init), by: query, limit: limit)
    }

    static func grouped(
        _ query: String,
        in book: ChannelBook,
        now: Date = Date(),
        reading plainWords: PlainWords = PlainWords(),
        places preparedPlaces: [Indexed]? = nil,
        kittens preparedKittens: [Indexed]? = nil,
        threads preparedThreads: [Indexed]? = nil
    ) -> (items: [JumpItem], hasMoreMessages: Bool) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matchedPlaces = filter(preparedPlaces ?? places(in: book).map(Indexed.init), by: trimmed, limit: 6)
        let matchedKittens = filter(preparedKittens ?? kittens(in: book).map(Indexed.init), by: trimmed, limit: trimmed.isEmpty ? 20 : limit)
        let matchedThreads = filter(preparedThreads ?? threads(in: book).map(Indexed.init), by: trimmed, limit: trimmed.isEmpty ? defaultThreadLimit : limit)
        var result = matchedPlaces + matchedKittens + matchedThreads
        var hasMore = false
        if trimmed.count >= 2 {
            let (found, more) = MessageSearch.find(trimmed, in: book, limit: messageLimit, reading: plainWords)
            result.append(contentsOf: found.map { JumpItem($0, in: book, now: now) })
            hasMore = more
        }
        return (result, hasMore)
    }
}

private final class CommandMenuListView: QuietView {
    struct RowLayout {
        var itemIndex: Int
        var rect: NSRect
    }

    struct HeaderLayout {
        var title: String
        var rect: NSRect
    }

    static var standardRowHeight: CGFloat {
        max(TypeRole.name.line, Opal.Space.medium + Opal.Space.small) + Opal.Space.small * 2
    }

    static var messageRowHeight: CGFloat {
        TypeRole.name.line + Opal.Space.hair + TypeRole.body.line + Opal.Space.small * 2
    }

    static var groupHeaderHeight: CGFloat {
        TypeRole.label.line + Opal.Space.small
    }

    private static let catBoxSide = Opal.Space.medium + Opal.Space.small
    private static let catArtSide = Opal.Space.large

    var items: [JumpItem] = []
    var highlighted = 0 { didSet { if highlighted != oldValue { needsDisplay = true } } }
    var emptyText: String?
    var onHighlight: ((Int) -> Void)?
    var onPick: ((Int) -> Void)?

    private(set) var rows: [RowLayout] = []
    private(set) var headers: [HeaderLayout] = []
    private var lastPointerLocation: NSPoint?
    private var pointerTracking: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard pointerTracking == nil else { return }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        pointerTracking = area
    }

    func rebuild(width: CGFloat) -> CGFloat {
        rows = []
        headers = []
        let inset = Opal.Space.small
        let rowWidth = max(width - inset * 2, Opal.Space.section)
        guard !items.isEmpty else {
            return Opal.Space.section + Opal.Space.large
        }
        var y = Opal.Space.small
        var lastGroup: JumpItem.Group?
        for (index, item) in items.enumerated() {
            if item.group != lastGroup {
                if lastGroup != nil { y += Opal.Space.small }
                let h = Self.groupHeaderHeight
                headers.append(HeaderLayout(title: item.group.title, rect: NSRect(x: Opal.Space.medium, y: y, width: max(width - Opal.Space.medium * 2, 0), height: h)))
                y += h
                lastGroup = item.group
            }
            let h = item.found == nil ? Self.standardRowHeight : Self.messageRowHeight
            rows.append(RowLayout(itemIndex: index, rect: NSRect(x: inset, y: y, width: rowWidth, height: h)))
            y += h
        }
        return y + Opal.Space.small
    }

    func rect(for index: Int) -> NSRect? {
        rows.first { $0.itemIndex == index }?.rect
    }

    func rowIndex(at point: NSPoint) -> Int? {
        rows.first { $0.rect.contains(point) }?.itemIndex
    }

    func resetPointerTracking() {
        lastPointerLocation = nil
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard point != lastPointerLocation else { return }
        lastPointerLocation = point
        if let index = rowIndex(at: point), index != highlighted {
            onHighlight?(index)
        }
    }

    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let index = rowIndex(at: point) else { return }
        onPick?(index)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !items.isEmpty else {
            if let emptyText {
                let words = TypeRole.body.words(emptyText, MessagesInk.soft)
                let size = words.size()
                words.draw(at: NSPoint(x: ((bounds.width - size.width) / 2).rounded(), y: Opal.Space.large))
            }
            return
        }

        for header in headers where header.rect.intersects(dirtyRect) {
            TypeRole.label.words(header.title, MessagesInk.labelColor)
                .draw(in: NSRect(x: header.rect.minX, y: header.rect.minY + Opal.Space.tight, width: header.rect.width, height: TypeRole.label.line))
        }

        for layout in rows where layout.rect.intersects(dirtyRect) {
            let item = items[layout.itemIndex]
            let row = layout.rect
            if layout.itemIndex == highlighted {
                Opal.surface(row, .control, fill: MessagesInk.press)
            }

            let leadingX = row.minX + Opal.Space.small
            let textX: CGFloat
            switch item.icon {
            case .cat(let jacket):
                let boxRect = NSRect(x: leadingX, y: row.minY + ((row.height - Self.catBoxSide) / 2).rounded(), width: Self.catBoxSide, height: Self.catBoxSide)
                let artRect = NSRect(
                    x: boxRect.minX + ((boxRect.width - Self.catArtSide) / 2).rounded(),
                    y: boxRect.minY + ((boxRect.height - Self.catArtSide) / 2).rounded(),
                    width: Self.catArtSide,
                    height: Self.catArtSide
                )
                CatStamp.draw(CatPose(frame: .sit), jacket: jacket, in: artRect, on: self)
                textX = boxRect.maxX + Opal.Space.cozy
            case .symbol(let symbol):
                let iconY = item.found == nil
                    ? row.minY + ((row.height - Icon.standard.rawValue) / 2).rounded()
                    : row.minY + Opal.Space.small + ((TypeRole.name.line - Icon.standard.rawValue) / 2).rounded()
                Icon.standard.draw(symbol, MessagesInk.soft, in: NSRect(x: leadingX, y: iconY, width: Icon.standard.rawValue, height: Icon.standard.rawValue))
                textX = leadingX + Icon.standard.rawValue + Opal.Space.cozy
            }

            let rightLimit = row.maxX - Opal.Space.small
            if let found = item.found {
                let topY = row.minY + Opal.Space.small
                let headerWidth = max(rightLimit - textX, 0)
                let detail = item.detail.map { "  \($0)" } ?? ""
                let line = TypeRole.name.line([(item.title, .name, MessagesInk.text), (detail, .caption, MessagesInk.soft)])
                line.draw(in: NSRect(x: textX, y: topY, width: headerWidth, height: TypeRole.name.line))

                let snippet = NSMutableAttributedString(attributedString: TypeRole.body.words(found.snippet, MessagesInk.soft, cut: .byTruncatingTail))
                for mark in found.marks where NSMaxRange(mark) <= snippet.length {
                    snippet.addAttributes([.font: TypeRole.body.strong.font, .foregroundColor: MessagesInk.text], range: mark)
                }
                snippet.draw(in: NSRect(x: textX, y: topY + TypeRole.name.line + Opal.Space.hair, width: headerWidth, height: TypeRole.body.line))
            } else {
                var detailWidth: CGFloat = 0
                if let detail = item.detail, !detail.isEmpty {
                    let detailWords = TypeRole.caption.words(detail, MessagesInk.soft)
                    detailWidth = ceil(detailWords.size().width)
                    let detailY = row.minY + ((row.height - TypeRole.caption.line) / 2).rounded()
                    detailWords.draw(in: NSRect(x: rightLimit - detailWidth, y: detailY, width: detailWidth, height: TypeRole.caption.line))
                }
                let titleMaxWidth = max(rightLimit - textX - (detailWidth > 0 ? detailWidth + Opal.Space.medium : 0), 0)
                let titleY = row.minY + ((row.height - TypeRole.name.line) / 2).rounded()
                TypeRole.name.words(item.title, MessagesInk.text, cut: .byTruncatingTail)
                    .draw(in: NSRect(x: textX, y: titleY, width: titleMaxWidth, height: TypeRole.name.line))
            }
        }
    }
}

private final class JumpBoxCardView: QuietView {
    var fieldHeight: CGFloat = JumpBoxView.fieldHeight
    var footerHeight: CGFloat = Opal.Space.block
    var footerLeft = "" {
        didSet { if footerLeft != oldValue { needsDisplay = true } }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        Opal.floating(bounds)

        MessagesInk.line.setFill()
        NSRect(x: 0, y: fieldHeight, width: bounds.width, height: Opal.line).fill()
        Icon.standard.draw("magnifyingglass", MessagesInk.soft, in: NSRect(x: Opal.Space.medium, y: 0, width: Icon.standard.rawValue, height: fieldHeight))

        let footerTop = bounds.height - footerHeight
        MessagesInk.line.setFill()
        NSRect(x: 0, y: footerTop, width: bounds.width, height: Opal.line).fill()

        let hints = TypeRole.keys.words("↑↓ Move  ·  ↵ Open  ·  Esc Close", MessagesInk.soft)
        let hintsSize = hints.size()
        let hintsX = bounds.width - Opal.Space.medium - ceil(hintsSize.width)
        let hintsY = footerTop + ((footerHeight - TypeRole.keys.line) / 2).rounded()
        hints.draw(in: NSRect(x: hintsX, y: hintsY, width: ceil(hintsSize.width), height: TypeRole.keys.line))

        let leftWidth = max(hintsX - Opal.Space.medium * 2, 0)
        let leftY = footerTop + ((footerHeight - TypeRole.time.line) / 2).rounded()
        TypeRole.time.words(footerLeft, MessagesInk.soft, cut: .byTruncatingTail)
            .draw(in: NSRect(x: Opal.Space.medium, y: leftY, width: leftWidth, height: TypeRole.time.line))
    }
}

final class JumpBoxView: QuietView, NSTextFieldDelegate {
    enum Mode {
        case jump, search
    }

    static let maxWidth: CGFloat = Opal.Space.block * 18
    static let fieldHeight: CGFloat = Opal.Space.section
    private static let footerHeight: CGFloat = Opal.Space.block
    static let debounceSeconds: TimeInterval = 0.25

    var onOpen: ((JumpItem) -> Void)?
    var onClose: (() -> Void)?
    var onFind: ((String) -> Void)?
    let field = NSTextField()
    let scroll = QuietScrollView()
    private let cardChrome = JumpBoxCardView()
    private let listView = CommandMenuListView()

    private(set) var mode = Mode.jump
    private(set) var items: [JumpItem] = []
    private(set) var highlighted = 0
    private(set) var hasMore = false
    private struct StaticListsStamp: Equatable {
        struct Thread: Equatable {
            var title: String
            var home: ChannelID?
            var latestAt: Date
        }

        var threads: [String: Thread]
        var kittens: [JumpItem]
    }

    private var book: ChannelBook?
    private var staticListsStamp: StaticListsStamp?
    private var cachedPlaces: [JumpItem.Indexed] = []
    private var cachedKittens: [JumpItem.Indexed] = []
    private var cachedThreads: [JumpItem.Indexed] = []
    private var asking: Timer?
    private var hasAskedT3 = false
    var plainWords = PlainWords()
    private var listHeight: CGFloat = Opal.Space.section

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        addSubview(cardChrome)

        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = TypeRole.said.font
        field.delegate = self
        addSubview(field)

        scroll.documentView = listView
        addSubview(scroll)

        listView.onHighlight = { [weak self] index in
            guard let self, self.items.indices.contains(index) else { return }
            self.highlighted = index
            self.listView.highlighted = index
        }
        listView.onPick = { [weak self] index in
            guard let self, self.items.indices.contains(index) else { return }
            self.highlighted = index
            self.listView.highlighted = index
            self.open()
        }

        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(CatWords.jumpTitle)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = MessagesInk.sidebar.withAlphaComponent(0.55).cgColor
    }

    var query: String {
        get { field.stringValue }
        set {
            field.stringValue = newValue
            search()
        }
    }

    func show(_ book: ChannelBook, mode: Mode = .jump) {
        self.book = book
        cacheStaticLists(for: book)
        self.mode = mode
        field.font = TypeRole.said.font
        field.textColor = MessagesInk.text
        field.placeholderAttributedString = TypeRole.said.placeholder("Jump to a kitten, thread, or search messages…")
        setAccessibilityLabel(CatWords.jumpTitle)
        listView.resetPointerTracking()
        search()
    }

    func readAhead(_ book: ChannelBook) {
        plainWords.readAhead(book)
    }

    func update(_ book: ChannelBook) {
        let current = items.indices.contains(highlighted) ? items[highlighted] : nil
        self.book = book
        cacheStaticLists(for: book)
        refilter()
        if let current, let index = items.firstIndex(where: { $0.action == current.action && $0.found?.message.id == current.found?.message.id }) {
            highlighted = index
            listView.highlighted = index
        } else {
            scrollToTop()
        }
    }

    private func cacheStaticLists(for book: ChannelBook) {
        var threads: [String: StaticListsStamp.Thread] = [:]
        threads.reserveCapacity(book.threads.count)
        for thread in book.threads.values where !thread.isStarting {
            threads[thread.id] = StaticListsStamp.Thread(
                title: book.title(ofThread: thread.id),
                home: book.home(ofThread: thread.id),
                latestAt: thread.latest.at
            )
        }
        let stamp = StaticListsStamp(threads: threads, kittens: JumpItem.kittens(in: book))
        guard stamp != staticListsStamp else { return }
        staticListsStamp = stamp
        cachedPlaces = JumpItem.places(in: book).map(JumpItem.Indexed.init)
        cachedKittens = stamp.kittens.map(JumpItem.Indexed.init)
        cachedThreads = JumpItem.threads(in: book).map(JumpItem.Indexed.init)
    }

    private func search() {
        refilter()
        scrollToTop()
        askSoon()
    }

    private func scrollToTop() {
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private func refilter() {
        guard let book else { return }
        let grouped = JumpItem.grouped(
            query,
            in: book,
            now: Date(),
            reading: plainWords,
            places: cachedPlaces,
            kittens: cachedKittens,
            threads: cachedThreads
        )
        items = grouped.items
        hasMore = grouped.hasMoreMessages
        highlighted = 0
        listView.items = items
        listView.highlighted = 0
        listView.emptyText = nothing
        cardChrome.footerLeft = footerLeft
        needsLayout = true
        listView.needsDisplay = true
    }

    var isPendingServerSearch: Bool { asking != nil }

    private func askSoon() {
        asking?.invalidate()
        asking = nil
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard words.count >= 2 else {
            if hasAskedT3 {
                hasAskedT3 = false
                onFind?("")
            }
            return
        }
        let timer = Timer(timeInterval: Self.debounceSeconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.isHidden else { return }
                self.hasAskedT3 = true
                self.onFind?(words)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        asking = timer
    }

    var saysItsLookingInT3: Bool { cardChrome.footerLeft == CatWords.searchingT3 }

    private var nothing: String {
        if book?.searchingT3 != nil { return CatWords.searchingT3 }
        return CatWords.jumpNothing
    }

    private var footerLeft: String {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if book?.searchingT3 != nil { return CatWords.searchingT3 }
        if trimmed.count == 1 { return "Type 2+ characters to search messages" }
        if hasMore { return CatWords.searchMore(items.filter { $0.group == .messages }.count) }
        return "Places, kittens, threads, and messages"
    }

    func move(by step: Int) {
        guard !items.isEmpty else { return }
        let count = items.count
        highlighted = ((highlighted + step) % count + count) % count
        listView.highlighted = highlighted
        scrollHighlightedIntoView()
    }

    func jumpToEdge(first: Bool) {
        guard !items.isEmpty else { return }
        highlighted = first ? 0 : items.count - 1
        listView.highlighted = highlighted
        scrollHighlightedIntoView()
    }

    private func scrollHighlightedIntoView() {
        guard let rect = listView.rect(for: highlighted) else { return }
        listView.scrollToVisible(rect.insetBy(dx: 0, dy: -Opal.Space.small))
    }

    func open() {
        guard items.indices.contains(highlighted) else { return NSSound.beep() }
        onOpen?(items[highlighted])
    }

    func rowPoint(for index: Int) -> NSPoint? {
        layoutSubtreeIfNeeded()
        guard let rect = listView.rect(for: index) else { return nil }
        return listView.convert(NSPoint(x: rect.midX, y: rect.midY), to: self)
    }

    var card: NSRect {
        let width = min(Self.maxWidth, max(bounds.width - Opal.Space.roomy * 2, Opal.Space.block * 10))
        let top = floor(bounds.height * 0.12)
        let maxHeight = max(floor(bounds.height * 0.76), Self.fieldHeight + Self.footerHeight + Opal.Space.section)
        let desiredHeight = Self.fieldHeight + listHeight + Self.footerHeight
        let height = min(desiredHeight, maxHeight)
        return NSRect(x: ((bounds.width - width) / 2).rounded(), y: top, width: width, height: height)
    }

    private static let glassRoom = Icon.standard.rawValue + Opal.Space.small

    override func layout() {
        super.layout()
        let width = min(Self.maxWidth, max(bounds.width - Opal.Space.roomy * 2, Opal.Space.block * 10))
        listHeight = listView.rebuild(width: width)
        let card = card
        if cardChrome.frame != card { cardChrome.frame = card }
        let line = ceil(TypeRole.said.line)
        let fieldFrame = NSRect(
            x: card.minX + Opal.Space.medium + Self.glassRoom - NSTextField.sidePad,
            y: card.minY + ((Self.fieldHeight - line) / 2).rounded(),
            width: card.width - Opal.Space.medium * 2 - Self.glassRoom + NSTextField.sidePad * 2,
            height: line
        )
        if field.frame != fieldFrame { field.frame = fieldFrame }
        let scrollHeight = max(card.height - Self.fieldHeight - Self.footerHeight, 0)
        let scrollFrame = NSRect(x: card.minX, y: card.minY + Self.fieldHeight, width: card.width, height: scrollHeight)
        if scroll.frame != scrollFrame { scroll.frame = scrollFrame }
        let listFrame = NSRect(x: 0, y: 0, width: card.width, height: max(listHeight, scrollHeight))
        if listView.frame != listFrame { listView.frame = listFrame }
    }

    func controlTextDidChange(_ notification: Notification) {
        search()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveUp(_:)): move(by: -1)
        case #selector(NSResponder.moveDown(_:)): move(by: 1)
        case #selector(NSResponder.moveToBeginningOfDocument(_:)), #selector(NSResponder.scrollToBeginningOfDocument(_:)):
            jumpToEdge(first: true)
        case #selector(NSResponder.moveToEndOfDocument(_:)), #selector(NSResponder.scrollToEndOfDocument(_:)):
            jumpToEdge(first: false)
        case #selector(NSResponder.insertNewline(_:)): open()
        case #selector(NSResponder.cancelOperation(_:)): onClose?()
        default: return false
        }
        return true
    }

    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard !card.contains(point) else { return }
        onClose?()
    }
}

final class CheatsheetView: QuietView {
    private static let width: CGFloat = 460
    private static let side = Opal.Space.roomy
    private static var top: CGFloat { Opal.Space.large + TypeRole.title.line + Opal.Space.small }
    private static var rowHeight: CGFloat { TypeRole.body.line + Opal.Space.snug }
    private static var headingHeight: CGFloat { TypeRole.label.line + Opal.Space.large }

    var onClose: (() -> Void)?
    private let close = MessageToolbar.button(CatWords.closeThread, symbol: "xmark")

    override init(frame: NSRect) {
        super.init(frame: frame)
        close.onPress = { [weak self] in self?.onClose?() }
        addSubview(close)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(CatWords.shortcutGroups.flatMap { group in [group.title] + group.rows.map { "\($0.keys), \($0.does)" } }.joined(separator: ". "))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private typealias Groups = ArraySlice<(title: String, rows: [(keys: String, does: String)])>

    private static func height(of groups: Groups) -> CGFloat {
        top + CGFloat(groups.count) * headingHeight + CGFloat(groups.reduce(0) { $0 + $1.rows.count }) * rowHeight + Opal.Space.large
    }

    private var columns: [Groups] {
        let groups = CatWords.shortcutGroups[...]
        return Self.height(of: groups) + Opal.Space.row <= bounds.height ? [groups] : [groups.prefix(1), groups.dropFirst()]
    }

    var card: NSRect {
        let columns = columns
        let height = columns.map(Self.height).max() ?? 0
        let width = min(Self.width * CGFloat(columns.count), bounds.width - Opal.Space.roomy * 2)
        return NSRect(x: (bounds.width - width) / 2, y: max((bounds.height - height) / 2, Opal.Space.roomy), width: width, height: height)
    }

    override func layout() {
        super.layout()
        close.frame.origin = NSPoint(x: card.maxX - close.frame.width - Opal.Space.medium, y: card.minY + Opal.Space.medium)
    }

    override func mouseUp(with event: NSEvent) {
        if !card.contains(convert(event.locationInWindow, from: nil)) { onClose?() }
    }

    override func draw(_ dirtyRect: NSRect) {
        MessagesInk.sidebar.withAlphaComponent(0.55).setFill()
        bounds.fill(using: .sourceOver)
        let card = card
        Opal.floating(card)

        TypeRole.title.words(CatWords.shortcutsTitle, MessagesInk.strong).draw(at: NSPoint(x: card.minX + Self.side, y: card.minY + Opal.Space.large))
        let columns = columns
        let columnWidth = card.width / CGFloat(columns.count)
        for (index, column) in columns.enumerated() {
            let left = card.minX + CGFloat(index) * columnWidth
            var y = card.minY + Self.top
            for group in column {
                TypeRole.label.words(group.title, MessagesInk.labelColor).draw(at: NSPoint(x: left + Self.side, y: y + Self.headingHeight - TypeRole.label.line - Opal.Space.snug))
                y += Self.headingHeight
                for row in group.rows {
                    TypeRole.body.words(row.does, MessagesInk.text).draw(at: NSPoint(x: left + Self.side, y: y + (Self.rowHeight - TypeRole.body.line) / 2))
                    let keys = TypeRole.keys.words(row.keys, MessagesInk.soft)
                    keys.draw(at: NSPoint(x: left + columnWidth - Self.side - ceil(keys.size().width), y: y + (Self.rowHeight - TypeRole.keys.line) / 2))
                    y += Self.rowHeight
                }
            }
        }
    }
}

extension ChannelsView {
    @discardableResult
    func perform(_ shortcut: MessagesShortcut) -> Bool {
        guard let book else { return false }
        switch shortcut {
        case .jump, .search, .cheatsheet, .escape, .close, .settings: break
        default:
            if isSettingsOpen { closeSettings() }
            hideOverlays()
        }
        switch shortcut {
        case .previousThread: return step(thread: -1, in: book)
        case .nextThread: return step(thread: 1, in: book)
        case .previousPlace: return step(place: -1, in: book)
        case .nextPlace: return step(place: 1, in: book)
        case .previousUnread: return step(unread: -1, in: book)
        case .nextUnread: return step(unread: 1, in: book)
        case .markAllRead:
            markAllRead()
            return true
        case .back: return travel(-1, in: book)
        case .forward: return travel(1, in: book)
        case .place(let number):
            let places = ChannelSidebarItem.places(in: book)
            guard places.indices.contains(number - 1) else { return false }
            select(ChannelSelection(places[number - 1]))
            return true
        case .jump:
            toggleBox(.jump, book)
            return true
        case .search:
            toggleBox(.search, book)
            return true
        case .escape:
            if let previewPane = loadedThreadPane, !previewPane.isHidden, previewPane.filePreview != nil {
                previewPane.dismissFilePreview()
            } else if let previewPane = loadedPane, !previewPane.isHidden, previewPane.filePreview != nil {
                previewPane.dismissFilePreview()
            } else if let boxPane = loadedThreadPane, !boxPane.isHidden, boxPane.lightbox != nil {
                boxPane.dismissLightbox()
            } else if let boxPane = loadedPane, !boxPane.isHidden, boxPane.lightbox != nil {
                boxPane.dismissLightbox()
            } else if answerDialog != nil {
                dismissAnswerDialog()
            } else if isAccountMenuOpen {
                dismissAccountMenu()
            } else if isSheetOpen {
                setSheetOpen(false)
            } else if isJumpBoxOpen {
                closeJump()
            } else if isCheatsheetOpen {
                hideCheatsheet()
            } else if isBacklogSheetOpen {
                hideBacklogSheet()
            } else if isSettingsOpen {
                closeSettings()
            } else if selection.thread != nil, dismissNoticeInThread() {
                return true
            } else if selection.thread != nil {
                closeThread()
            } else {
                return onUnhandledEscape?() ?? false
            }
            return true
        case .threads:
            select(.threads)
            return true
        case .activity:
            select(.activity)
            return true
        case .toggleSidebar:
            toggleSidebar()
            return true
        case .compose:
            if let p = loadedThreadPane, !p.isHidden, p.composer.target != nil {
                p.focusComposer()
                return true
            }
            if let p = loadedShadesPage, !p.isHidden, p.composer.target != nil {
                p.focusComposer()
                return true
            }
            if let p = loadedKittenPage, !p.isHidden, p.composer.target != nil {
                p.focusComposer()
                return true
            }
            if let p = loadedPane, !p.isHidden, p.composer.target != nil {
                p.focusComposer()
                return true
            }
            return false
        case .close:
            onCloseWindow?()
            return true
        case .cheatsheet:
            closeJump()
            hideBacklogSheet()
            let sheet = cheatsheet
            if sheet.isHidden {
                sheet.frame = bounds
                Motion.show(sheet, .appearing)
            } else {
                Motion.hide(sheet, .appearing)
            }
            return true
        case .settings:
            if isSettingsOpen {
                closeSettings()
            } else {
                onSettings?()
            }
            return true
        }
    }

    private func dismissNoticeInThread() -> Bool {
        guard let pane = loadedThreadPane, !pane.isHidden else { return false }
        if let typing = window?.firstResponder as? NSTextView, typing.isEditable { return false }
        return pane.dismissNewestFailure()
    }

    func threadOrder(in book: ChannelBook) -> [String] {
        switch selection.place {
        case .channel(let id):
            return book.threads(in: id)
        case .threads:
            return book.yours.map(\.id)
        case .activity:
            return ChannelRows.activityThreads(in: book, answered: sharedPartAnswerCounts)
        }
    }

    private func step(thread step: Int, in book: ChannelBook) -> Bool {
        let order = threadOrder(in: book)
        guard !order.isEmpty else { return false }
        let target: Int
        if let open = selection.thread, let index = order.firstIndex(of: open) {
            target = index + step
            guard order.indices.contains(target) else { return true }
        } else {
            target = selection.channelID == nil ? 0 : order.count - 1
        }
        open(thread: order[target])
        return true
    }

    private func step(place step: Int, in book: ChannelBook) -> Bool {
        let places = ChannelSidebarItem.places(in: book)
        let index = places.firstIndex(of: selection.place) ?? 0
        let target = min(max(index + step, 0), places.count - 1)
        if target != index { select(ChannelSelection(places[target])) }
        return true
    }

    private func step(unread step: Int, in book: ChannelBook) -> Bool {
        let items = ChannelSidebarItem.groups(in: book).flatMap(\.items)
        let index = items.firstIndex { $0.place == selection.place } ?? 0
        for offset in 1..<max(items.count, 1) {
            let item = items[((index + step * offset) % items.count + items.count) % items.count]
            guard item.place.channelID != nil, item.isUnread || item.badge > 0 else { continue }
            select(ChannelSelection(item.place))
            return true
        }
        return true
    }

    private func travel(_ step: Int, in book: ChannelBook) -> Bool {
        let target = historyIndex + step
        guard history.indices.contains(target) else { return true }
        var selection = history[target]
        if let thread = selection.thread, let started = book.started[thread] { selection.thread = started }
        historyIndex = target
        isTravelling = true
        select(selection)
        isTravelling = false
        return true
    }

    private func toggleBox(_ mode: JumpBoxView.Mode, _ book: ChannelBook) {
        if !isJumpBoxOpen {
            openJump(book, mode: mode)
        } else {
            closeJump()
        }
    }

    private func openJump(_ book: ChannelBook, mode: JumpBoxView.Mode) {
        if isSheetOpen { setSheetOpen(false) }
        dismissAccountMenu()
        dismissAnswerDialog()
        hideCheatsheet()
        hideBacklogSheet()
        let box = jumpBox
        box.frame = bounds
        box.field.stringValue = ""
        box.isHidden = false
        box.show(book, mode: mode)
        box.layoutSubtreeIfNeeded()
        window?.makeFirstResponder(box.field)
    }

    func closeJump() {
        guard isJumpBoxOpen else { return }
        let box = jumpBox
        box.isHidden = true
        if let responder = window?.firstResponder as? NSView, responder.isDescendant(of: box) { window?.makeFirstResponder(nil) }
    }

    func jumped(to item: JumpItem) {
        closeJump()
        switch item.action {
        case .settings:
            onSettings?()
        case .newThread:
            if isSettingsOpen { closeSettings() }
            startNewThread(in: selection.channelID ?? .shades)
        case .select(let selection):
            if isSettingsOpen { closeSettings() }
            if let thread = selection.thread {
                open(thread: thread, from: selection.place)
            } else {
                select(selection)
            }
            guard let message = item.found?.message else { return }
            if selection.thread != nil {
                threadPane.reveal(message.id)
            } else if selection.channelID == .shades {
                shadesPage.reveal(route: message.exchangeID)
            }
        }
    }

    func hideOverlays() {
        loadedThreadPane?.dismissFilePreview(restoreFocus: false)
        loadedPane?.dismissFilePreview(restoreFocus: false)
        dismissAnswerDialog()
        closeJump()
        hideCheatsheet()
        hideBacklogSheet()
    }
}
