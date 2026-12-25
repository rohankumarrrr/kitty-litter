import AppKit

final class ImageTileButton: QuietView, FocusUpdating {
    static let side: CGFloat = Opal.Space.block * 4

    let picture: NSImage
    let fileName: String
    let isVideo: Bool
    var onPress: (() -> Void)?

    private var hovering = false { didSet { if hovering != oldValue { needsDisplay = true } } }
    private var pressing = false {
        didSet {
            guard pressing != oldValue else { return }
            Motion.give(self, pressing)
            needsDisplay = true
        }
    }
    private let focusRing = QuietFocus.Ring()

    init(picture: NSImage, name: String, isVideo: Bool = false, onPress: @escaping () -> Void) {
        self.picture = picture
        fileName = name
        self.isVideo = isVideo
        self.onPress = onPress
        super.init(frame: NSRect(x: 0, y: 0, width: Self.side, height: Self.side))
        wantsLayer = true
        clipsToBounds = false
        layer?.masksToBounds = false
        focusRing.install(on: self)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(CatWords.attached(name))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var showsFocusRing: Bool { QuietFocus.shows(self) }

    override func layout() {
        super.layout()
        focusRing.update(on: self, rect: bounds, corner: .card, shown: showsFocusRing, animated: false)
    }

    func focusChanged() {
        focusRing.update(on: self, rect: bounds, corner: .card, shown: showsFocusRing, animated: true)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        if focusRing.isShown != showsFocusRing {
            focusRing.update(on: self, rect: bounds, corner: .card, shown: showsFocusRing, animated: false)
        }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(bounds, .card).addClip()
        let size = picture.size
        let fill = max(bounds.width / max(size.width, 1), bounds.height / max(size.height, 1))
        let cut = NSSize(width: bounds.width / fill, height: bounds.height / fill)
        let from = NSRect(x: (size.width - cut.width) / 2, y: (size.height - cut.height) / 2, width: cut.width, height: cut.height)
        picture.draw(in: bounds, from: from, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        NSGraphicsContext.restoreGraphicsState()
        if isVideo {
            FilePresentation.drawPlayBadge(in: bounds)
        }
        let edge = NSBezierPath(bounds, .card, inset: Opal.line / 2)
        edge.lineWidth = Opal.line
        (hovering ? MessagesInk.fieldEdge : MessagesInk.line).setStroke()
        edge.stroke()
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseDown(with event: NSEvent) { pressing = true }
    override func mouseDragged(with event: NSEvent) { pressing = bounds.contains(convert(event.locationInWindow, from: nil)) }
    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        pressing = false
        if inside { onPress?() }
    }

    override var acceptsFirstResponder: Bool { QuietFocus.allows(self) }
    override var canBecomeKeyView: Bool { QuietFocus.allows(self) && !isHiddenOrHasHiddenAncestor && QuietFocus.isOpen(self) }

    override func becomeFirstResponder() -> Bool {
        QuietFocus.took(self)
        focusChanged()
        scrollToVisible(bounds)
        return true
    }

    override func resignFirstResponder() -> Bool {
        pressing = false
        QuietFocus.left(self)
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard QuietFocus.isSpace(event) else { return super.keyDown(with: event) }
        if !event.isARepeat { pressing = true }
    }

    override func keyUp(with event: NSEvent) {
        guard QuietFocus.isSpace(event), pressing else { return super.keyUp(with: event) }
        pressing = false
        onPress?()
    }

    override func accessibilityPerformPress() -> Bool {
        onPress?()
        return true
    }
}

final class ImageLightbox: QuietView {
    private static let widthShare: CGFloat = 0.92
    private static let heightShare: CGFloat = 0.88

    let picture: NSImage
    let fileName: String
    let closeButton: QuietButton
    var onClose: (() -> Void)?
    private(set) var imageFrame = NSRect.zero

    init(picture: NSImage, name: String, onClose: @escaping () -> Void) {
        self.picture = picture
        fileName = name
        self.onClose = onClose
        let button = QuietButton(CatWords.closeThread, style: .quiet, size: .iconLarge)
        button.symbol = "xmark"
        button.isRound = true
        button.toolTip = CatWords.closeThread
        closeButton = button
        super.init(frame: .zero)
        closeButton.onPress = { [weak self] in self?.onClose?() }
        addSubview(closeButton)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(CatWords.attached(name))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }

    override func layout() {
        super.layout()
        closeButton.frame.origin = NSPoint(
            x: bounds.width - Opal.Space.large - closeButton.frame.width,
            y: Opal.Space.large
        )
        let maxW = max(bounds.width * Self.widthShare, 1)
        let maxH = max(bounds.height * Self.heightShare, 1)
        let source = picture.size
        let scale = min(maxW / max(source.width, 1), maxH / max(source.height, 1), 1)
        let width = (source.width * scale).rounded()
        let height = (source.height * scale).rounded()
        imageFrame = NSRect(
            x: ((bounds.width - width) / 2).rounded(),
            y: ((bounds.height - height) / 2).rounded(),
            width: width,
            height: height
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        MessagesInk.scrim.setFill()
        bounds.fill()
        guard imageFrame.width > 0, imageFrame.height > 0 else { return }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(imageFrame, .group).addClip()
        picture.draw(in: imageFrame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        NSGraphicsContext.restoreGraphicsState()
        let edge = NSBezierPath(imageFrame, .group, inset: Opal.line / 2)
        edge.lineWidth = Opal.line
        MessagesInk.fieldEdge.setStroke()
        edge.stroke()
    }

    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if !imageFrame.contains(point) { onClose?() }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onClose?()
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onClose?()
    }
}
