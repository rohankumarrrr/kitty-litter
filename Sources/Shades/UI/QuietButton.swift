import AppKit

@MainActor
enum QuietFocus {
    static var fullKeyboardAccess = { NSApplication.shared.isFullKeyboardAccessEnabled }

    static func allows(_ view: NSView) -> Bool {
        guard fullKeyboardAccess(), view.window?.isKeyWindow == true else { return false }
        let type = NSApplication.shared.currentEvent?.type
        return type != .leftMouseDown && type != .rightMouseDown && type != .otherMouseDown
    }

    static func shows(_ view: NSView) -> Bool {
        view.window?.isKeyWindow == true && view.window?.firstResponder === view
    }

    // Outside the repo: AppKit doesn't redraw a view when its window gains or loses the keyboard.
    static func took(_ view: NSView) {
        _ = keyChanges
        view.needsDisplay = true
    }

    private static let keyChanges: Void = {
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { note in
                let window = note.object as? NSWindow
                MainActor.assumeIsolated {
                    guard let view = window?.firstResponder as? NSView else { return }
                    view.needsDisplay = true
                    (view as? FocusUpdating)?.focusChanged()
                }
            }
        }
    }()

    static func ring(_ rect: NSRect, _ corner: Opal.Corner, danger: Bool = false, invalid: Bool = false) {
        Opal.drawFocus(in: rect, corner: corner, danger: danger, invalid: invalid)
    }

    static func ring(capsule rect: NSRect, color: NSColor? = nil) {
        guard let color else { return Opal.drawFocus(in: rect, corner: nil) }
        let ring = NSBezierPath(capsule: rect, inset: Opal.line)
        ring.lineWidth = Opal.Space.hair
        color.setStroke()
        ring.stroke()
    }

    static func rowRing(_ rect: NSRect, _ corner: Opal.Corner = .control) {
        Opal.rowFocus(in: rect, corner)
    }

    static func isSpace(_ event: NSEvent) -> Bool { event.charactersIgnoringModifiers == " " }

    static func isOpen(_ view: NSView) -> Bool {
        var ancestor = view.superview
        while let next = ancestor {
            if (next as? TabGate)?.letsTabIn == false { return false }
            ancestor = next.superview
        }
        return true
    }

    @MainActor
    final class Ring {
        private let band = CAShapeLayer()
        private let edge = CAShapeLayer()
        private var installed = false
        private(set) var isShown = false

        init() {
            band.fillColor = nil
            band.lineWidth = Opal.focusBandWidth
            band.opacity = 0
            edge.fillColor = nil
            edge.lineWidth = Opal.line
            edge.opacity = 0
        }

        func install(on view: NSView) {
            guard !installed else { return }
            view.wantsLayer = true
            view.clipsToBounds = false
            view.layer?.masksToBounds = false
            view.layer?.addSublayer(band)
            view.layer?.addSublayer(edge)
            installed = true
        }

        func update(on view: NSView, rect: NSRect, corner: Opal.Corner?, shown: Bool, danger: Bool = false, invalid: Bool = false, animated: Bool = true) {
            install(on: view)
            let paths = Opal.focusPaths(in: rect, corner: corner)
            let colors = Opal.focusColors(danger: danger, invalid: invalid)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            band.frame = view.bounds
            edge.frame = view.bounds
            band.path = paths.band.cgPath
            edge.path = paths.edge.cgPath
            band.strokeColor = colors.band.cgColor
            edge.strokeColor = colors.edge.cgColor
            if !animated {
                band.opacity = shown ? 1 : 0
                edge.opacity = shown ? 1 : 0
            }
            CATransaction.commit()
            if animated, shown != isShown {
                Motion.change(band, .change, .opacity(shown ? 1 : 0))
                Motion.change(edge, .change, .opacity(shown ? 1 : 0))
            }
            isShown = shown
        }
    }
}

@MainActor
protocol FocusUpdating: AnyObject {
    func focusChanged()
}

@MainActor
protocol TabGate: NSView {
    var letsTabIn: Bool { get }
}

final class QuietButton: NSView, FocusUpdating {
    enum Style: Equatable {
        case filled
        case outlined
        case quiet
        case text
        case danger

