import AppKit

struct FrontApp: Equatable, Sendable {
    var pid: pid_t
    var bundleID: String?
    var name: String?

    init(pid: pid_t, bundleID: String?, name: String?) {
        self.pid = pid
        self.bundleID = bundleID
        self.name = name
    }

    private init(_ app: NSRunningApplication) {
        self.init(pid: app.processIdentifier, bundleID: app.bundleIdentifier, name: app.localizedName)
    }

    static func current() -> FrontApp? {
        let me = ProcessInfo.processInfo.processIdentifier
        let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier
        guard let pid = pid(frontmost: frontmost, me: me, windows: FrontWindow.windows(), isApp: FrontWindow.isApp),
              let app = NSRunningApplication(processIdentifier: pid)
        else { return nil }
        return FrontApp(app)
    }

    static func pid(frontmost: pid_t?, me: pid_t, windows: [[String: Any]], isApp: (pid_t) -> Bool) -> pid_t? {
        if let frontmost, frontmost != me { return frontmost }
        return FrontWindow.topOwner(excluding: me, among: windows, isApp: isApp)
    }
}

public enum FrontWindow {
    static func windows() -> [[String: Any]] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        return CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
    }

    private static func isNormal(_ window: [String: Any]) -> Bool {
        window[kCGWindowLayer as String] as? Int == 0
    }

    private static func owner(_ window: [String: Any]) -> pid_t? {
        (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value
    }

    static func bounds(of pid: pid_t) -> CGRect? {
        let window = windows().first { isNormal($0) && owner($0) == pid }
        guard let box = window?[kCGWindowBounds as String] else { return nil }
        return CGRect(dictionaryRepresentation: box as! CFDictionary)
    }

    static func title(of pid: pid_t) -> String? {
        let window = windows().first { isNormal($0) && owner($0) == pid }
        return window?[kCGWindowName as String] as? String
    }

    // Outside the repo: a tool with no app, such as one drawing a border around your window, puts its own windows over others.
    static func topOwner(excluding pid: pid_t, among windows: [[String: Any]], isApp: (pid_t) -> Bool) -> pid_t? {
        windows.first { window in isNormal(window) && owner(window).map { $0 != pid && isApp($0) } == true }.flatMap(owner)
    }

    static func isApp(_ pid: pid_t) -> Bool {
        NSRunningApplication(processIdentifier: pid).map { $0.activationPolicy != .prohibited } ?? false
    }

    public static func isOnScreen(_ id: Int) -> Bool {
        isOnScreen(id, among: windows())
    }

    static func isOnScreen(_ id: Int, among windows: [[String: Any]]) -> Bool {
        windows.contains { ($0[kCGWindowNumber as String] as? Int) == id && isNormal($0) }
    }

    public static func isOnTop(_ id: Int) -> Bool {
        let options: CGWindowListOption = [.optionOnScreenAboveWindow, .optionIncludingWindow]
        let above = CGWindowListCopyWindowInfo(options, CGWindowID(id)) as? [[String: Any]] ?? []
        return isOnTop(id, among: above, isApp: isApp)
    }

    // Outside the repo: a tool with no app, such as one drawing a border around your window, puts its own windows over others.
    static func isOnTop(_ id: Int, among windows: [[String: Any]], isApp: (pid_t) -> Bool) -> Bool {
        func number(_ window: [String: Any]) -> Int? { window[kCGWindowNumber as String] as? Int }
        func frame(_ window: [String: Any]) -> CGRect? {
            (window[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) }
        }
        guard let mine = windows.first(where: { number($0) == id }).flatMap(frame) else { return false }
        return !windows.contains { window in
            number(window) != id && isNormal(window) && frame(window).map { !$0.intersection(mine).isEmpty } == true
                && owner(window).map(isApp) == true
        }
    }
}
