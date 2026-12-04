import AppKit
import ShadesCore

final class AnswerDialogView: QuietView, NSTextViewDelegate {
    static let maxWidth: CGFloat = Opal.Space.block * 18
    private static let inputHeight: CGFloat = Opal.Space.block * 3 + Opal.Space.large
    private static let avatarBox = Opal.Space.roomy
    private static let avatarSide = Opal.Space.large

    let question: AgentQuestion
    let kittenName: String
    let jacket: UInt32?
    let askedAge: String?

    var onSubmit: (([[String]]) -> Void)?
    var onViewThread: (() -> Void)?
    var onClose: (() -> Void)?

    let card = AnswerDialogCard()
    let closeButton: QuietButton
    let backButton: QuietButton
    let viewThreadButton: QuietButton?
    let sendButton: QuietButton
    let textView = AnswerDialogTextView()
    private let textScroll = OverlayScrollView()
    private(set) var choiceRows: [DecisionOptionRow] = []

    private(set) var partIndex = 0
    private(set) var selections: [Int: [String]] = [:]
    private weak var previousResponder: NSResponder?
    private var isDismissing = false

    init(
        question: AgentQuestion,
        kittenName: String,
        jacket: UInt32?,
        askedAge: String? = nil,
        canViewThread: Bool = false
    ) {
        self.question = question
        self.kittenName = kittenName
        self.jacket = jacket
        self.askedAge = askedAge

        closeButton = QuietButton("Close", style: .text, size: .iconSmall)
        closeButton.symbol = "xmark"
        backButton = QuietButton("Back", style: .text, size: .small)
        sendButton = QuietButton("Send answer", style: .filled, size: .small)
        sendButton.isArmed = false
        viewThreadButton = canViewThread ? QuietButton(CatWords.viewThread, style: .text, size: .small) : nil

        super.init(frame: .zero)
        wantsLayer = true
        addSubview(card)

        closeButton.onPress = { [weak self] in self?.dismiss() }
        backButton.onPress = { [weak self] in self?.stepBack() }
        sendButton.onPress = { [weak self] in self?.submitCurrent() }
        viewThreadButton?.onPress = { [weak self] in
            guard let self else { return }
            let open = self.onViewThread
            self.dismiss()
            open?()
        }

        card.addSubview(closeButton)
        card.addSubview(backButton)
        if let viewThreadButton { card.addSubview(viewThreadButton) }
        card.addSubview(sendButton)

        textView.delegate = self
        textView.drawsBackground = false
        textView.isRichText = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.textContainerInset = NSSize(width: Opal.Space.cozy, height: Opal.Space.small)
        textView.set(.said, MessagesInk.text)
        textView.insertionPointColor = MessagesInk.link
        textView.onCommandReturn = { [weak self] in self?.submitTextByShortcut() }
        textView.onEscape = { [weak self] in self?.dismiss() }
        textView.onFocusChanged = { [weak self] focused in
            self?.card.isInputFocused = focused
        }
        textView.placeholder = "Type your answer…"

        textScroll.hasVerticalScroller = true
        textScroll.hasHorizontalScroller = false
        textScroll.drawsBackground = false
        textScroll.documentView = textView
        card.addSubview(textScroll)

        rebuildPart()
        setAccessibilityElement(true)
        setAccessibilityRole(.sheet)
        setAccessibilityLabel("\(kittenName), \(promptText)")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var parts: [AnswerForm.Part] { question.form?.parts ?? [] }

    var currentPart: AnswerForm.Part? {
        parts.indices.contains(partIndex) ? parts[partIndex] : nil
    }

    var currentPartTakesWords: Bool {
        currentPart?.takesOwnWords ?? true
    }

    private var promptText: String {
        let text = currentPart?.text ?? question.text
        return text.isEmpty ? CatWords.unreadableQuestion : text
    }

    func present(in host: NSView) {
        frame = host.bounds
        autoresizingMask = [.width, .height]
        host.addSubview(self)
        layoutSubtreeIfNeeded()
        previousResponder = window?.firstResponder
        Motion.show(self, .appearing)
        Motion.show(card, .dialog)
        if currentPartTakesWords {
            window?.makeFirstResponder(textView)
        } else {
            window?.makeFirstResponder(self)
        }
    }

    func dismiss() {
        guard !isDismissing else { return }
        isDismissing = true
        let prior = previousResponder
        previousResponder = nil
        let targetWindow = window
        let callback = onClose
        onClose = nil
        Motion.remove(card, .dialog)
        Motion.remove(self, .appearing)
        if let prior { targetWindow?.makeFirstResponder(prior) }
        callback?()
    }

    private func rebuildPart() {
        choiceRows.forEach { $0.removeFromSuperview() }
        choiceRows = []
        if let part = currentPart {
            let picked = selections[partIndex] ?? []
            choiceRows = part.options.indices.filter { part.values.indices.contains($0) }.map { index in
                let row = DecisionOptionRow(
                    optionID: part.values[index],
                    title: part.options[index],
                    detail: nil,
                    keyNumber: index < 9 ? index + 1 : nil,
                    picksSeveral: part.picksSeveral,
                    isPicked: picked.contains(part.values[index])
                )
                row.onPick = { [weak self] in self?.toggleChoice(at: index) }
                row.onDigitKey = { [weak self] digit in self?.pickNumberKey(digit) ?? false }
                card.addSubview(row)
                return row
            }
        }
        textScroll.isHidden = !currentPartTakesWords
        textView.string = ""
        updateButtons()
        needsLayout = true
    }

    @discardableResult
    func pickNumberKey(_ digit: Int) -> Bool {
        let index = digit - 1
        guard choiceRows.indices.contains(index) else { return false }
        toggleChoice(at: index)
        return true
    }

    private func toggleChoice(at index: Int) {
        guard let part = currentPart, part.values.indices.contains(index) else { return }
        let value = part.values[index]
        var picked = selections[partIndex] ?? []
        if part.picksSeveral {
            if let existing = picked.firstIndex(of: value) {
                picked.remove(at: existing)
            } else {
                picked.append(value)
            }
            selections[partIndex] = part.values.filter(picked.contains)
        } else {
            selections[partIndex] = picked == [value] ? [] : [value]
        }
        for (idx, row) in choiceRows.enumerated() where part.values.indices.contains(idx) {
            row.isPicked = (selections[partIndex] ?? []).contains(part.values[idx])
        }
        updateButtons()
    }

    private func stepBack() {
        guard partIndex > 0 else { return }
        partIndex -= 1
        rebuildPart()
    }

    private var trimmedText: String {
        textView.string.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var hasValidAnswer: Bool {
        let picked = !(selections[partIndex] ?? []).isEmpty
        let typed = currentPartTakesWords && !trimmedText.isEmpty
        return picked || typed
    }

    private func updateButtons() {
        let isLast = partIndex + 1 >= max(parts.count, 1)
        backButton.isHidden = partIndex == 0
        sendButton.retitle(isLast ? "Send answer" : "Next")
        sendButton.isArmed = hasValidAnswer
    }

    private func submitTextByShortcut() {
        guard currentPartTakesWords, !trimmedText.isEmpty else { return }
        submitCurrent()
    }

    func submitCurrent() {
        guard hasValidAnswer else { return }
        if currentPartTakesWords, !trimmedText.isEmpty {
            selections[partIndex] = [trimmedText]
        }
        if partIndex + 1 < parts.count {
            partIndex += 1
            rebuildPart()
            return
        }
        let count = max(parts.count, 1)
        let answers = (0..<count).map { selections[$0] ?? [] }
        guard answers.allSatisfy({ !$0.isEmpty }) else { return }
        let submit = onSubmit
        dismiss()
        submit?(answers)
    }

    func textDidChange(_ notification: Notification) {
        textView.needsDisplay = true
        updateButtons()
    }

    override var acceptsFirstResponder: Bool { true }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard !card.frame.contains(point) else { return }
        dismiss()
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53:
            dismiss()
        case 36, 76:
            return
        default:
            if !(window?.firstResponder is NSTextView),
               let chars = event.charactersIgnoringModifiers, chars.count == 1, let digit = Int(chars), (1...9).contains(digit),
               event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
               pickNumberKey(digit) {
                return
            }
            super.keyDown(with: event)
        }
    }

