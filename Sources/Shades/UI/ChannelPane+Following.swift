import AppKit

final class BottomFadeView: QuietView {
    static let fadeHeight: CGFloat = Opal.Space.section * 2
    private let gradient = CAGradientLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        gradient.startPoint = CGPoint(x: 0.5, y: 0)
        gradient.endPoint = CGPoint(x: 0.5, y: 1)
        gradient.colors = [MessagesInk.paper.withAlphaComponent(0).cgColor, MessagesInk.paper.cgColor]
        layer?.addSublayer(gradient)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        guard gradient.frame != bounds else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        CATransaction.commit()
    }
}

final class ScrollToBottomButton: QuietView, FocusUpdating {
    static let side: CGFloat = Opal.Space.row + Opal.Space.tight

    var onPress: (() -> Void)?

    private var hovering = false { didSet { if hovering != oldValue { needsDisplay = true } } }
    private var tracker: NSTrackingArea?
    private let focusRing = QuietFocus.Ring()

    override init(frame frameRect: NSRect) {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.side, height: Self.side))
        wantsLayer = true
        Opal.Lift.menu.raise(self)
        focusRing.install(on: self)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Scroll to bottom")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { QuietFocus.allows(self) }
    override var canBecomeKeyView: Bool { QuietFocus.fullKeyboardAccess() && QuietFocus.isOpen(self) }

    override func becomeFirstResponder() -> Bool {
        QuietFocus.took(self)
        focusChanged()
        return true
    }

    override func resignFirstResponder() -> Bool {
        needsDisplay = true
        focusChanged()
        return true
    }

    func focusChanged() {
        focusRing.update(on: self, rect: bounds, corner: .control, shown: QuietFocus.shows(self))
    }

    override func layout() {
        super.layout()
        Opal.Lift.shape(self, .control)
        focusRing.update(on: self, rect: bounds, corner: .control, shown: QuietFocus.shows(self), animated: false)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        tracker.map(removeTrackingArea)
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracker = area
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onPress?()
    }

    override func keyDown(with event: NSEvent) {
        if QuietFocus.isSpace(event) || event.keyCode == 36 || event.keyCode == 76 {
            Motion.byKey { onPress?() }
            return
        }
        super.keyDown(with: event)
    }

    override func accessibilityPerformPress() -> Bool {
        onPress?()
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        let fill = hovering ? MessagesInk.controlHover : MessagesInk.raised
        Opal.surface(bounds, .control, fill: fill, edge: MessagesInk.line)
        Icon.standard.draw("arrow.down", MessagesInk.text, in: bounds)
    }
}

extension ChannelPane {
    static let resumeDistance: CGFloat = Opal.Space.block * 2 + Opal.Space.large
    static let peekAboveSend: CGFloat = Opal.Space.section

    @discardableResult
    func reveal(_ messageID: String) -> Bool {
        guard let index = items.firstIndex(where: { $0.messageID == messageID }) else { return false }
        while first > index { layOutPageAbove() }
        let frame = frames[index - first]
        isFollowing = false
        sentAnchorMessageID = nil
        scrollOffset = min(max(frame.midY - scroll.contentSize.height / 2, 0), bottomOffset)
        attach()
        updateScrollToBottom()
        updateTranscriptRail()
        views.lazy.compactMap { $0 as? MessageRowView }.first { $0.message.id == messageID }?.flash()
        return true
    }

    var distanceFromBottom: CGFloat {
        document.frame.height - scroll.contentView.bounds.maxY
    }

