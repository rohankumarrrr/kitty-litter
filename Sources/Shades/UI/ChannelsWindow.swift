import AppKit
import ShadesContext
import ShadesCore

class ChannelsMainWindow: NSWindow {
    init() {
        super.init(
            contentRect: NSRect(origin: .zero, size: ChannelsWindow.size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: true
        )
        collectionBehavior = [.primary, .managed, .participatesInCycle, .fullScreenPrimary]
        tabbingMode = .disallowed
        ChannelsWindow.setUp(self)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        Motion.during(event) { messagesShortcut(event) || super.performKeyEquivalent(with: event) }
    }

    override func sendEvent(_ event: NSEvent) {
        Motion.during(event) {
            if !takesMessagesKey(event) { super.sendEvent(event) }
        }
    }

    override func selectNextKeyView(_ sender: Any?) {
        if let control = fieldEditorControl {
            selectKeyView(following: control)
            return
        }
        super.selectNextKeyView(sender)
    }

    override func selectPreviousKeyView(_ sender: Any?) {
        if let control = fieldEditorControl {
            selectKeyView(preceding: control)
            return
        }
        super.selectPreviousKeyView(sender)
    }
}

class ChannelsPanel: NSPanel {
    init() {
        super.init(
            contentRect: NSRect(origin: .zero, size: ChannelsWindow.size),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        hidesOnDeactivate = false
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        becomesKeyOnlyIfNeeded = true
        ChannelsWindow.setUp(self)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        Motion.during(event) { QuietPanel.performEdit(event, from: self) || messagesShortcut(event) || super.performKeyEquivalent(with: event) }
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            orderFrontRegardless()
            if !isKeyWindow { makeKey() }
        }
        Motion.during(event) {
            if !takesMessagesKey(event) { super.sendEvent(event) }
        }
    }

    override func selectNextKeyView(_ sender: Any?) {
        if let control = fieldEditorControl {
            selectKeyView(following: control)
            return
        }
        super.selectNextKeyView(sender)
    }

    override func selectPreviousKeyView(_ sender: Any?) {
        if let control = fieldEditorControl {
            selectKeyView(preceding: control)
            return
        }
        super.selectPreviousKeyView(sender)
    }
}

extension NSWindow {
    fileprivate var fieldEditorControl: NSView? {
        guard let text = firstResponder as? NSTextView, text.isFieldEditor else { return nil }
        return text.delegate as? NSView
    }
    @discardableResult
    func handle(_ shortcut: MessagesShortcut) -> Bool {
        guard isKeyWindow, let view = contentView as? ChannelsView else { return false }
        return Motion.byKey { view.perform(shortcut) }
    }

    // Outside the repo: AppKit hands keys without ⌘ straight to whatever has the keyboard.
    fileprivate func takesMessagesKey(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown else { return false }
        if !event.modifierFlags.contains(.command), handleDecisionNumberKey(event) { return true }
        return !event.modifierFlags.contains(.command) && (messagesShortcut(event) || movesOn(event))
    }

    private func handleDecisionNumberKey(_ event: NSEvent) -> Bool {
        guard !(firstResponder is NSTextView),
              event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
              let chars = event.charactersIgnoringModifiers, chars.count == 1,
              let digit = Int(chars), (1...9).contains(digit),
              let view = contentView as? ChannelsView
        else { return false }
        return view.pickNewestDecisionKey(digit)
    }

    fileprivate func messagesShortcut(_ event: NSEvent) -> Bool {
        guard let shortcut = MessagesShortcut(keyCode: event.keyCode, characters: event.charactersIgnoringModifiers, modifiers: event.modifierFlags) else { return false }
        if let text = firstResponder as? NSTextView, text.isEditable, shortcut == .escape || (shortcut.movesInText && !text.string.isEmpty) {
            return false
        }
        return handle(shortcut)
    }

    // Outside the repo: AppKit's ⌃Tab moves out of a text view, but anywhere else here it leaves no window with the keyboard.
    private func movesOn(_ event: NSEvent) -> Bool {
        guard event.keyCode == 48, event.modifierFlags.contains(.control), !(firstResponder is NSTextView) else { return false }
        if event.modifierFlags.contains(.shift) { selectPreviousKeyView(nil) } else { selectNextKeyView(nil) }
        return true
    }
}

final class ChannelsView: QuietView {
    static let threadWidths: ClosedRange<CGFloat> = 320...460
    static let narrowestPlace: CGFloat = 360
    static let sidebarWidths: ClosedRange<CGFloat> = 236...480
    static let defaultSidebarWidth: CGFloat = 360
    static let narrowBreakpoint: CGFloat = 768
    static let sheetWidth: CGFloat = 288
    static var collapsedPanelLeft: CGFloat { Opal.Space.small + SectionStrip.width + Opal.Space.large }
    static let topWindowClearance = Opal.Space.block + Opal.Space.small
    static let historyKept = 50
    static let routinesSectionID = "routines"

    let sidebarHost = PageDocumentView()
    let strip = SectionStrip()
    let kittensPanel = KittensPanel()
    let threadsPanel = ThreadsPanel()
    let banners = WindowBanners()
    let activityPage = ActivityPageView()
    let pane = ChannelPane(role: .place)
    let kittenPage = KittenPageView()
    let routinesPage = RoutinesPageView()
    let shadesPage = ShadesChannelView()
    let threadPane = ChannelPane(role: .thread)
    private(set) var answerDialog: AnswerDialogView?
    let sidebarEdge = ResizeEdge()
    let threadEdge = ResizeEdge()
    let sheetScrim = OpalOverlayScrim()
    let sheetCard = SheetSidebarCard()
    private let panelBackdrop = PanelBackdrop()
    private let threadDivider = ThreadDivider()
    private let topDragArea = WindowDragView()
    private let panelEdge = PanelEdge()
    let jumpBox = JumpBoxView()
    let cheatsheet = CheatsheetView()
    let backlogSheet = BacklogSheet()
    let inWindowSettings = InWindowSettingsController()

    private(set) var customSidebar: NSView?
    private var customSidebarHidesStrip = false
    private(set) var customPage: NSView?

    private(set) var selection: ChannelSelection = .activity
    private(set) var activeSection: AppSection = .activity
    private var lastPanelSection: AppSection = .kittens
    private(set) var activeCustomSection: String?
    private(set) var isSheetOpen = false
    private var kittensDirty = true
    private var threadsDirty = true
    private var wasNarrow = false
    private var isDraggingEdge = false

    private(set) var book: ChannelBook?
    var readPriorities: ([Kitten]) -> Priorities = { _ in Priorities() }
    private(set) var priorities = Priorities()
    var history: [ChannelSelection] = [.activity]
    var historyIndex = 0
    var isTravelling = false
    var onCloseWindow: (() -> Void)?
    var onUnhandledEscape: (() -> Bool)?
    var onSettings: (() -> Void)?
    var onSelectCustomSection: ((String) -> Void)?
    var onSeen: ((ChannelSelection) -> Void)?
    private(set) var keptUnread: Set<String> = []
    var chosenThreadWidth: CGFloat? {
        didSet {
            guard chosenThreadWidth != oldValue else { return }
            if !isDraggingEdge { needsLayout = true }
            onChooseThreadWidth?(chosenThreadWidth)
        }
    }
    var onChooseThreadWidth: ((CGFloat?) -> Void)?
    var chosenSidebarWidth: CGFloat? {
        didSet {
            guard chosenSidebarWidth != oldValue else { return }
            if !isDraggingEdge { needsLayout = true }
            onChooseSidebarWidth?(chosenSidebarWidth)
        }
    }
    var onChooseSidebarWidth: ((CGFloat?) -> Void)?
    var isSidebarHidden = false {
        didSet {
            guard isSidebarHidden != oldValue else { return }
            if isSidebarHidden, let responder = window?.firstResponder as? NSView,
               responder.isDescendant(of: kittensPanel) || responder.isDescendant(of: threadsPanel) {
                window?.makeFirstResponder(nil)
            }
            updateChrome()
            if !isDraggingEdge { needsLayout = true }
            onHideSidebar?(isSidebarHidden)
        }
    }
    var onHideSidebar: ((Bool) -> Void)?
    var onOpenThread: ((String) -> Void)? {
        didSet {
            panes.forEach { $0.onOpenThread = onOpenThread }
            kittenPage.onOpenInT3 = onOpenThread
            shadesPage.onOpenInT3 = onOpenThread
        }
    }
    var onCopy: ((String) -> Void)? { didSet { panes.forEach { $0.onCopy = onCopy } } }
    var onAction: ((MessagesAction) -> Void)? {
        didSet {
            panes.forEach { $0.onAction = onAction }
            kittenPage.onAction = onAction
            shadesPage.onAction = onAction
        }
    }
    var onOpenLink: ((URL) -> Void)? { didSet { panes.forEach { $0.onOpenLink = onOpenLink } } }
    var onShowOnPhone: ((String) -> Void)? { didSet { panes.forEach { $0.onShowOnPhone = onShowOnPhone } } }
    var onAttach: ((ChannelComposer, NSView) -> Void)? {
        didSet {
            panes.forEach { $0.onAttach = onAttach }
            kittenPage.onAttach = onAttach
            shadesPage.onAttach = onAttach
        }
    }
    var onMic: (() -> Void)?
    var onFinishDictation: (() -> Void)?
    var onStopListening: (() -> Void)?
    var onStopDictationAndSend: (() -> Void)?
    var micTip = "" {
        didSet {
            panes.forEach { $0.composer.mic.toolTip = micTip }
            kittenPage.composer.mic.toolTip = micTip
            shadesPage.composer.mic.toolTip = micTip
        }
    }
    var draftStore: DraftStore? {
        didSet {
            panes.forEach { $0.draftStore = draftStore }
            kittenPage.draftStore = draftStore
            shadesPage.draftStore = draftStore
        }
    }

