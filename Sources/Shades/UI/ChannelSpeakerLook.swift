import AppKit
import ShadesCore

struct ChannelSpeakerLook {
    static let otherJacket = Opal.dim
    static let yours = Opal.selected
    static let palette = Opal.kittens

    var name: String
    var hasCat: Bool
    var isYou: Bool
    var picture: NSImage?
    var jacket: UInt32?
    var bubble: UInt32?
    var light: Opal.Light?

    init(_ speaker: Speaker, in book: ChannelBook) {
        name = book.name(of: speaker)
        isYou = speaker == .you
        hasCat = !isYou
        picture = isYou ? MessagesInk.pictureImage : nil
        let own = book.status(of: speaker).flatMap { Self.color(of: $0.kitten) }
        jacket = own ?? (speaker == .someoneElse ? Self.otherJacket : nil)
        bubble = isYou ? Self.yours : own
        light = own.map(Opal.Light.of) ?? (speaker == .cat ? .shades : nil)
    }

    static func color(of kitten: Kitten) -> UInt32? {
        if let color = kitten.color { return color }
        guard kitten != KittenBoard.shades else { return nil }
        let seed = kitten.id.unicodeScalars.reduce(UInt32(0)) { $0 &* 31 &+ $1.value }
        return palette[Int(seed % UInt32(palette.count))]
    }

    var bubbleFill: NSColor { Ink.hex(body) }
    private var body: UInt32 { isYou ? Self.yours : light != nil ? Opal.cardTop : Opal.controlHover }

    @MainActor static func drawYourSquare(in rect: NSRect) {
        Opal.surface(rect, .code, fill: Ink.hex(yours), edge: MessagesInk.link)
    }

    var bubbleText: NSColor { MessagesInk.text }

    func text(fadedTo alpha: Double) -> NSColor { MessagesInk.soft }
}

extension KittenStatus.State {
    var dotColor: NSColor? { dot.map(Ink.hex) }

    var dot: UInt32? {
        switch self {
        case .working: return CatGlint.thinking(bright: true).color
        case .needsYou: return CatGlint.attention(bright: true).color
        case .idle, .notSetUp: return nil
        }
    }
}