        static let plain = Style.quiet
    }

    enum Size: Equatable {
        case tiny
        case small
        case standard
        case large
        case iconTiny
        case iconSmall
        case icon
        case iconLarge

        var height: CGFloat {
            switch self {
            case .tiny, .iconTiny: Opal.Space.row
            case .small, .iconSmall: Opal.Space.row + Opal.Space.tight
            case .icon: Opal.Space.block
            case .standard, .iconLarge: Opal.Space.block + Opal.Space.tight
            case .large: Opal.Space.block + Opal.Space.small
            }
        }

        var isIconOnly: Bool {
            switch self {
            case .iconTiny, .iconSmall, .icon, .iconLarge: true
            case .tiny, .small, .standard, .large: false
            }
        }

        var role: TypeRole {
            switch self {
            case .tiny, .small: .label
            default: .name
            }
        }

        var icon: Icon {
            switch self {
            case .tiny, .iconTiny: .tiny
            case .small: .small
            case .standard, .large, .iconSmall, .icon, .iconLarge: .standard
            }
        }

        var gap: CGFloat {
            switch self {
            case .tiny, .small: Opal.Space.tight
            default: Opal.Space.snug
            }
        }

        var sidePad: CGFloat {
            switch self {
            case .tiny: Opal.Space.small
            default: Opal.Space.cozy
            }
        }

        var iconSidePad: CGFloat {
            switch self {
            case .tiny, .small: Opal.Space.snug
            default: Opal.Space.small
            }
        }
    }

    var onPress: (() -> Void)?
    var isArmed = true {
        didSet {
            guard isArmed != oldValue else { return }
            if !isArmed {
                hovering = false
                pressing = false
            }
            alphaValue = isArmed ? 1 : 0.5
            updateSurface(animated: false)
            needsDisplay = true
        }
    }
    var symbol: String? { didSet { needsDisplay = true } }
    var leadingSymbol: String? { didSet { sizeToFit(); needsDisplay = true } }
    var iconSizeOverride: Icon? { didSet { needsDisplay = true } }
    var isLit = false {
        didSet {
            guard isLit != oldValue else { return }
            onLitChange?(isLit)
            needsDisplay = true
        }
    }
    var onLitChange: ((Bool) -> Void)?
    var isRound = false { didSet { updateSurface(animated: false); needsDisplay = true } }
    var opensMenu = false
    var isMenuOpen = false { didSet { updateSurface(animated: true); needsDisplay = true } }
    var showsChevrons = false { didSet { opensMenu = showsChevrons; sizeToFit(); needsDisplay = true } }
    var forcedHover = false { didSet { updateSurface(animated: false); needsDisplay = true } }
    var forcedPress = false {
        didSet {
            guard forcedPress != oldValue else { return }
            if !opensMenu { Motion.give(self, forcedPress && isArmed) }
            needsDisplay = true
        }
    }
    var forcedFocus = false { didSet { updateFocus(animated: false); needsDisplay = true } }

    let style: Style
    let size: Size
    private var title: String
    private var hovering = false {
        didSet {
            guard hovering != oldValue else { return }
            updateSurface(animated: true)
            needsDisplay = true
        }
    }
    private var pressing = false {
        didSet {
            guard pressing != oldValue else { return }
            if !opensMenu { Motion.give(self, pressing && isArmed) }
            needsDisplay = true
        }
    }
    private var flashed: String? { didSet { needsDisplay = true } }
    private var flashTimer: Timer?
    private let surface = CALayer()
    private let face = QuietButtonFace()
    private let focusRing = QuietFocus.Ring()

    private static let chevronsWidth: CGFloat = Opal.Space.medium + Opal.line

    private var naturalWidth: CGFloat {
        if size.isIconOnly { return size.height }
        let leftPad = leadingSymbol != nil ? size.iconSidePad : size.sidePad
        let rightPad = showsChevrons ? size.iconSidePad : size.sidePad
        let leading = leadingSymbol != nil ? (iconSizeOverride ?? size.icon).rawValue + size.gap : 0
        let trailing = showsChevrons ? size.gap + Self.chevronsWidth : 0
        return leftPad + leading + ceil(label.size().width) + trailing + rightPad
    }

