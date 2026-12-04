import AppKit

final class RegionOverlayView: NSView {
    var onDragStart: (() -> Void)?
    var onFinish: ((CGRect?) -> Void)?

    private var selection: RegionSelection?
    private let dim = CAShapeLayer()
    private let halo = CAShapeLayer()
    private let edge = CAShapeLayer()
    private let hint: OverlayPill
    private let sizeLabel: OverlayPill

    init(frame: CGRect, hintArea: CGRect, look: RegionLook) {
        hint = OverlayPill(text: "Drag around what you mean  ·  Esc to cancel", font: look.hintFont, look: look)
        sizeLabel = OverlayPill(text: "", font: look.sizeFont, look: look)
        super.init(frame: frame)
        wantsLayer = true

        dim.fillColor = look.dim.cgColor
        dim.fillRule = .evenOdd
        halo.fillColor = nil
        halo.strokeColor = look.halo.cgColor
        halo.lineWidth = 3.5
        edge.fillColor = nil
        edge.strokeColor = look.edge.cgColor
        edge.lineWidth = 2
        [dim, halo, edge].forEach { layer?.addSublayer($0) }

        addSubview(hint)
        hint.setFrameOrigin(CGPoint(
            x: (hintArea.midX - hint.frame.width / 2).rounded(),
            y: (hintArea.maxY - hint.frame.height - 28).rounded()
        ))
        sizeLabel.isHidden = true
        addSubview(sizeLabel)
        redraw()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var acceptsFirstResponder: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let scale = window?.backingScaleFactor else { return }
        [dim, halo, edge].forEach { $0.contentsScale = scale }
    }

    func hideHint() {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            hint.animator().alphaValue = 0
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.activeAlways, .inVisibleRect, .mouseMoved, .mouseEnteredAndExited, .cursorUpdate],
            owner: self
        ))
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func cursorUpdate(with event: NSEvent) { NSCursor.crosshair.set() }
    override func mouseEntered(with event: NSEvent) { NSCursor.crosshair.set() }
    override func mouseMoved(with event: NSEvent) { NSCursor.crosshair.set() }

    override func mouseDown(with event: NSEvent) {
        selection = RegionSelection(start: location(of: event), bounds: bounds)
        onDragStart?()
    }

    override func mouseDragged(with event: NSEvent) {
        selection?.current = location(of: event)
        redraw()
    }

    override func mouseUp(with event: NSEvent) {
        selection?.current = location(of: event)
        let finished = selection
        onFinish?(finished?.isDrag == true ? finished?.rect : nil)
    }

    override func rightMouseDown(with event: NSEvent) { onFinish?(nil) }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onFinish?(nil) } else { super.keyDown(with: event) }
    }

    override func cancelOperation(_ sender: Any?) { onFinish?(nil) }

    private func location(of event: NSEvent) -> CGPoint {
        convert(event.locationInWindow, from: nil)
    }

    private func redraw() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let hole = selection.flatMap { $0.rect.isEmpty ? nil : $0.rect }
        let path = CGMutablePath()
        path.addRect(bounds)
        if let hole { path.addRect(hole) }
        dim.path = path

        let outline = hole.map { CGPath(rect: $0.insetBy(dx: -1, dy: -1), transform: nil) }
        halo.path = outline
        edge.path = outline
        placeSizeLabel(for: hole)
    }

    private func placeSizeLabel(for hole: CGRect?) {
        guard let hole else {
            sizeLabel.isHidden = true
            return
        }
        sizeLabel.setText("\(Int(hole.width.rounded())) × \(Int(hole.height.rounded()))")
        let label = sizeLabel.frame.size
        let gap: CGFloat = 8
        let x = min(max(hole.maxX - label.width, bounds.minX + gap), bounds.maxX - label.width - gap)
        let below = hole.minY - label.height - gap
        let y = below >= bounds.minY + gap ? below : hole.minY + gap
        sizeLabel.setFrameOrigin(CGPoint(x: x.rounded(), y: y.rounded()))
        sizeLabel.isHidden = hole.width < 24 && hole.height < 24
    }
}

final class OverlayPill: NSView {
    private let label = NSTextField(labelWithString: "")
    private let pillCorner: CGFloat?
    private static let padding = CGSize(width: 12, height: 6)

    init(text: String, font: NSFont, look: RegionLook) {
        self.pillCorner = look.pillCorner
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = look.pillFill.cgColor
        layer?.borderColor = look.pillEdge.cgColor
        layer?.borderWidth = look.pillEdge == .clear ? 0 : 0.5
        layer?.cornerCurve = .continuous
        label.font = font
        label.textColor = look.pillWords
        label.alignment = .center
        addSubview(label)
        setText(text)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setText(_ text: String) {
        label.stringValue = text
        label.sizeToFit()
        let size = label.frame.size
        setFrameSize(CGSize(
            width: (size.width + Self.padding.width * 2).rounded(.up),
            height: (size.height + Self.padding.height * 2).rounded(.up)
        ))
        label.setFrameOrigin(CGPoint(x: Self.padding.width, y: Self.padding.height))
        layer?.cornerRadius = pillCorner ?? (frame.height / 2)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
