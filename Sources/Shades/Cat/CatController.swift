import AppKit

@MainActor
final class CatController {
    private static let homeKey = "catHome"
    private static let dragSlop: CGFloat = 3
    private static let tick: TimeInterval = 0.1
    private static let margin: CGFloat = 16

    let panel = QuietPanel(shadow: false)
    let view = CatView(frame: NSRect(x: 0, y: 0, width: CatArt.points, height: CatArt.points))
    private let renderer = CatRenderer()
    private(set) var brain: CatBrain
    private(set) var home: CGPoint
    private var timer: Timer?
    private var arrivals: [() -> Void] = []
    private var shown: CatPose?
    private var shownTheme: CatTheme?
    private var mouseMonitors: [Any] = []
    private var monitorsAttached = false
    var heldPose: CatPose?

    private var dragStart: (mouse: NSPoint, origin: CGPoint)?
    private var dragging = false
    private var takesClicks = false

    private var strokeX: CGFloat?
    private var strokeDirection: CGFloat = 0
    private var strokeTurns = 0
    private var strokeAt = Date.distantPast

    var onClick: (() -> Void)?
    var onShiftClick: (() -> Void)?
    var onMenu: ((NSPoint) -> Void)?
    var onStroke: (() -> Void)?
    var onMove: (() -> Void)?

    init() {
        let frames = Self.screens()
        let saved = UserDefaults.standard.array(forKey: Self.homeKey) as? [Double]
        let start = saved.flatMap { $0.count == 2 ? CGPoint(x: $0[0], y: $0[1]) : nil } ?? Self.defaultHome(from: frames)
        home = ScreenBounds.clamp(start, size: Self.size, to: frames)
        brain = CatBrain(position: home)
        brain.still = Motion.isReduced

        panel.contentView = view
        panel.setFrame(NSRect(origin: home, size: Self.size), display: false)
        panel.ignoresMouseEvents = true

        view.onAppearanceChange = { [weak self] in self?.apply() }
        view.onMouseDown = { [weak self] _ in self?.mouseDown() }
        view.onMouseDragged = { [weak self] _ in self?.mouseDragged() }
        view.onMouseUp = { [weak self] event in self?.mouseUp(event) }
        view.onRightMouseDown = { [weak self] event in self?.onMenu?(event.locationInWindow) }
        view.onPress = { [weak self] in self?.onClick?() }
        view.onShowMenu = { [weak self] in
            guard let self else { return }
            self.onMenu?(NSPoint(x: self.view.bounds.midX, y: self.view.bounds.midY))
        }
        view.onDragEnter = { [weak self] in self?.wake() }
    }

