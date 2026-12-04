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

    override func fit(width: CGFloat) -> CGFloat { TypeRole.label.line + Opal.Space.small }

    override func draw(_ dirtyRect: NSRect) {
        let label = TypeRole.label.words(CatWords.new, MessagesInk.strong)
        let size = label.size()
        let right = bounds.width - Self.margin
        Opal.rimLine(in: NSRect(x: Self.margin, y: bounds.midY.rounded(), width: max(right - size.width - Opal.Space.small - Self.margin, 0), height: Opal.line))
        label.draw(at: NSPoint(x: right - size.width, y: bounds.midY - size.height / 2))
    }
}
