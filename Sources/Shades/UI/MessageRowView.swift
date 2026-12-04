import AppKit
import ShadesCore

final class MessageRowView: ChannelRowView {
    private static let clampedLines = 30
    private static let catSide: CGFloat = 32
    private static let pad: CGFloat = 5
    private static var headHeight: CGFloat { MessagesInk.meta + 7 }
    private static var contextHeight: CGFloat { MessagesInk.meta + 5 }
    private static let insetX: CGFloat = 12
    private static let insetY: CGFloat = 7
    private static let widest: CGFloat = 0.7
    static let stillGoingAlpha = 0.55
    private static let pictureSide: CGFloat = 180
    private static let tileSide: CGFloat = 110
    private static let fileHeight: CGFloat = 36
    private static let fileGap: CGFloat = 4
    private static let toolbarGap: CGFloat = 8
    private static let chipHeight: CGFloat = 22

    var onOpen: (() -> Void)?
    var onReply: (() -> Void)?
    var onCopy: ((String) -> Void)?
    var onShowMore: (() -> Void)?
    var onTryAgain: (() -> Void)?
    var onReact: ((Reaction) -> Void)?
    var onShowPicture: ((URL) -> Void)?
    var onPress: (() -> Void)?
    var onMarkUnread: (() -> Void)?
    var onMarkRead: (() -> Void)?
    var isExpanded = false
    var drawsQuickly = false {
        didSet { if drawsQuickly != oldValue { needsDisplay = true } }
    }
    var replyBar: ReplyBar? { didSet { fitted = nil } }
    var context: String? { didSet { fitted = nil } }
    private(set) var isFound = false { didSet { needsDisplay = true } }
    private var foundTimer: Timer?

    let message: ChannelMessage
    private let look: ChannelSpeakerLook
    private let words: ChannelTextBlock?
    private let failure: ChannelTextBlock?
    private var showMore: QuietButton?
    private var tryAgain: QuietButton?
    private(set) var toolbar: MessageToolbar?
    private var reactionChips: [QuietButton] = []
    private var addReaction: QuietButton?
    private(set) var codeButtons: [QuietButton] = []
    private(set) var bubble = NSRect.zero
    private var fileFrames: [NSRect] = []
    private lazy var pictures: [NSImage?] = message.files.map { $0.thumbnail.flatMap(NSImage.init(data:)) }
    private var webButtons: [Int: QuietButton] = [:]
    var webPictures: [URL] { message.files.compactMap { $0.thumbnail == nil ? $0.source?.webAddress : nil } }
    private var failureTop: CGFloat = 0
    private var replyBarFrame = NSRect.zero
    private var notesFrame: NSRect?
    private var headTop: CGFloat { context == nil ? Self.pad : Self.pad + Self.contextHeight }
    private var fitted: (width: CGFloat, isExpanded: Bool, height: CGFloat)?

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
        return ([context, look.name, notes, time, said] + message.files.map { CatWords.attached($0.name) } + [message.failure, reactions.flatMap { $0.isEmpty ? nil : $0 }, replyBar?.accessibilityWords(now: Date())]).compactMap { $0 }.joined(separator: ", ")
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

    override var textBlocks: [ChannelTextBlock] { [words, failure].compactMap { $0 } }
    var isCut: Bool { words?.isCut ?? false }
    var isYours: Bool { look.isYou }
    var fill: NSColor { look.bubbleFill }
    var light: Opal.Light? { look.light }

    func pressShowMore() { onShowMore?() }

    private var time: String { message.isSending ? CatWords.sending : message.at.formatted(date: .omitted, time: .shortened) }

    private func end(in width: CGFloat) -> CGFloat {
        width - (look.picture == nil ? Self.margin : Self.textLeft)
    }

