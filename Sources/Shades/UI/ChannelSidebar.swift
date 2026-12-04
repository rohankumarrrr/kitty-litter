import AppKit
import ShadesCore

struct ChannelSidebarItem: Equatable {
    enum Icon: Equatable {
        case activity
        case threads
        case kitten(KittenStatus)
        case shades
    }

    var place: ChannelPlace
    var title: String
    var icon: Icon
    var badge = 0
    var unread = 0
    var isUnread: Bool { unread > 0 }

    static func groups(in book: ChannelBook) -> [(heading: String?, items: [ChannelSidebarItem])] {
        let activity = ChannelSidebarItem(place: .activity, title: CatWords.activityTitle, icon: .activity, badge: book.waiting.count)
        let threads = ChannelSidebarItem(place: .threads, title: CatWords.threadsTitle, icon: .threads, unread: book.unreadThreads(in: .threads).count)
        let shades = ChannelSidebarItem(place: .channel(.shades), title: CatWords.shades, icon: .shades, unread: book.unreadThreads(in: .channel(.shades)).count)
        let kittens = book.statuses.filter { !$0.kitten.planned }.map { status in
            let id = ChannelID.of(status.kitten)
            return ChannelSidebarItem(place: .channel(id), title: book.name(of: id), icon: .kitten(status), badge: book.badge(of: id), unread: book.unreadThreads(in: .channel(id)).count)
        }
        return [(nil, [activity, threads]), (CatWords.kittensHeading, [shades] + kittens)]
    }

    static func places(in book: ChannelBook) -> [ChannelPlace] {
        groups(in: book).flatMap(\.items).map(\.place)
    }
}

final class ChannelSidebar: QuietView {
    static let width: CGFloat = 220
    private static let top: CGFloat = 38
    private static var rowHeight: CGFloat { TypeRole.body.line + Opal.Space.medium }
    private static var headingHeight: CGFloat { TypeRole.label.line + Opal.Space.large }
    private static let footerHeight: CGFloat = 68

    var onSelect: ((ChannelPlace) -> Void)?
    var onMarkRead: ((ChannelPlace) -> Void)?
    var onMarkAllRead: (() -> Void)?
    var onShortcuts: (() -> Void)?
    var onSettings: (() -> Void)?
    var onDoNotDisturb: (() -> Void)?
    private(set) var rows: [ChannelSidebarRow] = []
    let shortcutsButton = QuietButton(CatWords.shortcutsButton, style: .text)
    let settingsButton = QuietButton(CatWords.settingsButton, style: .text)
    let quietButton = QuietButton(CatWords.doNotDisturb, style: .text)
    let quietOnButton = QuietButton(CatWords.doNotDisturbOn, style: .plain)

    var focus: String? {
        didSet {
            guard focus != oldValue else { return }
            focusLine.text = focus
            needsLayout = true
        }
    }
    let focusLine = FocusLine()

