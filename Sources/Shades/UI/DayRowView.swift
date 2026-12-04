import AppKit

final class DayRowView: ChannelRowView {
    private let date: Date
    private let now: () -> Date

    init(date: Date, now: @escaping () -> Date) {
        self.date = date
        self.now = now
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(CatWords.day(date, now: now()))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private static var pillHeight: CGFloat { TypeRole.label.line + Opal.Space.snug }

    override func fit(width: CGFloat) -> CGFloat { Self.pillHeight + Opal.Space.medium }

    override func draw(_ dirtyRect: NSRect) {
        let label = TypeRole.label.words(CatWords.day(date, now: now()), MessagesInk.soft)
        let size = label.size()
        MessagesInk.line.setFill()
        NSRect(x: Self.margin, y: bounds.midY.rounded(), width: max(bounds.width - Self.margin * 2, 0), height: Opal.line).fill()
        let pill = NSRect(x: (bounds.midX - size.width / 2 - Opal.Space.cozy).rounded(), y: (bounds.midY - Self.pillHeight / 2).rounded(), width: ceil(size.width) + Opal.Space.cozy * 2, height: Self.pillHeight)
        let shape = NSBezierPath(capsule: pill, inset: Opal.line / 2)
        MessagesInk.paper.setFill()
        shape.fill()
        MessagesInk.line.setStroke()
        shape.stroke()
        label.draw(at: NSPoint(x: pill.midX - size.width / 2, y: pill.midY - size.height / 2))
    }
}
