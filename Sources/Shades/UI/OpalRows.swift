import AppKit

final class OpalSectionLabel: QuietView {
    static let height = Opal.Space.row + Opal.Space.tight

    let title: String
    let count: Int?
    let actionButton: QuietButton?

    init(_ title: String, count: Int? = nil, action: (title: String, run: () -> Void)? = nil) {
        self.title = title
        self.count = count
        self.actionButton = action.map { QuietButton($0.title, style: .text, size: .small, onPress: $0.run) }
        super.init(frame: NSRect(x: 0, y: 0, width: Opal.Space.section * 10, height: Self.height))
        if let actionButton { addSubview(actionButton) }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(count.map { "\(title), \($0)" } ?? title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        guard let actionButton else { return }
        actionButton.frame.origin = NSPoint(x: bounds.width - actionButton.frame.width, y: ((bounds.height - actionButton.frame.height) / 2).rounded())
    }

    override func draw(_ dirtyRect: NSRect) {
        let name = TypeRole.name.words(title, MessagesInk.strong)
        let y = ((bounds.height - name.size().height) / 2).rounded()
        name.draw(at: NSPoint(x: 0, y: y))
        if let count {
            let figure = TypeRole.count.words("\(count)", MessagesInk.soft)
            figure.draw(at: NSPoint(x: ceil(name.size().width) + Opal.Space.small, y: ((bounds.height - figure.size().height) / 2).rounded()))
        }
    }
}

final class OpalFlatRow: SettingsControl {
    static let tileSide = Opal.Space.block
    static let minHeight = Opal.Space.section
    static let horizontalBleed = Opal.Space.small

    let symbol: String
    let title: String
    let detail: String?
    let time: String?
    let dot: OpalDot.Tone?
    var showsDivider = true { didSet { needsDisplay = true } }
    var isSelected = false { didSet { if isSelected != oldValue { needsDisplay = true; setAccessibilityValue(isSelected) } } }
    var onPress: (() -> Void)?

    init(symbol: String, title: String, detail: String? = nil, time: String? = nil, dot: OpalDot.Tone? = nil, onPress: (() -> Void)? = nil) {
        self.symbol = symbol
        self.title = title
        self.detail = detail
        self.time = time
        self.dot = dot
        self.onPress = onPress
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel([title, detail, time].compactMap { $0 }.joined(separator: ", "))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func detailHeight(for width: CGFloat) -> CGFloat {
        guard let detail, !detail.isEmpty else { return 0 }
        let words = TypeRole.body.words(detail, MessagesInk.soft)
        let measured = ceil(words.boundingRect(with: NSSize(width: width, height: TypeRole.body.line * 2), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine]).height)
        return min(measured, TypeRole.body.line * 2)
    }

    func naturalHeight(width: CGFloat) -> CGFloat {
        let textWidth = contentWidth(for: width)
        let detailBlock = detailHeight(for: textWidth)
        let wordsHeight = TypeRole.name.line + (detailBlock > 0 ? Opal.Space.hair + detailBlock : 0)
        return max(Self.minHeight, Opal.Space.small * 2 + max(Self.tileSide, wordsHeight))
    }

    private func contentWidth(for width: CGFloat) -> CGFloat {
        let timeWidth = time.map { ceil(TypeRole.time.words($0, MessagesInk.soft).size().width) + Opal.Space.medium } ?? 0
        return max(width - Self.horizontalBleed * 2 - Self.tileSide - Opal.Space.medium - timeWidth, Opal.Space.block * 2)
    }

