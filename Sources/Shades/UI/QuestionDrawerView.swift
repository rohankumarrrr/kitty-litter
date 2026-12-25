import AppKit
import ShadesContext
import ShadesCore

final class QuestionDrawerView: QuietView {
    static let sideInset = Opal.Space.roomy
    static let tuck = Opal.Space.large
    private static let baseMaxHeight: CGFloat = 320
    private static let avatarBox = Opal.Space.roomy
    private static let avatarSide = Opal.Space.large

    var onSubmit: ((AgentQuestion, [[String]]) -> Void)?
    var onDismiss: ((String) -> Void)?
    var onChange: (() -> Void)?
    var onDrop: (([Drop]) -> Bool)?

    private(set) var question: AgentQuestion?
    private(set) var kittenName = ""
    private(set) var jacket: UInt32?
    private(set) var partIndex = 0
    private(set) var selections: [Int: [String]] = [:]
    private var answersTaken = 0

    let dismiss = QuietButton("Dismiss question", style: .text, size: .iconSmall)
    let back = QuietButton("Back", style: .text, size: .small)
    let advance = QuietButton("Send answers", style: .filled, size: .small)

    private let scroll = OverlayScrollView()
    private let content = QuietView()
    private let promptLabel = QuestionPromptLabel()
    private(set) var choiceRows: [QuestionChoiceRow] = []
    private var composerHasText = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        isHidden = true
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.drawsBackground = false
        content.addSubview(promptLabel)
        scroll.documentView = content
        addSubview(scroll)

        dismiss.symbol = "xmark"
        dismiss.iconSizeOverride = .small
        dismiss.toolTip = "Dismiss question"
        dismiss.onPress = { [weak self] in
            guard let self, let id = self.question?.id else { return }
            self.onDismiss?(id)
        }
        addSubview(dismiss)

        back.onPress = { [weak self] in self?.stepBack() }
        advance.onPress = { [weak self] in self?.stepForward() }
        addSubview(back)
        addSubview(advance)
        registerForDraggedTypes(Drop.types)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private static var textScale: CGFloat {
        CGFloat(TypeRole.bodySize(at: MessagesInk.textSize)) / CGFloat(TypeRole.bodySize(at: .standard))
    }

    private static var maxVisibleHeight: CGFloat { ceil(baseMaxHeight * textScale) }

    var parts: [AnswerForm.Part] { question?.form?.parts ?? [] }

    var currentPart: AnswerForm.Part? {
        parts.indices.contains(partIndex) ? parts[partIndex] : nil
    }

    var currentPartTakesWords: Bool {
        guard question != nil else { return false }
        return currentPart?.takesOwnWords ?? true
    }

    var showsFooter: Bool {
        guard question != nil else { return false }
        return !(currentPart?.options.isEmpty ?? true) || parts.count > 1
    }

    func show(_ question: AgentQuestion?, kittenName: String, jacket: UInt32?, composerHasText: Bool, existingAnswers: [[String]] = []) {
        self.composerHasText = composerHasText
        if question?.shown != self.question?.shown {
            let wasHidden = self.question == nil
            self.question = question
            self.kittenName = kittenName
            self.jacket = jacket
            selections = Dictionary(uniqueKeysWithValues: existingAnswers.enumerated().map { ($0.offset, $0.element) })
            answersTaken = existingAnswers.count
            partIndex = min(existingAnswers.count, max((question?.form?.parts.count ?? 1) - 1, 0))
            rebuildChoices()
            if question == nil {
                Motion.hide(self, .appearing)
            } else if wasHidden {
                Motion.show(self, .arriving)
            } else {
                isHidden = false
            }
            promptLabel.text = promptText
            updateButtons()
            needsLayout = true
            needsDisplay = true
            return
        }
        self.question = question
        self.kittenName = kittenName
        self.jacket = jacket
        if existingAnswers.count > max(answersTaken, partIndex), existingAnswers.count < parts.count {
            for index in answersTaken..<existingAnswers.count { selections[index] = existingAnswers[index] }
            partIndex = existingAnswers.count
            rebuildChoices()
            needsLayout = true
        }
        answersTaken = existingAnswers.count
        promptLabel.text = promptText
        updateButtons()
        needsDisplay = true
    }

