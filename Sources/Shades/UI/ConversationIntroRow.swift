import AppKit
import ShadesCore

final class ConversationIntroRow: ChannelRowView {
    private static let tileSide: CGFloat = Opal.Space.section * 2
    private static let introCatSide: CGFloat = Opal.Space.block * 2
    private static let haloReach: CGFloat = Opal.Space.row + Opal.Space.large
    private static let dotStep: CGFloat = Opal.Space.small
    private static let dotSide: CGFloat = Opal.Space.hair
    private static let maxDescriptionWidth: CGFloat = 440

    let title: String
    let subtitle: String?
    let look: ChannelSpeakerLook

    private var tileFrame = NSRect.zero
    private var titleFrame = NSRect.zero
    private var subtitleFrame = NSRect.zero
    private var fittedWidth: CGFloat?
    private var fittedHeight: CGFloat = 0

    init(title: String, subtitle: String?, look: ChannelSpeakerLook) {
        self.title = title
        self.subtitle = subtitle?.isEmpty == false ? subtitle : nil
        self.look = look
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel([title, self.subtitle].compactMap { $0 }.joined(separator: ", "))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var titleText: NSAttributedString {
        TypeRole.intro.words(title, MessagesInk.strong, align: .center)
    }

    private var subtitleText: NSAttributedString? {
        subtitle.map { TypeRole.body.words($0, MessagesInk.soft, align: .center) }
    }

    override func fit(width: CGFloat) -> CGFloat {
        if fittedWidth == width { return fittedHeight }
        let col = Self.column(in: width)
        var y = Opal.Space.large
        tileFrame = NSRect(
            x: (col.midX - Self.tileSide / 2).rounded(),
            y: y,
            width: Self.tileSide,
            height: Self.tileSide
        )
        y = tileFrame.maxY + Opal.Space.roomy
        let titleHeight = ceil(titleText.boundingRect(with: NSSize(width: col.width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height)
        titleFrame = NSRect(x: col.minX, y: y, width: col.width, height: max(titleHeight, TypeRole.intro.line))
        y = titleFrame.maxY
        if let subtitleText {
            y += Opal.Space.tight
            let descWidth = min(col.width, Self.maxDescriptionWidth)
            let rawHeight = ceil(subtitleText.boundingRect(with: NSSize(width: descWidth, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height)
            let descHeight = min(rawHeight, TypeRole.body.line * 2)
            subtitleFrame = NSRect(
                x: (col.midX - descWidth / 2).rounded(),
                y: y,
                width: descWidth,
                height: descHeight
            )
            y = subtitleFrame.maxY
        } else {
            subtitleFrame = .zero
        }
        y += Opal.Space.small
        fittedWidth = width
        fittedHeight = y
        return y
    }

    override func draw(_ dirtyRect: NSRect) {
        drawHalo(around: tileFrame)
        Opal.tile(in: tileFrame, light: look.light ?? .shades)
        let catRect = NSRect(
            x: (tileFrame.midX - Self.introCatSide / 2).rounded(),
            y: (tileFrame.midY - Self.introCatSide / 2).rounded(),
            width: Self.introCatSide,
            height: Self.introCatSide
        )
        CatStamp.draw(CatPose(frame: .sit), jacket: look.jacket, in: catRect, on: self)
        titleText.draw(in: titleFrame)
        if let subtitleText, subtitleFrame.height > 0 {
            subtitleText.draw(with: subtitleFrame, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
    }

    private func drawHalo(around tile: NSRect) {
        let half = tile.width / 2
        let outer = half + Self.haloReach
        let steps = Int(ceil(outer / Self.dotStep))
        for row in -steps...steps {
            for col in -steps...steps {
                let dx = CGFloat(col) * Self.dotStep
                let dy = CGFloat(row) * Self.dotStep
                let dist = hypot(dx, dy)
                guard dist > half + Opal.Space.tight, dist <= outer else { continue }
                let share = 1 - (dist - half) / Self.haloReach
                MessagesInk.faint.withAlphaComponent(share * 0.5).setFill()
                let dot = NSRect(
                    x: tile.midX + dx - Self.dotSide / 2,
                    y: tile.midY + dy - Self.dotSide / 2,
                    width: Self.dotSide,
                    height: Self.dotSide
                )
                NSBezierPath(ovalIn: dot).fill()
            }
        }
    }
}
