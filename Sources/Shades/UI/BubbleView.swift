import AppKit
import ShadesContext
import ShadesCore

final class BubbleView: BalloonView {
    private static let inset = NSEdgeInsets(top: Opal.Space.medium, left: Opal.Space.large, bottom: Opal.Space.medium, right: Opal.Space.large)
    private static let maxWidth: CGFloat = 340
    private static let minWidth: CGFloat = 96
    private static let maxTextHeight: CGFloat = 280
    private static let maxCodeHeight: CGFloat = 120
    private static let rowGap = Opal.Space.medium
    private static let dividerGap = Opal.Space.small
    private static let buttonGap = Opal.Space.snug
    private static let codePadding = Opal.Space.small
    private static let lineGap = Opal.Space.snug

    var onAction: ((BubbleAction) -> Void)?
    var opensInMessages: (String) -> Bool = { _ in false }
    var kittenColor: (String) -> UInt32? = { _ in nil }

    private let scroll = OverlayScrollView()
    let textView = BubbleTextView()
    private let scroller = BubbleScroller()
    private let caption = NSTextField(labelWithString: "")
    private let counter = NSTextField(labelWithString: "")
    private let heading = NSTextField(wrappingLabelWithString: "")
    private let waitingBadge = OpalBadge(CatWords.needsYouLabel, style: .warning)
    private let errorDot = OpalDot(.needsYou)
    private var buttons: [QuietButton] = []
    private var leadingButtons = 0
    private var opensHere: Bool?
    private var codeBlock: NSRect?
    private var dividerY: CGFloat?

    private var content: BubbleContent?
    private var grownWidth: CGFloat = 0
    private var followEnd = false
    private var renderedText = ""
    private var renderedRole: TypeRole?
    private var renderedSoft = false
    private var renderedCaption: String?
    private var renderedCounter: String?
    private var renderedHeading: String?
    private lazy var shimmer = Shimmer(on: scroll)

