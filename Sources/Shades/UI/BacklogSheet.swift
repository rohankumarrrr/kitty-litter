import AppKit
import ShadesCore

final class BacklogSheet: QuietView {
    private static let width: CGFloat = 520
    private static var top: CGFloat { Opal.Space.large + TypeRole.title.line + TypeRole.caption.line + Opal.Space.medium }

    var onClose: (() -> Void)?
    private(set) var kitten: String?
    let close = MessageToolbar.button(CatWords.closeThread, symbol: "xmark")
    private let scroll = QuietScrollView()
    let list = BacklogList()
    private var name = ""

    override init(frame: NSRect) {
        super.init(frame: frame)
        scroll.documentView = list
        addSubview(scroll)
        close.onPress = { [weak self] in self?.onClose?() }
        addSubview(close)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ backlog: Backlog, of kitten: String, named name: String) {
        self.kitten = kitten
        self.name = name
        list.items = backlog.items
        setAccessibilityLabel(([CatWords.backlogTitle, name] + backlog.items.map(BacklogList.spoken)).joined(separator: ". "))
        needsLayout = true
        needsDisplay = true
    }

    var card: NSRect {
        let width = min(Self.width, bounds.width - Opal.Space.roomy * 2)
        let height = min(Self.top + list.height(for: width) + Opal.Space.large, bounds.height - Opal.Space.roomy * 2)
        return NSRect(x: ((bounds.width - width) / 2).rounded(), y: max(((bounds.height - height) / 2).rounded(), Opal.Space.roomy), width: width, height: height)
    }

    override func layout() {
        super.layout()
        let card = card
        close.frame.origin = NSPoint(x: card.maxX - close.frame.width - Opal.Space.medium, y: card.minY + Opal.Space.medium)
        scroll.frame = NSRect(x: card.minX, y: card.minY + Self.top, width: card.width, height: max(card.height - Self.top - Opal.Space.large, 0))
        list.frame = NSRect(x: 0, y: 0, width: card.width, height: list.height(for: card.width))
    }

    override func mouseUp(with event: NSEvent) {
        if !card.contains(convert(event.locationInWindow, from: nil)) { onClose?() }
    }

    override func draw(_ dirtyRect: NSRect) {
        MessagesInk.sidebar.withAlphaComponent(0.55).setFill()
        bounds.fill(using: .sourceOver)
        let card = card
        Opal.floating(card)
        let left = card.minX + Opal.Space.roomy
        let top = card.minY + Opal.Space.large
        let room = card.width - Opal.Space.roomy * 2 - close.frame.width
        TypeRole.title.words(CatWords.backlogTitle, MessagesInk.strong, cut: .byTruncatingTail)
            .draw(in: NSRect(x: left, y: top, width: room, height: TypeRole.title.line))
        TypeRole.caption.words(CatWords.backlogKeeper(name), MessagesInk.soft, cut: .byTruncatingTail)
            .draw(in: NSRect(x: left, y: top + TypeRole.title.line, width: room, height: TypeRole.caption.line))
    }
}

final class BacklogList: QuietView {
    private static let inset = Opal.Space.roomy
    private static var headingHeight: CGFloat { TypeRole.label.line + Opal.Space.large }
    private static let mostAboutLines: CGFloat = 2

    var items: [Backlog.Item] = [] { didSet { needsDisplay = true } }

    private enum Piece {
        case heading(String)
        case item(Backlog.Item)
        case empty
    }

    static func spoken(_ item: Backlog.Item) -> String {
        [item.level.rawValue, item.what, item.date, item.words].compactMap { $0 }.joined(separator: ", ")
    }

    private var pieces: [Piece] {
        guard !items.isEmpty else { return [.empty] }
        return Backlog.Level.allCases.flatMap { level -> [Piece] in
            let these = items.filter { $0.level == level }
            return these.isEmpty ? [] : [.heading(level.rawValue)] + these.map(Piece.item)
        }
    }

    private func what(_ text: String, color: NSColor = MessagesInk.text) -> NSAttributedString {
        TypeRole.body.words(text, color)
    }

    private func about(_ item: Backlog.Item) -> NSAttributedString? {
        let line = [item.date, item.words.map { "\u{201C}\($0)\u{201D}" }].compactMap { $0 }.joined(separator: " · ")
        return line.isEmpty ? nil : TypeRole.caption.words(line, MessagesInk.soft)
    }

    private func measure(_ text: NSAttributedString, width: CGFloat, lines: CGFloat? = nil) -> CGFloat {
        let needed = ceil(text.boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading]).height)
        return lines.map { min(needed, ceil(TypeRole.caption.line * $0)) } ?? needed
    }

    private func laidOut(width: CGFloat) -> (pieces: [(Piece, NSRect)], height: CGFloat) {
        let room = max(width - Self.inset * 2, 0)
        var y: CGFloat = 0
        var placed: [(Piece, NSRect)] = []
        for piece in pieces {
            let height: CGFloat
            switch piece {
            case .heading:
                height = Self.headingHeight
            case .empty:
                height = measure(what(CatWords.backlogEmpty), width: room) + Opal.Space.small * 2
            case .item(let item):
                let about = about(item).map { measure($0, width: room, lines: Self.mostAboutLines) + Opal.Space.hair } ?? 0
                height = measure(what(item.what), width: room) + about + Opal.Space.small * 2
            }
            placed.append((piece, NSRect(x: Self.inset, y: y, width: room, height: height)))
            y += height
        }
        return (placed, y)
    }

    func height(for width: CGFloat) -> CGFloat {
        laidOut(width: width).height
    }

    override func draw(_ dirtyRect: NSRect) {
        let placed = laidOut(width: bounds.width).pieces
        for (index, (piece, rect)) in placed.enumerated() {
            switch piece {
            case .heading(let level):
                TypeRole.label.words(level, MessagesInk.labelColor).draw(at: NSPoint(x: rect.minX, y: rect.maxY - TypeRole.label.line - Opal.Space.snug))
            case .empty:
                what(CatWords.backlogEmpty, color: MessagesInk.soft).draw(with: rect.insetBy(dx: 0, dy: Opal.Space.small), options: [.usesLineFragmentOrigin, .usesFontLeading])
            case .item(let item):
                let words = what(item.what)
                let wordsHeight = measure(words, width: rect.width)
                words.draw(with: NSRect(x: rect.minX, y: rect.minY + Opal.Space.small, width: rect.width, height: wordsHeight), options: [.usesLineFragmentOrigin, .usesFontLeading])
                if let about = about(item) {
                    let aboutRect = NSRect(x: rect.minX, y: rect.minY + Opal.Space.small + wordsHeight + Opal.Space.hair, width: rect.width, height: measure(about, width: rect.width, lines: Self.mostAboutLines))
                    about.draw(with: aboutRect, options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine])
                }
                if index + 1 < placed.count, case .item = placed[index + 1].0 {
                    MessagesInk.line.setFill()
                    NSRect(x: rect.minX, y: rect.maxY - 1, width: rect.width, height: 1).fill()
                }
            }
        }
    }
}
