import AppKit

@MainActor
final class Shimmer {
    private static let seconds: CFTimeInterval = 2.4
    private static let width: CGFloat = 2.5
    private static let tilt = CGFloat.pi / 18
    private static let least: CGFloat = 0.55
    private static let key = "shimmer"
    private static let still = [least, least, least, least, least].map { Ink.hex(Opal.black).withAlphaComponent($0).cgColor }
    private static let crossing = [least, least, 1, least, least].map { Ink.hex(Opal.black).withAlphaComponent($0).cgColor }

    private weak var view: NSView?
    private let band = CAGradientLayer()
    private let loop: MotionLoop

    init(on view: NSView) {
        self.view = view
        view.wantsLayer = true
        band.colors = Self.still
        band.locations = [0, 0.3, 0.5, 0.7, 1]
        band.anchorPoint = .zero
        let band = band
        loop = MotionLoop(on: view, start: { Self.cross($0, with: band) }, stop: { _ in
            band.removeAnimation(forKey: Self.key)
            Self.atOnce { band.colors = Self.still }
        })
    }

    var isOn: Bool {
        get { loop.isWanted }
        set {
            view?.layer?.mask = newValue ? band : nil
            loop.isWanted = newValue
            fit()
        }
    }

    var isRunning: Bool { loop.isRunning }

    func fit() {
        loop.check()
        guard let view, band.bounds.size != size(over: view.bounds) else { return }
        let size = size(over: view.bounds)
        Self.atOnce {
            band.bounds = CGRect(origin: .zero, size: size)
            band.position = .zero
            let reach = size.width * cos(Self.tilt) + size.height * sin(Self.tilt)
            let away = CGPoint(x: cos(Self.tilt) * reach / 2 / max(size.width, 1), y: sin(Self.tilt) * reach / 2 / max(size.height, 1))
            band.startPoint = CGPoint(x: 0.5 - away.x, y: 0.5 - away.y)
            band.endPoint = CGPoint(x: 0.5 + away.x, y: 0.5 + away.y)
        }
        loop.restart()
    }

    private static func cross(_ words: CALayer, with band: CAGradientLayer) {
        atOnce { band.colors = crossing }
        band.add(Motion.travel("position.x", from: words.bounds.width * (1 - width), to: 0, every: seconds), forKey: key)
    }

    private static func atOnce(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }

    private func size(over words: NSRect) -> CGSize { CGSize(width: words.width * Self.width, height: words.height) }
}
