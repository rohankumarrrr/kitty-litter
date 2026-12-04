import AppKit

class OverlayScrollView: NSScrollView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        drawsBackground = false
        borderType = .noBorder
        autohidesScrollers = true
        scrollerStyle = .overlay
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    // Outside the repo: AppKit sets this itself when a mouse is plugged in, to bars that take room from what they scroll.
    override var scrollerStyle: NSScroller.Style {
        get { super.scrollerStyle }
        set { super.scrollerStyle = .overlay }
    }
}

// Outside the repo: AppKit gives a scroller class that doesn't say this the old bars, whatever its scroll view asks for.
class OverlayScroller: NSScroller {
    override class var isCompatibleWithOverlayScrollers: Bool { true }
}

final class QuietScrollView: OverlayScrollView {
    var onScrollWheel: ((NSEvent) -> Void)?
    var onScrollerDrag: (() -> Void)? {
        didSet { (verticalScroller as? QuietScroller)?.onDrag = onScrollerDrag }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { false }

    override init(frame: NSRect) {
        super.init(frame: frame)
        verticalScroller = QuietScroller()
        hasVerticalScroller = true
    }

    override func scrollWheel(with event: NSEvent) {
        onScrollWheel?(event)
        super.scrollWheel(with: event)
    }
}

final class QuietScroller: OverlayScroller {
    var onDrag: (() -> Void)?

    override var acceptsFirstResponder: Bool { false }
    override var needsPanelToBecomeKey: Bool { false }

    override func mouseDown(with event: NSEvent) {
        onDrag?()
        super.mouseDown(with: event)
    }
}