    var scrollOffset: CGFloat {
        get { scroll.contentView.bounds.minY }
        set {
            scroll.contentView.scroll(to: NSPoint(x: 0, y: newValue))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }

    var visibleHeight: CGFloat { scroll.contentSize.height }

    var hasTextSelection: Bool {
        guard let textView = window?.firstResponder as? NSTextView,
              textView.isDescendant(of: document)
        else { return false }
        return textView.selectedRange().length > 0
    }

    func handleScrollWheel(_ event: NSEvent) {
        guard followsLatest, document.frame.height > visibleHeight else { return }
        if event.scrollingDeltaY > 0 {
            isFollowing = false
            sentAnchorMessageID = nil
            updateScrollToBottom()
        }
    }

    func handleScrollerDrag() {
        guard followsLatest, document.frame.height > visibleHeight else { return }
        isFollowing = false
        sentAnchorMessageID = nil
        updateScrollToBottom()
    }

    @objc func handleSelectionChange(_ notification: Notification) {
        guard followsLatest,
              let textView = notification.object as? NSTextView,
              textView.isDescendant(of: document)
        else { return }
        if textView.selectedRange().length > 0 {
            isFollowing = false
            sentAnchorMessageID = nil
            updateScrollToBottom()
        }
    }

    @objc func scrolled(_ notification: Notification) {
        let current = scrollOffset
        if !isProgrammaticScroll && !isShowing && followsLatest {
            if distanceFromBottom > Self.resumeDistance {
                isFollowing = false
                sentAnchorMessageID = nil
            } else if !hasTextSelection && (current >= lastScrollOffset || distanceFromBottom <= Opal.Space.hair) {
                isFollowing = true
            }
        }
        lastScrollOffset = current
        if attachedRange.isEmpty || abs(current - lastAttachedOffset) >= 320 {
            attach()
        }
        pageIfNeeded()
        if newLine != nil, let book { fadeSeenNewLine(in: book) }
        if newLine != nil || jump != nil { showJump() }
        updateScrollToBottom()
        updateTranscriptRail()
    }

    func showJump() {
        let line = newLine
        let above = line.map { $0.index < first || frames.indices.contains($0.index - first) && frames[$0.index - first].maxY <= scroll.contentView.bounds.minY } ?? false
        guard let line, above, !isHidden else {
            jump.map { Motion.remove($0, .popping) }
            jump = nil
            return
        }
        let title = CatWords.jumpToNew(line.count)
        let button = jump ?? QuietButton(title, style: .filled, size: .small) { [weak self] in self?.jumpToNew() }
        button.retitle(title)
        button.frame.origin = NSPoint(x: ((bounds.width - button.frame.width) / 2).rounded(), y: ChannelHeader.height + Opal.Space.small)
        guard jump == nil else { return }
        Opal.Lift.menu.raise(button)
        addSubview(button, positioned: .above, relativeTo: scroll)
        jump = button
        Motion.show(button, .popping)
    }

    func jumpToNew() {
        guard let line = newLine else { return }
        while first > line.index { layOutPageAbove() }
        guard frames.indices.contains(line.index - first) else { return }
        isFollowing = false
        sentAnchorMessageID = nil
        scrollOffset = min(max(frames[line.index - first].minY - Self.topPad, 0), bottomOffset)
        attach()
        showJump()
        updateScrollToBottom()
        updateTranscriptRail()
    }

    var jumpTitle: String? { jump?.accessibilityLabel() }

    func updateScrollToBottom() {
        let shouldShow = followsLatest
            && !isFollowing
            && distanceFromBottom > Self.resumeDistance
            && !isHidden
            && document.frame.height > visibleHeight
            && scroll.frame.height > BottomFadeView.fadeHeight
        guard shouldShow else {
            if let button = scrollBottomButton {
                Motion.remove(button, .popping)
                scrollBottomButton = nil
            }
            if let fade = bottomFade {
                Motion.remove(fade, .appearing)
                bottomFade = nil
            }
            return
        }

        let fadeFrame = NSRect(
            x: scroll.frame.minX,
            y: scroll.frame.maxY - BottomFadeView.fadeHeight,
            width: scroll.frame.width,
            height: BottomFadeView.fadeHeight
        )
        if let fade = bottomFade {
            if fade.frame != fadeFrame { fade.frame = fadeFrame }
        } else {
            let fade = BottomFadeView(frame: fadeFrame)
            addSubview(fade, positioned: .above, relativeTo: scroll)
            bottomFade = fade
            Motion.show(fade, .appearing)
        }

        let buttonOrigin = NSPoint(
            x: ((bounds.width - ScrollToBottomButton.side) / 2).rounded(),
            y: scroll.frame.maxY - Opal.Space.large - ScrollToBottomButton.side
        )
        if let button = scrollBottomButton {
            if button.frame.origin != buttonOrigin { button.frame.origin = buttonOrigin }
        } else {
            let button = ScrollToBottomButton(frame: .zero)
            button.frame.origin = buttonOrigin
            button.onPress = { [weak self] in self?.scrollToBottom(animated: true) }
            addSubview(button, positioned: .above, relativeTo: bottomFade ?? scroll)
            scrollBottomButton = button
            Motion.show(button, .popping)
        }
    }

    func updateTranscriptRail() {
        let shouldShow = followsLatest
            && !isHidden
            && bounds.width >= TranscriptRail.minimumPaneWidth
            && cachedUserTurns.count >= 2
            && document.frame.height > visibleHeight
            && scroll.frame.height > Opal.Space.section * 2
        guard shouldShow else {
            if transcriptRail != nil {
                transcriptRail?.removeFromSuperview()
                transcriptRail = nil
                showRailPreview(nil)
            }
            return
        }

        let active = activeUserTurnID()
        let rail = transcriptRail ?? {
            let built = TranscriptRail(frame: .zero)
            built.onJump = { [weak self] in self?.jumpToUserTurn($0) }
            built.onPreview = { [weak self] in self?.showRailPreview($0) }
            addSubview(built, positioned: .above, relativeTo: scroll)
            transcriptRail = built
            return built
        }()
        rail.update(turns: cachedRailTurns, version: cachedRailTurnsVersion, activeID: active, viewportHeight: scroll.frame.height)
        let targetOrigin = NSPoint(
            x: Opal.Space.small,
            y: scroll.frame.minY + ((scroll.frame.height - rail.frame.height) / 2).rounded()
        )
        if rail.frame.origin != targetOrigin { rail.frame.origin = targetOrigin }
    }

    func jumpToUserTurn(_ messageID: String) {
        guard let index = items.firstIndex(where: { $0.messageID == messageID }) else { return }
        while first > index { layOutPageAbove() }
        guard frames.indices.contains(index - first) else { return }
        isFollowing = false
        sentAnchorMessageID = nil
        let target = min(max(frames[index - first].minY - Opal.Space.row, 0), bottomOffset)
        isProgrammaticScroll = true
        scrollOffset = target
        isProgrammaticScroll = false
        lastScrollOffset = scrollOffset
        attach()
        updateScrollToBottom()
        updateTranscriptRail()
    }

    private func showRailPreview(_ mark: TranscriptRailMark?) {
        railPreview?.removeFromSuperview()
        railPreview = nil
        guard let mark, let rail = transcriptRail, rail.superview === self else { return }
        let card = TranscriptRailPreview(text: mark.previewText)
        let cardHeight = card.fitHeight()
        let markMidY = rail.frame.minY + mark.frame.midY
        let clampedY = min(
            max(markMidY - cardHeight / 2, scroll.frame.minY + Opal.Space.small),
            max(scroll.frame.maxY - cardHeight - Opal.Space.small, scroll.frame.minY + Opal.Space.small)
        )
        card.frame = NSRect(
            x: rail.frame.maxX + Opal.Space.small,
            y: clampedY.rounded(),
            width: TranscriptRailPreview.cardWidth,
            height: cardHeight
        )
        addSubview(card, positioned: .above, relativeTo: rail)
        railPreview = card
        Motion.show(card, .appearing)
    }

    func rebuildUserTurns() {
        cachedUserTurns = items.enumerated().compactMap { index, item -> (Int, TranscriptRail.Turn)? in
            guard case .channel(let row) = item else { return nil }
            let message: ChannelMessage?
            switch row {
            case .message(let m): message = m
            case .parent(let p): message = p.parent
            case .alsoSent(let m, _, _): message = m
            default: message = nil
            }
            guard let message, message.speaker == .you else { return nil }
            let label = message.text?.trimmingCharacters(in: .whitespacesAndNewlines)
            let preview = (label?.isEmpty == false ? label : message.files.first?.name) ?? CatWords.you
            return (index, TranscriptRail.Turn(messageID: message.id, text: preview))
        }
        cachedRailTurns = cachedUserTurns.map(\.turn)
        cachedRailTurnsVersion &+= 1
    }

    private func activeUserTurnID() -> String? {
        guard !cachedUserTurns.isEmpty else { return nil }
        let cutoff = scrollOffset + Opal.Space.section
        var low = 0
        var high = cachedUserTurns.count
        while low < high {
            let mid = (low + high) / 2
            let index = cachedUserTurns[mid].index
            if index < first {
                low = mid + 1
            } else {
                let viewIndex = index - first
                if frames.indices.contains(viewIndex) && frames[viewIndex].minY <= cutoff {
                    low = mid + 1
                } else {
                    high = mid
                }
            }
        }
        if low > 0 { return cachedUserTurns[low - 1].turn.messageID }
        return cachedUserTurns[0].turn.messageID
    }

    var inSight: [(view: ChannelRowView, above: CGFloat)] {
        let seen = scroll.contentView.bounds
        let count = min(views.count, frames.count)
        let range = visibleRowRange(in: seen, count: count)
        var result: [(view: ChannelRowView, above: CGFloat)] = []
        result.reserveCapacity(range.count)
        for index in range.reversed() {
            guard !(views[index] is OlderRowView) else { continue }
            result.append((views[index], seen.minY - frames[index].minY))
        }
        return result
    }

    func keep(_ anchors: [(view: ChannelRowView, above: CGFloat)]) {
        guard let anchor = anchors.first(where: { anchor in views.contains { $0 === anchor.view } }) else { return }
        while first > 0, let index = views.firstIndex(where: { $0 === anchor.view }), frames[index].minY + anchor.above < 0 {
            layOutPageAbove()
        }
        guard let index = views.firstIndex(where: { $0 === anchor.view }) else { return }
        isProgrammaticScroll = true
        scrollOffset = min(max(frames[index].minY + anchor.above, 0), bottomOffset)
        isProgrammaticScroll = false
        lastScrollOffset = scrollOffset
    }

    var followsLatest: Bool { role == .thread || selection.channelID != nil }

    var isNearBottom: Bool {
        distanceFromBottom <= Self.resumeDistance
    }

    var bottomOffset: CGFloat {
        max(document.frame.height - scroll.contentSize.height, 0)
    }

    func scrollToBottom(animated: Bool = false) {
        isFollowing = true
        let target = bottomOffset
        isProgrammaticScroll = true
        if animated {
            Motion.scroll(scroll.contentView, to: target, .glide) { [weak self] in
                guard let self else { return }
                self.scroll.reflectScrolledClipView(self.scroll.contentView)
                self.isProgrammaticScroll = false
                self.lastScrollOffset = self.scrollOffset
                self.attach()
                self.updateScrollToBottom()
                self.updateTranscriptRail()
            }
        } else {
            scrollOffset = target
            isProgrammaticScroll = false
            lastScrollOffset = scrollOffset
            updateScrollToBottom()
            updateTranscriptRail()
        }
    }

    func glideToSentAnchor(_ messageID: String) {
        guard let index = views.firstIndex(where: { ($0 as? MessageRowView)?.message.id == messageID }),
              frames.indices.contains(index)
        else { return }
        let target = min(max(frames[index].minY - Self.peekAboveSend, 0), bottomOffset)
        isProgrammaticScroll = true
        Motion.scroll(scroll.contentView, to: target, .glide) { [weak self] in
            guard let self else { return }
            self.scroll.reflectScrolledClipView(self.scroll.contentView)
            self.isProgrammaticScroll = false
            self.lastScrollOffset = self.scrollOffset
            self.attach()
            self.updateScrollToBottom()
            self.updateTranscriptRail()
        }
    }
}
