import AppKit
import ShadesContext
import ShadesCore

final class ChannelComposer: QuietView, NSTextViewDelegate {
    static let maxAttachments = ComposerAttachmentStrip.maxCount
    private static let baseMaxWidth: CGFloat = 768
    private static let baseMaxTextHeight: CGFloat = 160
    private static let cardPad = Opal.Space.medium + Opal.line
    private static let controlsGap = Opal.Space.small
    private static let controlsHeight = Opal.Space.block
    private static let bottomMargin = Opal.Space.large
    private static let topMargin = Opal.Space.small
    private static let role = TypeRole.said

    static var textScale: CGFloat {
        CGFloat(TypeRole.bodySize(at: MessagesInk.textSize)) / CGFloat(TypeRole.bodySize(at: .standard))
    }

    static func column(in width: CGFloat) -> (x: CGFloat, width: CGFloat) {
        let side = Opal.Space.large
        let available = max(width - side * 2, 0)
        let columnWidth = min(available, ceil(baseMaxWidth * textScale))
        return (floor((width - columnWidth) / 2), columnWidth)
    }

    var onSend: ((String, MessageTarget, [Drop], Bool) -> Void)?
    var onAttach: ((NSView) -> Void)?
    var onResize: (() -> Void)?
    var onEscape: (() -> Void)?
    var onMic: (() -> Void)?
    var onFinishDictation: (() -> Void)?
    var onStopListening: (() -> Void)?
    var onStopDictationAndSend: (() -> Void)?
    var onStopWorking: (() -> Void)? {
        didSet { updateActionButton() }
    }
    var onAnswerQuestion: ((AgentQuestion, [[String]]) -> Void)?
    var onDismissQuestion: ((String) -> Void)?
    var onDraftChanged: ((String, [Drop]) -> Void)?

    private(set) var target: MessageTarget?
    private var standardLabel = ""
    private var customNotice: (text: String, destructive: Bool)?
    private var mentionable: [Kitten] = []
    private var replyRecipientName = ""
    var isHeld = false {
        didSet {
            guard isHeld != oldValue else { return }
            updateNotice()
            updateActionButton()
            needsLayout = true
        }
    }
    var isWorking = false {
        didSet {
            guard isWorking != oldValue else { return }
            updateActionButton()
        }
    }
    var followUpBehavior: FollowUpBehavior = .steer {
        didSet {
            guard followUpBehavior != oldValue else { return }
            updateActionButton()
        }
    }

    let alsoSend = QuietCheckbox()
    let surface = BoxSurface()
    let textView = ComposerTextView()
    let mic = ComposerMicButton()
    let attachButton = QuietButton(CatWords.attachRecent, style: .quiet, size: .icon)
    let actionButton = QuietButton("Send", style: .filled, size: .icon)
    let attachmentStrip = ComposerAttachmentStrip()
    let noticeView = ComposerNoticeView()
    let refusedView = ComposerRefusedFilesView()
    let queueView = ComposerQueueView()
    let questionDrawer = QuestionDrawerView()

    private let scroll = OverlayScrollView()
    private(set) var attachments: [Drop] = []
    private(set) var refusedFiles: [RefusedFile] = []
    private(set) var queuedMessages: [QueuedMessage] = []
    private(set) var dismissedQuestionIDs: Set<String> = []
    private enum AfterDictation {
        case keepWords, send, sendTheOtherWay
    }

    private var afterDictation = AfterDictation.keepWords
    private var dictation: DictationDraft?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        clipsToBounds = false
        layer?.masksToBounds = false

        queueView.onSendNow = { [weak self] id in self?.sendQueuedNow(id: id) }
        queueView.onRemove = { [weak self] id in self?.removeQueued(id: id) }
        queueView.onDrop = { [weak self] in self?.attach($0) ?? false }
        addSubview(queueView)

        refusedView.onDismiss = { [weak self] in self?.clearRefusedFiles() }
        refusedView.onDrop = { [weak self] in self?.attach($0) ?? false }
        addSubview(refusedView)

        noticeView.onDrop = { [weak self] in self?.attach($0) ?? false }
        addSubview(noticeView)

        questionDrawer.onSubmit = { [weak self] question, answers in
            guard let self else { return }
            self.onAnswerQuestion?(question, answers)
        }
        questionDrawer.onDismiss = { [weak self] id in
            guard let self else { return }
            self.dismissedQuestionIDs.insert(id)
            self.questionDrawer.show(nil, kittenName: "", jacket: nil, composerHasText: false)
            self.updatePlaceholder()
            self.onDismissQuestion?(id)
            self.needsLayout = true
            self.onResize?()
        }
        questionDrawer.onChange = { [weak self] in
            guard let self else { return }
            self.updatePlaceholder()
            self.needsLayout = true
            self.onResize?()
        }
        questionDrawer.onDrop = { [weak self] in self?.attach($0) ?? false }
        addSubview(questionDrawer)

