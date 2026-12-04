import AppKit

final class OpeningSkeletonView: QuietView {
    private static let bubbleWidth: CGFloat = Opal.Space.block * 8
    private static let bubbleHeight: CGFloat = Opal.Space.row + Opal.Space.large
    private static let barHeight: CGFloat = Opal.Space.large
    private static let barShares: [CGFloat] = [0.92, 0.84, 0.72, 0.56, 0.88, 0.78, 0.64, 0.42]

    private lazy var shimmer = Shimmer(on: self)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        shimmer.isOn = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    var isShimmerRunning: Bool { shimmer.isRunning }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        shimmer.fit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        shimmer.fit()
    }

    override func draw(_ dirtyRect: NSRect) {
        MessagesInk.paper.setFill()
        bounds.fill()
        let col = ChannelRowView.column(in: bounds.width)
        var y = Opal.Space.row
        let bubbleW = min(Self.bubbleWidth, col.width)
        let bubble = NSRect(x: col.maxX - bubbleW, y: y, width: bubbleW, height: Self.bubbleHeight)
        Opal.surface(bubble, .card, fill: MessagesInk.control)
        y = bubble.maxY + Opal.Space.row

        for (index, share) in Self.barShares.enumerated() {
            if index > 0 { y += Opal.Space.medium }
            let bar = NSRect(x: col.minX, y: y, width: (col.width * share).rounded(), height: Self.barHeight)
            Opal.surface(bar, .code, fill: MessagesInk.control)
            y = bar.maxY
        }
    }
}
