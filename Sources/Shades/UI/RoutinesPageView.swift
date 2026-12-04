import AppKit
import ShadesCore

final class RoutinesPageView: QuietView {
    private static let topBarHeight = Opal.Space.section

    var onOpenThread: ((String, ChannelID?) -> Void)?
    var onAction: ((MessagesAction) -> Void)?
    var onShowSidebar: (() -> Void)?
    var now: () -> Date = Date.init

    var showsSidebarButton = false {
        didSet {
            guard showsSidebarButton != oldValue else { return }
            sidebarButton.isHidden = !showsSidebarButton
            needsLayout = true
        }
    }

    let sidebarButton: QuietButton = {
        let button = QuietButton("", style: .quiet, size: .icon, leadingSymbol: "sidebar.leading")
        button.setAccessibilityLabel("Show sidebar")
        button.toolTip = "Show sidebar (⌘B)"
        button.isHidden = true
        return button
    }()

    let shell = PageShell()
    private let columnView = PageDocumentView()
    private let headerView = RoutinesPageHeader()
    private let noteView = RoutinesNoteView(CatWords.routinesNote)
    private(set) var groupHeaders: [RoutinesKittenHeader] = []
    private(set) var routineRows: [RoutineRowView] = []
    private(set) var emptyState: OpalEmptyState?

    private var book: ChannelBook?
    private var lastGroups: [RoutineGroup]?
    private var contentViews: [NSView] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        sidebarButton.onPress = { [weak self] in self?.onShowSidebar?() }
        addSubview(shell)
        addSubview(sidebarButton)
        shell.document.addSubview(columnView)
        columnView.addSubview(headerView)
        columnView.addSubview(noteView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }

    func show(_ book: ChannelBook) {
        self.book = book
        let groups = RoutineBoard.groups(in: book, now: now())
        if groups != lastGroups {
            lastGroups = groups
            rebuild(groups: groups)
        }
        layoutDocument()
    }

    func refreshTimes() {
        guard let book else { return }
        show(book)
    }

    func restyle() {
        lastGroups = nil
        if let book { show(book) }
        headerView.needsDisplay = true
        noteView.needsDisplay = true
        needsDisplay = true
    }

    private func rebuild(groups: [RoutineGroup]) {
        contentViews.forEach { $0.removeFromSuperview() }
        contentViews = []
        groupHeaders = []
        routineRows = []
        emptyState = nil

        if groups.isEmpty {
            let empty = OpalEmptyState(
                symbol: "clock.arrow.circlepath",
                title: CatWords.routinesEmptyTitle,
                message: CatWords.routinesEmptyMessage
            )
            emptyState = empty
            contentViews.append(empty)
            columnView.addSubview(empty)
        } else {
            for group in groups {
                let header = RoutinesKittenHeader(group: group)
                groupHeaders.append(header)
                contentViews.append(header)
                columnView.addSubview(header)

                for (index, entry) in group.entries.enumerated() {
                    let row = RoutineRowView(entry: entry, showsDivider: index + 1 < group.entries.count)
                    row.onOpenThread = { [weak self] threadID, home in
                        self?.onOpenThread?(threadID, home)
                    }
                    row.onToggleEnabled = { [weak self] enabled in
                        self?.onAction?(.setRoutineEnabled(id: entry.task.id, enabled: enabled, machine: entry.task.machine))
                    }
                    row.onRunNow = { [weak self] in
                        self?.onAction?(.runRoutineNow(id: entry.task.id, machine: entry.task.machine))
                    }
                    routineRows.append(row)
                    contentViews.append(row)
                    columnView.addSubview(row)
                }
            }
        }
    }

    private func layoutDocument() {
        let width = bounds.width
        let column = PageShell.column(in: width)
        let pad = Opal.Space.large

        var y: CGFloat = showsSidebarButton ? Self.topBarHeight + Opal.Space.large : PageShell.topPadding

        let headerHeight = headerView.naturalHeight(width: column.width)
        headerView.frame = NSRect(x: pad, y: y, width: column.width, height: headerHeight)
        y += headerHeight + Opal.Space.block

        var isFirstGroup = true
        for view in contentViews {
            if let header = view as? RoutinesKittenHeader {
                if !isFirstGroup { y += Opal.Space.block }
                isFirstGroup = false
                let height = header.naturalHeight
                header.frame = NSRect(x: pad, y: y, width: column.width, height: height)
                y += height + Opal.Space.tight
            } else if let row = view as? RoutineRowView {
                let outset = RoutineRowView.horizontalOutset
                let height = row.naturalHeight(columnWidth: column.width)
                row.frame = NSRect(x: pad - outset, y: y, width: column.width + outset * 2, height: height)
                y += height
            } else if let empty = view as? OpalEmptyState {
                let height = empty.naturalHeight(width: column.width)
                empty.frame = NSRect(x: pad, y: y, width: column.width, height: height)
                y += height
            }
        }

        y += Opal.Space.block
        let noteHeight = noteView.naturalHeight(width: column.width)
        noteView.frame = NSRect(x: pad, y: y, width: column.width, height: noteHeight)
        y += noteHeight

        let totalHeight = max(y + PageShell.bottomPadding, shell.bounds.height)
        let docFrame = NSRect(x: 0, y: 0, width: width, height: totalHeight)
        if shell.document.frame != docFrame { shell.document.frame = docFrame }
        let colFrame = NSRect(x: column.minX - pad, y: 0, width: column.width + pad * 2, height: totalHeight)
        if columnView.frame != colFrame { columnView.frame = colFrame }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if point.y < Self.topBarHeight {
            window?.performDrag(with: event)
        }
    }

