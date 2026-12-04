import AppKit

class BalloonView: NSView {
    enum Look: Equatable {
        case floating
        case card(Opal.Light)
    }

    var look = Look.floating { didSet { if look != oldValue { needsDisplay = true } } }
    var tailX: CGFloat? { didSet { needsDisplay = true } }
    var tailOnTop = false { didSet { needsDisplay = true } }

    private static let step: CGFloat = 4

    var body: NSRect {
        var rect = bounds
        rect.size.height -= BubbleLayout.tailHeight
        if !tailOnTop { rect.origin.y += BubbleLayout.tailHeight }
        return rect.insetBy(dx: Opal.line / 2, dy: Opal.line / 2)
    }

    override func draw(_ dirtyRect: NSRect) {
        switch look {
        case .floating: Opal.floating(outline())
        case .card(let light): Opal.card(in: body, light: light, shape: outline())
        }
    }

    private func outline() -> NSBezierPath {
        let rect = body
        let r = Opal.Corner.card.rawValue
        let step = Self.step
        let path = NSBezierPath()
        let tail = tailX.map { min(max($0, rect.minX + r + step), rect.maxX - r - step) }

        path.move(to: NSPoint(x: rect.minX + r, y: rect.minY))
        if let tail, !tailOnTop {
            path.line(to: NSPoint(x: tail - step, y: rect.minY))
            path.line(to: NSPoint(x: tail - step, y: rect.minY - step * 2))
            path.line(to: NSPoint(x: tail, y: rect.minY - step * 2))
            path.line(to: NSPoint(x: tail, y: rect.minY - step))
            path.line(to: NSPoint(x: tail + step, y: rect.minY - step))
            path.line(to: NSPoint(x: tail + step, y: rect.minY))
        }
        path.line(to: NSPoint(x: rect.maxX - r, y: rect.minY))
        path.appendArc(withCenter: NSPoint(x: rect.maxX - r, y: rect.minY + r), radius: r, startAngle: 270, endAngle: 0)
        path.line(to: NSPoint(x: rect.maxX, y: rect.maxY - r))
        path.appendArc(withCenter: NSPoint(x: rect.maxX - r, y: rect.maxY - r), radius: r, startAngle: 0, endAngle: 90)
        if let tail, tailOnTop {
            path.line(to: NSPoint(x: tail + step, y: rect.maxY))
            path.line(to: NSPoint(x: tail + step, y: rect.maxY + step))
            path.line(to: NSPoint(x: tail, y: rect.maxY + step))
            path.line(to: NSPoint(x: tail, y: rect.maxY + step * 2))
            path.line(to: NSPoint(x: tail - step, y: rect.maxY + step * 2))
            path.line(to: NSPoint(x: tail - step, y: rect.maxY))
        }
        path.line(to: NSPoint(x: rect.minX + r, y: rect.maxY))
        path.appendArc(withCenter: NSPoint(x: rect.minX + r, y: rect.maxY - r), radius: r, startAngle: 90, endAngle: 180)
        path.line(to: NSPoint(x: rect.minX, y: rect.minY + r))
        path.appendArc(withCenter: NSPoint(x: rect.minX + r, y: rect.minY + r), radius: r, startAngle: 180, endAngle: 270)
        path.close()
        return path
    }
}
