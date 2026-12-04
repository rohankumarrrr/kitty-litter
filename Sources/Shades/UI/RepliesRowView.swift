import AppKit

final class RepliesRowView: ChannelRowView {
    private let count: Int

    init(count: Int) {
        self.count = count
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(CatWords.replies(count))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func fit(width: CGFloat) -> CGFloat { 30 }

    override func draw(_ dirtyRect: NSRect) {
        let label = NSAttributedString(string: CatWords.replies(count), attributes: [
            .font: MessagesInk.font(ofSize: MessagesInk.meta, weight: .medium),
            .foregroundColor: MessagesInk.soft,
        ])
        let size = label.size()
        label.draw(at: NSPoint(x: Self.margin, y: bounds.midY - size.height / 2))
        MessagesInk.line.setFill()
        NSRect(x: Self.margin + ceil(size.width) + 10, y: bounds.midY.rounded(), width: max(bounds.width - Self.margin * 2 - size.width - 10, 0), height: 1).fill()
    }
}
