import AppKit

final class NoteRowView: ChannelRowView {
    private let block: ChannelTextBlock
    private let isCentered: Bool

    init(text: String, isCentered: Bool) {
        self.isCentered = isCentered
        block = ChannelTextBlock(TypeRole.body.words(text, MessagesInk.soft, align: isCentered ? .center : .left))
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(text)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var textBlocks: [ChannelTextBlock] { [block] }

    override func fit(width: CGFloat) -> CGFloat {
        let col = Self.column(in: width)
        let left = isCentered ? col.minX : Self.textLeft
        let room = isCentered ? col.width : max(width - Self.textLeft - Self.margin, 60)
        let height = block.fit(width: room)
        block.place(at: NSPoint(x: left, y: Opal.Space.snug), in: self)
        return height + Opal.Space.snug * 2
    }
}
