import AppKit
import Carbon.HIToolbox
import ShadesContext
import ShadesCore

@MainActor
final class AppStage: CatStage {
    enum EscapeSource: Equatable {
        case hotkey, local, eventTap
    }

    private static let wordSeconds: TimeInterval = 1.2
    private static let escapeDedupeSeconds: TimeInterval = 0.08

    let cat: CatController
    let hotkeys: Hotkeys
    private var _bubble: BubbleController?
    private var _input: InputPanel?
    private var _pill: SayPill?
    private var _kittens: KittenPanel?
    private var _channels: ChannelsWindow?
    private var _settingsPanel: SettingsPanel?
    private var _pairing: PairingPanel?
    let recentFiles = RecentFiles()
    let menuBar = MenuBar()

    var channelsReadPriorities: ([Kitten]) -> Priorities = { _ in Priorities() } {
        didSet { _channels?.view.readPriorities = channelsReadPriorities }
    }
    var channelsDraftStore: DraftStore? {
        didSet { _channels?.view.draftStore = channelsDraftStore }
    }
    private var pendingMicTip = ""
    private var pendingUsageLine: String?
    private var pendingUsageMeter: String?

    var bubble: BubbleController {
        if let existing = _bubble { return existing }
        let created = BubbleController()
        created.anchor = { [weak self] in
            guard let self else { return (.zero, .zero) }
            let frame = self._input?.isVisible == true ? self.input.frame
                : self._kittens?.isVisible == true ? self.kittens.frame
                : self.cat.destinationFrame
            return (frame, self.cat.visibleFrame)
        }
        created.onDismiss = { [weak self] byClick in self?.controller?.bubbleDismissed(byClick: byClick) }
        created.onEscape = { [weak self] in self?.handleEscape(from: .local) }
        created.onVisibilityChange = { [weak self] in self?.updateEscape() }
        created.view.onAction = { [weak self] action in self?.controller?.bubbleAction(action) }
        created.view.opensInMessages = { [weak self] in self?.controller?.opensInMessages($0) == true }
        created.view.kittenColor = { [weak self] in self?.controller?.kittenColor(ofThread: $0) }
        _bubble = created
        return created
    }

    var input: InputPanel {
        if let existing = _input { return existing }
        let created = InputPanel()
        created.anchor = { [weak self] in
            guard let self else { return (.zero, .zero) }
            return (self.cat.destinationFrame, self.cat.visibleFrame)
        }
        created.onLayout = { [weak self] in
            guard let self else { return }
            self._bubble?.reposition()
            self._pill?.follow(self.pillAnchor, in: self.cat.visibleFrame)
            self.updateEscape()
        }
        created.onMic = { [weak self] in self?.controller?.micPressed(in: .ask) }
        created.onEscape = { [weak self] in self?.handleEscape(from: .local) }
        if !pendingMicTip.isEmpty { created.mic.toolTip = pendingMicTip }
        _input = created
        return created
    }

    var pill: SayPill {
        if let existing = _pill { return existing }
        let created = SayPill()
        _pill = created
        return created
    }

    var kittens: KittenPanel {
        if let existing = _kittens { return existing }
        let created = KittenPanel()
        created.anchor = { [weak self] in
            guard let self else { return (.zero, .zero) }
            return (self.cat.destinationFrame, self.cat.visibleFrame)
        }
        created.onOpen = { [weak self] status in self?.controller?.kittenPressed(status) }
        created.onChange = { [weak self] in
            self?._bubble?.reposition()
            self?.updateEscape()
        }
        _kittens = created
        return created
    }

    var settingsPanel: SettingsPanel {
        if let existing = _settingsPanel { return existing }
        let created = SettingsPanel()
        created.onChange = { [weak self] in self?.controller?.settingsEdited($0) }
        created.onDoNotDisturb = { [weak self] in self?.controller?.doNotDisturbPressed() }
        created.onNotifications = { [weak self] channel, picked in self?.controller?.setNotifications(picked, for: channel) }
        created.onPairPhone = { [weak self] in self?.controller?.pairPhone() }
        _settingsPanel = created
        return created
    }

    var pairing: PairingPanel {
        if let existing = _pairing { return existing }
        let created = PairingPanel()
        created.onClose = { [weak self] in
            self?.controller?.pairingClosed()
            self?.updateEscape()
        }
        _pairing = created
        return created
    }

