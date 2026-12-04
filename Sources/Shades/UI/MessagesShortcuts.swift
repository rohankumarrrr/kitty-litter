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
    var title: String
    var detail: String?
    var selection: ChannelSelection
    var found: FoundMessage?
}

extension JumpItem {
    static let limit = 8

    init(_ found: FoundMessage, in book: ChannelBook, now: Date, threadTitle: ((String) -> String)? = nil) {
        let channel = (found.selection.thread.flatMap(book.home(ofThread:)) ?? found.selection.channelID).map(book.name(of:))
        let thread = found.selection.thread.map(threadTitle ?? book.title(ofThread:))
        let place = [thread, channel].compactMap { $0 }.filter { !$0.isEmpty }
        self.init(title: book.name(of: found.message.speaker), detail: (place + [CatWords.age(of: found.message.at, now: now)]).joined(separator: " · "), selection: found.selection, found: found)
    }

    static func all(in book: ChannelBook) -> [JumpItem] {
        let places = ChannelSidebarItem.groups(in: book).flatMap(\.items).map { item in
            JumpItem(title: item.title, detail: nil, selection: ChannelSelection(item.place))
        }
        let threads = book.threads.values
            .filter { !$0.isStarting }
            .sorted { ($0.latest.at, $0.id) > ($1.latest.at, $1.id) }
            .map { thread in
                let home = book.home(ofThread: thread.id)
                let place: ChannelPlace = home.map(ChannelPlace.channel) ?? .activity
                return JumpItem(title: book.title(ofThread: thread.id), detail: home.map(book.name(of:)) ?? CatWords.activityTitle, selection: .thread(thread.id, in: place))
            }
        return places + threads
    }

    static func matching(_ query: String, in book: ChannelBook) -> [JumpItem] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        let all = all(in: book)
        guard !words.isEmpty else { return Array(all.prefix(limit)) }
        let typed = query.trimmingCharacters(in: .whitespaces).lowercased()
        let found = all.enumerated().compactMap { index, item -> (rank: Int, index: Int, item: JumpItem)? in
            let title = item.title.lowercased()
            let named = title + " " + (item.detail?.lowercased() ?? "")
            guard words.allSatisfy(named.contains) else { return nil }
            let bare = title.hasPrefix("#") ? String(title.dropFirst()) : title
            let rank = bare.hasPrefix(typed) || title.hasPrefix(typed) ? 0 : title.split(separator: " ").contains { $0.hasPrefix(words[0]) } ? 1 : 2
            return (rank, index, item)
        }
        return found.sorted { ($0.rank, $0.index) < ($1.rank, $1.index) }.prefix(limit).map(\.item)
    }
}

final class JumpBoxView: QuietView, NSTextFieldDelegate {
    enum Mode {
        case jump, search
    }

    private static let width: CGFloat = 520
    static let top: CGFloat = 70
    static var fieldHeight: CGFloat { TypeRole.said.line + Opal.Space.row }
    private static var footerHeight: CGFloat { TypeRole.caption.line + Opal.Space.cozy }
    private static let inset = Opal.Space.snug
    private static let side = Opal.Space.large
    private static let askAfter: TimeInterval = 0.35

    var onOpen: ((JumpItem) -> Void)?
    var onClose: (() -> Void)?
    var onFind: ((String) -> Void)?
    let field = NSTextField()
    private(set) var mode = Mode.jump
    private(set) var items: [JumpItem] = []
    private(set) var highlighted = 0
    private(set) var hasMore = false
    private var book: ChannelBook?
    private var asking: Timer?
    private let plainWords = PlainWords()

    var rowHeight: CGFloat { TypeRole.name.line + (mode == .search ? Opal.Space.hair + TypeRole.body.line : 0) + Opal.Space.small * 2 }

