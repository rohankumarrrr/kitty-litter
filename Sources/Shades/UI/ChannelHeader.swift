import AppKit
import ShadesCore

final class ChannelHeader: QuietView {
    static let height = Opal.Space.section
    private static let tileSide = Opal.Space.block
    private static let threadCatSide = Opal.Space.row

    struct ExtraAction {
        var title: String
        var symbol: String?
        var opensMenu: Bool
        var run: () -> Void

        init(_ title: String, symbol: String? = nil, opensMenu: Bool = false, run: @escaping () -> Void) {
            self.title = title
            self.symbol = symbol
            self.opensMenu = opensMenu
            self.run = run
        }
    }

    var onIssues: (() -> Void)?
    var onClose: (() -> Void)?
    var onOpen: (() -> Void)?
    var onTogglePin: (() -> Void)?
    var onNotifications: ((ChannelID, ChannelNotifications) -> Void)?
    var onBacklog: ((String) -> Void)?
    var onShowSidebar: (() -> Void)?
    var onPhone: (() -> Void)?

    var extraTrailingActions: [ExtraAction] = [] {
        didSet {
            rebuildButtons()
        }
    }

    var accessoryView: NSView? {
        didSet {
            oldValue?.removeFromSuperview()
            if let accessoryView { addSubview(accessoryView) }
            needsLayout = true
            needsDisplay = true
        }
    }

    var showsSidebarButton = false {
        didSet {
            guard showsSidebarButton != oldValue else { return }
            sidebarButton.isHidden = !showsSidebarButton
            needsLayout = true
            needsDisplay = true
        }
    }

    let sidebarButton: QuietButton = {
        let button = QuietButton("", style: .quiet, size: .icon, leadingSymbol: "sidebar.leading")
        button.setAccessibilityLabel("Show sidebar")
        button.toolTip = "Show sidebar (⌘B)"
        button.isHidden = true
        return button
    }()

    private let notificationsMenu = NotificationsMenu()
    private var title = ""
    private var subtitle: String?
    private var isThreadMode = false
    private var cat: ChannelSpeakerLook?
    private var baseActions: [ExtraAction] = []
    private(set) var buttons: [QuietButton] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        sidebarButton.onPress = { [weak self] in self?.onShowSidebar?() }
        addSubview(sidebarButton)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    static func words(for place: ChannelPlace, in book: ChannelBook) -> (title: String, subtitle: String?) {
        switch place {
        case .activity:
            return (CatWords.activityTitle, CatWords.activitySubtitle)
        case .threads:
            return (CatWords.threadsTitle, CatWords.threadsSubtitle)
        case .channel(.shades):
            return (CatWords.shades, CatWords.shadesSubtitle)
        case .channel(let id):
            let status = book.statuses.first { .of($0.kitten) == id }
            return (book.name(of: id), status.map { "\($0.kitten.role) · \(CatWords.kittenState($0.state))" })
        }
    }

    static func words(forThread id: String, in book: ChannelBook) -> (title: String, subtitle: String?) {
        let home = book.home(ofThread: id).map(book.name) ?? ""
        let name = book.title(ofThread: id)
        let details = book.talks.contains(id) ? nil : book.listed[id].map { CatWords.threadDetails($0, hidingProject: home) }
        let about = [name.isEmpty ? CatWords.newThread : name, details].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        return (CatWords.threadTitle, [home, about].filter { !$0.isEmpty }.joined(separator: "  ·  "))
    }

    static func macWords(forThread id: String, in book: ChannelBook) -> (title: String, subtitle: String?) {
        let home = book.home(ofThread: id).map(book.name) ?? ""
        let name = book.title(ofThread: id)
        let details = book.talks.contains(id) ? nil : book.listed[id].map { CatWords.threadDetails($0, hidingProject: home) }
        let about = [name.isEmpty ? CatWords.newThread : name, details].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        if home.isEmpty {
            return (about.isEmpty ? CatWords.threadTitle : about, nil)
        }
        return (home, about)
    }

