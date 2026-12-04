import AppKit

@MainActor
final class SayPill {
    static let height = Opal.Space.row + Opal.Space.tight

    let panel = QuietPanel()
    private let pill = PillView()
    private var hideTimer: Timer?

    init() {
        panel.ignoresMouseEvents = true
        panel.contentView = pill
    }

    private(set) var isVisible = false

    func say(_ word: String, over anchor: NSRect, in visible: NSRect, seconds: TimeInterval?) {
        hideTimer?.invalidate()
        let wasVisible = isVisible
        pill.text = word
        let size = pill.fittingSize
        let x = min(max(anchor.midX - size.width / 2, visible.minX + Opal.Space.tight), visible.maxX - Opal.Space.tight - size.width)
        panel.setFrame(NSRect(origin: NSPoint(x: x, y: anchor.maxY + Opal.Space.tight), size: size), display: true)
        panel.invalidateShadow()
        isVisible = true
        if !wasVisible { enter() }
        panel.fadeIn()
        guard let seconds else { return }
        hideTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.hide() }
        }
    }

    func follow(_ anchor: NSRect, in visible: NSRect) {
        guard panel.isVisible else { return }
        let size = panel.frame.size
        let x = min(max(anchor.midX - size.width / 2, visible.minX + Opal.Space.tight), visible.maxX - Opal.Space.tight - size.width)
        panel.setFrameOrigin(NSPoint(x: x, y: anchor.maxY + Opal.Space.tight))
    }

    func hide() {
        hideTimer?.invalidate()
        isVisible = false
        panel.fadeOut()
    }

    private func enter() {
        pill.wantsLayer = true
        guard let layer = pill.layer else { return }
        guard !Motion.isReduced, !Motion.isThere(.open) else {
            layer.transform = CATransform3DIdentity
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = CATransform3DMakeTranslation(0, -Opal.Space.tight, 0)
        CATransaction.commit()
        Motion.change(layer, .open, .shape(CATransform3DIdentity))
    }
}

private final class PillView: NSView {
    private let dot = OpalDot(.done)

    var text = "" {
        didSet {
            dot.isHidden = !showsListeningDot
            needsLayout = true
            needsDisplay = true
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        dot.isHidden = true
        addSubview(dot)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var showsListeningDot: Bool { text == CatWords.listening }

    private var label: NSAttributedString {
        TypeRole.label.words(text, MessagesInk.pillText)
    }

    private var dotRoom: CGFloat {
        showsListeningDot ? OpalDot.side + Opal.Space.snug : 0
    }

    override var fittingSize: NSSize {
        NSSize(
            width: ceil(label.size().width) + dotRoom + Opal.Space.medium * 2,
            height: max(SayPill.height, ceil(TypeRole.label.line) + Opal.Space.medium)
        )
    }

    override func layout() {
        super.layout()
        guard showsListeningDot else { return }
        dot.setFrameOrigin(NSPoint(
            x: Opal.Space.medium,
            y: ((bounds.height - OpalDot.side) / 2).rounded()
        ))
    }

    override func draw(_ dirtyRect: NSRect) {
        Opal.floating(NSBezierPath(capsule: bounds, inset: Opal.line / 2))
        let text = label
        let size = text.size()
        let startX = showsListeningDot ? Opal.Space.medium + dotRoom : ((bounds.width - size.width) / 2).rounded()
        text.draw(at: NSPoint(x: startX, y: ((bounds.height - size.height) / 2).rounded()))
    }
}
