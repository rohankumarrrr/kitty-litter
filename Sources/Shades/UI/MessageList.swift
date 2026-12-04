import AppKit

final class MessageList: QuietView {
    var onFocus: ((Bool) -> Void)?
    var onStep: ((Int) -> Void)?
    var onSpace: (() -> Void)?
    var onCopy: (() -> Bool)?
    var onKeyChange: (() -> Void)?
    private var keyObservers: [NSObjectProtocol] = []

    override var wantsUpdateLayer: Bool { true }

    override var acceptsFirstResponder: Bool {
        guard window?.isKeyWindow == true else { return false }
        let type = NSApplication.shared.currentEvent?.type
        return type != .leftMouseDown && type != .rightMouseDown && type != .otherMouseDown
    }

    override var canBecomeKeyView: Bool { acceptsFirstResponder && !isHiddenOrHasHiddenAncestor }

    override func becomeFirstResponder() -> Bool {
        QuietFocus.took(self)
        onFocus?(true)
        return true
    }

    override func resignFirstResponder() -> Bool {
        onFocus?(false)
        return true
    }

    override func keyDown(with event: NSEvent) {
        let plain = event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
        switch (event.keyCode, plain) {
        case (126, true), (125, true):
            if window?.firstResponder !== self { window?.makeFirstResponder(self) }
            onStep?(event.keyCode == 126 ? -1 : 1)
        case (_, true) where QuietFocus.isSpace(event) && window?.firstResponder === self:
            onSpace?()
        default:
            super.keyDown(with: event)
        }
    }

    @objc func copy(_ sender: Any?) {
        if onCopy?() != true { NSSound.beep() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        keyObservers.forEach(NotificationCenter.default.removeObserver)
        guard let window else { return keyObservers = [] }
        keyObservers = [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification].map { name in
            NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.onKeyChange?() }
            }
        }
    }
}
