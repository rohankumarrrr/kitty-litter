import AppKit

@MainActor
final class InputPanel: NSObject, NSTextViewDelegate, NSWindowDelegate {
    private static let width: CGFloat = 320
    private static let padding = Opal.Space.small
    private static let inside = NSSize(width: Opal.Space.cozy, height: Opal.Space.small)
    private static let gap = Opal.Space.snug
    private static let maxLines: CGFloat = 5
    private static let role = TypeRole.said

    let panel: QuietPanel
    private let balloon = AskBoxView()
    private let scroll = OverlayScrollView()
    private let textView = PlaceholderTextView()
    private let caption = NSTextField(wrappingLabelWithString: "")
    private let attachment = DropChip()
    let mic = QuietButton.mic()
    private var request: InputRequest?

    var anchor: () -> (frame: NSRect, visible: NSRect) = { (.zero, .zero) }
    var onLayout: (() -> Void)?
    var onMic: (() -> Void)?

    init(panel: QuietPanel? = nil) {
        let panel = panel ?? QuietPanel(allowsKey: true)
        self.panel = panel
        super.init()
        panel.contentView = balloon
        panel.delegate = self

        scroll.hasVerticalScroller = true
        scroll.documentView = textView
        balloon.addSubview(scroll)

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

        caption.isHidden = true
        balloon.addSubview(caption)
        balloon.addSubview(attachment)

        mic.onPress = { [weak self] in self?.onMic?() }
        balloon.addSubview(mic)
    }

    var isVisible: Bool { panel.isVisible }
    var frame: NSRect { panel.frame }
    var typedText: String { textView.string }

    func show(_ request: InputRequest) {
        self.request = request
        textView.string = ""
        textView.set(Self.role, MessagesInk.text)
        textView.placeholder = request.placeholder
        caption.attributedStringValue = TypeRole.caption.words(request.caption ?? "", MessagesInk.soft)
        caption.isHidden = request.caption == nil
        attachment.name = request.attachment
        relayout()
        panel.fadeIn()
        panel.makeKey()
        panel.makeFirstResponder(textView)
    }

    func setText(_ text: String) {
        textView.string = text
        textView.needsDisplay = true
        relayout()
        textView.scrollToEndOfDocument(nil)
    }

    func hide() {
        request = nil
        panel.orderOut(nil)
        onLayout?()
    }

    func reposition() {
        guard panel.isVisible else { return }
        let (frame, visible) = anchor()
        let placement = BubbleLayout.place(size: panel.frame.size, over: frame, in: visible)
        apply(placement)
    }

    private func relayout() {
        let padding = Self.padding
        let inside = Self.inside
        let fieldWidth = Self.width - padding * 2
        let side = QuietButton.micSide
        let textWidth = fieldWidth - inside.width - side - Opal.Space.tight
        let lineHeight = ceil(Self.role.line)
        textView.layoutManager?.ensureLayout(for: textView.textContainer!)
        let used = textView.layoutManager?.usedRect(for: textView.textContainer!).height ?? 0
        let lines = max(lineHeight, ceil(used))
        let visibleText = min(lines, ceil(Self.role.line * Self.maxLines))
        let chipRow = attachment.isHidden ? 0 : DropChip.height + Self.gap
        let fieldHeight = visibleText + inside.height * 2 + chipRow
        // Outside the repo: other measures of an NSTextField's wrapped words come up short, so its cell measures them.
        let captionHeight = caption.isHidden ? 0 : ceil(caption.cell!.cellSize(
            forBounds: NSRect(x: 0, y: 0, width: fieldWidth - inside.width * 2 + NSTextField.sidePad * 2, height: .greatestFiniteMagnitude)
        ).height)
        let height = padding * 2 + fieldHeight + (caption.isHidden ? 0 : captionHeight + Self.gap) + BubbleLayout.tailHeight

        let (frame, visible) = anchor()
        let placement = BubbleLayout.place(size: NSSize(width: Self.width, height: height), over: frame, in: visible)
        apply(placement)

        let body = balloon.body
        let field = NSRect(x: padding, y: body.maxY - padding - fieldHeight, width: fieldWidth, height: fieldHeight)
        balloon.field = field
        var top = field.maxY - inside.height
        if !attachment.isHidden {
            top -= DropChip.height
            attachment.frame = NSRect(x: field.minX + inside.width - Opal.Space.tight, y: top, width: min(attachment.fittingSize.width, textWidth), height: DropChip.height)
            top -= Self.gap
        }
        scroll.frame = NSRect(x: field.minX + inside.width, y: top - visibleText, width: textWidth, height: visibleText)
        textView.minSize = NSSize(width: textWidth, height: 0)
        textView.maxSize = NSSize(width: textWidth, height: .greatestFiniteMagnitude)
        textView.frame = NSRect(x: 0, y: 0, width: textWidth, height: lines)
        mic.frame = NSRect(x: field.maxX - Opal.Space.tight - side, y: top - (lineHeight + side) / 2, width: side, height: side)
        caption.frame = NSRect(x: field.minX + inside.width - NSTextField.sidePad, y: field.minY - Self.gap - captionHeight, width: fieldWidth - inside.width * 2 + NSTextField.sidePad * 2, height: captionHeight)
        balloon.needsDisplay = true
        panel.invalidateShadow()
    }

