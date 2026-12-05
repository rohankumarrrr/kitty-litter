import AppKit
import ShadesCore

final class DecisionOptionRow: QuietView, FocusUpdating {
    private static let markSide = Icon.small.rawValue
    private static let keyCapMinWidth = Opal.Space.large

    let optionID: String
    let title: String
    let detail: String?
    let keyNumber: Int?
    let picksSeveral: Bool
    var isReadOnly = false { didSet { needsDisplay = true } }
    var isPicked = false {
        didSet {
            guard isPicked != oldValue else { return }
            setAccessibilityValue(isPicked ? 1 : 0)
            needsDisplay = true
        }
    }
    var onPick: (() -> Void)?
    var onDigitKey: ((Int) -> Bool)?

    private var hovering = false { didSet { if hovering != oldValue { needsDisplay = true } } }
    private var pressing = false
    private let focusRing = QuietFocus.Ring()

    init(optionID: String, title: String, detail: String?, keyNumber: Int?, picksSeveral: Bool = false, isPicked: Bool = false, isReadOnly: Bool = false) {
        self.optionID = optionID
        self.title = title
        self.detail = detail
        self.keyNumber = keyNumber
        self.picksSeveral = picksSeveral
        self.isPicked = isPicked
        self.isReadOnly = isReadOnly
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = false
        layer?.masksToBounds = false
        focusRing.install(on: self)
        setAccessibilityElement(true)
        setAccessibilityRole(picksSeveral ? .checkBox : .radioButton)
        setAccessibilityLabel([title, detail].compactMap { $0 }.joined(separator: ", "))
        setAccessibilityValue(isPicked ? 1 : 0)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func textWidth(for width: CGFloat) -> CGFloat {
        let trailing = keyNumber != nil ? Self.keyCapMinWidth + Opal.Space.cozy : 0
        return max(width - Opal.Space.large * 2 - Self.markSide - Opal.Space.cozy - trailing, Opal.Space.section)
    }

    func naturalHeight(for width: CGFloat) -> CGFloat {
        let room = textWidth(for: width)
        let titleHeight = max(ceil(TypeRole.name.words(title, MessagesInk.strong).boundingRect(with: NSSize(width: room, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height), TypeRole.name.line)
        let detailHeight: CGFloat
        if let detail, !detail.isEmpty {
            detailHeight = Opal.Space.hair + max(ceil(TypeRole.caption.words(detail, MessagesInk.soft).boundingRect(with: NSSize(width: room, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height), TypeRole.caption.line)
        } else {
            detailHeight = 0
        }
        return Opal.Space.cozy * 2 + max(Self.markSide, titleHeight + detailHeight)
    }

    override var acceptsFirstResponder: Bool { !isReadOnly && QuietFocus.allows(self) }
    override var canBecomeKeyView: Bool { !isReadOnly && QuietFocus.allows(self) && !isHiddenOrHasHiddenAncestor && QuietFocus.isOpen(self) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { !isReadOnly }
    override var needsPanelToBecomeKey: Bool { false }
    override var mouseDownCanMoveWindow: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) {
        guard !isReadOnly else { return }
        hovering = true
    }

    override func mouseExited(with event: NSEvent) { hovering = false }

    override func mouseDown(with event: NSEvent) {
        guard !isReadOnly else { return }
        pressing = true
    }

    override func mouseUp(with event: NSEvent) {
        let wasPressing = pressing
        pressing = false
        guard !isReadOnly, wasPressing, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onPick?()
    }

    override func becomeFirstResponder() -> Bool {
        QuietFocus.took(self)
        focusRing.update(on: self, rect: bounds, corner: .control, shown: QuietFocus.shows(self), animated: true)
        return true
    }

    override func resignFirstResponder() -> Bool {
        pressing = false
        focusRing.update(on: self, rect: bounds, corner: .control, shown: false, animated: true)
        return true
    }

    func focusChanged() {
        focusRing.update(on: self, rect: bounds, corner: .control, shown: QuietFocus.shows(self), animated: true)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 {
            return
        }
        if !isReadOnly, QuietFocus.isSpace(event) {
            if !event.isARepeat { pressing = true }
            return
        }
        if !isReadOnly,
           let chars = event.charactersIgnoringModifiers, chars.count == 1, let digit = Int(chars), (1...9).contains(digit),
           event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
           onDigitKey?(digit) == true {
            return
        }
        super.keyDown(with: event)
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 {
            return
        }
        guard !isReadOnly, QuietFocus.isSpace(event), pressing else { return super.keyUp(with: event) }
        pressing = false
        onPick?()
    }

    override func accessibilityPerformPress() -> Bool {
        guard !isReadOnly else { return false }
        onPick?()
        return true
    }

    override func layout() {
        super.layout()
        focusRing.update(on: self, rect: bounds, corner: .control, shown: QuietFocus.shows(self), animated: false)
    }

    override func draw(_ dirtyRect: NSRect) {
        if isPicked {
            Ink.hex(Opal.primary).withAlphaComponent(0.08).setFill()
            bounds.fill()
        } else if hovering && !isReadOnly {
            MessagesInk.tintHover.setFill()
            bounds.fill()
        }

        MessagesInk.line.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: Opal.line).fill()

        let markY = Opal.Space.cozy + ((TypeRole.name.line - Self.markSide) / 2).rounded()
        let markRect = NSRect(x: Opal.Space.large, y: markY, width: Self.markSide, height: Self.markSide)
        if picksSeveral {
            if isPicked {
                Opal.surface(markRect, .tick, fill: Ink.hex(Opal.primary))
                Icon.tiny.draw("checkmark", MessagesInk.strong, in: markRect)
            } else {
                Opal.surface(markRect, .tick, fill: .clear, edge: MessagesInk.dim)
            }
        } else if isPicked {
            MessagesInk.accent.setFill()
            NSBezierPath(ovalIn: markRect).fill()
            let innerInset = Opal.Space.tight
            MessagesInk.strong.setFill()
            NSBezierPath(ovalIn: markRect.insetBy(dx: innerInset, dy: innerInset)).fill()
        } else {
            let circle = NSBezierPath(ovalIn: markRect.insetBy(dx: Opal.line / 2, dy: Opal.line / 2))
            circle.lineWidth = Opal.line
            MessagesInk.dim.setStroke()
            circle.stroke()
        }

        let room = textWidth(for: bounds.width)
        let textX = markRect.maxX + Opal.Space.cozy
        let titleWords = TypeRole.name.words(title, MessagesInk.strong)
        let titleHeight = max(ceil(titleWords.boundingRect(with: NSSize(width: room, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height), TypeRole.name.line)
        titleWords.draw(with: NSRect(x: textX, y: Opal.Space.cozy, width: room, height: titleHeight), options: [.usesLineFragmentOrigin])

        if let detail, !detail.isEmpty {
            let detailWords = TypeRole.caption.words(detail, MessagesInk.soft)
            let detailHeight = max(ceil(detailWords.boundingRect(with: NSSize(width: room, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height), TypeRole.caption.line)
            detailWords.draw(with: NSRect(x: textX, y: Opal.Space.cozy + titleHeight + Opal.Space.hair, width: room, height: detailHeight), options: [.usesLineFragmentOrigin])
        }

        if let keyNumber, !isReadOnly {
            let digit = TypeRole.smallCode.words("\(keyNumber)", MessagesInk.dim)
            let size = digit.size()
            digit.draw(at: NSPoint(x: bounds.width - Opal.Space.large - ceil(size.width), y: Opal.Space.cozy + ((TypeRole.name.line - size.height) / 2).rounded()))
        }
    }
}

final class DecisionCardView: ChannelRowView {
    struct Option {
        var id: String
        var title: String
        var detail: String?
        var confirmTitle: String?
        var summaryVerb: String?
        var keyNumber: Int?
        var run: () -> Void

        var buttonTitle: String { confirmTitle ?? title }
    }

    struct SecondaryAction {
        var title: String
        var style: QuietButton.Style = .text
        var run: () -> Void
    }

    enum Body {
        case code(String)
        case markdown(String)
    }

    struct Answered: Equatable {
        var id: String
        var summaryLine: String
        var pickedOptionIDs: [String]
    }

    static let chooseTitle = "Choose an answer"
    static let maxCardWidth: CGFloat = Opal.Space.block * 21

    let decisionID: String
    let title: String
    let subtitle: String?
    let badgeTitle: String
    let picksSeveral: Bool
    let multiSubmitTitle: String
    let optionRows: [DecisionOptionRow]
    let submitButton: QuietButton
    let secondaryButtons: [QuietButton]
    var onSubmitMulti: (([String]) -> Void)?
    var onAnswered: ((Answered) -> Void)?
    var onFoldChanged: (() -> Void)?

    private(set) var pickedOptionIDs: [String] = []
    private(set) var isFolded: Bool
    private(set) var isExpandedWhenFolded = false
    private(set) var answeredSummary: String?

    private let options: [Option]
    private let bodyKind: Body?
    private let bodyBlock: ChannelTextBlock?
    private let reviewBlock: ChannelTextBlock?
    private let footerNote: String?

    private let foldTrigger = WorkFoldTrigger(frame: .zero)
    private let cardSurface = DecisionCardSurface()
    private var cardRect: NSRect = .zero
    private var headerRect: NSRect = .zero
    private var badgeRect: NSRect = .zero
    private var bodyBoxRect: NSRect = .zero
    private var reviewTop: CGFloat = 0
    private var footerNoteRect: NSRect = .zero
    private var footerDividerY: CGFloat = 0
    private var foldedChevronRect: NSRect = .zero
    private var foldedLabelRect: NSRect = .zero

    init(
        id: String,
        title: String,
        subtitle: String?,
        badge: String = CatWords.waitingOnYou,
        body: Body?,
        review: String? = nil,
        footerNote: String? = nil,
        options: [Option],
        picksSeveral: Bool = false,
        multiSubmitTitle: String = CatWords.sendPicked,
        secondaryActions: [SecondaryAction] = [],
        answered: Answered? = nil
    ) {
        self.decisionID = id
        self.title = title
        self.subtitle = subtitle
        self.badgeTitle = badge
        self.bodyKind = body
        self.options = options
        self.picksSeveral = picksSeveral
        self.multiSubmitTitle = multiSubmitTitle
        self.footerNote = footerNote
        self.isFolded = answered != nil
        self.answeredSummary = answered?.summaryLine
        self.pickedOptionIDs = answered?.pickedOptionIDs ?? []

        switch body {
        case .code(let text):
            bodyBlock = ChannelTextBlock(TypeRole.code.words(text, MessagesInk.text))
        case .markdown(let text):
            bodyBlock = ChannelTextBlock(ChannelMarkdown.attributed(text, as: .body))
        case nil:
            bodyBlock = nil
        }
        reviewBlock = review.map { ChannelTextBlock(ChannelMarkdown.attributed($0, as: .body)) }

        optionRows = options.enumerated().map { index, option in
            DecisionOptionRow(
                optionID: option.id,
                title: option.title,
                detail: option.detail,
                keyNumber: option.keyNumber ?? (index < 9 ? index + 1 : nil),
                picksSeveral: picksSeveral,
                isPicked: answered?.pickedOptionIDs.contains(option.id) == true,
                isReadOnly: answered != nil
            )
        }

        submitButton = QuietButton(Self.chooseTitle, style: .filled, size: .small)
        submitButton.isArmed = false

        secondaryButtons = secondaryActions.map { action in
            QuietButton(action.title, style: action.style, size: .small, onPress: action.run)
        }

        super.init(frame: .zero)
        wantsLayer = true
        addSubview(foldTrigger)
        addSubview(cardSurface)
        optionRows.forEach(cardSurface.addSubview)
        secondaryButtons.forEach(cardSurface.addSubview)
        cardSurface.addSubview(submitButton)

        for (index, row) in optionRows.enumerated() {
            row.onPick = { [weak self] in self?.toggleOption(at: index) }
            row.onDigitKey = { [weak self] digit in self?.pickNumberKey(digit) ?? false }
        }
        submitButton.onPress = { [weak self] in self?.confirmPicked() }
        foldTrigger.onPress = { [weak self] in self?.toggleExpandedWhenFolded() }

        updateSubmitButton()
        updateVisibility()
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        updateAccessibility()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var textBlocks: [ChannelTextBlock] {
        guard showsCardBody else { return [] }
        return [bodyBlock, reviewBlock].compactMap { $0 }
    }

    override var takesFocus: Bool { true }
    override var isPressable: Bool { isFolded }

    override func press() {
        if isFolded { toggleExpandedWhenFolded() }
    }

    var isWaiting: Bool { !isFolded }

    private var showsCardBody: Bool { !isFolded || isExpandedWhenFolded }

    private static var scaledMaxWidth: CGFloat {
        let scale = CGFloat(TypeRole.bodySize(at: MessagesInk.textSize)) / CGFloat(TypeRole.bodySize(at: .standard))
        return (maxCardWidth * scale).rounded()
    }

    private func updateAccessibility() {
        if isFolded, let summary = answeredSummary {
            foldTrigger.setAccessibilityLabel(summary)
            setAccessibilityLabel(summary)
            return
        }
        var parts = [title]
        if let subtitle, !subtitle.isEmpty { parts.append(subtitle) }
        if let body = bodyBlock?.string, !body.isEmpty { parts.append(body) }
        if let review = reviewBlock?.string, !review.isEmpty { parts.append(review) }
        if let footerNote, !footerNote.isEmpty { parts.append(footerNote) }
        setAccessibilityLabel(parts.joined(separator: ", "))
    }

    private func updateVisibility() {
        foldTrigger.isHidden = !isFolded
        cardSurface.isHidden = !showsCardBody
        submitButton.isHidden = isFolded || options.isEmpty
        if showsCardBody {
            [bodyBlock, reviewBlock].compactMap { $0 }.forEach { $0.show(in: cardSurface) }
        } else {
            [bodyBlock, reviewBlock].compactMap { $0 }.forEach { $0.view.removeFromSuperview() }
        }
    }

    private func updateSubmitButton() {
        guard !isFolded else {
            submitButton.isArmed = false
            return
        }
        if pickedOptionIDs.isEmpty {
            submitButton.retitle(Self.chooseTitle)
            submitButton.isArmed = false
        } else if picksSeveral {
            submitButton.retitle(multiSubmitTitle)
            submitButton.isArmed = true
        } else if let picked = options.first(where: { pickedOptionIDs.contains($0.id) }) {
            submitButton.retitle(picked.buttonTitle)
            submitButton.isArmed = true
        }
        needsLayout = true
    }

    @discardableResult
    func pickNumberKey(_ digit: Int) -> Bool {
        guard !isFolded else { return false }
        let index = digit - 1
        guard optionRows.indices.contains(index) else { return false }
        toggleOption(at: index)
        return true
    }

    func toggleOption(at index: Int) {
        guard !isFolded, options.indices.contains(index) else { return }
        let id = options[index].id
        if picksSeveral {
            if let existing = pickedOptionIDs.firstIndex(of: id) {
                pickedOptionIDs.remove(at: existing)
            } else {
                pickedOptionIDs.append(id)
            }
        } else {
            pickedOptionIDs = pickedOptionIDs == [id] ? [] : [id]
        }
        for (idx, row) in optionRows.enumerated() {
            row.isPicked = pickedOptionIDs.contains(options[idx].id)
        }
        updateSubmitButton()
    }

    func confirmPicked() {
        guard !isFolded, !pickedOptionIDs.isEmpty else { return }
        if picksSeveral {
            let picked = options.filter { pickedOptionIDs.contains($0.id) }
            let labels = picked.map(\.title).joined(separator: ", ")
            let summary = "Answered: \(labels)"
            fold(with: Answered(id: decisionID, summaryLine: summary, pickedOptionIDs: pickedOptionIDs))
            onSubmitMulti?(picked.map(\.id))
            return
        }
        guard let option = options.first(where: { pickedOptionIDs.contains($0.id) }) else { return }
        let verb = option.summaryVerb ?? option.buttonTitle
        let summary = "\(verb): \(title)"
        fold(with: Answered(id: decisionID, summaryLine: summary, pickedOptionIDs: pickedOptionIDs))
        option.run()
    }

    private func fold(with answered: Answered) {
        isFolded = true
        isExpandedWhenFolded = false
        answeredSummary = answered.summaryLine
        for row in optionRows { row.isReadOnly = true }
        updateAccessibility()
        let finish = { [weak self] in
            guard let self else { return }
            self.updateVisibility()
            self.needsLayout = true
            self.needsDisplay = true
            self.onAnswered?(answered)
            self.onFoldChanged?()
        }
        if Motion.isReduced || window?.isVisible != true {
            finish()
        } else {
            Motion.layout(.fold, {
                self.cardSurface.alphaValue = 0
                finish()
            }, then: { [weak self] in
                self?.cardSurface.alphaValue = 1
            })
        }
    }

    func toggleExpandedWhenFolded() {
        guard isFolded else { return }
        isExpandedWhenFolded.toggle()
        updateVisibility()
        needsLayout = true
        needsDisplay = true
        onFoldChanged?()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 {
            return
        }
        super.keyDown(with: event)
    }

    override func viewWillMove(toSuperview newSuperview: NSView?) {
        super.viewWillMove(toSuperview: newSuperview)
        if newSuperview != nil, showsCardBody {
            [bodyBlock, reviewBlock].compactMap { $0 }.forEach { $0.show(in: cardSurface) }
        }
    }

    override func layout() {
        super.layout()
        guard bounds.width > 0 else { return }
        let needed = fit(width: bounds.width)
        if abs(needed - bounds.height) > Opal.line {
            onFoldChanged?()
        }
    }

    override func fit(width: CGFloat) -> CGFloat {
        let col = Self.column(in: width)
        let cardWidth = min(col.width, Self.scaledMaxWidth)
        var y: CGFloat = Opal.Space.small

        if isFolded {
            let lineHeight = max(Icon.small.rawValue, TypeRole.body.line)
            foldedChevronRect = NSRect(x: col.minX, y: y + ((lineHeight - Icon.small.rawValue) / 2).rounded(), width: Icon.small.rawValue, height: Icon.small.rawValue)
            let labelX = foldedChevronRect.maxX + Opal.Space.snug
            let labelWidth = max(col.maxX - labelX, Opal.Space.section)
            foldedLabelRect = NSRect(x: labelX, y: y, width: labelWidth, height: lineHeight)
            foldTrigger.frame = NSRect(x: col.minX - Opal.Space.tight, y: y - Opal.Space.tight, width: min(col.width, labelWidth + Icon.small.rawValue + Opal.Space.large), height: lineHeight + Opal.Space.small)
            y += lineHeight + Opal.Space.snug
            if !isExpandedWhenFolded {
                cardRect = .zero
                cardSurface.frame = .zero
                return y + Opal.Space.hair
            }
            y += Opal.Space.small
        }

        let badgeWords = TypeRole.label.words(isFolded ? "Answered" : badgeTitle, isFolded ? MessagesInk.soft : MessagesInk.warning)
        let badgeWidth = ceil(badgeWords.size().width) + Opal.Space.small * 2
        let badgeHeight = OpalBadge.height

        let innerLeft = Opal.Space.large
        let innerWidth = max(cardWidth - Opal.Space.large * 2, Opal.Space.section)
        let titleWidth = max(innerWidth - badgeWidth - Opal.Space.medium, Opal.Space.section)
        let titleHeight = max(ceil(TypeRole.name.words(title, MessagesInk.strong).boundingRect(with: NSSize(width: titleWidth, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height), TypeRole.name.line)
        let subHeight: CGFloat
        if let subtitle, !subtitle.isEmpty {
            subHeight = Opal.Space.hair + max(ceil(TypeRole.caption.words(subtitle, MessagesInk.soft).boundingRect(with: NSSize(width: titleWidth, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height), TypeRole.caption.line)
        } else {
            subHeight = 0
        }
        let headerContentHeight = max(titleHeight + subHeight, badgeHeight)
        headerRect = NSRect(x: innerLeft, y: Opal.Space.medium, width: titleWidth, height: titleHeight + subHeight)
        badgeRect = NSRect(x: cardWidth - Opal.Space.large - badgeWidth, y: Opal.Space.medium, width: badgeWidth, height: badgeHeight)
        var cardY = Opal.Space.medium + headerContentHeight + Opal.Space.small

        if let bodyBlock {
            switch bodyKind {
            case .code:
                let boxTextWidth = max(innerWidth - Opal.Space.medium * 2, Opal.Space.section)
                let textHeight = bodyBlock.fit(width: boxTextWidth)
                bodyBoxRect = NSRect(x: innerLeft, y: cardY, width: innerWidth, height: textHeight + Opal.Space.cozy * 2)
                bodyBlock.place(at: NSPoint(x: bodyBoxRect.minX + Opal.Space.medium, y: bodyBoxRect.minY + Opal.Space.cozy), in: cardSurface)
                cardY = bodyBoxRect.maxY + Opal.Space.medium
            case .markdown, nil:
                bodyBoxRect = .zero
                let textHeight = bodyBlock.fit(width: innerWidth)
                bodyBlock.place(at: NSPoint(x: innerLeft, y: cardY), in: cardSurface)
                cardY += textHeight + Opal.Space.medium
            }
        } else {
            bodyBoxRect = .zero
        }

        if let reviewBlock {
            reviewTop = cardY
            let reviewHeight = reviewBlock.fit(width: max(innerWidth - Opal.Space.medium, Opal.Space.section))
            reviewBlock.place(at: NSPoint(x: innerLeft + Opal.Space.medium, y: reviewTop), in: cardSurface)
            cardY = reviewTop + reviewHeight + Opal.Space.medium
        } else {
            reviewTop = 0
        }

        if let footerNote, !footerNote.isEmpty {
            let noteHeight = max(ceil(TypeRole.caption.words(footerNote, MessagesInk.soft).boundingRect(with: NSSize(width: innerWidth, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height), TypeRole.caption.line)
            footerNoteRect = NSRect(x: innerLeft, y: cardY, width: innerWidth, height: noteHeight)
            cardY = footerNoteRect.maxY + Opal.Space.small
        } else {
            footerNoteRect = .zero
        }

        for row in optionRows {
            let rowHeight = row.naturalHeight(for: cardWidth)
            row.frame = NSRect(x: 0, y: cardY, width: cardWidth, height: rowHeight)
            cardY += rowHeight
        }

        let hasFooter = !secondaryButtons.isEmpty || (!isFolded && !options.isEmpty)
        if hasFooter {
            footerDividerY = cardY
            let buttonHeight = QuietButton.Size.small.height
            let maxRight = cardWidth - Opal.Space.large
            var leftX = innerLeft
            var rowY = cardY + Opal.Space.medium
            for button in secondaryButtons {
                button.sizeToFit()
                if leftX > innerLeft && leftX + button.frame.width > maxRight {
                    leftX = innerLeft
                    rowY += buttonHeight + Opal.Space.snug
                }
                button.frame.origin = NSPoint(x: leftX, y: rowY)
                leftX += button.frame.width + Opal.Space.snug
            }
            if !submitButton.isHidden {
                submitButton.sizeToFit()
                let maxButtonWidth = max(innerWidth, Opal.Space.section)
                if submitButton.frame.width > maxButtonWidth {
                    submitButton.setFrameSize(NSSize(width: maxButtonWidth, height: submitButton.frame.height))
                }
                let submitX = max(innerLeft, maxRight - submitButton.frame.width)
                if !secondaryButtons.isEmpty && leftX + Opal.Space.small > submitX {
                    rowY += buttonHeight + Opal.Space.snug
                }
                submitButton.frame.origin = NSPoint(x: submitX, y: rowY)
            }
            cardY = rowY + buttonHeight + Opal.Space.medium
        } else {
            footerDividerY = 0
        }

        cardRect = NSRect(x: col.minX, y: y, width: cardWidth, height: cardY)
        cardSurface.frame = cardRect
        cardSurface.configure(
            title: title,
            subtitle: subtitle,
            badgeText: isFolded ? "Answered" : badgeTitle,
            isAnsweredBadge: isFolded,
            headerRect: headerRect,
            badgeRect: badgeRect,
            bodyBoxRect: bodyBoxRect,
            reviewRail: reviewBlock.map { NSRect(x: innerLeft, y: reviewTop, width: Opal.Space.hair, height: $0.height) },
            footerNote: footerNote,
            footerNoteRect: footerNoteRect,
            footerDividerY: footerDividerY
        )
        return cardRect.maxY + Opal.Space.small
    }

    override func draw(_ dirtyRect: NSRect) {
        if isFolded {
            Icon.small.draw(isExpandedWhenFolded ? "chevron.down" : "chevron.right", MessagesInk.soft, in: foldedChevronRect)
            if let summary = answeredSummary {
                TypeRole.body.words(summary, MessagesInk.soft, cut: .byTruncatingTail).draw(in: foldedLabelRect)
            }
        }
        drawFocus()
    }
}

private final class DecisionCardSurface: QuietView {
    private var title = ""
    private var subtitle: String?
    private var badgeText = ""
    private var isAnsweredBadge = false
    private var headerRect: NSRect = .zero
    private var badgeRect: NSRect = .zero
    private var bodyBoxRect: NSRect = .zero
    private var reviewRail: NSRect?
    private var footerNote: String?
    private var footerNoteRect: NSRect = .zero
    private var footerDividerY: CGFloat = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        Opal.round(layer!, .card)
        layer?.masksToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(
        title: String,
        subtitle: String?,
        badgeText: String,
        isAnsweredBadge: Bool,
        headerRect: NSRect,
        badgeRect: NSRect,
        bodyBoxRect: NSRect,
        reviewRail: NSRect?,
        footerNote: String?,
        footerNoteRect: NSRect,
        footerDividerY: CGFloat
    ) {
        self.title = title
        self.subtitle = subtitle
        self.badgeText = badgeText
        self.isAnsweredBadge = isAnsweredBadge
        self.headerRect = headerRect
        self.badgeRect = badgeRect
        self.bodyBoxRect = bodyBoxRect
        self.reviewRail = reviewRail
        self.footerNote = footerNote
        self.footerNoteRect = footerNoteRect
        self.footerDividerY = footerDividerY
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        Opal.surface(bounds, .card, fill: MessagesInk.raised, edge: MessagesInk.line)

        let titleWords = TypeRole.name.words(title, MessagesInk.strong)
        let titleHeight = max(ceil(titleWords.boundingRect(with: NSSize(width: headerRect.width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height), TypeRole.name.line)
        titleWords.draw(with: NSRect(x: headerRect.minX, y: headerRect.minY, width: headerRect.width, height: titleHeight), options: [.usesLineFragmentOrigin])

        if let subtitle, !subtitle.isEmpty {
            let subWords = TypeRole.caption.words(subtitle, MessagesInk.soft)
            let subY = headerRect.minY + titleHeight + Opal.Space.hair
            subWords.draw(with: NSRect(x: headerRect.minX, y: subY, width: headerRect.width, height: max(headerRect.maxY - subY, TypeRole.caption.line)), options: [.usesLineFragmentOrigin])
        }

        let badgeFill = isAnsweredBadge ? MessagesInk.control : Ink.hex(Opal.warningSurface)
        let badgeInk = isAnsweredBadge ? MessagesInk.soft : MessagesInk.warning
        Opal.surface(badgeRect, .control, fill: badgeFill)
        let badgeWords = TypeRole.label.words(badgeText, badgeInk)
        let badgeSize = badgeWords.size()
        badgeWords.draw(at: NSPoint(x: badgeRect.minX + Opal.Space.small, y: badgeRect.minY + ((badgeRect.height - badgeSize.height) / 2).rounded()))

        if !bodyBoxRect.isEmpty {
            Opal.surface(bodyBoxRect, .control, fill: MessagesInk.sidebar, edge: Ink.hex(Opal.chromeBorder))
        }

        if let reviewRail {
            MessagesInk.line.setFill()
            reviewRail.fill()
        }

        if let footerNote, !footerNote.isEmpty, !footerNoteRect.isEmpty {
            TypeRole.caption.words(footerNote, MessagesInk.soft).draw(with: footerNoteRect, options: [.usesLineFragmentOrigin])
        }

        if footerDividerY > 0 {
            MessagesInk.line.setFill()
            NSRect(x: 0, y: footerDividerY, width: bounds.width, height: Opal.line).fill()
        }

        MessagesInk.line.setStroke()
        NSBezierPath(bounds, .card, inset: Opal.line / 2).stroke()
    }
}
