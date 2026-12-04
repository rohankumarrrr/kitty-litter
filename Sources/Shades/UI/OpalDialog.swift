import AppKit

final class OpalDialogCard: QuietView {
    static let maxWidth: CGFloat = Opal.Space.block * 16

    let title: String
    let message: String
    let body: NSView?
    let closeButton: QuietButton
    let cancelButton: QuietButton
    let confirmButton: QuietButton

    init(
        title: String,
        message: String,
        confirmTitle: String,
        isDestructive: Bool = false,
        cancelTitle: String = "Cancel",
        body: NSView? = nil,
        onCancel: @escaping () -> Void,
        onConfirm: @escaping () -> Void
    ) {
        self.title = title
        self.message = message
        self.body = body
        self.closeButton = QuietButton("Close", style: .text, size: .iconSmall, onPress: onCancel)
        self.closeButton.symbol = "xmark"
        self.cancelButton = QuietButton(cancelTitle, style: .outlined, size: .small, onPress: onCancel)
        self.confirmButton = QuietButton(confirmTitle, style: isDestructive ? .danger : .filled, size: .small, onPress: onConfirm)
        super.init(frame: .zero)
        Opal.Lift.dialog.raise(self)
        addSubview(closeButton)
        if let body { addSubview(body) }
        addSubview(cancelButton)
        addSubview(confirmButton)
        setAccessibilityElement(true)
        setAccessibilityRole(.sheet)
        setAccessibilityLabel(title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func messageHeight(for width: CGFloat) -> CGFloat {
        let words = TypeRole.body.words(message, MessagesInk.soft)
        return ceil(words.boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height)
    }

    func naturalHeight(width: CGFloat) -> CGFloat {
        let headerWidth = max(width - Opal.Space.roomy * 2 - Opal.Space.block, Opal.Space.block * 4)
        let header = TypeRole.title.line + Opal.Space.tight + messageHeight(for: headerWidth)
        let middle = body.map { Opal.Space.large + $0.frame.height } ?? 0
        return Opal.Space.roomy + header + middle + Opal.Space.large + confirmButton.frame.height + Opal.Space.roomy
    }

    override func layout() {
        super.layout()
        closeButton.frame.origin = NSPoint(x: bounds.width - Opal.Space.medium - closeButton.frame.width, y: Opal.Space.medium)
        let headerWidth = max(bounds.width - Opal.Space.roomy * 2 - Opal.Space.block, Opal.Space.block * 4)
        var y = Opal.Space.roomy + TypeRole.title.line + Opal.Space.tight + messageHeight(for: headerWidth)
        if let body {
            y += Opal.Space.large
            body.frame = NSRect(x: Opal.Space.roomy, y: y, width: bounds.width - Opal.Space.roomy * 2, height: body.frame.height)
            y += body.frame.height
        }
        let footerY = bounds.height - Opal.Space.roomy - confirmButton.frame.height
        confirmButton.frame.origin = NSPoint(x: bounds.width - Opal.Space.roomy - confirmButton.frame.width, y: footerY)
        cancelButton.frame.origin = NSPoint(x: confirmButton.frame.minX - Opal.Space.small - cancelButton.frame.width, y: footerY)
    }

    override func draw(_ dirtyRect: NSRect) {
        Opal.floating(bounds, .card)
        let headerWidth = max(bounds.width - Opal.Space.roomy * 2 - Opal.Space.block, Opal.Space.block * 4)
        TypeRole.title.words(title, MessagesInk.strong).draw(in: NSRect(x: Opal.Space.roomy, y: Opal.Space.roomy, width: headerWidth, height: TypeRole.title.line))
        let descY = Opal.Space.roomy + TypeRole.title.line + Opal.Space.tight
        let descHeight = messageHeight(for: headerWidth)
        TypeRole.body.words(message, MessagesInk.soft).draw(in: NSRect(x: Opal.Space.roomy, y: descY, width: headerWidth, height: descHeight))
    }
}

final class OpalDialog: QuietView {
    let card: OpalDialogCard
    var onClose: (() -> Void)?

    private weak var previousResponder: NSResponder?
    private var isDismissing = false

    init(
        title: String,
        message: String,
        confirmTitle: String,
        isDestructive: Bool = false,
        cancelTitle: String = "Cancel",
        body: NSView? = nil,
        onConfirm: @escaping () -> Void,
        onCancel: (() -> Void)? = nil
    ) {
        final class Box { weak var dialog: OpalDialog? }
        let box = Box()
        self.card = OpalDialogCard(
            title: title,
            message: message,
            confirmTitle: confirmTitle,
            isDestructive: isDestructive,
            cancelTitle: cancelTitle,
            body: body,
            onCancel: {
                box.dialog?.dismiss()
                onCancel?()
            },
            onConfirm: {
                box.dialog?.dismiss()
                onConfirm()
            }
        )
        super.init(frame: .zero)
        box.dialog = self
        addSubview(card)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func present(in host: NSView) {
        frame = host.bounds
        autoresizingMask = [.width, .height]
        host.addSubview(self)
        layoutSubtreeIfNeeded()
        previousResponder = window?.firstResponder
        Motion.show(self, .appearing)
        Motion.show(card, .dialog)
        if let field = firstField(in: card) {
            window?.makeFirstResponder(field)
        } else {
            window?.makeFirstResponder(self)
        }
    }

    private func firstField(in view: NSView) -> NSTextField? {
        for child in view.subviews {
            if let field = child as? NSTextField, field.isEditable { return field }
            if let found = firstField(in: child) { return found }
        }
        return nil
    }

    func dismiss() {
        guard !isDismissing else { return }
        isDismissing = true
        let prior = previousResponder
        previousResponder = nil
        let targetWindow = window
        let callback = onClose
        onClose = nil
        Motion.remove(card, .dialog)
        Motion.remove(self, .appearing)
        if let prior { targetWindow?.makeFirstResponder(prior) }
        callback?()
    }

    override func layout() {
        super.layout()
        let width = min(max(bounds.width - Opal.Space.block, Opal.Space.block * 8), OpalDialogCard.maxWidth)
        let height = min(card.naturalHeight(width: width), floor(bounds.height * 0.85))
        card.frame = NSRect(x: ((bounds.width - width) / 2).rounded(), y: ((bounds.height - height) / 2).rounded(), width: width, height: height)
    }

    override var acceptsFirstResponder: Bool { true }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard !card.frame.contains(point) else { return }
        dismiss()
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53:
            dismiss()
        case 36, 76:
            return
        default:
            super.keyDown(with: event)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        Ink.hex(Opal.chrome).withAlphaComponent(0.55).setFill()
        bounds.fill()
    }
}
