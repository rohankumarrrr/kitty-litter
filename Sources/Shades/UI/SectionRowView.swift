import AppKit

final class SectionRowView: ChannelRowView {
    private let title: String
    let clear: QuietButton?

    init(title: String, onClear: (() -> Void)?) {
        self.title = title
        clear = onClear.map { QuietButton("Clear", style: .text, size: .small, onPress: $0) }
        super.init(frame: .zero)
        if let clear { addSubview(clear) }
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func fit(width: CGFloat) -> CGFloat {
        let height = TypeRole.label.line + Opal.Space.roomy
        let size = clear?.frame.size ?? .zero
        clear?.frame.origin = NSPoint(x: width - Self.margin - size.width + Opal.Space.small, y: ((height - size.height) / 2).rounded())
        return height
    }

    override var takesFocus: Bool { clear != nil }

    override func draw(_ dirtyRect: NSRect) {
        TypeRole.label.words(title, MessagesInk.labelColor).draw(at: NSPoint(x: Self.catLeft, y: (bounds.height - TypeRole.label.line) / 2))
        drawFocus()
    }
}