    var channels: ChannelsWindow {
        if let existing = _channels { return existing }
        let created = ChannelsWindow(defaults: NeverInFront.isKept ? nil : .standard)
        created.onClose = { [weak self] in self?.controller?.channelsClosed() }
        created.onBecomeFront = { [weak self] in
            guard let self, self.isChannelsSeen else { return }
            self.controller?.macSaw(self.channels.view.selection, keepingUnread: self.channels.view.keptUnread)
        }
        created.view.readPriorities = channelsReadPriorities
        if let channelsDraftStore { created.view.draftStore = channelsDraftStore }
        if let plainWords = controller?.plainWords { created.view.plainWords = plainWords }
        if !pendingMicTip.isEmpty { created.view.micTip = pendingMicTip }
        if let pendingUsageLine { created.view.setUsageLine(pendingUsageLine, symbol: "gauge.with.needle", tone: .warning) }
        created.view.strip.usageMeter = pendingUsageMeter
        created.view.onOpenThread = { [weak self] id in self?.controller?.openThread(id) }
        created.view.onCopy = { [weak self] text in self?.copyToPasteboard(text) }
        created.view.onOpenLink = { NSWorkspace.shared.open($0) }
        created.view.onAction = { [weak self] action in self?.controller?.messagesAction(action) }
        created.view.onSeen = { [weak self] selection in
            guard let self, self.isChannelsSeen else { return }
            self.controller?.macSaw(selection, keepingUnread: self.channels.view.keptUnread)
        }
        created.view.onShowOnPhone = { [weak self] id in self?.controller?.showOnPhonePressed(id) }
        created.view.fetchWorkspaceFile = { [weak self] threadID, path in
            await self?.controller?.backend.workspaceFile(threadID: threadID, path: path)
        }
        created.view.fetchAttachment = { [weak self] threadID, attachmentID, maxBytes in
            await self?.controller?.backend.attachment(threadID: threadID, id: attachmentID, maxBytes: maxBytes)
        }
        created.view.onOpenExternalAttachment = { [weak self] name, data, mimeType in
            self?.controller?.openExternalAttachment(name: name, data: data, mimeType: mimeType)
        }
        created.view.onAttach = { [weak self] composer, anchor in self?.showRecentFiles(for: composer, under: anchor) }
        created.view.onMic = { [weak self] in self?.controller?.micPressed(in: .messages) }
        created.view.onFinishDictation = { [weak self] in self?.controller?.finishDictationInMessages(send: false) }
        created.view.onStopListening = { [weak self] in self?.controller?.cancelListening() }
        created.view.onStopDictationAndSend = { [weak self] in self?.controller?.finishDictationInMessages(send: true) }
        created.view.onCloseWindow = { [weak self] in self?._channels?.window.close() }
        created.view.onUnhandledEscape = { [weak self] in self?.handleEscape(from: .local) ?? false }
        created.view.onSettings = { [weak self] in self?.controller?.settingsPressed(overMessages: true) }
        created.view.onUsageOpened = { [weak self] in self?.controller?.usagePageOpened() }
        created.view.onUsageClosed = { [weak self] in self?.controller?.usagePageClosed() }
        created.view.onConfigureSettings = { [weak self] settingsPage in
            settingsPage.onChange = { [weak self] in self?.controller?.settingsEdited($0) }
            settingsPage.onDoNotDisturb = { [weak self] in self?.controller?.doNotDisturbPressed() }
            settingsPage.onNotifications = { [weak self] channel, picked in self?.controller?.setNotifications(picked, for: channel) }
            settingsPage.onPairPhone = { [weak self] in self?.controller?.pairPhone() }
            settingsPage.onLockdown = { [weak self] in self?.controller?.lockdownPicked($0) }
            settingsPage.onLockdownOff = { [weak self] in self?.controller?.lockdownOff() }
            settingsPage.onOpenPermission = { [weak self] in self?.openSettings($0) }
            settingsPage.onCheckMyself = { [weak self] in self?.controller?.checkMyselfPressed() }
        }
        _channels = created
        return created
    }

