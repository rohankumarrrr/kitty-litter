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
    let bubble = BubbleController()
    let input = InputPanel()
    let pill = SayPill()
    let kittens = KittenPanel()
    let channels = ChannelsWindow(defaults: NeverInFront.isKept ? nil : .standard)
    let settingsPanel = SettingsPanel()
    let recentFiles = RecentFiles()
    let pairing = PairingPanel()
    let menuBar = MenuBar()
    weak var controller: AppController? {
        didSet {
            if let plainWords = controller?.plainWords {
                channels.view.jumpBox.plainWords = plainWords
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
        bubble.anchor = { [weak self] in
            guard let self else { return (.zero, .zero) }
            let frame = self.input.isVisible ? self.input.frame
                : self.kittens.isVisible ? self.kittens.frame
                : self.cat.destinationFrame
            return (frame, self.cat.visibleFrame)
        }
        bubble.onDismiss = { [weak self] byClick in self?.controller?.bubbleDismissed(byClick: byClick) }
        bubble.onEscape = { [weak self] in self?.handleEscape(from: .local) }
        bubble.onVisibilityChange = { [weak self] in self?.updateEscape() }
        bubble.view.onAction = { [weak self] action in self?.controller?.bubbleAction(action) }
        bubble.view.opensInMessages = { [weak self] in self?.controller?.opensInMessages($0) == true }
        bubble.view.kittenColor = { [weak self] in self?.controller?.kittenColor(ofThread: $0) }

        input.anchor = { [weak self] in
            guard let self else { return (.zero, .zero) }
            return (self.cat.destinationFrame, self.cat.visibleFrame)
        }
        input.onLayout = { [weak self] in
            guard let self else { return }
            self.bubble.reposition()
            self.pill.follow(self.pillAnchor, in: self.cat.visibleFrame)
            self.updateEscape()
        }

        cat.onMove = { [weak self] in
            guard let self else { return }
            self.pill.follow(self.pillAnchor, in: self.cat.visibleFrame)
            self.input.reposition()
            self.kittens.reposition()
            self.bubble.reposition()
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

        kittens.anchor = { [weak self] in
            guard let self else { return (.zero, .zero) }
            return (self.cat.destinationFrame, self.cat.visibleFrame)
        }
        kittens.onOpen = { [weak self] status in self?.controller?.kittenPressed(status) }
        kittens.onChange = { [weak self] in
            self?.bubble.reposition()
            self?.updateEscape()
        }

        channels.onClose = { [weak self] in self?.controller?.channelsClosed() }
        channels.onBecomeFront = { [weak self] in
            guard let self, self.isChannelsSeen else { return }
            self.controller?.macSaw(self.channels.view.selection, keepingUnread: self.channels.view.keptUnread)
        }
        channels.view.onOpenThread = { [weak self] id in self?.controller?.openThread(id) }
        channels.view.onCopy = { [weak self] text in self?.copyToPasteboard(text) }
        channels.view.onOpenLink = { NSWorkspace.shared.open($0) }
        channels.view.onAction = { [weak self] action in self?.controller?.messagesAction(action) }
        channels.view.onSeen = { [weak self] selection in
            guard let self, self.isChannelsSeen else { return }
            self.controller?.macSaw(selection, keepingUnread: self.channels.view.keptUnread)
        }
        channels.view.onShowOnPhone = { [weak self] id in self?.controller?.showOnPhonePressed(id) }
        channels.view.onAttach = { [weak self] composer, anchor in self?.showRecentFiles(for: composer, under: anchor) }
        channels.view.onMic = { [weak self] in self?.controller?.micPressed(in: .messages) }
        channels.view.onFinishDictation = { [weak self] in self?.controller?.finishDictationInMessages(send: false) }
        channels.view.onStopListening = { [weak self] in self?.controller?.cancelListening() }
        channels.view.onStopDictationAndSend = { [weak self] in self?.controller?.finishDictationInMessages(send: true) }
        input.onMic = { [weak self] in self?.controller?.micPressed(in: .ask) }
        input.onEscape = { [weak self] in self?.handleEscape(from: .local) }
        channels.view.onCloseWindow = { [weak self] in self?.channels.window.close() }
        channels.view.onUnhandledEscape = { [weak self] in self?.handleEscape(from: .local) ?? false }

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
        pairing.onClose = { [weak self] in
            self?.controller?.pairingClosed()
            self?.updateEscape()
        }

        channels.view.onSettings = { [weak self] in self?.controller?.settingsPressed(overMessages: true) }
        let settingsPage = channels.view.inWindowSettings.page
        settingsPage.onChange = { [weak self] in self?.controller?.settingsEdited($0) }
        settingsPage.onDoNotDisturb = { [weak self] in self?.controller?.doNotDisturbPressed() }
        settingsPage.onNotifications = { [weak self] channel, picked in self?.controller?.setNotifications(picked, for: channel) }
        settingsPage.onPairPhone = { [weak self] in self?.controller?.pairPhone() }
        settingsPage.onLockdown = { [weak self] in self?.controller?.lockdownPicked($0) }
        settingsPage.onLockdownOff = { [weak self] in self?.controller?.lockdownOff() }
        settingsPage.onOpenPermission = { [weak self] in self?.openSettings($0) }
        settingsPage.onCheckMyself = { [weak self] in self?.controller?.checkMyselfPressed() }
        settingsPanel.onChange = { [weak self] in self?.controller?.settingsEdited($0) }
        settingsPanel.onDoNotDisturb = { [weak self] in self?.controller?.doNotDisturbPressed() }
        settingsPanel.onNotifications = { [weak self] channel, picked in self?.controller?.setNotifications(picked, for: channel) }
        settingsPanel.onPairPhone = { [weak self] in self?.controller?.pairPhone() }
    }

    func start() {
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
        guard !bubble.isVisible else { return }
        pill.say(word, over: pillAnchor, in: cat.visibleFrame, seconds: Self.wordSeconds)
    }

    func catHold(_ word: String?) {
        guard let word else {
            pill.hide()
            return
        }
        pill.say(word, over: pillAnchor, in: cat.visibleFrame, seconds: nil)
    }

    private var pillAnchor: NSRect { input.isVisible ? input.frame : cat.frame }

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
        input.reposition()
        bubble.reposition()
    }

    func catGoHome() {
        cat.goHome()
        input.reposition()
        bubble.reposition()
    }

    func isOwnWindow(at region: CGRect) -> Bool {
        let point = NSPoint(x: region.midX, y: region.midY)
        let counting = Set(NSApp.windows.filter { $0.isVisible && $0 !== cat.panel && $0 !== pill.panel }.map(\.windowNumber))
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
        if content != nil { pill.hide() }
        bubble.show(content)
    }

    var isPointerOnBubble: Bool { bubble.isVisible && bubble.panel.frame.contains(NSEvent.mouseLocation) }

    var isInputVisible: Bool { input.isVisible }

    func showInput(_ request: InputRequest) {
        input.show(request)
        bubble.reposition()
    }

    func setInputText(_ text: String) {
        input.setText(text)
    }

    func submitInput(_ text: String) {
        input.submit(text)
    }

    func hideInput() {
        input.cancel()
    }

    func showListening(in box: VoiceBox?) {
        input.mic.showListening(box == .ask)
        channels.view.showListening(in: box == .messages ? spokenTarget : nil)
    }

    private func showTalkKey(_ key: HoldKey) {
        let tip = CatWords.speakTip(talkKey: key)
        input.mic.toolTip = tip
        channels.view.micTip = tip
    }

    var isKittensVisible: Bool { kittens.isVisible }

    func showKittens(_ statuses: [KittenStatus]) {
        kittens.show(statuses)
    }

    func hideKittens() {
        kittens.hide()
    }

    var isChannelsOpen: Bool { channels.isOpen }
    var isChannelsInFront: Bool { channels.isInFront }
    var isChannelsSeen: Bool {
        NeverInFront.isKept ? channels.isOpen : (isFrontmost && channels.window.isKeyWindow && channels.isInFront)
    }

    func showChannels(_ book: ChannelBook, selecting selection: ChannelSelection?) {
        channels.show(book, centeredIn: cat.visibleFrame)
        if let selection { channels.view.select(selection) }
    }

    func updateChannels(_ book: ChannelBook) {
        channels.update(book)
    }

    func hideChannels() {
        channels.putAway()
    }

    func flushDrafts() {
        channels.view.flushDrafts()
    }

    func showUsageLine(_ line: String?) {
        channels.view.setUsageLine(line, symbol: "gauge.with.needle", tone: .warning)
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
        channels.window.isKeyWindow && channels.view.typingTarget != nil
    }

    func holdMessagesBox() {
        spokenTarget = channels.view.typingTarget
        spokenTarget?.startSpeaking()
    }

    func streamInMessages(_ text: String) {
        spokenTarget?.streamDictation(text)
    }

    func finishDictationInMessages(_ text: String) {
        spokenTarget?.finishDictation(text)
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
        if !channels.isOpen {
            controller?.channelsPressed(selecting: nil)
        }
        channels.view.openSettings(form)
    }

    func settingsChanged(_ form: SettingsForm) {
        channels.view.updateSettings(form)
        settingsPanel.update(form)
        showTalkKey(form.settings.talkKey)
    }

    func showText(size: TextSize, font: String?) {
        channels.apply(size, font: font)
    }

    func showPairing(_ card: PhonePairingCard?) {
        defer { updateEscape() }
        guard let card else { return pairing.hide() }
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
        input.isVisible || kittens.isVisible || pairing.isVisible || bubble.isVisible
    }

    private func updateEscape() {
        let wanted = bubble.isVisible || kittens.isVisible || pairing.isVisible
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
        if input.panel.isKeyWindow || settingsPanel.panel.isKeyWindow || (isFrontmost && NSApp.keyWindow != nil) { return }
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
            if input.isVisible {
                input.cancel()
            } else if kittens.isVisible {
                kittens.hide()
            } else if pairing.isVisible, !bubble.isVisible {
                pairing.close()
            } else {
                controller?.bubbleDismissed(byClick: false)
            }
        }
    }
}
