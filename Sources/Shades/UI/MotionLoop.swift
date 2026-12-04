import AppKit

@MainActor
final class MotionLoop {
    static var isSeen: (NSWindow) -> Bool = { $0.isVisible && $0.occlusionState.contains(.visible) }

    private weak var view: NSView?
    private let start: (CALayer) -> Void
    private let stop: (CALayer) -> Void
    private(set) var isRunning = false
    var isWanted = false { didSet { if isWanted != oldValue { check() } } }

    init(on view: NSView, start: @escaping (CALayer) -> Void, stop: @escaping (CALayer) -> Void) {
        self.view = view
        self.start = start
        self.stop = stop
        _ = Self.watching
        Self.loops.add(self)
    }

    func check() {
        let seen = view?.window.map(Self.isSeen) == true && view?.isHiddenOrHasHiddenAncestor == false
        let runs = isWanted && seen && !Motion.isReduced
        guard runs != isRunning, let layer = view?.layer else { return }
        isRunning = runs
        runs ? start(layer) : stop(layer)
    }

    func restart() {
        if isRunning, let layer = view?.layer { start(layer) }
        check()
    }

    static var running: Int { loops.allObjects.filter(\.isRunning).count }

    private static let loops = NSHashTable<MotionLoop>.weakObjects()

    private static let watching: Void = {
        NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main) { note in
            let window = note.object as? NSWindow
            MainActor.assumeIsolated { loops.allObjects.filter { $0.view?.window === window }.forEach { $0.check() } }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { loops.allObjects.forEach { $0.check() } }
        }
    }()
}
