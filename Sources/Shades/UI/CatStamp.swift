import AppKit
import ShadesCore

@MainActor
enum CatStamp {
    private static let renderer = CatRenderer()

    static func image(_ pose: CatPose, jacket: UInt32?, on view: NSView) -> CGImage {
        renderer.image(for: pose, theme: view.effectiveAppearance.isDark ? .dark : .light, jacket: jacket)
    }

    static func draw(_ pose: CatPose, jacket: UInt32?, in rect: NSRect, on view: NSView, fraction: CGFloat = 1) {
        NSImage(cgImage: image(pose, jacket: jacket, on: view), size: rect.size).draw(
            in: rect,
            from: .zero,
            operation: .sourceOver,
            fraction: fraction,
            respectFlipped: true,
            hints: [.interpolation: NSNumber(value: NSImageInterpolation.none.rawValue)]
        )
    }

    @MainActor
    static func png(_ pose: CatPose, jacket: UInt32?, dark: Bool, scale: Int) -> Data? {
        let art = CatRenderer.uncached(for: pose, theme: dark ? .dark : .light, jacket: jacket)
        let side = art.width * scale
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .none
        context.draw(art, in: CGRect(x: 0, y: 0, width: side, height: side))
        return context.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }
}

@MainActor
enum PictureStamp {
    static func draw(_ picture: NSImage, in rect: NSRect) {
        let side = min(picture.size.width, picture.size.height)
        let middle = NSRect(x: (picture.size.width - side) / 2, y: (picture.size.height - side) / 2, width: side, height: side)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(ovalIn: rect).addClip()
        picture.draw(in: rect, from: middle, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSNumber(value: NSImageInterpolation.high.rawValue)])
        NSGraphicsContext.restoreGraphicsState()
        let edge = NSBezierPath(ovalIn: rect.insetBy(dx: 0.25, dy: 0.25))
        edge.lineWidth = 0.5
        MessagesInk.line.setStroke()
        edge.stroke()
    }
}
