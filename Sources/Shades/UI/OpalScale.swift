import AppKit

extension Opal {
    enum Corner: CGFloat, CaseIterable {
        case code = 4
        case tick = 6
        case control = 8
        case group = 10
        case card = 14
        case panel = 15
    }

    enum Space {
        static let hair: CGFloat = 2
        static let tight: CGFloat = 4
        static let snug: CGFloat = 6
        static let small: CGFloat = 8
        static let cozy: CGFloat = 10
        static let medium: CGFloat = 12
        static let large: CGFloat = 16
        static let roomy: CGFloat = 20
        static let row: CGFloat = 24
        static let block: CGFloat = 32
        static let section: CGFloat = 48
    }

    enum Lift: CaseIterable {
        case control, menu, dialog

        private var parts: (down: CGFloat, blur: CGFloat, alpha: CGFloat) {
            switch self {
            case .control: (1, 2, 0.05)
            case .menu: (10, 15, 0.1)
            case .dialog: (25, 50, 0.25)
            }
        }

        // Outside the repo: Core Animation measures a shadow's offset the way its view's coordinates run, so down is positive in a flipped one.
        @MainActor
        func raise(_ view: NSView) {
            let shadow = NSShadow()
            shadow.shadowColor = Ink.hex(Opal.black).withAlphaComponent(parts.alpha)
            shadow.shadowBlurRadius = parts.blur
            shadow.shadowOffset = NSSize(width: 0, height: view.isFlipped ? parts.down : -parts.down)
            view.wantsLayer = true
            view.shadow = shadow
        }

        @MainActor
        func raise(_ layer: CALayer, flipped: Bool = true) {
            layer.shadowColor = Ink.hex(Opal.black).cgColor
            layer.shadowOpacity = Float(parts.alpha)
            layer.shadowRadius = parts.blur / 2
            layer.shadowOffset = CGSize(width: 0, height: flipped ? parts.down : -parts.down)
        }

        @MainActor
        static func shape(_ view: NSView, _ corner: Corner) {
            let radius = min(corner.rawValue, min(view.bounds.width, view.bounds.height) / 2)
            view.layer?.shadowPath = CGPath(roundedRect: view.bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
        }
    }

    static let line: CGFloat = 1

    static func round(_ layer: CALayer, _ corner: Corner) {
        layer.cornerRadius = corner.rawValue
        layer.cornerCurve = .continuous
    }

    static func roundCapsule(_ layer: CALayer, height: CGFloat) {
        layer.cornerRadius = height / 2
    }
}

extension NSBezierPath {
    convenience init(_ rect: NSRect, _ corner: Opal.Corner, inset: CGFloat = 0) {
        let radius = max(min(corner.rawValue, min(rect.width, rect.height) / 2) - inset, 0)
        self.init(roundedRect: rect.insetBy(dx: inset, dy: inset), xRadius: radius, yRadius: radius)
    }

    convenience init(capsule rect: NSRect, inset: CGFloat = 0) {
        let radius = max(min(rect.width, rect.height) / 2 - inset, 0)
        self.init(roundedRect: rect.insetBy(dx: inset, dy: inset), xRadius: radius, yRadius: radius)
    }
}
