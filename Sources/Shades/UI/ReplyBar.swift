import AppKit
import ShadesCore

@MainActor
struct ReplyBar {
    enum Face {
        case cat(UInt32?)
        case you
    }

    static let height: CGFloat = 26
    private static let face: CGFloat = 16

    var count: Int
    var faces: [Face]
    var lastReply: Date?
    var isGoing: Bool
    var workingOn: WorkingOn?
    var needsYou: Bool
    var isUnread: Bool
    private static let unreadDot: CGFloat = 8

    init(_ post: ThreadPost, in book: ChannelBook) {
        count = post.replies
        faces = post.repliers.prefix(4).map { speaker in
            speaker == .you ? .you : .cat(ChannelSpeakerLook(speaker, in: book).jacket)
        }
        lastReply = post.lastReply
        isGoing = post.isGoing
        workingOn = post.workingOn
        needsYou = post.needsYou
        isUnread = post.isUnread
    }

    var isEmpty: Bool { count == 0 && !isGoing && !needsYou }

    private func words(now: Date) -> (strong: String, soft: String) {
        var soft: [String] = []
        if count > 0, let lastReply { soft.append(CatWords.lastReply(lastReply, now: now)) }
        if isGoing { soft.append(CatWords.workingOn(workingOn, sayingItsWords: true, now: now)) }
        return (count > 0 ? CatWords.replies(count) : "", soft.joined(separator: "  ·  "))
    }

    func accessibilityWords(now: Date) -> String {
        let (strong, soft) = words(now: now)
        return [needsYou ? CatWords.needsYouLabel : nil, isUnread ? CatWords.unreadLabel : nil, strong, soft].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    func width(now: Date) -> CGFloat {
        let (strong, soft) = words(now: now)
        var width = CGFloat(faces.count) * (Self.face + 3) + 8
        if isUnread { width += Self.unreadDot + 6 }
        if needsYou { width += ceil(Self.attributed(CatWords.needsYouLabel, color: MessagesInk.badge, bold: true).size().width) + 10 }
        if !strong.isEmpty { width += ceil(Self.attributed(strong, color: MessagesInk.link, bold: true).size().width) + 8 }
        if !soft.isEmpty { width += ceil(Self.attributed(soft, color: MessagesInk.soft, bold: false).size().width) }
        return width + 8
    }

    func draw(in rect: NSRect, on view: NSView, hovering: Bool, now: Date) {
        if hovering {
            Ink.hex(Opal.controlHover).setFill()
            NSBezierPath(roundedRect: rect, xRadius: Opal.Corner.control, yRadius: Opal.Corner.control).fill()
        }
        var x = rect.minX + 4
        let faceTop = rect.midY - Self.face / 2
        for face in faces {
            let frame = NSRect(x: x, y: faceTop, width: Self.face, height: Self.face)
            switch face {
            case .cat(let jacket):
                CatStamp.draw(CatPose(frame: .sit), jacket: jacket, in: frame, on: view)
            case .you:
                if let picture = MessagesInk.pictureImage { PictureStamp.draw(picture, in: frame); break }
                ChannelSpeakerLook.drawYourSquare(in: frame.insetBy(dx: 1, dy: 1), radius: 4)
            }
            x += Self.face + 3
        }
        if !faces.isEmpty { x += 5 }
        if isUnread {
            MessagesInk.accent.setFill()
            NSBezierPath(ovalIn: NSRect(x: x, y: (rect.midY - Self.unreadDot / 2).rounded(), width: Self.unreadDot, height: Self.unreadDot)).fill()
            x += Self.unreadDot + 6
        }
        let (strong, soft) = words(now: now)
        for (text, color, bold) in [
            (needsYou ? CatWords.needsYouLabel : "", MessagesInk.badge, true),
            (strong, MessagesInk.link, true),
            (soft, MessagesInk.soft, false),
        ] where !text.isEmpty {
            let label = Self.attributed(text, color: color, bold: bold)
            let size = label.size()
            let place = NSPoint(x: x, y: rect.midY - size.height / 2)
            if x + size.width <= rect.maxX {
                label.draw(at: place)
            } else {
                label.addAttribute(.paragraphStyle, value: Self.truncating, range: NSRange(location: 0, length: label.length))
                label.draw(in: NSRect(origin: place, size: NSSize(width: max(rect.maxX - x, 0), height: size.height)))
            }
            x += ceil(size.width) + 8
        }
    }

    private static let truncating: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        return style
    }()

    private static func attributed(_ text: String, color: NSColor, bold: Bool) -> NSMutableAttributedString {
        NSMutableAttributedString(string: text, attributes: [.font: MessagesInk.font(ofSize: MessagesInk.meta + 1, weight: bold ? .semibold : .regular, tabular: true), .foregroundColor: color])
    }
}
