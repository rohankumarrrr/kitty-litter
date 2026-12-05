import AppKit
import ShadesCore

@MainActor
final class BubbleController {
    static let armDelay: TimeInterval = 0.7
    private static let clickAwayGrace: TimeInterval = 1
    private static let noticeClickAwayGrace: TimeInterval = 6

    let panel: QuietPanel
    let view = BubbleView(frame: .zero)
    private(set) var content: BubbleContent?

    var anchor: () -> (frame: NSRect, visible: NSRect) = { (.zero, .zero) }
    var onDismiss: ((_ byClick: Bool) -> Void)?
    var onEscape: (() -> Void)?
    var onVisibilityChange: (() -> Void)?

    private var clickMonitor: Any?
    private var armTimer: Timer?
    private var shownAt = Date.distantPast
    private var said: Set<String> = []
    private var needsShadow = false

    init(panel: QuietPanel? = nil) {
        let panel = panel ?? QuietPanel(allowsKey: true)
        self.panel = panel
        panel.contentView = view
        panel.autorecalculatesKeyViewLoop = true
        panel.onCancel = { [weak self] in
            guard let self else { return }
            if let onEscape = self.onEscape { onEscape() } else { self.onDismiss?(false) }
        }
    }

    var isVisible: Bool { content != nil && panel.isShowing }

    func show(_ content: BubbleContent?) {
        guard let content else {
            hide()
            return
        }
        let sameKind = self.content.map { kindMatches($0, content) } ?? false
        var nextApproval = false
        if case .approval(let shown, _, _)? = self.content, case .approval(let next, _, _) = content {
            nextApproval = shown.id != next.id
        }
        let isNew = !(sameKind && panel.isShowing)
        if case .notice(_, let shown, _, _)? = self.content, case .notice(_, let next, _, _) = content, shown != next {
            shownAt = Date()
        }
        if case .inbox(let shown)? = self.content, case .inbox(let next) = content, shown != next {
            shownAt = Date()
        }
        if let words = content.spoken, words != self.content?.spoken || nextApproval {
            if case .thinking = content { said = [] }
            if said.insert(words).inserted || nextApproval {
                Self.announce(words, priority: content.isUrgent ? .high : .medium)
            }
        }
        self.content = content

        relayout(keepingWidth: !isNew, isNew: isNew)
        if isNew {
            shownAt = Date()
            enter()
            panel.fadeIn()
            view.checkMotion()
            installClickMonitor()
        }
        onVisibilityChange?()
        if isNew || nextApproval { armIfNeeded(content) }
    }

    func reposition() {
        guard panel.isVisible, content != nil else { return }
        let (frame, visible) = anchor()
        let placement = BubbleLayout.place(size: panel.frame.size, over: frame, in: visible)
        apply(placement)
    }

    func hide() {
        content = nil
        said = []
        armTimer?.invalidate()
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        view.stopMotion()
        panel.fadeOut()
        onVisibilityChange?()
    }

    private func enter() {
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        guard !Motion.isReduced, !Motion.isThere(.open) else {
            layer.transform = CATransform3DIdentity
            return
        }
        let offset = view.tailOnTop ? Opal.Space.tight : -Opal.Space.tight
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = CATransform3DMakeTranslation(0, offset, 0)
        CATransaction.commit()
        Motion.change(layer, .open, .shape(CATransform3DIdentity))
    }

    static var onAnnounce: ((String, NSAccessibilityPriorityLevel) -> Void)?

    static func announce(_ words: String, priority: NSAccessibilityPriorityLevel = .medium) {
        onAnnounce?(words, priority)
        NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested, userInfo: [
            .announcement: words,
            .priority: priority.rawValue,
        ])
    }

    private func relayout(keepingWidth: Bool, isNew: Bool) {
        guard let content else { return }
        let (frame, visible) = anchor()
        let limit = max(120, (visible.maxY - frame.maxY) - BubbleLayout.margin)
        let size = view.update(content, keepingWidth: keepingWidth, limitHeight: max(limit, visible.height * 0.4))
        let isStreaming: Bool
        if case .reply(_, let done, _, _, _) = content { isStreaming = !done } else { isStreaming = false }
        apply(BubbleLayout.place(size: size, over: frame, in: visible), invalidateShadow: isNew || !isStreaming)
    }

    private func apply(_ placement: BubbleLayout.Placement, invalidateShadow: Bool = true) {
        let tailChanged = view.tailX != placement.tailX || view.tailOnTop != placement.below
        view.tailX = placement.tailX
        view.tailOnTop = placement.below
        let frameChanged = panel.frame != placement.frame
        if frameChanged {
            panel.setFrame(placement.frame, display: false)
            view.needsDisplay = true
        }
        if frameChanged || tailChanged {
            if invalidateShadow {
                needsShadow = false
                panel.invalidateShadow()
            } else {
                needsShadow = true
            }
        } else if invalidateShadow && needsShadow {
            needsShadow = false
            panel.invalidateShadow()
        }
    }

    private func kindMatches(_ a: BubbleContent, _ b: BubbleContent) -> Bool {
        switch (a, b) {
        case (.thinking, .thinking), (.listening, .listening), (.reply, .reply), (.line, .line),
             (.notice, .notice), (.approval, .approval), (.inbox, .inbox):
            return true
        default:
            return false
        }
    }

    private func armIfNeeded(_ content: BubbleContent) {
        switch content {
        case .approval, .reply(_, _, _, _, true): break
        default: return
        }
        view.setButtonsArmed(false)
        armTimer?.invalidate()
        armTimer = Timer.scheduledTimer(withTimeInterval: Self.armDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.view.setButtonsArmed(true) }
        }
    }

    private func installClickMonitor() {
        guard clickMonitor == nil else { return }
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !ClickAway.isPaused else { return }
                var grace = Self.clickAwayGrace
                switch self.content {
                case .notice, .inbox: grace = Self.noticeClickAwayGrace
                default: break
                }
                guard Date().timeIntervalSince(self.shownAt) > grace else { return }
                self.onDismiss?(true)
            }
        }
    }
}
