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

    override func fit(width: CGFloat) -> CGFloat { 36 }

    override func draw(_ dirtyRect: NSRect) {
        let label = NSAttributedString(string: CatWords.day(date, now: now()), attributes: [
            .font: MessagesInk.font(ofSize: MessagesInk.meta, weight: .medium),
            .foregroundColor: MessagesInk.soft,
        ])
        let size = label.size()
        MessagesInk.line.setFill()
        NSRect(x: Self.margin, y: bounds.midY.rounded(), width: max(bounds.width - Self.margin * 2, 0), height: 1).fill()
        let pill = NSRect(x: (bounds.midX - size.width / 2 - 10).rounded(), y: (bounds.midY - 11).rounded(), width: ceil(size.width) + 20, height: 22)
        let shape = NSBezierPath(roundedRect: pill.insetBy(dx: 0.5, dy: 0.5), xRadius: 10.5, yRadius: 10.5)
        MessagesInk.paper.setFill()
        shape.fill()
        MessagesInk.line.setStroke()
        shape.stroke()
        label.draw(at: NSPoint(x: pill.midX - size.width / 2, y: pill.midY - size.height / 2))
    }
}
