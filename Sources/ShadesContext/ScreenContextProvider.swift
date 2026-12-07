import Foundation
import ShadesCore

public final class ScreenContextProvider: ScreenContextProviding, @unchecked Sendable {
    private let sources: ContextSources
    private let store: CaptureStore
    private let defaults: UserDefaults
    private let regionLook: RegionLook
    private let lock = NSLock()
    private var report = CaptureReport()
    private var browserNeedingTip: Browser?

    private static let tipsKey = "shades.javaScriptTipsShown"

    public convenience init(regionLook: RegionLook) {
        let store = CaptureStore()
        store.removeOld()
        self.init(sources: LiveSources(), store: store, defaults: .standard, regionLook: regionLook)
    }

    init(sources: ContextSources, store: CaptureStore, defaults: UserDefaults, regionLook: RegionLook) {
        self.sources = sources
        self.store = store
        self.defaults = defaults
        self.regionLook = regionLook
    }

    public var lastReport: CaptureReport {
        lock.withLock { report }
    }

    public func snapshot(_ options: CaptureOptions) async throws -> ScreenSnapshot {
        let clock = ContinuousClock()
        let started = clock.now
        let hasScreenRecording = sources.hasScreenRecording
        var report = CaptureReport()
        report.screenRecording = hasScreenRecording
        report.accessibility = sources.hasAccessibility
        var needingTip: Browser?
        defer {
            report.timings.total = Self.milliseconds(clock.now - started)
            lock.withLock {
                self.report = report
                browserNeedingTip = needingTip
            }
        }

        let wantsAppWindow = options.includeScreenshot && hasScreenRecording && options.appWindowID != nil
        let appWindowRequest = options.appWindowID.map {
            ScreenCapture.Request(focusRegion: options.focusRegion, singleOwnWindow: $0)
        }

        guard let app = sources.frontApp() else {
            let appShot = wantsAppWindow && appWindowRequest != nil ? await sources.screenshot(appWindowRequest!) : nil
            return ScreenSnapshot(
                isViewingAppWindow: options.isViewingAppWindow,
                appWindowJPEG: appShot?.jpeg
            )
        }
        let privateApps = sources.privateApps()
        if let id = app.bundleID, privateApps.contains(where: { $0.caseInsensitiveCompare(id) == .orderedSame }) {
            report.wasPrivate = true
            guard options.isViewingAppWindow, wantsAppWindow, let appWindowRequest else {
                return ScreenSnapshot(isPrivate: true, isViewingAppWindow: options.isViewingAppWindow)
            }
            let appShot = await sources.screenshot(appWindowRequest)
            return ScreenSnapshot(
                isPrivate: true,
                isViewingAppWindow: true,
                appWindowJPEG: appShot?.jpeg
            )
        }

        let frontBrowser = app.bundleID.flatMap(Browser.init(bundleID:))
        let sources = sources
        async let timedFocus = Self.timed { await sources.focus(pid: app.pid) }
        async let timedLocation = Self.timed { await Self.location(of: frontBrowser, pid: app.pid, from: sources) }
        let (focus, focusTime) = await timedFocus
        let (location, locationTime) = await timedLocation
        report.timings.focus = focusTime
        report.timings.browserLocation = frontBrowser == nil ? nil : locationTime

        if location?.isPrivateWindow == true || PrivateWindows.looksPrivate(bundleID: app.bundleID, title: focus.windowTitle) {
            report.wasPrivate = true
            guard options.isViewingAppWindow, wantsAppWindow, let appWindowRequest else {
                return ScreenSnapshot(isPrivate: true, isViewingAppWindow: options.isViewingAppWindow)
            }
            let appShot = await sources.screenshot(appWindowRequest)
            return ScreenSnapshot(
                isPrivate: true,
                isViewingAppWindow: true,
                appWindowJPEG: appShot?.jpeg
            )
        }

        let wantsScreenshot = options.includeScreenshot && hasScreenRecording
        let request = ScreenCapture.Request(
            focusRegion: options.focusRegion,
            frontmostPID: app.pid,
            hiddenBundleIDs: privateApps
        )
        async let timedPage = Self.timed {
            await Self.page(of: frontBrowser, location: location, pid: app.pid, wantsText: options.includePageText, from: sources)
        }
        async let timedShot = Self.timed { wantsScreenshot ? await sources.screenshot(request) : nil }
        async let timedAppShot = Self.timed {
            wantsAppWindow && appWindowRequest != nil ? await sources.screenshot(appWindowRequest!) : nil
        }
        async let timedElements = Self.timed { options.includeElements ? await sources.elements(pid: app.pid) : [] }
        let (page, pageTime) = await timedPage
        let (shot, shotTime) = await timedShot
        let (appShot, _) = await timedAppShot
        let (elements, elementsTime) = await timedElements
        report.timings.elements = options.includeElements ? elementsTime : nil

        report.browser = Self.status(browser: frontBrowser, location: location, page: page)
        report.timings.page = frontBrowser == nil ? nil : pageTime
        let pageText = options.includePageText ? ScreenText.clean(page?.text) : nil
        if report.browser == .javaScriptOff, options.includePageText, pageText == nil { needingTip = frontBrowser }
        if wantsScreenshot {
            report.timings.screenshot = shotTime
            report.timings.screenshotList = shot.map { $0.listSeconds * 1000 }
            report.timings.screenshotGrab = shot.map { $0.grabSeconds * 1000 }
            report.timings.screenshotEncode = shot.map { $0.encodeSeconds * 1000 }
        }

        return ScreenSnapshot(
            appName: app.name,
            bundleID: app.bundleID,
            windowTitle: ScreenText.clean(focus.windowTitle),
            url: location?.url ?? page?.url,
            selectedText: ScreenText.clean(focus.selectedText ?? page?.selection),
            pageText: pageText,
            screenshotJPEG: shot?.jpeg,
            focusRegion: shot?.focusRegion,
            screenshotArea: shot?.area,
            elements: elements,
            isPrivate: false,
            isViewingAppWindow: options.isViewingAppWindow,
            appWindowJPEG: appShot?.jpeg
        )
    }