    private func frame(of replyBar: ReplyBar, top: CGFloat, width: CGFloat) -> NSRect {
        let barWidth = min(replyBar.width(now: Date()), width - Self.textLeft - Self.margin)
        return NSRect(x: look.isYou ? end(in: width) - barWidth : Self.textLeft - 4, y: top, width: barWidth, height: ReplyBar.height)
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
            (CatWords.react, "face.smiling", onReact == nil ? nil : { [weak self] in self?.showReactions(from: self?.toolbar?.button(CatWords.react)) }),
            ("Reply", "text.bubble", onReply),
            ("Copy", "doc.on.doc", message.text == nil ? nil : { [weak self] in self?.copyPressed() }),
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

    private func makeToolbar() {
        guard toolbar == nil else { return }
        let actions = toolbarActions
        guard !actions.isEmpty else { return }
        let toolbar = MessageToolbar(actions) { [weak self] in self?.pressMore() }
        toolbar.onFocus = { [weak self] in self?.showToolbar() }
        addSubview(toolbar)
        self.toolbar = toolbar
        placeToolbar(width: bounds.width)
    }

    private func showToolbar() {
        guard let toolbar else { return }
        let focused = toolbar.hasFocus || (window?.firstResponder as? NSView)?.isDescendant(of: self) == true
        if focused, !toolbar.isShowing { toolbar.scrollToVisible(toolbar.bounds) }
        toolbar.isShowing = hovering || showsRing || focused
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
            button.frame.origin = NSPoint(x: bubble.minX + Self.insetX + block.frame.maxX - button.frame.width, y: bubble.minY + Self.insetY + block.frame.minY + (ChannelMarkdown.copyRoom - button.frame.height) / 2 + 1)
        }
    }

    private func placeToolbar(width: CGFloat) {
        guard let toolbar else { return }
        let head = head(width: width).frame
        let (left, right) = look.isYou ? (Self.textLeft, head.minX - Self.toolbarGap) : (head.maxX + Self.toolbarGap, width - Self.margin)
        toolbar.fit(room: right - left)
        toolbar.frame.origin = NSPoint(x: right - toolbar.frame.width, y: max(headTop + Self.headHeight + Self.insetY - MessageToolbar.height, 0))
    }

    override func fit(width: CGFloat) -> CGFloat {
        if let fitted, fitted.width == width, fitted.isExpanded == isExpanded { return fitted.height }
        let room = max(min(width * Self.widest, width - Self.textLeft - Self.margin) - Self.insetX * 2, 60)
        var bottom = headTop + Self.headHeight
        let right = end(in: width)
        if let words {
            words.fit(width: room, maxLines: isExpanded ? nil : Self.clampedLines)
            let size = NSSize(width: words.width + Self.insetX * 2, height: words.height + Self.insetY * 2)
            let left = look.isYou ? right - size.width : Self.textLeft
            bubble = NSRect(origin: NSPoint(x: left, y: bottom), size: size)
            words.place(at: NSPoint(x: bubble.minX + Self.insetX, y: bubble.minY + Self.insetY), in: self)
            bottom = bubble.maxY
        } else {
            bubble = NSRect(x: look.isYou ? right : Self.textLeft, y: bottom, width: 0, height: 0)
        }
        layOutFiles(top: bottom + (words == nil ? 0 : 4), room: room + Self.insetX * 2, right: right)
        if let lowest = fileFrames.map(\.maxY).max() { bottom = lowest }
        if let failure {
            failure.fit(width: room + Self.insetX * 2)
            failureTop = bottom + (words == nil ? 0 : 4)
            failure.place(at: NSPoint(x: look.isYou ? bubble.maxX - failure.width : bubble.minX, y: failureTop), in: self)
            bottom = failureTop + failure.height
        }
        if onTryAgain != nil {
            let tryAgain = tryAgain ?? QuietButton("Try again", style: .text) { [weak self] in self?.onTryAgain?() }
            if tryAgain.superview == nil { addSubview(tryAgain) }
            self.tryAgain = tryAgain
            tryAgain.frame.origin = NSPoint(x: look.isYou ? bubble.maxX - tryAgain.frame.width + 6 : bubble.minX - 6, y: bottom + 1)
            bottom += tryAgain.frame.height + 2
        }
        showMore?.isHidden = !isCut
        if isCut {
            let showMore = showMore ?? QuietButton("Show more", style: .text) { [weak self] in self?.onShowMore?() }
            if showMore.superview == nil { addSubview(showMore) }
            self.showMore = showMore
            showMore.frame.origin = NSPoint(x: look.isYou ? bubble.maxX - showMore.frame.width + 6 : bubble.minX - 6, y: bottom + 1)
            bottom += showMore.frame.height + 2
        }
        bottom = placeReactions(below: bottom, right: right)
        if let replyBar, !replyBar.isEmpty {
            replyBarFrame = frame(of: replyBar, top: bottom + 3, width: width)
            bottom = replyBarFrame.maxY
        } else {
            replyBarFrame = .zero
        }
        placeToolbar(width: width)
        placeCodeButtons()
        placeNotes(width: width)
        let height = max(bottom + Self.pad, look.hasCat || look.picture != nil ? headTop + Self.pad + Self.headHeight + Self.catSide : 0)
        fitted = (width, isExpanded, height)
        return height
    }

