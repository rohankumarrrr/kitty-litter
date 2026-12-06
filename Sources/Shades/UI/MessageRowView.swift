import AppKit
import ShadesCore

final class MessageRowView: ChannelRowView {
    private static let clampedLines = 30
    private static let minWidth: CGFloat = 60
    static let pad = Opal.Space.small
    private static let insetX = Opal.Space.medium
    private static let insetY = Opal.Space.small
    private static let gap = Opal.Space.tight
    private static let replyToolbarGap = Opal.Space.medium
    private static let widestYou: CGFloat = 0.8
    static let stillGoingAlpha = 0.55
    private static let speakerCatSide = Opal.Space.row
    private static let docTileWidth: CGFloat = 176
    private static let docTileHeight: CGFloat = ImageTileButton.side
    private static let fileGap = Opal.Space.small
    private static let chipHeight = Opal.Space.row
    private static var contextHeight: CGFloat { TypeRole.caption.line }

    var onOpen: (() -> Void)?
    var onReply: (() -> Void)?
    var onCopy: ((String) -> Void)?
    var onShowMore: (() -> Void)?
    var onTryAgain: (() -> Void)?
    var onReact: ((Reaction) -> Void)?
    var onShowPicture: ((URL) -> Void)?
    var onInspectPicture: ((NSImage, String) -> Void)?
    var onOpenFile: ((WorkspaceFileRef) -> Void)?
    var onPress: (() -> Void)?
    var onMarkUnread: (() -> Void)?
    var onMarkRead: (() -> Void)?
    var isExpanded = false
    var drawsQuickly = false {
        didSet { if drawsQuickly != oldValue { needsDisplay = true } }
    }
    var showsSpeaker = false {
        didSet {
            guard showsSpeaker != oldValue else { return }
            fitted = nil
            needsDisplay = true
        }
    }
    var isNewestFinishedReply = false {
        didSet {
            guard isNewestFinishedReply != oldValue else { return }
            updatePersistentToolbar()
        }
    }
    var replyBar: ReplyBar? { didSet { fitted = nil } }
    var context: String? { didSet { fitted = nil } }
    var onDismissFailure: (() -> Void)?
    var isFailureDismissed = false {
        didSet {
            guard isFailureDismissed != oldValue else { return }
            fitted = nil
            needsDisplay = true
        }
    }
    var hasVisibleFailure: Bool { failure != nil && !isFailureDismissed }
    private(set) var isFound = false { didSet { needsDisplay = true } }
    private var foundTimer: Timer?

    let message: ChannelMessage
    private let look: ChannelSpeakerLook
    private let words: ChannelTextBlock?
    private let failure: ChannelTextBlock?
    private var showMore: QuietButton?
    private var tryAgain: QuietButton?
    private var dismissFailure: QuietButton?
    private(set) var toolbar: MessageToolbar?
    private var reactionChips: [QuietButton] = []
    private var addReaction: QuietButton?
    private(set) var codeButtons: [QuietButton] = []
    private(set) var imageTiles: [ImageTileButton] = []
    private(set) var fileCards: [SentFileCardView] = []
    private(set) var bubble = NSRect.zero
    private var wordsOrigin = NSPoint.zero
    private var fileFrames: [NSRect] = []
    private lazy var pictures: [NSImage?] = message.files.map { $0.thumbnail.flatMap(NSImage.init(data:)) }
    private lazy var workspaceFiles: [WorkspaceFileRef] = message.workspaceFiles
    private var tileButtons: [Int: ImageTileButton] = [:]
    private var webButtons: [Int: QuietButton] = [:]
    var webPictures: [URL] { message.files.compactMap { $0.thumbnail == nil ? $0.source?.webAddress : nil } }
    private var failureGeometry: StoppedNoticeLayout.Geometry?
    private(set) var replyBarFrame = NSRect.zero
    private(set) var notesFrame: NSRect?
    private var speakerTop: CGFloat = 0
    private var speakerHeight: CGFloat = 0
    private var toolbarTop: CGFloat = 0
    private var fitted: (width: CGFloat, isExpanded: Bool, showsSpeaker: Bool, isFailureDismissed: Bool, height: CGFloat)?