    override func layout() {
        super.layout()
        let width = min(max(bounds.width - Opal.Space.block, Opal.Space.block * 10), Self.maxWidth)
        let pad = Opal.Space.roomy
        let innerWidth = width - pad * 2

        let headerHeight = max(Self.avatarBox, closeButton.frame.height)
        let titleWidth = max(innerWidth - closeButton.frame.width - Opal.Space.small, Opal.Space.section)
        let titleWords = TypeRole.title.words(promptText, MessagesInk.strong)
        let titleHeight = max(ceil(titleWords.boundingRect(with: NSSize(width: titleWidth, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height), TypeRole.title.line)

        var y = pad + headerHeight + Opal.Space.small
        let titleRect = NSRect(x: pad, y: y, width: innerWidth, height: titleHeight)
        y = titleRect.maxY

        var choicesBoxRect: NSRect = .zero
        if !choiceRows.isEmpty {
            y += Opal.Space.medium
            let choicesTop = y
            for row in choiceRows {
                let rowHeight = row.naturalHeight(for: innerWidth)
                row.frame = NSRect(x: pad, y: y, width: innerWidth, height: rowHeight)
                y += rowHeight
            }
            choicesBoxRect = NSRect(x: pad, y: choicesTop, width: innerWidth, height: y - choicesTop)
        }

        var inputRect: NSRect = .zero
        if currentPartTakesWords {
            y += Opal.Space.medium
            inputRect = NSRect(x: pad, y: y, width: innerWidth, height: Self.inputHeight)
            textScroll.frame = inputRect.insetBy(dx: Opal.line, dy: Opal.line)
            textView.frame = NSRect(x: 0, y: 0, width: textScroll.contentSize.width, height: max(textScroll.contentSize.height, Self.inputHeight))
            y = inputRect.maxY
        }

        y += Opal.Space.large
        var footerY = y
        let buttonHeight = sendButton.frame.height
        sendButton.sizeToFit()
        backButton.sizeToFit()
        viewThreadButton?.sizeToFit()
        var leftX = pad
        var leftButtons: [QuietButton] = []
        if !backButton.isHidden { leftButtons.append(backButton) }
        if let viewThreadButton { leftButtons.append(viewThreadButton) }
        for button in leftButtons {
            if leftX > pad && leftX + button.frame.width > width - pad {
                leftX = pad
                footerY += buttonHeight + Opal.Space.snug
            }
            button.frame.origin = NSPoint(x: leftX, y: footerY)
            leftX += button.frame.width + Opal.Space.small
        }
        let sendX = max(pad, width - pad - sendButton.frame.width)
        var sendRowY = footerY
        if !leftButtons.isEmpty && leftX + Opal.Space.small > sendX {
            sendRowY += buttonHeight + Opal.Space.snug
        }
        sendButton.frame.origin = NSPoint(x: sendX, y: sendRowY)
        closeButton.frame.origin = NSPoint(x: width - Opal.Space.medium - closeButton.frame.width, y: Opal.Space.medium)

        let totalHeight = min(sendRowY + buttonHeight + pad, floor(bounds.height * 0.85))
        card.frame = NSRect(x: ((bounds.width - width) / 2).rounded(), y: ((bounds.height - totalHeight) / 2).rounded(), width: width, height: totalHeight)

        let subtitle = askedAge.map { "\(kittenName) · asked \($0)" } ?? kittenName
        let progress = parts.count > 1 ? "Question \(partIndex + 1) of \(parts.count)" : nil
        let rawHint = currentPartTakesWords ? "⌘↵ to send" : progress
        let hintFits = rawHint.map { hint in
            let w = ceil(TypeRole.caption.words(hint, MessagesInk.soft).size().width)
            let minLeft = sendRowY == footerY ? leftX : pad
            return sendButton.frame.minX - Opal.Space.medium - w >= minLeft
        } ?? false
        card.configure(
            subtitle: subtitle,
            jacket: jacket,
            title: promptText,
            titleRect: titleRect,
            choicesBoxRect: choicesBoxRect,
            inputRect: inputRect,
            hintText: hintFits ? rawHint : nil,
            hintRightX: sendButton.frame.minX - Opal.Space.medium,
            hintMidY: sendButton.frame.midY
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        Ink.hex(Opal.chrome).withAlphaComponent(0.55).setFill()
        bounds.fill()
    }
}

final class AnswerDialogCard: QuietView {
    private static let avatarBox = Opal.Space.roomy
    private static let avatarSide = Opal.Space.large

    var isInputFocused = false { didSet { if isInputFocused != oldValue { needsDisplay = true } } }

    private var subtitle = ""
    private var jacket: UInt32?
    private var title = ""
    private var titleRect: NSRect = .zero
    private var choicesBoxRect: NSRect = .zero
    private var inputRect: NSRect = .zero
    private var hintText: String?
    private var hintRightX: CGFloat = 0
    private var hintMidY: CGFloat = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        Opal.Lift.dialog.raise(self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(
        subtitle: String,
        jacket: UInt32?,
        title: String,
        titleRect: NSRect,
        choicesBoxRect: NSRect,
        inputRect: NSRect,
        hintText: String?,
        hintRightX: CGFloat,
        hintMidY: CGFloat
    ) {
        self.subtitle = subtitle
        self.jacket = jacket
        self.title = title
        self.titleRect = titleRect
        self.choicesBoxRect = choicesBoxRect
        self.inputRect = inputRect
        self.hintText = hintText
        self.hintRightX = hintRightX
        self.hintMidY = hintMidY
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        Opal.floating(bounds, .card)
        let pad = Opal.Space.roomy
        let catInset = (Self.avatarBox - Self.avatarSide) / 2
        let catRect = NSRect(x: pad + catInset, y: pad + catInset, width: Self.avatarSide, height: Self.avatarSide)
        CatStamp.draw(CatPose(frame: .sit), jacket: jacket, in: catRect, on: self)

        let subWords = TypeRole.caption.words(subtitle, MessagesInk.soft, cut: .byTruncatingTail)
        let subX = pad + Self.avatarBox + Opal.Space.small
        let subY = pad + ((Self.avatarBox - TypeRole.caption.line) / 2).rounded()
        subWords.draw(in: NSRect(x: subX, y: subY, width: max(bounds.width - subX - Opal.Space.section, Opal.Space.section), height: TypeRole.caption.line))

        TypeRole.title.words(title, MessagesInk.strong).draw(with: titleRect, options: [.usesLineFragmentOrigin])

        if !choicesBoxRect.isEmpty {
            Opal.surface(choicesBoxRect, .group, fill: MessagesInk.paper, edge: MessagesInk.line)
        }

        if !inputRect.isEmpty {
            Opal.field(in: inputRect, focused: isInputFocused)
        }

        if let hintText, !hintText.isEmpty {
            let hintWords = TypeRole.caption.words(hintText, MessagesInk.soft)
            let size = hintWords.size()
            hintWords.draw(at: NSPoint(x: hintRightX - ceil(size.width), y: (hintMidY - size.height / 2).rounded()))
        }
    }
}

final class AnswerDialogTextView: NSTextView {
    var onCommandReturn: (() -> Void)?
    var onEscape: (() -> Void)?
    var onFocusChanged: ((Bool) -> Void)?
    var placeholder = "" { didSet { needsDisplay = true } }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { onFocusChanged?(true) }
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok { onFocusChanged?(false) }
        return ok
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onEscape?()
            return
        }
        if (event.keyCode == 36 || event.keyCode == 76),
           event.modifierFlags.intersection([.command, .control, .option]).contains(.command) {
            onCommandReturn?()
            return
        }
        super.keyDown(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !placeholder.isEmpty else { return }
        let words = TypeRole.said.placeholder(placeholder)
        words.draw(at: NSPoint(x: textContainerInset.width + Opal.Space.tight, y: textContainerInset.height))
    }
}
