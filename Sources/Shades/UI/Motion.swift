import AppKit

@MainActor
enum Motion {
    static var forced: Bool? = DevFlags.reducesMotion ? true : nil

    static var isReduced: Bool { forced ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    struct Time {
        fileprivate let seconds: TimeInterval
        fileprivate let curve: CAMediaTimingFunction?
        fileprivate let isThereForKeys: Bool

        private static let house = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)

        static let open = Time(seconds: 0.15, curve: house, isThereForKeys: true)
        static let change = Time(seconds: 0.15, curve: house, isThereForKeys: true)
        static let settle = Time(seconds: 0.15, curve: CAMediaTimingFunction(controlPoints: 0, 0, 0.2, 1), isThereForKeys: true)
        static let glow = Time(seconds: 0.15, curve: CAMediaTimingFunction(controlPoints: 0, 0, 0.2, 1), isThereForKeys: false)
        static let arrive = Time(seconds: 0.2, curve: house, isThereForKeys: false)
        static let fold = Time(seconds: 0.22, curve: house, isThereForKeys: false)
        static let opening = Time(seconds: 0.24, curve: house, isThereForKeys: false)
        static let sidebar = Time(seconds: 0.2, curve: CAMediaTimingFunction(controlPoints: 0.77, 0, 0.175, 1), isThereForKeys: true)
        static let sheet = Time(seconds: 0.25, curve: CAMediaTimingFunction(controlPoints: 0.32, 0.72, 0, 1), isThereForKeys: true)
        static let pane = Time(seconds: 0.3, curve: house, isThereForKeys: true)
        static let slide = Time(seconds: 0.5, curve: nil, isThereForKeys: true)
        static let glide = Time(seconds: 0.55, curve: house, isThereForKeys: false)
    }

    struct Change {
        fileprivate let key: String
        fileprivate let value: Any
        fileprivate let isMove: Bool

        static func opacity(_ value: CGFloat) -> Change { Change(key: "opacity", value: NSNumber(value: Double(value)), isMove: false) }
        static func fill(_ color: NSColor?) -> Change { Change(key: "backgroundColor", value: (color ?? .clear).cgColor, isMove: false) }
        static func edge(_ color: NSColor?) -> Change { Change(key: "borderColor", value: (color ?? .clear).cgColor, isMove: false) }
        static func shape(_ value: CATransform3D) -> Change { Change(key: "transform", value: NSValue(caTransform3D: value), isMove: true) }
        static func position(_ value: CGPoint) -> Change { Change(key: "position", value: NSValue(point: value), isMove: true) }
    }

    private static var keys = 0

    static func byKey<Result>(_ work: () -> Result) -> Result {
        keys += 1
        defer { keys -= 1 }
        return work()
    }

    static func during<Result>(_ event: NSEvent, _ work: () -> Result) -> Result {
        event.type == .keyDown || event.type == .keyUp ? byKey(work) : work()
    }

    static func isThere(_ time: Time) -> Bool { time.isThereForKeys && keys > 0 }

