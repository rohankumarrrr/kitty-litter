import AppKit

class BalloonView: NSView {
    enum Look: Equatable {
        case floating
        case card(Opal.Light)
    }

    var look = Look.floating { didSet { if look != oldValue { needsDisplay = true } } }
    var tailX: CGFloat? { didSet { if tailX != oldValue { needsDisplay = true } } }
    var tailOnTop = false { didSet { if tailOnTop != oldValue { needsDisplay = true } } }
    var cachesCard = true { didSet { if cachesCard != oldValue { needsDisplay = true } } }

    private static let step: CGFloat = 4

    var body: NSRect {
        var rect = bounds
        rect.size.height -= BubbleLayout.tailHeight
        if !tailOnTop { rect.origin.y += BubbleLayout.tailHeight }
        return rect.insetBy(dx: Opal.line / 2, dy: Opal.line / 2)
    }

    override func draw(_ dirtyRect: NSRect) {
        switch look {
        case .floating:
            Opal.floating(outline(in: body))
        case .card(let light):
            if cachesCard {
                let tailTag = tailX.map { String(Int($0.rounded())) } ?? "none"
                Opal.card(in: bounds, light: light, cacheKey: "balloon \(tailTag) \(tailOnTop)") { rect in
                    var bodyRect = rect
                    bodyRect.size.height -= BubbleLayout.tailHeight
                    if !tailOnTop { bodyRect.origin.y += BubbleLayout.tailHeight }
                    bodyRect = bodyRect.insetBy(dx: Opal.line / 2, dy: Opal.line / 2)
                    Opal.drawCard(in: bodyRect, light: light, shape: outline(in: bodyRect))
                }
            } else {
                Opal.quickCard(in: body, shape: outline(in: body))
            }
        }
    }

    private func outline(in rect: NSRect) -> NSBezierPath {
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
