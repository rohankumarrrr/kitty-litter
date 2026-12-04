import AppKit
import ShadesCore

struct TypeRole: Hashable {
    static let caption = TypeRole(12, 16)
    static let label = TypeRole(12, 16, .medium)
    static let count = TypeRole(12, 16, .medium, tabular: true)
    static let time = TypeRole(12, 16, tabular: true)
    static let keys = TypeRole(12, 16, tracking: 0.1)
    static let section = TypeRole(12, 16, .medium, tracking: -0.025)

    static let body = TypeRole(14, 20)
    static let name = TypeRole(14, 20, .medium)
    static let thread = TypeRole(14, 20, tracking: -0.01)
    static let unread = TypeRole(14, 20, .semibold, tracking: -0.01)

    static let said = TypeRole(15, 22.5)
    static let reply = TypeRole(15, 25.5)
    static let heading1 = TypeRole(20, 26, .semibold)
    static let heading2 = TypeRole(18, 25, .semibold)
    static let heading3 = TypeRole(16, 23.5, .semibold)

    static let title = TypeRole(16, 24, .medium)
    static let panel = TypeRole(16, 24, .semibold, tracking: -0.025)
    static let page = TypeRole(24, 32, .semibold, tracking: -0.025)
    static let intro = TypeRole(30, 36, .bold, tracking: -0.025)
    static let figure = TypeRole(30, 36, .semibold, tracking: 0.05, tabular: true)

    static let code = TypeRole(14, 20, mono: true)
    static let smallCode = TypeRole(12, 16, mono: true)

    static let all: [(name: String, role: TypeRole)] = [
        ("caption", caption), ("label", label), ("count", count), ("time", time), ("keys", keys), ("section", section),
        ("body", body), ("name", name), ("thread", thread), ("unread", unread),
        ("said", said), ("reply", reply), ("heading1", heading1), ("heading2", heading2), ("heading3", heading3),
        ("title", title), ("panel", panel), ("page", page), ("intro", intro), ("figure", figure),
        ("code", code), ("smallCode", smallCode),
    ]

    private let points: CGFloat
    private let leading: CGFloat
    private var weight: NSFont.Weight
    private let tracking: CGFloat
    private var isTabular: Bool
    private let isMono: Bool
    private var isItalic = false

    private init(_ points: CGFloat, _ leading: CGFloat, _ weight: NSFont.Weight = .regular, tracking: CGFloat = 0, tabular: Bool = false, mono: Bool = false) {
        self.points = points
        self.leading = leading
        self.weight = weight
        self.tracking = tracking
        isTabular = tabular
        isMono = mono
    }
}

extension TypeRole {
    static func bodySize(at size: TextSize) -> Int {
        switch size {
        case .small: 13
        case .standard: 14
        case .large: 16
        case .larger: 18
        }
    }

    private struct Setting: Hashable {
        var role: TypeRole
        var textSize: TextSize
        var family: String?
    }

    private struct Cut {
        var font: NSFont
        var line: CGFloat
        var lift: CGFloat
    }

    private static var cuts: [Setting: Cut] = [:]

    private var cut: Cut {
        let setting = Setting(role: self, textSize: MessagesInk.textSize, family: MessagesInk.fontFamily)
        if let cut = Self.cuts[setting] { return cut }
        let scale = CGFloat(Self.bodySize(at: setting.textSize)) / CGFloat(Self.bodySize(at: .standard))
        let toHalves = { (value: CGFloat) in (value * scale * 2).rounded() / 2 }
        let font = font(ofSize: toHalves(points), family: setting.family)
        let natural = NSLayoutManager().defaultLineHeight(for: font)
        let line = max(toHalves(leading), natural)
        let cut = Cut(font: font, line: line, lift: (line - natural) / 2)
        Self.cuts[setting] = cut
        return cut
    }