    override init(frame: NSRect) {
        super.init(frame: frame)
        look = .card(.shades)
        scroll.verticalScroller = scroller
        scroller.controlSize = .small
        scroller.onScrollByUser = { [weak self] in self?.followEnd = false }
        scroll.documentView = textView
        scroll.contentView.postsBoundsChangedNotifications = true
        addSubview(scroll)
        NotificationCenter.default.addObserver(self, selector: #selector(textScrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)

        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.drawsBackground = false
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.usesFontPanel = false
        textView.linkTextAttributes = [:]
        textView.onScrollByUser = { [weak self] in self?.followEnd = false }
        textView.layoutManager?.delegate = self

        for label in [caption, counter] {
            label.isHidden = true
            addSubview(label)
        }
        heading.isHidden = true
        addSubview(heading)

        waitingBadge.setAccessibilityElement(false)
        waitingBadge.isHidden = true
        addSubview(waitingBadge)

        errorDot.isHidden = true
        addSubview(errorDot)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if let codeBlock {
            Opal.surface(codeBlock, .control, fill: Ink.hex(Opal.control), edge: MessagesInk.line)
        }
        if let dividerY {
            MessagesInk.line.setFill()
            NSRect(x: Self.inset.left, y: dividerY, width: bounds.width - Self.inset.left - Self.inset.right, height: Opal.line).fill()
        }
    }

    func update(_ content: BubbleContent, keepingWidth: Bool, limitHeight: CGFloat) -> NSSize {
        let sameKind = keepingWidth && self.content?.kind == content.kind
        if !sameKind {
            grownWidth = 0
            followEnd = content.followsEnd
        }
        let rebuild = !sameKind || self.content?.buttonKey != content.buttonKey || opensHere != content.threadID.map(opensInMessages)
        self.content = content
        cachesCard = !content.isStreaming

        let words = content.words
        let body = words.body
        let code = words.isCode

        if renderedCaption != words.caption {
            renderedCaption = words.caption
            setLabel(caption, words.caption.map { TypeRole.time.words($0, MessagesInk.soft, cut: .byTruncatingTail) })
        }
        if renderedCounter != words.counter {
            renderedCounter = words.counter
            setLabel(counter, words.counter.map { TypeRole.time.words($0, MessagesInk.soft, cut: .byTruncatingTail) })
        }
        if renderedHeading != words.heading {
            renderedHeading = words.heading
            setLabel(heading, words.heading.map { TypeRole.name.words($0, MessagesInk.strong) })
        }
        waitingBadge.isHidden = !content.isUrgent
        errorDot.isHidden = !content.isError
        if rebuild {
            look = .card(content.speaker.flatMap(kittenColor).map(Opal.Light.of) ?? .shades)
            buildButtons(for: content)
        }

        let role = content.bodyRole
        if renderedText != body || renderedRole != role || renderedSoft != words.isSoft {
            let color = words.isSoft ? MessagesInk.soft : MessagesInk.text
            if renderedRole == role, renderedSoft == words.isSoft, !renderedText.isEmpty, body.hasPrefix(renderedText) {
                let delta = String(body.dropFirst(renderedText.count))
                textView.textStorage?.append(role.words(delta, color))
            } else {
                textView.textStorage?.setAttributedString(role.words(body, color))
            }
            renderedText = body
            renderedRole = role
            renderedSoft = words.isSoft
        }
        textView.isSelectable = content.hasSelectableText
        let size = layout(limitHeight: limitHeight, code: code, role: role)
        if case .thinking = content {
            shimmer.isOn = true
        } else {
            shimmer.isOn = false
        }
        return size
    }

    func checkMotion() {
        shimmer.fit()
    }

    func stopMotion() {
        shimmer.isOn = false
    }

    func setButtonsArmed(_ armed: Bool, where match: (QuietButton) -> Bool = { _ in true }) {
        buttons.filter(match).forEach { $0.isArmed = armed }
    }

    private func setLabel(_ label: NSTextField, _ words: NSAttributedString?) {
        label.attributedStringValue = words ?? NSAttributedString()
        label.isHidden = words == nil
    }

    private func layout(limitHeight: CGFloat, code: Bool, role: TypeRole) -> NSSize {
        let inset = Self.inset
        let content = self.content!
        let codeRoom = code ? Self.codePadding * 2 : 0
        let dotRoom = errorDot.isHidden ? 0 : OpalDot.side + Opal.Space.small
        let groupGap = leadingButtons > 0 && leadingButtons < buttons.count ? Self.rowGap : 0
        let buttonsWidth = buttons.reduce(0) { $0 + $1.frame.width } + CGFloat(max(0, buttons.count - 1)) * Self.buttonGap + groupGap
        let inner = Self.maxWidth - inset.left - inset.right

        let container = textView.textContainer!
        let manager = textView.layoutManager!
        let maxTextWidth = inner - codeRoom - dotRoom

        let innerWidth: CGFloat
        let textHeight: CGFloat
        if content.fixedWidth || grownWidth >= inner {
            innerWidth = inner
            let targetSize = NSSize(width: maxTextWidth, height: .greatestFiniteMagnitude)
            if container.size != targetSize { container.size = targetSize }
            manager.ensureLayout(for: container)
            textHeight = ceil(manager.usedRect(for: container).height)
        } else {
            let targetSize = NSSize(width: maxTextWidth, height: .greatestFiniteMagnitude)
            if container.size != targetSize { container.size = targetSize }
            manager.ensureLayout(for: container)
            let range = manager.glyphRange(for: container)
            var widestLine: CGFloat = 0
            if range.length > 0 {
                manager.enumerateLineFragments(forGlyphRange: range) { _, usedRect, _, _, _ in
                    if usedRect.width > widestLine { widestLine = usedRect.width }
                }
            }
            let natural = ceil(widestLine) + codeRoom + dotRoom
            var extras: CGFloat = 0
            if !caption.isHidden || !waitingBadge.isHidden || !counter.isHidden {
                var headerWidth: CGFloat = 0
                if !caption.isHidden { headerWidth += ceil(caption.intrinsicContentSize.width) }
                if !waitingBadge.isHidden { headerWidth += (headerWidth > 0 ? Opal.Space.small : 0) + waitingBadge.frame.width }
                if !counter.isHidden { headerWidth += (headerWidth > 0 ? Opal.Space.snug : 0) + ceil(counter.intrinsicContentSize.width) }
                extras = max(extras, headerWidth)
            }
            if !heading.isHidden { extras = max(extras, ceil(heading.attributedStringValue.size().width)) }
            innerWidth = max(min(inner, max(natural + 1, buttonsWidth, extras, Self.minWidth - inset.left - inset.right)), grownWidth)
            let finalTextWidth = innerWidth - codeRoom - dotRoom
            if finalTextWidth < widestLine {
                let shrunkSize = NSSize(width: finalTextWidth, height: .greatestFiniteMagnitude)
                if container.size != shrunkSize { container.size = shrunkSize }
                manager.ensureLayout(for: container)
            }
            textHeight = ceil(manager.usedRect(for: container).height)
        }
        grownWidth = innerWidth
        let width = innerWidth + inset.left + inset.right
        let textWidth = innerWidth - codeRoom - dotRoom

        var chrome = inset.top + inset.bottom + codeRoom
        let hasHeader = !caption.isHidden || !counter.isHidden || !waitingBadge.isHidden
        var headerHeight: CGFloat = 0
        if hasHeader {
            let labelHeight = max(
                caption.isHidden ? 0 : ceil(caption.intrinsicContentSize.height),
                counter.isHidden ? 0 : ceil(counter.intrinsicContentSize.height)
            )
            headerHeight = max(labelHeight, waitingBadge.isHidden ? 0 : waitingBadge.frame.height)
            chrome += headerHeight + Self.lineGap
        }
        var headingHeight: CGFloat = 0
        if !heading.isHidden {
            headingHeight = ceil(heading.attributedStringValue.boundingRect(
                with: NSSize(width: innerWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading]
            ).height)
            chrome += headingHeight + Self.lineGap
        }
        let hasButtonRow = !buttons.isEmpty || content.isStreaming
        let showsDivider = content.isUrgent && !buttons.isEmpty
        let buttonsHeight: CGFloat = hasButtonRow ? QuietButton.Size.small.height : 0
        let buttonsGap: CGFloat = showsDivider ? Self.dividerGap * 2 + Opal.line : Self.rowGap
        if hasButtonRow { chrome += buttonsHeight + buttonsGap }

        let room = limitHeight - chrome - BubbleLayout.tailHeight
        let cap = min(room, code ? Self.maxCodeHeight : Self.maxTextHeight)
        let visibleText = max(role.line, min(textHeight, cap))

        let height = chrome + visibleText + BubbleLayout.tailHeight
        let size = NSSize(width: width, height: height)
        let sizeChanged = frame.size != size
        if sizeChanged { setFrameSize(size) }

        var y = body.maxY - inset.top
        if hasHeader {
            y -= headerHeight
            var right = inset.left + innerWidth
            if !counter.isHidden {
                let counterWidth = ceil(counter.intrinsicContentSize.width) + NSTextField.sidePad * 2
                let counterHeight = ceil(counter.intrinsicContentSize.height)
                right -= counterWidth - NSTextField.sidePad
                counter.frame = NSRect(x: right, y: y + ((headerHeight - counterHeight) / 2).rounded(), width: counterWidth, height: counterHeight)
                right -= Opal.Space.snug
            }
            if !waitingBadge.isHidden {
                right -= waitingBadge.frame.width
                waitingBadge.setFrameOrigin(NSPoint(x: right, y: y + ((headerHeight - waitingBadge.frame.height) / 2).rounded()))
                right -= Opal.Space.small
            }
            if !caption.isHidden {
                let captionHeight = ceil(caption.intrinsicContentSize.height)
                let captionWidth = (counter.isHidden && waitingBadge.isHidden)
                    ? innerWidth + NSTextField.sidePad * 2
                    : max(0, right - inset.left + NSTextField.sidePad * 2)
                caption.frame = NSRect(x: inset.left - NSTextField.sidePad, y: y + ((headerHeight - captionHeight) / 2).rounded(), width: captionWidth, height: captionHeight)
            }
            y -= Self.lineGap
        }
        if !heading.isHidden {
            y -= headingHeight
            heading.frame = NSRect(x: inset.left - NSTextField.sidePad, y: y, width: innerWidth + NSTextField.sidePad * 2, height: headingHeight)
            y -= Self.lineGap
        }
        y -= visibleText + codeRoom
        let nextCodeBlock = code ? NSRect(x: inset.left, y: y, width: innerWidth, height: visibleText + codeRoom) : nil
        let codeBlockChanged = codeBlock != nextCodeBlock
        codeBlock = nextCodeBlock
        let textX = inset.left + dotRoom + codeRoom / 2
        let nextScrollFrame = NSRect(x: textX, y: y + codeRoom / 2, width: width - Opal.Space.hair - textX, height: visibleText)
        if scroll.frame != nextScrollFrame { scroll.frame = nextScrollFrame }
        if !errorDot.isHidden {
            errorDot.setFrameOrigin(NSPoint(x: inset.left, y: (scroll.frame.maxY - (role.line + OpalDot.side) / 2).rounded()))
        }
        let scrolls = !content.isStreaming && textHeight > visibleText
        if scrolls && !scroll.hasVerticalScroller {
            scroll.hasVerticalScroller = true
            scroll.flashScrollers()
        }
        scroll.hasVerticalScroller = scrolls
        textView.minSize = NSSize(width: textWidth, height: 0)
        textView.maxSize = NSSize(width: max(textWidth, scroll.contentSize.width), height: .greatestFiniteMagnitude)
        textView.frame = NSRect(x: 0, y: 0, width: max(textWidth, scroll.contentSize.width), height: max(textHeight, visibleText))
        if followEnd { textView.scrollToEndOfDocument(nil) }
        textScrolled()

        let nextDividerY = showsDivider ? body.minY + inset.bottom + buttonsHeight + Self.dividerGap : nil
        let dividerChanged = dividerY != nextDividerY
        dividerY = nextDividerY

        var x = inset.left - (buttons.first?.style == .text ? Opal.Space.small : 0)
        for button in buttons.prefix(leadingButtons) {
            button.setFrameOrigin(NSPoint(x: x, y: body.minY + inset.bottom))
            x += button.frame.width + Self.buttonGap
        }
        x = width - inset.right + (buttons.last?.style == .text ? Opal.Space.small : 0)
        for button in buttons.dropFirst(leadingButtons).reversed() {
            x -= button.frame.width
            button.setFrameOrigin(NSPoint(x: x, y: body.minY + inset.bottom))
            x -= Self.buttonGap
        }
        if sizeChanged || codeBlockChanged || dividerChanged { needsDisplay = true }
        return size
    }

    @objc private func textScrolled() {
        let shown = scroll.contentView.bounds
        textView.fades = (top: shown.minY >= 1, bottom: shown.maxY < textView.frame.height - 1)
    }

    private func buildButtons(for content: BubbleContent) {
        buttons.forEach { $0.removeFromSuperview() }
        buttons = []
        leadingButtons = 0

        @discardableResult
        func add(_ title: String, _ style: QuietButton.Style, _ action: BubbleAction) -> QuietButton {
            let button = QuietButton(title, style: style, size: .small) { [weak self] in self?.onAction?(action) }
            buttons.append(button)
            addSubview(button)
            return button
        }
        opensHere = content.threadID.map(opensInMessages)
        func open(_ threadID: String) {
            if opensInMessages(threadID) {
                add("Open", .plain, .show(threadID: threadID))
            } else {
                add(CatWords.openInT3, .plain, .open(threadID: threadID))
            }
        }

        switch content {
        case .thinking, .listening:
            break
        case .reply(let text, let done, let threadID, _, let canReplace):
            guard done else { break }
            let copy = add("Copy", .text, .copy(text))
            let copied = copy.onPress
            copy.onPress = { [weak copy] in
                copied?()
                copy?.flash("Copied")
                BubbleController.announce("Copied")
            }
            if let threadID { open(threadID) }
            if canReplace { add("Replace", .filled, .replace(text)) }
        case .line(_, let threadID), .notice(_, _, let threadID, _):
            if let threadID { open(threadID) }
            if let pane = content.settingsPane { add(CatWords.openSystemSettings, .plain, .settings(pane)) }
        case .approval(let request, _, _):
            if ApprovalPolicy.offersSessionAllow(request.kind) {
                add("Allow for this session", .text, .approval(request, .acceptForSession))
                leadingButtons = 1
            }
            add("Deny", .outlined, .approval(request, .decline))
            add("Allow", .filled, .approval(request, .accept))
        case .inbox:
            add("Open", .plain, .openMessages)
        }
    }
}

extension BubbleView: NSLayoutManagerDelegate {
    func layoutManager(_ layoutManager: NSLayoutManager, shouldBreakLineByWordBeforeCharacterAt charIndex: Int) -> Bool {
        guard case .approval(let request, _, _)? = content, request.kind == .command, charIndex > 0,
              let text = layoutManager.textStorage?.string as NSString?
        else { return true }
        return (CharacterSet.whitespaces as NSCharacterSet).characterIsMember(text.character(at: charIndex - 1))
    }
}

final class BubbleScroller: OverlayScroller {
    var onScrollByUser: (() -> Void)?

    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        onScrollByUser?()
        super.mouseDown(with: event)
    }
}

