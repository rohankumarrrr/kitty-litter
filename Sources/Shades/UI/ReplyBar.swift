import AppKit
import ShadesCore

@MainActor
struct ReplyBar {
    enum Face {
        case cat(UInt32?)
        case you
    }

    static var height: CGFloat { max(TypeRole.label.line + Opal.Space.cozy, 26) }
    private static let face: CGFloat = 16
    private static let faceGap = Opal.Space.hair
    private static let gap = Opal.Space.small

    var count: Int
    var faces: [Face]
    var lastReply: Date?
    var isGoing: Bool
    var workingOn: WorkingOn?
    var needsYou: Bool
    var isUnread: Bool
    private static let unreadDot: CGFloat = 8
    private static let side = Opal.Space.tight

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
        var width = Self.side * 2
        if !faces.isEmpty { width += CGFloat(faces.count) * (Self.face + Self.faceGap) + Opal.Space.snug }
        if isUnread { width += Self.unreadDot + Self.gap }
        for text in [needsYou ? CatWords.needsYouLabel : "", strong] where !text.isEmpty {
            width += ceil(TypeRole.count.words(text, MessagesInk.link).size().width) + Self.gap
        }
        if !soft.isEmpty { width += ceil(TypeRole.time.words(soft, MessagesInk.soft).size().width) }
        return width
    }

    func draw(in rect: NSRect, on view: NSView, hovering: Bool, now: Date) {
        if hovering {
            Ink.hex(Opal.controlHover).setFill()
            NSBezierPath(rect, .control).fill()
        }
        var x = rect.minX + Self.side
        let faceTop = rect.midY - Self.face / 2
        for face in faces {
            let frame = NSRect(x: x, y: faceTop, width: Self.face, height: Self.face)
            switch face {
            case .cat(let jacket):
                CatStamp.draw(CatPose(frame: .sit), jacket: jacket, in: frame, on: view)
            case .you:
                if let picture = MessagesInk.pictureImage { PictureStamp.draw(picture, in: frame); break }
                ChannelSpeakerLook.drawYourSquare(in: frame.insetBy(dx: 1, dy: 1))
            }
            x += Self.face + Self.faceGap
        }
        if !faces.isEmpty { x += Opal.Space.snug }
        if isUnread {
            MessagesInk.accent.setFill()
            NSBezierPath(ovalIn: NSRect(x: x, y: (rect.midY - Self.unreadDot / 2).rounded(), width: Self.unreadDot, height: Self.unreadDot)).fill()
            x += Self.unreadDot + Self.gap
        }
        let (strong, soft) = words(now: now)
        for (text, color, role) in [
            (needsYou ? CatWords.needsYouLabel : "", MessagesInk.badge, TypeRole.count),
            (strong, MessagesInk.link, .count),
            (soft, MessagesInk.soft, .time),
        ] where !text.isEmpty {
            let label = role.words(text, color)
            let size = label.size()
            let place = NSPoint(x: x, y: rect.midY - size.height / 2)
            if x + size.width <= rect.maxX {
                label.draw(at: place)
            } else {
                role.words(text, color, cut: .byTruncatingTail).draw(in: NSRect(origin: place, size: NSSize(width: max(rect.maxX - x, 0), height: size.height)))
            }
            x += ceil(size.width) + Self.gap
        }
    }
}