    func updateComposerHasText(_ hasText: Bool) {
        guard hasText != composerHasText else { return }
        composerHasText = hasText
        updateButtons()
    }

    @discardableResult
    func answerCurrentPart(with words: String) -> Bool {
        guard let question else { return false }
        let trimmed = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, currentPartTakesWords else { return false }
        selections[partIndex] = [trimmed]
        if partIndex + 1 < parts.count {
            partIndex += 1
            rebuildChoices()
            promptLabel.text = promptText
            updateButtons()
            needsLayout = true
            needsDisplay = true
            onChange?()
            return true
        }
        submitAll(for: question)
        return true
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
        syncChoiceSelection()
        updateButtons()
        needsDisplay = true
    }

    private func stepBack() {
        guard partIndex > 0 else { return }
        partIndex -= 1
        rebuildChoices()
        promptLabel.text = promptText
        updateButtons()
        needsLayout = true
        needsDisplay = true
        onChange?()
    }

    private func stepForward() {
        guard let question else { return }
        guard !(selections[partIndex] ?? []).isEmpty else { return }
        if partIndex + 1 < parts.count {
            partIndex += 1
            rebuildChoices()
            promptLabel.text = promptText
            updateButtons()
            needsLayout = true
            needsDisplay = true
            onChange?()
            return
        }
        submitAll(for: question)
    }

    private func submitAll(for question: AgentQuestion) {
        let count = max(parts.count, 1)
        let answers = (0..<count).map { selections[$0] ?? [] }
        guard answers.allSatisfy({ !$0.isEmpty }) else { return }
        onSubmit?(question, answers)
    }

    private func rebuildChoices() {
        choiceRows.forEach { $0.removeFromSuperview() }
        guard let part = currentPart else {
            choiceRows = []
            return
        }
        let picked = selections[partIndex] ?? []
        choiceRows = part.options.indices.filter { part.values.indices.contains($0) }.map { index in
            let row = QuestionChoiceRow(
                title: part.options[index],
                keyNumber: index < 9 ? index + 1 : nil,
                picksSeveral: part.picksSeveral,
                isChosen: picked.contains(part.values[index])
            )
            row.onPress = { [weak self] in self?.toggleChoice(at: index) }
            row.onDigitKey = { [weak self] digit in self?.pickNumberKey(digit) ?? false }
            content.addSubview(row)
            return row
        }
    }

    private func syncChoiceSelection() {
        guard let part = currentPart else { return }
        let picked = selections[partIndex] ?? []
        for (index, row) in choiceRows.enumerated() where part.values.indices.contains(index) {
            row.isChosen = picked.contains(part.values[index])
        }
    }

    private func updateButtons() {
        let hasChoices = !(currentPart?.options.isEmpty ?? true)
        let footer = showsFooter
        back.isHidden = !footer || partIndex == 0
        back.isArmed = partIndex > 0
        advance.isHidden = !footer
        let isLast = partIndex + 1 >= max(parts.count, 1)
        advance.retitle(isLast ? "Send answers" : "Next")
        let picked = !(selections[partIndex] ?? []).isEmpty
        advance.isArmed = picked && (hasChoices || parts.count > 1)
    }

    private var promptText: String {
        let text = currentPart?.text ?? question?.text ?? ""
        return text.isEmpty ? CatWords.unreadableQuestion : text
    }