    private func placeReactions(below top: CGFloat, right: CGFloat) -> CGFloat {
        let reactions = message.reactions ?? []
        guard !reactions.isEmpty else { return top }
        if reactionChips.isEmpty {
            reactionChips = reactions.map { reaction in
                let chip = QuietButton(reaction.emoji, style: .plain) { [weak self] in self?.onReact?(reaction) }
                chip.isArmed = onReact != nil
                chip.setFrameSize(NSSize(width: chip.frame.width - 4, height: Self.chipHeight))
                addSubview(chip)
                return chip
            }
            if onReact != nil {
                let add = MessageToolbar.button(CatWords.react, symbol: "face.smiling", style: .plain)
                add.setFrameSize(NSSize(width: reactionChips[0].frame.width, height: Self.chipHeight))
                add.onPress = { [weak self, weak add] in self?.showReactions(from: add) }
                addSubview(add)
                addReaction = add
            }
        }
        let chips = reactionChips + [addReaction].compactMap { $0 }
        var x = look.isYou ? right - chips.reduce(0) { $0 + $1.frame.width + 4 } + 4 : bubble.minX
        for chip in chips {
            chip.frame.origin = NSPoint(x: x, y: top + 4)
            x += chip.frame.width + 4
        }
        return top + 4 + (chips.first?.frame.height ?? 0)
    }