    private let scroll = QuietScrollView()
    private let list = QuietView()
    private var shownGroups: [[ChannelSidebarItem]] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        scroll.documentView = list
        addSubview(focusLine)
        addSubview(scroll)
        addSubview(shortcutsButton)
        addSubview(settingsButton)
        addSubview(quietButton)
        addSubview(quietOnButton)
        quietOnButton.isHidden = true
        quietButton.setAccessibilityRole(.checkBox)
        quietButton.setAccessibilityValue(0)
        quietOnButton.setAccessibilityRole(.checkBox)
        quietOnButton.setAccessibilityValue(1)
        quietButton.onPress = { [weak self] in self?.onDoNotDisturb?() }
        quietOnButton.onPress = { [weak self] in self?.onDoNotDisturb?() }
        shortcutsButton.onPress = { [weak self] in self?.onShortcuts?() }
        settingsButton.onPress = { [weak self] in self?.onSettings?() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func row(for place: ChannelPlace) -> ChannelSidebarRow? {
        rows.first { $0.item.place == place }
    }

    func show(_ book: ChannelBook, selection: ChannelPlace) {
        let groups = ChannelSidebarItem.groups(in: book)
        if groups.map(\.items) != shownGroups { rebuild(groups) }
        rows.forEach { $0.isSelected = $0.item.place == selection }
        quietButton.isHidden = book.waiting.doNotDisturb
        quietOnButton.isHidden = !book.waiting.doNotDisturb
    }

    func restyle() {
        shownGroups = []
        focusLine.needsDisplay = true
        needsLayout = true
        needsDisplay = true
    }

    func motionChanged() {
        rows.forEach { $0.motionChanged() }
    }

    private func rebuild(_ groups: [(heading: String?, items: [ChannelSidebarItem])]) {
        shownGroups = groups.map(\.items)
        list.subviews.forEach { $0.removeFromSuperview() }
        rows = []
        var y: CGFloat = 0
        let count = groups.reduce(0) { $0 + $1.items.count }
        let anyUnread = groups.contains { $0.items.contains(where: \.isUnread) }
        for group in groups {
            if let heading = group.heading {
                y += addHeading(heading, at: y)
            }
            for item in group.items {
                let row = ChannelSidebarRow(item: item, light: .drifting(rows.count, of: count))
                row.onPress = { [weak self] in self?.onSelect?(item.place) }
                row.onMarkRead = { [weak self] in self?.onMarkRead?(item.place) }
                if anyUnread { row.onMarkAllRead = { [weak self] in self?.onMarkAllRead?() } }
                row.frame = NSRect(x: Opal.Space.small, y: y, width: bounds.width - Opal.Space.small * 2, height: Self.rowHeight)
                list.addSubview(row)
                rows.append(row)
                y += Self.rowHeight
            }
        }
        list.frame = NSRect(x: 0, y: 0, width: bounds.width, height: y + Opal.Space.medium)
    }

    private func addHeading(_ text: String, at y: CGFloat) -> CGFloat {
        let label = NSTextField(labelWithAttributedString: TypeRole.label.words(text, MessagesInk.labelColor))
        label.sizeToFit()
        label.frame.origin = NSPoint(x: Opal.Space.large, y: y + Self.headingHeight - label.frame.height - Opal.Space.snug)
        list.addSubview(label)
        return Self.headingHeight
    }

    override func layout() {
        super.layout()
        let focusWidth = max(bounds.width - Opal.Space.large * 2, 0)
        let focusHeight = focus == nil ? 0 : focusLine.height(for: focusWidth)
        focusLine.isHidden = focus == nil
        focusLine.frame = NSRect(x: Opal.Space.large, y: Self.top, width: focusWidth, height: focusHeight)
        let listTop = Self.top + (focusHeight > 0 ? focusHeight + Opal.Space.cozy : 0)
        scroll.frame = NSRect(x: 0, y: listTop, width: bounds.width - 1, height: max(bounds.height - listTop - Self.footerHeight, 0))
        list.frame.size.width = bounds.width
        rows.forEach { $0.frame.size.width = bounds.width - Opal.Space.small * 2 }
        let top = bounds.height - Self.footerHeight + Opal.Space.snug
        quietButton.frame.origin = NSPoint(x: Opal.Space.small, y: top)
        quietOnButton.frame.origin = NSPoint(x: Opal.Space.small, y: top)
        shortcutsButton.frame.origin = NSPoint(x: Opal.Space.small, y: top + quietButton.frame.height + Opal.Space.tight)
        settingsButton.frame.origin = NSPoint(x: shortcutsButton.frame.maxX + Opal.Space.tight, y: shortcutsButton.frame.minY)
    }

    override func draw(_ dirtyRect: NSRect) {
        MessagesInk.sidebar.setFill()
        bounds.fill(using: .sourceOver)
    }
}

final class FocusLine: QuietView {
    private static let mostLines = 3

    var text: String? {
        didSet {
            setAccessibilityElement(text != nil)
            setAccessibilityRole(.staticText)
            setAccessibilityLabel(text)
            needsDisplay = true
        }
    }

    private var words: NSAttributedString { TypeRole.label.words(text ?? "", MessagesInk.link) }

    func height(for width: CGFloat) -> CGFloat {
        let needed = words.boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading]).height
        return min(ceil(needed), ceil(TypeRole.label.line * CGFloat(Self.mostLines)))
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        words.draw(with: bounds, options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine])
    }
}

final class ChannelSidebarRow: ChannelRowView {
    private static let tileSide: CGFloat = 22
    private static let tileInset = Opal.Space.snug
    private static let smallCat: CGFloat = 16
    private static let dotSide: CGFloat = 8

    let item: ChannelSidebarItem
    private let light: Opal.Light
    var onPress: (() -> Void)?
    var onMarkRead: (() -> Void)?
    var onMarkAllRead: (() -> Void)?
    var isSelected = false {
        didSet {
            guard isSelected != oldValue else { return }
            setAccessibilityValue(isSelected ? 1 : 0)
            NSAccessibility.post(element: self, notification: .valueChanged)
            needsDisplay = true
            dot?.ground = ground
        }
    }
    private let cat: SidebarCat?
    private let dot: SidebarDot?

