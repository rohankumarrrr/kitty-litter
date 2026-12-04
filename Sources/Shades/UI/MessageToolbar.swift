import AppKit

final class MessageToolbar: QuietView {
    static let side: CGFloat = 26
    private static let inset: CGFloat = 1
    static var height: CGFloat { side + inset * 2 }

    let buttons: [QuietButton]
    let more: QuietButton
    var onFocus: (() -> Void)?
    private var focus: NSKeyValueObservation?

    var isShowing = false { didSet { if isShowing != oldValue { showOrHide() } } }

    var hasFocus: Bool { (window?.firstResponder as? NSView)?.isDescendant(of: self) == true }

    init(_ actions: [(name: String, symbol: String, run: () -> Void)], more: @escaping () -> Void) {
        buttons = actions.map { Self.button($0.name, symbol: $0.symbol, onPress: $0.run) }
        self.more = Self.button("More", symbol: "ellipsis", onPress: more)
        super.init(frame: .zero)
        (buttons + [self.more]).forEach(addSubview)
        let lift = NSShadow()
        lift.shadowColor = Ink.hex(Opal.black).withAlphaComponent(Opal.shadowAlpha)
        lift.shadowBlurRadius = 8
        lift.shadowOffset = NSSize(width: 0, height: -2)
        wantsLayer = true
        shadow = lift
        showOrHide()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    // Outside the repo: Tab skips a view that's isHidden, but not one that's see-through.
    private func showOrHide() {
        alphaValue = isShowing ? 1 : 0
        (buttons + [more]).forEach { $0.setAccessibilityElement(isShowing) }
    }

    static func button(_ name: String, symbol: String, style: QuietButton.Style = .text, onPress: (() -> Void)? = nil) -> QuietButton {
        let button = QuietButton(name, style: style, onPress: onPress)
        button.symbol = symbol
        button.toolTip = name
        button.setFrameSize(NSSize(width: side, height: side))
        return button
    }

    func button(_ name: String) -> QuietButton? { buttons.first { $0.accessibilityLabel() == name } }

    func fit(room: CGFloat) {
        let fits = Int((room - Self.inset * 2) / Self.side)
        let shown = fits >= buttons.count ? buttons.count : max(fits - 1, 0)
        more.isHidden = shown == buttons.count
        var x = Self.inset
        for (index, button) in buttons.enumerated() {
            button.isHidden = index >= shown
            guard !button.isHidden else { continue }
            button.frame.origin = NSPoint(x: x, y: Self.inset)
            x += Self.side
        }
        if !more.isHidden {
            more.frame.origin = NSPoint(x: x, y: Self.inset)
            x += Self.side
        }
        setFrameSize(NSSize(width: x + Self.inset, height: Self.height))
    }

    static func width(of count: Int) -> CGFloat { CGFloat(count) * side + inset * 2 }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        focus = window?.observe(\.firstResponder) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.onFocus?() }
        }
    }

    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}

    override func draw(_ dirtyRect: NSRect) {
        Opal.glass(NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: Opal.Corner.control, yRadius: Opal.Corner.control))
    }
}