    private func font(ofSize size: CGFloat, family: String?) -> NSFont {
        var font = isMono ? NSFont.monospacedSystemFont(ofSize: size, weight: weight) : Self.face(ofSize: size, weight: weight, family: family)
        if isItalic { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
        guard isTabular else { return font }
        let digits = font.fontDescriptor.addingAttributes([.featureSettings: [[
            NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType,
            NSFontDescriptor.FeatureKey.selectorIdentifier: kMonospacedNumbersSelector,
        ]]])
        return NSFont(descriptor: digits, size: size) ?? font
    }

    private static func face(ofSize size: CGFloat, weight: NSFont.Weight, family: String?) -> NSFont {
        let system = NSFont.systemFont(ofSize: size, weight: weight)
        guard let family else { return system }
        if let face = MessagesInk.systemFaces.first(where: { $0.name == family }) {
            return system.fontDescriptor.withDesign(face.design).flatMap { NSFont(descriptor: $0, size: size) } ?? system
        }
        let descriptor = NSFontDescriptor(fontAttributes: [.family: family, .traits: [NSFontDescriptor.TraitKey.weight: weight.rawValue]])
        guard let font = NSFont(descriptor: descriptor, size: size), font.familyName == family else { return system }
        return font
    }

    var font: NSFont { cut.font }
    var line: CGFloat { cut.line }

    func sample(in family: String?) -> NSFont {
        font(ofSize: font.pointSize, family: family)
    }

    func placeholder(_ text: String) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: MessagesInk.soft])
    }

    var strong: TypeRole {
        var role = self
        role.weight = .semibold
        return role
    }

    var italic: TypeRole {
        var role = self
        role.isItalic = true
        return role
    }

    var tabular: TypeRole {
        var role = self
        role.isTabular = true
        return role
    }

    func paragraph(align: NSTextAlignment = .natural, cut: NSLineBreakMode = .byWordWrapping) -> NSMutableParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = line
        style.maximumLineHeight = line
        style.alignment = align
        style.lineBreakMode = cut
        return style
    }

    func attributes(_ color: NSColor, align: NSTextAlignment = .natural, cut: NSLineBreakMode = .byWordWrapping) -> [NSAttributedString.Key: Any] {
        attributes(color, paragraph: paragraph(align: align, cut: cut))
    }

    func attributes(_ color: NSColor, paragraph: NSParagraphStyle, as span: TypeRole? = nil) -> [NSAttributedString.Key: Any] {
        let span = span ?? self
        var attributes: [NSAttributedString.Key: Any] = [.font: span.font, .foregroundColor: color, .paragraphStyle: paragraph, .baselineOffset: cut.lift]
        if span.tracking != 0 { attributes[.kern] = span.font.pointSize * span.tracking }
        return attributes
    }

    func line(_ parts: [(text: String, role: TypeRole, color: NSColor)], cut: NSLineBreakMode = .byTruncatingTail) -> NSAttributedString {
        let paragraph = paragraph(cut: cut)
        return parts.reduce(into: NSMutableAttributedString()) { line, part in
            line.append(NSAttributedString(string: part.text, attributes: attributes(part.color, paragraph: paragraph, as: part.role)))
        }
    }

    func words(_ text: String, _ color: NSColor, align: NSTextAlignment = .natural, cut: NSLineBreakMode = .byWordWrapping) -> NSAttributedString {
        NSAttributedString(string: text, attributes: attributes(color, align: align, cut: cut))
    }
}

extension NSTextView {
    func set(_ role: TypeRole, _ color: NSColor) {
        font = role.font
        textColor = color
        defaultParagraphStyle = role.paragraph()
        typingAttributes = role.attributes(color)
        if let textStorage { textStorage.setAttributes(role.attributes(color), range: NSRange(location: 0, length: textStorage.length)) }
    }
}

extension NSTextField {
    // Outside the repo: AppKit pads a text field's words by 2 points on each side.
    static let sidePad: CGFloat = 2
}