        addSubview(surface)

        attachmentStrip.onRemove = { [weak self] index in self?.removeAttachment(at: index) }
        attachmentStrip.onDrop = { [weak self] in self?.attach($0) ?? false }
        addSubview(attachmentStrip)

        textView.delegate = self
        textView.isRichText = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.insertionPointColor = MessagesInk.link
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.setAccessibilityLabel("Message")
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.drawsBackground = false
        scroll.documentView = textView
        addSubview(scroll)

        attachButton.symbol = "plus"
        attachButton.iconSizeOverride = .strip
        attachButton.isRound = true
        attachButton.opensMenu = true
        attachButton.toolTip = CatWords.attachRecent
        attachButton.onPress = { [weak self] in
            guard let self else { return }
            self.onAttach?(self.attachButton)
        }
        addSubview(attachButton)

        alsoSend.isHidden = true
        addSubview(alsoSend)

        mic.setFrameSize(NSSize(width: Self.controlsHeight, height: Self.controlsHeight))
        mic.onPress = { [weak self] in
            guard let self else { return }
            if self.mic.isLit {
                self.afterDictation = .keepWords
                (self.onFinishDictation ?? self.onStopListening)?()
            } else {
                self.onMic?()
            }
        }
        mic.onListeningChanged = { [weak self] listening in
            self?.syncDictationState(listening)
        }
        addSubview(mic)

        actionButton.symbol = "arrow.up"
        actionButton.iconSizeOverride = .small
        actionButton.isRound = true
        actionButton.setFrameSize(NSSize(width: Self.controlsHeight, height: Self.controlsHeight))
        actionButton.onPress = { [weak self] in self?.pressActionButton() }
        addSubview(actionButton)

        textView.onAttach = { [weak self] in self?.attach($0) ?? false }
        textView.onCommandReturn = { [weak self] in self?.commandReturn() }
        textView.onFocus = { [weak self] in self?.light() }
        textView.onDigitKey = { [weak self] digit in self?.handleQuestionDigit(digit) ?? false }