    weak var controller: AppController? {
        didSet {
            if let plainWords = controller?.plainWords {
                _channels?.view.plainWords = plainWords
            }
        }
    }
    var escapeClock: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }

    private var escape: UInt32?
    private var lastEscape: (source: EscapeSource, at: TimeInterval)?
    private var spokenTarget: (any SpeechComposerTarget)?

    init(cat: CatController, hotkeys: Hotkeys? = nil) {
        self.cat = cat
        self.hotkeys = hotkeys ?? .shared

        cat.onMove = { [weak self] in
            guard let self else { return }
            self._pill?.follow(self.pillAnchor, in: self.cat.visibleFrame)
            self._input?.reposition()
            self._kittens?.reposition()
            self._bubble?.reposition()
        }
        cat.onClick = { [weak self] in self?.controller?.catClicked() }
        cat.onShiftClick = { [weak self] in self?.controller?.kittensPressed() }
        cat.onStroke = { [weak self] in self?.catPet() }
        cat.view.registerForDraggedTypes(Drop.types)
        cat.view.onDrop = { [weak self] pasteboard in
            guard let drop = Drop(pasteboard) else {
                self?.controller?.dropped(nil)
                return false
            }
            Task { [weak self] in
                let snapshot = await Task.detached { drop.snapshot() }.value
                self?.controller?.dropped(snapshot)
            }
            return true
        }
        cat.onMenu = { [weak self] point in
            guard let self else { return }
            self.menuBar.popUpMenu(at: point, in: self.cat.view)
        }

        menuBar.onAsk = { [weak self] in self?.controller?.askPressed() }
        menuBar.onFix = { [weak self] in self?.controller?.fixPressed() }
        menuBar.onKittens = { [weak self] in self?.controller?.kittensPressed() }
        menuBar.onMessages = { [weak self] in self?.controller?.channelsPressed() }
        menuBar.messagesSummary = { [weak self] in self?.controller?.messagesMenuLine }
        menuBar.onSettings = { [weak self] in self?.controller?.settingsPressed() }
        menuBar.canPairPhone = { [weak self] in self?.controller?.phone != nil }
        menuBar.onPairPhone = { [weak self] in self?.controller?.pairPhone() }
        menuBar.isDoNotDisturb = { [weak self] in self?.controller?.settings.doNotDisturb == true }
        menuBar.onDoNotDisturb = { [weak self] in self?.controller?.doNotDisturbPressed() }
        menuBar.lockdownKittens = { [weak self] in self?.controller?.loadKittens().filter { !$0.planned } ?? [] }
        menuBar.lockedDownKitten = { [weak self] in self?.controller?.settings.lockdown?.kitten }
        menuBar.onLockdown = { [weak self] in self?.controller?.lockdownPicked($0) }
        menuBar.onLockdownNewThread = { [weak self] in self?.controller?.lockdownNewThread() }
        menuBar.onLockdownOff = { [weak self] in self?.controller?.lockdownOff() }
    }

    func start() {
        cat.attachMonitors()
        if let controller { showTalkKey(controller.settings.talkKey) }
        claim(.ask) { [weak self] in self?.controller?.askPressed() }
        claim(.fix) { [weak self] in self?.controller?.fixPressed() }
        claim(.messages) { [weak self] in self?.controller?.messagesHotkeyPressed() }
        menuBar.installMainMenu()
    }

    private func claim(_ shortcut: Shortcut, run: @escaping () -> Void) {
        if hotkeys.register(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers, handler: run) == nil {
            controller?.shortcutTaken(shortcut.label)
        } else {
            menuBar.held.append(shortcut)
        }
    }

    func catWake() { cat.wake() }

    func catSay(_ word: String) {
        guard _bubble?.isVisible != true else { return }
        pill.say(word, over: pillAnchor, in: cat.visibleFrame, seconds: Self.wordSeconds)
    }

    func catHold(_ word: String?) {
        guard let word else {
            _pill?.hide()
            return
        }
        pill.say(word, over: pillAnchor, in: cat.visibleFrame, seconds: nil)
    }

    private var pillAnchor: NSRect { _input?.isVisible == true ? input.frame : cat.frame }

    func catStatus(_ status: CatStatus) { cat.setStatus(status) }
    func catLevel(_ level: Float) { cat.setLevel(level) }
    func catAgentsBusy(_ busy: Bool) { cat.setAgentsBusy(busy) }
    func catCelebrate() { cat.celebrate() }
    func catDoNotDisturb(_ on: Bool) { cat.setDoNotDisturb(on) }

    func catPet() {
        catSay(cat.pet())
    }

    var pointer: () -> CGPoint = { NSEvent.mouseLocation }

    func catComeToYou(arrived: @escaping () -> Void) {
        let mouse = pointer()
        let spot = CGPoint(x: mouse.x + 28, y: mouse.y - CGFloat(CatArt.points) - 12)
        let close = hypot(spot.x - cat.frame.minX, spot.y - cat.frame.minY) < 120
        cat.run(to: close ? cat.brain.position : spot, arrived: arrived)
    }

    func catRun(toRegion region: CGRect, arrived: @escaping () -> Void) {
        let size = CGSize(width: CatArt.points, height: CatArt.points)
        cat.run(to: ScreenBounds.perch(on: region, size: size, screens: NSScreen.screens.map(\.visibleFrame)), arrived: arrived)
        _input?.reposition()
        _bubble?.reposition()
    }

    func catGoHome() {
        cat.goHome()
        _input?.reposition()
        _bubble?.reposition()
    }

    func isOwnWindow(at region: CGRect) -> Bool {
        let point = NSPoint(x: region.midX, y: region.midY)
        let pillPanel = _pill?.panel
        let counting = Set(NSApp.windows.filter { $0.isVisible && $0 !== cat.panel && $0 !== pillPanel }.map(\.windowNumber))
        let pid = ProcessInfo.processInfo.processIdentifier
        return Self.isOwnWindow(counting: counting, isPassedOver: { number in
            // Outside the repo: for a moment after a window goes, windowNumber(at:) still finds it but CGWindowList doesn't.
            guard let info = (CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(number)) as? [[String: Any]])?.first else { return true }
            return info[kCGWindowOwnerPID as String] as? pid_t == pid
        }, below: { NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: $0) })
    }

    static func isOwnWindow(counting: Set<Int>, isPassedOver: (Int) -> Bool, below: (Int) -> Int) -> Bool {
        var seen: Set<Int> = []
        var number = below(0)
        while number > 0, seen.insert(number).inserted {
            if counting.contains(number) { return true }
            guard isPassedOver(number) else { return false }
            number = below(number)
        }
        return false
    }

    func showBubble(_ content: BubbleContent?) {
        if content != nil { _pill?.hide() }
        if content == nil, _bubble == nil { return }
        bubble.show(content)
    }

    var isPointerOnBubble: Bool { _bubble?.isVisible == true && bubble.panel.frame.contains(NSEvent.mouseLocation) }

    var isInputVisible: Bool { _input?.isVisible == true }

    func showInput(_ request: InputRequest) {
        input.show(request)
        _bubble?.reposition()
    }

    func setInputText(_ text: String) {
        input.setText(text)
    }

    func submitInput(_ text: String) {
        input.submit(text)
    }

    func hideInput() {
        _input?.cancel()
    }

    func showListening(in box: VoiceBox?) {
        _input?.mic.showListening(box == .ask)
        _channels?.view.showListening(in: box == .messages ? spokenTarget : nil)
    }

    private func showTalkKey(_ key: HoldKey) {
        let tip = CatWords.speakTip(talkKey: key)
        pendingMicTip = tip
        _input?.mic.toolTip = tip
        _channels?.view.micTip = tip
    }

    var isKittensVisible: Bool { _kittens?.isVisible == true }

    func showKittens(_ statuses: [KittenStatus]) {
        kittens.show(statuses)
    }

    func hideKittens() {
        _kittens?.hide()
    }

    var isChannelsOpen: Bool { _channels?.isOpen == true }
    var isChannelsInFront: Bool { _channels?.isInFront == true }
    var visibleChannelsWindowID: CGWindowID? { _channels?.visibleWindowID }
    var isViewingChannelsWindow: Bool {
        guard let channels = _channels, channels.visibleWindowID != nil else { return false }
        return isFrontmost && (channels.window.isMainWindow || channels.window.isKeyWindow || channels.isInFront)
    }
    var channelsSelection: ChannelSelection? { _channels?.view.selection }
    var isSearchingChannels: Bool { _channels?.view.isJumpBoxOpen == true }
    var isChannelsOnCustomPage: Bool { _channels?.view.isShowingCustomPage == true }
    var isChannelsSeen: Bool {
        guard let channels = _channels, !channels.view.isShowingCustomPage else { return false }
        return NeverInFront.isKept ? channels.isOpen : (isFrontmost && channels.window.isKeyWindow && channels.isInFront)
    }

    func showChannels(_ book: ChannelBook, selecting selection: ChannelSelection?) {
        channels.show(book, selecting: selection, centeredIn: cat.visibleFrame)
    }

    func updateChannels(_ book: ChannelBook) {
        _channels?.update(book)
    }

    func hideChannels() {
        _channels?.putAway()
    }

    func flushDrafts() {
        _channels?.view.flushDrafts()
    }

    func showUsageLine(_ line: String?) {
        pendingUsageLine = line
        _channels?.view.setUsageLine(line, symbol: "gauge.with.needle", tone: .warning)
    }

    func showUsageMeter(_ meter: String?) {
        pendingUsageMeter = meter
        _channels?.view.strip.usageMeter = meter
    }

    var isUsagePageOpen: Bool { _channels?.view.isUsageOpen == true }

    func showUsage(_ board: UsageBoard) {
        guard let view = _channels?.view, view.isUsageOpen else { return }
        view.usagePage.show(board)
    }

    private func showRecentFiles(for composer: ChannelComposer, under anchor: NSView) {
        if recentFiles.openMenu != nil {
            recentFiles.show([], under: anchor) { _ in }
            return
        }
        guard let find = controller?.recentFiles else { return }
        Task { [weak self, weak composer, weak anchor] in
            let files = await Task.detached { find() }.value
            guard let self, let anchor, anchor.window != nil else { return }
            self.recentFiles.show(files, under: anchor) { picked in
                guard let composer else { return }
                composer.attach(picked.map(Drop.file))
                composer.window?.makeKey()
                composer.window?.makeFirstResponder(composer.textView)
            }
        }
    }

    var isMessagesBoxTyping: Bool {
        _channels?.window.isKeyWindow == true && _channels?.view.typingTarget != nil
    }

    func holdMessagesBox() {
        spokenTarget = _channels?.view.typingTarget
        spokenTarget?.startSpeaking()
    }

    func streamInMessages(_ text: String) {
        spokenTarget?.streamDictation(text)
    }

    func finishDictationInMessages(_ text: String) {
        spokenTarget?.finishDictation(text)
        spokenTarget = nil
    }

    func keepInMessages(_ text: String) {
        spokenTarget?.keepDictation(text)
        spokenTarget = nil
    }

    func sendInMessages(_ text: String) {
        spokenTarget?.spoke(text)
        spokenTarget = nil
    }

    func releaseMessagesBox() {
        spokenTarget?.stopSpeaking()
        spokenTarget = nil
    }

    func showStatus(_ status: String, needsYou: Bool) {
        menuBar.show(status: status, needsYou: needsYou)
    }

    var isFrontmost: Bool { NSApp.isActive }

    func typeInOwnBox(_ text: String) -> Bool {
        guard let box = NSApp.keyWindow?.firstResponder as? NSTextView, box.isEditable else { return false }
        box.insertText(text, replacementRange: box.selectedRange())
        return true
    }

    func showNeedsYou(_ count: Int) {
        let badge = count > 0 ? String(count) : nil
        if NSApp.dockTile.badgeLabel != badge { NSApp.dockTile.badgeLabel = badge }
    }

    func showSettings(_ form: SettingsForm, overMessages: Bool) {
        channels.view.openSettings(form)
        guard !isChannelsOpen else { return }
        controller?.channelsPressed(selecting: nil)
        channels.view.updateSettings(form)
    }

    func settingsChanged(_ form: SettingsForm) {
        _channels?.view.updateSettings(form)
        _settingsPanel?.update(form)
        showTalkKey(form.settings.talkKey)
    }

    func showText(size: TextSize, font: String?) {
        if let channels = _channels {
            channels.apply(size, font: font)
        } else {
            MessagesInk.textSize = size
            MessagesInk.fontFamily = font
        }
    }

    func showPairing(_ card: PhonePairingCard?) {
        defer { updateEscape() }
        guard let card else { return _pairing?.hide() ?? () }
        pairing.show(card, centeredIn: cat.visibleFrame)
    }

    func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func openSettings(_ pane: Permissions.Pane) {
        Permissions.openSettings(pane)
    }

    var hasEscapeTarget: Bool {
        _input?.isVisible == true || _kittens?.isVisible == true || _pairing?.isVisible == true || _bubble?.isVisible == true
    }

    private func updateEscape() {
        let wanted = _bubble?.isVisible == true || _kittens?.isVisible == true || _pairing?.isVisible == true
        if wanted, escape == nil {
            escape = hotkeys.register(keyCode: kVK_Escape, modifiers: 0, exclusive: false) { [weak self] in
                self?.handleEscape(from: .hotkey)
            }
        } else if !wanted, let id = escape {
            hotkeys.unregister(id)
            escape = nil
        }
    }

    func escapeFromEventTap() {
        guard hasEscapeTarget else { return }
        if _input?.panel.isKeyWindow == true || _settingsPanel?.panel.isKeyWindow == true || (isFrontmost && NSApp.keyWindow != nil) { return }
        handleEscape(from: .eventTap)
    }

    @discardableResult
    func handleEscape(from source: EscapeSource) -> Bool {
        let at = escapeClock()
        if let previous = lastEscape, previous.source != source, at - previous.at < Self.escapeDedupeSeconds {
            return false
        }
        guard hasEscapeTarget else { return false }
        lastEscape = (source, at)
        escapePressed()
        return true
    }

    func escapePressed() {
        Motion.byKey {
            if _input?.isVisible == true {
                _input?.cancel()
            } else if _kittens?.isVisible == true {
                _kittens?.hide()
            } else if _pairing?.isVisible == true, _bubble?.isVisible != true {
                _pairing?.close()
            } else {
                controller?.bubbleDismissed(byClick: false)
            }
        }
    }
}