    private var panes: [ChannelPane] { [pane, threadPane] }
    private var speechTargets: [any SpeechComposerTarget] { [threadPane, shadesPage, kittenPage, pane] }

    var isNarrow: Bool { bounds.width < Self.narrowBreakpoint }

    var isPanelShown: Bool {
        if customSidebar != nil { return !isNarrow }
        return !isNarrow && !isSidebarHidden && activeSection.hasPanel && activeCustomSection == nil
    }

    var isAccountMenuOpen: Bool { strip.openAccountMenu != nil }

    var activeComposer: ChannelComposer? {
        if !threadPane.isHidden { return threadPane.composer }
        if !shadesPage.isHidden { return shadesPage.composer }
        if !kittenPage.isHidden { return kittenPage.composer }
        if !pane.isHidden { return pane.composer }
        return nil
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = MessagesInk.sidebar.cgColor
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        addSubview(sidebarHost)
        sidebarHost.addSubview(strip)
        sidebarHost.addSubview(kittensPanel)
        sidebarHost.addSubview(threadsPanel)
        kittensPanel.isHidden = true
        threadsPanel.isHidden = true

        addSubview(panelBackdrop)
        addSubview(topDragArea)
        addSubview(banners)
        addSubview(activityPage)
        addSubview(pane)
        addSubview(kittenPage)
        addSubview(shadesPage)
        addSubview(threadPane)
        addSubview(threadDivider)
        addSubview(threadEdge)
        addSubview(panelEdge)
        addSubview(sidebarEdge)

        sheetScrim.fillColor = MessagesInk.sidebar.withAlphaComponent(0.55)
        sheetScrim.isHidden = true
        sheetScrim.onDismiss = { [weak self] in self?.setSheetOpen(false) }
        sheetCard.isHidden = true
        sheetScrim.addSubview(sheetCard)
        addSubview(sheetScrim)

        kittenPage.isHidden = true
        shadesPage.isHidden = true
        threadPane.isHidden = true
        threadDivider.isHidden = true
        threadEdge.isHidden = true
        sidebarEdge.onDrag = { [weak self] x in self?.dragSidebarEdge(to: x) }
        sidebarEdge.onClick = { [weak self] in self?.toggleSidebar() }
        sidebarEdge.onResizing = { [weak self] in self?.isResizing = $0 }
        threadEdge.onDrag = { [weak self] x in self?.dragThreadEdge(to: x) }
        threadEdge.onResizing = { [weak self] in self?.isResizing = $0 }
        threadPane.parts = pane.parts

        jumpBox.isHidden = true
        cheatsheet.isHidden = true
        addSubview(jumpBox)
        addSubview(cheatsheet)
        backlogSheet.isHidden = true
        addSubview(backlogSheet)

        strip.menuHost = self
        kittensPanel.menuHost = self
        threadsPanel.menuHost = self
        kittenPage.menuHost = self
        activityPage.menuHost = self
        shadesPage.menuHost = self

        wireStrip()
        wirePanels()
        wireBanners()
        wireKittenPage()
        wireRoutinesPage()
        wireActivityPage()
        wireInWindowSettings()
        wireShadesPage()

        backlogSheet.onClose = { [weak self] in self.map { Motion.hide($0.backlogSheet, .appearing) } }
        pane.onBacklog = { [weak self] in self?.showBacklog(of: $0) }
        pane.onShowSidebar = { [weak self] in self?.showSidebarFromHeader() }
        threadPane.onShowSidebar = { [weak self] in self?.showSidebarFromHeader() }
        jumpBox.onOpen = { [weak self] in self?.jumped(to: $0) }
        jumpBox.onClose = { [weak self] in self?.closeJump() }
        jumpBox.onFind = { [weak self] in self?.onAction?(.find($0)) }
        cheatsheet.onClose = { [weak self] in self.map { Motion.hide($0.cheatsheet, .appearing) } }

        for pane in panes {
            pane.onSelect = { [weak self] in self?.select($0) }
            pane.onOpen = { [weak self] thread, place, typing, report in self?.open(thread: thread, from: place, typing: typing, replyingTo: report) }
            pane.onClose = { [weak self] in self?.closeThread() }
            pane.onMarkUnread = { [weak self] thread, message in self?.markUnread(thread, from: message) }
            pane.onMarkRead = { [weak self] in self?.markRead($0) }
            pane.composer.onEscape = { [weak self] in self?.perform(.escape) }
            pane.composer.onMic = { [weak self, weak pane] in
                pane?.focusComposer()
                self?.onMic?()
            }
            pane.composer.onFinishDictation = { [weak self] in self?.onFinishDictation?() }
            pane.composer.onStopListening = { [weak self] in self?.onStopListening?() }
            pane.composer.onStopDictationAndSend = { [weak self] in self?.onStopDictationAndSend?() }
        }
        registerForDraggedTypes(Drop.types)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func wireKittenPage() {
        kittenPage.onOpenThread = { [weak self] threadID, home in
            self?.open(thread: threadID, from: .channel(home))
        }
        kittenPage.onOpenNewThread = { [weak self] topic, place, typing in
            self?.threadPane.noteUserSend()
            self?.open(thread: topic, from: place, typing: typing)
        }
        kittenPage.onTogglePin = { [weak self] id in self?.onAction?(.togglePin(id)) }
        kittenPage.onMarkThreadRead = { [weak self] id in self?.markRead([id]) }
        kittenPage.onMarkThreadUnread = { [weak self] id in self?.markThreadUnread(id) }
        kittenPage.onMarkAllRead = { [weak self] in self?.markAllRead() }
        kittenPage.onIssues = { [weak self] in self?.select(.activity) }
        kittenPage.onBacklog = { [weak self] in self?.showBacklog(of: $0) }
        kittenPage.onAllRoutines = { [weak self] in self?.selectCustomSection(Self.routinesSectionID) }
        kittenPage.onShowSidebar = { [weak self] in self?.showSidebarFromHeader() }
        kittenPage.onMic = { [weak self] in self?.onMic?() }
        kittenPage.onFinishDictation = { [weak self] in self?.onFinishDictation?() }
        kittenPage.onStopListening = { [weak self] in self?.onStopListening?() }
        kittenPage.onStopDictationAndSend = { [weak self] in self?.onStopDictationAndSend?() }
        kittenPage.onEscape = { [weak self] in self?.perform(.escape) }
    }

    private func wireRoutinesPage() {
        strip.extraSections = [
            SectionStrip.CustomSection(
                id: Self.routinesSectionID,
                title: CatWords.routinesTitle,
                symbol: "clock.arrow.circlepath"
            ),
        ]
        routinesPage.onOpenThread = { [weak self] threadID, home in
            guard let self else { return }
            if let home {
                self.open(thread: threadID, from: .channel(home))
            } else if let found = self.book?.home(ofThread: threadID) {
                self.open(thread: threadID, from: .channel(found))
            } else {
                self.onOpenThread?(threadID)
            }
        }
        routinesPage.onAction = { [weak self] action in
            self?.onAction?(action)
        }
        routinesPage.onShowSidebar = { [weak self] in
            self?.showSidebarFromHeader()
        }
    }

    private func wireActivityPage() {
        activityPage.onOpen = { [weak self] thread, place, typing, report in
            self?.open(thread: thread, from: place, typing: typing, replyingTo: report)
        }
        activityPage.onOpenInT3 = { [weak self] id in self?.onOpenThread?(id) }
        activityPage.onAction = { [weak self] action in self?.onAction?(action) }
        activityPage.onShowSidebar = { [weak self] in self?.showSidebarFromHeader() }
        activityPage.onAnswerQuestion = { [weak self] question in self?.presentAnswerDialog(for: question) }
        activityPage.onAnswerChoice = { [weak self] entry in self?.presentChoiceDialog(for: entry) }
        activityPage.inProgressRowActions = { [weak self] thread, _ in
            guard let self, let book = self.book else { return [] }
            if book.canStop(thread: thread.id) {
                return [ActivityRowAction(title: CatWords.stop, style: .outlined) { [weak self] in
                    self?.onAction?(.stopThread(thread.id))
                }]
            }
            if book.canCarryOn(thread, at: self.activityPage.now()) {
                return [ActivityRowAction(title: CatWords.carryOn, style: .outlined) { [weak self] in
                    self?.onAction?(.carryOn(thread.id))
                }]
            }
            return []
        }
        activityPage.inProgressHeaderAction = { [weak self] book in
            guard let self else { return nil }
            let eligible = book.carryOnAllEligible(at: self.activityPage.now())
            guard eligible.count >= 2 else { return nil }
            let ids = eligible.map(\.id)
            return (title: CatWords.carryOnAll(ids.count), run: { [weak self] in
                self?.onAction?(.carryOnAll(ids))
            })
        }
        activityPage.ideasProvider = { [weak self] book in
            self?.ideaGroups(in: book) ?? []
        }
    }

    private func ideaGroups(in book: ChannelBook) -> [ActivityIdeaGroup] {
        guard !book.waiting.ideas.isEmpty else { return [] }
        let now = activityPage.now()
        let kittenOrder = Dictionary(uniqueKeysWithValues: book.statuses.enumerated().map { ($0.element.kitten.id, $0.offset) })
        var order: [String] = []
        var grouped: [String: (name: String, jacket: UInt32?, entries: [IdeaEntry])] = [:]
        for entry in book.waiting.ideas {
            let kitten = entry.kittenID.flatMap { book.kitten($0) }
                ?? book.listed[entry.threadID].flatMap { KittenBoard.owner(of: $0, among: book.statuses.map(\.kitten)) }
            let key = kitten?.id ?? "shades"
            if grouped[key] == nil {
                order.append(key)
                let jacket: UInt32? = kitten.flatMap { ChannelSpeakerLook.color(of: $0) }
                grouped[key] = (name: kitten?.name ?? CatWords.shades, jacket: jacket, entries: [])
            }
            grouped[key]?.entries.append(entry)
        }
        order.sort { lhs, rhs in
            let leftRank = kittenOrder[lhs] ?? Int.max
            let rightRank = kittenOrder[rhs] ?? Int.max
            if leftRank != rightRank { return leftRank < rightRank }
            return lhs < rhs
        }
        return order.compactMap { key in
            guard let group = grouped[key] else { return nil }
            let sorted = group.entries.sorted { ($0.at, $0.id) > ($1.at, $1.id) }
            let items = sorted.map { entry -> ActivityIdeaItem in
                let kitten = entry.kittenID.flatMap { book.kitten($0) }
                let cleanTitle = kitten.map { ChannelBook.title(of: entry.threadTitle, owner: $0) } ?? entry.threadTitle
                let age = CatWords.age(of: entry.at, now: now)
                let meta = [entry.idea.size, cleanTitle.isEmpty ? nil : cleanTitle, age].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                let canOpen = book.knows(thread: entry.threadID)
                let openPlace: ChannelPlace = book.home(ofThread: entry.threadID).map(ChannelPlace.channel) ?? .activity
                let openRun: () -> Void = { [weak self] in
                    if canOpen {
                        self?.open(thread: entry.threadID, from: openPlace, typing: false, replyingTo: nil)
                    } else {
                        self?.onOpenThread?(entry.threadID)
                    }
                }
                let overflow: [OpalMenu.Entry] = [
                    .action(.init(
                        title: canOpen ? CatWords.viewThread : CatWords.openInT3,
                        symbol: canOpen ? "bubble.left.and.bubble.right" : "arrow.up.forward.app",
                        run: openRun
                    )),
                ]
                return ActivityIdeaItem(
                    id: entry.id,
                    title: entry.idea.idea,
                    detail: CatWords.ideaDetail(entry.idea),
                    review: CatWords.ideaReview(entry.idea),
                    metadata: meta,
                    actions: [
                        ActivityRowAction(title: CatWords.no, style: .text) { [weak self] in
                            self?.onAction?(.inbox(.dismissIdea(id: entry.id)))
                        },
                        ActivityRowAction(title: CatWords.later, style: .outlined) { [weak self] in
                            self?.onAction?(.inbox(.deferIdea(id: entry.id)))
                        },
                        ActivityRowAction(title: CatWords.doIt, style: .outlined) { [weak self] in
                            self?.onAction?(.inbox(.doIdea(id: entry.id)))
                        },
                    ],
                    overflowActions: overflow,
                    onOpenThread: openRun
                )
            }
            return ActivityIdeaGroup(
                id: key,
                name: group.name,
                jacket: group.jacket,
                subtitle: nil,
                items: items
            )
        }
    }

    private func wireInWindowSettings() {
        inWindowSettings.page.menuHost = self
        inWindowSettings.onClose = { [weak self] in self?.closeSettings() }
        inWindowSettings.page.onShowSidebar = { [weak self] in self?.showSidebarFromHeader() }
        inWindowSettings.sidebar.onSelect = { [weak self] section in
            self?.inWindowSettings.select(section)
            if self?.isNarrow == true { self?.setSheetOpen(false) }
        }
    }

    var isSettingsOpen: Bool {
        customPage === inWindowSettings.page
    }

    func openSettings(_ form: SettingsForm, section: SettingsSection? = nil) {
        hideOverlays()
        dismissAccountMenu()
        if isSheetOpen { setSheetOpen(false) }
        let activeKittens = book?.statuses.map(\.kitten).filter { !$0.planned } ?? []
        inWindowSettings.show(form, section: section, kittens: activeKittens)
        setCustomSidebar(inWindowSettings.sidebar, hidesStrip: true)
        setCustomPage(inWindowSettings.page)
        layoutSubtreeIfNeeded()
    }

    func updateSettings(_ form: SettingsForm) {
        let activeKittens = book?.statuses.map(\.kitten).filter { !$0.planned } ?? []
        if isSettingsOpen {
            inWindowSettings.update(form, kittens: activeKittens)
        }
    }

    func closeSettings() {
        guard isSettingsOpen else { return }
        if isSheetOpen { setSheetOpen(false) }
        setCustomSidebar(nil)
        setCustomPage(nil)
        layoutSubtreeIfNeeded()
    }

    func presentAnswerDialog(for question: AgentQuestion) {
        dismissAnswerDialog()
        guard let book else { return }
        let kitten = book.kitten(of: question.id)
        let name = kitten?.name ?? CatWords.shades
        let threadID = book.thread(holding: question.id, else: question.threadID)
        let canView = book.knows(thread: threadID)
        let dialog = AnswerDialogView(
            question: question,
            kittenName: name,
            jacket: kitten.flatMap(ChannelSpeakerLook.color(of:)),
            canViewThread: canView
        )
        dialog.onSubmit = { [weak self] answers in
            self?.onAction?(.answer(question, answers))
        }
        dialog.onViewThread = { [weak self] in
            let place: ChannelPlace = book.home(ofThread: threadID).map(ChannelPlace.channel) ?? .activity
            self?.open(thread: threadID, from: place, typing: true)
        }
        dialog.onClose = { [weak self] in
            self?.answerDialog = nil
        }
        answerDialog = dialog
        dialog.present(in: self)
    }

    func presentChoiceDialog(for entry: InboxEntry) {
        guard let choice = entry.choice, let book else { return }
        dismissAnswerDialog()
        let kitten = book.kitten(of: entry.id)
        let name = kitten?.name ?? CatWords.shades
        let canView = book.knows(thread: entry.threadID)
        let dialog = AnswerDialogView(
            choice: choice,
            kittenName: name,
            jacket: kitten.flatMap(ChannelSpeakerLook.color(of:)),
            askedAge: CatWords.age(of: entry.at, now: activityPage.now()),
            canViewThread: canView
        )
        dialog.onChooseOption = { [weak self] option in
            self?.onAction?(.inbox(.choose(id: entry.id, option: option)))
        }
        dialog.onReplyOwnWords = { [weak self] in
            let place: ChannelPlace = (book.home(ofThread: entry.threadID) ?? kitten.map(ChannelID.of)).map(ChannelPlace.channel) ?? .activity
            self?.open(thread: entry.threadID, from: place, typing: true, replyingTo: entry)
        }
        dialog.onIgnoreChoice = { [weak self] in
            self?.onAction?(.inbox(.ignore(id: entry.id)))
        }
        dialog.onViewThread = { [weak self] in
            let place: ChannelPlace = book.home(ofThread: entry.threadID).map(ChannelPlace.channel) ?? .activity
            self?.open(thread: entry.threadID, from: place, typing: false)
        }
        dialog.onClose = { [weak self] in
            self?.answerDialog = nil
        }
        answerDialog = dialog
        dialog.present(in: self)
    }

    func dismissAnswerDialog() {
        answerDialog?.dismiss()
        answerDialog = nil
    }

    @discardableResult
    func pickNewestDecisionKey(_ digit: Int) -> Bool {
        if let answerDialog {
            return answerDialog.pickNumberKey(digit)
        }
        if !threadPane.isHidden {
            return threadPane.pickNewestDecisionKey(digit)
        }
        if !pane.isHidden {
            return pane.pickNewestDecisionKey(digit)
        }
        return false
    }

    private func wireShadesPage() {
        shadesPage.onOpenThread = { [weak self] threadID, home in
            self?.open(thread: threadID, from: .channel(home))
        }
        shadesPage.onOpenNewThread = { [weak self] topic, place, typing in
            self?.threadPane.noteUserSend()
            self?.open(thread: topic, from: place, typing: typing)
        }
        shadesPage.onTogglePin = { [weak self] id in self?.onAction?(.togglePin(id)) }
        shadesPage.onMarkThreadRead = { [weak self] id in self?.markRead([id]) }
        shadesPage.onMarkThreadUnread = { [weak self] id in self?.markThreadUnread(id) }
        shadesPage.onMarkAllRead = { [weak self] in self?.markAllRead() }
        shadesPage.onShowSidebar = { [weak self] in self?.showSidebarFromHeader() }
        shadesPage.onMic = { [weak self] in self?.onMic?() }
        shadesPage.onFinishDictation = { [weak self] in self?.onFinishDictation?() }
        shadesPage.onStopListening = { [weak self] in self?.onStopListening?() }
        shadesPage.onStopDictationAndSend = { [weak self] in self?.onStopDictationAndSend?() }
        shadesPage.onEscape = { [weak self] in self?.perform(.escape) }
    }

    private func wireStrip() {
        strip.onHome = { [weak self] in self?.selectSection(.activity) }
        strip.onSelectSection = { [weak self] section in self?.selectSection(section) }
        strip.onSelectCustomSection = { [weak self] id in self?.selectCustomSection(id) }
        strip.onDoNotDisturb = { [weak self] in self?.onAction?(.doNotDisturb) }
        strip.onLockdown = { [weak self] kitten in self?.onAction?(.lockdown(kitten)) }
        strip.onLockdownNewThread = { [weak self] in self?.onAction?(.lockdownNewThread) }
        strip.onLockdownOff = { [weak self] in self?.onAction?(.lockdownOff) }
        strip.onShortcuts = { [weak self] in self?.perform(.cheatsheet) }
        strip.onSettings = { [weak self] in self?.onSettings?() }
    }

    private func wirePanels() {
        kittensPanel.onSelectKitten = { [weak self] id in
            guard let self else { return }
            if self.isNarrow { self.setSheetOpen(false) }
            self.select(ChannelSelection(.channel(id)))
        }
        kittensPanel.onNewThread = { [weak self] id in
            guard let self else { return }
            if self.isNarrow { self.setSheetOpen(false) }
            self.select(ChannelSelection(.channel(id)))
            if id == .shades {
                self.shadesPage.focusComposer()
            } else {
                self.kittenPage.focusComposer()
            }
        }
        kittensPanel.onOpenThread = { [weak self] threadID, home in
            guard let self else { return }
            if self.isNarrow { self.setSheetOpen(false) }
            self.open(thread: threadID, from: .channel(home))
        }
        kittensPanel.onTogglePin = { [weak self] id in self?.onAction?(.togglePin(id)) }
        kittensPanel.onMarkRead = { [weak self] id in
            self?.markRead(self?.book?.unreadThreads(in: .channel(id)) ?? [])
        }
        kittensPanel.onMarkThreadRead = { [weak self] id in self?.markRead([id]) }
        kittensPanel.onMarkThreadUnread = { [weak self] id in self?.markThreadUnread(id) }
        kittensPanel.onMarkAllRead = { [weak self] in self?.markAllRead() }
        kittensPanel.onOpenInT3 = { [weak self] id in self?.onOpenThread?(id) }

        threadsPanel.onOpenThread = { [weak self] threadID, home in
            guard let self else { return }
            if self.isNarrow { self.setSheetOpen(false) }
            self.open(thread: threadID, from: .channel(home))
        }
        threadsPanel.onNewThread = { [weak self] in
            guard let self else { return }
            if self.isNarrow { self.setSheetOpen(false) }
            if self.selection.channelID == nil || self.selection.thread != nil {
                self.select(.channel(self.selection.channelID ?? .shades))
            }
            if self.selection.channelID == .shades {
                self.shadesPage.focusComposer()
            } else {
                self.kittenPage.focusComposer()
            }
        }
        threadsPanel.onTogglePin = { [weak self] id in self?.onAction?(.togglePin(id)) }
        threadsPanel.onMarkRead = { [weak self] id in self?.markRead([id]) }
        threadsPanel.onMarkUnread = { [weak self] id in self?.markThreadUnread(id) }
        threadsPanel.onMarkAllRead = { [weak self] in self?.markAllRead() }
        threadsPanel.onOpenInT3 = { [weak self] id in self?.onOpenThread?(id) }
        threadsPanel.onLoadOlder = { [weak self] in
            let target = self?.selection.channelID ?? .shades
            self?.onAction?(.older(target))
        }
        threadsPanel.onSearch = { [weak self] query in self?.onAction?(.find(query)) }
    }

    private func wireBanners() {
        banners.onDoNotDisturb = { [weak self] in self?.onAction?(.doNotDisturb) }
        banners.onLockdownOff = { [weak self] in self?.onAction?(.lockdownOff) }
    }

    func setUsageLine(
        _ message: String?,
        symbol: String = "gauge.with.needle",
        tone: OpalBanner.Tone = .neutral,
        action: (title: String, run: () -> Void)? = nil
    ) {
        banners.setUsageLine(message, symbol: symbol, tone: tone, action: action)
        arrange()
    }

    func setCustomSidebar(_ view: NSView?, hidesStrip: Bool = false) {
        customSidebar?.removeFromSuperview()
        customSidebar = view
        customSidebarHidesStrip = hidesStrip
        if let view { sidebarHost.addSubview(view) }
        needsLayout = true
        needsDisplay = true
    }

    func setCustomPage(_ view: NSView?) {
        customPage?.removeFromSuperview()
        customPage = view
        if let view { addSubview(view, positioned: .below, relativeTo: panelEdge) }
        needsLayout = true
        needsDisplay = true
    }

    func dismissAccountMenu() {
        strip.dismissAccountMenu()
    }

    func selectSection(_ section: AppSection) {
        strip.dismissAccountMenu()
        let hadPanel = isPanelShown
        let wasCustom = activeCustomSection != nil
        activeCustomSection = nil
        if customPage === routinesPage { setCustomPage(nil) }
        if section.hasPanel {
            if !wasCustom, activeSection == section {
                if isNarrow {
                    setSheetOpen(!isSheetOpen)
                } else {
                    animateSidebarChange { self.isSidebarHidden.toggle() }
                }
                return
            }
            activeSection = section
            lastPanelSection = section
            if isNarrow {
                updateChrome()
                setSheetOpen(true)
            } else {
                animateSidebarChange {
                    if self.isSidebarHidden {
                        self.isSidebarHidden = false
                    } else {
                        self.updateChrome()
                        self.arrange()
                    }
                }
            }
            if !hadPanel { needsDisplay = true }
        } else {
            activeSection = section
            if isNarrow { setSheetOpen(false) }
            animateSidebarChange {
                self.select(.activity)
            }
        }
    }

    func selectCustomSection(_ id: String) {
        strip.dismissAccountMenu()
        activeCustomSection = id
        if id == Self.routinesSectionID {
            setCustomPage(routinesPage)
            if let book { routinesPage.show(book) }
            onAction?(.refreshRoutines)
        } else if customPage === routinesPage {
            setCustomPage(nil)
        }
        if isNarrow { setSheetOpen(false) }
        updateChrome()
        animateSidebarChange { self.arrange() }
        onSelectCustomSection?(id)
    }

    func toggleSidebar() {
        strip.dismissAccountMenu()
        if isNarrow {
            setSheetOpen(!isSheetOpen)
            return
        }
        animateSidebarChange {
            if self.isPanelShown {
                self.isSidebarHidden = true
            } else {
                if !self.activeSection.hasPanel { self.activeSection = self.lastPanelSection }
                self.activeCustomSection = nil
                if self.customPage === self.routinesPage { self.setCustomPage(nil) }
                self.isSidebarHidden = false
            }
        }
    }

    private func showSidebarFromHeader() {
        if isNarrow {
            setSheetOpen(true)
        } else {
            toggleSidebar()
        }
    }

    func setSheetOpen(_ open: Bool) {
        guard isNarrow else {
            isSheetOpen = false
            sheetScrim.isHidden = true
            sheetCard.isHidden = true
            return
        }
        guard open != isSheetOpen else { return }
        isSheetOpen = open
        if open {
            if !activeSection.hasPanel { activeSection = lastPanelSection }
            updateChrome()
            arrange()
            Motion.show(sheetScrim, .appearing)
            Motion.show(sheetCard, .leftSheet)
        } else {
            if let responder = window?.firstResponder as? NSView, responder.isDescendant(of: sidebarHost) {
                window?.makeFirstResponder(nil)
            }
            Motion.hide(sheetCard, .leftSheet)
            Motion.hide(sheetScrim, .appearing)
        }
    }

    private func animateSidebarChange(_ work: () -> Void) {
        let shouldAnimate = window?.isVisible == true
        if shouldAnimate {
            Motion.layout(.sidebar) {
                work()
                self.arrange()
                self.needsDisplay = true
            }
        } else {
            work()
            arrange()
            needsDisplay = true
        }
    }

    override func layout() {
        super.layout()
        if wasNarrow != isNarrow {
            wasNarrow = isNarrow
            if !isNarrow && isSheetOpen {
                isSheetOpen = false
                sheetScrim.isHidden = true
                sheetCard.isHidden = true
            }
        }
        arrange()
    }

    static func threadWidth(in room: CGFloat, chosen: CGFloat? = nil) -> CGFloat {
        let wanted = chosen ?? min(max(room * 0.45, threadWidths.lowerBound), threadWidths.upperBound)
        return max(min(wanted, room - narrowestPlace), threadWidths.lowerBound)
    }

    static func sidebarWidth(in width: CGFloat, chosen: CGFloat? = nil) -> CGFloat {
        let maxShare = floor(width * 0.4)
        let upper = max(min(sidebarWidths.upperBound, maxShare), sidebarWidths.lowerBound)
        let wanted = (chosen ?? defaultSidebarWidth).rounded()
        return min(max(wanted, sidebarWidths.lowerBound), upper)
    }

    var isResizing = false {
        didSet {
            pane.isResizing = isResizing
            threadPane.isResizing = isResizing
            kittenPage.isResizing = isResizing
            shadesPage.isResizing = isResizing
            kittensPanel.isResizing = isResizing
        }
    }

    override func viewWillStartLiveResize() {
        super.viewWillStartLiveResize()
        isResizing = true
    }

    override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        isResizing = false
    }

