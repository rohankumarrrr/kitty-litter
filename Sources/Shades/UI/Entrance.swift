import AppKit

extension Motion {
    struct Entrance {
        fileprivate let time: Time
        fileprivate var scale: CGFloat = 1
        fileprivate var below: CGFloat = 0
        fileprivate var beside: CGFloat = 0
        fileprivate var slidesAway = false
        fileprivate var pivot: NSPoint?

        static let appearing = Entrance(time: .settle)
        static let dialog = Entrance(time: .settle, scale: 0.98)
        static let arriving = Entrance(time: .arrive, below: 8)
        static let listed = Entrance(time: .arrive, below: 6)
        static let opening = Entrance(time: .opening, below: 6)
        static let popping = Entrance(time: .arrive, scale: 0.95, below: 8, slidesAway: true)
        static let sheet = Entrance(time: .sheet, beside: 40, slidesAway: true)
        static let leftSheet = Entrance(time: .sheet, beside: -40, slidesAway: true)
        static func menu(from pivot: NSPoint, opensUp: Bool = false) -> Entrance {
            Entrance(time: .open, scale: 0.95, below: opensUp ? 8 : -8, pivot: pivot)
        }

        @MainActor
        fileprivate func shape(of view: NSView, slides: Bool) -> CATransform3D {
            guard let layer = view.layer, let parent = view.superview else { return CATransform3DIdentity }
            let down: CGFloat = parent.isFlipped ? 1 : -1
            let frame = view.frame
            let fixed = pivot.map { view.convert($0, to: parent) } ?? NSPoint(x: frame.midX, y: frame.midY)
            let (x, y) = (fixed.x - layer.position.x, fixed.y - layer.position.y)
            let scaled = CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(x, y, 0), scale, scale, 1), -x, -y, 0)
            return CATransform3DConcat(scaled, CATransform3DMakeTranslation(slides ? beside : 0, slides ? below * down : 0, 0))
        }
    }

    private static let flying = ["opacity", "transform"]
    private static let echoes = NSMapTable<NSView, CALayer>.weakToStrongObjects()

    static func show(_ view: NSView, _ entrance: Entrance, after delay: TimeInterval = 0) {
        view.isHidden = false
        guard !isThere(entrance.time) else { return dropEcho(of: view) }
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        let echo = echoes.object(forKey: view)
        let opacity = echo?.presentation()?.opacity ?? 0
        let shape = echo?.presentation()?.transform ?? entrance.shape(of: view, slides: true)
        dropEcho(of: view)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.opacity = opacity
        if !isReduced { layer.transform = shape }
        CATransaction.commit()
        change(layer, entrance.time, after: delay, .opacity(1), .shape(CATransform3DIdentity))
    }

    static func hide(_ view: NSView, _ entrance: Entrance) {
        guard !view.isHidden else { return }
        leaveEcho(of: view, entrance)
        flying.forEach { view.layer?.removeAnimation(forKey: $0) }
        view.isHidden = true
    }

    static func remove(_ view: NSView, _ entrance: Entrance) {
        leaveEcho(of: view, entrance)
        view.removeFromSuperview()
    }

    static func flight(of view: NSView) -> [String: CAAnimation] {
        flying.reduce(into: [:]) { flight, key in flight[key] = view.layer?.animation(forKey: key) }
    }

    static func carry(_ flight: [String: CAAnimation], on view: NSView) {
        guard !flight.isEmpty else { return }
        view.wantsLayer = true
        flight.forEach { view.layer?.add($0.value, forKey: $0.key) }
    }

    static func list(_ views: [NSView], apart: TimeInterval = 0.04, atMost most: Int = 12) {
        for (index, view) in views.enumerated() {
            show(view, .listed, after: isReduced ? 0 : apart * Double(min(index, most)))
        }
    }

    static func openList(_ views: [NSView], apart: TimeInterval = 0.03, atMost most: Int = 8) {
        guard !isReduced else { return }
        for (index, view) in views.suffix(most).enumerated() {
            show(view, .opening, after: apart * Double(index))
        }
    }

    private static func dropEcho(of view: NSView) {
        echoes.object(forKey: view)?.removeFromSuperlayer()
        echoes.removeObject(forKey: view)
    }

    private static func leaveEcho(of view: NSView, _ entrance: Entrance) {
        dropEcho(of: view)
        guard !isThere(entrance.time), let layer = view.layer, let parent = view.superview?.layer, view.window?.isVisible == true,
              let picture = picture(of: view)
        else { return }
        let echo = CALayer()
        echo.contents = picture
        echo.anchorPoint = layer.anchorPoint
        echo.bounds = layer.bounds
        echo.position = layer.position
        echo.zPosition = layer.zPosition
        echo.opacity = layer.presentation()?.opacity ?? layer.opacity
        echo.transform = layer.presentation()?.transform ?? layer.transform
        parent.insertSublayer(echo, above: layer)
        echoes.setObject(echo, forKey: view)
        CATransaction.begin()
        CATransaction.setCompletionBlock { echo.removeFromSuperlayer() }
        change(echo, entrance.time, .opacity(0), .shape(isReduced ? echo.transform : entrance.shape(of: view, slides: entrance.slidesAway)))
        CATransaction.commit()
    }

    private static func picture(of view: NSView) -> CGImage? {
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return bitmap.cgImage
    }
}