final class BubbleTextView: NSTextView {
    private static let fadeHeight = Opal.Space.block
    private static let topFadeGradient = NSGradient(starting: Ink.hex(Opal.black), ending: Ink.hex(Opal.black).withAlphaComponent(0))
    private static let bottomFadeGradient = NSGradient(starting: Ink.hex(Opal.black).withAlphaComponent(0), ending: Ink.hex(Opal.black))

    var onScrollByUser: (() -> Void)?
    var fades = (top: false, bottom: false) {
        didSet { if fades != oldValue { needsDisplay = true } }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var needsPanelToBecomeKey: Bool { isSelectable }
    override func cancelOperation(_ sender: Any?) { window?.cancelOperation(sender) }

    override func draw(_ dirtyRect: NSRect) {
        guard fades.top || fades.bottom, let context = NSGraphicsContext.current?.cgContext else { return super.draw(dirtyRect) }
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        super.draw(dirtyRect)
        context.setBlendMode(.destinationOut)
        let shown = visibleRect
        if fades.top {
            Self.topFadeGradient?.draw(in: NSRect(x: shown.minX, y: shown.minY, width: shown.width, height: Self.fadeHeight), angle: 90)
        }
        if fades.bottom {
            Self.bottomFadeGradient?.draw(in: NSRect(x: shown.minX, y: shown.maxY - Self.fadeHeight, width: shown.width, height: Self.fadeHeight), angle: 90)
        }
        context.endTransparencyLayer()
    }

    override func scrollWheel(with event: NSEvent) {
        onScrollByUser?()
        super.scrollWheel(with: event)
    }
}

struct BubbleWords: Equatable {
    var caption: String?
    var counter: String?
    var heading: String?
    var body: String
    var isSoft = false
    var isCode = false
}

extension BubbleContent {
    var words: BubbleWords {
        switch self {
        case .thinking(let note):
            return BubbleWords(caption: note, body: "Thinking")
        case .listening(let text):
            return BubbleWords(body: text.isEmpty ? "Listening…" : text, isSoft: text.isEmpty)
        case .reply(let text, _, _, let note, _):
            return BubbleWords(caption: note, body: text)
        case .line(let text, _):
            return BubbleWords(body: text)
        case .notice(let caption, let text, _, _):
            return BubbleWords(caption: caption, body: text)
        case .approval(let request, let position, let total):
            return BubbleWords(
                caption: request.threadTitle,
                counter: total > 1 ? "\(position) of \(total)" : nil,
                heading: CatWords.asks(request.kind),
                body: request.summary,
                isCode: request.kind == .command
            )
        case .inbox(let headline):
            return BubbleWords(caption: CatWords.inboxCaption, body: headline)
        }
    }

