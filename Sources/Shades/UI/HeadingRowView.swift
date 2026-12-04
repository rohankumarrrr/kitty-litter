import AppKit
import ShadesCore

final class HeadingRowView: ChannelRowView {
    private let status: KittenStatus

    init(status: KittenStatus) {
        self.status = status
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel("\(status.kitten.name), \(status.kitten.role), \(CatWords.kittenState(status.state))")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private static let top = Opal.Space.large

    override func fit(width: CGFloat) -> CGFloat { Self.top + TypeRole.name.line + TypeRole.caption.line + Opal.Space.small }

    override func draw(_ dirtyRect: NSRect) {
        let color = ChannelSpeakerLook.color(of: status.kitten)
        let tile = NSRect(x: Self.catLeft, y: Self.top + ((TypeRole.name.line + TypeRole.caption.line - Self.catSide) / 2).rounded(), width: Self.catSide, height: Self.catSide)
        Opal.tile(in: tile, light: color.map(Opal.Light.of) ?? .shades)
        CatStamp.draw(status.pose(tick: 0), jacket: color, in: tile.insetBy(dx: Opal.Space.tight, dy: Opal.Space.tight), on: self)
        let width = bounds.width - Self.textLeft - Self.margin
        TypeRole.name.words(status.kitten.name, MessagesInk.strong, cut: .byTruncatingTail)
            .draw(in: NSRect(x: Self.textLeft, y: Self.top, width: width, height: TypeRole.name.line))
        TypeRole.caption.words("\(status.kitten.role) · \(CatWords.kittenState(status.state))", MessagesInk.soft, cut: .byTruncatingTail)
            .draw(in: NSRect(x: Self.textLeft, y: Self.top + TypeRole.name.line, width: width, height: TypeRole.caption.line))
    }
}
