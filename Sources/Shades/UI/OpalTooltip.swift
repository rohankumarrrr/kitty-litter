import AppKit

final class OpalTooltipView: QuietView {
    static let height = Opal.Space.row + Opal.Space.tight
    static let maxWidth: CGFloat = Opal.Space.block * 10

    let text: String

    init(_ text: String) {
        self.text = text
        super.init(frame: .zero)
        let label = TypeRole.caption.words(text, MessagesInk.paper)
        let width = min(ceil(label.size().width) + Opal.Space.medium * 2, Self.maxWidth)
        setFrameSize(NSSize(width: width, height: Self.height))
        Opal.Lift.menu.raise(self)
        setAccessibilityElement(true)
        setAccessibilityRole(.helpTag)
        setAccessibilityLabel(text)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        Opal.surface(bounds, .control, fill: MessagesInk.text)
        let words = TypeRole.caption.words(text, MessagesInk.paper, cut: .byTruncatingTail)
        let size = words.size()
        let room = bounds.width - Opal.Space.medium * 2
        words.draw(in: NSRect(x: Opal.Space.medium, y: ((bounds.height - size.height) / 2).rounded(), width: room, height: size.height))
    }
}

@MainActor
final class OpalTooltip {
    static let shared = OpalTooltip()
    static let firstDelay: TimeInterval = 0.5
    static let warmWindow: TimeInterval = 0.4

    private(set) var shown: OpalTooltipView?
    private weak var anchor: NSView?
    private var openTimer: Timer?
    private var warmUntil: Date = .distantPast
    var now: () -> Date = Date.init

    func hover(_ view: NSView, text: String) {
        guard !text.isEmpty else { return }
        openTimer?.invalidate()
        openTimer = nil
        if shown != nil || now() <= warmUntil {
            present(text, for: view, instant: true)
            return
        }
        anchor = view
        openTimer = Timer.scheduledTimer(withTimeInterval: Self.firstDelay, repeats: false) { [weak self, weak view] _ in
            MainActor.assumeIsolated {
                guard let self, let view, self.anchor === view else { return }
                self.present(text, for: view, instant: false)
            }
        }
    }

    func leave(_ view: NSView) {
        guard anchor === view || shown != nil else { return }
        openTimer?.invalidate()
        openTimer = nil
        guard anchor === view else { return }
        hide()
    }

    func hide() {
        openTimer?.invalidate()
        openTimer = nil
        if let shown {
            warmUntil = now().addingTimeInterval(Self.warmWindow)
            Motion.remove(shown, .menu(from: NSPoint(x: shown.bounds.midX, y: shown.bounds.maxY), opensUp: true))
            self.shown = nil
        }
        anchor = nil
    }

    func present(_ text: String, for view: NSView, instant: Bool = false) {
        guard let host = view.window?.contentView else { return }
        if let shown {
            shown.removeFromSuperview()
            self.shown = nil
        }
        anchor = view
        let tip = OpalTooltipView(text)
        let target = host.convert(view.bounds, from: view)
        let opensUp: Bool
        let y: CGFloat
        if host.isFlipped {
            let above = target.minY - Opal.Space.tight - tip.frame.height
            opensUp = above >= Opal.Space.tight
            y = opensUp ? above : target.maxY + Opal.Space.tight
        } else {
            let above = target.maxY + Opal.Space.tight
            opensUp = above + tip.frame.height <= host.bounds.maxY - Opal.Space.tight
            y = opensUp ? above : target.minY - Opal.Space.tight - tip.frame.height
        }
        let maxX = max(host.bounds.width - tip.frame.width - Opal.Space.tight, Opal.Space.tight)
        let x = min(max((target.midX - tip.frame.width / 2).rounded(), Opal.Space.tight), maxX)
        tip.setFrameOrigin(NSPoint(x: x, y: y))
        host.addSubview(tip)
        shown = tip
        let pivot = NSPoint(x: tip.bounds.midX, y: opensUp ? tip.bounds.maxY : tip.bounds.minY)
        if instant {
            Motion.byKey { Motion.show(tip, .menu(from: pivot, opensUp: opensUp)) }
        } else {
            Motion.show(tip, .menu(from: pivot, opensUp: opensUp))
        }
    }
}