    init(item: ChannelSidebarItem, light: Opal.Light = .drifting(0, of: 1)) {
        self.item = item
        self.light = light
        if case .kitten(let status) = item.icon {
            cat = SidebarCat(status: status, jacket: ChannelSpeakerLook.color(of: status.kitten))
            dot = item.badge == 0 ? status.state.dotColor.map { SidebarDot(color: $0, ground: MessagesInk.sidebar) } : nil
        } else {
            cat = nil
            dot = nil
        }
        super.init(frame: .zero)
        [cat, dot].compactMap { $0 }.forEach(addSubview)
        setAccessibilityElement(true)
        setAccessibilityRole(.radioButton)
        setAccessibilityValue(0)
        setAccessibilityLabel(accessibilityWords)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var accessibilityWords: String {
        var words = [item.title]
        if case .kitten(let status) = item.icon { words.append(CatWords.kittenState(status.state)) }
        if item.badge > 0 { words.append("\(item.badge) waiting") }
        if item.isUnread { words.append(CatWords.unread(item.unread)) }
        return words.joined(separator: ", ")
    }

    override var isPressable: Bool { true }
    override func press() { onPress?() }

    override var actions: [(name: String, run: () -> Void)] {
        let all: [(name: String, run: (() -> Void)?)] = [
            (CatWords.markRead, item.isUnread ? onMarkRead : nil),
            (CatWords.markAllRead, onMarkAllRead),
        ]
        return all.compactMap { action in action.run.map { (action.name, $0) } }
    }

    var isLive: Bool { cat?.moves ?? false }

    func motionChanged() {
        cat?.needsDisplay = true
    }

    private var ground: NSColor { isSelected ? MessagesInk.press : hovering ? MessagesInk.hover : MessagesInk.sidebar }

    private var tile: NSRect {
        NSRect(x: Self.tileInset, y: ((bounds.height - Self.tileSide) / 2).rounded(), width: Self.tileSide, height: Self.tileSide)
    }

    override func hoverChanged() {
        super.hoverChanged()
        dot?.ground = ground
    }

    override func layout() {
        super.layout()
        let tile = tile
        cat?.frame = tile.insetBy(dx: (Self.tileSide - Self.smallCat) / 2, dy: (Self.tileSide - Self.smallCat) / 2)
        dot?.frame = NSRect(x: tile.maxX - Self.dotSide, y: tile.maxY - Self.dotSide, width: Self.dotSide, height: Self.dotSide).offsetBy(dx: Opal.Space.hair, dy: Opal.Space.hair).insetBy(dx: -Opal.Space.hair, dy: -Opal.Space.hair)
    }

    override func draw(_ dirtyRect: NSRect) {
        if isSelected || hovering {
            ground.setFill()
            NSBezierPath(bounds, .group).fill()
        }

        let tile = tile
        let cat = tile.insetBy(dx: (Self.tileSide - Self.smallCat) / 2, dy: (Self.tileSide - Self.smallCat) / 2)
        switch item.icon {
        case .kitten(let status):
            Opal.tile(in: tile, light: ChannelSpeakerLook.color(of: status.kitten).map(Opal.Light.of) ?? .shades)
        case .shades:
            Opal.tile(in: tile, light: .shades)
            CatStamp.draw(CatPose(frame: .sit), jacket: nil, in: cat, on: self)
        case .activity:
            drawGlyph("bell.fill", on: tile)
        case .threads:
            drawGlyph("bubble.left.and.bubble.right.fill", on: tile)
        }

        let lit = item.isUnread || item.badge > 0
        var right = bounds.width - Opal.Space.small
        if item.badge > 0 {
            let count = TypeRole.count.strong.words("\(item.badge)", MessagesInk.onBadge)
            let size = count.size()
            let height = size.height + Opal.Space.hair
            let width = max(ceil(size.width) + Opal.Space.cozy, height)
            let pill = NSRect(x: right - width, y: (bounds.midY - height / 2).rounded(), width: width, height: height)
            MessagesInk.badge.setFill()
            NSBezierPath(capsule: pill).fill()
            count.draw(at: NSPoint(x: pill.midX - size.width / 2, y: pill.midY - size.height / 2))
            right = pill.minX - Opal.Space.snug
        } else if item.isUnread {
            let count = TypeRole.time.words("\(item.unread)", MessagesInk.soft)
            let size = count.size()
            count.draw(at: NSPoint(x: right - ceil(size.width) - Opal.Space.tight, y: (bounds.midY - size.height / 2).rounded()))
            right -= ceil(size.width) + Opal.Space.cozy
        }

        let left = tile.maxX + Opal.Space.small
        let role: TypeRole = lit ? .unread : isSelected ? .name : .body
        let name = role.words(item.title, lit || isSelected ? MessagesInk.strong : MessagesInk.soft, cut: .byTruncatingTail)
        let height = ceil(name.size().height)
        name.draw(in: NSRect(x: left, y: ((bounds.height - height) / 2).rounded(), width: max(right - left, 0), height: height))
    }

    private func drawGlyph(_ name: String, on tile: NSRect) {
        Opal.tile(in: tile, light: light)
        Icon.tiny.draw(name, MessagesInk.strong, in: tile)
    }
}
