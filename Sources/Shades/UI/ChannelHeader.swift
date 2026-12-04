import AppKit
import ShadesCore

final class ChannelHeader: QuietView {
    static let height: CGFloat = 56
    private static let tileSide: CGFloat = 30

    var onIssues: (() -> Void)?
    var onClose: (() -> Void)?
    var onOpen: (() -> Void)?
    var onNotifications: ((ChannelID, ChannelNotifications) -> Void)?
    var onBacklog: ((String) -> Void)?
    private let notificationsMenu = NotificationsMenu()
    var onPhone: (() -> Void)?
    private var title = ""
    private var subtitle: String?
    private var cat: ChannelSpeakerLook?
    private var buttons: [QuietButton] = []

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
        return Action(current.muted ? CatWords.muted : CatWords.notifications, symbol: current.muted ? "bell.slash" : "bell") { [weak self] in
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
        var run: () -> Void

        init(_ title: String, symbol: String? = nil, run: @escaping () -> Void) {
            self.title = title
            self.symbol = symbol
            self.run = run
        }
    }

    private func setButtons(_ right: [Action]) {
        buttons.forEach { $0.removeFromSuperview() }
        var edge = bounds.width - ChannelRowView.margin + 6
        buttons = right.reversed().map { action in
            let button = action.symbol.map { MessageToolbar.button(action.title, symbol: $0, onPress: action.run) } ?? QuietButton(action.title, style: .text, onPress: action.run)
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

    override func draw(_ dirtyRect: NSRect) {
        var left = windowButtonsEnd.map { max($0 + 14, ChannelRowView.margin) } ?? ChannelRowView.margin
        if let cat {
            let tile = NSRect(x: left, y: ((Self.height - Self.tileSide) / 2).rounded(), width: Self.tileSide, height: Self.tileSide)
            Opal.tile(in: tile, light: cat.jacket.map(Opal.Light.of) ?? .shades)
            CatStamp.draw(CatPose(frame: .sit), jacket: cat.jacket, in: tile.insetBy(dx: 3, dy: 3), on: self)
            left = tile.maxX + 10
        }

        let truncating = NSMutableParagraphStyle()
        truncating.lineBreakMode = .byTruncatingTail
        let room = max((buttons.first?.frame.minX ?? bounds.width - ChannelRowView.margin) - left - 8, 0)
        let name = NSAttributedString(string: title, attributes: [
            .font: MessagesInk.font(ofSize: MessagesInk.toolbarTitle, weight: .semibold),
            .foregroundColor: MessagesInk.strong,
            .paragraphStyle: truncating,
        ])
        let line = subtitle.flatMap { $0.isEmpty ? nil : NSAttributedString(string: $0, attributes: [
            .font: MessagesInk.font(ofSize: MessagesInk.meta),
            .foregroundColor: MessagesInk.soft,
            .paragraphStyle: truncating,
        ]) }
        let nameHeight = ceil(name.size().height)
        let lineHeight = line.map { ceil($0.size().height) + 1 } ?? 0
        let top = ((bounds.height - nameHeight - lineHeight) / 2).rounded()
        name.draw(in: NSRect(x: left, y: top, width: room, height: nameHeight))
        line?.draw(in: NSRect(x: left, y: top + nameHeight + 1, width: room, height: lineHeight))

        MessagesInk.line.setFill()
        NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()
    }
}