    func dragThreadEdge(to x: CGFloat) {
        isDraggingEdge = true
        chosenThreadWidth = Self.threadWidth(in: panel.width, chosen: panel.maxX - x)
        isDraggingEdge = false
        arrange()
    }

    func dragSidebarEdge(to x: CGFloat) {
        guard !isNarrow else { return }
        isDraggingEdge = true
        if x < Self.sidebarWidths.lowerBound / 2 {
            isSidebarHidden = true
            isDraggingEdge = false
            arrange()
            return
        }
        if !activeSection.hasPanel { activeSection = lastPanelSection }
        isSidebarHidden = false
        chosenSidebarWidth = Self.sidebarWidth(in: bounds.width, chosen: x).rounded()
        isDraggingEdge = false
        arrange()
    }

    var panel: NSRect {
        let inset = Opal.Space.small
        let left: CGFloat
        if isNarrow {
            left = inset
        } else if isPanelShown {
            left = Self.sidebarWidth(in: bounds.width, chosen: chosenSidebarWidth)
        } else {
            left = Self.collapsedPanelLeft
        }
        return NSRect(
            x: left,
            y: inset,
            width: max(bounds.width - left - inset, 0),
            height: max(bounds.height - inset * 2, 0)
        )
    }

    private func arrange() {
        let panel = panel
        let showPanel = isPanelShown
        let narrow = isNarrow

        if narrow {
            if sidebarHost.superview !== sheetCard {
                sidebarHost.removeFromSuperview()
                sheetCard.addSubview(sidebarHost)
            }
            if sheetScrim.frame != bounds { sheetScrim.frame = bounds }
            let cardWidth = min(Self.sheetWidth, max(bounds.width - Opal.Space.section, Self.sidebarWidths.lowerBound))
            let cardFrame = NSRect(x: 0, y: 0, width: cardWidth, height: bounds.height)
            if sheetCard.frame != cardFrame { sheetCard.frame = cardFrame }
            sidebarHost.isHidden = false
            if sidebarHost.frame != sheetCard.bounds { sidebarHost.frame = sheetCard.bounds }
            layoutSidebarContents(showsPanel: true)
            sidebarEdge.isHidden = true
        } else {
            if sidebarHost.superview !== self {
                sidebarHost.removeFromSuperview()
                addSubview(sidebarHost, positioned: .below, relativeTo: panelBackdrop)
            }
            sheetScrim.isHidden = true
            sheetCard.isHidden = true
            sidebarHost.isHidden = false
            let hostFrame = NSRect(x: 0, y: 0, width: panel.minX, height: bounds.height)
            if sidebarHost.frame != hostFrame { sidebarHost.frame = hostFrame }
            layoutSidebarContents(showsPanel: showPanel)

            let showsEdge = customSidebar == nil
            sidebarEdge.isHidden = !showsEdge
            if showsEdge {
                sidebarEdge.anchorOffset = Opal.Space.small
                sidebarEdge.isCollapsedEdge = !showPanel
                let edgeFrame = NSRect(
                    x: panel.minX - Opal.Space.small,
                    y: panel.minY,
                    width: showPanel ? Opal.Space.large : Opal.Space.small,
                    height: panel.height
                )
                if sidebarEdge.frame != edgeFrame { sidebarEdge.frame = edgeFrame }
            }
        }

        if panelBackdrop.frame != panel { panelBackdrop.frame = panel }

        let topClearance = showPanel ? 0 : Self.topWindowClearance
        topDragArea.isHidden = topClearance == 0
        if !topDragArea.isHidden {
            let dragFrame = NSRect(x: panel.minX, y: panel.minY, width: panel.width, height: topClearance)
            if topDragArea.frame != dragFrame { topDragArea.frame = dragFrame }
        }

        let bannerHeight = banners.naturalHeight
        banners.isHidden = bannerHeight == 0
        if !banners.isHidden {
            let bannerFrame = NSRect(x: panel.minX, y: panel.minY + topClearance, width: panel.width, height: bannerHeight)
            if banners.frame != bannerFrame { banners.frame = bannerFrame }
        }

        let contentTop = panel.minY + topClearance + bannerHeight
        let contentHeight = max(panel.maxY - contentTop, 0)
        let contentRect = NSRect(x: panel.minX, y: contentTop, width: panel.width, height: contentHeight)

        let wantsSidebarButton = !showPanel && customSidebar == nil
        activityPage.showsSidebarButton = isNarrow && customSidebar == nil
        inWindowSettings.page.showsSidebarButton = isNarrow && isSettingsOpen
        pane.showsSidebarButton = wantsSidebarButton
        kittenPage.showsSidebarButton = wantsSidebarButton
        routinesPage.showsSidebarButton = isNarrow && customSidebar == nil
        shadesPage.showsSidebarButton = wantsSidebarButton
        threadPane.showsSidebarButton = wantsSidebarButton

        if let customPage {
            activityPage.isHidden = true
            pane.isHidden = true
            kittenPage.isHidden = true
            shadesPage.isHidden = true
            threadPane.isHidden = true
            threadDivider.isHidden = true
            threadEdge.isHidden = true
            if customPage.frame != contentRect { customPage.frame = contentRect }
        } else if selection.thread != nil {
            activityPage.isHidden = true
            pane.isHidden = true
            kittenPage.isHidden = true
            shadesPage.isHidden = true
            threadDivider.isHidden = true
            threadEdge.isHidden = true
            threadPane.isHidden = false
            if threadPane.frame != contentRect { threadPane.frame = contentRect }
        } else if selection.channelID == .shades {
            activityPage.isHidden = true
            pane.isHidden = true
            kittenPage.isHidden = true
            threadPane.isHidden = true
            threadDivider.isHidden = true
            threadEdge.isHidden = true
            shadesPage.isHidden = false
            if shadesPage.frame != contentRect { shadesPage.frame = contentRect }
        } else if selection.channelID != nil {
            activityPage.isHidden = true
            pane.isHidden = true
            shadesPage.isHidden = true
            threadPane.isHidden = true
            threadDivider.isHidden = true
            threadEdge.isHidden = true
            kittenPage.isHidden = false
            if kittenPage.frame != contentRect { kittenPage.frame = contentRect }
        } else if selection.place == .activity {
            pane.isHidden = true
            kittenPage.isHidden = true
            shadesPage.isHidden = true
            threadPane.isHidden = true
            threadDivider.isHidden = true
            threadEdge.isHidden = true
            activityPage.isHidden = false
            if activityPage.frame != contentRect { activityPage.frame = contentRect }
        } else {
            activityPage.isHidden = true
            kittenPage.isHidden = true
            shadesPage.isHidden = true
            threadPane.isHidden = true
            threadDivider.isHidden = true
            threadEdge.isHidden = true
            pane.isHidden = false
            if pane.frame != contentRect { pane.frame = contentRect }
        }

        if panelEdge.frame != panel { panelEdge.frame = panel }
        if !jumpBox.isHidden, jumpBox.frame != bounds { jumpBox.frame = bounds }
        if !cheatsheet.isHidden, cheatsheet.frame != bounds { cheatsheet.frame = bounds }
        if !backlogSheet.isHidden, backlogSheet.frame != bounds { backlogSheet.frame = bounds }
        if let answerDialog, answerDialog.frame != bounds { answerDialog.frame = bounds }
    }