    private func apply(_ placement: BubbleLayout.Placement) {
        balloon.tailX = placement.tailX
        balloon.tailOnTop = placement.below
        if panel.frame != placement.frame {
            panel.setFrame(placement.frame, display: true)
            panel.invalidateShadow()
            onLayout?()
        }
    }

    func textDidChange(_ notification: Notification) {
        relayout()
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            guard Self.returnSends(NSApp.currentEvent?.modifierFlags ?? []) else { return false }
            submit()
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            cancel()
            return true
        default:
            return false
        }
    }

    static func returnSends(_ modifiers: NSEvent.ModifierFlags) -> Bool {
        !modifiers.contains(.shift)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        balloon.needsDisplay = true
    }

    func windowDidResignKey(_ notification: Notification) {
        balloon.needsDisplay = true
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
        panel.orderOut(nil)
        onLayout?()
        request.onCancel()
    }
}

class PlaceholderTextView: NSTextView {
    var placeholder = "" { didSet { needsDisplay = true } }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var needsPanelToBecomeKey: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty else { return }
        var attributes = typingAttributes
        attributes[.foregroundColor] = MessagesInk.soft
        NSAttributedString(string: placeholder, attributes: attributes).draw(at: .zero)
    }

    override func didChangeText() {
        super.didChangeText()
        needsDisplay = true
    }
}

private final class AskBoxView: BalloonView {
    var field = NSRect.zero { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        Opal.field(in: field, focused: window?.isKeyWindow == true)
    }
}

private final class DropChip: NSView {
    static var height: CGFloat { TypeRole.caption.line + Opal.Space.snug }
    private static let clipRoom = Opal.Space.small + Icon.tiny.rawValue + Opal.Space.tight

    var name: String? {
        didSet {
            isHidden = name == nil
            setAccessibilityLabel(name)
            needsDisplay = true
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        isHidden = true
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var label: NSAttributedString { TypeRole.caption.words(name ?? "", MessagesInk.text, cut: .byTruncatingMiddle) }

    override var fittingSize: NSSize {
        NSSize(width: ceil(label.size().width) + Self.clipRoom + Opal.Space.cozy, height: Self.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        Ink.hex(Opal.control).setFill()
        NSBezierPath(capsule: bounds).fill()
        Icon.tiny.draw("paperclip", MessagesInk.soft, in: NSRect(x: Opal.Space.small, y: 0, width: Icon.tiny.rawValue, height: bounds.height))
        let height = TypeRole.caption.line
        label.draw(with: NSRect(x: Self.clipRoom, y: (bounds.height - height) / 2, width: bounds.width - Self.clipRoom - Opal.Space.cozy, height: height), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}
