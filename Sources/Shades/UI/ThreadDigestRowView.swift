import AppKit
import ShadesCore

final class ThreadDigestRowView: ChannelRowView {
    private static let digestCat: CGFloat = 24
    private static let lines = 2

    var onPress: (() -> Void)?
    var onMarkRead: (() -> Void)?
    var onMarkUnread: (() -> Void)?
    private let digest: ThreadDigest
    private let channel: String
    private let said: [(look: ChannelSpeakerLook, message: ChannelMessage)]
    private let now: () -> Date
    private var blocks: [(top: CGFloat, height: CGFloat)] = []
    private var cachedTexts: (textSize: TextSize, fontFamily: String?, values: [NSAttributedString])?
    private var fitted: (width: CGFloat, textSize: TextSize, fontFamily: String?, height: CGFloat)?

    init(digest: ThreadDigest, in book: ChannelBook, now: @escaping () -> Date) {
        self.digest = digest
        self.now = now
        channel = digest.channel.map(book.name) ?? book.title(ofThread: digest.threadID)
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

    private static let pad = Opal.Space.small
    private static var headHeight: CGFloat { TypeRole.name.line }

    private func texts() -> [NSAttributedString] {
        let size = MessagesInk.textSize
        let font = MessagesInk.fontFamily
        if let cachedTexts, cachedTexts.textSize == size, cachedTexts.fontFamily == font {
            return cachedTexts.values
        }
        let values = said.map { _, message in
            TypeRole.body.words((message.text ?? message.failure ?? CatWords.stillGoing).replacingOccurrences(of: "\n", with: " "), MessagesInk.text)
        }
        cachedTexts = (size, font, values)
        return values
    }

    override func fit(width: CGFloat) -> CGFloat {
        let size = MessagesInk.textSize
        let font = MessagesInk.fontFamily
        if let fitted, abs(fitted.width - width) < 0.5, fitted.textSize == size, fitted.fontFamily == font {
            return fitted.height
        }
        let room = max(width - Self.textLeft - Self.margin, 60)
        let most = ceil(TypeRole.body.line * CGFloat(Self.lines))
        var y = Self.pad + TypeRole.label.line + Opal.Space.snug
        let rendered = texts()
        blocks = rendered.map { attributed in
            let measured = attributed.boundingRect(with: NSSize(width: room, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height
            let height = min(ceil(measured), most)
            defer { y += Self.headHeight + height + Self.pad }
            return (y + Self.headHeight, height)
        }
        if digest.more > 0 { y += TypeRole.count.line + Opal.Space.tight }
        let total = y + Self.pad
        fitted = (width, size, font, total)
        return total
    }

    override func draw(_ dirtyRect: NSRect) {
        if let highlight {
            highlight.setFill()
            NSBezierPath(bounds.insetBy(dx: Self.edge.width, dy: Self.edge.height), .control).fill()
        }
        MessagesInk.line.setFill()
        NSRect(x: Self.margin, y: bounds.height - Opal.line, width: bounds.width - Self.margin * 2, height: Opal.line).fill()

        var x = Self.catLeft
        let name = (digest.isUnread ? TypeRole.label.strong : .label).words(channel, digest.isUnread ? MessagesInk.strong : MessagesInk.soft)
        if digest.isUnread {
            let dot: CGFloat = 8
            MessagesInk.accent.setFill()
            NSBezierPath(ovalIn: NSRect(x: x, y: Self.pad + (name.size().height - dot) / 2, width: dot, height: dot)).fill()
            x += dot + Opal.Space.snug
        }
        name.draw(at: NSPoint(x: x, y: Self.pad))

        let room = max(bounds.width - Self.textLeft - Self.margin, 60)
        let rendered = texts()
        for (index, ((look, message), block)) in zip(said, blocks).enumerated() {
            let cat = NSRect(x: Self.catLeft + Self.catSide - Self.digestCat, y: block.top - Self.headHeight, width: Self.digestCat, height: Self.digestCat)
            if look.hasCat, let light = look.light {
                Opal.tile(in: cat, light: light)
                CatStamp.draw(CatPose(frame: .sit), jacket: look.jacket, in: cat.insetBy(dx: Opal.Space.tight, dy: Opal.Space.tight), on: self)
            } else if look.hasCat {
                CatStamp.draw(CatPose(frame: .sit), jacket: look.jacket, in: cat, on: self)
            } else if let picture = look.picture {
                PictureStamp.draw(picture, in: cat.insetBy(dx: 1, dy: 1))
            } else {
                ChannelSpeakerLook.drawYourSquare(in: cat.insetBy(dx: Opal.Space.tight, dy: Opal.Space.tight))
            }
            let time = message.at.formatted(date: .omitted, time: .shortened)
            TypeRole.name.line([(look.name, .name, MessagesInk.strong), ("  \(time)", .time, MessagesInk.soft)]).draw(in: NSRect(x: Self.textLeft, y: block.top - Self.headHeight, width: room, height: Self.headHeight))
            rendered[index].draw(with: NSRect(x: Self.textLeft, y: block.top, width: room, height: block.height), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
        if digest.more > 0, let last = blocks.last {
            TypeRole.count.words(CatWords.moreReplies(digest.more), MessagesInk.link).draw(at: NSPoint(x: Self.textLeft, y: last.top + last.height + Opal.Space.snug))
        }
        drawFocus()
    }
}
