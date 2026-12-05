import AppKit
import ShadesCore

@MainActor
final class KittenPanel {
    private static let width: CGFloat = 300
    private static let padding = Opal.Space.small

    let panel: QuietPanel
    private let balloon = BalloonView()
    private var parts: [NSView] = []
    private var rows: [KittenRow] { parts.compactMap { $0 as? KittenRow } }
    private var clickMonitor: Any?
    private(set) var isVisible = false
    private(set) var selectedIndex: Int?

    var anchor: () -> (frame: NSRect, visible: NSRect) = { (.zero, .zero) }
    var onOpen: ((KittenStatus) -> Void)?
    var onChange: (() -> Void)?

    init(panel: QuietPanel? = nil) {
        let panel = panel ?? QuietPanel()
        self.panel = panel
        panel.contentView = balloon
    }

    var frame: NSRect { panel.frame }
    var hasRunningMotion: Bool { rows.contains { $0.isAnimating } }

    func show(_ statuses: [KittenStatus]) {
        rows.forEach { $0.stopMotion() }
        parts.forEach { $0.removeFromSuperview() }
        selectedIndex = nil
        let groups = [
            (CatWords.kittensTitle, statuses.filter { $0.state != .notSetUp }),
            (CatWords.kittenState(.notSetUp), statuses.filter { $0.state == .notSetUp }),
        ].filter { !$0.1.isEmpty }
        parts = groups.enumerated().flatMap { index, group -> [NSView] in
            let (title, members) = group
            return [KittenGroupLabel(title, hasDivider: index > 0)] + members.map { status in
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

        let wasVisible = isVisible
        isVisible = true
        if !wasVisible {
            enter()
            panel.fadeIn()
            rows.forEach { $0.checkMotion() }
            clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                MainActor.assumeIsolated { if !ClickAway.isPaused { self?.hide() } }
            }
        }
        onChange?()
    }

    func hide() {
        rows.forEach { $0.stopMotion() }
        selectedIndex = nil
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        isVisible = false
        panel.fadeOut()
        onChange?()
    }

    func selectNext() {
        let all = rows
        guard !all.isEmpty else { return }
        let next = selectedIndex.map { ($0 + 1) % all.count } ?? 0
        select(index: next)
    }

    func selectPrevious() {
        let all = rows
        guard !all.isEmpty else { return }
        let previous = selectedIndex.map { ($0 - 1 + all.count) % all.count } ?? (all.count - 1)
        select(index: previous)
    }

    func openSelected() {
        let all = rows
        guard let selectedIndex, all.indices.contains(selectedIndex) else { return }
        all[selectedIndex].onPress?()
    }

    func reposition() {
        guard isVisible else { return }
        place()
    }

    private func select(index: Int) {
        selectedIndex = index
        for (current, row) in rows.enumerated() {
            row.isSelected = current == index
        }
    }

    private func enter() {
        balloon.wantsLayer = true
        guard let layer = balloon.layer else { return }
        guard !Motion.isReduced, !Motion.isThere(.open) else {
            layer.transform = CATransform3DIdentity
            return
        }
        let offset = balloon.tailOnTop ? Opal.Space.tight : -Opal.Space.tight
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = CATransform3DMakeTranslation(0, offset, 0)
        CATransaction.commit()
        Motion.change(layer, .open, .shape(CATransform3DIdentity))
    }

    private func height(of part: NSView) -> CGFloat {
        if let label = part as? KittenGroupLabel { return label.neededHeight }
        return KittenRow.height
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
    private let title: String
    private let hasDivider: Bool

    init(_ title: String, hasDivider: Bool) {
        self.title = title
        self.hasDivider = hasDivider
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var neededHeight: CGFloat {
        TypeRole.label.line + (hasDivider ? Opal.Space.large : Opal.Space.medium)
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        if hasDivider {
            MessagesInk.line.setFill()
            NSRect(x: Opal.Space.small, y: Opal.Space.tight, width: bounds.width - Opal.Space.small * 2, height: Opal.line).fill()
        }
        TypeRole.label.words(title, MessagesInk.labelColor).draw(at: NSPoint(x: Opal.Space.small, y: bounds.height - TypeRole.label.line - Opal.Space.tight))
    }
}

final class KittenRow: NSView {
    static let catSide = Opal.Space.row
    static var height: CGFloat { max(catSide + Opal.Space.large, ceil(wordsHeight) + Opal.Space.small * 2) }
    private static var wordsHeight: CGFloat { TypeRole.name.line + Opal.Space.hair + TypeRole.caption.line }

    var onPress: (() -> Void)?
    let status: KittenStatus
    var isSelected = false { didSet { if isSelected != oldValue { needsDisplay = true } } }

    private let cat: KittenCat
    private let dot: OpalDot?
    private var hovering = false { didSet { if hovering != oldValue { needsDisplay = true } } }

    init(status: KittenStatus) {
        self.status = status
        self.cat = KittenCat(status: status, jacket: ChannelSpeakerLook.color(of: status.kitten))
        self.dot = Self.dotTone(for: status.state).map { OpalDot($0) }
        super.init(frame: .zero)
        addSubview(cat)
        if let dot { addSubview(dot) }
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("\(status.kitten.name), \(status.kitten.role), \(CatWords.kittenState(status.state))")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var isAnimating: Bool { cat.isRunning }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden else { return nil }
        return bounds.contains(convert(point, from: superview)) ? self : nil
    }

    func checkMotion() {
        cat.checkMotion()
    }

    func stopMotion() {
        cat.stopMotion()
    }

    override func layout() {
        super.layout()
        cat.frame = NSRect(
            x: Opal.Space.small,
            y: ((bounds.height - Self.catSide) / 2).rounded(),
            width: Self.catSide,
            height: Self.catSide
        )
        if let dot {
            dot.setFrameOrigin(NSPoint(
                x: bounds.width - Opal.Space.small - OpalDot.side,
                y: ((bounds.height - OpalDot.side) / 2).rounded()
            ))
        }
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

    private static func dotTone(for state: KittenStatus.State) -> OpalDot.Tone? {
        switch state {
        case .working: .working
        case .needsYou: .needsYou
        case .idle: .done
        case .notSetUp: nil
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        if hovering || isSelected {
            Ink.hex(Opal.controlHover).setFill()
            NSBezierPath(bounds, .control).fill()
        }
        if isSelected {
            Opal.rowFocus(in: bounds, .control)
        }

        let left = Opal.Space.small + Self.catSide + Opal.Space.medium
        let trailing = dot != nil ? OpalDot.side + Opal.Space.small * 2 : Opal.Space.small
        let width = bounds.width - left - trailing
        let top = ((bounds.height - Self.wordsHeight) / 2).rounded()
        TypeRole.name.words(status.kitten.name, status.state == .notSetUp ? MessagesInk.soft : MessagesInk.strong, cut: .byTruncatingTail)
            .draw(in: NSRect(x: left, y: top, width: width, height: TypeRole.name.line))

        var words: [(text: String, role: TypeRole, color: NSColor)] = [(status.kitten.role, .caption, MessagesInk.soft)]
        let lineTop = top + TypeRole.name.line + Opal.Space.hair
        if let color = Self.color(for: status.state) {
            words.insert(("\(CatWords.kittenState(status.state)) · ", .caption, Ink.hex(color)), at: 0)
        }
        TypeRole.caption.line(words).draw(in: NSRect(x: left, y: lineTop, width: width, height: TypeRole.caption.line))
    }
}

private final class KittenCat: QuietView {
    private static let poseKey = "pose"
    private static let frameSeconds: CFTimeInterval = 0.2
    private static let framesInACycle = 4

    private let status: KittenStatus
    private let jacket: UInt32?

    init(status: KittenStatus, jacket: UInt32?) {
        self.status = status
        self.jacket = jacket
        super.init(frame: .zero)
        wantsLayer = true
        alphaValue = status.state == .notSetUp ? 0.45 : 1
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var isActiveState: Bool {
        switch status.state {
        case .working, .needsYou: true
        case .idle, .notSetUp: false
        }
    }

    var isRunning: Bool { loop.isRunning }

    // Outside the repo: AppKit's drawn copy of a layer smooths its pixel art, so a picture has the cat draw itself.
    override var wantsUpdateLayer: Bool { PictureDrawing.space == nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func checkMotion() {
        loop.check()
    }

    func stopMotion() {
        loop.isWanted = false
    }

    override func updateLayer() {
        guard let layer else { return }
        layer.magnificationFilter = .nearest
        layer.minificationFilter = .nearest
        layer.contents = CatStamp.image(status.pose(tick: 0), jacket: jacket, on: self)
        loop.restart()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        loop.check()
    }

    private lazy var loop: MotionLoop = {
        let loop = MotionLoop(on: self, start: { [weak self] in self?.run(on: $0) }, stop: { $0.removeAnimation(forKey: Self.poseKey) })
        loop.isWanted = isActiveState
        return loop
    }()

    private func run(on layer: CALayer) {
        let frames = (0..<Self.framesInACycle).map { CatStamp.image(status.pose(tick: $0), jacket: jacket, on: self) }
        layer.add(Motion.frames(frames, each: Self.frameSeconds), forKey: Self.poseKey)
    }

    override func draw(_ dirtyRect: NSRect) {
        let tick = (!Motion.isReduced && isActiveState) ? Int(CACurrentMediaTime() / Self.frameSeconds) : 0
        CatStamp.draw(status.pose(tick: tick), jacket: jacket, in: bounds, on: self, fraction: status.state == .notSetUp ? 0.45 : 1)
    }
}
