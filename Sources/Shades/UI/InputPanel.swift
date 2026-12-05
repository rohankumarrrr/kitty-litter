import AppKit

@MainActor
final class InputPanel: NSObject, NSTextViewDelegate, NSWindowDelegate {
    private static let boxWidth: CGFloat = 420
    private static let sideGlow = Opal.Space.medium
    private static let topGlow = Opal.Space.small
    private static let bottomGlow = Opal.Space.large
    private static let sidePad = Opal.Space.large
    private static let trailingPad = Opal.Space.cozy
    private static let verticalPad = Opal.Space.cozy
    private static let gap = Opal.Space.snug
    private static let stripGap = Opal.Space.small
    private static let controlSide = Opal.Space.block
    private static let maxLines: CGFloat = 5
    private static let role = TypeRole.said

    let panel: QuietPanel
    private let host = QuietView()
    private let surface = BoxSurface()
    private let scroll = OverlayScrollView()
    private let textView = PlaceholderTextView()
    private let caption = NSTextField(wrappingLabelWithString: "")
    private let attachment = AttachmentTile()
    private let dictationRing = DictationRing()
    let mic = QuietButton.mic()
    let send = QuietButton(CatWords.sendPicked, style: .filled, size: .icon)
    private var request: InputRequest?

    var anchor: () -> (frame: NSRect, visible: NSRect) = { (.zero, .zero) }
    var onLayout: (() -> Void)?
    var onMic: (() -> Void)?
    var onEscape: (() -> Void)?

    init(panel: QuietPanel? = nil) {
        let panel = panel ?? QuietPanel(allowsKey: true)
        self.panel = panel
        super.init()
        host.wantsLayer = true
        host.clipsToBounds = false
        host.layer?.masksToBounds = false
        panel.contentView = host
        panel.delegate = self
        panel.onCancel = { [weak self] in self?.escapePressed() }

        host.addSubview(surface)

        scroll.hasVerticalScroller = true
        scroll.documentView = textView
        host.addSubview(scroll)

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
        textView.onFocusChange = { [weak self] in self?.updateGlow() }

        caption.isHidden = true
        host.addSubview(caption)
        host.addSubview(attachment)
        host.addSubview(dictationRing)

        mic.setFrameSize(NSSize(width: Self.controlSide, height: Self.controlSide))
        mic.iconSizeOverride = .standard
        mic.onPress = { [weak self] in self?.onMic?() }
        mic.onLitChange = { [weak self] listening in self?.listeningChanged(listening) }
        host.addSubview(mic)

        send.symbol = "arrow.up"
        send.iconSizeOverride = .small
        send.isRound = true
        send.isArmed = false
        send.onPress = { [weak self] in self?.submit() }
        host.addSubview(send)

        let initialBoxHeight = Self.verticalPad * 2 + Self.controlSide
        panel.setContentSize(NSSize(
            width: Self.boxWidth + Self.sideGlow * 2,
            height: initialBoxHeight + Self.topGlow + Self.bottomGlow
        ))
        surface.frame = NSRect(x: Self.sideGlow, y: Self.topGlow, width: Self.boxWidth, height: initialBoxHeight)
    }

    var isVisible: Bool { request != nil && panel.isShowing }
    var frame: NSRect { panel.frame }
    var boxFrame: NSRect { surface.frame }
    var typedText: String { textView.string }
    var isLit: Bool { surface.isLit }
    var isDictationAnimating: Bool { dictationRing.isRunning }

    func show(_ request: InputRequest) {
        self.request = request
        textView.string = ""
        textView.set(Self.role, MessagesInk.text)
        textView.placeholder = mic.isLit ? "Listening…" : request.placeholder
        caption.attributedStringValue = TypeRole.caption.words(request.caption ?? "", MessagesInk.soft)
        caption.isHidden = request.caption == nil
        let hadAttachment = !attachment.isHidden
        attachment.configure(name: request.attachment, thumbnail: nil, onRemove: nil)
        updateControls()
        relayout()
        panel.fadeIn()
        if !hadAttachment && !attachment.isHidden {
            Motion.show(attachment, .arriving)
        }
        panel.makeKey()
        panel.makeFirstResponder(textView)
        updateGlow()
    }