    func flash() {
        isFound = true
        foundTimer?.invalidate()
        foundTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.isFound = false }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let ground = isFound ? MessagesInk.accent.withAlphaComponent(0.16) : highlight
        if let ground {
            ground.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 8, dy: 1), xRadius: Opal.Corner.control, yRadius: Opal.Corner.control).fill()
        }
        if let context {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail
            paragraph.alignment = look.isYou ? .right : .left
            NSAttributedString(string: context, attributes: [
                .font: MessagesInk.font(ofSize: MessagesInk.meta),
                .foregroundColor: hovering && onPress != nil ? MessagesInk.text : MessagesInk.soft,
                .paragraphStyle: paragraph,
            ]).draw(in: NSRect(x: Self.textLeft + 2, y: Self.pad, width: max((look.isYou ? end(in: bounds.width) : bounds.width - Self.margin) - Self.textLeft - 2, 60), height: MessagesInk.meta + 4))
        }
        if let replyBar, replyBarFrame.width > 0 {
            let place = replyBar.isGoing ? frame(of: replyBar, top: replyBarFrame.minY, width: bounds.width) : replyBarFrame
            replyBar.draw(in: place, on: self, hovering: hovering && onPress != nil, now: Date())
        }
        let top = max(headTop + Self.headHeight, bubble.maxY - Self.catSide)
        if look.hasCat {
            let cat = NSRect(x: Self.catLeft, y: top, width: Self.catSide, height: Self.catSide)
            if let light = look.light {
                Opal.tile(in: cat, light: light)
                CatStamp.draw(CatPose(frame: .sit), jacket: look.jacket, in: cat.insetBy(dx: 4, dy: 4), on: self)
            } else {
                CatStamp.draw(CatPose(frame: .sit), jacket: look.jacket, in: cat, on: self)
            }
        } else if let picture = look.picture {
            PictureStamp.draw(picture, in: NSRect(x: bounds.width - Self.catLeft - Self.catSide, y: top, width: Self.catSide, height: Self.catSide))
        }
        drawHead()
        if bubble.height > 0 { drawBubble() }
        for (index, frame) in fileFrames.enumerated() where webButtons[index] == nil { drawFile(message.files[index], picture: pictures[index], in: frame) }
        drawFocus()
    }

    private func drawBubble() {
        let radius = min(16, bubble.height / 2)
        let context = NSGraphicsContext.current?.cgContext
        let isFaded = message.isStillGoing || message.isSending
        if isFaded {
            context?.saveGState()
            context?.setAlpha(Self.stillGoingAlpha)
            context?.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        if drawsQuickly, look.light != nil {
            Opal.quickCard(in: bubble, radius: radius)
        } else if let light = look.light {
            Opal.card(in: bubble, radius: radius, light: light)
        } else {
            fill.setFill()
            NSBezierPath(roundedRect: bubble, xRadius: radius, yRadius: radius).fill()
        }
        if isFaded {
            context?.endTransparencyLayer()
            context?.restoreGState()
        }
    }

    private static var fileFont: NSFont { MessagesInk.font(ofSize: MessagesInk.body) }

    private static func fileWidth(_ name: String) -> CGFloat {
        ceil(NSAttributedString(string: name, attributes: [.font: fileFont]).size().width) + 46
    }

    private func layOutFiles(top: CGFloat, room: CGFloat, right: CGFloat) {
        let several = pictures.compactMap { $0 }.count > 1
        var lines: [[(index: Int, size: NSSize)]] = []
        var lineWidth: CGFloat = 0
        for (index, file) in message.files.enumerated() {
            var size = NSSize(width: min(Self.fileWidth(file.name), room), height: Self.fileHeight)
            if let picture = pictures[index], picture.size.width > 0, picture.size.height > 0 {
                let scale = min(Self.pictureSide / picture.size.width, Self.pictureSide / picture.size.height)
                size = several ? NSSize(width: Self.tileSide, height: Self.tileSide) : NSSize(width: floor(picture.size.width * scale), height: floor(picture.size.height * scale))
            } else if let link = file.source?.webAddress {
                let button = webButtons[index] ?? QuietButton(file.couldntShow ? "\(file.name) · \(CatWords.couldntShow)" : "🖼 \(CatWords.pictureFrom(link.host ?? ""))") { [weak self] in
                    self?.onShowPicture?(link)
                }
                if button.superview == nil { addSubview(button) }
                webButtons[index] = button
                size = NSSize(width: min(button.frame.width, room), height: button.frame.height)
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
            var x = look.isYou ? right - width : Self.textLeft
            for (index, size) in line {
                fileFrames[index] = NSRect(x: x, y: y, width: size.width, height: size.height)
                webButtons[index]?.frame = fileFrames[index]
                x += size.width + Self.fileGap
            }
            y += (line.map(\.size.height).max() ?? 0) + Self.fileGap
        }
    }

    private func drawFile(_ file: ChannelFile, picture: NSImage?, in fileFrame: NSRect) {
        let shape = NSBezierPath(roundedRect: fileFrame, xRadius: 10, yRadius: 10)
        if let picture {
            NSGraphicsContext.saveGraphicsState()
            shape.addClip()
            let size = picture.size
            let fill = max(fileFrame.width / max(size.width, 1), fileFrame.height / max(size.height, 1))
            let cut = NSSize(width: fileFrame.width / fill, height: fileFrame.height / fill)
            let from = NSRect(x: (size.width - cut.width) / 2, y: (size.height - cut.height) / 2, width: cut.width, height: cut.height)
            picture.draw(in: fileFrame, from: from, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
            return
        }
        MessagesInk.hover.setFill()
        shape.fill()
        MessagesInk.line.setStroke()
        shape.stroke()
        let mark = NSImage(systemSymbolName: file.source == nil ? "doc.fill" : "photo", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 15, weight: .regular))
        mark?.isTemplate = true
        if let mark {
            let tinted = NSImage(size: mark.size, flipped: false) { rect in
                mark.draw(in: rect)
                MessagesInk.soft.set()
                rect.fill(using: .sourceAtop)
                return true
            }
            tinted.draw(in: NSRect(x: fileFrame.minX + 11, y: fileFrame.midY - mark.size.height / 2, width: mark.size.width, height: mark.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        let truncating = NSMutableParagraphStyle()
        truncating.lineBreakMode = .byTruncatingMiddle
        NSAttributedString(string: file.name, attributes: [.font: Self.fileFont, .foregroundColor: MessagesInk.text, .paragraphStyle: truncating])
            .draw(in: NSRect(x: fileFrame.minX + 34, y: fileFrame.midY - 9, width: fileFrame.width - 42, height: 18))
    }

    private func head(width: CGFloat) -> (label: NSAttributedString, frame: NSRect) {
        let top = headTop + 1
        let height = MessagesInk.meta + 4
        guard !look.isYou else {
            let label = NSAttributedString(string: time, attributes: [.font: MessagesInk.font(ofSize: MessagesInk.meta), .foregroundColor: MessagesInk.soft])
            let wide = ceil(label.size().width)
            return (label, NSRect(x: end(in: width) - wide, y: top, width: wide, height: height))
        }
        let truncating = NSMutableParagraphStyle()
        truncating.lineBreakMode = .byTruncatingTail
        let font = MessagesInk.font(ofSize: MessagesInk.meta, weight: .medium)
        let after = NSMutableAttributedString()
        if message.earlierNotes > 0 {
            after.append(NSAttributedString(string: "  ·  ", attributes: [.font: font, .foregroundColor: MessagesInk.soft]))
            after.append(NSAttributedString(string: CatWords.earlierNotes(message.earlierNotes), attributes: [.font: font, .foregroundColor: onOpen == nil ? MessagesInk.soft : MessagesInk.link, .earlierNotes: true]))
        }
        after.append(NSAttributedString(string: "  ·  \(time)", attributes: [.font: font, .foregroundColor: MessagesInk.soft]))
        let room = width - Self.margin - MessageToolbar.width(of: 1) - Self.toolbarGap - Self.textLeft - 2
        let label = NSMutableAttributedString(string: look.name, attributes: [.font: font, .foregroundColor: MessagesInk.soft])
        label.append(after)
        var wide = ceil(label.size().width)
        if wide > room {
            let name = Self.shortened(look.name, to: room - ceil(after.size().width), font: font)
            label.replaceCharacters(in: NSRange(location: 0, length: (look.name as NSString).length), with: name)
            wide = ceil(label.size().width)
        }
        label.addAttribute(.paragraphStyle, value: truncating, range: NSRange(location: 0, length: label.length))
        return (label, NSRect(x: Self.textLeft + 2, y: top, width: max(min(wide, room), 0), height: height))
    }

    private static func shortened(_ name: String, to width: CGFloat, font: NSFont) -> String {
        let fits = { (words: String) in ceil(NSAttributedString(string: words, attributes: [.font: font]).size().width) <= width }
        var kept = name
        while kept.count > 1, !fits(kept + "…") { kept.removeLast() }
        return kept.trimmingCharacters(in: .whitespaces) + "…"
    }

    private func drawHead() {
        let (label, frame) = head(width: bounds.width)
        label.draw(in: frame)
    }

    private func placeNotes(width: CGFloat) {
        removeAllToolTips()
        notesFrame = nil
        guard message.earlierNotes > 0, onOpen != nil else { return }
        let (label, frame) = head(width: width)
        var found: NSRange?
        label.enumerateAttribute(.earlierNotes, in: NSRange(location: 0, length: label.length)) { value, range, _ in
            if value != nil { found = range }
        }
        guard let range = found else { return }
        let before = label.attributedSubstring(from: NSRange(location: 0, length: range.location)).size().width
        let notes = NSRect(x: frame.minX + before, y: frame.minY, width: label.attributedSubstring(from: range).size().width, height: frame.height)
        guard notes.maxX <= frame.maxX else { return }
        notesFrame = notes
        addToolTip(notes, owner: CatWords.seeEarlierNotes as NSString, userData: nil)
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
