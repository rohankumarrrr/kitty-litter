import AppKit

@MainActor
final class OpalSheet: NSView {
    struct Section {
        var title: String
        var note: String
        var view: NSView
    }

    static let width: CGFloat = 1180
    static let margin = Opal.Space.section
    static let room = width - margin * 2

    private var placed: [(section: Section, top: CGFloat)] = []

    init(jackets: [UInt32]) {
        super.init(frame: .zero)
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        var y = Self.margin
        for section in OpalSections.all(jackets: jackets) {
            placed.append((section, y))
            y += TypeRole.title.line + TypeRole.body.line + Opal.Space.large
            section.view.setFrameOrigin(NSPoint(x: Self.margin, y: y))
            addSubview(section.view)
            y += section.view.frame.height + Opal.Space.section
        }
        setFrameSize(NSSize(width: Self.width, height: y))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    static func draw(to folder: String, jackets: [UInt32]) -> URL? {
        let url = URL(fileURLWithPath: folder, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let file = url.appendingPathComponent("opal.png")
        let sheet = OpalSheet(jackets: jackets)
        // Outside the repo: AppKit only knows which way is down for a view's shadow once the view is in a window.
        let window = NSWindow(contentRect: sheet.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = sheet
        guard let png = ChannelImages.png(of: sheet), (try? png.write(to: file)) != nil else { return nil }
        return file
    }

    override func draw(_ dirtyRect: NSRect) {
        MessagesInk.paper.setFill()
        bounds.fill()
        for (section, top) in placed {
            TypeRole.title.words(section.title, MessagesInk.strong).draw(at: NSPoint(x: Self.margin, y: top))
            TypeRole.body.words(section.note, MessagesInk.soft).draw(at: NSPoint(x: Self.margin, y: top + TypeRole.title.line))
        }
    }
}

final class SheetDrawing: NSView {
    private let work: (NSView) -> Void

    init(height: CGFloat, _ work: @escaping (NSView) -> Void) {
        self.work = work
        super.init(frame: NSRect(x: 0, y: 0, width: OpalSheet.room, height: height))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) { work(self) }
}
