import AppKit

final class OpalBadge: SettingsControl {
    enum Style: Equatable {
        case neutral
        case warning
        case error
        case outlined
    }

    static let height = Opal.Space.roomy

    let style: Style
    let text: String
    let symbol: String?
    var onPress: (() -> Void)?

    private let focusRing = QuietFocus.Ring()

    init(_ text: String, style: Style = .neutral, symbol: String? = nil, onPress: (() -> Void)? = nil) {
        self.text = text
        self.style = style
        self.symbol = symbol
        self.onPress = onPress
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = false
        layer?.masksToBounds = false
        focusRing.install(on: self)
        sizeToFit()
        setAccessibilityElement(true)
        setAccessibilityRole(onPress != nil ? .button : .staticText)
        setAccessibilityLabel(text)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var isInteractive: Bool { onPress != nil }

    override var acceptsFirstResponder: Bool { isInteractive && super.acceptsFirstResponder }
    override var canBecomeKeyView: Bool { isInteractive && super.canBecomeKeyView }

    private var ink: NSColor {
        switch style {
        case .neutral: MessagesInk.soft
        case .warning: MessagesInk.warning
        case .error: MessagesInk.danger
        case .outlined: MessagesInk.text
        }
    }

    private var fill: NSColor? {
        switch style {
        case .neutral: Ink.hex(Opal.control)
        case .warning: Ink.hex(Opal.warningSurface)
        case .error: Ink.hex(Opal.errorSurface)
        case .outlined: isInteractive && isHovered ? Ink.hex(Opal.control) : nil
        }
    }

    private var words: NSAttributedString { TypeRole.label.words(text, ink) }

    func sizeToFit() {
        let left = symbol != nil ? Opal.Space.snug : Opal.Space.small
        let icon = symbol != nil ? Icon.tiny.rawValue + Opal.Space.tight : 0
        setFrameSize(NSSize(width: left + icon + ceil(words.size().width) + Opal.Space.small, height: Self.height))
    }

    override func press(at point: NSPoint?) {
        guard isInteractive else { return }
        onPress?()
    }

    override func layout() {
        super.layout()
        focusRing.update(on: self, rect: bounds, corner: nil, shown: isInteractive && showsFocus, animated: false)
    }

    override func focusChanged() {
        focusRing.update(on: self, rect: bounds, corner: nil, shown: isInteractive && showsFocus, animated: true)
    }

    override func draw(_ dirtyRect: NSRect) {
        if let fill {
            fill.setFill()
            NSBezierPath(capsule: bounds).fill()
        }
        if style == .outlined {
            MessagesInk.line.setStroke()
            NSBezierPath(capsule: bounds, inset: Opal.line / 2).stroke()
        }
        var x = symbol != nil ? Opal.Space.snug : Opal.Space.small
        if let symbol {
            Icon.tiny.draw(symbol, ink, in: NSRect(x: x, y: (bounds.height - Icon.tiny.rawValue) / 2, width: Icon.tiny.rawValue, height: Icon.tiny.rawValue))
            x += Icon.tiny.rawValue + Opal.Space.tight
        }
        let label = words
        label.draw(at: NSPoint(x: x, y: ((bounds.height - label.size().height) / 2).rounded()))
    }
}

final class OpalCount: QuietView {
    enum Size {
        case list
        case tile

        var height: CGFloat {
            switch self {
            case .list: Opal.Space.roomy
            case .tile: Opal.Space.large
            }
        }
    }

    let size: Size
    var value: Int {
        didSet {
            guard value != oldValue else { return }
            sizeToFit()
            setAccessibilityLabel("\(value)")
            needsDisplay = true
        }
    }

    init(_ value: Int, size: Size = .list) {
        self.value = value
        self.size = size
        super.init(frame: .zero)
        sizeToFit()
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel("\(value)")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var words: NSAttributedString { TypeRole.count.words("\(value)", MessagesInk.onBadge) }

    func sizeToFit() {
        let width = max(size.height, ceil(words.size().width) + Opal.Space.snug * 2)
        setFrameSize(NSSize(width: width, height: size.height))
    }

    override func draw(_ dirtyRect: NSRect) {
        MessagesInk.badge.setFill()
        NSBezierPath(capsule: bounds).fill()
        let text = words
        let textSize = text.size()
        text.draw(at: NSPoint(x: ((bounds.width - textSize.width) / 2).rounded(), y: ((bounds.height - textSize.height) / 2).rounded()))
    }
}

final class OpalDot: QuietView {
    enum Tone {
        case unread
        case working
        case needsYou
        case done
        case warning
        case idle

        var color: NSColor {
            switch self {
            case .unread: MessagesInk.accent
            case .working: MessagesInk.link
            case .needsYou: MessagesInk.badge
            case .done: Ink.hex(Opal.good)
            case .warning: MessagesInk.warning
            case .idle: MessagesInk.soft
            }
        }
    }

    static let side = Opal.Space.small

    var tone: Tone { didSet { needsDisplay = true } }

    init(_ tone: Tone = .unread, label: String? = nil) {
        self.tone = tone
        super.init(frame: NSRect(x: 0, y: 0, width: Self.side, height: Self.side))
        if let label {
            setAccessibilityElement(true)
            setAccessibilityRole(.staticText)
            setAccessibilityLabel(label)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        tone.color.setFill()
        NSBezierPath(ovalIn: bounds).fill()
    }
}