    var spoken: String? {
        switch self {
        case .listening, .reply(_, false, _, _, _): return nil
        default:
            let words = words
            return [words.caption, words.counter, words.heading, words.body].compactMap { $0 }.joined(separator: "\n")
        }
    }

    var isUrgent: Bool {
        switch self {
        case .approval: return true
        case .notice(_, _, _, let asks): return asks
        default: return false
        }
    }

    var isError: Bool {
        guard case .line(let text, nil) = self else { return false }
        if settingsPane != nil { return true }
        let known: Set<String> = [
            CatWords.cantReachT3,
            CatWords.cantReachT3Yet,
            CatWords.willTellItLater,
            CatWords.cantReadThat,
            CatWords.cantPoint,
            CatWords.noReply,
            CatWords.didntCatch,
            CatWords.approvalFailed,
            CatWords.noBoxToTypeIn,
            CatWords.frontDoorNoFolder,
            CatWords.frontDoorNotClaude,
            CatWords.serverOutOfReach,
            CatWords.screenStaysOnThisMac,
            CatWords.changeIsOnTheServer,
            CatWords.cantAllowYet,
            CatWords.allowNeedsYourWords,
            CatWords.lostTheSession,
            CatWords.lostTheCorrection,
            CatWords.earlierMessageFailed,
            CatWords.lockdownKittenGone,
            CatWords.lockdownUnreadable,
            CatWords.answersTakeNoFiles,
            CatWords.didntStart,
        ]
        if known.contains(text) { return true }
        return text.hasPrefix("I can't ") || text.hasPrefix("Couldn't ") || text.hasPrefix("My ears ") || text.contains("can't take files")
    }