    private func layoutSidebarContents(showsPanel: Bool) {
        let hostBounds = sidebarHost.bounds
        if let customSidebar {
            strip.isHidden = customSidebarHidesStrip
            kittensPanel.isHidden = true
            threadsPanel.isHidden = true
            if customSidebarHidesStrip {
                if customSidebar.frame != hostBounds { customSidebar.frame = hostBounds }
            } else {
                let stripFrame = NSRect(x: Opal.Space.small, y: 0, width: SectionStrip.width, height: hostBounds.height)
                if strip.frame != stripFrame { strip.frame = stripFrame }
                let x = strip.frame.maxX
                let customFrame = NSRect(x: x, y: 0, width: max(hostBounds.width - x, 0), height: hostBounds.height)
                if customSidebar.frame != customFrame { customSidebar.frame = customFrame }
            }
            return
        }

        strip.isHidden = false
        let stripFrame = NSRect(x: Opal.Space.small, y: 0, width: SectionStrip.width, height: hostBounds.height)
        if strip.frame != stripFrame { strip.frame = stripFrame }

        let panelX = strip.frame.maxX
        let panelWidth = max(hostBounds.width - panelX, 0)
        let panelFrame = NSRect(x: panelX, y: 0, width: panelWidth, height: hostBounds.height)

        let shownSection: AppSection? = showsPanel ? (activeSection.hasPanel ? activeSection : lastPanelSection) : nil
        kittensPanel.isHidden = shownSection != .kittens
        threadsPanel.isHidden = shownSection != .threads
        if !kittensPanel.isHidden {
            if kittensPanel.frame != panelFrame { kittensPanel.frame = panelFrame }
            refreshKittensIfNeeded()
        }
        if !threadsPanel.isHidden {
            if threadsPanel.frame != panelFrame { threadsPanel.frame = panelFrame }
            refreshThreadsIfNeeded()
        }
    }