        registerForDraggedTypes(Drop.types)
        restyle()
        updateActionButton()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }

    private func syncDictationState(_ listening: Bool) {
        if listening { dictation = dictationSoFar }
        updateActionButton()
    }

    var dictationSoFar: DictationDraft { dictation ?? DictationDraft(typed: textView.string) }

    var sendsTheOtherWay: Bool { afterDictation == .sendTheOtherWay }

    func onlyKeepWords() { afterDictation = .keepWords }

    var typedText: String { dictation?.typed ?? textView.string }

    func streamDictation(_ text: String) {
        guard !textView.hasMarkedText() else { return }
        var draft = dictationSoFar
        let isTyping = window?.firstResponder === textView
        let caret = textView.selectedRange()
        let fromEnd = isTyping ? (textView.string as NSString).length - caret.location : 0
        let followsWords = !isTyping || caret.location >= (draft.throughHeard as NSString).length
        draft.hear(text)
        dictation = draft
        guard draft.text != textView.string else { return }
        textView.string = draft.text
        let end = (draft.text as NSString).length
        let place = followsWords ? max(end - fromEnd, 0) : min(caret.location, end)
        textView.setSelectedRange(NSRange(location: place, length: isTyping ? min(caret.length, end - place) : 0))
        if followsWords { textView.scrollRangeToVisible(textView.selectedRange()) }
        changedByDictation()
    }

    func takeDictation(adding text: String) -> String {
        if textView.hasMarkedText() { textView.unmarkText() }
        var draft = dictationSoFar
        draft.hear(text)
        clearDictationState()
        return draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func changedByDictation() {
        updateNotice()
        questionDrawer.updateComposerHasText(hasDraft)
        light()
        updateActionButton()
        onDraftChanged?(textView.string, attachments)
        onResize?()
    }

    func finishDictation(finalText: String) {
        let next = afterDictation
        afterDictation = .keepWords
        if textView.hasMarkedText() { textView.unmarkText() }
        if !finalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            streamDictation(finalText)
        }
        dictation = nil
        if next != .keepWords { send(alternate: next == .sendTheOtherWay) }
    }

    func cancelDictation() {
        let isWaitingToSend = afterDictation != .keepWords
        afterDictation = .keepWords
        guard let typed = dictation?.typed else { return }
        dictation = nil
        guard !isWaitingToSend, textView.string != typed else { return }
        textView.string = typed
        changedByDictation()
    }

    func clearDictationState() {
        afterDictation = .keepWords
        dictation = nil
    }

    private func handleQuestionDigit(_ digit: Int) -> Bool {
        guard questionDrawer.question != nil, !questionDrawer.choiceRows.isEmpty,
              !questionDrawer.currentPartTakesWords, textView.string.isEmpty
        else { return false }
        return questionDrawer.pickNumberKey(digit)
    }

    @discardableResult
    func attach(_ drops: [Drop]) -> Bool {
        guard !drops.isEmpty else { return false }
        let files = drops.filter(\.isFile)
        var refused: [RefusedFile] = drops.filter { !$0.isFile }.map {
            RefusedFile(name: $0.name, reason: "Only files, photos, and videos can be attached.")
        }
        guard let target, target.takesFiles else {
            let reason = if case .question = target { CatWords.answersTakeNoFiles } else { "This conversation can't take files." }
            refused.append(contentsOf: files.map { RefusedFile(name: $0.name, reason: reason) })
            if !refused.isEmpty { showRefusedFiles(refused) }
            return false
        }
        guard !files.isEmpty else {
            if !refused.isEmpty { showRefusedFiles(refused) }
            return false
        }
        var addedAny = false
        for drop in files where !attachments.contains(drop) {
            if let problem = drop.refusalReason {
                refused.append(RefusedFile(name: drop.name, reason: problem))
            } else if attachments.count < Self.maxAttachments {
                attachments.append(drop)
                attachmentStrip.add(drop)
                addedAny = true
            } else {
                refused.append(RefusedFile(name: drop.name, reason: "Up to \(Self.maxAttachments) files per message."))
            }
        }
        if !refused.isEmpty {
            showRefusedFiles(refused)
        } else if addedAny {
            clearRefusedFiles()
        }
        changedAttachments()
        return addedAny
    }

    private func removeAttachment(at index: Int) {
        guard attachments.indices.contains(index) else { return }
        attachments.remove(at: index)
        attachmentStrip.remove(at: index)
        changedAttachments()
    }

    private func changedAttachments() {
        light()
        updateActionButton()
        onDraftChanged?(textView.string, attachments)
        needsLayout = true
        onResize?()
    }

    func takeAttachments() -> [Drop] {
        defer {
            attachments = []
            attachmentStrip.clear()
            changedAttachments()
        }
        return attachments
    }

    func restoreAttachments(_ drops: [Drop]) {
        attachments = []
        attachmentStrip.clear()
        for drop in drops.prefix(Self.maxAttachments) where drop.isFile && !attachments.contains(drop) {
            attachments.append(drop)
            attachmentStrip.add(drop, animate: false)
        }
        light()
        updateActionButton()
        needsLayout = true
    }

    func showRefusedFiles(_ files: [RefusedFile]) {
        refusedFiles = files
        refusedView.show(files)
        needsLayout = true
        onResize?()
    }

    func clearRefusedFiles() {
        guard !refusedFiles.isEmpty else { return }
        refusedFiles = []
        refusedView.show([])
        needsLayout = true
        onResize?()
    }

    func showNotice(_ text: String?, destructive: Bool = false) {
        customNotice = text.map { ($0, destructive) }
        updateNotice()
        needsLayout = true
        onResize?()
    }

    func showQuestion(_ question: AgentQuestion?, kittenName: String, jacket: UInt32?, existingAnswers: [[String]] = []) {
        let shown = question.flatMap { dismissedQuestionIDs.contains($0.id) ? nil : $0 }
        let had = questionDrawer.question?.shown
        questionDrawer.show(shown, kittenName: kittenName, jacket: jacket, composerHasText: hasDraft, existingAnswers: existingAnswers)
        updatePlaceholder()
        updateActionButton()
        if had != shown?.shown {
            needsLayout = true
            onResize?()
        }
    }

    func clearDismissedQuestions() {
        dismissedQuestionIDs = []
    }

    func showQueuedMessages(_ items: [QueuedMessage]) {
        guard items != queuedMessages else { return }
        queuedMessages = items
        queueView.show(items)
        needsLayout = true
        onResize?()
    }

    @discardableResult
    func flushQueuedMessages() -> Bool {
        guard let target = queuedMessages.first?.target else { return false }
        let items = queuedMessages
        queuedMessages = []
        queueView.show([])
        needsLayout = true
        onResize?()
        let joined = ComposerQueueView.joined(items)
        guard !joined.text.isEmpty || !joined.attachments.isEmpty else { return false }
        let savedAlso = alsoSends
        if joined.alsoSent { alsoSends = true }
        onSend?(joined.text, target, joined.attachments, false)
        alsoSends = savedAlso
        return true
    }

    func restoreQueuedMessages(_ items: [QueuedMessage], notice: String? = nil) {
        guard !items.isEmpty else { return }
        queuedMessages = items + queuedMessages
        queueView.show(queuedMessages)
        if let notice { showNotice(notice, destructive: true) }
        needsLayout = true
        onResize?()
    }

    private func enqueueCurrent(words: String, files: [Drop], for target: MessageTarget) {
        let item = QueuedMessage(
            id: UUID().uuidString,
            text: words,
            attachments: files,
            target: target,
            alsoSent: alsoSends,
            isUpNext: queuedMessages.isEmpty
        )
        alsoSends = false
        queuedMessages.append(item)
        queueView.show(queuedMessages)
        needsLayout = true
        onResize?()
    }

    private func sendQueuedNow(id: String) {
        guard let index = queuedMessages.firstIndex(where: { $0.id == id }) else { return }
        let item = queuedMessages.remove(at: index)
        if !queuedMessages.isEmpty { queuedMessages[0].isUpNext = true }
        queueView.show(queuedMessages)
        needsLayout = true
        onResize?()
        let savedAlso = alsoSends
        alsoSends = item.alsoSent
        let steerAlternate = followUpBehavior == .queue
        onSend?(item.text, item.target, item.attachments, steerAlternate)
        alsoSends = savedAlso
    }

    private func removeQueued(id: String) {
        guard let index = queuedMessages.firstIndex(where: { $0.id == id }) else { return }
        queuedMessages.remove(at: index)
        if !queuedMessages.isEmpty { queuedMessages[0].isUpNext = true }
        queueView.show(queuedMessages)
        needsLayout = true
        onResize?()
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let accepted = target?.takesFiles == true && Drop.all(sender.draggingPasteboard).contains(where: \.isFile)
        surface.isDropTarget = accepted
        return accepted ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        surface.isDropTarget = false
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        surface.isDropTarget = false
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        surface.isDropTarget = false
        return attach(Drop.all(sender.draggingPasteboard))
    }

    func restyle() {
        textView.set(Self.role, MessagesInk.text)
        noticeView.restyle()
        alsoSend.needsDisplay = true
        attachButton.needsDisplay = true
        mic.needsDisplay = true
        actionButton.needsDisplay = true
        refusedView.needsDisplay = true
        queueView.needsDisplay = true
        questionDrawer.needsDisplay = true
        surface.needsDisplay = true
        needsLayout = true
        needsDisplay = true
        onResize?()
    }

    var alsoSends: Bool {
        get { !alsoSend.isHidden && alsoSend.isOn }
        set { alsoSend.isOn = newValue }
    }

    func show(
        _ target: MessageTarget?,
        label: String? = nil,
        alsoSendTo: String? = nil,
        mentionable: [Kitten] = [],
        replyToName: String = ""
    ) {
        let targetChanged = target != self.target
        let changed = targetChanged || (alsoSendTo == nil) != alsoSend.isHidden || replyToName != replyRecipientName
        if !attachments.isEmpty, self.target.map({ target?.goesWhere($0) != true }) ?? true { _ = takeAttachments() }
        if targetChanged { clearRefusedFiles() }
        self.target = target
        replyRecipientName = replyToName
        isHidden = target == nil
        attachButton.isHidden = target?.takesFiles != true
        alsoSend.isHidden = alsoSendTo == nil
        if let alsoSendTo { alsoSend.title = alsoSendTo }
        guard let target else { return }
        standardLabel = label ?? CatWords.target(target)
        self.mentionable = target == .router && label == nil ? mentionable : []
        updateNotice()
        updatePlaceholder()
        updateActionButton()
        if changed { needsLayout = true }
    }

    private func updateNotice() {
        let changed: Bool
        if let customNotice {
            changed = noticeView.show(customNotice.text, destructive: customNotice.destructive)
        } else if isHeld {
            changed = noticeView.show(CatWords.heldDraft, destructive: true)
        } else if let mentioned = MessageTarget.mentioned(in: textView.string, among: mentionable) {
            changed = noticeView.show(CatWords.mentioning(mentioned), destructive: false)
        } else {
            switch target {
            case .router:
                changed = noticeView.show(standardLabel, destructive: false)
            case .starting(let kitten):
                changed = noticeView.show(CatWords.target(.starting(kitten)), destructive: false)
            case .question where questionDrawer.question == nil:
                changed = noticeView.show(standardLabel, destructive: false)
            default:
                changed = noticeView.show(nil)
            }
        }
        if changed { needsLayout = true }
    }

    private func updatePlaceholder() {
        if questionDrawer.question != nil {
            textView.placeholder = "Type your answer…"
            return
        }
        guard let target else {
            textView.placeholder = ""
            return
        }
        switch target {
        case .router:
            textView.placeholder = CatWords.placeholder(.router)
        case .newThread(let kitten):
            textView.placeholder = CatWords.placeholder(.newThread(kitten))
        case .thread:
            textView.placeholder = replyRecipientName.isEmpty ? "Reply…" : "Reply to \(replyRecipientName)"
        case .starting(let kitten):
            textView.placeholder = CatWords.target(.starting(kitten))
        case .question:
            textView.placeholder = "Type your answer…"
        }
    }

    private func updateActionButton() {
        let showStop = isWorking && !hasDraft && onStopWorking != nil
        let symbol = showStop ? "stop.fill" : "arrow.up"
        let size: Icon = showStop ? .tiny : .small
        let ready = target != nil && target?.isReady == true && !isHeld
        let dictatingSendable = mic.isLit && onStopDictationAndSend != nil
        let armed = showStop ? true : (ready && (hasDraft || dictatingSendable))
        let label: String
        if showStop {
            label = "Stop"
        } else if questionDrawer.question != nil {
            label = "Send answer"
        } else if isWorking && followUpBehavior == .queue {
            label = "Queue message"
        } else {
            label = "Send"
        }
        if actionButton.symbol != symbol { actionButton.symbol = symbol }
        if actionButton.iconSizeOverride != size { actionButton.iconSizeOverride = size }
        if actionButton.isArmed != armed { actionButton.isArmed = armed }
        if actionButton.toolTip != label {
            actionButton.setAccessibilityLabel(label)
            actionButton.toolTip = label
        }
    }

    private func pressActionButton() {
        if isWorking && !hasDraft && onStopWorking != nil {
            onStopWorking?()
            return
        }
        if mic.isLit {
            finishSpeakingAndSend(alternate: false)
        } else {
            send()
        }
    }

    private func commandReturn() {
        guard mic.isLit else {
            send(alternate: true)
            return
        }
        guard target?.isReady == true, !isHeld else {
            NSSound.beep()
            return
        }
        finishSpeakingAndSend(alternate: true)
    }

    private func finishSpeakingAndSend(alternate: Bool) {
        guard let onStopDictationAndSend else {
            onStopListening?()
            if hasDraft { send(alternate: alternate) }
            return
        }
        afterDictation = alternate ? .sendTheOtherWay : .send
        onStopDictationAndSend()
    }

    private var minTextHeight: CGFloat { ceil(Self.role.line * 2) }
    private var maxTextHeight: CGFloat { ceil(Self.baseMaxTextHeight * Self.textScale) }

    private var textHeight: CGFloat {
        if textView.string.isEmpty { return minTextHeight }
        guard let manager = textView.layoutManager, let container = textView.textContainer else { return minTextHeight }
        manager.ensureLayout(for: container)
        let used = ceil(manager.usedRect(for: container).height)
        return min(max(minTextHeight, used), maxTextHeight)
    }

    private func cardHeight(for textH: CGFloat) -> CGFloat {
        let strip = attachmentStrip.tiles.isEmpty ? 0 : attachmentStrip.preferredHeight + Opal.Space.small
        return Self.cardPad + strip + textH + Self.controlsGap + Self.controlsHeight + Self.cardPad
    }

    private var cardHeight: CGFloat {
        cardHeight(for: textHeight)
    }

    var height: CGFloat {
        guard target != nil else { return 0 }
        let colWidth = Self.column(in: max(bounds.width, Opal.Space.block * 10)).width
        var total = Self.topMargin
        if !queueView.items.isEmpty {
            total += queueView.height(for: colWidth) + Opal.Space.small
        }
        if !refusedView.files.isEmpty {
            total += refusedView.height(for: colWidth) + Opal.Space.small
        }
        if noticeView.text != nil {
            total += noticeView.height(for: colWidth) + Opal.Space.small
        }
        if questionDrawer.question != nil {
            let drawerWidth = max(colWidth - QuestionDrawerView.sideInset * 2, Opal.Space.block * 4)
            total += questionDrawer.visibleHeight(for: drawerWidth)
        }
        total += cardHeight + Self.bottomMargin
        return total
    }

    override func layout() {
        super.layout()
        guard target != nil else { return }
        let col = Self.column(in: bounds.width)
        var y = Self.topMargin

        if !queueView.items.isEmpty {
            let queueHeight = queueView.height(for: col.width)
            queueView.frame = NSRect(x: col.x, y: y, width: col.width, height: queueHeight)
            y += queueHeight + Opal.Space.small
        }

        if !refusedView.files.isEmpty {
            let refusedHeight = refusedView.height(for: col.width)
            refusedView.frame = NSRect(x: col.x, y: y, width: col.width, height: refusedHeight)
            y += refusedHeight + Opal.Space.small
        }

        if noticeView.text != nil {
            let noticeHeight = noticeView.height(for: col.width)
            noticeView.frame = NSRect(x: col.x - NSTextField.sidePad, y: y, width: col.width + NSTextField.sidePad * 2, height: noticeHeight)
            y += noticeHeight + Opal.Space.small
        }

        if questionDrawer.question != nil {
            let drawerWidth = max(col.width - QuestionDrawerView.sideInset * 2, Opal.Space.block * 4)
            let visibleHeight = questionDrawer.visibleHeight(for: drawerWidth)
            questionDrawer.frame = NSRect(
                x: col.x + QuestionDrawerView.sideInset,
                y: y,
                width: drawerWidth,
                height: visibleHeight + QuestionDrawerView.tuck
            )
            y += visibleHeight
        }

        let textH = textHeight
        let cardRect = NSRect(x: col.x, y: y, width: col.width, height: cardHeight(for: textH))
        if surface.frame != cardRect { surface.frame = cardRect }

        let innerX = cardRect.minX + Self.cardPad
        let innerWidth = max(cardRect.width - Self.cardPad * 2, 0)
        var innerY = cardRect.minY + Self.cardPad

        if !attachmentStrip.tiles.isEmpty {
            let stripRect = NSRect(x: innerX, y: innerY, width: innerWidth, height: attachmentStrip.preferredHeight)
            if attachmentStrip.frame != stripRect { attachmentStrip.frame = stripRect }
            innerY += attachmentStrip.preferredHeight + Opal.Space.small
        }

        let scrollRect = NSRect(x: innerX, y: innerY, width: innerWidth, height: textH)
        if scroll.frame != scrollRect { scroll.frame = scrollRect }
        let nextMin = NSSize(width: innerWidth, height: 0)
        if textView.minSize != nextMin { textView.minSize = nextMin }
        let nextMax = NSSize(width: innerWidth, height: .greatestFiniteMagnitude)
        if textView.maxSize != nextMax { textView.maxSize = nextMax }
        if abs(textView.frame.width - innerWidth) > Opal.line {
            textView.setFrameSize(NSSize(width: innerWidth, height: max(textView.frame.height, textH)))
        }

        let controlsY = scroll.frame.maxY + Self.controlsGap
        let side = Self.controlsHeight
        if !attachButton.isHidden {
            let attachRect = NSRect(x: innerX, y: controlsY, width: side, height: side)
            if attachButton.frame != attachRect { attachButton.frame = attachRect }
        }
        let actionRect = NSRect(x: cardRect.maxX - Self.cardPad - side, y: controlsY, width: side, height: side)
        if actionButton.frame != actionRect { actionButton.frame = actionRect }
        let micRect = NSRect(x: actionButton.frame.minX - Opal.Space.tight - side, y: controlsY, width: side, height: side)
        if mic.frame != micRect { mic.frame = micRect }

        if !alsoSend.isHidden {
            alsoSend.sizeToFit()
            let leftEdge = attachButton.isHidden ? innerX - QuietCheckbox.inset : attachButton.frame.maxX + Opal.Space.small - QuietCheckbox.inset
            let maxCheckboxWidth = max(mic.frame.minX - Opal.Space.small - leftEdge, 0)
            alsoSend.frame = NSRect(
                x: leftEdge,
                y: controlsY + (side - alsoSend.frame.height) / 2,
                width: min(alsoSend.frame.width, maxCheckboxWidth),
                height: alsoSend.frame.height
            )
        }

        light()
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if surface.frame.contains(point) {
            window?.makeFirstResponder(textView)
            return
        }
        super.mouseDown(with: event)
    }

    private func light() {
        let hasContent = !textView.string.isEmpty || !attachments.isEmpty
        surface.isLit = window?.isKeyWindow == true && window?.firstResponder === textView && hasContent
    }

    override func viewDidHide() {
        super.viewDidHide()
        guard mic.isLit || dictation != nil else { return }
        clearDictationState()
        onStopListening?()
    }

    func textDidChange(_ notification: Notification) {
        dictation?.edited(to: textView.string)
        customNotice = nil
        updateNotice()
        questionDrawer.updateComposerHasText(hasDraft)
        light()
        updateActionButton()
        onDraftChanged?(textView.string, attachments)
        onResize?()
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            guard !textView.hasMarkedText() else { return false }
            guard InputPanel.returnSends(NSApp.currentEvent?.modifierFlags ?? []) else { return false }
            if mic.isLit {
                afterDictation = .keepWords
                (onFinishDictation ?? onStopListening)?()
                return true
            }
            send()
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            if mic.isLit {
                afterDictation = .keepWords
                onStopListening?()
            } else {
                onEscape?()
            }
            return true
        default:
            return false
        }
    }

    func send(_ text: String) {
        textView.string = text
        send()
    }

    var hasDraft: Bool { textView.string.contains { !$0.isWhitespace } || !attachments.isEmpty }

    func showDraft(
        _ text: String, attachments drops: [Drop] = [], for target: MessageTarget? = nil, hearing said: DictationDraft? = nil
    ) {
        clearDictationState()
        dictation = said
        if let target {
            clearRefusedFiles()
            self.target = target
        }
        textView.string = said?.text ?? text
        textView.undoManager?.removeAllActions()
        restoreAttachments(drops)
        customNotice = nil
        updateNotice()
        questionDrawer.updateComposerHasText(hasDraft)
        light()
        updateActionButton()
        needsLayout = true
    }

    func answerDrawer(with words: String) -> Bool {
        guard questionDrawer.answerCurrentPart(with: words) else { return false }
        textView.string = ""
        questionDrawer.updateComposerHasText(false)
        light()
        updateActionButton()
        onDraftChanged?("", attachments)
        onResize?()
        return true
    }

    private func send(alternate: Bool = false) {
        guard afterDictation == .keepWords else { return }
        guard dictation == nil else {
            afterDictation = alternate ? .sendTheOtherWay : .send
            return
        }
        let words = textView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let target, !words.isEmpty || !attachments.isEmpty, target.isReady, !isHeld else {
            NSSound.beep()
            return
        }
        clearDictationState()
        let keepFocus = window?.firstResponder === textView || window?.firstResponder === actionButton
        let targetingQuestion: Bool = if case .question = target { true } else { false }
        if questionDrawer.question != nil, !words.isEmpty, questionDrawer.currentPartTakesWords || targetingQuestion {
            if answerDrawer(with: words) {
                if keepFocus { window?.makeFirstResponder(textView) }
            } else {
                NSSound.beep()
            }
            return
        }
        textView.string = ""
        customNotice = nil
        updateNotice()
        light()
        let files = takeAttachments()
        updateActionButton()
        onResize?()
        deliver(words, with: files, to: target, alternate: alternate)
        if keepFocus { window?.makeFirstResponder(textView) }
    }

    func deliver(_ words: String, with files: [Drop], to target: MessageTarget, alternate: Bool) {
        if case .thread = target, isWorking, (alternate ? followUpBehavior.other : followUpBehavior) == .queue {
            enqueueCurrent(words: words, files: files, for: target)
        } else {
            onSend?(words, target, files, alternate)
        }
    }
}

