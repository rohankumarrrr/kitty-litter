import AppKit

final class BoxSurface: QuietView {
    private static let bandWidth: CGFloat = 4
    private static let footHeight: CGFloat = 1.5

    var isLit = false {
        didSet {
            guard isLit != oldValue else { return }
            updateGlow(animated: !Motion.isReduced)
        }
    }

    var isDropTarget = false {
        didSet {
            guard isDropTarget != oldValue else { return }
            updateGlow(animated: !Motion.isReduced)
        }
    }

    private var showsLight: Bool { isLit || isDropTarget }

    private func updateGlow(animated: Bool) {
        let on = showsLight
        if on {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            glow.isHidden = false
            light.isHidden = false
            updateShadowPath()
            CATransaction.commit()
        }
        guard animated else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for part in [glow, light] {
                part.removeAnimation(forKey: "opacity")
                part.opacity = on ? 1 : 0
                part.isHidden = !on
            }
            CATransaction.commit()
            return
        }
        CATransaction.begin()
        if !on {
            CATransaction.setCompletionBlock { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, !self.showsLight, self.glow.animation(forKey: "opacity") == nil else { return }
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    self.glow.isHidden = true
                    self.light.isHidden = true
                    CATransaction.commit()
                }
            }
        }
        for part in [glow, light] { Motion.change(part, .glow, .opacity(on ? 1 : 0)) }
        CATransaction.commit()
    }

    private let glow = CALayer()
    private let under = CALayer()
    private let band = CALayer()
    private let box = CALayer()
    private let light = CALayer()
    private let edge = CALayer()
    private let foot = CAGradientLayer()
    private var shadowBounds = NSRect.zero

    override var wantsUpdateLayer: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        clipsToBounds = false
        layer?.masksToBounds = false
        layerContentsRedrawPolicy = .never
        [glow, box, light].forEach { layer?.addSublayer($0) }
        [under, band].forEach(glow.addSublayer)
        [edge, foot].forEach(light.addSublayer)
        glow.opacity = 0
        light.opacity = 0
        glow.isHidden = true
        light.isHidden = true

        under.shadowColor = MessagesInk.accent.cgColor
        under.shadowOpacity = 0.2
        under.shadowRadius = 7.5
        under.shadowOffset = CGSize(width: 0, height: 10)
        band.backgroundColor = MessagesInk.accent.withAlphaComponent(0.15).cgColor
        band.cornerRadius = Opal.Corner.card.rawValue + Self.bandWidth
        box.backgroundColor = MessagesInk.raised.cgColor
        box.borderColor = MessagesInk.line.cgColor
        edge.borderColor = MessagesInk.accent.withAlphaComponent(0.6).cgColor
        for part in [box, edge] {
            part.borderWidth = Opal.line
            Opal.round(part, .card)
        }
        foot.colors = [Opal.rimCyan, Opal.rimViolet, Opal.rimPink].map { Ink.hex($0).cgColor }
        foot.startPoint = CGPoint(x: 0, y: 0.5)
        foot.endPoint = CGPoint(x: 1, y: 0.5)
        foot.cornerRadius = Self.footHeight / 2
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        guard box.frame != bounds else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for part in [glow, under, box, light, edge] { part.frame = bounds }
        band.frame = bounds.insetBy(dx: -Self.bandWidth, dy: -Self.bandWidth)
        if !glow.isHidden { updateShadowPath() }
        foot.frame = NSRect(x: Opal.Space.row, y: bounds.maxY - Self.footHeight, width: max(bounds.width - Opal.Space.row * 2, 0), height: Self.footHeight)
        CATransaction.commit()
    }

    private func updateShadowPath() {
        guard shadowBounds != bounds else { return }
        shadowBounds = bounds
        let inner = bounds.insetBy(dx: 3, dy: 3)
        under.shadowPath = CGPath(roundedRect: inner, cornerWidth: min(11, inner.width / 2), cornerHeight: min(11, inner.height / 2), transform: nil)
    }
}