    func setAttachment(_ name: String?, thumbnail: NSImage? = nil, onRemove: (() -> Void)? = nil) {
        let hadAttachment = !attachment.isHidden
        attachment.configure(name: name, thumbnail: thumbnail, onRemove: onRemove)
        relayout()
        if !hadAttachment && !attachment.isHidden && panel.isVisible {
            Motion.show(attachment, .arriving)
        }
    }

    func setText(_ text: String) {
        textView.string = text
        textView.needsDisplay = true
        updateControls()
        relayout()
        updateGlow()
        textView.scrollToEndOfDocument(nil)
    }

    func hide() {
        request = nil
        stopMotion()
        panel.orderOut(nil)
        onLayout?()
    }

    func reposition() {
        guard panel.isVisible else { return }
        let (frame, visible) = anchor()
        let placement = BubbleLayout.place(size: panel.frame.size, over: frame, in: visible)
        apply(placement)
    }

    private func listeningChanged(_ listening: Bool) {
        dictationRing.isListening = listening
        if listening {
            mic.symbol = "stop.fill"
            mic.iconSizeOverride = .tiny
            textView.placeholder = "Listening…"
        } else {
            mic.symbol = "mic"
            mic.iconSizeOverride = .standard
            textView.placeholder = request?.placeholder ?? ""
        }
    }

    private func stopMotion() {
        surface.isLit = false
        dictationRing.isListening = false
        if mic.isLit { mic.showListening(false) }
    }

    private func updateControls() {
        let hasText = !textView.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        send.isArmed = hasText || request?.allowsEmpty == true
    }

    private func updateGlow() {
        surface.isLit = panel.isKeyWindow && panel.firstResponder === textView && !textView.string.isEmpty
    }

    private func relayout() {
        let controlsWidth = Self.controlSide * 2 + Self.gap
        let textWidth = Self.boxWidth - Self.sidePad - Self.trailingPad - controlsWidth - Self.stripGap
        let lineHeight = ceil(Self.role.line)
        textView.textContainer?.size = NSSize(width: textWidth, height: .greatestFiniteMagnitude)
        textView.layoutManager?.ensureLayout(for: textView.textContainer!)
        let used = textView.layoutManager?.usedRect(for: textView.textContainer!).height ?? 0
        let lines = max(lineHeight, ceil(used))
        let visibleText = min(lines, ceil(Self.role.line * Self.maxLines))
        let rowHeight = max(visibleText, Self.controlSide)

        let captionWidth = Self.boxWidth - Self.sidePad - Self.trailingPad + NSTextField.sidePad * 2
        // Outside the repo: other measures of an NSTextField's wrapped words come up short, so its cell measures them.
        let captionHeight = caption.isHidden ? 0 : ceil(caption.cell!.cellSize(
            forBounds: NSRect(x: 0, y: 0, width: captionWidth, height: .greatestFiniteMagnitude)
        ).height)
        let captionSpace = caption.isHidden ? 0 : captionHeight + Self.gap
        let stripSpace = attachment.isHidden ? 0 : attachment.tileSize.height + Self.stripGap
        let boxHeight = Self.verticalPad * 2 + captionSpace + stripSpace + rowHeight
        let panelSize = NSSize(
            width: Self.boxWidth + Self.sideGlow * 2,
            height: boxHeight + Self.topGlow + Self.bottomGlow
        )

        let (frame, visible) = anchor()
        let placement = BubbleLayout.place(size: panelSize, over: frame, in: visible)
        apply(placement)

        let boxRect = NSRect(x: Self.sideGlow, y: Self.topGlow, width: Self.boxWidth, height: boxHeight)
        surface.frame = boxRect

        var top = boxRect.minY + Self.verticalPad
        if !caption.isHidden {
            caption.frame = NSRect(x: boxRect.minX + Self.sidePad - NSTextField.sidePad, y: top, width: captionWidth, height: captionHeight)
            top += captionHeight + Self.gap
        }
        if !attachment.isHidden {
            let tileSize = attachment.tileSize
            attachment.frame = NSRect(x: boxRect.minX + Self.sidePad, y: top, width: tileSize.width, height: tileSize.height)
            top += tileSize.height + Self.stripGap
        }

        let textY = visibleText < rowHeight ? top + ((rowHeight - visibleText) / 2).rounded() : top
        scroll.frame = NSRect(x: boxRect.minX + Self.sidePad, y: textY, width: textWidth, height: visibleText)
        textView.minSize = NSSize(width: textWidth, height: 0)
        textView.maxSize = NSSize(width: textWidth, height: .greatestFiniteMagnitude)
        textView.frame = NSRect(x: 0, y: 0, width: textWidth, height: lines)

        let controlsY = top + rowHeight - Self.controlSide
        send.frame = NSRect(x: boxRect.maxX - Self.trailingPad - Self.controlSide, y: controlsY, width: Self.controlSide, height: Self.controlSide)
        mic.frame = NSRect(x: send.frame.minX - Self.gap - Self.controlSide, y: controlsY, width: Self.controlSide, height: Self.controlSide)
        dictationRing.frame = mic.frame.insetBy(dx: -Opal.Space.tight, dy: -Opal.Space.tight)
        panel.invalidateShadow()
    }