final class ComposerTextView: PlaceholderTextView {
    var onAttach: (([Drop]) -> Bool)?
    var onFocus: (() -> Void)?
    var onCommandReturn: (() -> Void)?
    var onDigitKey: ((Int) -> Bool)?
    private var keyObservers: [NSObjectProtocol] = []
    private var focus: NSKeyValueObservation?

    override func keyDown(with event: NSEvent) {
        let held = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if held == .command, [36, 76].contains(event.keyCode), !hasMarkedText() {
            onCommandReturn?()
            return
        }
        if held.isEmpty, !hasMarkedText(),
           let chars = event.charactersIgnoringModifiers, chars.count == 1,
           let digit = Int(chars), (1...9).contains(digit),
           onDigitKey?(digit) == true {
            return
        }
        super.keyDown(with: event)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        keyObservers.forEach(NotificationCenter.default.removeObserver)
        focus = window?.observe(\.firstResponder) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.onFocus?() }
        }
        guard let window else { return keyObservers = [] }
        keyObservers = [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification].map { name in
            NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.onFocus?() }
            }
        }
    }

    override func paste(_ sender: Any?) {
        let pasteboard = NSPasteboard.general
        let hasFile = pasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        if hasFile || pasteboard.string(forType: .string) == nil, onAttach?(Drop.all(pasteboard)) == true { return }
        super.paste(sender)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard Drop.all(sender.draggingPasteboard).contains(where: \.isFile) else { return super.draggingEntered(sender) }
        return .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let drops = Drop.all(sender.draggingPasteboard)
        guard drops.contains(where: \.isFile) else { return super.performDragOperation(sender) }
        return onAttach?(drops) ?? false
    }
}

