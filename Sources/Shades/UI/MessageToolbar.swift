import AppKit

final class MessageToolbar: QuietView {
    static var side: CGFloat { QuietButton.Size.iconSmall.height }
    private static let gap = Opal.Space.tight
    private static let timeGap = Opal.Space.small
    static var height: CGFloat { side }

    let buttons: [QuietButton]
    let more: QuietButton
    var onFocus: (() -> Void)?
    var time: String? { didSet { if time != oldValue { needsDisplay = true } } }
    var showsTime = false { didSet { if showsTime != oldValue { needsDisplay = true } } }
    var timeAtEnd = false { didSet { if timeAtEnd != oldValue { needsDisplay = true } } }
    private var focus: NSKeyValueObservation?
    private var timeFrame = NSRect.zero

    var isShowing = false { didSet { if isShowing != oldValue { showOrHide() } } }

    var hasFocus: Bool { (window?.firstResponder as? NSView)?.isDescendant(of: self) == true }

    init(_ actions: [(name: String, symbol: String, run: () -> Void)], more: @escaping () -> Void) {
        buttons = actions.map { Self.button($0.name, symbol: $0.symbol, onPress: $0.run) }
        self.more = Self.button("More", symbol: "ellipsis", onPress: more)
        super.init(frame: .zero)
        wantsLayer = true
        self.more.opensMenu = true
        (buttons + [self.more]).forEach(addSubview)
        showOrHide()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    // Outside the repo: Tab skips a view that's isHidden, but not one that's see-through.
    private func showOrHide() {
        if let layer { Motion.change(layer, .change, .opacity(isShowing ? 1 : 0)) }
        (buttons + [more]).forEach { $0.setAccessibilityElement(isShowing) }
    }

    static func button(_ name: String, symbol: String, style: QuietButton.Style = .text, onPress: (() -> Void)? = nil) -> QuietButton {
        let button = QuietButton(name, style: style, size: .iconSmall, onPress: onPress)
        button.symbol = symbol
        button.toolTip = name
        button.setFrameSize(NSSize(width: side, height: side))
        return button
    }

    func button(_ name: String) -> QuietButton? { buttons.first { $0.accessibilityLabel() == name } }

    func fit(room: CGFloat) {
        let timeWidth = time.map { ceil(TypeRole.time.words($0, MessagesInk.soft).size().width) } ?? 0
        let hasTime = timeWidth > 0 && room >= Self.side + Self.timeGap + timeWidth
        let buttonRoom = hasTime ? room - timeWidth - Self.timeGap : room
        let step = Self.side + Self.gap
        let fits = max(Int((buttonRoom + Self.gap) / step), 0)
        let shown = fits >= buttons.count ? buttons.count : max(fits - 1, 0)
        more.isHidden = shown == buttons.count
        var x: CGFloat = 0
        timeFrame = .zero
        if hasTime, !timeAtEnd {
            timeFrame = NSRect(x: 0, y: ((Self.height - TypeRole.time.line) / 2).rounded(), width: timeWidth, height: TypeRole.time.line)
            x = timeWidth + Self.timeGap
        }
        var placed = 0
        for (index, button) in buttons.enumerated() {
            button.isHidden = index >= shown
            guard !button.isHidden else { continue }
            if placed > 0 { x += Self.gap }
            button.frame.origin = NSPoint(x: x, y: 0)
            x += Self.side
            placed += 1
        }
        if !more.isHidden {
            if placed > 0 { x += Self.gap }
            more.frame.origin = NSPoint(x: x, y: 0)
            x += Self.side
            placed += 1
        }
        if hasTime, timeAtEnd {
            if placed > 0 { x += Self.timeGap }
            timeFrame = NSRect(x: x, y: ((Self.height - TypeRole.time.line) / 2).rounded(), width: timeWidth, height: TypeRole.time.line)
            x += timeWidth
        }
        setFrameSize(NSSize(width: x, height: Self.height))
    }

    static func width(of count: Int) -> CGFloat {
        guard count > 0 else { return 0 }
        return CGFloat(count) * side + CGFloat(count - 1) * gap
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        focus = window?.observe(\.firstResponder) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.onFocus?() }
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        isShowing ? super.hitTest(point) : nil
    }

    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}

    override func draw(_ dirtyRect: NSRect) {
        guard showsTime, let time, timeFrame.width > 0 else { return }
        TypeRole.time.words(time, MessagesInk.soft).draw(in: timeFrame)
    }
}