    override init(frame: NSRect) {
        super.init(frame: frame)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = TypeRole.said.font
        field.delegate = self
        addSubview(field)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(CatWords.jumpTitle)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var query: String {
        get { field.stringValue }
        set {
            field.stringValue = newValue
            refilter()
            askSoon()
        }
    }

    func show(_ book: ChannelBook, mode: Mode = .jump) {
        self.book = book
        self.mode = mode
        field.font = TypeRole.said.font
        field.textColor = MessagesInk.text
        let placeholder = mode == .search ? CatWords.searchPlaceholder : CatWords.jumpPlaceholder
        field.placeholderAttributedString = TypeRole.said.placeholder(placeholder)
        setAccessibilityLabel(mode == .search ? CatWords.searchTitle : CatWords.jumpTitle)
        refilter()
        askSoon()
    }

    func readAhead(_ book: ChannelBook) {
        plainWords.readAhead(book)
    }

    func update(_ book: ChannelBook) {
        let current = items.indices.contains(highlighted) ? items[highlighted] : nil
        self.book = book
        refilter()
        if let current, let index = items.firstIndex(where: { $0.selection == current.selection && $0.found?.message.id == current.found?.message.id }) {
            highlighted = index
        }
    }

    private func refilter() {
        guard let book else { return }
        switch mode {
        case .jump:
            items = JumpItem.matching(query, in: book)
            hasMore = false
        case .search:
            let now = Date()
            let (found, more) = MessageSearch.find(query, in: book, limit: searchLimit, reading: plainWords)
            items = found.map { JumpItem($0, in: book, now: now) }
            hasMore = more
        }
        highlighted = 0
        needsLayout = true
        needsDisplay = true
    }

    private var searchLimit: Int {
        min(max(Int((bounds.height - 160) / rowHeight), 3), JumpItem.limit)
    }

    private func askSoon() {
        asking?.invalidate()
        asking = nil
        guard mode == .search else { return }
        let words = query
        let timer = Timer(timeInterval: Self.askAfter, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.isHidden else { return }
                self.onFind?(words)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        asking = timer
    }

    private var nothing: String {
        guard mode == .search else { return CatWords.jumpNothing }
        if MessageSearch.words(in: query).isEmpty { return CatWords.searchHint }
        return book?.searchingT3 != nil ? CatWords.searchingT3 : CatWords.searchNothing
    }

    private var footer: String? {
        guard mode == .search, !items.isEmpty else { return nil }
        if book?.searchingT3 != nil { return CatWords.searchingT3 }
        return hasMore ? CatWords.searchMore(items.count) : nil
    }

    func move(by step: Int) {
        guard !items.isEmpty else { return }
        highlighted = min(max(highlighted + step, 0), items.count - 1)
        needsDisplay = true
    }

    func open() {
        guard items.indices.contains(highlighted) else { return NSSound.beep() }
        onOpen?(items[highlighted])
    }

    private var card: NSRect {
        let width = min(Self.width, bounds.width - Opal.Space.roomy * 2)
        let height = Self.fieldHeight + CGFloat(max(items.count, 1)) * rowHeight + Self.inset * 2 + (footer == nil ? 0 : Self.footerHeight)
        return NSRect(x: (bounds.width - width) / 2, y: Self.top, width: width, height: height)
    }

    private static let glassRoom = Icon.standard.rawValue + Opal.Space.small

    override func layout() {
        super.layout()
        let card = card
        let line = ceil(TypeRole.said.line)
        field.frame = NSRect(x: card.minX + Self.side + Self.glassRoom - NSTextField.sidePad, y: card.minY + ((Self.fieldHeight - line) / 2).rounded(), width: card.width - Self.side * 2 - Self.glassRoom + NSTextField.sidePad * 2, height: line)
    }

    func controlTextDidChange(_ notification: Notification) {
        refilter()
        askSoon()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveUp(_:)): move(by: -1)
        case #selector(NSResponder.moveDown(_:)): move(by: 1)
        case #selector(NSResponder.insertNewline(_:)): open()
        case #selector(NSResponder.cancelOperation(_:)): onClose?()
        default: return false
        }
        return true
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let card = card
        guard card.contains(point) else { return onClose?() ?? () }
        let row = Int((point.y - card.minY - Self.fieldHeight - Self.inset) / rowHeight)
        guard point.y > card.minY + Self.fieldHeight + Self.inset, items.indices.contains(row) else { return }
        highlighted = row
        open()
    }

