import AppKit
import ShadesCore

final class SentFileCardView: NSView {
    static let maxWidth: CGFloat = 384
    private static let tileSide: CGFloat = Opal.Space.block + Opal.Space.small
    private static let cardPad = Opal.Space.medium
    private static let cardGap = Opal.Space.medium
    private static let textGap = Opal.Space.hair
    private static let surfaceAlpha: CGFloat = 0.4

    static let height: CGFloat = tileSide + cardPad * 2

    let file: WorkspaceFileRef
    let openButton: QuietButton
    var onOpen: (() -> Void)?

    private var hovering = false { didSet { if hovering != oldValue { needsDisplay = true } } }
    private var pressing = false { didSet { if pressing != oldValue { needsDisplay = true } } }

    init(file: WorkspaceFileRef, onOpen: (() -> Void)? = nil) {
        self.file = file
        self.onOpen = onOpen
        let button = QuietButton(CatWords.openFile, style: .outlined, size: .small)
        button.setAccessibilityLabel("\(CatWords.openFile) \(file.name)")
        self.openButton = button
        super.init(frame: NSRect(x: 0, y: 0, width: Self.maxWidth, height: Self.height))
        button.onPress = { [weak self] in self?.onOpen?() }
        addSubview(button)
        toolTip = file.path
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let buttonSize = openButton.frame.size
        openButton.frame = NSRect(
            x: max(bounds.width - Self.cardPad - buttonSize.width, Self.cardPad),
            y: ((bounds.height - buttonSize.height) / 2).rounded(),
            width: buttonSize.width,
            height: buttonSize.height
        )
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        pressing = false
    }

    override func mouseDown(with event: NSEvent) {
        pressing = true
    }

    override func mouseUp(with event: NSEvent) {
        let wasPressing = pressing
        pressing = false
        guard wasPressing, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onOpen?()
    }

    override func draw(_ dirtyRect: NSRect) {
        let fill: NSColor = if pressing {
            MessagesInk.press
        } else if hovering {
            MessagesInk.controlHover.withAlphaComponent(Self.surfaceAlpha)
        } else {
            MessagesInk.control.withAlphaComponent(Self.surfaceAlpha)
        }
        Opal.surface(bounds, .card, fill: fill, edge: MessagesInk.line)

        let tileRect = NSRect(
            x: Self.cardPad,
            y: ((bounds.height - Self.tileSide) / 2).rounded(),
            width: Self.tileSide,
            height: Self.tileSide
        )
        Opal.surface(tileRect, .control, fill: MessagesInk.raised, edge: MessagesInk.line)
        Icon.strip.draw(file.kind.symbol, MessagesInk.soft, in: tileRect)

        let textLeft = tileRect.maxX + Self.cardGap
        let textRight = openButton.frame.minX - Self.cardGap
        let textWidth = max(textRight - textLeft, 0)
        guard textWidth > 0 else { return }

        let totalTextHeight = TypeRole.name.line + Self.textGap + TypeRole.caption.line
        let textTop = ((bounds.height - totalTextHeight) / 2).rounded()

        let nameRect = NSRect(x: textLeft, y: textTop, width: textWidth, height: TypeRole.name.line)
        TypeRole.name.words(file.name, MessagesInk.text, cut: .byTruncatingMiddle).draw(in: nameRect)

        let detail = [file.displayLabel, file.folder].compactMap { $0 }.joined(separator: " \u{00b7} ")
        let detailRect = NSRect(x: textLeft, y: nameRect.maxY + Self.textGap, width: textWidth, height: TypeRole.caption.line)
        TypeRole.caption.words(detail, MessagesInk.soft, cut: .byTruncatingTail).draw(in: detailRect)
    }
}
