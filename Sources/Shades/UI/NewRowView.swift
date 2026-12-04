import AppKit

final class NewRowView: ChannelRowView {
    init(count: Int) {
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(CatWords.newMessages(count))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func fit(width: CGFloat) -> CGFloat { 24 }

    override func draw(_ dirtyRect: NSRect) {
        let label = NSAttributedString(string: CatWords.new, attributes: [
            .font: MessagesInk.font(ofSize: MessagesInk.meta, weight: .semibold),
            .foregroundColor: MessagesInk.strong,
        ])
        let size = label.size()
        let right = bounds.width - Self.margin
        Opal.rimLine(in: NSRect(x: Self.margin, y: bounds.midY.rounded(), width: max(right - size.width - 8 - Self.margin, 0), height: 1))
        label.draw(at: NSPoint(x: right - size.width, y: bounds.midY - size.height / 2))
    }
}
