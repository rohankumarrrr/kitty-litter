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

    private static var subTop: CGFloat { 14 + MessagesInk.body + 5 }

    override func fit(width: CGFloat) -> CGFloat { Self.subTop + MessagesInk.meta + 9 }

    override func draw(_ dirtyRect: NSRect) {
        let color = ChannelSpeakerLook.color(of: status.kitten)
        let tile = NSRect(x: Self.catLeft, y: 14, width: 32, height: 32)
        Opal.tile(in: tile, light: color.map(Opal.Light.of) ?? .shades)
        CatStamp.draw(status.pose(tick: 0), jacket: color, in: tile.insetBy(dx: 4, dy: 4), on: self)
        let truncating = NSMutableParagraphStyle()
        truncating.lineBreakMode = .byTruncatingTail
        let width = bounds.width - Self.textLeft - Self.margin
        NSAttributedString(string: status.kitten.name, attributes: [
            .font: MessagesInk.font(ofSize: MessagesInk.body, weight: .semibold),
            .foregroundColor: MessagesInk.text,
            .paragraphStyle: truncating,
        ]).draw(in: NSRect(x: Self.textLeft, y: 14, width: width, height: MessagesInk.body + 4))
        NSAttributedString(string: "\(status.kitten.role) · \(CatWords.kittenState(status.state))", attributes: [
            .font: MessagesInk.font(ofSize: MessagesInk.meta),
            .foregroundColor: MessagesInk.soft,
            .paragraphStyle: truncating,
        ]).draw(in: NSRect(x: Self.textLeft, y: Self.subTop, width: width, height: MessagesInk.meta + 3))
    }
}