    func show(_ place: ChannelPlace, in book: ChannelBook, backlogs: [String: Backlog] = [:]) {
        isThreadMode = false
        (title, subtitle) = Self.words(for: place, in: book)
        cat = nil
        var right: [ExtraAction] = []
        switch place {
        case .channel(.shades):
            cat = ChannelSpeakerLook(.cat, in: book)
        case .channel(.kitten(let kitten)):
            cat = ChannelSpeakerLook(.kitten(kitten), in: book)
            if let count = book.issues.first(where: { $0.kitten.id == kitten })?.threads.count, count > 0 {
                right = [ExtraAction(CatWords.issues(count)) { [weak self] in self?.onIssues?() }]
            }
            if let count = backlogs[kitten]?.items.count, count > 0 {
                right.append(ExtraAction(CatWords.backlog(count)) { [weak self] in self?.onBacklog?(kitten) })
            }
        case .activity, .threads:
            break
        }
        if case .channel(let id) = place { right.append(notificationsButton(for: id, in: book)) }
        baseActions = right
        rebuildButtons()
        describe()
    }

    private func notificationsButton(for id: ChannelID, in book: ChannelBook) -> ExtraAction {
        let current = book.waiting.notifications[id.settingsKey] ?? ChannelNotifications()
        let phone = book.waiting.phone
        return ExtraAction(current.muted ? CatWords.muted : CatWords.notifications, symbol: current.muted ? "bell.slash" : "bell", opensMenu: true) { [weak self] in
            guard let self, let anchor = self.buttons.last else { return }
            self.notificationsMenu.show(current, phone: phone, under: anchor) { [weak self] in self?.onNotifications?(id, $0) }
        }
    }

    func show(thread id: String, in book: ChannelBook) {
        isThreadMode = true
        (title, subtitle) = Self.macWords(forThread: id, in: book)
        switch book.home(ofThread: id) {
        case .kitten(let kitten):
            cat = ChannelSpeakerLook(.kitten(kitten), in: book)
        case .shades:
            cat = ChannelSpeakerLook(.cat, in: book)
        case nil:
            cat = nil
        }
        var right: [ExtraAction] = []
        let pinned = book.pinnedThreads.contains(id)
        right.append(ExtraAction(pinned ? "Unpin" : "Pin", symbol: pinned ? "pin.fill" : "pin") { [weak self] in
            self?.onTogglePin?()
        })
        if book.hasPhone, book.catsWork.contains(id), book.home(ofThread: id) == .shades {
            right.append(ExtraAction(book.onPhone.contains(id) ? CatWords.hideFromPhone : CatWords.showOnPhone) { [weak self] in self?.onPhone?() })
        }
        if book.knows(thread: id) {
            right.append(ExtraAction(CatWords.openInT3, symbol: "arrow.up.forward.app") { [weak self] in self?.onOpen?() })
        }
        right.append(ExtraAction(CatWords.closeThread, symbol: "xmark") { [weak self] in self?.onClose?() })
        baseActions = right
        rebuildButtons()
        describe()
    }

    private func describe() {
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel([title, subtitle].compactMap { $0 }.joined(separator: ", "))
        needsDisplay = true
    }

    private func rebuildButtons() {
        buttons.forEach { $0.removeFromSuperview() }
        let all = extraTrailingActions + baseActions
        buttons = all.map { action in
            let button = action.symbol.map { MessageToolbar.button(action.title, symbol: $0, onPress: action.run) }
                ?? QuietButton(action.title, style: .text, size: .small, onPress: action.run)
            button.opensMenu = action.opensMenu
            return button
        }
        buttons.forEach(addSubview)
        layoutButtons()
        needsDisplay = true
    }