    init(message: ChannelMessage, look: ChannelSpeakerLook, words laidOut: MessageWords? = nil) {
        self.message = message
        self.look = look
        let laidOut = laidOut ?? MessageWords(message, look: look)
        words = laidOut.words
        failure = laidOut.failure
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func accessibilityLabel() -> String? {
        let said = message.text ?? (message.isStillGoing ? CatWords.stillGoing : nil)
        let reactions = message.reactions?.map(\.emoji).joined(separator: " ")
        let notes = message.earlierNotes > 0 ? CatWords.earlierNotes(message.earlierNotes) : nil
        return ([context, look.name, notes, time, said] + message.files.map { CatWords.attached($0.name) } + workspaceFiles.map(\.name) + [hasVisibleFailure ? message.failure : nil, reactions.flatMap { $0.isEmpty ? nil : $0 }, replyBar?.accessibilityWords(now: Date())]).compactMap { $0 }.joined(separator: ", ")
    }

    override var isPressable: Bool { onPress != nil }
    override func press() { onPress?() }
    override var takesFocus: Bool { true }

    override var actions: [(name: String, run: () -> Void)] {
        let all: [(name: String, run: (() -> Void)?)] = [
            (CatWords.threadTitle, onPress),
            ("Try again", onTryAgain),
            ("Reply", onReply),
            (CatWords.openInT3, onOpen),
            (CatWords.markRead, onMarkRead),
            (CatWords.markUnread, onMarkUnread),
            ("Copy", message.text == nil ? nil : { [weak self] in self?.copyPressed() }),
            (CatWords.react, onReact == nil ? nil : { [weak self] in self?.showReactions() }),
        ]
        return all.compactMap { action in action.run.map { (action.name, $0) } }
    }

    override func actionsMenu() -> NSMenu? {
        let menu = super.actionsMenu()
        menu?.item(withTitle: CatWords.react)?.submenu = reactionsMenu()
        return menu
    }

    override var textBlocks: [ChannelTextBlock] { [words, isFailureDismissed ? nil : failure].compactMap { $0 } }
    var isCut: Bool { words?.isCut ?? false }
    var isYours: Bool { look.isYou }
    var fill: NSColor { look.bubbleFill }
    var light: Opal.Light? { nil }

    func pressShowMore() { onShowMore?() }

    func updateStreamedText(_ text: String, pulls: [String: String]) {
        guard let words else { return }
        words.restyle(ChannelMarkdown.attributed(text, as: look.isYou ? .said : .reply, color: MessagesInk.text, pulls: pulls))
        fitted = nil
        needsDisplay = true
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter
    }()

    private lazy var formattedTime: String = Self.timeFormatter.string(from: message.at)
    private var hasNotesToolTip = false

    private var time: String { message.isSending ? CatWords.sending : formattedTime }

    private var keepsToolbarVisible: Bool {
        isNewestFinishedReply && !look.isYou && !message.isStillGoing && !message.isSending
    }

    private var hasSpeakerHeader: Bool {
        !look.isYou && (showsSpeaker || message.earlierNotes > 0)
    }

    private func frame(of replyBar: ReplyBar, top: CGFloat, in col: NSRect) -> NSRect {
        let barWidth = min(replyBar.width(now: Date()), col.width)
        return NSRect(x: look.isYou ? col.maxX - barWidth : col.minX - Opal.Space.tight, y: top, width: barWidth, height: ReplyBar.height)
    }

    private func copyPressed() {
        guard let text = message.text else { return }
        onCopy?(text)
        toolbar?.button("Copy").map(Self.showCopied)
    }

    func copyMessage() -> Bool {
        guard message.text != nil else { return false }
        copyPressed()
        return true
    }

    private static func showCopied(_ button: QuietButton) {
        let symbol = button.symbol
        button.symbol = "checkmark"
        Timer.scheduledTimer(withTimeInterval: 1.2, repeats: false) { [weak button] _ in
            MainActor.assumeIsolated { button?.symbol = symbol }
        }
    }

    private var toolbarActions: [(name: String, symbol: String, run: () -> Void)] {
        let all: [(name: String, symbol: String, run: (() -> Void)?)] = [
            ("Copy", "doc.on.doc", message.text == nil ? nil : { [weak self] in self?.copyPressed() }),
            (CatWords.react, "face.smiling", onReact == nil ? nil : { [weak self] in self?.showReactions(from: self?.toolbar?.button(CatWords.react)) }),
            ("Reply", "text.bubble", onReply),
            (CatWords.markUnread, "envelope.badge", onMarkUnread),
            (CatWords.openInT3, "arrow.up.forward.app", onOpen),
        ]
        return all.compactMap { action in action.run.map { (action.name, action.symbol, $0) } }
    }

    override func hoverChanged() {
        if hovering { makeToolbar() }
        showToolbar()
        needsDisplay = true
    }

    override func focusChanged() {
        if isCurrent { makeToolbar() }
        showToolbar()
        needsDisplay = true
    }

    private func updatePersistentToolbar() {
        if keepsToolbarVisible { makeToolbar() }
        placeToolbar(width: bounds.width)
        showToolbar()
    }

    private func makeToolbar() {
        guard toolbar == nil else { return }
        let actions = toolbarActions
        guard !actions.isEmpty else { return }
        let toolbar = MessageToolbar(actions) { [weak self] in self?.pressMore() }
        toolbar.onFocus = { [weak self] in self?.showToolbar() }
        toolbar.button(CatWords.react)?.opensMenu = true
        addSubview(toolbar)
        self.toolbar = toolbar
        placeToolbar(width: bounds.width)
    }

    private func showToolbar() {
        guard let toolbar else { return }
        let focused = toolbar.hasFocus || (window?.firstResponder as? NSView)?.isDescendant(of: self) == true
        let active = hovering || showsRing || focused
        if focused, !toolbar.isShowing { toolbar.scrollToVisible(toolbar.bounds) }
        toolbar.time = time
        toolbar.timeAtEnd = keepsToolbarVisible
        toolbar.showsTime = active
        toolbar.isShowing = keepsToolbarVisible || active
    }

    private func pressMore() {
        guard let menu = actionsMenu(), let more = toolbar?.more else { return }
        let anchor = convert(more.bounds, from: more)
        menu.popUp(positioning: nil, at: NSPoint(x: anchor.minX, y: anchor.maxY), in: self)
    }

    func showReactions(from opener: NSView? = nil) {
        guard onReact != nil, message.reactions != nil else { return }
        let anchor = opener.map { convert($0.bounds, from: $0) } ?? NSRect(x: bubble.minX, y: bubble.maxY, width: 0, height: 0)
        reactionsMenu().popUp(positioning: nil, at: NSPoint(x: anchor.minX, y: anchor.maxY), in: self)
    }

    private func reactionsMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for reaction in Reaction.allCases {
            let item = NSMenuItem(title: reaction.emoji, action: #selector(picked(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = reaction.rawValue
            item.state = message.reactions?.contains(reaction) == true ? .on : .off
            menu.addItem(item)
        }
        return menu
    }

    @objc private func picked(_ item: NSMenuItem) {
        guard let reaction = (item.representedObject as? String).flatMap(Reaction.init(rawValue:)) else { return }
        onReact?(reaction)
    }

    private func placeCodeButtons() {
        guard let words else { return }
        let blocks = words.codeBlocks
        while codeButtons.count < blocks.count {
            let button = MessageToolbar.button("Copy", symbol: "doc.on.doc")
            addSubview(button)
            codeButtons.append(button)
        }
        for (index, button) in codeButtons.enumerated() {
            button.isHidden = index >= blocks.count
            guard index < blocks.count else { continue }
            let block = blocks[index]
            button.onPress = { [weak self, weak button] in
                self?.onCopy?(block.code)
                button.map(Self.showCopied)
            }
            button.frame.origin = NSPoint(
                x: wordsOrigin.x + block.frame.maxX - Opal.Space.small - button.frame.width,
                y: wordsOrigin.y + block.frame.minY + ((ChannelMarkdown.codeHeaderHeight - button.frame.height) / 2).rounded()
            )
        }
    }

    private func placeToolbar(width: CGFloat) {
        guard let toolbar, width > 0 else { return }
        let col = Self.column(in: width)
        toolbar.time = time
        toolbar.timeAtEnd = keepsToolbarVisible
        toolbar.fit(room: col.width)
        let x = look.isYou ? col.maxX - toolbar.frame.width : col.minX
        toolbar.frame.origin = NSPoint(x: x, y: toolbarTop)
    }

    override func fit(width: CGFloat) -> CGFloat {
        if let fitted, fitted.width == width, fitted.isExpanded == isExpanded, fitted.showsSpeaker == showsSpeaker, fitted.isFailureDismissed == isFailureDismissed {
            return fitted.height
        }
        let col = Self.column(in: width)
        var bottom = Self.pad
        if context != nil { bottom += Self.contextHeight + Self.gap }
        speakerTop = bottom
        if hasSpeakerHeader {
            speakerHeight = showsSpeaker ? max(Self.speakerCatSide, TypeRole.label.line) : TypeRole.label.line
            bottom += speakerHeight + (showsSpeaker ? Opal.Space.snug : Self.gap)
        } else {
            speakerHeight = 0
        }

        if look.isYou {
            layOutFiles(top: bottom, room: col.width, left: col.minX, right: col.maxX)
            if let lowest = fileFrames.map(\.maxY).max() {
                bottom = lowest + (words == nil ? 0 : Opal.Space.small)
            }
            if let words {
                let widest = max(floor(col.width * Self.widestYou), Self.minWidth)
                let room = max(widest - Self.insetX * 2, Self.minWidth)
                words.fit(width: room, maxLines: isExpanded ? nil : Self.clampedLines)
                let size = NSSize(width: words.width + Self.insetX * 2, height: words.height + Self.insetY * 2)
                bubble = NSRect(origin: NSPoint(x: col.maxX - size.width, y: bottom), size: size)
                wordsOrigin = NSPoint(x: bubble.minX + Self.insetX, y: bubble.minY + Self.insetY)
                words.place(at: wordsOrigin, in: self)
                bottom = bubble.maxY
            } else {
                bubble = NSRect(x: col.maxX, y: bottom, width: 0, height: 0)
                wordsOrigin = bubble.origin
            }
        } else {
            if let words {
                words.fit(width: col.width, maxLines: isExpanded ? nil : Self.clampedLines)
                bubble = NSRect(x: col.minX, y: bottom, width: words.width, height: words.height)
                wordsOrigin = bubble.origin
                words.place(at: wordsOrigin, in: self)
                bottom = bubble.maxY
            } else {
                bubble = NSRect(x: col.minX, y: bottom, width: 0, height: 0)
                wordsOrigin = bubble.origin
            }
            layOutFiles(top: bottom + (words == nil ? 0 : Opal.Space.small), room: col.width, left: col.minX, right: col.maxX)
            if let lowest = fileFrames.map(\.maxY).max() { bottom = lowest }
            layOutWorkspaceFiles(top: bottom + (words == nil && fileFrames.isEmpty ? 0 : Opal.Space.small), room: col.width, left: col.minX)
            if let lowest = fileCards.map(\.frame.maxY).max() { bottom = lowest }
        }

        var hadExtrasBelowBody = !fileCards.isEmpty
        if let failure, !isFailureDismissed {
            if onTryAgain != nil {
                let button = tryAgain ?? QuietButton("Try again", style: .outlined, size: .small) { [weak self] in self?.onTryAgain?() }
                if button.superview == nil { addSubview(button) }
                button.isHidden = false
                tryAgain = button
            } else {
                tryAgain?.isHidden = true
            }
            let dismiss = dismissFailure ?? {
                let button = QuietButton("Dismiss", style: .quiet, size: .iconSmall) { [weak self] in self?.onDismissFailure?() }
                button.symbol = "xmark"
                return button
            }()
            if dismiss.superview == nil { addSubview(dismiss) }
            dismiss.isHidden = false
            dismissFailure = dismiss
            let top = bottom + (words == nil && fileFrames.isEmpty && fileCards.isEmpty ? 0 : Opal.Space.small)
            let built = StoppedNoticeLayout.fit(
                block: failure,
                in: col,
                top: top,
                action: onTryAgain != nil ? tryAgain : nil,
                dismiss: dismiss
            )
            failureGeometry = built
            failure.place(at: built.textOrigin, in: self)
            if let actionFrame = built.actionFrame { tryAgain?.frame = actionFrame }
            dismiss.frame = built.dismissFrame
            bottom = built.card.maxY
            hadExtrasBelowBody = true
        } else {
            failure?.hide()
            failureGeometry = nil
            tryAgain?.isHidden = true
            dismissFailure?.isHidden = true
        }
        showMore?.isHidden = !isCut
        if isCut {
            let showMore = showMore ?? QuietButton("Show more", style: .text, size: .small) { [weak self] in self?.onShowMore?() }
            if showMore.superview == nil { addSubview(showMore) }
            self.showMore = showMore
            showMore.frame.origin = NSPoint(x: look.isYou ? col.maxX - showMore.frame.width + Opal.Space.small : col.minX - Opal.Space.small, y: bottom + Opal.Space.hair)
            bottom += showMore.frame.height + Opal.Space.hair
            hadExtrasBelowBody = true
        }
        let beforeReactions = bottom
        bottom = placeReactions(below: bottom, left: col.minX, right: col.maxX)
        if bottom > beforeReactions { hadExtrasBelowBody = true }
        if let replyBar, !replyBar.isEmpty {
            replyBarFrame = frame(of: replyBar, top: bottom + Opal.Space.tight, in: col)
            bottom = replyBarFrame.maxY
            hadExtrasBelowBody = true
        } else {
            replyBarFrame = .zero
        }

        let actionGap = (look.isYou || hadExtrasBelowBody) ? Self.gap : Self.replyToolbarGap
        toolbarTop = bottom + actionGap
        if keepsToolbarVisible { makeToolbar() }
        placeToolbar(width: width)
        showToolbar()
        placeCodeButtons()
        placeNotes(width: width)
        let height = toolbarTop + MessageToolbar.height + Self.pad
        fitted = (width, isExpanded, showsSpeaker, isFailureDismissed, height)
        return height
    }

    private func placeReactions(below top: CGFloat, left: CGFloat, right: CGFloat) -> CGFloat {
        let reactions = message.reactions ?? []
        guard !reactions.isEmpty else { return top }
        if reactionChips.isEmpty {
            reactionChips = reactions.map { reaction in
                let chip = QuietButton(reaction.emoji, style: .outlined, size: .tiny) { [weak self] in self?.onReact?(reaction) }
                chip.isRound = true
                chip.isArmed = onReact != nil
                chip.setFrameSize(NSSize(width: chip.frame.width, height: Self.chipHeight))
                addSubview(chip)
                return chip
            }
            if onReact != nil {
                let add = QuietButton(CatWords.react, style: .outlined, size: .iconTiny)
                add.symbol = "face.smiling"
                add.toolTip = CatWords.react
                add.isRound = true
                add.setFrameSize(NSSize(width: max(reactionChips[0].frame.width, Self.chipHeight), height: Self.chipHeight))
                add.onPress = { [weak self, weak add] in self?.showReactions(from: add) }
                addSubview(add)
                addReaction = add
            }
        }
        let chips = reactionChips + [addReaction].compactMap { $0 }
        let total = chips.reduce(0) { $0 + $1.frame.width } + Self.gap * CGFloat(max(chips.count - 1, 0))
        var x = look.isYou ? right - total : left
        for chip in chips {
            chip.frame.origin = NSPoint(x: x, y: top + Self.gap)
            x += chip.frame.width + Self.gap
        }
        return top + Self.gap + (chips.first?.frame.height ?? 0)
    }

    func flash() {
        isFound = true
        foundTimer?.invalidate()
        foundTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.isFound = false }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let col = Self.column(in: bounds.width)
        let ground: NSColor? = isFound ? MessagesInk.accent.withAlphaComponent(0.16) : isPressed ? MessagesInk.press : nil
        if let ground {
            ground.setFill()
            NSBezierPath(NSRect(x: col.minX - Opal.Space.small, y: Self.edge.height, width: col.width + Opal.Space.small * 2, height: max(bounds.height - Self.edge.height * 2, 0)), .control).fill()
        }
        if let context {
            TypeRole.caption.words(context, hovering && onPress != nil ? MessagesInk.text : MessagesInk.soft, align: look.isYou ? .right : .left, cut: .byTruncatingTail)
                .draw(in: NSRect(x: col.minX, y: Self.pad, width: col.width, height: Self.contextHeight))
        }
        if hasSpeakerHeader { drawSpeakerHeader(in: col) }
        if look.isYou, bubble.height > 0 { drawYourBubble() }
        if let failureGeometry { StoppedNoticeLayout.draw(failureGeometry) }
        for (index, frame) in fileFrames.enumerated() where webButtons[index] == nil && tileButtons[index] == nil {
            drawDocTile(message.files[index], in: frame)
        }
        if let replyBar, replyBarFrame.width > 0 {
            let place = replyBar.isGoing ? frame(of: replyBar, top: replyBarFrame.minY, in: col) : replyBarFrame
            replyBar.draw(in: place, on: self, hovering: hovering && onPress != nil, now: Date())
        }
        if showsRing {
            QuietFocus.ring(NSRect(x: col.minX - Opal.Space.small, y: Self.edge.height, width: col.width + Opal.Space.small * 2, height: max(bounds.height - Self.edge.height * 2, 0)), .control)
        }
    }

