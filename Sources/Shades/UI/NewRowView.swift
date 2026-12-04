import AppKit

final class NewRowView: ChannelRowView {
    private(set) var isFaded = false

    init(count: Int) {
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(CatWords.newMessages(count))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func fadeOut() {
        guard !isFaded else { return }
        isFaded = true
        if let layer { Motion.change(layer, .arrive, .opacity(0)) }
    }

    override func fit(width: CGFloat) -> CGFloat { TypeRole.label.line + Opal.Space.small }

    override func draw(_ dirtyRect: NSRect) {
        let col = Self.column(in: bounds.width)
        let label = TypeRole.label.words(CatWords.new, MessagesInk.strong)
        let size = label.size()
        Opal.rimLine(in: NSRect(x: col.minX, y: bounds.midY.rounded(), width: max(col.width - size.width - Opal.Space.small, 0), height: Opal.line))
        label.draw(at: NSPoint(x: col.maxX - size.width, y: bounds.midY - size.height / 2))
    }
}
