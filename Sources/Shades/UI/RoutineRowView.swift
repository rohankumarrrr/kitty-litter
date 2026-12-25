import AppKit
import ShadesCore

final class RoutineRowView: QuietView {
    static let horizontalOutset = PageFlatRow.horizontalOutset
    private static let minimumHeight = Opal.Space.section
    private static let verticalPadding = Opal.Space.small
    private static let tileSide = Opal.Space.block

    private(set) var entry: RoutineEntry
    let showsDivider: Bool
    let linkControl: RoutineRowLink
    let runNowButton: QuietButton
    let toggleSwitch: QuietSwitch

    var onOpenThread: ((String, ChannelID?) -> Void)?
    var onToggleEnabled: ((Bool) -> Void)?
    var onRunNow: (() -> Void)?

    private let spinnerView: RoutineSpinnerView?

    init(entry: RoutineEntry, showsDivider: Bool) {
        self.entry = entry
        self.showsDivider = showsDivider
        linkControl = RoutineRowLink(entry: entry)
        runNowButton = QuietButton(CatWords.routineRunNow, style: .outlined, size: .small)
        toggleSwitch = QuietSwitch(size: .standard)
        spinnerView = entry.state == .running ? RoutineSpinnerView() : nil
        super.init(frame: .zero)

        linkControl.onPress = { [weak self] in
            guard let self, let threadID = self.entry.task.threadID else { return }
            self.onOpenThread?(threadID, self.entry.home)
        }
        linkControl.onHoverChange = { [weak self] in self?.needsDisplay = true }
        addSubview(linkControl)

        if let spinnerView {
            addSubview(spinnerView)
        }

        runNowButton.setAccessibilityLabel("\(CatWords.routineRunNow), \(entry.title)")
        runNowButton.isArmed = entry.canRunNow
        runNowButton.onPress = { [weak self] in
            self?.onRunNow?()
        }
        addSubview(runNowButton)

        toggleSwitch.title = entry.title
        toggleSwitch.isOn = entry.task.enabled
        toggleSwitch.isArmed = entry.canToggle
        toggleSwitch.onChange = { [weak self] enabled in
            self?.onToggleEnabled?(enabled)
        }
        addSubview(toggleSwitch)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(statusLine: String) {
        guard statusLine != entry.statusLine else { return }
        entry.statusLine = statusLine
        linkControl.show(statusLine: statusLine)
        toggleSwitch.isOn = entry.task.enabled
        needsDisplay = true
    }

    func naturalHeight(columnWidth: CGFloat) -> CGFloat {
        let textHeight = TypeRole.name.line + Opal.Space.hair + TypeRole.caption.line
        let rowHeight = Self.verticalPadding * 2 + max(textHeight, Self.tileSide)
        return max(rowHeight, Self.minimumHeight)
    }

    private var tileRect: NSRect {
        NSRect(
            x: Self.horizontalOutset,
            y: ((bounds.height - Self.tileSide) / 2).rounded(),
            width: Self.tileSide,
            height: Self.tileSide
        )
    }

    override func layout() {
        super.layout()
        let inset = Self.horizontalOutset
        let switchSize = toggleSwitch.frame.size
        let switchX = bounds.width - inset - switchSize.width
        let switchY = ((bounds.height - switchSize.height) / 2).rounded()
        toggleSwitch.frame = NSRect(origin: NSPoint(x: switchX, y: switchY), size: switchSize)

        let runSize = runNowButton.frame.size
        let runX = switchX - Opal.Space.medium - runSize.width
        let runY = ((bounds.height - runSize.height) / 2).rounded()
        runNowButton.frame = NSRect(origin: NSPoint(x: runX, y: runY), size: runSize)

        let linkWidth = max(runX - Opal.Space.medium, 0)
        linkControl.frame = NSRect(x: 0, y: 0, width: linkWidth, height: bounds.height)

        if let spinnerView {
            spinnerView.frame = tileRect
            spinnerView.isSpinning = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        if linkControl.isPressed {
            MessagesInk.press.setFill()
            NSBezierPath(bounds, .group).fill()
        } else if linkControl.isHovered {
            MessagesInk.tintHover.setFill()
            NSBezierPath(bounds, .group).fill()
        }

        let tile = tileRect
        let tileFill: NSColor = entry.state == .warning ? Ink.hex(Opal.warningSurface) : MessagesInk.paper
        let tileEdge: NSColor = entry.state == .warning ? MessagesInk.warning.withAlphaComponent(0.3) : MessagesInk.line
        Opal.surface(tile, .control, fill: tileFill, edge: tileEdge)

        switch entry.state {
        case .running:
            break
        case .warning:
            Icon.standard.draw("exclamationmark.triangle", MessagesInk.warning, in: tile)
        case .paused:
            Icon.standard.draw("pause", MessagesInk.soft, in: tile)
        case .scheduled:
            Icon.standard.draw("clock", MessagesInk.soft, in: tile)
        }

        let textLeft = tile.maxX + Opal.Space.medium
        let textRight = max(runNowButton.frame.minX - Opal.Space.medium, textLeft)
        let textWidth = max(textRight - textLeft, 0)
        let totalTextHeight = TypeRole.name.line + Opal.Space.hair + TypeRole.caption.line
        let titleTop = ((bounds.height - totalTextHeight) / 2).rounded()

        let titleWords = TypeRole.name.words(entry.title, MessagesInk.strong, cut: .byTruncatingTail)
        titleWords.draw(in: NSRect(x: textLeft, y: titleTop, width: textWidth, height: TypeRole.name.line))

        let statusColor: NSColor = switch entry.state {
        case .warning: MessagesInk.warning
        case .running: MessagesInk.link
        case .paused, .scheduled: MessagesInk.soft
        }
        let statusWords = TypeRole.caption.words(entry.statusLine, statusColor, cut: .byTruncatingTail)
        statusWords.draw(in: NSRect(
            x: textLeft,
            y: titleTop + TypeRole.name.line + Opal.Space.hair,
            width: textWidth,
            height: TypeRole.caption.line
        ))

        if showsDivider && !linkControl.isHovered && !linkControl.isPressed {
            MessagesInk.line.setFill()
            let width = max(bounds.width - Self.horizontalOutset * 2, 0)
            NSRect(x: Self.horizontalOutset, y: bounds.height - Opal.line, width: width, height: Opal.line).fill()
        }

        if linkControl.showsFocus { QuietFocus.rowRing(bounds, .group) }
    }
}

final class RoutineRowLink: SettingsControl {
    private(set) var entry: RoutineEntry
    private(set) var isPressed = false {
        didSet {
            guard isPressed != oldValue else { return }
            onHoverChange?()
        }
    }
    var onPress: (() -> Void)?
    var onHoverChange: (() -> Void)?

    init(entry: RoutineEntry) {
        self.entry = entry
        super.init(frame: .zero)
        isArmed = entry.task.threadID != nil
        alphaValue = 1
        setAccessibilityElement(true)
        setAccessibilityRole(entry.task.threadID != nil ? .button : .staticText)
        setAccessibilityLabel("\(entry.title), \(entry.statusLine)")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(statusLine: String) {
        entry.statusLine = statusLine
        setAccessibilityLabel("\(entry.title), \(entry.statusLine)")
    }

    override var acceptsFirstResponder: Bool { entry.task.threadID != nil && QuietFocus.allows(self) }
    override var canBecomeKeyView: Bool { entry.task.threadID != nil && QuietFocus.allows(self) && !isHiddenOrHasHiddenAncestor }

    override func appearanceChanged(animated: Bool) {
        alphaValue = 1
        onHoverChange?()
    }

    override func focusChanged() {
        onHoverChange?()
    }

    override func mouseDown(with event: NSEvent) {
        guard isArmed else { return }
        isPressed = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard isArmed else { return }
        isPressed = bounds.contains(convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        isPressed = false
        super.mouseUp(with: event)
    }

    override func press(at point: NSPoint?) {
        onPress?()
    }
}

private final class RoutineSpinnerView: QuietView {
    private let glyphLayer = CALayer()
    private var loop: MotionLoop?

    var isSpinning = false {
        didSet {
            loop?.isWanted = isSpinning
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        let image = Icon.standard.image("arrow.2.circlepath", MessagesInk.link)
        glyphLayer.contents = image
        glyphLayer.contentsGravity = .center
        layer?.addSublayer(glyphLayer)
        loop = MotionLoop(
            on: self,
            start: { [weak self] _ in
                self?.glyphLayer.add(Motion.travel("transform.rotation.z", from: 0, to: .pi * 2, every: 1.2), forKey: "spin")
            },
            stop: { [weak self] _ in
                self?.glyphLayer.removeAnimation(forKey: "spin")
            }
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        loop?.check()
    }

    override func viewDidHide() {
        super.viewDidHide()
        loop?.check()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        loop?.check()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glyphLayer.bounds = CGRect(origin: .zero, size: bounds.size)
        glyphLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        CATransaction.commit()
        loop?.check()
    }
}