    private func drawYourBubble() {
        let context = NSGraphicsContext.current?.cgContext
        let isFaded = message.isStillGoing || message.isSending
        if isFaded {
            context?.saveGState()
            context?.setAlpha(Self.stillGoingAlpha)
            context?.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        fill.setFill()
        NSBezierPath(bubble, .card).fill()
        if isFaded {
            context?.endTransparencyLayer()
            context?.restoreGState()
        }
    }

    private func layOutFiles(top: CGFloat, room: CGFloat, left: CGFloat, right: CGFloat) {
        var lines: [[(index: Int, size: NSSize)]] = []
        var lineWidth: CGFloat = 0
        imageTiles = []
        for (index, file) in message.files.enumerated() {
            let size: NSSize
            if let picture = pictures[index], picture.size.width > 0, picture.size.height > 0 {
                let side = min(ImageTileButton.side, room)
                let tile = tileButtons[index] ?? ImageTileButton(picture: picture, name: file.name, isVideo: file.isVideo) { [weak self] in
                    self?.onInspectPicture?(picture, file.name)
                }
                if tile.superview == nil { addSubview(tile) }
                tileButtons[index] = tile
                imageTiles.append(tile)
                size = NSSize(width: side, height: side)
            } else if let link = file.source?.webAddress {
                let button = webButtons[index] ?? QuietButton(file.couldntShow ? "\(file.name) · \(CatWords.couldntShow)" : "🖼 \(CatWords.pictureFrom(link.host ?? ""))", size: .small) { [weak self] in
                    self?.onShowPicture?(link)
                }
                if button.superview == nil { addSubview(button) }
                webButtons[index] = button
                size = NSSize(width: min(button.frame.width, room), height: button.frame.height)
            } else {
                size = NSSize(width: min(Self.docTileWidth, room), height: Self.docTileHeight)
            }
            if lines.isEmpty || lineWidth + Self.fileGap + size.width > room {
                lines.append([])
                lineWidth = -Self.fileGap
            }
            lines[lines.count - 1].append((index, size))
            lineWidth += Self.fileGap + size.width
        }
        fileFrames = Array(repeating: .zero, count: message.files.count)
        var y = top
        for line in lines {
            let width = line.map(\.size.width).reduce(0, +) + Self.fileGap * CGFloat(line.count - 1)
            var x = look.isYou ? right - width : left
            for (index, size) in line {
                let frame = NSRect(x: x, y: y, width: size.width, height: size.height)
                fileFrames[index] = frame
                tileButtons[index]?.frame = frame
                webButtons[index]?.frame = frame
                x += size.width + Self.fileGap
            }
            y += (line.map(\.size.height).max() ?? 0) + Self.fileGap
        }
    }

    private func layOutWorkspaceFiles(top: CGFloat, room: CGFloat, left: CGFloat) {
        guard !workspaceFiles.isEmpty else { return }
        if fileCards.isEmpty {
            fileCards = workspaceFiles.map { file in
                let card = SentFileCardView(file: file) { [weak self] in self?.onOpenFile?(file) }
                addSubview(card)
                return card
            }
        }
        let cardWidth = min(SentFileCardView.maxWidth, room)
        var y = top
        for card in fileCards {
            let nextFrame = NSRect(x: left, y: y, width: cardWidth, height: SentFileCardView.height)
            if card.frame != nextFrame { card.frame = nextFrame }
            y += SentFileCardView.height + Self.fileGap
        }
    }

    private func drawDocTile(_ file: ChannelFile, in fileFrame: NSRect) {
        Opal.surface(fileFrame, .card, fill: MessagesInk.raised, edge: MessagesInk.line)
        let pad = Opal.Space.medium
        let glyph = NSRect(x: fileFrame.minX + pad, y: fileFrame.minY + pad, width: Opal.Space.row, height: Opal.Space.row)
        let symbol = file.source != nil && !file.isVideo && file.mimeType == nil
            ? "photo"
            : FilePresentation.symbol(for: file.name, mimeType: file.mimeType, isVideo: file.isVideo)
        Icon.strip.draw(symbol, MessagesInk.soft, in: glyph)
        let nameWidth = max(fileFrame.width - pad * 2, Opal.Space.large)
        let subtitle = FilePresentation.subtitle(for: file.name, byteCount: file.byteCount)
        let captionSpace = subtitle.isEmpty ? 0 : TypeRole.caption.line + Opal.Space.hair
        let label = TypeRole.name.words(file.name, MessagesInk.text, cut: .byTruncatingMiddle)
        let nameTop = fileFrame.maxY - pad - captionSpace - TypeRole.name.line * 2
        let nameRect = NSRect(x: fileFrame.minX + pad, y: nameTop, width: nameWidth, height: TypeRole.name.line * 2)
        label.draw(with: nameRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        if !subtitle.isEmpty {
            let detail = TypeRole.caption.words(subtitle, MessagesInk.soft, cut: .byTruncatingTail)
            let detailRect = NSRect(x: fileFrame.minX + pad, y: fileFrame.maxY - pad - TypeRole.caption.line, width: nameWidth, height: TypeRole.caption.line)
            detail.draw(in: detailRect)
        }
    }

    private func speakerHeader(in col: NSRect) -> (label: NSAttributedString, frame: NSRect) {
        let words = { (text: String, color: NSColor) in TypeRole.label.words(text, color, cut: .byTruncatingTail) }
        let label = NSMutableAttributedString()
        let left = showsSpeaker ? col.minX + Self.speakerCatSide + Opal.Space.small : col.minX
        let room = max(col.maxX - left, 0)
        if showsSpeaker {
            label.append(words(look.name, MessagesInk.soft))
        }
        if message.earlierNotes > 0 {
            if showsSpeaker { label.append(words("  ·  ", MessagesInk.soft)) }
            let notes = NSMutableAttributedString(attributedString: words(CatWords.earlierNotes(message.earlierNotes), onOpen == nil ? MessagesInk.soft : MessagesInk.link))
            notes.addAttribute(.earlierNotes, value: true, range: NSRange(location: 0, length: notes.length))
            label.append(notes)
        }
        let wide = min(ceil(label.size().width), room)
        let y = speakerTop + ((speakerHeight - TypeRole.label.line) / 2).rounded()
        return (label, NSRect(x: left, y: y, width: wide, height: TypeRole.label.line))
    }

    private func drawSpeakerHeader(in col: NSRect) {
        if showsSpeaker {
            let cat = NSRect(x: col.minX, y: speakerTop + ((speakerHeight - Self.speakerCatSide) / 2).rounded(), width: Self.speakerCatSide, height: Self.speakerCatSide)
            CatStamp.draw(CatPose(frame: .sit), jacket: look.jacket, in: cat, on: self)
        }
        let (label, frame) = speakerHeader(in: col)
        label.draw(in: frame)
    }

    private func placeNotes(width: CGFloat) {
        if hasNotesToolTip {
            removeAllToolTips()
            hasNotesToolTip = false
        }
        notesFrame = nil
        guard message.earlierNotes > 0, onOpen != nil, width > 0 else { return }
        let col = Self.column(in: width)
        let (label, frame) = speakerHeader(in: col)
        var found: NSRange?
        label.enumerateAttribute(.earlierNotes, in: NSRange(location: 0, length: label.length)) { value, range, _ in
            if value != nil { found = range }
        }
        guard let range = found else { return }
        let before = label.attributedSubstring(from: NSRange(location: 0, length: range.location)).size().width
        let notes = NSRect(x: frame.minX + before, y: frame.minY, width: label.attributedSubstring(from: range).size().width, height: frame.height)
        guard notes.maxX <= frame.maxX + Opal.line else { return }
        notesFrame = notes
        addToolTip(notes, owner: CatWords.seeEarlierNotes as NSString, userData: nil)
        hasNotesToolTip = true
        window?.invalidateCursorRects(for: self)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if let notesFrame { addCursorRect(notesFrame, cursor: .pointingHand) }
    }

    private var pressingNotes = false

    private func isOnNotes(_ event: NSEvent) -> Bool {
        notesFrame?.contains(convert(event.locationInWindow, from: nil)) == true
    }

    override func mouseDown(with event: NSEvent) {
        pressingNotes = isOnNotes(event)
        if !pressingNotes { super.mouseDown(with: event) }
    }

    override func mouseDragged(with event: NSEvent) {
        if !pressingNotes { super.mouseDragged(with: event) }
    }

    override func mouseUp(with event: NSEvent) {
        guard pressingNotes else { return super.mouseUp(with: event) }
        pressingNotes = false
        if isOnNotes(event) { onOpen?() }
    }
}

private extension NSAttributedString.Key {
    static let earlierNotes = NSAttributedString.Key("ShadesEarlierNotes")
}