    override func draw(_ dirtyRect: NSRect) {
        MessagesInk.sidebar.withAlphaComponent(0.55).setFill()
        bounds.fill(using: .sourceOver)
        let card = card
        Opal.floating(card)
        MessagesInk.line.setFill()
        NSRect(x: card.minX, y: card.minY + Self.fieldHeight, width: card.width, height: Opal.line).fill()
        Icon.standard.draw("magnifyingglass", MessagesInk.soft, in: NSRect(x: card.minX + Self.side, y: card.minY, width: Icon.standard.rawValue, height: Self.fieldHeight))

        let top = card.minY + Self.fieldHeight + Self.inset
        guard !items.isEmpty else {
            TypeRole.body.words(nothing, MessagesInk.soft).draw(at: NSPoint(x: card.minX + Self.side, y: top + Opal.Space.small))
            return
        }
        for (index, item) in items.enumerated() {
            let row = NSRect(x: card.minX + Self.inset, y: top + CGFloat(index) * rowHeight, width: card.width - Self.inset * 2, height: rowHeight)
            if index == highlighted {
                MessagesInk.press.setFill()
                NSBezierPath(row, .control).fill()
            }
            let detail = item.detail.map { "   \($0)" } ?? ""
            let line = TypeRole.name.line([(item.title, .name, MessagesInk.text), (detail, .caption, MessagesInk.soft)])
            let words = NSRect(x: card.minX + Self.side, y: row.minY + Opal.Space.small, width: card.width - Self.side * 2, height: TypeRole.name.line)
            line.draw(in: words)
            guard let found = item.found else { continue }
            let snippet = NSMutableAttributedString(attributedString: TypeRole.body.words(found.snippet, MessagesInk.soft, cut: .byTruncatingTail))
            for mark in found.marks where NSMaxRange(mark) <= snippet.length {
                snippet.addAttributes([.font: TypeRole.body.strong.font, .foregroundColor: MessagesInk.text], range: mark)
            }
            snippet.draw(in: NSRect(x: words.minX, y: words.maxY + Opal.Space.hair, width: words.width, height: TypeRole.body.line))
        }
        if let footer {
            TypeRole.time.words(footer, MessagesInk.soft).draw(at: NSPoint(x: card.minX + Self.side, y: card.maxY - Self.footerHeight))
        }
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
        default: hideOverlays()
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
            if answerDialog != nil {
                dismissAnswerDialog()
            } else if isAccountMenuOpen {
                dismissAccountMenu()
            } else if isSheetOpen {
                setSheetOpen(false)
            } else if !jumpBox.isHidden {
                closeJump()
            } else if !cheatsheet.isHidden {
                cheatsheet.isHidden = true
            } else if !backlogSheet.isHidden {
                backlogSheet.isHidden = true
            } else if selection.thread != nil {
                closeThread()
            } else {
                return false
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
            if !threadPane.isHidden, threadPane.composer.target != nil {
                threadPane.focusComposer()
                return true
            }
            if !kittenPage.isHidden, kittenPage.composer.target != nil {
                kittenPage.focusComposer()
                return true
            }
            if !pane.isHidden, pane.composer.target != nil {
                pane.focusComposer()
                return true
            }
            return false
        case .close:
            onCloseWindow?()
            return true
        case .cheatsheet:
            closeJump()
            backlogSheet.isHidden = true
            if cheatsheet.isHidden {
                cheatsheet.frame = bounds
                Motion.show(cheatsheet, .appearing)
            } else {
                Motion.hide(cheatsheet, .appearing)
            }
            return true
        case .settings:
            onSettings?()
            return true
        }
    }

    func threadOrder(in book: ChannelBook) -> [String] {
        switch selection.place {
        case .channel(let id):
            return book.threads(in: id)
        case .threads:
            return book.yours.map(\.id)
        case .activity:
            return ChannelRows.activityThreads(in: book, answered: pane.parts.answers.mapValues(\.count))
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
        if jumpBox.isHidden {
            openJump(book, mode: mode)
        } else if jumpBox.mode == mode {
            closeJump()
        } else {
            jumpBox.show(book, mode: mode)
        }
    }

    private func openJump(_ book: ChannelBook, mode: JumpBoxView.Mode) {
        cheatsheet.isHidden = true
        backlogSheet.isHidden = true
        jumpBox.frame = bounds
        jumpBox.field.stringValue = ""
        jumpBox.show(book, mode: mode)
        jumpBox.isHidden = false
        window?.makeFirstResponder(jumpBox.field)
    }

    func closeJump() {
        guard !jumpBox.isHidden else { return }
        jumpBox.isHidden = true
        if let responder = window?.firstResponder as? NSView, responder.isDescendant(of: jumpBox) { window?.makeFirstResponder(nil) }
    }

    func jumped(to item: JumpItem) {
        closeJump()
        let selection = item.selection
        if let thread = selection.thread {
            open(thread: thread, from: selection.place)
        } else {
            select(selection)
        }
        guard let message = item.found?.message.id else { return }
        (selection.thread == nil ? pane : threadPane).reveal(message)
    }

    private func hideOverlays() {
        dismissAnswerDialog()
        closeJump()
        cheatsheet.isHidden = true
        backlogSheet.isHidden = true
    }
}
