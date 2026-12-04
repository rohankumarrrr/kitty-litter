import AppKit

@MainActor
final class SayPill {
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
        pill.text = word
        let size = pill.fittingSize
        let x = min(max(anchor.midX - size.width / 2, visible.minX + Opal.Space.tight), visible.maxX - Opal.Space.tight - size.width)
        panel.setFrame(NSRect(origin: NSPoint(x: x, y: anchor.maxY + Opal.Space.tight), size: size), display: true)
        panel.invalidateShadow()
        isVisible = true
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
}

private final class PillView: NSView {
    var text = "" { didSet { needsDisplay = true } }

    private var label: NSAttributedString {
        TypeRole.caption.words(text, MessagesInk.pillText)
    }

    override var fittingSize: NSSize {
        NSSize(width: ceil(label.size().width) + Opal.Space.cozy * 2, height: TypeRole.caption.line + Opal.Space.snug)
    }

    override func draw(_ dirtyRect: NSRect) {
        Opal.floating(NSBezierPath(capsule: bounds, inset: Opal.line / 2))
        let text = label
        let size = text.size()
        text.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2))
    }
}
