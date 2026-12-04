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

    override func fit(width: CGFloat) -> CGFloat { TypeRole.label.line + Opal.Space.medium }

    override func draw(_ dirtyRect: NSRect) {
        let col = Self.column(in: bounds.width)
        let label = TypeRole.label.words(CatWords.replies(count), MessagesInk.soft)
        let size = label.size()
        label.draw(at: NSPoint(x: col.minX, y: bounds.midY - size.height / 2))
        MessagesInk.line.setFill()
        NSRect(x: col.minX + ceil(size.width) + Opal.Space.small, y: bounds.midY.rounded(), width: max(col.width - size.width - Opal.Space.small, 0), height: Opal.line).fill()
    }
}