    private func updateChrome() {
        guard let book else { return }
        strip.show(book, activeSection: activeSection, activeCustomID: activeCustomSection, panelVisible: isPanelShown || (isNarrow && isSheetOpen))
        refreshActivePanel()
    }

    private func refreshActivePanel() {
        if !kittensPanel.isHidden || activeSection == .kittens {
            refreshKittensIfNeeded()
        }
        if !threadsPanel.isHidden || activeSection == .threads {
            refreshThreadsIfNeeded()
        }
    }

    private func refreshKittensIfNeeded() {
        guard kittensDirty, let book else { return }
        kittensDirty = false
        kittensPanel.show(book, selection: selection)
    }

    private func refreshThreadsIfNeeded() {
        guard threadsDirty, let book else { return }
        threadsDirty = false
        threadsPanel.show(book, selectedThread: selection.thread)
    }

    func show(_ book: ChannelBook) {
        let isFresh = self.book == nil
        self.book = book
        draftStore?.migrate(started: book.started)
        if let thread = selection.thread, let started = book.started[thread] { selection.thread = started }
        kittensDirty = true
        threadsDirty = true
        banners.show(book: book, focus: priorities.focus)
        updateChrome()
        arrange()
        if customPage === routinesPage {
            routinesPage.show(book)
        } else if selection.thread != nil {
            threadPane.show(selection, in: book, isNewSelection: isFresh)
        } else if selection.channelID == .shades {
            shadesPage.show(in: book, isNewSelection: isFresh)
        } else if let channelID = selection.channelID {
            kittenPage.show(channelID, in: book, isNewSelection: isFresh)
        } else if selection.place == .activity {
            activityPage.show(book)
        } else {
            pane.show(selection, in: book, isNewSelection: isFresh)
        }
        threadPane.syncMigratedDrafts(book.started)
        jumpBox.readAhead(book)
        if !jumpBox.isHidden { jumpBox.update(book) }
        onSeen?(selection)
    }

