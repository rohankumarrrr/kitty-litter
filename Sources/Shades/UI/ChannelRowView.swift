import AppKit

class ChannelRowView: QuietView, TabGate {
    static let margin = Opal.Space.roomy
    static let catLeft = margin
    static let catSide: CGFloat = 32
    static let textLeft = catLeft + catSide + Opal.Space.medium
    static let edge = NSSize(width: Opal.Space.small, height: 1)
    static let columnInset = Opal.Space.large
    static let baseColumnWidth: CGFloat = 736

    static var maxColumnWidth: CGFloat {
        let scale = CGFloat(TypeRole.bodySize(at: MessagesInk.textSize)) / CGFloat(TypeRole.bodySize(at: .standard))
        return (baseColumnWidth * scale).rounded()
    }

    static func column(in width: CGFloat) -> NSRect {
        let inner = max(min(width - columnInset * 2, maxColumnWidth), 60)
        let left = max(((width - inner) / 2).rounded(), columnInset)
        return NSRect(x: left, y: 0, width: inner, height: 0)
    }

    var hovering = false { didSet { if hovering != oldValue { hoverChanged() } } }
    var isCurrent = false { didSet { if isCurrent != oldValue { focusChanged() } } }
    var isFocused = false { didSet { if isFocused != oldValue { focusChanged() } } }
    var takesFocus: Bool { isPressable }
    var letsTabIn: Bool { isCurrent }
    func focusChanged() { needsDisplay = true }

    func drawFocus() {
        if showsRing { QuietFocus.ring(bounds.insetBy(dx: Self.edge.width, dy: Self.edge.height), .control) }
    }

    var showsRing: Bool { isFocused && window?.isKeyWindow == true }
    private(set) var isPressed = false { didSet { if isPressed != oldValue { needsDisplay = true } } }
    var highlight: NSColor? { isPressed ? MessagesInk.press : hovering ? MessagesInk.hover : nil }

    func fit(width: CGFloat) -> CGFloat { 0 }
    var textBlocks: [ChannelTextBlock] { [] }
    func press() {}
    var isPressable: Bool { false }
    func hoverChanged() { needsDisplay = true }

    var actions: [(name: String, run: () -> Void)] { [] }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        actions.map { action in
            NSAccessibilityCustomAction(name: action.name) {
                action.run()
                return true
            }
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? { actionsMenu() }

    func actionsMenu() -> NSMenu? {
        let actions = actions
        guard !actions.isEmpty else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        for action in actions {
            let item = NSMenuItem(title: action.name, action: #selector(choseAction(_:)), keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        return menu
    }

    @objc private func choseAction(_ item: NSMenuItem) {
        actions.first { $0.name == item.title }?.run()
    }

    private var rowTracking: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if rowTracking == nil {
            let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
            addTrackingArea(area)
            rowTracking = area
        }
        // Outside the repo: AppKit sends no mouseEntered to a view that appears under a pointer that hasn't moved.
        if let window { hovering = bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)) }
    }

    override func viewWillMove(toSuperview newSuperview: NSView?) {
        super.viewWillMove(toSuperview: newSuperview)
        if newSuperview != nil { textBlocks.forEach { $0.show(in: self) } }
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseDown(with event: NSEvent) { isPressed = isPressable }
    override func mouseDragged(with event: NSEvent) { isPressed = isPressable && isOver(event) }
    override func mouseUp(with event: NSEvent) {
        isPressed = false
        if isPressable, isOver(event) { press() }
    }
    private func isOver(_ event: NSEvent) -> Bool { bounds.contains(convert(event.locationInWindow, from: nil)) }
    override func accessibilityPerformPress() -> Bool {
        guard isPressable else { return false }
        press()
        return true
    }
}
