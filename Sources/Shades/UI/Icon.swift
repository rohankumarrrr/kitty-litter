import AppKit

enum Icon: CGFloat, CaseIterable {
    case tiny = 12
    case small = 14
    case standard = 16
    case bar = 18
    case strip = 20

    private static var drawn: [String: NSImage] = [:]

    func image(_ symbol: String, _ color: NSColor) -> NSImage? {
        let key = "\(symbol) \(rawValue) \(color)"
        if let image = Self.drawn[key] { return image }
        // Outside the repo: an SF Symbol's point size is its words' size, and it draws about an eighth bigger than that.
        let setting = NSImage.SymbolConfiguration(pointSize: rawValue * 0.875, weight: .regular)
        guard let outline = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(setting) else { return nil }
        let image = NSImage(size: outline.size, flipped: false) { rect in
            // Outside the repo: in a dark window, macOS draws some symbols, such as a face, filled in.
            NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance { outline.draw(in: rect) }
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        Self.drawn[key] = image
        return image
    }

    func draw(_ symbol: String, _ color: NSColor, in rect: NSRect) {
        guard let image = image(symbol, color) else { return }
        let box = NSRect(x: rect.midX - image.size.width / 2, y: rect.midY - image.size.height / 2, width: image.size.width, height: image.size.height)
        image.draw(in: box, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}