    func refreshPriorities() {
        guard let book else { return }
        let read = readPriorities(book.statuses.map(\.kitten))
        guard read != priorities else { return }
        priorities = read
        banners.show(book: book, focus: read.focus)
        pane.backlogs = read.backlogs
        kittenPage.backlogs = read.backlogs
        if !backlogSheet.isHidden, let kitten = backlogSheet.kitten {
            backlogSheet.show(read.backlogs[kitten] ?? Backlog(), of: kitten, named: book.name(of: ChannelID.kitten(kitten)))
        }
        needsLayout = true
    }

    func showBacklog(of kitten: String) {
        refreshPriorities()
        guard let book else { return }
        closeJump()
        cheatsheet.isHidden = true
        backlogSheet.frame = bounds
        backlogSheet.show(priorities.backlogs[kitten] ?? Backlog(), of: kitten, named: book.name(of: ChannelID.kitten(kitten)))
        Motion.show(backlogSheet, .appearing)
    }

    func select(_ selection: ChannelSelection) {
        let old = self.selection
        if old.thread != nil, selection.thread == nil { threadPane.flushDraft() }
        if old.thread == nil, old.channelID == .shades, (selection.thread != nil || selection.channelID != .shades) {
            shadesPage.flushDraft()
        } else if old.thread == nil, old.channelID != nil, (selection.thread != nil || selection.channelID != old.channelID) {
            kittenPage.flushDraft()
        }
        self.selection = selection
        if selection.thread != old.thread { threadPane.leaveThread() }
        if selection != old { keptUnread = [] }
        if selection.place != old.place { backlogSheet.isHidden = true }
        if !isTravelling, selection != history[historyIndex] {
            history = Array(history[...historyIndex].suffix(Self.historyKept - 1)) + [selection]
            historyIndex = history.count - 1
        }
        syncSection(for: selection)
        kittensPanel.select(selection)
        threadsPanel.select(thread: selection.thread)
        guard let book else { return }
        updateChrome()
        arrange()
        if selection.thread != nil {
            threadPane.show(selection, in: book, isNewSelection: selection.thread != old.thread || old.thread == nil)
        } else if selection.channelID == .shades {
            shadesPage.show(in: book, isNewSelection: selection.channelID != old.channelID || old.thread != nil)
        } else if let channelID = selection.channelID {
            kittenPage.show(channelID, in: book, isNewSelection: selection.channelID != old.channelID || old.thread != nil)
        } else if selection.place == .activity {
            activityPage.show(book)
        } else {
            pane.show(selection, in: book, isNewSelection: selection.place != old.place || old.thread != nil)
        }
        onSeen?(selection)
    }