    fileprivate var bodyRole: TypeRole {
        if words.isCode { return .smallCode }
        if case .reply = self { return .reply }
        return .body
    }

    fileprivate var kind: Int {
        switch self {
        case .thinking: return 0
        case .listening: return 1
        case .reply: return 2
        case .line: return 3
        case .notice: return 4
        case .approval: return 5
        case .inbox: return 6
        }
    }

    fileprivate var settingsPane: Permissions.Pane? {
        guard case .line(let text, nil) = self else { return nil }
        let panes: [String: Permissions.Pane] = [
            CatWords.needsScreenRecording: .screenRecording,
            CatWords.needsMicrophone: .microphone,
            CatWords.needsAccessibility: .accessibility,
            CatWords.needsInputMonitoring: .inputMonitoring,
        ]
        return panes[text]
    }

    fileprivate var buttonKey: String {
        switch self {
        case .thinking, .listening: return ""
        case .reply(let text, let done, let thread, _, let canReplace): return done ? "reply|\(thread ?? "")|\(canReplace)|\(text)" : ""
        case .line(_, let thread): return "line|\(thread ?? "")|\(settingsPane?.rawValue ?? "")"
        case .notice(_, _, let thread, let asks): return "notice|\(thread ?? "")|\(asks)"
        case .approval(let request, _, _): return "approval|\(request.id)|\(request.summary)"
        case .inbox: return "inbox"
        }
    }

    fileprivate var threadID: String? {
        switch self {
        case .reply(_, true, let thread, _, _), .line(_, let thread), .notice(_, _, let thread, _): return thread
        default: return nil
        }
    }

    fileprivate var hasSelectableText: Bool {
        switch self {
        case .thinking, .listening, .inbox: return false
        case .reply, .line, .notice, .approval: return true
        }
    }

    fileprivate var speaker: String? {
        switch self {
        case .notice(_, _, let thread, _): return thread
        case .approval(let request, _, _): return request.threadID
        default: return nil
        }
    }

    fileprivate var followsEnd: Bool {
        if case .listening = self { return true }
        return false
    }

    fileprivate var isStreaming: Bool {
        if case .reply(_, let done, _, _, _) = self { return !done }
        return false
    }

    fileprivate var fixedWidth: Bool {
        if case .approval = self { return true }
        if case .notice = self { return true }
        return false
    }
}
