import AppKit

final class CardRowView: ChannelRowView {
    struct Button {
        var title: String
        var isWayOut = false
        var isPicked: Bool? = nil
        var isArmed = true
        var action: () -> Void
    }

    private static let pad = Opal.Space.small
    private static var wordsTop: CGFloat { pad + TypeRole.name.line + Opal.Space.hair }
    private static let buttonHeight = QuietButton.Size.small.height

    let buttons: [QuietButton]
    private let look: ChannelSpeakerLook
    private let heading: String
    private let at: Date?
    private let words: ChannelTextBlock
    private let answer: ChannelTextBlock?
    private let footer: String?
    private var answerTop: CGFloat = 0
    private var footerTop: CGFloat = 0

    init(look: ChannelSpeakerLook, heading: String, at: Date?, text: String, answer: String? = nil, footer: String? = nil, buttons: [Button]) {
        self.look = look
        self.heading = heading
        self.at = at
        let drawn = ChannelMarkdown.attributed(text, as: .body)
        let answered = answer.map { ChannelMarkdown.attributed($0, as: .body) }
        words = ChannelTextBlock(drawn)
        self.answer = answered.map(ChannelTextBlock.init)
        self.footer = footer
        self.buttons = buttons.map { button in
            let view = QuietButton(button.title, style: button.isWayOut ? .text : button.isPicked == true ? .filled : .plain, size: .small, onPress: button.action)
            view.isArmed = button.isArmed
            if let picked = button.isPicked {
                view.setAccessibilityRole(.checkBox)
                view.setAccessibilityValue(picked ? 1 : 0)
            }
            return view
        }
        super.init(frame: .zero)
        self.buttons.forEach(addSubview)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel([heading, drawn.string, answered?.string, footer].compactMap { $0 }.joined(separator: ", "))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var textBlocks: [ChannelTextBlock] { [words, answer].compactMap { $0 } }
    override var takesFocus: Bool { true }

    override func fit(width: CGFloat) -> CGFloat {
        let room = max(width - Self.textLeft - Self.margin, 60)
        var bottom = Self.wordsTop + words.fit(width: room)
        words.place(at: NSPoint(x: Self.textLeft, y: Self.wordsTop), in: self)
        if let answer {
            answerTop = bottom + Opal.Space.small
            bottom = answerTop + answer.fit(width: room - Opal.Space.medium)
            answer.place(at: NSPoint(x: Self.textLeft + Opal.Space.medium, y: answerTop), in: self)
        }
        if footer != nil {
            footerTop = bottom + Opal.Space.tight
            bottom = footerTop + TypeRole.caption.line
        }
        bottom += Opal.Space.small
        var x = Self.textLeft
        for button in buttons {
            if x > Self.textLeft, x + button.frame.width > width - Self.margin {
                x = Self.textLeft
                bottom += Self.buttonHeight + Opal.Space.snug
            }
            button.frame.origin = NSPoint(x: x, y: bottom)
            x += button.frame.width + Opal.Space.snug
        }
        if !buttons.isEmpty { bottom += Self.buttonHeight }
        return max(bottom + Self.pad + Opal.Space.tight, Self.pad * 2 + Self.catSide)
    }

    override func draw(_ dirtyRect: NSRect) {
        let tile = NSRect(x: Self.catLeft, y: Self.pad, width: Self.catSide, height: Self.catSide)
        Opal.tile(in: tile, light: look.light ?? .shades)
        CatStamp.draw(CatPose(frame: .sit, glint: .attention(bright: true)), jacket: look.jacket, in: tile.insetBy(dx: Opal.Space.tight, dy: Opal.Space.tight), on: self)

        let left = Self.textLeft
        var right = bounds.width - Self.margin
        if let at {
            let time = TypeRole.time.words(CatWords.age(of: at, now: Date()), MessagesInk.soft)
            right -= ceil(time.size().width)
            time.draw(at: NSPoint(x: right, y: Self.pad + (TypeRole.name.line - TypeRole.time.line) / 2))
            right -= Opal.Space.small
        }
        TypeRole.name.words(heading, MessagesInk.strong, cut: .byTruncatingTail)
            .draw(in: NSRect(x: left, y: Self.pad, width: max(right - left, 40), height: TypeRole.name.line))

        if let answer {
            MessagesInk.line.setFill()
            NSRect(x: left, y: answerTop, width: Opal.Space.hair, height: answer.height).fill()
        }
        if let footer {
            TypeRole.caption.words(footer, MessagesInk.soft).draw(at: NSPoint(x: left, y: footerTop))
        }
        drawFocus()
    }
}