    private func layoutButtons() {
        var edge = bounds.width - ChannelRowView.margin + Opal.Space.snug
        for button in buttons.reversed() {
            edge -= button.frame.width
            button.frame.origin = NSPoint(x: edge, y: ((bounds.height - button.frame.height) / 2).rounded())
            edge -= Opal.Space.hair
        }
        if let accessoryView {
            let accessoryWidth = accessoryView.frame.width
            let accessoryHeight = accessoryView.frame.height
            let x = edge - accessoryWidth - Opal.Space.small
            accessoryView.frame.origin = NSPoint(x: x, y: ((bounds.height - accessoryHeight) / 2).rounded())
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }

    var windowButtonsEnd: CGFloat? {
        [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
            .compactMap { window?.standardWindowButton($0) }
            .filter { !$0.isHidden }
            .map { convert($0.bounds, from: $0) }
            .filter { $0.intersects(bounds) }
            .map(\.maxX).max()
    }

    private var leadingMargin: CGFloat {
        windowButtonsEnd.map { max($0 + Opal.Space.medium, ChannelRowView.margin) } ?? ChannelRowView.margin
    }

    override func layout() {
        super.layout()
        if showsSidebarButton {
            sidebarButton.frame.origin = NSPoint(
                x: max(leadingMargin - Opal.Space.tight, Opal.Space.small),
                y: ((bounds.height - sidebarButton.frame.height) / 2).rounded()
            )
        }
        layoutButtons()
    }

    override func draw(_ dirtyRect: NSRect) {
        var left = showsSidebarButton ? sidebarButton.frame.maxX + Opal.Space.small : leadingMargin
        let trailingLimit: CGFloat = if let accessoryView, !accessoryView.isHidden {
            accessoryView.frame.minX - Opal.Space.small
        } else {
            (buttons.first?.frame.minX ?? bounds.width - ChannelRowView.margin) - Opal.Space.small
        }

        if isThreadMode {
            if let cat {
                let catRect = NSRect(
                    x: left,
                    y: ((bounds.height - Self.threadCatSide) / 2).rounded(),
                    width: Self.threadCatSide,
                    height: Self.threadCatSide
                )
                CatStamp.draw(CatPose(frame: .sit), jacket: cat.jacket, in: catRect, on: self)
                left = catRect.maxX + Opal.Space.small
            }

            let room = max(trailingLimit - left, 0)
            let nameWords = TypeRole.name.words(title, MessagesInk.strong, cut: .byTruncatingTail)
            let line = subtitle.flatMap { $0.isEmpty ? nil : $0 }
            let nameWidth = line == nil ? room : min(ceil(nameWords.size().width), room)
            nameWords.draw(in: NSRect(
                x: left,
                y: ((bounds.height - TypeRole.name.line) / 2).rounded(),
                width: nameWidth,
                height: TypeRole.name.line
            ))
            if let line {
                let detailX = left + nameWidth + Opal.Space.small
                let detailWidth = max(trailingLimit - detailX, 0)
                if detailWidth > 0 {
                    TypeRole.body.words(line, MessagesInk.soft, cut: .byTruncatingTail).draw(in: NSRect(
                        x: detailX,
                        y: ((bounds.height - TypeRole.body.line) / 2).rounded(),
                        width: detailWidth,
                        height: TypeRole.body.line
                    ))
                }
            }
        } else {
            if let cat {
                let tile = NSRect(x: left, y: ((bounds.height - Self.tileSide) / 2).rounded(), width: Self.tileSide, height: Self.tileSide)
                Opal.tile(in: tile, light: cat.jacket.map(Opal.Light.of) ?? .shades)
                CatStamp.draw(CatPose(frame: .sit), jacket: cat.jacket, in: tile.insetBy(dx: Opal.Space.tight, dy: Opal.Space.tight), on: self)
                left = tile.maxX + Opal.Space.cozy
            }

            let room = max(trailingLimit - left, 0)
            let line = subtitle.flatMap { $0.isEmpty ? nil : $0 }
            let top = ((bounds.height - TypeRole.title.line - (line == nil ? 0 : TypeRole.caption.line)) / 2).rounded()
            TypeRole.title.words(title, MessagesInk.strong, cut: .byTruncatingTail)
                .draw(in: NSRect(x: left, y: top, width: room, height: TypeRole.title.line))
            if let line {
                TypeRole.caption.words(line, MessagesInk.soft, cut: .byTruncatingTail)
                    .draw(in: NSRect(x: left, y: top + TypeRole.title.line, width: room, height: TypeRole.caption.line))
            }
        }

        MessagesInk.line.setFill()
        NSRect(x: 0, y: bounds.height - Opal.line, width: bounds.width, height: Opal.line).fill()
    }
}