    private func apply(_ placement: BubbleLayout.Placement) {
        if panel.frame != placement.frame {
            panel.setFrame(placement.frame, display: true)
            panel.invalidateShadow()
            onLayout?()
        }
    }

    func textDidChange(_ notification: Notification) {
        updateControls()
        relayout()
        updateGlow()
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            guard Self.returnSends(NSApp.currentEvent?.modifierFlags ?? []) else { return false }
            submit()
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            escapePressed()
            return true
        default:
            return false
        }
    }

    static func returnSends(_ modifiers: NSEvent.ModifierFlags) -> Bool {
        !modifiers.contains(.shift)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        updateGlow()
    }

    func windowDidResignKey(_ notification: Notification) {
        updateGlow()
        if request != nil, !ClickAway.isPaused { cancel() }
    }

    private func submit() {
        guard let request else { return }
        let text = textView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty && !request.allowsEmpty {
            NSSound.beep()
            return
        }
        self.request = nil
        stopMotion()
        panel.orderOut(nil)
        onLayout?()
        request.onSubmit(text)
    }

    func submit(_ text: String) {
        textView.string = text
        submit()
    }

    func cancel() {
        guard let request else { return }
        self.request = nil
        stopMotion()
        panel.orderOut(nil)
        onLayout?()
        request.onCancel()
    }

    private func escapePressed() {
        if let onEscape { onEscape() } else { cancel() }
    }
}

class PlaceholderTextView: NSTextView {
    var placeholder = "" { didSet { needsDisplay = true } }
    var onFocusChange: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var needsPanelToBecomeKey: Bool { true }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { onFocusChange?() }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { onFocusChange?() }
        return resigned
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !placeholder.isEmpty else { return }
        let words = TypeRole.said.words(placeholder, MessagesInk.soft, cut: .byTruncatingTail)
        words.draw(
            with: NSRect(x: 0, y: 0, width: bounds.width, height: TypeRole.said.line),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine]
        )
    }

    override func didChangeText() {
        super.didChangeText()
        needsDisplay = true
    }
}

private final class DictationRing: QuietView {
    private static let pulseKey = "dictation-pulse"
    private static let pulseSeconds: CFTimeInterval = 0.9

    private let ring = CALayer()
    private let halo = CALayer()

    private lazy var loop = MotionLoop(
        on: self,
        start: { [weak self] _ in self?.startPulse() },
        stop: { [weak self] _ in self?.stopPulse() }
    )

    var isListening = false {
        didSet {
            guard isListening != oldValue else { return }
            isHidden = !isListening
            loop.isWanted = isListening
            if !isListening { stopPulse() }
            needsLayout = true
        }
    }

    var isRunning: Bool { loop.isRunning }

    override init(frame: NSRect) {
        super.init(frame: frame)
        isHidden = true
        wantsLayer = true
        layer?.addSublayer(halo)
        layer?.addSublayer(ring)
        halo.backgroundColor = MessagesInk.accent.withAlphaComponent(0.22).cgColor
        ring.backgroundColor = Ink.hex(Opal.control).cgColor
        ring.borderColor = MessagesInk.link.withAlphaComponent(0.6).cgColor
        ring.borderWidth = Opal.line
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        loop.check()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        halo.frame = bounds
        Opal.roundCapsule(halo, height: bounds.height)
        let inner = bounds.insetBy(dx: Opal.Space.tight, dy: Opal.Space.tight)
        ring.frame = inner
        Opal.roundCapsule(ring, height: inner.height)
        CATransaction.commit()
    }