    func attachMonitors() {
        guard !monitorsAttached else { return }
        monitorsAttached = true
        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.mouseMoved() }
        }) { mouseMonitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.mouseMoved() }
            return event
        }) { mouseMonitors.append(local) }

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChanged(to: Self.screens()) }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.motionChanged() }
        }
    }

    func start() {
        apply()
        panel.orderFrontRegardless()
        schedule()
        DispatchQueue.main.async { [weak self] in
            self?.attachMonitors()
        }
    }

    var frame: NSRect { NSRect(origin: brain.position, size: Self.size) }
    var destinationFrame: NSRect { NSRect(origin: brain.target, size: Self.size) }

    var visibleFrame: NSRect {
        let center = NSPoint(x: destinationFrame.midX, y: destinationFrame.midY)
        let screen = NSScreen.screens.first { $0.frame.contains(center) } ?? NSScreen.main
        return screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    }

    func run(to origin: CGPoint, arrived: (() -> Void)? = nil) {
        let target = ScreenBounds.clamp(origin, size: Self.size, to: Self.screens())
        if let arrived { arrivals.append(arrived) }
        if target == brain.position {
            brain.move(to: target)
            finishArrival()
        } else {
            brain.go(to: target)
        }
        poke()
    }

    func goHome(arrived: (() -> Void)? = nil) {
        run(to: home, arrived: arrived)
    }

    func pet() -> String {
        let wasRunning = brain.state == .run
        let word = brain.pet(roll: Int.random(in: 0..<CatBrain.pettingWords.count))
        poke()
        if wasRunning { finishArrival() }
        return word
    }

    func wake() {
        brain.wake()
        poke()
    }

    func setStatus(_ status: CatStatus) {
        guard brain.status != status else { return }
        brain.setStatus(status)
        poke()
    }

    func setAgentsBusy(_ busy: Bool) {
        guard brain.agentsBusy != busy else { return }
        brain.setAgentsBusy(busy)
        poke()
    }

    func setLevel(_ level: Float) {
        brain.level = level
    }

    func celebrate() {
        brain.celebrate()
        poke()
    }

    func setDoNotDisturb(_ on: Bool) {
        brain.setDoNotDisturb(on)
        poke()
    }

    func hold(_ pose: CatPose?) {
        heldPose = pose
        poke()
    }

    private func poke() {
        apply()
        schedule()
    }

    private func schedule() {
        timer?.invalidate()
        let ticks = brain.ticksUntilChange()
        let interval = Self.tick * Double(ticks)
        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.fire(ticks) }
        }
        timer.tolerance = interval * 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func fire(_ ticks: Int) {
        var arrived = false
        for _ in 0..<ticks where brain.tick() { arrived = true }
        apply()
        if arrived { finishArrival() }
        schedule()
    }

    private func finishArrival() {
        let done = arrivals
        arrivals = []
        done.forEach { $0() }
    }

    private func apply() {
        let theme: CatTheme = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark" ? .dark : .light
        let pose = heldPose ?? brain.pose
        if pose != shown || theme != shownTheme {
            shown = pose
            shownTheme = theme
            view.pose = pose
            view.show(renderer.image(for: pose, theme: theme))
            updateClickThrough()
        }
        let origin = CGPoint(x: brain.position.x.rounded(), y: brain.position.y.rounded())
        if !dragging && panel.frame.origin != origin {
            panel.setFrameOrigin(origin)
            updateClickThrough()
            onMove?()
        }
    }

    private func updateClickThrough() {
        guard !dragging else { return }
        let mouse = NSEvent.mouseLocation
        let inView = NSPoint(x: mouse.x - panel.frame.minX, y: mouse.y - panel.frame.minY)
        let over = view.isVisiblePixel(at: inView)
        guard takesClicks != over else { return }
        takesClicks = over
        panel.ignoresMouseEvents = !over
    }

    private func mouseMoved() {
        guard !dragging else { return }
        let near = panel.frame.insetBy(dx: -4, dy: -4).contains(NSEvent.mouseLocation)
        if near || takesClicks { updateClickThrough() }
        if near { stroke() } else { strokeX = nil }
    }

    private func stroke() {
        let x = NSEvent.mouseLocation.x
        defer { strokeX = x }
        guard let last = strokeX, x != last else { return }
        let direction: CGFloat = x > last ? 1 : -1
        if direction != strokeDirection {
            strokeDirection = direction
            strokeTurns = Date().timeIntervalSince(strokeAt) < 0.6 ? strokeTurns + 1 : 1
            strokeAt = Date()
            if strokeTurns >= 4 {
                strokeTurns = 0
                onStroke?()
            }
        }
    }

    private func mouseDown() {
        dragStart = (NSEvent.mouseLocation, CGPoint(x: panel.frame.minX, y: panel.frame.minY))
        dragging = false
    }

    private func mouseDragged() {
        guard let start = dragStart else { return }
        let mouse = NSEvent.mouseLocation
        let dx = mouse.x - start.mouse.x
        let dy = mouse.y - start.mouse.y
        if !dragging, hypot(dx, dy) < Self.dragSlop { return }
        if !dragging {
            dragging = true
            brain.pickUp()
            apply()
            schedule()
        }
        let origin = CGPoint(x: start.origin.x + dx, y: start.origin.y + dy)
        panel.setFrameOrigin(origin)
        brain.move(to: origin)
        onMove?()
    }

    private func mouseUp(_ event: NSEvent) {
        defer {
            dragStart = nil
            dragging = false
            updateClickThrough()
        }
        guard dragging else {
            if event.modifierFlags.contains(.shift) {
                onShiftClick?()
            } else {
                onClick?()
            }
            return
        }
        let origin = ScreenBounds.clamp(panel.frame.origin, size: Self.size, to: Self.screens())
        let settled = CGPoint(x: origin.x.rounded(), y: origin.y.rounded())
        dragging = false
        brain.putDown(at: settled)
        home = settled
        UserDefaults.standard.set([Double(settled.x), Double(settled.y)], forKey: Self.homeKey)
        poke()
        onMove?()
        finishArrival()
    }

    func screensChanged(to frames: [CGRect]) {
        home = ScreenBounds.clamp(home, size: Self.size, to: frames)
        if brain.state == .run {
            brain.go(to: ScreenBounds.clamp(brain.target, size: Self.size, to: frames))
        } else {
            brain.move(to: ScreenBounds.clamp(brain.position, size: Self.size, to: frames))
        }
        poke()
    }

    private func motionChanged() {
        brain.still = Motion.isReduced
        poke()
    }

    private static let size = CGSize(width: CatArt.points, height: CatArt.points)

    private static func screens() -> [CGRect] {
        NSScreen.screens.map(\.visibleFrame)
    }

    private static func defaultHome(from frames: [CGRect]) -> CGPoint {
        let visible = frames.first ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        return CGPoint(x: visible.maxX - size.width - margin, y: visible.minY + margin)
    }
}