    public static func elements(ofApp pid: pid_t) async -> [ScreenElement] {
        await LiveSources().elements(pid: pid)
    }

    public func pickRegion() async -> CGRect? {
        await RegionPicker.shared.pick(look: regionLook)
    }

    public func saveScreenshot(of snapshot: ScreenSnapshot) throws -> String? {
        guard !snapshot.isPrivate, let jpeg = snapshot.screenshotJPEG else { return nil }
        return try store.save(jpeg)
    }

    public func takeJavaScriptTip() -> String? {
        lock.withLock {
            guard let browser = browserNeedingTip else { return nil }
            var shown = defaults.stringArray(forKey: Self.tipsKey) ?? []
            guard !shown.contains(browser.bundleID) else { return nil }
            shown.append(browser.bundleID)
            defaults.set(shown, forKey: Self.tipsKey)
            return browser.tip
        }
    }

    private static func location(of browser: Browser?, pid: pid_t, from sources: ContextSources) async -> BrowserLocation? {
        guard let browser else { return nil }
        return await sources.location(of: browser, pid: pid)
    }

    private static func page(
        of browser: Browser?,
        location: BrowserLocation?,
        pid: pid_t,
        wantsText: Bool,
        from sources: ContextSources
    ) async -> PageRead? {
        guard let browser, let location else { return nil }
        return await sources.page(of: browser, pid: pid, location: location, wantsText: wantsText)
    }

    private static func status(browser: Browser?, location: BrowserLocation?, page: PageRead?) -> BrowserStatus {
        guard browser != nil else { return .notABrowser }
        switch location?.failure ?? page?.failure {
        case .notAllowed: return .automationDenied
        case .notAsked: return .automationNotAsked
        case .javaScriptOff: return .javaScriptOff
        case .timedOut: return .timedOut
        default: return .ok
        }
    }

    private static func timed<T>(_ work: () async -> T) async -> (T, Double) {
        let clock = ContinuousClock()
        let started = clock.now
        let value = await work()
        return (value, milliseconds(clock.now - started))
    }

    private static func milliseconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
    }
}
