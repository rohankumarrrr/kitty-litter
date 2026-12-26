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
    var fieldEditorControl: NSView? {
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
    static let usageSectionID = "usage"

    let sidebarHost = PageDocumentView()
    let strip = SectionStrip()
    private var _kittensPanel: KittensPanel?
    private var _threadsPanel: ThreadsPanel?
    let banners = WindowBanners()
    private var _activityPage: ActivityPageView?
    private var _pane: ChannelPane?
    private var _kittenPage: KittenPageView?
    private var _routinesPage: RoutinesPageView?
    private var _usagePage: UsagePageView?
    private var _shadesPage: ShadesChannelView?
    private var _threadPane: ChannelPane?
    private(set) var answerDialog: AnswerDialogView?
    let sidebarEdge = ResizeEdge()
    let threadEdge = ResizeEdge()
    let sheetScrim = OpalOverlayScrim()
    let sheetCard = SheetSidebarCard()
    private let panelBackdrop = PanelBackdrop()
    private let threadDivider = ThreadDivider()
    private let topDragArea = WindowDragView()
    private let panelEdge = PanelEdge()
    private var _jumpBox: JumpBoxView?
    private var _cheatsheet: CheatsheetView?
    private var _backlogSheet: BacklogSheet?
    private var _inWindowSettings: InWindowSettingsController?
    private let sharedParts = PartAnswers()

    var plainWords: PlainWords? {
        didSet {
            if let plainWords { _jumpBox?.plainWords = plainWords }
        }
    }
    var onConfigureSettings: ((SettingsPageView) -> Void)? {
        didSet {
            if let page = _inWindowSettings?.page { onConfigureSettings?(page) }
        }
    }
    var savedExpandedKittens: Set<String>? {
        didSet {
            if let savedExpandedKittens { _kittensPanel?.restoreExpanded(savedExpandedKittens) }
        }
    }
    var onKittensExpandedChanged: ((Set<String>) -> Void)? {
        didSet { _kittensPanel?.onExpandedChanged = onKittensExpandedChanged }
    }

    var isJumpBoxOpen: Bool { _jumpBox?.isHidden == false }
    var isCheatsheetOpen: Bool { _cheatsheet?.isHidden == false }
    var isBacklogSheetOpen: Bool { _backlogSheet?.isHidden == false }
    func hideCheatsheet() { _cheatsheet?.isHidden = true }
    func hideBacklogSheet() { _backlogSheet?.isHidden = true }
    var sharedPartAnswerCounts: [String: Int] { sharedParts.counts }
    var loadedThreadPane: ChannelPane? { _threadPane }
    var loadedShadesPage: ShadesChannelView? { _shadesPage }
    var loadedKittenPage: KittenPageView? { _kittenPage }
    var loadedPane: ChannelPane? { _pane }
    var loadedActivityPage: ActivityPageView? { _activityPage }
    var loadedRoutinesPage: RoutinesPageView? { _routinesPage }
    var loadedUsagePage: UsagePageView? { _usagePage }

    var kittensPanel: KittensPanel {
        if let existing = _kittensPanel { return existing }
        let created = KittensPanel()
        created.isHidden = true
        created.menuHost = self
        created.isResizing = isResizing
        if let savedExpandedKittens { created.restoreExpanded(savedExpandedKittens) }
        created.onExpandedChanged = onKittensExpandedChanged
        wireKittensPanel(created)
        sidebarHost.addSubview(created)
        _kittensPanel = created
        return created
    }

    var threadsPanel: ThreadsPanel {
        if let existing = _threadsPanel { return existing }
        let created = ThreadsPanel()
        created.isHidden = true
        created.menuHost = self
        wireThreadsPanel(created)
        sidebarHost.addSubview(created)
        _threadsPanel = created
        return created
    }

    var activityPage: ActivityPageView {
        if let existing = _activityPage { return existing }
        let created = ActivityPageView()
        created.isHidden = true
        created.menuHost = self
        created.showsSidebarButton = isNarrow && customSidebar == nil
        wireActivityPage(created)
        addSubview(created, positioned: .below, relativeTo: threadDivider)
        _activityPage = created
        return created
    }

    var pane: ChannelPane {
        if let existing = _pane { return existing }
        let created = ChannelPane(role: .place)
        created.isHidden = true
        created.parts = sharedParts
        created.backlogs = priorities.backlogs
        created.isResizing = isResizing
        created.showsSidebarButton = !isPanelShown && customSidebar == nil
        created.onBacklog = { [weak self] in self?.showBacklog(of: $0) }
        created.onShowSidebar = { [weak self] in self?.showSidebarFromHeader() }
        wirePane(created)
        addSubview(created, positioned: .below, relativeTo: threadDivider)
        _pane = created
        return created
    }

    var kittenPage: KittenPageView {
        if let existing = _kittenPage { return existing }
        let created = KittenPageView()
        created.isHidden = true
        created.menuHost = self
        created.backlogs = priorities.backlogs
        created.isResizing = isResizing
        created.showsSidebarButton = !isPanelShown && customSidebar == nil
        created.onOpenInT3 = onOpenThread
        created.onAction = onAction
        created.onAttach = onAttach
        if !micTip.isEmpty { created.composer.mic.toolTip = micTip }
        created.draftStore = draftStore
        wireKittenPage(created)
        addSubview(created, positioned: .below, relativeTo: threadDivider)
        _kittenPage = created
        return created
    }

    var routinesPage: RoutinesPageView {
        if let existing = _routinesPage { return existing }
        let created = RoutinesPageView()
        created.showsSidebarButton = isNarrow && customSidebar == nil
        wireRoutinesPage(created)
        _routinesPage = created
        return created
    }

    var usagePage: UsagePageView {
        if let existing = _usagePage { return existing }
        let created = UsagePageView()
        created.showsSidebarButton = isNarrow && customSidebar == nil
        created.onShowSidebar = { [weak self] in self?.showSidebarFromHeader() }
        _usagePage = created
        return created
    }

    var isUsageOpen: Bool { customPage != nil && customPage === _usagePage }

    private var isShowingStripPage: Bool {
        guard let customPage else { return false }
        return customPage === _routinesPage || customPage === _usagePage
    }

    private func closeStripPage() {
        if isShowingStripPage { setCustomPage(nil) }
    }

    private func showStripPage() {
        switch activeCustomSection {
        case Self.routinesSectionID:
            setCustomPage(routinesPage)
            if let book { routinesPage.show(book) }
        case Self.usageSectionID:
            setCustomPage(usagePage)
            onUsageOpened?()
        default:
            setCustomPage(nil)
        }
    }

    func openUsage() {
        strip.dismissAccountMenu()
        hideOverlays()
        activeCustomSection = Self.usageSectionID
        if isSettingsOpen { closeSettings() } else { showStripPage() }
        if isNarrow { setSheetOpen(false) }
        updateChrome()
        animateSidebarChange { self.arrange() }
    }

    var shadesPage: ShadesChannelView {
        if let existing = _shadesPage { return existing }
        let created = ShadesChannelView()
        created.isHidden = true
        created.menuHost = self
        created.isResizing = isResizing
        created.showsSidebarButton = !isPanelShown && customSidebar == nil
        created.onOpenInT3 = onOpenThread
        created.onAction = onAction
        created.onAttach = onAttach
        if !micTip.isEmpty { created.composer.mic.toolTip = micTip }
        created.draftStore = draftStore
        wireShadesPage(created)
        addSubview(created, positioned: .below, relativeTo: threadDivider)
        _shadesPage = created
        return created
    }

    var threadPane: ChannelPane {
        if let existing = _threadPane { return existing }
        let created = ChannelPane(role: .thread)
        created.isHidden = true
        created.parts = sharedParts
        created.isResizing = isResizing
        created.showsSidebarButton = !isPanelShown && customSidebar == nil
        created.onShowSidebar = { [weak self] in self?.showSidebarFromHeader() }
        wirePane(created)
        addSubview(created, positioned: .below, relativeTo: threadDivider)
        _threadPane = created
        return created
    }

    var jumpBox: JumpBoxView {
        if let existing = _jumpBox { return existing }
        let created = JumpBoxView()
        created.isHidden = true
        if let plainWords { created.plainWords = plainWords }
        created.onOpen = { [weak self] in self?.jumped(to: $0) }
        created.onClose = { [weak self] in self?.closeJump() }
        created.onFind = { [weak self] in self?.onAction?(.find($0)) }
        addSubview(created, positioned: .above, relativeTo: sheetScrim)
        _jumpBox = created
        return created
    }

    var cheatsheet: CheatsheetView {
        if let existing = _cheatsheet { return existing }
        let created = CheatsheetView()
        created.isHidden = true
        created.onClose = { [weak self] in self.map { Motion.hide($0.cheatsheet, .appearing) } }
        addSubview(created, positioned: .above, relativeTo: sheetScrim)
        _cheatsheet = created
        return created
    }

    var backlogSheet: BacklogSheet {
        if let existing = _backlogSheet { return existing }
        let created = BacklogSheet()
        created.isHidden = true
        created.onClose = { [weak self] in self.map { Motion.hide($0.backlogSheet, .appearing) } }
        addSubview(created, positioned: .above, relativeTo: sheetScrim)
        _backlogSheet = created
        return created
    }

    var inWindowSettings: InWindowSettingsController {
        if let existing = _inWindowSettings { return existing }
        let created = InWindowSettingsController()
        wireInWindowSettings(created)
        onConfigureSettings?(created.page)
        _inWindowSettings = created
        return created
    }

    private(set) var customSidebar: NSView?
    private var customSidebarHidesStrip = false
    private(set) var customPage: NSView?
    var isShowingCustomPage: Bool { customPage != nil }

    private(set) var selection: ChannelSelection = .activity
    private(set) var activeSection: AppSection = .activity
    private var lastPanelSection: AppSection = .kittens
    private(set) var activeCustomSection: String?
    private(set) var isSheetOpen = false
    private var kittensDirty = true
    private var threadsDirty = true
    private var wasNarrow = false
    private var isDraggingEdge = false
    private var owesSeen = false

    private(set) var book: ChannelBook?
    var readPriorities: ([Kitten]) -> Priorities = { _ in Priorities() }
    private(set) var priorities = Priorities()
    var history: [ChannelSelection] = [.activity]
    var historyIndex = 0
    var isTravelling = false
    var onCloseWindow: (() -> Void)?
    var onUnhandledEscape: (() -> Bool)?
    var onSettings: (() -> Void)?
    var onUsageOpened: (() -> Void)?
    var onUsageClosed: (() -> Void)?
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
               (_kittensPanel.map { responder.isDescendant(of: $0) } == true)
               || (_threadsPanel.map { responder.isDescendant(of: $0) } == true) {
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
            loadedPanes.forEach { $0.onOpenThread = onOpenThread }
            _kittenPage?.onOpenInT3 = onOpenThread
            _shadesPage?.onOpenInT3 = onOpenThread
        }
    }
    var onCopy: ((String) -> Void)? { didSet { loadedPanes.forEach { $0.onCopy = onCopy } } }
    var onAction: ((MessagesAction) -> Void)? {
        didSet {
            loadedPanes.forEach { $0.onAction = onAction }
            _kittenPage?.onAction = onAction
            _shadesPage?.onAction = onAction
        }
    }
    var onOpenLink: ((URL) -> Void)? { didSet { loadedPanes.forEach { $0.onOpenLink = onOpenLink } } }
    var onShowOnPhone: ((String) -> Void)? { didSet { loadedPanes.forEach { $0.onShowOnPhone = onShowOnPhone } } }
    var fetchWorkspaceFile: ((_ threadID: String, _ path: String) async -> WorkspaceFileData?)? {
        didSet { loadedPanes.forEach { $0.fetchWorkspaceFile = fetchWorkspaceFile } }
    }
    var fetchAttachment: ((_ threadID: String, _ attachmentID: String, _ maxBytes: Int) async -> DownloadedAttachment?)? {
        didSet { loadedPanes.forEach { $0.fetchAttachment = fetchAttachment } }
    }
    var onOpenExternalAttachment: ((_ name: String, _ data: Data, _ mimeType: String?) -> Void)? {
        didSet { loadedPanes.forEach { $0.onOpenExternalAttachment = onOpenExternalAttachment } }
    }
    var onAttach: ((ChannelComposer, NSView) -> Void)? {
        didSet {
            loadedPanes.forEach { $0.onAttach = onAttach }
            _kittenPage?.onAttach = onAttach
            _shadesPage?.onAttach = onAttach
        }
    }
    var onMic: (() -> Void)?
    var onFinishDictation: (() -> Void)?
    var onStopListening: (() -> Void)?
    var onStopDictationAndSend: (() -> Void)?
    var micTip = "" {
        didSet {
            loadedPanes.forEach { $0.composer.mic.toolTip = micTip }
            _kittenPage?.composer.mic.toolTip = micTip
            _shadesPage?.composer.mic.toolTip = micTip
        }
    }
    var draftStore: DraftStore? {
        didSet {
            loadedPanes.forEach { $0.draftStore = draftStore }
            _kittenPage?.draftStore = draftStore
            _shadesPage?.draftStore = draftStore
        }
    }

    private var loadedPanes: [ChannelPane] { [_pane, _threadPane].compactMap { $0 } }
    private var loadedSpeechTargets: [any SpeechComposerTarget] {
        var list: [any SpeechComposerTarget] = []
        if let _threadPane { list.append(_threadPane) }
        if let _shadesPage { list.append(_shadesPage) }
        if let _kittenPage { list.append(_kittenPage) }
        if let _pane { list.append(_pane) }
        return list
    }

    var isNarrow: Bool { bounds.width < Self.narrowBreakpoint }

    var isPanelShown: Bool {
        if customSidebar != nil { return !isNarrow }
        return !isNarrow && !isSidebarHidden && activeSection.hasPanel && activeCustomSection == nil
    }

    var isAccountMenuOpen: Bool { strip.openAccountMenu != nil }

    var activeComposer: ChannelComposer? {
        if let p = _threadPane, !p.isHidden { return p.composer }
        if let p = _shadesPage, !p.isHidden { return p.composer }
        if let p = _kittenPage, !p.isHidden { return p.composer }
        if let p = _pane, !p.isHidden { return p.composer }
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

        addSubview(panelBackdrop)
        addSubview(topDragArea)
        addSubview(banners)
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

        threadDivider.isHidden = true
        threadEdge.isHidden = true
        sidebarEdge.onDrag = { [weak self] x in self?.dragSidebarEdge(to: x) }
        sidebarEdge.onClick = { [weak self] in self?.toggleSidebar() }
        sidebarEdge.onResizing = { [weak self] in self?.isResizing = $0 }
        threadEdge.onDrag = { [weak self] x in self?.dragThreadEdge(to: x) }
        threadEdge.onResizing = { [weak self] in self?.isResizing = $0 }

        strip.menuHost = self
        strip.extraSections = [
            SectionStrip.CustomSection(
                id: Self.routinesSectionID,
                title: CatWords.routinesTitle,
                symbol: "clock.arrow.circlepath"
            ),
        ]

        wireStrip()
        wireBanners()
        registerForDraggedTypes(Drop.types)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func wirePane(_ pane: ChannelPane) {
        pane.onOpenThread = onOpenThread
        pane.onCopy = onCopy
        pane.onAction = onAction
        pane.onOpenLink = onOpenLink
        pane.onShowOnPhone = onShowOnPhone
        pane.fetchWorkspaceFile = fetchWorkspaceFile
        pane.fetchAttachment = fetchAttachment
        pane.onOpenExternalAttachment = onOpenExternalAttachment
        pane.onAttach = onAttach
        if !micTip.isEmpty { pane.composer.mic.toolTip = micTip }
        pane.draftStore = draftStore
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

    private func wireKittenPage(_ kittenPage: KittenPageView) {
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

    private func wireRoutinesPage(_ routinesPage: RoutinesPageView) {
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

    private func wireActivityPage(_ activityPage: ActivityPageView) {
        activityPage.onOpen = { [weak self] thread, place, typing, report in
            self?.open(thread: thread, from: place, typing: typing, replyingTo: report)
        }
        activityPage.onOpenInT3 = { [weak self] id in self?.onOpenThread?(id) }
        activityPage.onAction = { [weak self] action in self?.onAction?(action) }
        activityPage.onShowSidebar = { [weak self] in self?.showSidebarFromHeader() }
        activityPage.onAnswerQuestion = { [weak self] question in self?.presentAnswerDialog(for: question) }
        activityPage.onAnswerChoice = { [weak self] entry in self?.presentChoiceDialog(for: entry) }
        activityPage.inProgressRowActions = { [weak self, weak activityPage] thread, _ in
            guard let self, let book = self.book, let activityPage else { return [] }
            if book.canStop(thread: thread.id) {
                return [ActivityRowAction(title: CatWords.stop, style: .outlined) { [weak self] in
                    self?.onAction?(.stopThread(thread.id))
                }]
            }
            if book.canCarryOn(thread, at: activityPage.now()) {
                return [ActivityRowAction(title: CatWords.carryOn, style: .outlined) { [weak self] in
                    self?.onAction?(.carryOn(thread.id))
                }]
            }
            return []
        }
        activityPage.inProgressHeaderAction = { [weak self, weak activityPage] book in
            guard let self, let activityPage else { return nil }
            let eligible = book.carryOnAllEligible(at: activityPage.now())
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
                    shown: entry.shown,
                    title: entry.idea.idea,
                    detail: CatWords.ideaDetail(entry.idea),
                    review: CatWords.ideaReview(entry.idea),
                    metadata: meta,
                    actions: [
                        ActivityRowAction(title: CatWords.no, style: .text) { [weak self] in
                            self?.onAction?(.inbox(.dismissIdea(entry.shown)))
                        },
                        ActivityRowAction(title: CatWords.later, style: .outlined) { [weak self] in
                            self?.onAction?(.inbox(.deferIdea(entry.shown)))
                        },
                        ActivityRowAction(title: CatWords.doIt, style: .outlined) { [weak self] in
                            self?.onAction?(.inbox(.doIdea(entry.shown)))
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

    private func wireInWindowSettings(_ inWindowSettings: InWindowSettingsController) {
        inWindowSettings.page.menuHost = self
        inWindowSettings.onClose = { [weak self] in self?.closeSettings() }
        inWindowSettings.page.onShowSidebar = { [weak self] in self?.showSidebarFromHeader() }
        inWindowSettings.sidebar.onSelect = { [weak self] section in
            self?._inWindowSettings?.select(section)
            if self?.isNarrow == true { self?.setSheetOpen(false) }
        }
    }

    var isSettingsOpen: Bool {
        guard let page = _inWindowSettings?.page else { return false }
        return customPage === page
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

    func refreshPermissions() {
        if isSettingsOpen { _inWindowSettings?.refreshPermissions() }
    }

    func closeSettings() {
        guard isSettingsOpen else { return }
        if isSheetOpen { setSheetOpen(false) }
        setCustomSidebar(nil)
        showStripPage()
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
            askedAge: CatWords.age(of: entry.at, now: _activityPage?.now() ?? Date()),
            canViewThread: canView
        )
        dialog.onChooseOption = { [weak self] option in
            self?.onAction?(.inbox(.choose(entry.shown, option: option)))
        }
        dialog.onReplyOwnWords = { [weak self] in
            let place: ChannelPlace = (book.home(ofThread: entry.threadID) ?? kitten.map(ChannelID.of)).map(ChannelPlace.channel) ?? .activity
            self?.open(thread: entry.threadID, from: place, typing: true, replyingTo: entry)
        }
        dialog.onIgnoreChoice = { [weak self] in
            self?.onAction?(.inbox(.ignore(entry.shown)))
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

    var hasBlockingModalPreview: Bool {
        if let p = _threadPane, !p.isHidden, p.filePreview != nil || p.lightbox != nil { return true }
        if let p = _pane, !p.isHidden, p.filePreview != nil || p.lightbox != nil { return true }
        return false
    }

    @discardableResult
    func pickNewestDecisionKey(_ digit: Int) -> Bool {
        if hasBlockingModalPreview { return false }
        if let answerDialog {
            return answerDialog.pickNumberKey(digit)
        }
        if let p = _threadPane, !p.isHidden {
            return p.pickNewestDecisionKey(digit)
        }
        if let p = _pane, !p.isHidden {
            return p.pickNewestDecisionKey(digit)
        }
        return false
    }

    private func wireShadesPage(_ shadesPage: ShadesChannelView) {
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
        strip.onUsage = { [weak self] in self?.openUsage() }
    }

    private func wireKittensPanel(_ kittensPanel: KittensPanel) {
        kittensPanel.onSelectKitten = { [weak self] id in
            guard let self else { return }
            if self.isNarrow { self.setSheetOpen(false) }
            self.select(ChannelSelection(.channel(id)))
        }
        kittensPanel.onNewThread = { [weak self] id in self?.startNewThread(in: id) }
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
    }

    private func wireThreadsPanel(_ threadsPanel: ThreadsPanel) {
        threadsPanel.onOpenThread = { [weak self] threadID, home in
            guard let self else { return }
            if self.isNarrow { self.setSheetOpen(false) }
            self.open(thread: threadID, from: .channel(home))
        }
        threadsPanel.onNewThread = { [weak self] in
            guard let self else { return }
            self.startNewThread(in: self.selection.channelID ?? .shades)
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

    func startNewThread(in id: ChannelID) {
        if isNarrow { setSheetOpen(false) }
        select(.channel(id))
        if id == .shades {
            shadesPage.focusComposer()
        } else {
            kittenPage.focusComposer()
        }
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
        if banners.setUsageLine(message, symbol: symbol, tone: tone, action: action) {
            arrange()
        }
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
        let leavingUsage = isUsageOpen && view !== _usagePage
        if customPage != nil, view == nil { reportSeenOnceSettled() }
        customPage?.removeFromSuperview()
        customPage = view
        if let view { addSubview(view, positioned: .below, relativeTo: panelEdge) }
        needsLayout = true
        needsDisplay = true
        if leavingUsage { onUsageClosed?() }
    }

    func dismissAccountMenu() {
        strip.dismissAccountMenu()
    }

    func selectSection(_ section: AppSection) {
        strip.dismissAccountMenu()
        let hadPanel = isPanelShown
        let wasCustom = activeCustomSection != nil
        activeCustomSection = nil
        closeStripPage()
        if section.hasPanel {
            if !wasCustom, activeSection == section {
                if isNarrow {
                    setSheetOpen(!isSheetOpen)
                } else {
                    animateSidebarChange { self.isPanelShown ? self.hidePanel() : self.showPanel() }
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
            showStripPage()
            onAction?(.refreshRoutines)
        } else {
            closeStripPage()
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
                self.hidePanel()
            } else {
                self.showPanel()
            }
        }
    }

    private func showPanel() {
        if !activeSection.hasPanel { activeSection = lastPanelSection }
        activeCustomSection = nil
        closeStripPage()
        if isSidebarHidden { isSidebarHidden = false } else { updateChrome() }
    }

    private func hidePanel() {
        if selection.place == .activity { activeSection = .activity }
        isSidebarHidden = true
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
        Motion.layout(.sidebar, in: self) {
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
                updateChrome()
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
            _pane?.isResizing = isResizing
            _threadPane?.isResizing = isResizing
            _kittenPage?.isResizing = isResizing
            _shadesPage?.isResizing = isResizing
            _kittensPanel?.isResizing = isResizing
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
            hidePanel()
            isDraggingEdge = false
            arrange()
            return
        }
        if !isPanelShown { showPanel() }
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
        _activityPage?.showsSidebarButton = isNarrow && customSidebar == nil
        _inWindowSettings?.page.showsSidebarButton = isNarrow && isSettingsOpen
        _pane?.showsSidebarButton = wantsSidebarButton
        _kittenPage?.showsSidebarButton = wantsSidebarButton
        _routinesPage?.showsSidebarButton = isNarrow && customSidebar == nil
        _usagePage?.showsSidebarButton = isNarrow && customSidebar == nil
        _shadesPage?.showsSidebarButton = wantsSidebarButton
        _threadPane?.showsSidebarButton = wantsSidebarButton

        if let customPage {
            _activityPage?.isHidden = true
            _pane?.isHidden = true
            _kittenPage?.isHidden = true
            _shadesPage?.isHidden = true
            _threadPane?.isHidden = true
            threadDivider.isHidden = true
            threadEdge.isHidden = true
            if customPage.frame != contentRect { customPage.frame = contentRect }
        } else if selection.thread != nil {
            _activityPage?.isHidden = true
            _pane?.isHidden = true
            _kittenPage?.isHidden = true
            _shadesPage?.isHidden = true
            threadDivider.isHidden = true
            threadEdge.isHidden = true
            let page = threadPane
            page.isHidden = false
            if page.frame != contentRect { page.frame = contentRect }
        } else if selection.channelID == .shades {
            _activityPage?.isHidden = true
            _pane?.isHidden = true
            _kittenPage?.isHidden = true
            _threadPane?.isHidden = true
            threadDivider.isHidden = true
            threadEdge.isHidden = true
            let page = shadesPage
            page.isHidden = false
            if page.frame != contentRect { page.frame = contentRect }
        } else if selection.channelID != nil {
            _activityPage?.isHidden = true
            _pane?.isHidden = true
            _shadesPage?.isHidden = true
            _threadPane?.isHidden = true
            threadDivider.isHidden = true
            threadEdge.isHidden = true
            let page = kittenPage
            page.isHidden = false
            if page.frame != contentRect { page.frame = contentRect }
        } else if selection.place == .activity {
            _pane?.isHidden = true
            _kittenPage?.isHidden = true
            _shadesPage?.isHidden = true
            _threadPane?.isHidden = true
            threadDivider.isHidden = true
            threadEdge.isHidden = true
            let page = activityPage
            page.isHidden = false
            if page.frame != contentRect { page.frame = contentRect }
        } else {
            _activityPage?.isHidden = true
            _kittenPage?.isHidden = true
            _shadesPage?.isHidden = true
            _threadPane?.isHidden = true
            threadDivider.isHidden = true
            threadEdge.isHidden = true
            let page = pane
            page.isHidden = false
            if page.frame != contentRect { page.frame = contentRect }
        }

        if panelEdge.frame != panel { panelEdge.frame = panel }
        if let box = _jumpBox, !box.isHidden, box.frame != bounds { box.frame = bounds }
        if let sheet = _cheatsheet, !sheet.isHidden, sheet.frame != bounds { sheet.frame = bounds }
        if let sheet = _backlogSheet, !sheet.isHidden, sheet.frame != bounds { sheet.frame = bounds }
        if let answerDialog, answerDialog.frame != bounds { answerDialog.frame = bounds }
    }

    private func layoutSidebarContents(showsPanel: Bool) {
        let hostBounds = sidebarHost.bounds
        if let customSidebar {
            strip.isHidden = customSidebarHidesStrip
            _kittensPanel?.isHidden = true
            _threadsPanel?.isHidden = true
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
        if shownSection == .kittens {
            let panel = kittensPanel
            panel.isHidden = false
            _threadsPanel?.isHidden = true
            if panel.frame != panelFrame { panel.frame = panelFrame }
            refreshKittensIfNeeded()
        } else if shownSection == .threads {
            let panel = threadsPanel
            panel.isHidden = false
            _kittensPanel?.isHidden = true
            if panel.frame != panelFrame { panel.frame = panelFrame }
            refreshThreadsIfNeeded()
        } else {
            _kittensPanel?.isHidden = true
            _threadsPanel?.isHidden = true
        }
    }

    private func updateChrome() {
        guard let book else { return }
        let isListOverPage = isNarrow && isSheetOpen
        strip.show(book, activeSection: activeSection, activeCustomID: isListOverPage ? nil : activeCustomSection, panelVisible: isPanelShown || isListOverPage)
        refreshActivePanel()
    }

    private func refreshActivePanel() {
        let showPanel = isPanelShown || (isNarrow && isSheetOpen)
        if _kittensPanel?.isHidden == false || (showPanel && activeSection == .kittens) {
            refreshKittensIfNeeded()
        }
        if _threadsPanel?.isHidden == false || (showPanel && activeSection == .threads) {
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

    func show(_ book: ChannelBook, selecting initialSelection: ChannelSelection? = nil) {
        let isFresh = self.book == nil
        self.book = book
        if let initialSelection {
            if initialSelection != selection {
                selection = initialSelection
                keptUnread = []
                if !isTravelling, initialSelection != history[historyIndex] {
                    history = Array(history[...historyIndex].suffix(Self.historyKept - 1)) + [initialSelection]
                    historyIndex = history.count - 1
                }
            }
            activeCustomSection = nil
            if isSettingsOpen { closeSettings() }
            syncSection(for: initialSelection)
        }
        draftStore?.migrate(started: book.started)
        if let thread = selection.thread, let started = book.started[thread] { selection.thread = started }
        kittensDirty = true
        threadsDirty = true
        banners.show(book: book, focus: priorities.focus)
        updateChrome()
        arrange()
        if let routines = _routinesPage, customPage === routines {
            routines.show(book)
        } else if selection.thread != nil {
            threadPane.show(selection, in: book, isNewSelection: isFresh || initialSelection != nil)
        } else if selection.channelID == .shades {
            shadesPage.show(in: book, isNewSelection: isFresh || initialSelection != nil)
        } else if let channelID = selection.channelID {
            kittenPage.show(channelID, in: book, isNewSelection: isFresh || initialSelection != nil)
        } else if selection.place == .activity {
            activityPage.show(book)
        } else {
            pane.show(selection, in: book, isNewSelection: isFresh || initialSelection != nil)
        }
        _threadPane?.syncMigratedDrafts(book.started)
        _threadPane?.sendParkedQueues(in: book)
        (plainWords ?? _jumpBox?.plainWords)?.readAhead(book)
        if let box = _jumpBox, !box.isHidden { box.update(book) }
        reportSeen()
    }

    private func reportSeen() {
        guard customPage == nil else { return }
        owesSeen = false
        onSeen?(selection)
    }

    private func reportSeenOnceSettled() {
        owesSeen = true
        DispatchQueue.main.async { [weak self] in
            if self?.owesSeen == true { self?.reportSeen() }
        }
    }

    func refreshPriorities(for upcomingBook: ChannelBook? = nil, triggersLayout: Bool = true) {
        guard let book = upcomingBook ?? self.book else { return }
        let read = readPriorities(book.statuses.map(\.kitten))
        guard read != priorities else { return }
        priorities = read
        banners.show(book: book, focus: read.focus)
        _pane?.backlogs = read.backlogs
        _kittenPage?.backlogs = read.backlogs
        if let sheet = _backlogSheet, !sheet.isHidden, let kitten = sheet.kitten {
            sheet.show(read.backlogs[kitten] ?? Backlog(), of: kitten, named: book.name(of: ChannelID.kitten(kitten)))
        }
        if triggersLayout { needsLayout = true }
    }

    func showBacklog(of kitten: String) {
        refreshPriorities()
        guard let book else { return }
        closeJump()
        _cheatsheet?.isHidden = true
        let sheet = backlogSheet
        sheet.frame = bounds
        sheet.show(priorities.backlogs[kitten] ?? Backlog(), of: kitten, named: book.name(of: ChannelID.kitten(kitten)))
        Motion.show(sheet, .appearing)
    }

    func select(_ selection: ChannelSelection) {
        let old = self.selection
        if old.thread != selection.thread {
            _threadPane?.dismissFilePreview(restoreFocus: false)
            _threadPane?.dismissLightbox()
        }
        if old.place != selection.place {
            _pane?.dismissFilePreview(restoreFocus: false)
            _pane?.dismissLightbox()
        }
        if old.thread != nil, selection.thread == nil { _threadPane?.flushDraft() }
        if old.thread == nil, old.channelID == .shades, (selection.thread != nil || selection.channelID != .shades) {
            _shadesPage?.flushDraft()
        } else if old.thread == nil, old.channelID != nil, (selection.thread != nil || selection.channelID != old.channelID) {
            _kittenPage?.flushDraft()
        }
        self.selection = selection
        if selection.thread != old.thread { _threadPane?.leaveThread() }
        if selection != old { keptUnread = [] }
        if selection.place != old.place { _backlogSheet?.isHidden = true }
        if !isTravelling, selection != history[historyIndex] {
            history = Array(history[...historyIndex].suffix(Self.historyKept - 1)) + [selection]
            historyIndex = history.count - 1
        }
        syncSection(for: selection)
        _kittensPanel?.select(selection)
        _threadsPanel?.select(thread: selection.thread)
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
        reportSeen()
    }

    private func syncSection(for selection: ChannelSelection) {
        activeCustomSection = nil
        closeStripPage()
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
        _threadPane?.flushDraft()
        if let textView = _threadPane?.composer.textView, window?.firstResponder === textView { window?.makeFirstResponder(nil) }
        select(selection.closed)
    }

    func flushDrafts() {
        loadedPanes.forEach { $0.flushDraft() }
        _kittenPage?.flushDraft()
        _shadesPage?.flushDraft()
    }

    func keepWhatWasHeard() {
        loadedSpeechTargets.forEach { $0.composer.clearDictationState() }
    }

    var typingTarget: (any SpeechComposerTarget)? {
        loadedSpeechTargets.first { target in
            guard let view = target as? NSView else { return false }
            return !view.isHidden && window?.firstResponder === target.composer.textView && target.composer.target != nil
        }
    }

    var typingPane: ChannelPane? {
        typingTarget as? ChannelPane
    }

    func showListening(in listening: (any SpeechComposerTarget)?) {
        loadedSpeechTargets.forEach { $0.composer.mic.showListening($0 === listening) }
    }

    func restyle() {
        strip.restyle()
        _kittensPanel?.restyle()
        _threadsPanel?.restyle()
        banners.restyle()
        loadedPanes.forEach { $0.restyle() }
        _kittenPage?.restyle()
        _routinesPage?.restyle()
        _usagePage?.restyle()
        _activityPage?.restyle()
        _inWindowSettings?.restyle()
        _shadesPage?.restyle()
        panelBackdrop.needsDisplay = true
        threadDivider.needsDisplay = true
        panelEdge.needsDisplay = true
        _jumpBox?.needsLayout = true
        _jumpBox?.needsDisplay = true
        needsLayout = true
        arrange()
        _cheatsheet?.needsDisplay = true
        _backlogSheet?.needsLayout = true
        _backlogSheet?.needsDisplay = true
        _backlogSheet?.list.needsDisplay = true
        kittensDirty = true
        threadsDirty = true
        updateChrome()
        needsLayout = true
        needsDisplay = true
    }

    private func box(for drag: NSDraggingInfo) -> ChannelComposer? {
        let point = convert(drag.draggingLocation, from: nil)
        var views: [(NSView, ChannelComposer)] = []
        if let p = _threadPane { views.append((p, p.composer)) }
        if let p = _shadesPage { views.append((p, p.composer)) }
        if let p = _kittenPage { views.append((p, p.composer)) }
        if let p = _pane { views.append((p, p.composer)) }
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
    private var timesStoodStill = false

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
            view.savedExpandedKittens = Set(saved)
        }
        view.onKittensExpandedChanged = { keys in
            defaults?.set(keys.sorted(), forKey: Self.expandedKittensKey)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(appBecameActive), name: NSApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(flushDrafts), name: NSApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(flushDrafts), name: NSApplication.willTerminateNotification, object: nil)
    }

    func show(_ book: ChannelBook, selecting selection: ChannelSelection? = nil, centeredIn visible: NSRect) {
        isOpen = true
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
        view.refreshPriorities(for: book, triggersLayout: false)
        view.show(book, selecting: selection)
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

    var visibleWindowID: CGWindowID? {
        guard isOpen,
              window.isVisible,
              !window.isMiniaturized,
              window.isOnActiveSpace,
              window.occlusionState.contains(.visible),
              window.windowNumber > 0,
              FrontWindow.isOnScreen(window.windowNumber)
        else { return nil }
        return CGWindowID(window.windowNumber)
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
        view.keepWhatWasHeard()
        view.flushDrafts()
        isOpen = false
        keepTimes(whileSeen: false)
        Opal.forgetKept()
        onClose?()
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        updateTimer()
    }

    @objc private func appBecameActive() {
        view.refreshPermissions()
        if window.isKeyWindow { onBecomeFront?() }
    }

    @objc private func flushDrafts() {
        view.flushDrafts()
    }

    private func updateTimer() {
        keepTimes(whileSeen: window.isVisible && window.occlusionState.contains(.visible))
    }

    func keepTimes(whileSeen isSeen: Bool) {
        guard isSeen else {
            if clock != nil { timesStoodStill = true }
            clock?.invalidate()
            clock = nil
            return
        }
        guard clock == nil else { return }
        if timesStoodStill {
            timesStoodStill = false
            refreshTimes()
        }
        let clock = Timer(timeInterval: Self.timeRefreshSeconds, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshTimes() }
        }
        clock.tolerance = Self.timeRefreshSeconds / 10
        RunLoop.main.add(clock, forMode: .common)
        self.clock = clock
    }

    func refreshTimes() {
        view.loadedActivityPage?.refreshTimes()
        view.loadedPane?.refreshTimes()
        view.loadedKittenPage?.refreshTimes()
        view.loadedShadesPage?.refreshTimes()
        view.loadedRoutinesPage?.refreshTimes()
        view.loadedThreadPane?.refreshTimes()
        view.refreshPriorities()
    }
}