    private func syncSection(for selection: ChannelSelection) {
        activeCustomSection = nil
        if customPage === routinesPage { setCustomPage(nil) }
        switch selection.place {
        case .activity:
            activeSection = .activity
        case .threads:
            activeSection = .threads
            lastPanelSection = .threads
        case .channel:
            if !activeSection.hasPanel {
                activeSection = .kittens
                lastPanelSection = .kittens
            }
        }
    }

    func open(thread id: String, from place: ChannelPlace? = nil, typing: Bool = false, replyingTo report: InboxEntry? = nil) {
        select(.thread(id, in: place ?? selection.place))
        threadPane.replying(to: report)
        if typing { threadPane.focusComposer() }
    }

    func markUnread(_ thread: String, from message: String) {
        keptUnread.insert(thread)
        onAction?(.markUnread(thread, from: message))
    }

    func markThreadUnread(_ thread: String) {
        keptUnread.insert(thread)
        onAction?(.markThreadUnread(thread))
    }

    func markRead(_ threads: [String]) {
        guard !threads.isEmpty else { return }
        keptUnread.subtract(threads)
        onAction?(.markRead(threads))
    }

    func markAllRead() {
        markRead(book?.unreadThreads.sorted() ?? [])
    }

    func closeThread() {
        guard selection.thread != nil else { return }
        threadPane.flushDraft()
        if window?.firstResponder === threadPane.composer.textView { window?.makeFirstResponder(nil) }
        select(selection.closed)
    }

    func flushDrafts() {
        panes.forEach { $0.flushDraft() }
        kittenPage.flushDraft()
        shadesPage.flushDraft()
    }

    var typingTarget: (any SpeechComposerTarget)? {
        speechTargets.first { target in
            guard let view = target as? NSView else { return false }
            return !view.isHidden && window?.firstResponder === target.composer.textView && target.composer.target != nil
        }
    }

    var typingPane: ChannelPane? {
        typingTarget as? ChannelPane
    }

    func showListening(in listening: (any SpeechComposerTarget)?) {
        speechTargets.forEach { $0.composer.mic.showListening($0 === listening) }
    }

    func restyle() {
        strip.restyle()
        kittensPanel.restyle()
        threadsPanel.restyle()
        banners.restyle()
        panes.forEach { $0.restyle() }
        kittenPage.restyle()
        routinesPage.restyle()
        activityPage.restyle()
        inWindowSettings.restyle()
        shadesPage.restyle()
        panelBackdrop.needsDisplay = true
        threadDivider.needsDisplay = true
        panelEdge.needsDisplay = true
        jumpBox.needsLayout = true
        jumpBox.needsDisplay = true
        needsLayout = true
        arrange()
        cheatsheet.needsDisplay = true
        backlogSheet.needsLayout = true
        backlogSheet.needsDisplay = true
        backlogSheet.list.needsDisplay = true
        kittensDirty = true
        threadsDirty = true
        updateChrome()
        needsLayout = true
        needsDisplay = true
    }

    private func box(for drag: NSDraggingInfo) -> ChannelComposer? {
        let point = convert(drag.draggingLocation, from: nil)
        let views: [(NSView, ChannelComposer)] = [
            (threadPane, threadPane.composer),
            (shadesPage, shadesPage.composer),
            (kittenPage, kittenPage.composer),
            (pane, pane.composer),
        ]
        guard let composer = views.first(where: { !$0.0.isHidden && $0.0.frame.contains(point) })?.1,
              !composer.isHidden
        else { return nil }
        return composer
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        return Drop.all(sender.draggingPasteboard).contains(where: \.isFile) && box(for: sender) != nil ? .copy : []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggingEntered(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let box = box(for: sender) else { return false }
        return box.attach(Drop.all(sender.draggingPasteboard))
    }
}

final class PanelBackdrop: QuietView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = MessagesInk.paper.cgColor
        layer?.cornerRadius = Opal.Corner.panel.rawValue
        layer?.cornerCurve = .continuous
    }
}

final class ThreadDivider: QuietView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = MessagesInk.line.cgColor
    }
}

final class WindowDragView: QuietView {
    override var wantsUpdateLayer: Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
}

final class SheetSidebarCard: QuietView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        Opal.Lift.dialog.raise(self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        MessagesInk.sidebar.setFill()
        bounds.fill()
        Ink.hex(Opal.chromeBorder).setFill()
        NSRect(x: bounds.width - Opal.line, y: 0, width: Opal.line, height: bounds.height).fill()
    }
}

final class PanelEdge: QuietView {
    private let topLeft = CAShapeLayer()
    private let topRight = CAShapeLayer()
    private let bottomLeft = CAShapeLayer()
    private let bottomRight = CAShapeLayer()
    private var corners: [CAShapeLayer] { [topLeft, topRight, bottomLeft, bottomRight] }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        let radius = Opal.Corner.panel.rawValue
        let diameter = radius * 2
        configureCorner(topLeft, ellipse: CGRect(x: 0, y: 0, width: diameter, height: diameter))
        configureCorner(topRight, ellipse: CGRect(x: -radius, y: 0, width: diameter, height: diameter))
        configureCorner(bottomLeft, ellipse: CGRect(x: 0, y: -radius, width: diameter, height: diameter))
        configureCorner(bottomRight, ellipse: CGRect(x: -radius, y: -radius, width: diameter, height: diameter))
        corners.forEach { layer?.addSublayer($0) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func configureCorner(_ shape: CAShapeLayer, ellipse: CGRect) {
        let radius = Opal.Corner.panel.rawValue
        let path = CGMutablePath()
        path.addRect(CGRect(x: 0, y: 0, width: radius, height: radius))
        path.addEllipse(in: ellipse)
        shape.path = path
        shape.fillRule = .evenOdd
        shape.masksToBounds = true
        shape.bounds = CGRect(x: 0, y: 0, width: radius, height: radius)
        shape.anchorPoint = .zero
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.cornerRadius = Opal.Corner.panel.rawValue
        layer?.cornerCurve = .continuous
        layer?.borderWidth = Opal.line
        layer?.borderColor = Ink.hex(Opal.chromeBorder).cgColor
        let maskColor = MessagesInk.sidebar.cgColor
        corners.forEach { $0.fillColor = maskColor }
    }

    override func layout() {
        super.layout()
        let radius = Opal.Corner.panel.rawValue
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        topLeft.position = CGPoint(x: 0, y: 0)
        topRight.position = CGPoint(x: bounds.width - radius, y: 0)
        bottomLeft.position = CGPoint(x: 0, y: bounds.height - radius)
        bottomRight.position = CGPoint(x: bounds.width - radius, y: bounds.height - radius)
        CATransaction.commit()
    }
}

final class ResizeEdge: QuietView {
    static let lineInset = Opal.Space.hair
    static let dragThreshold = Opal.Space.hair + Opal.line