    override func press(at point: NSPoint?) { onPress?() }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 {
            if isArmed { onPress?() }
            return
        }
        super.keyDown(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        if isSelected {
            Opal.surface(bounds, .control, fill: Ink.hex(Opal.selected))
        } else if isHovered {
            Opal.surface(bounds, .control, fill: MessagesInk.raised)
        }
        if showsDivider && !isHovered && !isSelected {
            MessagesInk.line.setFill()
            NSRect(x: Self.horizontalBleed, y: bounds.height - Opal.line, width: max(bounds.width - Self.horizontalBleed * 2, 0), height: Opal.line).fill()
        }
        let tile = NSRect(x: Self.horizontalBleed, y: Opal.Space.small, width: Self.tileSide, height: Self.tileSide)
        Opal.surface(tile, .control, fill: MessagesInk.paper, edge: MessagesInk.line)
        Icon.standard.draw(symbol, MessagesInk.soft, in: tile)
        if let dot {
            let dotRect = NSRect(x: tile.maxX - OpalDot.side / 2, y: tile.minY - OpalDot.side / 2, width: OpalDot.side, height: OpalDot.side)
            dot.color.setFill()
            NSBezierPath(ovalIn: dotRect).fill()
        }
        let textX = tile.maxX + Opal.Space.medium
        let textWidth = contentWidth(for: bounds.width)
        let detailBlock = detailHeight(for: textWidth)
        let wordsHeight = TypeRole.name.line + (detailBlock > 0 ? Opal.Space.hair + detailBlock : 0)
        let textY = detailBlock > 0 ? Opal.Space.small : ((bounds.height - wordsHeight) / 2).rounded()
        TypeRole.name.words(title, MessagesInk.strong, cut: .byTruncatingTail).draw(in: NSRect(x: textX, y: textY, width: textWidth, height: TypeRole.name.line))
        if let detail, detailBlock > 0 {
            TypeRole.body.words(detail, MessagesInk.soft).draw(with: NSRect(x: textX, y: textY + TypeRole.name.line + Opal.Space.hair, width: textWidth, height: detailBlock), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
        if let time {
            let timeWords = TypeRole.time.words(time, MessagesInk.soft)
            let size = timeWords.size()
            timeWords.draw(at: NSPoint(x: bounds.width - Self.horizontalBleed - size.width, y: textY + ((TypeRole.name.line - size.height) / 2).rounded()))
        }
        if showsFocus { QuietFocus.rowRing(bounds, .control) }
    }
}

final class OpalBoardRow: QuietView {
    struct Action {
        var title: String
        var style: QuietButton.Style = .outlined
        var run: () -> Void
    }

    private static let tileSide = Opal.Space.row + Opal.Space.tight
    private static let narrowCutoff: CGFloat = Opal.Space.section * 11

    let symbol: String
    let title: String
    let detail: String
    let isStopped: Bool
    let buttons: [QuietButton]
    var showsDivider = true { didSet { needsDisplay = true } }

    init(symbol: String, title: String, detail: String, isStopped: Bool = true, actions: [Action]) {
        self.symbol = symbol
        self.title = title
        self.detail = detail
        self.isStopped = isStopped
        self.buttons = actions.map { QuietButton($0.title, style: $0.style, size: .small, onPress: $0.run) }
        super.init(frame: .zero)
        buttons.forEach(addSubview)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var buttonsTotalWidth: CGFloat {
        guard !buttons.isEmpty else { return 0 }
        return buttons.reduce(0) { $0 + $1.frame.width } + Opal.Space.snug * CGFloat(buttons.count - 1)
    }

    private func wrapsButtons(for width: CGFloat) -> Bool {
        let sidePad = Opal.Space.large
        let textLeft = sidePad + Self.tileSide + Opal.Space.medium
        let inlineRoom = width - textLeft - sidePad - buttonsTotalWidth - Opal.Space.medium
        return width < Self.narrowCutoff || inlineRoom < Opal.Space.section * 4
    }

    func naturalHeight(width: CGFloat) -> CGFloat {
        let wordsHeight = TypeRole.name.line + Opal.Space.hair + TypeRole.body.line
        let main = max(Self.tileSide, wordsHeight)
        if !buttons.isEmpty, wrapsButtons(for: width) {
            return Opal.Space.medium + main + Opal.Space.small + QuietButton.Size.small.height + Opal.Space.medium
        }
        return Opal.Space.medium * 2 + main
    }

    override func layout() {
        super.layout()
        guard !buttons.isEmpty else { return }
        let sidePad = Opal.Space.large
        if wrapsButtons(for: bounds.width) {
            var x = sidePad + Self.tileSide + Opal.Space.medium
            let y = bounds.height - Opal.Space.medium - QuietButton.Size.small.height
            for button in buttons {
                button.frame.origin = NSPoint(x: x, y: y)
                x += button.frame.width + Opal.Space.snug
            }
        } else {
            var x = bounds.width - sidePad - buttonsTotalWidth
            let y = ((bounds.height - QuietButton.Size.small.height) / 2).rounded()
            for button in buttons {
                button.frame.origin = NSPoint(x: x, y: y)
                x += button.frame.width + Opal.Space.snug
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        if showsDivider {
            MessagesInk.line.setFill()
            NSRect(x: 0, y: bounds.height - Opal.line, width: bounds.width, height: Opal.line).fill()
        }
        let sidePad = Opal.Space.large
        let tile = NSRect(x: sidePad, y: Opal.Space.medium, width: Self.tileSide, height: Self.tileSide)
        if isStopped {
            Opal.surface(tile, .control, fill: Ink.hex(Opal.warningSurface))
            Icon.standard.draw(symbol, MessagesInk.warning, in: tile)
        } else {
            Opal.surface(tile, .control, fill: MessagesInk.paper, edge: MessagesInk.line)
            Icon.standard.draw(symbol, MessagesInk.soft, in: tile)
        }
        let textX = tile.maxX + Opal.Space.medium
        let rightLimit = (!buttons.isEmpty && !wrapsButtons(for: bounds.width)) ? bounds.width - sidePad - buttonsTotalWidth - Opal.Space.medium : bounds.width - sidePad
        let textWidth = max(rightLimit - textX, 0)
        TypeRole.name.words(title, MessagesInk.strong, cut: .byTruncatingTail).draw(in: NSRect(x: textX, y: Opal.Space.medium, width: textWidth, height: TypeRole.name.line))
        TypeRole.body.words(detail, MessagesInk.soft, cut: .byTruncatingTail).draw(in: NSRect(x: textX, y: Opal.Space.medium + TypeRole.name.line + Opal.Space.hair, width: textWidth, height: TypeRole.body.line))
    }
}

final class OpalBoard: QuietView {
    private static let headerHeight = Opal.Space.block + Opal.Space.medium
    private static let catSide = Opal.Space.row

    let name: String
    let jacket: UInt32?
    let age: String
    let rows: [OpalBoardRow]

    init(name: String, jacket: UInt32?, age: String, rows: [OpalBoardRow]) {
        self.name = name
        self.jacket = jacket
        self.age = age
        self.rows = rows
        super.init(frame: .zero)
        wantsLayer = true
        Opal.round(layer!, .group)
        layer?.masksToBounds = true
        for (index, row) in rows.enumerated() {
            row.showsDivider = index < rows.count - 1
            addSubview(row)
        }
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func naturalHeight(width: CGFloat) -> CGFloat {
        Self.headerHeight + rows.reduce(0) { $0 + $1.naturalHeight(width: width) }
    }

    override func layout() {
        super.layout()
        var y = Self.headerHeight
        for row in rows {
            let height = row.naturalHeight(width: bounds.width)
            row.frame = NSRect(x: 0, y: y, width: bounds.width, height: height)
            y += height
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        Opal.surface(bounds, .group, fill: MessagesInk.paper, edge: MessagesInk.line)
        let header = NSRect(x: Opal.line, y: Opal.line, width: bounds.width - Opal.line * 2, height: Self.headerHeight - Opal.line)
        MessagesInk.raised.setFill()
        header.fill()
        MessagesInk.line.setFill()
        NSRect(x: 0, y: Self.headerHeight - Opal.line, width: bounds.width, height: Opal.line).fill()

        let catRect = NSRect(x: Opal.Space.large, y: ((Self.headerHeight - Self.catSide) / 2).rounded(), width: Self.catSide, height: Self.catSide)
        CatStamp.draw(CatPose(frame: .sit), jacket: jacket, in: catRect, on: self)
        let title = TypeRole.name.words(name, MessagesInk.strong)
        title.draw(at: NSPoint(x: catRect.maxX + Opal.Space.small, y: ((Self.headerHeight - title.size().height) / 2).rounded()))
        let ageWords = TypeRole.time.words(age, MessagesInk.soft)
        let ageSize = ageWords.size()
        ageWords.draw(at: NSPoint(x: bounds.width - Opal.Space.large - ageSize.width, y: ((Self.headerHeight - ageSize.height) / 2).rounded()))
        MessagesInk.line.setStroke()
        NSBezierPath(bounds, .group, inset: Opal.line / 2).stroke()
    }
}

final class OpalCard: QuietView {
    let parts: [NSView]

    init(parts: [NSView]) {
        self.parts = parts
        super.init(frame: .zero)
        parts.forEach(addSubview)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func naturalHeight(width: CGFloat) -> CGFloat {
        parts.reduce(0) { $0 + $1.frame.height + Opal.Space.large * 2 }
    }

    override func layout() {
        super.layout()
        var y: CGFloat = 0
        let inner = bounds.width - Opal.Space.large * 2
        for part in parts {
            part.frame = NSRect(x: Opal.Space.large, y: y + Opal.Space.large, width: inner, height: part.frame.height)
            y += part.frame.height + Opal.Space.large * 2
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        Opal.surface(bounds, .card, fill: MessagesInk.raised, edge: MessagesInk.line)
        var y: CGFloat = 0
        for (index, part) in parts.enumerated() {
            y += part.frame.height + Opal.Space.large * 2
            guard index < parts.count - 1 else { continue }
            MessagesInk.line.setFill()
            NSRect(x: Opal.line, y: y - Opal.line, width: bounds.width - Opal.line * 2, height: Opal.line).fill()
        }
    }
}
