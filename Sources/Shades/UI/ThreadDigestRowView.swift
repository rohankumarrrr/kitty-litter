import AppKit
import ShadesCore

final class ThreadDigestRowView: ChannelRowView {
    private static let catSide: CGFloat = 22
    private static let lines = 2

    var onPress: (() -> Void)?
    var onMarkRead: (() -> Void)?
    var onMarkUnread: (() -> Void)?
    private let digest: ThreadDigest
    private let channel: String
    private let said: [(look: ChannelSpeakerLook, message: ChannelMessage)]
    private let now: () -> Date
    private var blocks: [(top: CGFloat, height: CGFloat)] = []

    init(digest: ThreadDigest, in book: ChannelBook, now: @escaping () -> Date) {
        self.digest = digest
        self.now = now
        channel = book.name(of: digest.channel)
        said = ([digest.parent] + [digest.latest].compactMap { $0 }).map { (ChannelSpeakerLook($0.speaker, in: book), $0) }
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        let words = said.map { "\($0.look.name): \($0.message.text ?? "")" }
        setAccessibilityLabel(([channel, digest.isUnread ? "unread" : nil] + words + [digest.more > 0 ? CatWords.moreReplies(digest.more) : nil]).compactMap { $0 }.joined(separator: ", "))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isPressable: Bool { true }
    override func press() { onPress?() }

    override var actions: [(name: String, run: () -> Void)] {
        let all: [(name: String, run: (() -> Void)?)] = [
            (CatWords.threadTitle, onPress),
            (CatWords.markRead, onMarkRead),
            (CatWords.markUnread, onMarkUnread),
        ]
        return all.compactMap { action in action.run.map { (action.name, $0) } }
    }

    private static var textFont: NSFont { MessagesInk.font(ofSize: MessagesInk.body) }
    private static var headHeight: CGFloat { MessagesInk.meta + 7 }

    private func text(_ message: ChannelMessage) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        let words = (message.text ?? message.failure ?? CatWords.stillGoing).replacingOccurrences(of: "\n", with: " ")
        return NSAttributedString(string: words, attributes: [.font: Self.textFont, .foregroundColor: MessagesInk.text, .paragraphStyle: paragraph])
    }

    override func fit(width: CGFloat) -> CGFloat {
        let room = max(width - Self.textLeft - Self.margin, 60)
        let most = ceil(Self.textFont.boundingRectForFont.height) * CGFloat(Self.lines)
        var y = MessagesInk.meta + 21
        blocks = said.map { _, message in
            let measured = text(message).boundingRect(with: NSSize(width: room, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height
            let height = min(ceil(measured), most)
            defer { y += Self.headHeight + height + 8 }
            return (y + Self.headHeight, height)
        }
        if digest.more > 0 { y += Self.headHeight }
        return y + 8
    }

    override func draw(_ dirtyRect: NSRect) {
        if let highlight {
            highlight.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 8, dy: 2), xRadius: Opal.Corner.control, yRadius: Opal.Corner.control).fill()
        }
        MessagesInk.line.setFill()
        NSRect(x: Self.margin, y: bounds.height - 1, width: bounds.width - Self.margin * 2, height: 1).fill()

        var x = Self.catLeft
        let name = NSAttributedString(string: channel, attributes: [
            .font: MessagesInk.font(ofSize: MessagesInk.meta + 1, weight: digest.isUnread ? .bold : .semibold),
            .foregroundColor: digest.isUnread ? MessagesInk.strong : MessagesInk.text,
        ])
        if digest.isUnread {
            MessagesInk.accent.setFill()
            NSBezierPath(ovalIn: NSRect(x: x, y: 10 + (name.size().height - 8) / 2, width: 8, height: 8)).fill()
            x += 14
        }
        name.draw(at: NSPoint(x: x, y: 10))

        let truncating = NSMutableParagraphStyle()
        truncating.lineBreakMode = .byTruncatingTail
        let room = max(bounds.width - Self.textLeft - Self.margin, 60)
        for ((look, message), block) in zip(said, blocks) {
            let cat = NSRect(x: Self.catLeft + 8, y: block.top - 16, width: Self.catSide, height: Self.catSide)
            if look.hasCat, let light = look.light {
                Opal.tile(in: cat, light: light)
                CatStamp.draw(CatPose(frame: .sit), jacket: look.jacket, in: cat.insetBy(dx: 3, dy: 3), on: self)
            } else if look.hasCat {
                CatStamp.draw(CatPose(frame: .sit), jacket: look.jacket, in: cat, on: self)
            } else if let picture = look.picture {
                PictureStamp.draw(picture, in: cat.insetBy(dx: 1, dy: 1))
            } else {
                ChannelSpeakerLook.drawYourSquare(in: cat.insetBy(dx: 3, dy: 3), radius: 5)
            }
            let head = NSMutableAttributedString(string: look.name, attributes: [.font: MessagesInk.font(ofSize: MessagesInk.meta + 1, weight: .semibold), .foregroundColor: MessagesInk.text])
            head.append(NSAttributedString(string: "  \(message.at.formatted(date: .omitted, time: .shortened))", attributes: [.font: MessagesInk.font(ofSize: MessagesInk.meta), .foregroundColor: MessagesInk.soft]))
            head.addAttribute(.paragraphStyle, value: truncating, range: NSRange(location: 0, length: head.length))
            head.draw(in: NSRect(x: Self.textLeft, y: block.top - Self.headHeight + 1, width: room, height: Self.headHeight - 2))
            text(message).draw(with: NSRect(x: Self.textLeft, y: block.top, width: room, height: block.height), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
        if digest.more > 0, let last = blocks.last {
            NSAttributedString(string: CatWords.moreReplies(digest.more), attributes: [
                .font: MessagesInk.font(ofSize: MessagesInk.meta + 1, weight: .semibold, tabular: true),
                .foregroundColor: MessagesInk.link,
            ]).draw(at: NSPoint(x: Self.textLeft, y: last.top + last.height + 6))
        }
        drawFocus()
    }
}