    private func promptHeight(for width: CGFloat) -> CGFloat {
        let words = TypeRole.body.words(promptText, MessagesInk.text)
        let measured = words.boundingRect(with: NSSize(width: max(width, 40), height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height
        return max(ceil(measured), TypeRole.body.line)
    }

    private func contentHeight(for width: CGFloat) -> CGFloat {
        let innerWidth = max(width - Opal.Space.medium * 2, 40)
        var total = promptHeight(for: innerWidth)
        if !choiceRows.isEmpty {
            total += Opal.Space.small
            for (index, row) in choiceRows.enumerated() {
                total += row.height(for: innerWidth)
                if index + 1 < choiceRows.count { total += Opal.Space.snug }
            }
        }
        return total
    }

    func visibleHeight(for width: CGFloat) -> CGFloat {
        guard question != nil, width > 0 else { return 0 }
        let headerHeight = max(dismiss.frame.height, Self.avatarBox)
        let footerHeight = showsFooter ? Opal.Space.small + advance.frame.height : 0
        let raw = Opal.Space.cozy + headerHeight + Opal.Space.small + contentHeight(for: width) + footerHeight + Opal.Space.small
        return min(raw, Self.maxVisibleHeight)
    }

    override func layout() {
        super.layout()
        guard question != nil else { return }
        let headerHeight = max(dismiss.frame.height, Self.avatarBox)
        dismiss.frame.origin = NSPoint(
            x: bounds.width - Opal.Space.medium - dismiss.frame.width,
            y: Opal.Space.cozy + (headerHeight - dismiss.frame.height) / 2
        )
        let footerHeight = showsFooter ? advance.frame.height : 0
        let footerY = bounds.height - Self.tuck - Opal.Space.small - footerHeight
        if showsFooter {
            advance.frame.origin = NSPoint(x: bounds.width - Opal.Space.medium - advance.frame.width, y: footerY)
            back.frame.origin = NSPoint(x: Opal.Space.medium, y: footerY)
        }
        let scrollTop = Opal.Space.cozy + headerHeight + Opal.Space.small
        let scrollBottom = showsFooter ? footerY - Opal.Space.small : bounds.height - Self.tuck - Opal.Space.small
        let scrollHeight = max(scrollBottom - scrollTop, 0)
        scroll.frame = NSRect(x: 0, y: scrollTop, width: bounds.width, height: scrollHeight)

        let innerWidth = max(bounds.width - Opal.Space.medium * 2, 40)
        let promptH = promptHeight(for: innerWidth)
        promptLabel.text = promptText
        promptLabel.frame = NSRect(x: Opal.Space.medium, y: 0, width: innerWidth, height: promptH)
        var y = promptH + (choiceRows.isEmpty ? 0 : Opal.Space.small)
        for row in choiceRows {
            let rowH = row.height(for: innerWidth)
            row.frame = NSRect(x: Opal.Space.medium, y: y, width: innerWidth, height: rowH)
            y += rowH + Opal.Space.snug
        }
        let docHeight = max(contentHeight(for: bounds.width), scrollHeight)
        content.frame = NSRect(x: 0, y: 0, width: bounds.width, height: docHeight)
        content.needsDisplay = true
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard question != nil else { return }
        let path = topRoundedPath(in: bounds, radius: Opal.Corner.card.rawValue)
        Ink.hex(Opal.control).setFill()
        path.fill()

        let stroke = topRoundedEdgePath(in: bounds.insetBy(dx: Opal.line / 2, dy: Opal.line / 2), radius: max(Opal.Corner.card.rawValue - Opal.line / 2, 0))
        stroke.lineWidth = Opal.line
        MessagesInk.line.setStroke()
        stroke.stroke()

        let headerHeight = max(dismiss.frame.height, Self.avatarBox)
        let avatarY = Opal.Space.cozy + (headerHeight - Self.avatarBox) / 2
        let catInset = (Self.avatarBox - Self.avatarSide) / 2
        let catRect = NSRect(x: Opal.Space.medium + catInset, y: avatarY + catInset, width: Self.avatarSide, height: Self.avatarSide)
        CatStamp.draw(CatPose(frame: .sit), jacket: jacket, in: catRect, on: self)

        let titleX = Opal.Space.medium + Self.avatarBox + Opal.Space.cozy
        let titleWidth = max(dismiss.frame.minX - titleX - Opal.Space.small, 20)
        let title = TypeRole.caption.line([
            (kittenName.isEmpty ? "Kitten" : kittenName, .label, MessagesInk.strong),
            (" is waiting on your answer", .caption, MessagesInk.soft),
        ])
        title.draw(in: NSRect(x: titleX, y: Opal.Space.cozy + (headerHeight - TypeRole.caption.line) / 2, width: titleWidth, height: TypeRole.caption.line))

        if showsFooter, parts.count > 1 {
            let progress = TypeRole.caption.words("Question \(partIndex + 1) of \(parts.count)", MessagesInk.soft)
            let size = progress.size()
            let x = ((bounds.width - size.width) / 2).rounded()
            let y = advance.frame.midY - size.height / 2
            progress.draw(at: NSPoint(x: x, y: y))
        }
    }

    private func topRoundedPath(in rect: NSRect, radius: CGFloat) -> NSBezierPath {
        let r = min(radius, rect.width / 2, rect.height)
        let path = NSBezierPath()
        path.move(to: NSPoint(x: rect.minX, y: rect.maxY))
        path.line(to: NSPoint(x: rect.minX, y: rect.minY + r))
        path.appendArc(from: NSPoint(x: rect.minX, y: rect.minY), to: NSPoint(x: rect.minX + r, y: rect.minY), radius: r)
        path.line(to: NSPoint(x: rect.maxX - r, y: rect.minY))
        path.appendArc(from: NSPoint(x: rect.maxX, y: rect.minY), to: NSPoint(x: rect.maxX, y: rect.minY + r), radius: r)
        path.line(to: NSPoint(x: rect.maxX, y: rect.maxY))
        path.close()
        return path
    }

    private func topRoundedEdgePath(in rect: NSRect, radius: CGFloat) -> NSBezierPath {
        let r = min(radius, rect.width / 2, rect.height)
        let path = NSBezierPath()
        path.move(to: NSPoint(x: rect.minX, y: rect.maxY))
        path.line(to: NSPoint(x: rect.minX, y: rect.minY + r))
        path.appendArc(from: NSPoint(x: rect.minX, y: rect.minY), to: NSPoint(x: rect.minX + r, y: rect.minY), radius: r)
        path.line(to: NSPoint(x: rect.maxX - r, y: rect.minY))
        path.appendArc(from: NSPoint(x: rect.maxX, y: rect.minY), to: NSPoint(x: rect.maxX, y: rect.minY + r), radius: r)
        path.line(to: NSPoint(x: rect.maxX, y: rect.maxY))
        return path
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        Drop.all(sender.draggingPasteboard).contains(where: \.isFile) ? .copy : []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onDrop?(Drop.all(sender.draggingPasteboard)) ?? false
    }
}

private final class QuestionPromptLabel: QuietView {
    var text = "" { didSet { if text != oldValue { needsDisplay = true } } }

    override func draw(_ dirtyRect: NSRect) {
        TypeRole.body.words(text, MessagesInk.text).draw(with: bounds, options: [.usesLineFragmentOrigin])
    }
}

final class QuestionChoiceRow: QuietView, FocusUpdating {
    private static let minHeight = Opal.Space.block + Opal.Space.tight
    private static let markSide = Opal.Space.large
    private static let keyCapSide = Opal.Space.roomy

    var onPress: (() -> Void)?
    var onDigitKey: ((Int) -> Bool)?

    let title: String
    let keyNumber: Int?
    let picksSeveral: Bool
    var isChosen: Bool {
        didSet {
            guard isChosen != oldValue else { return }
            setAccessibilityValue(isChosen ? 1 : 0)
            needsDisplay = true
        }
    }

    private var hovering = false { didSet { if hovering != oldValue { needsDisplay = true } } }
    private var pressing = false
    private let focusRing = QuietFocus.Ring()

    init(title: String, keyNumber: Int?, picksSeveral: Bool, isChosen: Bool) {
        self.title = title
        self.keyNumber = keyNumber
        self.picksSeveral = picksSeveral
        self.isChosen = isChosen
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = false
        layer?.masksToBounds = false
        focusRing.install(on: self)
        setAccessibilityElement(true)
        setAccessibilityRole(picksSeveral ? .checkBox : .radioButton)
        setAccessibilityLabel(title)
        setAccessibilityValue(isChosen ? 1 : 0)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func textWidth(for width: CGFloat) -> CGFloat {
        let trailing = keyNumber != nil ? Self.keyCapSide + Opal.Space.cozy : 0
        return max(width - Opal.Space.medium * 2 - Self.markSide - Opal.Space.cozy - trailing, 40)
    }

    func height(for width: CGFloat) -> CGFloat {
        let words = TypeRole.body.words(title, MessagesInk.text)
        let measured = words.boundingRect(with: NSSize(width: textWidth(for: width), height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height
        return max(Self.minHeight, max(ceil(measured), TypeRole.body.line) + Opal.Space.small * 2)
    }

    override var acceptsFirstResponder: Bool { QuietFocus.allows(self) }
    override var canBecomeKeyView: Bool { QuietFocus.allows(self) && !isHiddenOrHasHiddenAncestor && QuietFocus.isOpen(self) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var needsPanelToBecomeKey: Bool { false }
    override var mouseDownCanMoveWindow: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseDown(with event: NSEvent) { pressing = true }

    override func mouseUp(with event: NSEvent) {
        let wasPressing = pressing
        pressing = false
        guard wasPressing, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onPress?()
    }

    override func becomeFirstResponder() -> Bool {
        QuietFocus.took(self)
        focusRing.update(on: self, rect: bounds, corner: .group, shown: QuietFocus.shows(self), animated: true)
        return true
    }

    override func resignFirstResponder() -> Bool {
        pressing = false
        focusRing.update(on: self, rect: bounds, corner: .group, shown: false, animated: true)
        return true
    }

    func focusChanged() {
        focusRing.update(on: self, rect: bounds, corner: .group, shown: QuietFocus.shows(self), animated: true)
    }

    override func keyDown(with event: NSEvent) {
        if QuietFocus.isSpace(event) {
            if !event.isARepeat { pressing = true }
            return
        }
        if let chars = event.charactersIgnoringModifiers, chars.count == 1, let digit = Int(chars), (1...9).contains(digit),
           event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
           onDigitKey?(digit) == true {
            return
        }
        super.keyDown(with: event)
    }

    override func keyUp(with event: NSEvent) {
        guard QuietFocus.isSpace(event), pressing else { return super.keyUp(with: event) }
        pressing = false
        onPress?()
    }

    override func accessibilityPerformPress() -> Bool {
        onPress?()
        return true
    }

    override func layout() {
        super.layout()
        focusRing.update(on: self, rect: bounds, corner: .group, shown: QuietFocus.shows(self), animated: false)
    }

    override func draw(_ dirtyRect: NSRect) {
        let fill = isChosen ? Ink.hex(Opal.selected) : hovering ? Ink.hex(Opal.controlHover) : MessagesInk.raised
        let edge = isChosen ? MessagesInk.accent.withAlphaComponent(0.4) : MessagesInk.line
        Opal.surface(bounds, .group, fill: fill, edge: edge)

        let markRect = NSRect(x: Opal.Space.medium, y: (bounds.height - Self.markSide) / 2, width: Self.markSide, height: Self.markSide)
        if picksSeveral {
            if isChosen {
                Opal.surface(markRect, .tick, fill: Ink.hex(Opal.primary))
                Icon.tiny.draw("checkmark", MessagesInk.strong, in: markRect)
            } else {
                Opal.surface(markRect, .tick, fill: .clear, edge: MessagesInk.dim)
            }
        } else {
            let circle = NSBezierPath(ovalIn: markRect.insetBy(dx: Opal.line / 2, dy: Opal.line / 2))
            circle.lineWidth = isChosen ? Opal.Space.hair : Opal.line
            (isChosen ? MessagesInk.accent : MessagesInk.dim).setStroke()
            circle.stroke()
            if isChosen {
                let dotInset = Opal.Space.tight
                MessagesInk.accent.setFill()
                NSBezierPath(ovalIn: markRect.insetBy(dx: dotInset, dy: dotInset)).fill()
            }
        }

        let words = TypeRole.body.words(title, MessagesInk.text)
        let width = textWidth(for: bounds.width)
        let measured = max(ceil(words.boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height), TypeRole.body.line)
        words.draw(with: NSRect(x: markRect.maxX + Opal.Space.cozy, y: (bounds.height - measured) / 2, width: width, height: measured), options: [.usesLineFragmentOrigin])

        if let keyNumber {
            let capRect = NSRect(x: bounds.width - Opal.Space.medium - Self.keyCapSide, y: (bounds.height - Self.keyCapSide) / 2, width: Self.keyCapSide, height: Self.keyCapSide)
            Opal.surface(capRect, .control, fill: Ink.hex(Opal.control), edge: MessagesInk.line)
            let digit = TypeRole.smallCode.words("\(keyNumber)", MessagesInk.soft)
            let digitSize = digit.size()
            digit.draw(at: NSPoint(x: capRect.midX - digitSize.width / 2, y: capRect.midY - digitSize.height / 2))
        }
    }
}