    private func startPulse() {
        let pulse = Motion.travel("opacity", from: 0.25, to: 0.85, every: Self.pulseSeconds)
        pulse.autoreverses = true
        halo.add(pulse, forKey: Self.pulseKey)
    }

    private func stopPulse() {
        halo.removeAnimation(forKey: Self.pulseKey)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        halo.opacity = isListening ? 0.55 : 0
        CATransaction.commit()
    }
}

private final class AttachmentTile: QuietView {
    private static let thumbSide: CGFloat = 80
    private static let fileWidth: CGFloat = 160
    private static let removeSide = Opal.Space.roomy

    private var name: String?
    private var thumbnail: NSImage?
    private let remove = QuietButton("", style: .quiet, size: .iconTiny)

    override init(frame: NSRect) {
        super.init(frame: frame)
        isHidden = true
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)

        remove.symbol = "xmark"
        remove.iconSizeOverride = .tiny
        remove.isRound = true
        remove.setFrameSize(NSSize(width: Self.removeSide, height: Self.removeSide))
        remove.isHidden = true
        addSubview(remove)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var tileSize: NSSize {
        NSSize(width: thumbnail != nil ? Self.thumbSide : Self.fileWidth, height: Self.thumbSide)
    }

    func configure(name: String?, thumbnail: NSImage?, onRemove: (() -> Void)?) {
        self.name = name
        self.thumbnail = thumbnail
        isHidden = name == nil
        setAccessibilityLabel(name)
        remove.isHidden = onRemove == nil || name == nil
        if let name { remove.setAccessibilityLabel(CatWords.remove(name)) }
        remove.onPress = onRemove
        needsLayout = true
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        remove.frame = NSRect(
            x: bounds.maxX - Opal.Space.tight - Self.removeSide,
            y: Opal.Space.tight,
            width: Self.removeSide,
            height: Self.removeSide
        )
    }

    private var fileKind: (symbol: String, label: String) {
        let ext = (name as NSString?)?.pathExtension.lowercased() ?? ""
        switch ext {
        case "png", "jpg", "jpeg", "heic", "webp", "gif": return ("photo", "Image")
        case "pdf": return ("doc.text", "PDF")
        default: return ("paperclip", "File")
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        if let thumbnail {
            let clip = NSBezierPath(bounds, .control)
            NSGraphicsContext.saveGraphicsState()
            clip.addClip()
            let side = min(thumbnail.size.width, thumbnail.size.height)
            let source = NSRect(
                x: (thumbnail.size.width - side) / 2,
                y: (thumbnail.size.height - side) / 2,
                width: side,
                height: side
            )
            thumbnail.draw(in: bounds, from: source, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSNumber(value: NSImageInterpolation.high.rawValue)])
            NSGraphicsContext.restoreGraphicsState()
            MessagesInk.line.setStroke()
            NSBezierPath(bounds, .control, inset: Opal.line / 2).stroke()
            return
        }

        Opal.surface(bounds, .control, fill: Ink.hex(Opal.control), edge: MessagesInk.line)
        let kind = fileKind
        Icon.strip.draw(kind.symbol, MessagesInk.soft, in: NSRect(x: Opal.Space.cozy, y: Opal.Space.cozy, width: Icon.strip.rawValue, height: Icon.strip.rawValue))

        let textWidth = bounds.width - Opal.Space.cozy * 2
        let kindTop = bounds.height - Opal.Space.cozy - TypeRole.caption.line
        let nameTop = kindTop - TypeRole.label.line - Opal.Space.hair
        let title = TypeRole.label.words(name ?? "", MessagesInk.text, cut: .byTruncatingMiddle)
        title.draw(with: NSRect(x: Opal.Space.cozy, y: nameTop, width: textWidth, height: TypeRole.label.line), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        let subtitle = TypeRole.caption.words(kind.label, MessagesInk.soft, cut: .byTruncatingTail)
        subtitle.draw(with: NSRect(x: Opal.Space.cozy, y: kindTop, width: textWidth, height: TypeRole.caption.line), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}