    var anchorOffset = Opal.Space.hair
    var isCollapsedEdge = false {
        didSet {
            guard isCollapsedEdge != oldValue else { return }
            window?.invalidateCursorRects(for: self)
        }
    }
    var onDrag: ((CGFloat) -> Void)?
    var onClick: (() -> Void)?
    var onResizing: ((Bool) -> Void)?
    private var grab: CGFloat = 0
    private var downX: CGFloat = 0
    private var didDrag = false
    private var notifiedResize = false

    override var wantsUpdateLayer: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: isCollapsedEdge ? .pointingHand : .resizeLeftRight)
    }

    override func mouseDown(with event: NSEvent) {
        let localX = convert(event.locationInWindow, from: nil).x
        grab = localX - anchorOffset
        downX = superview?.convert(event.locationInWindow, from: nil).x ?? event.locationInWindow.x
        if onClick == nil {
            didDrag = true
            notifiedResize = true
            onResizing?(true)
        } else {
            didDrag = false
            notifiedResize = false
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let superview else { return }
        let currentX = superview.convert(event.locationInWindow, from: nil).x
        if !didDrag {
            if onClick != nil, abs(currentX - downX) < Self.dragThreshold { return }
            didDrag = true
            notifiedResize = true
            onResizing?(true)
        }
        onDrag?(currentX - grab)
    }

    override func mouseUp(with event: NSEvent) {
        if notifiedResize {
            notifiedResize = false
            onResizing?(false)
        } else if !didDrag {
            onClick?()
        }
    }
}

@MainActor
final class ChannelsWindow: NSObject, NSWindowDelegate {
    nonisolated static let size = NSSize(width: 1120, height: 860)
    nonisolated static let minimumSize = NSSize(width: 720, height: 560)
    private static let frameName = "Channels"
    private static let threadWidthKey = "ChannelsThreadWidth"
    private static let sidebarWidthKey = "ChannelsSidebarWidth"
    private static let sidebarHiddenKey = "ChannelsSidebarHidden"
    private static let expandedKittensKey = "ChannelsExpandedKittens"
    private static let timeRefreshSeconds: TimeInterval = 60

    let window: NSWindow = NeverInFront.isKept ? ChannelsPanel() : ChannelsMainWindow()
    let view = ChannelsView(frame: NSRect(origin: .zero, size: ChannelsWindow.size))
    var onClose: (() -> Void)?
    var onBecomeFront: (() -> Void)?

    private(set) var isOpen = false
    private let isRemembered: Bool
    private var isPlaced = false
    private var clock: Timer?

    init(defaults: UserDefaults? = .standard) {
        isRemembered = defaults != nil
        super.init()
        window.contentView = view
        window.delegate = self
        view.chosenThreadWidth = (defaults?.object(forKey: Self.threadWidthKey) as? Double).map { CGFloat($0) }
        view.onChooseThreadWidth = { defaults?.set($0.map(Double.init), forKey: Self.threadWidthKey) }
        view.chosenSidebarWidth = (defaults?.object(forKey: Self.sidebarWidthKey) as? Double).map { CGFloat($0) }
        view.onChooseSidebarWidth = { defaults?.set($0.map(Double.init), forKey: Self.sidebarWidthKey) }
        view.isSidebarHidden = defaults?.bool(forKey: Self.sidebarHiddenKey) ?? false
        view.onHideSidebar = { defaults?.set($0, forKey: Self.sidebarHiddenKey) }
        if let saved = defaults?.stringArray(forKey: Self.expandedKittensKey) {
            view.kittensPanel.restoreExpanded(Set(saved))
        }
        view.kittensPanel.onExpandedChanged = { keys in
            defaults?.set(keys.sorted(), forKey: Self.expandedKittensKey)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(appBecameActive), name: NSApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(flushDrafts), name: NSApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(flushDrafts), name: NSApplication.willTerminateNotification, object: nil)
    }

    func show(_ book: ChannelBook, centeredIn visible: NSRect) {
        isOpen = true
        update(book)
        view.refreshPriorities()
        if !isPlaced {
            isPlaced = true
            if !isRemembered || !window.setFrameUsingName(Self.frameName) { window.setFrame(Self.centered(in: visible), display: false) }
            if window.frame.width < Self.minimumSize.width || window.frame.height < Self.minimumSize.height {
                var frame = window.frame
                frame.size = NSSize(width: max(frame.width, Self.minimumSize.width), height: max(frame.height, Self.minimumSize.height))
                window.setFrame(frame, display: false)
            }
            if isRemembered { window.setFrameAutosaveName(Self.frameName) }
        }
        if NSApplication.shared.activationPolicy() == .regular {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        } else {
            window.orderFrontRegardless()
        }
        updateTimer()
    }

    func resize(to size: NSSize, centeredIn visible: NSRect) {
        isPlaced = true
        window.setFrame(Self.centered(size, in: visible), display: window.isVisible)
    }

    func putAway() {
        window.close()
        if NSApp.isActive, NSApplication.shared.activationPolicy() == .regular { NSApp.hide(nil) }
    }

    func update(_ book: ChannelBook) {
        view.show(book)
    }

    var isInFront: Bool {
        window.isVisible && window.isOnActiveSpace && FrontWindow.isOnTop(window.windowNumber)
    }

    func apply(_ size: TextSize, font: String?) {
        guard size != MessagesInk.textSize || font != MessagesInk.fontFamily else { return }
        MessagesInk.textSize = size
        MessagesInk.fontFamily = font
        view.restyle()
    }

    static func setUp(_ window: NSWindow) {
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.level = .normal
        window.isReleasedWhenClosed = false
        window.contentMinSize = minimumSize
        window.backgroundColor = MessagesInk.sidebar
        window.animationBehavior = .none
        window.autorecalculatesKeyViewLoop = true
        window.title = CatWords.appName
    }

    static func centered(_ size: NSSize = size, in visible: NSRect) -> NSRect {
        NSRect(
            x: (visible.midX - size.width / 2).rounded(),
            y: (visible.midY - size.height / 2).rounded(),
            width: size.width,
            height: size.height
        )
    }

    func windowDidBecomeKey(_ notification: Notification) {
        onBecomeFront?()
    }

    func windowWillClose(_ notification: Notification) {
        view.flushDrafts()
        isOpen = false
        clock?.invalidate()
        clock = nil
        Opal.forgetKept()
        onClose?()
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        updateTimer()
    }

    @objc private func appBecameActive() {
        if window.isKeyWindow { onBecomeFront?() }
    }

    @objc private func flushDrafts() {
        view.flushDrafts()
    }

    private func updateTimer() {
        let wanted = window.isVisible && window.occlusionState.contains(.visible)
        if !wanted {
            clock?.invalidate()
            clock = nil
        } else if clock == nil {
            let clock = Timer(timeInterval: Self.timeRefreshSeconds, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshTimes() }
            }
            clock.tolerance = Self.timeRefreshSeconds / 10
            RunLoop.main.add(clock, forMode: .common)
            self.clock = clock
        }
    }

    private func refreshTimes() {
        view.activityPage.refreshTimes()
        view.pane.refreshTimes()
        view.kittenPage.refreshTimes()
        view.routinesPage.refreshTimes()
        view.threadPane.refreshTimes()
        view.refreshPriorities()
    }
}
