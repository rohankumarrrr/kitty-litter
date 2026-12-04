import AppKit
import ShadesCore

final class ChannelHeader: QuietView {
    static let height: CGFloat = 56
    private static let tileSide: CGFloat = 32

    var onIssues: (() -> Void)?
    var onClose: (() -> Void)?
    var onOpen: (() -> Void)?
    var onNotifications: ((ChannelID, ChannelNotifications) -> Void)?
    var onBacklog: ((String) -> Void)?
    var onShowSidebar: (() -> Void)?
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
    var onPhone: (() -> Void)?
    private var title = ""
    private var subtitle: String?
    private var cat: ChannelSpeakerLook?
    private var buttons: [QuietButton] = []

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
        let details = book.talks.contains(id) ? nil : book.listed[id].map(CatWords.threadDetails)
        let about = [name.isEmpty ? CatWords.newThread : name, details].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        return (CatWords.threadTitle, [home, about].filter { !$0.isEmpty }.joined(separator: "  ·  "))
    }

    func show(_ place: ChannelPlace, in book: ChannelBook, backlogs: [String: Backlog] = [:]) {
        (title, subtitle) = Self.words(for: place, in: book)
        cat = nil
        var right: [Action] = []
        switch place {
        case .channel(.shades):
            cat = ChannelSpeakerLook(.cat, in: book)
        case .channel(.kitten(let kitten)):
            cat = ChannelSpeakerLook(.kitten(kitten), in: book)
            if let count = book.issues.first(where: { $0.kitten.id == kitten })?.threads.count, count > 0 {
                right = [Action(CatWords.issues(count)) { [weak self] in self?.onIssues?() }]
            }
            if let count = backlogs[kitten]?.items.count, count > 0 {
                right.append(Action(CatWords.backlog(count)) { [weak self] in self?.onBacklog?(kitten) })
            }
        case .activity, .threads:
            break
        }
        if case .channel(let id) = place { right.append(notificationsButton(for: id, in: book)) }
        setButtons(right)
        describe()
    }

    private func notificationsButton(for id: ChannelID, in book: ChannelBook) -> Action {
        let current = book.waiting.notifications[id.settingsKey] ?? ChannelNotifications()
        let phone = book.waiting.phone
        return Action(current.muted ? CatWords.muted : CatWords.notifications, symbol: current.muted ? "bell.slash" : "bell", opensMenu: true) { [weak self] in
            guard let self, let anchor = self.buttons.last else { return }
            self.notificationsMenu.show(current, phone: phone, under: anchor) { [weak self] in self?.onNotifications?(id, $0) }
        }
    }

    func show(thread id: String, in book: ChannelBook) {
        (title, subtitle) = Self.words(forThread: id, in: book)
        cat = nil
        var right: [Action] = []
        if book.hasPhone, book.catsWork.contains(id), book.home(ofThread: id) == .shades {
            right.append(Action(book.onPhone.contains(id) ? CatWords.hideFromPhone : CatWords.showOnPhone) { [weak self] in self?.onPhone?() })
        }
        if book.knows(thread: id) { right.append(Action(CatWords.openInT3, symbol: "arrow.up.forward.app") { [weak self] in self?.onOpen?() }) }
        right.append(Action(CatWords.closeThread, symbol: "xmark") { [weak self] in self?.onClose?() })
        setButtons(right)
        describe()
    }

    private func describe() {
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel([title, subtitle].compactMap { $0 }.joined(separator: ", "))
        needsDisplay = true
    }

    private struct Action {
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

    private func setButtons(_ right: [Action]) {
        buttons.forEach { $0.removeFromSuperview() }
        var edge = bounds.width - ChannelRowView.margin + Opal.Space.snug
        buttons = right.reversed().map { action in
            let button = action.symbol.map { MessageToolbar.button(action.title, symbol: $0, onPress: action.run) } ?? QuietButton(action.title, style: .text, size: .small, onPress: action.run)
            button.opensMenu = action.opensMenu
            edge -= button.frame.width
            button.frame.origin = NSPoint(x: edge, y: ((Self.height - button.frame.height) / 2).rounded())
            button.autoresizingMask = [.minXMargin]
            return button
        }.reversed()
        buttons.forEach(addSubview)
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
    }

    override func draw(_ dirtyRect: NSRect) {
        var left = showsSidebarButton ? sidebarButton.frame.maxX + Opal.Space.small : leadingMargin
        if let cat {
            let tile = NSRect(x: left, y: ((Self.height - Self.tileSide) / 2).rounded(), width: Self.tileSide, height: Self.tileSide)
            Opal.tile(in: tile, light: cat.jacket.map(Opal.Light.of) ?? .shades)
            CatStamp.draw(CatPose(frame: .sit), jacket: cat.jacket, in: tile.insetBy(dx: Opal.Space.tight, dy: Opal.Space.tight), on: self)
            left = tile.maxX + Opal.Space.cozy
        }

        let room = max((buttons.first?.frame.minX ?? bounds.width - ChannelRowView.margin) - left - Opal.Space.small, 0)
        let line = subtitle.flatMap { $0.isEmpty ? nil : $0 }
        let top = ((bounds.height - TypeRole.title.line - (line == nil ? 0 : TypeRole.caption.line)) / 2).rounded()
        TypeRole.title.words(title, MessagesInk.strong, cut: .byTruncatingTail)
            .draw(in: NSRect(x: left, y: top, width: room, height: TypeRole.title.line))
        if let line {
            TypeRole.caption.words(line, MessagesInk.soft, cut: .byTruncatingTail)
                .draw(in: NSRect(x: left, y: top + TypeRole.title.line, width: room, height: TypeRole.caption.line))
        }

        MessagesInk.line.setFill()
        NSRect(x: 0, y: bounds.height - Opal.line, width: bounds.width, height: Opal.line).fill()
    }
}