    init(_ title: String, style: Style = .quiet, size: Size = .standard, leadingSymbol: String? = nil, onPress: (() -> Void)? = nil) {
        self.title = title
        self.style = style
        self.size = size
        self.leadingSymbol = leadingSymbol
        self.onPress = onPress
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = false
        layer?.masksToBounds = false
        layer?.addSublayer(surface)
        face.owner = self
        addSubview(face)
        if style == .outlined { Opal.Lift.control.raise(surface, flipped: isFlipped) }
        focusRing.install(on: self)
        sizeToFit()
        updateSurface(animated: false)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func sizeToFit() {
        setFrameSize(NSSize(width: naturalWidth, height: size.height))
        face.frame = bounds
        updateSurface(animated: false)
    }

    var hasValidFaceFrame: Bool {
        face.superview === self && face.frame.width > 0 && face.frame.height > 0
    }

    var hasValidSurfaceFrame: Bool {
        surface.superlayer != nil && surface.frame.width > 0 && surface.frame.height > 0
    }

    func repairVisuals() {
        if face.superview !== self { addSubview(face) }
        if surface.superlayer == nil { layer?.insertSublayer(surface, at: 0) }
        if bounds.width <= 0 || bounds.height <= 0 { sizeToFit() }
        face.frame = bounds
        updateSurface(animated: false)
        updateFocus(animated: false)
        needsDisplay = true
    }

    func retitle(_ word: String) {
        guard word != title else { return }
        title = word
        sizeToFit()
        setAccessibilityLabel(word)
        needsDisplay = true
    }

    func flash(_ word: String) {
        flashed = word
        flashTimer?.invalidate()
        flashTimer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.flashed = nil }
        }
    }

    private var isHovered: Bool { isArmed && (hovering || forcedHover || isMenuOpen) }
    private var showsFocusRing: Bool { forcedFocus || QuietFocus.shows(self) }

    fileprivate var ink: NSColor {
        switch style {
        case .filled: return MessagesInk.strong
        case .outlined, .quiet: return MessagesInk.text
        case .text: return isHovered ? MessagesInk.text : MessagesInk.soft
        case .danger: return MessagesInk.danger
        }
    }

    private var fillColor: NSColor? {
        switch style {
        case .filled: return Ink.hex(isHovered ? Opal.primaryHover : Opal.primary)
        case .outlined: return Ink.hex(isHovered ? Opal.control : Opal.page)
        case .quiet: return Ink.hex(isHovered ? Opal.controlHover : Opal.control)
        case .text: return isHovered ? Ink.hex(Opal.control) : nil
        case .danger: return Ink.hex(isHovered ? Opal.mix(Opal.errorSurface, Opal.error, 0.25) : Opal.errorSurface)
        }
    }

    private var edgeColor: NSColor? {
        style == .outlined ? Ink.hex(Opal.fieldEdge) : nil
    }

    fileprivate var label: NSAttributedString { size.role.words(flashed ?? title, ink) }

    private func updateSurface(animated: Bool) {
        let rect = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        surface.frame = rect
        surface.borderWidth = style == .outlined ? Opal.line : 0
        if isRound {
            Opal.roundCapsule(surface, height: rect.height)
        } else {
            Opal.round(surface, .control)
        }
        if !animated {
            surface.backgroundColor = (fillColor ?? .clear).cgColor
            surface.borderColor = (edgeColor ?? .clear).cgColor
        }
        CATransaction.commit()
        if animated {
            Motion.change(surface, .change, .fill(fillColor), .edge(edgeColor))
        }
        face.needsDisplay = true
    }

    private func updateFocus(animated: Bool) {
        focusRing.update(on: self, rect: bounds, corner: isRound ? nil : .control, shown: showsFocusRing, danger: style == .danger, animated: animated)
    }

    func focusChanged() {
        updateFocus(animated: true)
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        face.frame = bounds
        updateSurface(animated: false)
        updateFocus(animated: false)
    }

    override func draw(_ dirtyRect: NSRect) {
        if focusRing.isShown != showsFocusRing { updateFocus(animated: false) }
    }

    override var needsDisplay: Bool {
        didSet { if needsDisplay { face.needsDisplay = true } }
    }

    fileprivate func drawFace(in rect: NSRect) {
        let icon = iconSizeOverride ?? size.icon
        if let symbol {
            icon.draw(symbol, isLit ? MessagesInk.link : ink, in: rect)
            return
        }
        let leftPad = leadingSymbol != nil ? size.iconSidePad : size.sidePad
        let rightPad = showsChevrons ? size.iconSidePad : size.sidePad
        let leading = leadingSymbol != nil ? icon.rawValue + size.gap : 0
        let trailing = showsChevrons ? size.gap + Self.chevronsWidth : 0
        let maxTextWidth = max(rect.width - leftPad - rightPad - leading - trailing, 0)
        let text = size.role.words(flashed ?? title, ink, cut: .byTruncatingTail)
        let textSize = text.size()
        let drawnTextWidth = min(ceil(textSize.width), maxTextWidth)
        let contentWidth = leading + drawnTextWidth + trailing
        var x = max(leftPad, ((rect.width - contentWidth) / 2).rounded())
        if let leadingSymbol {
            icon.draw(leadingSymbol, isLit ? MessagesInk.link : ink, in: NSRect(x: x, y: (rect.height - icon.rawValue) / 2, width: icon.rawValue, height: icon.rawValue))
            x += icon.rawValue + size.gap
        }
        text.draw(in: NSRect(x: x, y: (rect.height - textSize.height) / 2, width: drawnTextWidth, height: textSize.height))
        x += drawnTextWidth
        if showsChevrons {
            Icon.tiny.draw("chevron.up.chevron.down", ink, in: NSRect(x: x + size.gap, y: 0, width: Self.chevronsWidth, height: rect.height))
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden else { return nil }
        return bounds.contains(convert(point, from: superview)) ? self : nil
    }

    override var acceptsFirstResponder: Bool { QuietFocus.allows(self) }
    override var canBecomeKeyView: Bool { QuietFocus.allows(self) && !isHiddenOrHasHiddenAncestor && QuietFocus.isOpen(self) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var needsPanelToBecomeKey: Bool { false }
    override var mouseDownCanMoveWindow: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) {
        guard isArmed else { return }
        hovering = true
    }

    override func mouseExited(with event: NSEvent) { hovering = false }

    override func mouseDown(with event: NSEvent) {
        guard isArmed else { return }
        pressing = true
    }

    override func mouseUp(with event: NSEvent) {
        pressing = false
        guard isArmed, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onPress?()
    }

    override func becomeFirstResponder() -> Bool {
        QuietFocus.took(self)
        updateFocus(animated: true)
        scrollToVisible(bounds)
        return true
    }

    override func resignFirstResponder() -> Bool {
        pressing = false
        updateFocus(animated: true)
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard QuietFocus.isSpace(event) else { return super.keyDown(with: event) }
        if !event.isARepeat, isArmed { pressing = true }
    }

    override func keyUp(with event: NSEvent) {
        guard QuietFocus.isSpace(event), pressing else { return super.keyUp(with: event) }
        pressing = false
        if isArmed { onPress?() }
    }

    override func accessibilityPerformPress() -> Bool {
        guard isArmed else { return false }
        onPress?()
        return true
    }
}

private final class QuietButtonFace: NSView {
    weak var owner: QuietButton?
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) { owner?.drawFace(in: bounds) }
}

extension QuietButton {
    static let micSide: CGFloat = 26

    static func mic() -> QuietButton {
        let mic = QuietButton(CatWords.speak, style: .text, size: .iconSmall)
        mic.symbol = "mic"
        mic.isRound = true
        mic.setFrameSize(NSSize(width: micSide, height: micSide))
        return mic
    }

    func showListening(_ listening: Bool) {
        guard listening != isLit else { return }
        symbol = listening ? "mic.fill" : "mic"
        setAccessibilityLabel(listening ? CatWords.doneSpeaking : CatWords.speak)
        isLit = listening
    }
}
