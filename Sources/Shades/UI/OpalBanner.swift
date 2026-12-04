import AppKit

final class OpalBanner: QuietView {
    enum Tone {
        case neutral
        case warning
        case error

        var iconColor: NSColor {
            switch self {
            case .neutral: MessagesInk.soft
            case .warning: MessagesInk.warning
            case .error: MessagesInk.danger
            }
        }
    }

    static let height = Opal.Space.block + Opal.Space.small

    let tone: Tone
    let symbol: String
    let message: String
    let actionButton: QuietButton?

    init(_ message: String, symbol: String = "exclamationmark.triangle", tone: Tone = .neutral, action: (title: String, run: () -> Void)? = nil) {
        self.message = message
        self.symbol = symbol
        self.tone = tone
        self.actionButton = action.map { QuietButton($0.title, style: .text, size: .small, onPress: $0.run) }
        super.init(frame: NSRect(x: 0, y: 0, width: Opal.Space.section * 10, height: Self.height))
        if let actionButton { addSubview(actionButton) }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(message)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        guard let actionButton else { return }
        actionButton.frame.origin = NSPoint(
            x: bounds.width - Opal.Space.large - actionButton.frame.width,
            y: ((bounds.height - actionButton.frame.height) / 2).rounded()
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        MessagesInk.raised.setFill()
        bounds.fill()
        MessagesInk.line.setFill()
        NSRect(x: 0, y: bounds.height - Opal.line, width: bounds.width, height: Opal.line).fill()
        Icon.standard.draw(symbol, tone.iconColor, in: NSRect(x: Opal.Space.large, y: (bounds.height - Icon.standard.rawValue) / 2, width: Icon.standard.rawValue, height: Icon.standard.rawValue))
        let left = Opal.Space.large + Icon.standard.rawValue + Opal.Space.small
        let right = actionButton.map { $0.frame.minX - Opal.Space.small } ?? (bounds.width - Opal.Space.large)
        let words = TypeRole.body.words(message, MessagesInk.text, cut: .byTruncatingTail)
        words.draw(in: NSRect(x: left, y: ((bounds.height - TypeRole.body.line) / 2).rounded(), width: max(right - left, 0), height: TypeRole.body.line))
    }
}

final class OpalEmptyState: QuietView {
    private static let tileSide = Opal.Space.block
    private static let descriptionWidth: CGFloat = Opal.Space.section * 8

    let symbol: String
    let title: String
    let message: String
    let actionButton: QuietButton?

    init(symbol: String, title: String, message: String, action: (title: String, run: () -> Void)? = nil) {
        self.symbol = symbol
        self.title = title
        self.message = message
        self.actionButton = action.map { QuietButton($0.title, style: .outlined, size: .standard, onPress: $0.run) }
        super.init(frame: .zero)
        if let actionButton { addSubview(actionButton) }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("\(title). \(message)")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func naturalHeight(width: CGFloat) -> CGFloat {
        let room = min(max(width - Opal.Space.row * 2, Opal.Space.block * 4), Self.descriptionWidth)
        let description = descriptionHeight(for: room)
        let button = actionButton.map { Opal.Space.large + $0.frame.height } ?? 0
        return Opal.Space.row + Self.tileSide + Opal.Space.large + TypeRole.name.line + Opal.Space.tight + description + button + Opal.Space.row
    }

    private func descriptionHeight(for width: CGFloat) -> CGFloat {
        let words = TypeRole.body.words(message, MessagesInk.soft, align: .center)
        return ceil(words.boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height)
    }

    override func layout() {
        super.layout()
        guard let actionButton else { return }
        let room = min(max(bounds.width - Opal.Space.row * 2, Opal.Space.block * 4), Self.descriptionWidth)
        let y = Opal.Space.row + Self.tileSide + Opal.Space.large + TypeRole.name.line + Opal.Space.tight + descriptionHeight(for: room) + Opal.Space.large
        actionButton.frame.origin = NSPoint(x: ((bounds.width - actionButton.frame.width) / 2).rounded(), y: y)
    }

    override func draw(_ dirtyRect: NSRect) {
        Opal.dashedSurface(bounds, .card, edge: MessagesInk.line)
        let tile = NSRect(x: ((bounds.width - Self.tileSide) / 2).rounded(), y: Opal.Space.row, width: Self.tileSide, height: Self.tileSide)
        Opal.surface(tile, .group, fill: Ink.hex(Opal.control))
        Icon.standard.draw(symbol, MessagesInk.soft, in: tile)

        let titleY = tile.maxY + Opal.Space.large
        let titleWords = TypeRole.name.words(title, MessagesInk.strong, align: .center)
        titleWords.draw(in: NSRect(x: Opal.Space.row, y: titleY, width: max(bounds.width - Opal.Space.row * 2, 0), height: TypeRole.name.line))

        let room = min(max(bounds.width - Opal.Space.row * 2, Opal.Space.block * 4), Self.descriptionWidth)
        let descY = titleY + TypeRole.name.line + Opal.Space.tight
        let descWords = TypeRole.body.words(message, MessagesInk.soft, align: .center)
        descWords.draw(in: NSRect(x: ((bounds.width - room) / 2).rounded(), y: descY, width: room, height: descriptionHeight(for: room)))
    }
}
