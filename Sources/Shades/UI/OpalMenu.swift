import AppKit

enum OpalMenu {
    enum Density {
        case dropdown
        case context

        var pad: CGFloat {
            switch self {
            case .dropdown: Opal.Space.snug
            case .context: Opal.Space.tight
            }
        }

        var rowHeight: CGFloat {
            switch self {
            case .dropdown: Opal.Space.block
            case .context: Opal.Space.row + Opal.Space.tight
            }
        }

        var rowSidePad: CGFloat {
            switch self {
            case .dropdown: Opal.Space.small
            case .context: Opal.Space.snug
            }
        }

        var rowGap: CGFloat {
            switch self {
            case .dropdown: Opal.Space.small
            case .context: Opal.Space.snug
            }
        }

        var minWidth: CGFloat {
            switch self {
            case .dropdown: Opal.Space.block * 4
            case .context: Opal.Space.row * 6
            }
        }
    }

    struct Action {
        var title: String
        var symbol: String? = nil
        var shortcut: String? = nil
        var isChecked: Bool = false
        var isDestructive: Bool = false
        var isArmed: Bool = true
        var submenu: [Entry]? = nil
        var run: (() -> Void)? = nil
    }

    enum Entry {
        case action(Action)
        case label(String)
        case separator
    }
}

@MainActor
private struct KeyboardHolder {
    private weak var responder: NSResponder?
    private var caret: NSRange?

    init(_ view: NSView) {
        responder = view
    }

    init(in window: NSWindow?) {
        responder = window?.fieldEditorControl ?? window?.firstResponder
        if window?.fieldEditorControl != nil { caret = (window?.firstResponder as? NSTextView)?.selectedRange() }
    }

    func takeBack(in window: NSWindow?) {
        guard let window, let responder else { return }
        if let view = responder as? NSView, view.window !== window { return }
        window.makeFirstResponder(responder)
        guard let caret, let editor = window.firstResponder as? NSTextView, NSMaxRange(caret) <= (editor.string as NSString).length else { return }
        editor.setSelectedRange(caret)
    }
}

final class OpalMenuView: QuietView {
    private static let labelHeight = Opal.Space.row
    private static let separatorHeight = Opal.Space.tight * 2 + Opal.line
    private static let checkWidth = Opal.Space.block

    let entries: [OpalMenu.Entry]
    let density: OpalMenu.Density
    var highlighted: Int? { didSet { if highlighted != oldValue { needsDisplay = true } } }
    var onDismiss: (() -> Void)?
    var onCloseSubmenu: (() -> Void)?

    private(set) var rowFrames: [NSRect] = []
    private(set) var openSubmenu: OpalMenuView?
    private weak var scrim: OpalOverlayScrim?
    private var keyboardBefore: KeyboardHolder?
    private var pivot: NSPoint = .zero
    private var opensUp = false
    private var tracking: NSTrackingArea?