    static func change(_ layer: CALayer, _ time: Time, after delay: TimeInterval = 0, _ changes: Change...) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for change in changes {
            let flight = layer.animation(forKey: change.key) as? CABasicAnimation
            let start = flight.map { shown(layer, change.key, in: $0) } ?? layer.value(forKeyPath: change.key)
            set(change, on: layer)
            layer.removeAnimation(forKey: change.key)
            guard let start, !isThere(time), !(isReduced && change.isMove), distance(start, change.value) > 0 else { continue }
            let move = time.curve.map { ease(change.key, curve: $0, seconds: time.seconds * share(of: flight, from: start, to: change.value)) } ?? spring(change.key, from: flight, start, to: change.value)
            move.fromValue = start
            move.toValue = change.value
            if delay > 0 {
                move.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + delay
                move.fillMode = .backwards
            }
            layer.add(move, forKey: change.key)
        }
        CATransaction.commit()
    }

    static func fade(_ window: NSWindow, to alpha: CGFloat, _ time: Time, then done: @escaping () -> Void = {}) {
        guard !isThere(time) else {
            window.alphaValue = alpha
            return done()
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = time.seconds
            context.timingFunction = time.curve
            window.animator().alphaValue = alpha
        }, completionHandler: { MainActor.assumeIsolated(done) })
    }

    static func scroll(_ clip: NSClipView, to y: CGFloat, _ time: Time, then done: @escaping () -> Void = {}) {
        let target = NSPoint(x: 0, y: y)
        guard !isReduced, !isThere(time), clip.window?.isVisible == true else {
            clip.scroll(to: target)
            return done()
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = time.seconds
            context.timingFunction = time.curve
            clip.animator().setBoundsOrigin(target)
        }, completionHandler: { MainActor.assumeIsolated(done) })
    }

    static func layout(_ time: Time, in root: NSView, _ work: () -> Void, then done: @escaping () -> Void = {}) {
        guard !isReduced, !isThere(time), root.window?.isVisible == true else {
            work()
            return done()
        }
        let showing = root.subviews.filter { !$0.isHidden }.map { (view: $0, from: $0.frame) }
        work()
        let moves = showing.filter { $0.view.superview === root && !$0.view.isHidden && $0.view.frame != $0.from }
        guard !moves.isEmpty else { return done() }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = time.seconds
            context.timingFunction = time.curve
            for move in moves {
                let to = move.view.frame
                move.view.frame = move.from
                move.view.animator().frame = to
            }
        }, completionHandler: { MainActor.assumeIsolated(done) })
    }

    private static func set(_ change: Change, on layer: CALayer) {
        if change.key == "opacity", let view = layer.delegate as? NSView, let alpha = change.value as? NSNumber {
            let target = CGFloat(truncating: alpha)
            if view.alphaValue != target { view.alphaValue = target }
            layer.opacity = Float(target)
        } else {
            layer.setValue(change.value, forKeyPath: change.key)
        }
    }

    private static func ease(_ key: String, curve: CAMediaTimingFunction, seconds: TimeInterval) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: key)
        animation.duration = seconds
        animation.timingFunction = curve
        return animation
    }

    // Outside the repo: an animation that begins in the past is already under way, so everything looping at one pace is in step.
    static func inStep(_ animation: CAAnimation, every seconds: CFTimeInterval) -> CAAnimation {
        animation.duration = seconds
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        let now = CACurrentMediaTime()
        animation.beginTime = now - now.truncatingRemainder(dividingBy: seconds)
        return animation
    }

    static func frames(_ frames: [CGImage], each seconds: CFTimeInterval) -> CAAnimation {
        let running = CAKeyframeAnimation(keyPath: "contents")
        running.values = frames
        running.keyTimes = (0...frames.count).map { NSNumber(value: Double($0) / Double(frames.count)) }
        running.calculationMode = .discrete
        return inStep(running, every: Double(frames.count) * seconds)
    }

    static func travel(_ key: String, from start: CGFloat, to end: CGFloat, every seconds: CFTimeInterval) -> CAAnimation {
        let travel = CABasicAnimation(keyPath: key)
        travel.fromValue = start
        travel.toValue = end
        return inStep(travel, every: seconds)
    }

    static func pulse(from high: CGFloat = 1, to low: CGFloat = 0.5, every seconds: CFTimeInterval = 2) -> CAAnimation {
        let pulse = CAKeyframeAnimation(keyPath: "opacity")
        pulse.values = [high, low, high]
        pulse.keyTimes = [0, 0.5, 1]
        let curve = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.6, 1)
        pulse.timingFunctions = [curve, curve]
        return inStep(pulse, every: seconds)
    }

    static func give(_ view: NSView, _ isHeld: Bool) {
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        let middle = NSPoint(x: view.frame.midX - layer.position.x, y: view.frame.midY - layer.position.y)
        let held = CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(middle.x, middle.y, 0), 0.97, 0.97, 1), -middle.x, -middle.y, 0)
        change(layer, .change, .shape(isHeld ? held : CATransform3DIdentity))
    }

    private static let stiffness = 438.65
    private static let speed = stiffness.squareRoot()

    private static func spring(_ key: String, from flight: CABasicAnimation?, _ start: Any, to end: Any) -> CABasicAnimation {
        let animation = CASpringAnimation(keyPath: key)
        animation.mass = 1
        animation.stiffness = stiffness
        animation.damping = speed * 2
        if let flight = flight as? CASpringAnimation, flight.beginTime > 0, let from = flight.fromValue, let to = flight.toValue {
            animation.initialVelocity = velocity(of: flight, after: CACurrentMediaTime() - flight.beginTime) * ratio(of: from, to, against: start, end)
        }
        animation.duration = animation.settlingDuration
        return animation
    }

    private static func velocity(of flight: CASpringAnimation, after time: TimeInterval) -> Double {
        let pull = speed - Double(flight.initialVelocity)
        return (speed * (1 + pull * time) - pull) * exp(-speed * time)
    }

    private static func ratio(of from: Any, _ to: Any, against start: Any, _ end: Any) -> Double {
        let old = zip(numbers(from), numbers(to)).map { $1 - $0 }, new = zip(numbers(start), numbers(end)).map { $1 - $0 }
        guard let longest = new.indices.max(by: { abs(new[$0]) < abs(new[$1]) }), new[longest] != 0 else { return 0 }
        return old[longest] / new[longest]
    }

    // Outside the repo: Core Animation gives an animation its beginTime once it starts, and until then its layer shows the value from before it.
    static func shown(_ layer: CALayer, _ key: String, in flight: CABasicAnimation) -> Any? {
        guard flight.beginTime > 0, let presentation = layer.presentation() else { return flight.fromValue }
        return presentation.value(forKeyPath: key)
    }

    private static func share(of flight: CABasicAnimation?, from start: Any, to end: Any) -> Double {
        guard let flight, let from = flight.fromValue, let to = flight.toValue, distance(from, end) < distance(to, end) else { return 1 }
        return min(distance(start, end) / max(distance(from, to), .ulpOfOne), 1)
    }

    private static func distance(_ a: Any, _ b: Any) -> Double {
        zip(numbers(a), numbers(b)).map { abs($0 - $1) }.max() ?? 0
    }

    private static func numbers(_ value: Any) -> [Double] {
        if let number = value as? NSNumber { return [number.doubleValue] }
        if CFGetTypeID(value as CFTypeRef) == CGColor.typeID { return ((value as! CGColor).components ?? []).map(Double.init) }
        guard let value = value as? NSValue else { return [] }
        if String(cString: value.objCType) == String(cString: NSValue(point: .zero).objCType) { return [Double(value.pointValue.x), Double(value.pointValue.y)] }
        let matrix = value.caTransform3DValue
        return [matrix.m11, matrix.m12, matrix.m21, matrix.m22, matrix.m41, matrix.m42].map(Double.init)
    }
}