final class ComposerMicButton: QuietView, FocusUpdating {
    var onPress: (() -> Void)?
    var onListeningChanged: ((Bool) -> Void)?
    private(set) var isLit = false
    private(set) var symbol = "mic"

    private let surface = CALayer()
    private let pulse = CAShapeLayer()
    private let focusRing = QuietFocus.Ring()
    private var hovering = false { didSet { if hovering != oldValue { updateSurface(animated: true) } } }
    private var pressing = false {
        didSet {
            guard pressing != oldValue else { return }
            Motion.give(self, pressing)
        }
    }
    private lazy var loop = MotionLoop(
        on: self,
        start: { [weak self] _ in self?.startPulse() },
        stop: { [weak self] _ in self?.stopPulse() }
    )

    var isPulsing: Bool { loop.isRunning }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        clipsToBounds = false
        layer?.masksToBounds = false
        pulse.fillColor = nil
        pulse.lineWidth = Opal.Space.hair
        pulse.opacity = 0
        layer?.addSublayer(pulse)
        layer?.addSublayer(surface)
        focusRing.install(on: self)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(CatWords.speak)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func showListening(_ listening: Bool) {
        guard listening != isLit else { return }
        isLit = listening
        symbol = listening ? "stop.fill" : "mic"
        setAccessibilityLabel(listening ? CatWords.doneSpeaking : CatWords.speak)
        loop.isWanted = listening
        updateSurface(animated: true)
        updatePulseAppearance()
        needsDisplay = true
        onListeningChanged?(listening)
    }

