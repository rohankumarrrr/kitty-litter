import CoreGraphics
import Foundation

public struct ScreenSnapshot: Sendable {
    public static let appWindowAttachmentName = "kitty-litter-window.jpg"

    public var capturedAt: Date
    public var appName: String?
    public var bundleID: String?
    public var windowTitle: String?
    public var url: URL?
    public var selectedText: String?
    public var pageText: String?
    public var screenshotJPEG: Data?
    public var focusRegion: CGRect?
    public var screenshotArea: CGRect?
    public var elements: [ScreenElement]
    public var isPrivate: Bool
    public var isViewingAppWindow: Bool
    public var appWindowJPEG: Data?
    public var includesAppWindowAttachment: Bool
    public var droppedNames: [String]
    public var pictures: [AgentAttachment]
    public var files: [AgentAttachment]

    public init(
        capturedAt: Date = Date(),
        appName: String? = nil,
        bundleID: String? = nil,
        windowTitle: String? = nil,
        url: URL? = nil,
        selectedText: String? = nil,
        pageText: String? = nil,
        screenshotJPEG: Data? = nil,
        focusRegion: CGRect? = nil,
        screenshotArea: CGRect? = nil,
        elements: [ScreenElement] = [],
        isPrivate: Bool = false,
        isViewingAppWindow: Bool = false,
        appWindowJPEG: Data? = nil,
        includesAppWindowAttachment: Bool = false,
        droppedNames: [String] = [],
        pictures: [AgentAttachment] = [],
        files: [AgentAttachment] = []
    ) {
        self.capturedAt = capturedAt
        self.appName = appName
        self.bundleID = bundleID
        self.windowTitle = windowTitle
        self.url = url
        self.selectedText = selectedText
        self.pageText = pageText
        self.screenshotJPEG = screenshotJPEG
        self.focusRegion = focusRegion
        self.screenshotArea = screenshotArea
        self.elements = elements
        self.isPrivate = isPrivate
        self.isViewingAppWindow = isViewingAppWindow
        self.appWindowJPEG = appWindowJPEG
        self.includesAppWindowAttachment = includesAppWindowAttachment
        self.droppedNames = droppedNames
        self.pictures = pictures
        self.files = files
    }

    public var isDropped: Bool { !droppedNames.isEmpty }
    public var hasAttachedFiles: Bool { isDropped && !isPrivate && !(pictures.isEmpty && files.isEmpty) }
    public var hasAppWindow: Bool { (!isPrivate || isViewingAppWindow) && appWindowJPEG != nil }

    public var attachedOnly: ScreenSnapshot {
        if isPrivate { return ScreenSnapshot(capturedAt: capturedAt, isPrivate: true) }
        return ScreenSnapshot(capturedAt: capturedAt, droppedNames: droppedNames, pictures: pictures, files: files)
    }

    public var appWindowOnly: ScreenSnapshot? {
        restricted(attached: false, appWindow: true)
    }

    public func restricted(attached: Bool, appWindow: Bool) -> ScreenSnapshot? {
        let keptAttached = attached && hasAttachedFiles
        let keptAppWindow = appWindow && hasAppWindow
        guard keptAttached || keptAppWindow else { return nil }
        return ScreenSnapshot(
            capturedAt: capturedAt,
            isViewingAppWindow: keptAppWindow ? isViewingAppWindow : false,
            appWindowJPEG: keptAppWindow ? appWindowJPEG : nil,
            includesAppWindowAttachment: keptAppWindow,
            droppedNames: keptAttached ? droppedNames : [],
            pictures: keptAttached ? pictures : [],
            files: keptAttached ? files : []
        )
    }

    public var withoutPathsOnThisMac: ScreenSnapshot {
        var elsewhere = self
        if elsewhere.url?.isFileURL == true { elsewhere.url = nil }
        return elsewhere
    }

    public var attachments: [AgentAttachment] {
        if isPrivate { return [] }
        if isDropped {
            var all = pictures + files
            if includesAppWindowAttachment, let appWindowJPEG {
                all.append(AgentAttachment(name: Self.appWindowAttachmentName, mimeType: "image/jpeg", data: appWindowJPEG))
            }
            return all
        }
        if includesAppWindowAttachment, let appWindowJPEG {
            return [AgentAttachment(name: Self.appWindowAttachmentName, mimeType: "image/jpeg", data: appWindowJPEG)]
        }
        return screenshotJPEG.map { [AgentAttachment(name: "screen.jpg", mimeType: "image/jpeg", data: $0)] } ?? []
    }

    public var isEmpty: Bool {
        screenshotJPEG == nil && !(includesAppWindowAttachment && appWindowJPEG != nil)
            && appName == nil && windowTitle == nil && url == nil
            && selectedText?.isEmpty != false && pageText?.isEmpty != false
            && elements.isEmpty && droppedNames.isEmpty && pictures.isEmpty && files.isEmpty
    }
}

public struct ScreenElement: Sendable, Equatable {
    public var role: String
    public var label: String
    public var frame: CGRect

    public init(role: String, label: String, frame: CGRect) {
        self.role = role
        self.label = label
        self.frame = frame
    }
}

public struct CaptureOptions: Sendable {
    public var includeScreenshot: Bool
    public var includePageText: Bool
    public var includeElements: Bool
    public var focusRegion: CGRect?
    public var appWindowID: CGWindowID?
    public var isViewingAppWindow: Bool

    public init(
        includeScreenshot: Bool = true,
        includePageText: Bool = true,
        includeElements: Bool = true,
        focusRegion: CGRect? = nil,
        appWindowID: CGWindowID? = nil,
        isViewingAppWindow: Bool = false
    ) {
        self.includeScreenshot = includeScreenshot
        self.includePageText = includePageText
        self.includeElements = includeElements
        self.focusRegion = focusRegion
        self.appWindowID = appWindowID
        self.isViewingAppWindow = isViewingAppWindow
    }
}

public protocol ScreenContextProviding: AnyObject, Sendable {
    func snapshot(_ options: CaptureOptions) async throws -> ScreenSnapshot
    func pickRegion() async -> CGRect?
    func saveScreenshot(of snapshot: ScreenSnapshot) throws -> String?
}
