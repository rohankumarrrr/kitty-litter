import AppKit
import ShadesCore

final class SidebarCat: QuietView {
    static let poseKey = "pose"
    private static let frameSeconds: CFTimeInterval = 0.2
    private static let framesInACycle = 4

    private let status: KittenStatus
    private let jacket: UInt32?

    init(status: KittenStatus, jacket: UInt32?) {
        self.status = status
        self.jacket = jacket
        super.init(frame: .zero)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var moves: Bool { !Motion.isReduced && status.state.dotColor != nil }

    // Outside the repo: AppKit's drawn copy of a layer smooths its pixel art, so a picture has the cat draw itself.
    override var wantsUpdateLayer: Bool { PictureDrawing.space == nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func updateLayer() {
        guard let layer else { return }
        layer.magnificationFilter = .nearest
        layer.minificationFilter = .nearest
        layer.contents = CatStamp.image(status.pose(tick: 0), jacket: jacket, on: self)
        loop.restart()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        loop.check()
    }

    private lazy var loop: MotionLoop = {
        let loop = MotionLoop(on: self, start: { [weak self] in self?.run(on: $0) }, stop: { $0.removeAnimation(forKey: Self.poseKey) })
        loop.isWanted = status.state.dotColor != nil
        return loop
    }()

    private func run(on layer: CALayer) {
        let frames = (0..<Self.framesInACycle).map { CatStamp.image(status.pose(tick: $0), jacket: jacket, on: self) }
        layer.add(Motion.frames(frames, each: Self.frameSeconds), forKey: Self.poseKey)
    }

    override func draw(_ dirtyRect: NSRect) {
        let tick = moves ? Int(CACurrentMediaTime() / Self.frameSeconds) : 0
        CatStamp.draw(status.pose(tick: tick), jacket: jacket, in: bounds, on: self)
    }
}

final class SidebarDot: QuietView {
    private let color: NSColor
    var ground: NSColor {
        didSet { if ground != oldValue { needsDisplay = true } }
    }

    init(color: NSColor, ground: NSColor) {
        self.color = color
        self.ground = ground
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        ground.setFill()
        NSBezierPath(ovalIn: bounds).fill()
        color.setFill()
        NSBezierPath(ovalIn: bounds.insetBy(dx: Opal.Space.hair, dy: Opal.Space.hair)).fill()
    }
}