    init(_ entries: [OpalMenu.Entry], density: OpalMenu.Density = .dropdown, minWidth: CGFloat? = nil, maxWidth: CGFloat? = nil) {
        self.entries = entries
        self.density = density
        super.init(frame: .zero)
        Opal.Lift.menu.raise(self)
        let width = min(max(naturalWidth, minWidth ?? density.minWidth), maxWidth ?? .greatestFiniteMagnitude)
        layoutRows(width: width)
        setAccessibilityElement(true)
        setAccessibilityRole(.menu)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var hasTrailingCheck: Bool {
        entries.contains {
            if case .action(let action) = $0 { return action.isChecked }
            return false
        }
    }

    private var naturalWidth: CGFloat {
        let content = entries.map { entry -> CGFloat in
            switch entry {
            case .separator: return 0
            case .label(let text):
                return density.rowSidePad * 2 + ceil(TypeRole.label.words(text, MessagesInk.soft).size().width)
            case .action(let action):
                let icon = action.symbol != nil ? Icon.standard.rawValue + density.rowGap : 0
                let title = ceil(TypeRole.body.words(action.title, MessagesInk.text).size().width)
                let shortcut = action.shortcut.map { Opal.Space.large + ceil(TypeRole.keys.words($0, MessagesInk.soft).size().width) } ?? 0
                let trailing = action.submenu != nil ? Opal.Space.small + Icon.standard.rawValue : hasTrailingCheck ? Self.checkWidth : 0
                return density.rowSidePad * 2 + icon + title + shortcut + trailing
            }
        }.max() ?? 0
        return content + density.pad * 2
    }

    private func layoutRows(width: CGFloat) {
        var y = density.pad
        let inner = width - density.pad * 2
        rowFrames = entries.map { entry in
            let height: CGFloat = switch entry {
            case .action: density.rowHeight
            case .label: Self.labelHeight
            case .separator: Self.separatorHeight
            }
            let rect = NSRect(x: density.pad, y: y, width: inner, height: height)
            y += height
            return rect
        }
        setFrameSize(NSSize(width: width, height: y + density.pad))
    }

    func rowRect(at index: Int) -> NSRect? {
        rowFrames.indices.contains(index) ? rowFrames[index] : nil
    }

    private func isPickable(_ index: Int) -> Bool {
        guard entries.indices.contains(index), case .action(let action) = entries[index] else { return false }
        return action.isArmed
    }

    private var pickableIndices: [Int] { entries.indices.filter(isPickable) }

    func present(from anchor: NSView, in host: NSView? = nil, alignSelected: Int? = nil) {
        guard let container = host ?? anchor.window?.contentView else { return }
        let overlay = OpalOverlayScrim(frame: container.bounds)
        overlay.autoresizingMask = [.width, .height]
        overlay.onDismiss = { [weak self] in self?.dismiss() }
        container.addSubview(overlay)
        scrim = overlay

        let target = container.convert(anchor.bounds, from: anchor)
        let width = max(frame.width, target.width)
        if width != frame.width { layoutRows(width: width) }

        var x = target.minX
        if x + frame.width > container.bounds.width - Opal.Space.small {
            x = max(Opal.Space.small, container.bounds.width - frame.width - Opal.Space.small)
        }
        let y: CGFloat
        if let alignSelected, let row = rowRect(at: alignSelected) {
            opensUp = false
            y = min(max(target.minY - row.minY, Opal.Space.small), max(Opal.Space.small, container.bounds.height - frame.height - Opal.Space.small))
            highlighted = alignSelected
        } else {
            let below = target.maxY + Opal.Space.tight
            if below + frame.height <= container.bounds.height - Opal.Space.small {
                opensUp = false
                y = below
            } else {
                opensUp = true
                y = max(Opal.Space.small, target.minY - Opal.Space.tight - frame.height)
            }
        }
        setFrameOrigin(NSPoint(x: x.rounded(), y: y.rounded()))
        overlay.addSubview(self)
        pivot = NSPoint(x: min(max(target.midX - x, 0), bounds.width), y: opensUp ? bounds.maxY : bounds.minY)
        keyboardBefore = KeyboardHolder(in: window)
        if alignSelected != nil {
            Motion.byKey { Motion.show(self, .menu(from: pivot, opensUp: opensUp)) }
        } else {
            Motion.show(self, .menu(from: pivot, opensUp: opensUp))
        }
        window?.makeFirstResponder(self)
    }

    func presentBeside(_ anchor: NSView, in host: NSView? = nil) {
        guard let container = host ?? anchor.window?.contentView else { return }
        let overlay = OpalOverlayScrim(frame: container.bounds)
        overlay.autoresizingMask = [.width, .height]
        overlay.onDismiss = { [weak self] in self?.dismiss() }
        container.addSubview(overlay)
        scrim = overlay

        let target = container.convert(anchor.bounds, from: anchor)
        let x = min(target.maxX + Opal.Space.small, max(Opal.Space.small, container.bounds.width - frame.width - Opal.Space.small))
        let y = min(max(target.maxY - frame.height, Opal.Space.small), max(Opal.Space.small, container.bounds.height - frame.height - Opal.Space.small))
        opensUp = true
        setFrameOrigin(NSPoint(x: x.rounded(), y: y.rounded()))
        overlay.addSubview(self)
        pivot = NSPoint(x: 0, y: bounds.maxY)
        keyboardBefore = KeyboardHolder(in: window)
        Motion.show(self, .menu(from: pivot, opensUp: true))
        window?.makeFirstResponder(self)
    }

    func present(at point: NSPoint, in container: NSView) {
        let overlay = OpalOverlayScrim(frame: container.bounds)
        overlay.autoresizingMask = [.width, .height]
        overlay.onDismiss = { [weak self] in self?.dismiss() }
        container.addSubview(overlay)
        scrim = overlay

        let x = min(max(point.x, Opal.Space.small), max(Opal.Space.small, container.bounds.width - frame.width - Opal.Space.small))
        let fitsBelow = point.y + frame.height <= container.bounds.height - Opal.Space.small
        opensUp = !fitsBelow
        let y = fitsBelow
            ? max(point.y, Opal.Space.small)
            : max(Opal.Space.small, point.y - frame.height)
        setFrameOrigin(NSPoint(x: x.rounded(), y: y.rounded()))
        overlay.addSubview(self)
        pivot = NSPoint(x: 0, y: opensUp ? bounds.maxY : 0)
        keyboardBefore = KeyboardHolder(in: window)
        Motion.show(self, .menu(from: pivot, opensUp: opensUp))
        window?.makeFirstResponder(self)
    }

    func dismiss() {
        closeSubmenu()
        let prior = keyboardBefore
        keyboardBefore = nil
        let targetWindow = window
        let hadKeyboard = targetWindow?.firstResponder === self
        let callback = onDismiss
        onDismiss = nil
        if let scrim {
            Motion.remove(self, .menu(from: pivot, opensUp: opensUp))
            scrim.removeFromSuperview()
            self.scrim = nil
        } else {
            Motion.remove(self, .menu(from: pivot, opensUp: opensUp))
        }
        if hadKeyboard { prior?.takeBack(in: targetWindow) }
        callback?()
    }

    func openSubmenu(at index: Int) {
        guard entries.indices.contains(index), case .action(let action) = entries[index], let sub = action.submenu, !sub.isEmpty else { return }
        closeSubmenu()
        guard let parent = superview, let row = rowRect(at: index) else { return }
        let menu = OpalMenuView(sub, density: density, minWidth: Opal.Space.section * 2)
        let rowInParent = convert(row, to: parent)
        let rightX = frame.maxX
        let x = rightX + menu.frame.width <= parent.bounds.width - Opal.Space.small ? rightX : max(Opal.Space.small, frame.minX - menu.frame.width)
        let y = min(max(rowInParent.minY - menu.density.pad, Opal.Space.small), max(Opal.Space.small, parent.bounds.height - menu.frame.height - Opal.Space.small))
        menu.setFrameOrigin(NSPoint(x: x.rounded(), y: y.rounded()))
        menu.keyboardBefore = KeyboardHolder(self)
        menu.onDismiss = { [weak self] in self?.dismiss() }
        menu.onCloseSubmenu = { [weak self] in self?.closeSubmenu() }
        parent.addSubview(menu)
        openSubmenu = menu
        Motion.show(menu, .menu(from: NSPoint(x: 0, y: menu.density.pad), opensUp: false))
        menu.highlighted = menu.pickableIndices.first
        window?.makeFirstResponder(menu)
    }

    func closeSubmenu() {
        guard let closing = openSubmenu else { return }
        openSubmenu = nil
        closing.onDismiss = nil
        closing.onCloseSubmenu = nil
        if closing.superview != nil { closing.dismiss() }
    }

    func activate(_ index: Int) {
        guard entries.indices.contains(index), case .action(let action) = entries[index], action.isArmed else { return }
        if action.submenu != nil {
            openSubmenu(at: index)
            return
        }
        let run = action.run
        dismiss()
        run?()
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    private func rowIndex(at point: NSPoint) -> Int? {
        rowFrames.indices.first { rowFrames[$0].contains(point) && isPickable($0) }
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let index = rowIndex(at: point)
        highlighted = index
        if let index, case .action(let action) = entries[index], action.submenu != nil {
            if openSubmenu == nil { openSubmenu(at: index) }
        } else if openSubmenu != nil {
            closeSubmenu()
        }
    }

    override func mouseExited(with event: NSEvent) {
        if openSubmenu == nil { highlighted = nil }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        highlighted = rowIndex(at: point)
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let index = rowIndex(at: point) else { return }
        activate(index)
    }

    override func keyDown(with event: NSEvent) {
        let indices = pickableIndices
        switch event.keyCode {
        case 53:
            if let onCloseSubmenu { onCloseSubmenu() } else { dismiss() }
        case 125:
            guard !indices.isEmpty else { return }
            if let current = highlighted, let pos = indices.firstIndex(of: current) {
                highlighted = indices[(pos + 1) % indices.count]
            } else {
                highlighted = indices.first
            }
        case 126:
            guard !indices.isEmpty else { return }
            if let current = highlighted, let pos = indices.firstIndex(of: current) {
                highlighted = indices[(pos - 1 + indices.count) % indices.count]
            } else {
                highlighted = indices.last
            }
        case 124:
            if let current = highlighted { openSubmenu(at: current) }
        case 123:
            if let onCloseSubmenu { onCloseSubmenu() }
        case 115:
            highlighted = indices.first
        case 119:
            highlighted = indices.last
        case 36, 76, 49:
            if let current = highlighted { activate(current) }
        default:
            guard let typed = event.charactersIgnoringModifiers?.lowercased(), let first = typed.first, first.isLetter || first.isNumber else {
                return super.keyDown(with: event)
            }
            let start = highlighted.flatMap { indices.firstIndex(of: $0) }.map { ($0 + 1) % max(indices.count, 1) } ?? 0
            let ordered = Array(indices[start...]) + Array(indices[..<start])
            if let match = ordered.first(where: { index in
                guard case .action(let action) = entries[index] else { return false }
                return action.title.lowercased().hasPrefix(String(first))
            }) {
                highlighted = match
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        Opal.floating(bounds, .card)
        for (index, entry) in entries.enumerated() {
            let rect = rowFrames[index]
            switch entry {
            case .separator:
                MessagesInk.line.setFill()
                NSRect(x: Opal.line, y: rect.minY + Opal.Space.tight, width: bounds.width - Opal.line * 2, height: Opal.line).fill()
            case .label(let text):
                let words = TypeRole.label.words(text, MessagesInk.soft)
                words.draw(at: NSPoint(x: rect.minX + density.rowSidePad, y: ((rect.minY + rect.maxY - words.size().height) / 2).rounded()))
            case .action(let action):
                let isPicked = highlighted == index && action.isArmed
                if isPicked {
                    let fill = action.isDestructive ? Ink.hex(Opal.errorSurface) : Ink.hex(Opal.controlHover)
                    Opal.surface(rect, .control, fill: fill)
                }
                let baseInk = action.isDestructive ? MessagesInk.danger : isPicked ? MessagesInk.strong : MessagesInk.text
                let ink = action.isArmed ? baseInk : baseInk.withAlphaComponent(0.5)
                var x = rect.minX + density.rowSidePad
                if let symbol = action.symbol {
                    let iconInk = action.isDestructive ? ink : (isPicked ? MessagesInk.strong : MessagesInk.soft).withAlphaComponent(action.isArmed ? 1 : 0.5)
                    Icon.standard.draw(symbol, iconInk, in: NSRect(x: x, y: (rect.minY + rect.maxY - Icon.standard.rawValue) / 2, width: Icon.standard.rawValue, height: Icon.standard.rawValue))
                    x += Icon.standard.rawValue + density.rowGap
                }
                var rightEdge = rect.maxX - density.rowSidePad
                if action.submenu != nil {
                    rightEdge -= Icon.standard.rawValue
                    Icon.standard.draw("chevron.right", MessagesInk.soft, in: NSRect(x: rightEdge, y: (rect.minY + rect.maxY - Icon.standard.rawValue) / 2, width: Icon.standard.rawValue, height: Icon.standard.rawValue))
                    rightEdge -= Opal.Space.small
                } else if action.isChecked {
                    rightEdge -= Icon.standard.rawValue
                    Icon.standard.draw("checkmark", ink, in: NSRect(x: rightEdge, y: (rect.minY + rect.maxY - Icon.standard.rawValue) / 2, width: Icon.standard.rawValue, height: Icon.standard.rawValue))
                    rightEdge -= Opal.Space.small
                }
                if let shortcut = action.shortcut {
                    let keys = TypeRole.keys.words(shortcut, MessagesInk.soft.withAlphaComponent(action.isArmed ? 1 : 0.5))
                    let size = keys.size()
                    rightEdge -= size.width
                    keys.draw(at: NSPoint(x: rightEdge, y: ((rect.minY + rect.maxY - size.height) / 2).rounded()))
                    rightEdge -= Opal.Space.small
                }
                let words = TypeRole.body.words(action.title, ink, cut: .byTruncatingTail)
                let size = words.size()
                words.draw(in: NSRect(x: x, y: ((rect.minY + rect.maxY - size.height) / 2).rounded(), width: max(rightEdge - x, 0), height: size.height))
            }
        }
    }
}

final class OpalOverlayScrim: QuietView {
    var onDismiss: (() -> Void)?
    var fillColor: NSColor?

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard !subviews.contains(where: { !$0.isHidden && $0.frame.contains(point) }) else { return }
        onDismiss?()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let fillColor else { return }
        fillColor.setFill()
        bounds.fill()
    }
}

final class OpalSelect: SettingsControl {
    enum Size {
        case standard
        case small

        var height: CGFloat {
            switch self {
            case .standard: Opal.Space.block + Opal.Space.tight
            case .small: Opal.Space.row + Opal.Space.tight
            }
        }
    }

    let size: Size
    let options: [String]
    let placeholder: String
    var alignsToTrigger = true
    private(set) var selected: Int? {
        didSet {
            setAccessibilityValue(currentTitle)
            needsDisplay = true
        }
    }
    var onPick: ((Int) -> Void)?
    private(set) var openMenu: OpalMenuView?

    private let focusRing = QuietFocus.Ring()

    init(_ options: [String], selected: Int? = nil, placeholder: String = "Select…", size: Size = .standard, onPick: ((Int) -> Void)? = nil) {
        self.options = options
        self.selected = selected
        self.placeholder = placeholder
        self.size = size
        self.onPick = onPick
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = false
        layer?.masksToBounds = false
        focusRing.install(on: self)
        sizeToFit()
        setAccessibilityElement(true)
        setAccessibilityRole(.popUpButton)
        setAccessibilityValue(currentTitle)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var currentTitle: String {
        selected.flatMap { options.indices.contains($0) ? options[$0] : nil } ?? placeholder
    }

    func pick(_ index: Int) {
        guard isArmed, options.indices.contains(index) else { return }
        selected = index
        onPick?(index)
    }

    func sizeToFit() {
        let widest = (options + [placeholder]).map { ceil(TypeRole.body.words($0, MessagesInk.text).size().width) }.max() ?? 0
        setFrameSize(NSSize(width: Opal.Space.cozy + widest + Opal.Space.snug + Icon.standard.rawValue + Opal.Space.small, height: size.height))
    }

    func open() {
        guard isArmed, openMenu == nil else { return }
        let entries: [OpalMenu.Entry] = options.enumerated().map { index, title in
            .action(OpalMenu.Action(title: title, isChecked: index == selected) { [weak self] in
                self?.pick(index)
            })
        }
        let menu = OpalMenuView(entries, density: .context, minWidth: max(bounds.width, OpalMenu.Density.context.minWidth))
        menu.onDismiss = { [weak self] in
            self?.openMenu = nil
            self?.needsDisplay = true
        }
        openMenu = menu
        menu.present(from: self, alignSelected: alignsToTrigger ? (selected ?? 0) : nil)
    }

    override func press(at point: NSPoint?) { open() }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 125, 126:
            if isArmed { open() }
        default:
            super.keyDown(with: event)
        }
    }

    override func layout() {
        super.layout()
        focusRing.update(on: self, rect: bounds, corner: .control, shown: showsFocus, animated: false)
    }

    override func focusChanged() {
        focusRing.update(on: self, rect: bounds, corner: .control, shown: showsFocus, animated: true)
    }

    override func draw(_ dirtyRect: NSRect) {
        Opal.surface(bounds, .control, fill: Ink.hex(Opal.raised), edge: showsFocus ? MessagesInk.accent : Ink.hex(Opal.fieldEdge))
        let words = TypeRole.body.words(currentTitle, selected != nil ? MessagesInk.text : MessagesInk.soft, cut: .byTruncatingTail)
        let iconX = bounds.width - Opal.Space.small - Icon.standard.rawValue
        let textWidth = max(iconX - Opal.Space.cozy - Opal.Space.snug, 0)
        words.draw(in: NSRect(x: Opal.Space.cozy, y: ((bounds.height - TypeRole.body.line) / 2).rounded(), width: textWidth, height: TypeRole.body.line))
        Icon.standard.draw("chevron.up.chevron.down", MessagesInk.soft, in: NSRect(x: iconX, y: (bounds.height - Icon.standard.rawValue) / 2, width: Icon.standard.rawValue, height: Icon.standard.rawValue))
    }
}

final class OpalPopover: QuietView {
    static let defaultWidth: CGFloat = Opal.Space.block * 9

    let title: String?
    let note: String?
    let body: NSView?
    var onDismiss: (() -> Void)?

    private weak var scrim: OpalOverlayScrim?
    private var keyboardBefore: KeyboardHolder?
    private var pivot: NSPoint = .zero
    private var opensUp = false

    init(title: String? = nil, note: String? = nil, body: NSView? = nil, width: CGFloat = OpalPopover.defaultWidth) {
        self.title = title
        self.note = note
        self.body = body
        super.init(frame: .zero)
        Opal.Lift.menu.raise(self)
        if let body { addSubview(body) }
        layoutSelf(width: width)
        setAccessibilityElement(true)
        setAccessibilityRole(.popover)
        if let title { setAccessibilityLabel(title) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func layoutSelf(width: CGFloat) {
        let inner = width - Opal.Space.cozy * 2
        var y = Opal.Space.cozy
        if title != nil {
            y += TypeRole.name.line
            if note != nil { y += Opal.Space.hair }
        }
        if let note {
            let words = TypeRole.body.words(note, MessagesInk.soft)
            y += ceil(words.boundingRect(with: NSSize(width: inner, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height)
        }
        if let body {
            if y > Opal.Space.cozy { y += Opal.Space.cozy }
            body.frame = NSRect(x: Opal.Space.cozy, y: y, width: inner, height: body.frame.height)
            y += body.frame.height
        }
        setFrameSize(NSSize(width: width, height: y + Opal.Space.cozy))
    }

    func present(from anchor: NSView, in host: NSView? = nil) {
        guard let container = host ?? anchor.window?.contentView else { return }
        let overlay = OpalOverlayScrim(frame: container.bounds)
        overlay.autoresizingMask = [.width, .height]
        overlay.onDismiss = { [weak self] in self?.dismiss() }
        container.addSubview(overlay)
        scrim = overlay

        let target = container.convert(anchor.bounds, from: anchor)
        let x = min(max((target.midX - frame.width / 2).rounded(), Opal.Space.small), max(Opal.Space.small, container.bounds.width - frame.width - Opal.Space.small))
        let below = target.maxY + Opal.Space.tight
        let y: CGFloat
        if below + frame.height <= container.bounds.height - Opal.Space.small {
            opensUp = false
            y = below
        } else {
            opensUp = true
            y = max(Opal.Space.small, target.minY - Opal.Space.tight - frame.height)
        }
        setFrameOrigin(NSPoint(x: x, y: y.rounded()))
        overlay.addSubview(self)
        pivot = NSPoint(x: min(max(target.midX - x, 0), bounds.width), y: opensUp ? bounds.maxY : bounds.minY)
        keyboardBefore = KeyboardHolder(in: window)
        Motion.show(self, .menu(from: pivot, opensUp: opensUp))
        window?.makeFirstResponder(self)
    }

    func dismiss() {
        let prior = keyboardBefore
        keyboardBefore = nil
        let targetWindow = window
        let hadKeyboard = (targetWindow?.firstResponder as? NSView)?.isDescendant(of: self) == true
        let callback = onDismiss
        onDismiss = nil
        if let scrim {
            Motion.remove(self, .menu(from: pivot, opensUp: opensUp))
            scrim.removeFromSuperview()
            self.scrim = nil
        } else {
            Motion.remove(self, .menu(from: pivot, opensUp: opensUp))
        }
        if hadKeyboard { prior?.takeBack(in: targetWindow) }
        callback?()
    }

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        guard event.keyCode == 53 else { return super.keyDown(with: event) }
        dismiss()
    }

    override func draw(_ dirtyRect: NSRect) {
        Opal.floating(bounds, .card)
        let inner = bounds.width - Opal.Space.cozy * 2
        var y = Opal.Space.cozy
        if let title {
            TypeRole.name.words(title, MessagesInk.strong).draw(in: NSRect(x: Opal.Space.cozy, y: y, width: inner, height: TypeRole.name.line))
            y += TypeRole.name.line
            if note != nil { y += Opal.Space.hair }
        }
        if let note {
            let words = TypeRole.body.words(note, MessagesInk.soft)
            let height = ceil(words.boundingRect(with: NSSize(width: inner, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height)
            words.draw(in: NSRect(x: Opal.Space.cozy, y: y, width: inner, height: height))
        }
    }
}