    override var acceptsFirstResponder: Bool { QuietFocus.allows(self) }
    override var canBecomeKeyView: Bool { QuietFocus.allows(self) && !isHiddenOrHasHiddenAncestor && QuietFocus.isOpen(self) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var needsPanelToBecomeKey: Bool { false }
    override var mouseDownCanMoveWindow: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden else { return nil }
        return bounds.contains(convert(point, from: superview)) ? self : nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        loop.check()
    }

    override func viewDidHide() {
        super.viewDidHide()
        loop.check()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        loop.check()
    }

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
        focusRing.update(on: self, rect: bounds, corner: nil, shown: QuietFocus.shows(self), animated: true)
        return true
    }

    override func resignFirstResponder() -> Bool {
        pressing = false
        focusRing.update(on: self, rect: bounds, corner: nil, shown: false, animated: true)
        return true
    }

    func focusChanged() {
        focusRing.update(on: self, rect: bounds, corner: nil, shown: QuietFocus.shows(self), animated: true)
    }

    override func keyDown(with event: NSEvent) {
        guard QuietFocus.isSpace(event) else { return super.keyDown(with: event) }
        if !event.isARepeat { pressing = true }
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
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        surface.frame = bounds
        Opal.roundCapsule(surface, height: bounds.height)
        pulse.frame = bounds
        pulse.path = NSBezierPath(ovalIn: bounds.insetBy(dx: -Opal.Space.hair, dy: -Opal.Space.hair)).cgPath
        CATransaction.commit()
        updateSurface(animated: false)
        updatePulseAppearance()
        focusRing.update(on: self, rect: bounds, corner: nil, shown: QuietFocus.shows(self), animated: false)
    }

    override func draw(_ dirtyRect: NSRect) {
        let icon: Icon = isLit ? .tiny : .standard
        let ink = isLit ? MessagesInk.link : hovering ? MessagesInk.text : MessagesInk.soft
        icon.draw(symbol, ink, in: bounds)
    }

    private func updateSurface(animated: Bool) {
        let fill: NSColor? = isLit ? Ink.hex(hovering ? Opal.controlHover : Opal.control) : (hovering ? Ink.hex(Opal.control) : nil)
        if animated {
            Motion.change(surface, .change, .fill(fill))
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            surface.backgroundColor = (fill ?? .clear).cgColor
            CATransaction.commit()
        }
        needsDisplay = true
    }

    private func updatePulseAppearance() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pulse.strokeColor = MessagesInk.accent.withAlphaComponent(0.35).cgColor
        if !isLit {
            pulse.removeAnimation(forKey: "pulse")
            pulse.opacity = 0
        } else if Motion.isReduced || !loop.isRunning {
            pulse.removeAnimation(forKey: "pulse")
            pulse.opacity = 0.6
        }
        CATransaction.commit()
    }

    private func startPulse() {
        let anim = Motion.travel("opacity", from: 0.85, to: 0.15, every: 1.6)
        anim.autoreverses = true
        pulse.opacity = 0.85
        pulse.add(anim, forKey: "pulse")
    }

    private func stopPulse() {
        pulse.removeAnimation(forKey: "pulse")
        pulse.opacity = isLit ? 0.6 : 0
    }
}
