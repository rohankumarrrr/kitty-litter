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

    override func fit(width: CGFloat) -> CGFloat { TypeRole.caption.line + Opal.Space.small * 2 }

    override func draw(_ dirtyRect: NSRect) {
        let col = Self.column(in: bounds.width)
        let label = TypeRole.caption.words(CatWords.day(date, now: now()), MessagesInk.soft, align: .center)
        label.draw(in: NSRect(x: col.minX, y: ((bounds.height - TypeRole.caption.line) / 2).rounded(), width: col.width, height: TypeRole.caption.line))
    }
}
