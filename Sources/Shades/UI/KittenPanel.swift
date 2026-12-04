import AppKit
import ShadesCore

@MainActor
final class KittenPanel {
    private static let width: CGFloat = 300
    private static let padding = Opal.Space.small
    private static let tickSeconds: TimeInterval = 0.2

    let panel: QuietPanel
    private let balloon = BalloonView()
    private var parts: [NSView] = []
    private var rows: [KittenRow] { parts.compactMap { $0 as? KittenRow } }
    private var timer: Timer?
    private var clickMonitor: Any?
    private var tick = 0

    var anchor: () -> (frame: NSRect, visible: NSRect) = { (.zero, .zero) }
    var onOpen: ((KittenStatus) -> Void)?
    var onChange: (() -> Void)?

    init(panel: QuietPanel? = nil) {
        let panel = panel ?? QuietPanel()
        self.panel = panel
        panel.contentView = balloon
    }

    var isVisible: Bool { panel.isVisible }
    var frame: NSRect { panel.frame }

    func show(_ statuses: [KittenStatus]) {
        parts.forEach { $0.removeFromSuperview() }
        let groups = [
            (CatWords.kittensTitle, statuses.filter { $0.state != .notSetUp }),
            (CatWords.kittenState(.notSetUp), statuses.filter { $0.state == .notSetUp }),
        ].filter { !$0.1.isEmpty }
        parts = groups.flatMap { title, members -> [NSView] in
            [KittenGroupLabel(title)] + members.map { status in
                let row = KittenRow(status: status)
                row.onPress = { [weak self] in
                    self?.onOpen?(status)
                    self?.hide()
                }
                return row
            }
        }
        parts.forEach(balloon.addSubview)
        layout()
        rows.forEach { $0.update(tick: tick) }

        guard !panel.isVisible else { return }
        panel.orderFrontRegardless()
        if !Motion.isReduced {
            let timer = Timer(timeInterval: Self.tickSeconds, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.advance() }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { if !ClickAway.isPaused { self?.hide() } }
        }
        onChange?()
    }

    func hide() {
        timer?.invalidate()
        timer = nil
        tick = 0
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        panel.orderOut(nil)
        onChange?()
    }

    func reposition() {
        guard panel.isVisible else { return }
        place()
    }

    private func advance() {
        tick += 1
        rows.forEach { $0.update(tick: tick) }
    }

    private func height(of part: NSView) -> CGFloat {
        part is KittenGroupLabel ? KittenGroupLabel.height : KittenRow.height
    }

    private func layout() {
        place()
        var top = balloon.body.maxY - Self.padding
        for part in parts {
            let height = height(of: part)
            part.frame = NSRect(x: Self.padding, y: top - height, width: Self.width - Self.padding * 2, height: height)
            top -= height
        }
    }

    private func place() {
        let height = parts.map(height(of:)).reduce(0, +) + Self.padding * 2 + BubbleLayout.tailHeight
        let (over, visible) = anchor()
        let placement = BubbleLayout.place(size: NSSize(width: Self.width, height: height), over: over, in: visible)
        balloon.tailX = placement.tailX
        balloon.tailOnTop = placement.below
        panel.setFrame(placement.frame, display: true)
        balloon.frame = NSRect(origin: .zero, size: placement.frame.size)
        balloon.needsDisplay = true
        panel.invalidateShadow()
    }
}

private final class KittenGroupLabel: NSView {
    static var height: CGFloat { TypeRole.label.line + Opal.Space.large }
    private let title: String

    init(_ title: String) {
        self.title = title
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        TypeRole.label.words(title, MessagesInk.labelColor).draw(at: NSPoint(x: Opal.Space.small, y: bounds.height - TypeRole.label.line - Opal.Space.snug))
    }
}

final class KittenRow: NSView {
    static let tile: CGFloat = 40
    static var height: CGFloat { max(tile + Opal.Space.large, ceil(wordsHeight) + Opal.Space.medium * 2) }
    private static var wordsHeight: CGFloat { TypeRole.name.line + Opal.Space.hair + TypeRole.caption.line }

    var onPress: (() -> Void)?
    let status: KittenStatus
    private var tick = 0
    private var hovering = false { didSet { needsDisplay = true } }

    init(status: KittenStatus) {
        self.status = status
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("\(status.kitten.name), \(status.kitten.role), \(CatWords.kittenState(status.state))")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { false }

    func update(tick: Int) {
        self.tick = tick
        if status.state != .notSetUp { needsDisplay = true }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onPress?()
    }
    override func accessibilityPerformPress() -> Bool {
        onPress?()
        return true
    }

    static func color(for state: KittenStatus.State) -> UInt32? {
        switch state {
        case .working: Opal.lilac
        case .needsYou: Opal.errorText
        case .idle: Opal.good
        case .notSetUp: nil
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        if hovering {
            Ink.hex(Opal.controlHover).setFill()
            NSBezierPath(bounds, .control).fill()
        }
        drawKitten(in: NSRect(x: Opal.Space.small, y: ((bounds.height - Self.tile) / 2).rounded(), width: Self.tile, height: Self.tile))

        let left = Opal.Space.small + Self.tile + Opal.Space.medium
        let width = bounds.width - left - Opal.Space.small
        let top = ((bounds.height - Self.wordsHeight) / 2).rounded()
        TypeRole.name.words(status.kitten.name, status.state == .notSetUp ? MessagesInk.soft : MessagesInk.strong, cut: .byTruncatingTail)
            .draw(in: NSRect(x: left, y: top, width: width, height: TypeRole.name.line))

        var words: [(text: String, role: TypeRole, color: NSColor)] = [(status.kitten.role, .caption, MessagesInk.soft)]
        var lineLeft = left
        let lineTop = top + TypeRole.name.line + Opal.Space.hair
        if let color = Self.color(for: status.state) {
            let dot: CGFloat = 6
            Ink.hex(color).setFill()
            NSBezierPath(ovalIn: NSRect(x: left, y: lineTop + (TypeRole.caption.line - dot) / 2, width: dot, height: dot)).fill()
            lineLeft += dot + Opal.Space.snug
            words.insert(("\(CatWords.kittenState(status.state)) · ", .caption, Ink.hex(color)), at: 0)
        }
        TypeRole.caption.line(words).draw(in: NSRect(x: lineLeft, y: lineTop, width: left + width - lineLeft, height: TypeRole.caption.line))
    }

    private func drawKitten(in tile: NSRect) {
        let jacket = ChannelSpeakerLook.color(of: status.kitten)
        let context = NSGraphicsContext.current?.cgContext
        let faded = status.state == .notSetUp
        if faded {
            context?.setAlpha(0.45)
            context?.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        Opal.tile(in: tile, light: jacket.map(Opal.Light.of) ?? .shades)
        CatStamp.draw(status.pose(tick: tick), jacket: jacket, in: tile.insetBy(dx: Opal.Space.tight, dy: Opal.Space.tight), on: self)
        if faded {
            context?.endTransparencyLayer()
            context?.setAlpha(1)
        }
    }
}