    override func layout() {
        super.layout()
        if shell.frame != bounds { shell.frame = bounds }
        if showsSidebarButton {
            sidebarButton.frame.origin = NSPoint(
                x: Opal.Space.large,
                y: ((Self.topBarHeight - sidebarButton.frame.height) / 2).rounded()
            )
        }
        layoutDocument()
    }
}

final class RoutinesKittenHeader: QuietView {
    private static let catSide = Opal.Space.row

    let group: RoutineGroup
    private let jacket: UInt32?

    init(group: RoutineGroup) {
        self.group = group
        jacket = group.kitten.flatMap { ChannelSpeakerLook.color(of: $0) }
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel("\(group.title), \(CatWords.routineCount(group.entries.count))")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var naturalHeight: CGFloat {
        max(Self.catSide, TypeRole.name.line) + Opal.Space.tight
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let iconRect = NSRect(
            x: 0,
            y: ((bounds.height - Self.catSide) / 2).rounded(),
            width: Self.catSide,
            height: Self.catSide
        )
        if group.kitten != nil {
            CatStamp.draw(CatPose(frame: .sit), jacket: jacket, in: iconRect, on: self)
        } else {
            Icon.standard.draw("clock", MessagesInk.soft, in: iconRect)
        }

        let nameX = iconRect.maxX + Opal.Space.small
        let countText = CatWords.routineCount(group.entries.count)
        let countWords = TypeRole.count.words(countText, MessagesInk.soft)
        let countWidth = ceil(countWords.size().width)

        let nameWords = TypeRole.name.words(group.title, MessagesInk.strong, cut: .byTruncatingTail)
        let maxNameWidth = max(bounds.width - nameX - countWidth - Opal.Space.small, 0)
        let nameWidth = min(ceil(nameWords.size().width), maxNameWidth)
        nameWords.draw(in: NSRect(
            x: nameX,
            y: ((bounds.height - TypeRole.name.line) / 2).rounded(),
            width: nameWidth,
            height: TypeRole.name.line
        ))

        let countX = nameX + nameWidth + Opal.Space.small
        if countX < bounds.width {
            countWords.draw(in: NSRect(
                x: countX,
                y: ((bounds.height - TypeRole.count.line) / 2).rounded(),
                width: min(countWidth, bounds.width - countX),
                height: TypeRole.count.line
            ))
        }
    }
}

private final class RoutinesPageHeader: QuietView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("\(CatWords.routinesTitle), \(CatWords.routinesSubtitle)")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func subtitleHeight(width: CGFloat) -> CGFloat {
        guard width > 0 else { return TypeRole.body.line }
        let words = TypeRole.body.words(CatWords.routinesSubtitle, MessagesInk.soft)
        return ceil(words.boundingRect(
            with: NSSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        ).height)
    }

    func naturalHeight(width: CGFloat) -> CGFloat {
        TypeRole.page.line + Opal.Space.small + subtitleHeight(width: width)
    }

    override func draw(_ dirtyRect: NSRect) {
        TypeRole.page.words(CatWords.routinesTitle, MessagesInk.strong, cut: .byTruncatingTail)
            .draw(in: NSRect(x: 0, y: 0, width: bounds.width, height: TypeRole.page.line))
        let subHeight = subtitleHeight(width: bounds.width)
        TypeRole.body.words(CatWords.routinesSubtitle, MessagesInk.soft).draw(
            with: NSRect(x: 0, y: TypeRole.page.line + Opal.Space.small, width: bounds.width, height: subHeight),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
    }
}

private final class RoutinesNoteView: QuietView {
    let text: String

    init(_ text: String) {
        self.text = text
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(text)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func naturalHeight(width: CGFloat) -> CGFloat {
        guard width > 0 else { return TypeRole.caption.line }
        let words = TypeRole.caption.words(text, MessagesInk.soft)
        return ceil(words.boundingRect(
            with: NSSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        ).height)
    }

    override func draw(_ dirtyRect: NSRect) {
        TypeRole.caption.words(text, MessagesInk.soft).draw(
            with: bounds,
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
    }
}
