import AppKit
import ShadesCore

enum MessagesInk {
    static var textSize: TextSize = .standard
    static var fontFamily: String?
    static let defaultFont = Settings.defaultMessagesFont
    // Outside the repo: no font family name reaches the system's own faces, so these go by design.
    static let systemFaces: [(name: String, design: NSFontDescriptor.SystemDesign)] = [
        ("SF Pro", .default), ("New York", .serif), ("SF Pro Rounded", .rounded), ("SF Mono", .monospaced),
    ]

    static var picture: Data? {
        didSet {
            pictureImage = picture.flatMap(NSImage.init(data:))
            pictureDataURI = picture.map { "data:image/jpeg;base64,\($0.base64EncodedString())" }
        }
    }
    private(set) static var pictureImage: NSImage?
    private(set) static var pictureDataURI: String?

    static let paper = Ink.hex(Opal.page)
    static let sidebar = Ink.hex(Opal.chrome)
    static let raised = Ink.hex(Opal.raised)
    static let strong = Ink.hex(Opal.white)
    static let text = Ink.hex(Opal.body)
    static let soft = Ink.hex(Opal.secondary)
    static let dim = Ink.hex(Opal.dim)
    static let faint = Ink.hex(Opal.faint)
    static let labelColor = Ink.hex(Opal.mix(Opal.page, Opal.white, Opal.labelAlpha))
    static let line = Ink.hex(Opal.border)
    static let fieldEdge = Ink.hex(Opal.fieldEdge)
    static let control = Ink.hex(Opal.control)
    static let controlHover = Ink.hex(Opal.controlHover)
    static let scrim = Ink.hex(Opal.black).withAlphaComponent(0.8)
    static let hover = Ink.hex(Opal.raised)
    static let press = Ink.hex(Opal.selected)
    static let tintHover = text.withAlphaComponent(0.05)
    static let tintOpen = text.withAlphaComponent(0.07)
    static let stripMuted = text.withAlphaComponent(0.75)
    static let panelLabel = text.withAlphaComponent(0.7)
    static let accent = Ink.hex(Opal.violet)
    static let onAccent = Ink.hex(Opal.white)
    static let link = Ink.hex(Opal.lilac)
    static let danger = Ink.hex(Opal.errorText)
    static let dangerSurface = Ink.hex(Opal.errorSurface)
    static let good = Ink.hex(Opal.good)
    static let warning = Ink.hex(Opal.warning)
    static let pill = Ink.hex(Opal.raised)
    static let pillText = Ink.hex(Opal.body)
    static let badge = Ink.hex(Opal.error)
    static let onBadge = Ink.hex(Opal.page)

    static func selection(on words: NSColor) -> [NSAttributedString.Key: Any] {
        let srgb = words.usingColorSpace(.sRGB) ?? text
        let rgb = [srgb.redComponent, srgb.greenComponent, srgb.blueComponent]
            .reduce(UInt32(0)) { $0 << 8 | UInt32((min(max($1, 0), 1) * 255).rounded()) }
        let isLight = Opal.contrast(rgb, Opal.page) >= Opal.contrast(rgb, Opal.white)
        return isLight ? [.backgroundColor: accent, .foregroundColor: paper] : [.backgroundColor: paper, .foregroundColor: text]
    }
}
