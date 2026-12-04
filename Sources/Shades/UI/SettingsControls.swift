import AppKit

class SettingsControl: NSView, FocusUpdating {
    var hovering = false { didSet { if hovering != oldValue { appearanceChanged(animated: true) } } }
    var isArmed = true {
        didSet {
            guard isArmed != oldValue else { return }
            if !isArmed { hovering = false }
            alphaValue = isArmed ? 1 : 0.5
            appearanceChanged(animated: false)
        }
    }
    var forcedHover = false { didSet { appearanceChanged(animated: false) } }
    var forcedFocus = false { didSet { focusChanged() } }

    var isHovered: Bool { isArmed && (hovering || forcedHover) }
    var showsFocus: Bool { forcedFocus || QuietFocus.shows(self) }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { QuietFocus.allows(self) }
    override var canBecomeKeyView: Bool { QuietFocus.allows(self) && !isHiddenOrHasHiddenAncestor }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var needsPanelToBecomeKey: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden else { return nil }
        return bounds.contains(convert(point, from: superview)) ? self : nil
    }

    override func becomeFirstResponder() -> Bool {
        QuietFocus.took(self)
        focusChanged()
        return true
    }

    override func resignFirstResponder() -> Bool {
        focusChanged()
        needsDisplay = true
        return true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) {
        guard isArmed else { return }
        hovering = true
    }

    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        guard isArmed else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.contains(point) else { return }
        press(at: point)
    }

    override func keyDown(with event: NSEvent) {
        guard QuietFocus.isSpace(event) else { return super.keyDown(with: event) }
        if !event.isARepeat, isArmed { press(at: nil) }
    }

    override func accessibilityPerformPress() -> Bool {
        guard isArmed else { return false }
        press(at: nil)
        return true
    }

    func press(at point: NSPoint?) {}
    func appearanceChanged(animated: Bool) { needsDisplay = true }
    func focusChanged() { needsDisplay = true }
}

final class SettingsTab: SettingsControl {
    static let height: CGFloat = Opal.Space.block - Opal.Space.hair
    let title: String
    var isOpen = false { didSet { needsDisplay = true; setAccessibilityValue(isOpen) } }
    var onPress: (() -> Void)?

    init(_ title: String) {
        self.title = title
        super.init(frame: .zero)
        setFrameSize(NSSize(width: ceil(words.size().width), height: Self.height))
        setAccessibilityElement(true)
        setAccessibilityRole(.radioButton)
        setAccessibilityLabel(title)
        setAccessibilityValue(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var words: NSAttributedString {
        TypeRole.name.words(title, isOpen ? MessagesInk.strong : isHovered ? MessagesInk.text : MessagesInk.soft)
    }

    override func press(at point: NSPoint?) { onPress?() }

    override func draw(_ dirtyRect: NSRect) {
        let text = words
        text.draw(at: NSPoint(x: 0, y: Opal.Space.tight))
        if isOpen { Opal.rimLine(in: NSRect(x: 0, y: bounds.height - Opal.Space.hair, width: bounds.width, height: Opal.Space.hair)) }
        if showsFocus { QuietFocus.ring(NSRect(x: 0, y: Opal.Space.tight, width: bounds.width, height: text.size().height).insetBy(dx: -Opal.Space.snug, dy: -Opal.Space.hair), .control) }
    }
}

final class QuietSegments: SettingsControl {
    static let height: CGFloat = Opal.Space.block
    private static let trackInset: CGFloat = Opal.Space.hair + Opal.line
    let titles: [String]
    private(set) var selected: Int {
        didSet {
            guard selected != oldValue else { return }
            updateLayers(animated: true)
            setAccessibilityValue(titles[selected])
        }
    }
    var onPick: ((Int) -> Void)?

    private let track = CALayer()
    private var pills: [CALayer] = []
    private let face = QuietSegmentsFace()
    private let focusRing = QuietFocus.Ring()

    init(_ titles: [String], selected: Int) {
        self.titles = titles
        self.selected = selected
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = false
        layer?.masksToBounds = false
        track.backgroundColor = Ink.hex(Opal.control).cgColor
        Opal.round(track, .group)
        layer?.addSublayer(track)
        pills = titles.map { _ in
            let pill = CALayer()
            pill.borderWidth = Opal.line
            Opal.round(pill, .control)
            Opal.Lift.control.raise(pill, flipped: isFlipped)
            track.addSublayer(pill)
            return pill
        }
        face.owner = self
        addSubview(face)
        focusRing.install(on: self)
        let widest = titles.map { ceil(TypeRole.name.words($0, MessagesInk.text).size().width) }.max() ?? 0
        setFrameSize(NSSize(width: (widest + Opal.Space.row) * CGFloat(titles.count) + Self.trackInset * 2, height: Self.height))
        updateLayers(animated: false)
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
        setAccessibilityValue(titles[selected])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func pick(_ title: String) {
        titles.firstIndex(of: title).map(pick)
    }

    private func pick(_ index: Int) {
        guard isArmed, titles.indices.contains(index), index != selected else { return }
        selected = index
        onPick?(index)
    }

    fileprivate func segment(_ index: Int) -> NSRect {
        let width = (bounds.width - Self.trackInset * 2) / CGFloat(titles.count)
        return NSRect(x: Self.trackInset + width * CGFloat(index), y: Self.trackInset, width: width, height: bounds.height - Self.trackInset * 2)
    }

    private func updateLayers(animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        track.frame = bounds
        for (index, pill) in pills.enumerated() {
            pill.frame = segment(index)
            let chosen = index == selected
            let fill = chosen ? Ink.hex(Opal.controlHover) : nil
            let edge = chosen ? Ink.hex(Opal.white).withAlphaComponent(Opal.hairlineAlpha) : nil
            if !animated {
                pill.backgroundColor = (fill ?? .clear).cgColor
                pill.borderColor = (edge ?? .clear).cgColor
            }
        }
        CATransaction.commit()
        if animated {
            for (index, pill) in pills.enumerated() {
                let chosen = index == selected
                let fill = chosen ? Ink.hex(Opal.controlHover) : nil
                let edge = chosen ? Ink.hex(Opal.white).withAlphaComponent(Opal.hairlineAlpha) : nil
                Motion.change(pill, .change, .fill(fill), .edge(edge))
            }
        }
        face.needsDisplay = true
    }

    override func layout() {
        super.layout()
        face.frame = bounds
        updateLayers(animated: false)
        focusRing.update(on: self, rect: bounds, corner: .group, shown: showsFocus, animated: false)
    }

    override func focusChanged() {
        focusRing.update(on: self, rect: bounds, corner: .group, shown: showsFocus, animated: true)
    }

    override func appearanceChanged(animated: Bool) {
        face.needsDisplay = true
    }

    fileprivate func drawLabels() {
        for (index, title) in titles.enumerated() {
            let rect = segment(index)
            let ink = index == selected ? MessagesInk.strong : MessagesInk.soft
            let words = TypeRole.name.words(title, ink)
            let size = words.size()
            words.draw(at: NSPoint(x: (rect.midX - size.width / 2).rounded(), y: (rect.midY - size.height / 2).rounded()))
        }
    }

    override func press(at point: NSPoint?) {
        guard let point else { return }
        titles.indices.first { segment($0).contains(point) }.map(pick)
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123: pick(selected - 1)
        case 124: pick(selected + 1)
        default: super.keyDown(with: event)
        }
    }

    override func accessibilityChildren() -> [Any]? {
        titles.indices.map { index in
            SegmentElement(title: titles[index], isOn: index == selected, frame: NSAccessibility.screenRect(fromView: self, rect: segment(index)), parent: self) { [weak self] in
                self?.pick(index)
            }
        }
    }
}

private final class QuietSegmentsFace: NSView {
    weak var owner: QuietSegments?
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) { owner?.drawLabels() }
}

private final class SegmentElement: NSAccessibilityElement {
    private let onPress: () -> Void

    init(title: String, isOn: Bool, frame: NSRect, parent: NSView, onPress: @escaping () -> Void) {
        self.onPress = onPress
        super.init()
        setAccessibilityRole(.radioButton)
        setAccessibilityLabel(title)
        setAccessibilityValue(isOn)
        setAccessibilityFrame(frame)
        setAccessibilityParent(parent)
    }

    override func accessibilityPerformPress() -> Bool {
        onPress()
        return true
    }
}

final class QuietSwitch: SettingsControl {
    enum Size {
        case standard
        case small

        var track: NSSize {
            switch self {
            case .standard: NSSize(width: Opal.Space.block, height: Opal.Space.large + Opal.Space.hair)
            case .small: NSSize(width: Opal.Space.row, height: Opal.Space.medium + Opal.Space.hair)
            }
        }

        var knob: CGFloat { track.height - Opal.line * 2 }
    }

    let size: Size
    var title = "" { didSet { setAccessibilityLabel(title) } }
    var isOn = false {
        didSet {
            guard isOn != oldValue else { return }
            updateLayers(animated: true)
            setAccessibilityValue(isOn)
        }
    }
    var onChange: ((Bool) -> Void)?

    private let track = CALayer()
    private let knob = CALayer()
    private let focusRing = QuietFocus.Ring()

    init(size: Size = .standard) {
        self.size = size
        super.init(frame: NSRect(origin: .zero, size: size.track))
        wantsLayer = true
        clipsToBounds = false
        layer?.masksToBounds = false
        track.borderWidth = Opal.line
        Opal.roundCapsule(track, height: size.track.height)
        layer?.addSublayer(track)
        Opal.roundCapsule(knob, height: size.knob)
        Opal.Lift.control.raise(knob, flipped: isFlipped)
        track.addSublayer(knob)
        focusRing.install(on: self)
        updateLayers(animated: false)
        setAccessibilityElement(true)
        setAccessibilityRole(.checkBox)
        setAccessibilitySubrole(.switch)
        setAccessibilityValue(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func toggle() {
        guard isArmed else { return }
        isOn.toggle()
        onChange?(isOn)
    }

    override func press(at point: NSPoint?) { toggle() }

    private var knobPosition: CGPoint {
        let side = size.knob
        let x = isOn ? bounds.width - Opal.line - side / 2 : Opal.line + side / 2
        return CGPoint(x: x, y: bounds.height / 2)
    }

    private func updateLayers(animated: Bool) {
        let fill = isOn ? Ink.hex(Opal.primary) : Ink.hex(Opal.control)
        let edge: NSColor? = isOn ? nil : MessagesInk.dim
        let knobColor = (isOn ? MessagesInk.strong : MessagesInk.soft).cgColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        track.frame = bounds
        knob.bounds = CGRect(x: 0, y: 0, width: size.knob, height: size.knob)
        knob.backgroundColor = knobColor
        if !animated {
            track.backgroundColor = fill.cgColor
            track.borderColor = (edge ?? .clear).cgColor
            knob.position = knobPosition
        }
        CATransaction.commit()
        if animated {
            Motion.change(track, .settle, .fill(fill), .edge(edge))
            Motion.change(knob, .settle, .position(knobPosition))
        }
    }

    override func layout() {
        super.layout()
        updateLayers(animated: false)
        focusRing.update(on: self, rect: bounds, corner: nil, shown: showsFocus, animated: false)
    }

    override func focusChanged() {
        focusRing.update(on: self, rect: bounds, corner: nil, shown: showsFocus, animated: true)
    }
}

final class QuietCheckbox: SettingsControl {
    static let boxSide = Opal.Space.large
    static let inset = Opal.Space.tight

    var title = "" { didSet { needsDisplay = true; setAccessibilityLabel(title) } }
    var role: TypeRole = .caption { didSet { sizeToFit(); needsDisplay = true } }
    var isOn = false {
        didSet {
            guard isOn != oldValue else { return }
            updateBox(animated: true)
            setAccessibilityValue(isOn)
        }
    }
    var onChange: ((Bool) -> Void)?

    private let boxLayer = CALayer()
    private let face = QuietCheckboxFace()
    private let focusRing = QuietFocus.Ring()

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.boxSide + Self.inset * 2, height: Self.boxSide + Self.inset))
        wantsLayer = true
        clipsToBounds = false
        layer?.masksToBounds = false
        boxLayer.borderWidth = Opal.line
        Opal.round(boxLayer, .tick)
        Opal.Lift.control.raise(boxLayer, flipped: isFlipped)
        layer?.addSublayer(boxLayer)
        face.owner = self
        addSubview(face)
        focusRing.install(on: self)
        updateBox(animated: false)
        setAccessibilityElement(true)
        setAccessibilityRole(.checkBox)
        setAccessibilityValue(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var label: NSAttributedString {
        role.words(title, role == .caption ? MessagesInk.soft : MessagesInk.text)
    }

    fileprivate var boxRect: NSRect {
        NSRect(x: Self.inset, y: ((bounds.height - Self.boxSide) / 2).rounded(), width: Self.boxSide, height: Self.boxSide)
    }

    func sizeToFit() {
        let textWidth = title.isEmpty ? 0 : Opal.Space.small + ceil(label.size().width)
        let height = max(Self.boxSide, role.line) + Self.inset
        setFrameSize(NSSize(width: Self.inset + Self.boxSide + textWidth + Self.inset, height: height))
    }

    func toggle() {
        guard isArmed else { return }
        isOn.toggle()
        onChange?(isOn)
    }

    override func press(at point: NSPoint?) { toggle() }

    private func updateBox(animated: Bool) {
        let fill: NSColor? = isOn ? Ink.hex(Opal.primary) : nil
        let edge = isOn ? Ink.hex(Opal.primary) : MessagesInk.dim
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        boxLayer.frame = boxRect
        if !animated {
            boxLayer.backgroundColor = (fill ?? .clear).cgColor
            boxLayer.borderColor = edge.cgColor
        }
        CATransaction.commit()
        if animated {
            Motion.change(boxLayer, .settle, .fill(fill), .edge(edge))
        }
        face.needsDisplay = true
    }

    override func layout() {
        super.layout()
        face.frame = bounds
        updateBox(animated: false)
        focusRing.update(on: self, rect: boxRect, corner: .tick, shown: showsFocus, animated: false)
    }

    override func focusChanged() {
        focusRing.update(on: self, rect: boxRect, corner: .tick, shown: showsFocus, animated: true)
    }

    override var needsDisplay: Bool {
        didSet { if needsDisplay { face.needsDisplay = true } }
    }

    fileprivate func drawFace() {
        let box = boxRect
        if isOn { Icon.tiny.draw("checkmark", MessagesInk.strong, in: box) }
        guard !title.isEmpty else { return }
        let text = label
        text.draw(at: NSPoint(x: box.maxX + Opal.Space.small, y: ((bounds.height - text.size().height) / 2).rounded()))
    }
}

private final class QuietCheckboxFace: NSView {
    weak var owner: QuietCheckbox?
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) { owner?.drawFace() }
}

final class OpalField: NSTextField {
    static let height = Opal.Space.block + Opal.Space.tight

    var isInvalid = false { didSet { updateRing(); needsDisplay = true } }
    var forcedFocus = false { didSet { updateRing(); needsDisplay = true } }
    var isArmed = true {
        didSet {
            isEnabled = isArmed
            alphaValue = isArmed ? 1 : 0.5
        }
    }

    private let focusRing = QuietFocus.Ring()

    override class var cellClass: AnyClass? {
        get { OpalFieldCell.self }
        set {}
    }

    convenience init(_ value: String, placeholder: String) {
        self.init(frame: NSRect(x: 0, y: 0, width: Opal.Space.block * 8, height: Self.height))
        wantsLayer = true
        clipsToBounds = false
        layer?.masksToBounds = false
        stringValue = value
        isBordered = false
        isBezeled = false
        drawsBackground = false
        focusRingType = .none
        isEditable = true
        isSelectable = true
        font = TypeRole.body.font
        textColor = MessagesInk.text
        placeholderAttributedString = TypeRole.body.placeholder(placeholder)
        focusRing.install(on: self)
    }

    private var isEditing: Bool { forcedFocus || (currentEditor() != nil && window?.isKeyWindow == true) }

    private func updateRing() {
        focusRing.update(on: self, rect: bounds, corner: .control, shown: isEditing || isInvalid, invalid: isInvalid, animated: false)
    }

    override func layout() {
        super.layout()
        updateRing()
    }

    override func draw(_ dirtyRect: NSRect) {
        Opal.surface(bounds, .control, fill: Ink.hex(Opal.raised), edge: isInvalid ? Ink.hex(Opal.error) : isEditing ? Ink.hex(Opal.violet) : Ink.hex(Opal.fieldEdge))
        super.draw(dirtyRect)
    }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        (currentEditor() as? NSTextView)?.insertionPointColor = MessagesInk.link
        updateRing()
        needsDisplay = true
        return true
    }

    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        updateRing()
        needsDisplay = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self)
        guard let window else { return }
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(keyChanged), name: name, object: window)
        }
    }

    @objc private func keyChanged() {
        updateRing()
        needsDisplay = true
    }
}

private final class OpalFieldCell: NSTextFieldCell {
    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        let natural = font.map { NSLayoutManager().defaultLineHeight(for: $0) } ?? rect.height
        let above = usesSingleLineMode ? ((rect.height - natural) / 2).rounded(.down) : Opal.Space.snug
        return super.drawingRect(forBounds: rect.insetBy(dx: Opal.Space.cozy, dy: above))
    }
}

final class OpalFieldGroup: QuietView {
    let field: OpalField
    private let labelText: String
    private let noteText: String?
    var error: String? {
        didSet {
            field.isInvalid = error != nil
            needsLayout = true
            needsDisplay = true
        }
    }

    init(label: String, value: String = "", placeholder: String = "", note: String? = nil, error: String? = nil) {
        self.labelText = label
        self.noteText = note
        self.error = error
        self.field = OpalField(value, placeholder: placeholder)
        super.init(frame: .zero)
        clipsToBounds = false
        field.usesSingleLineMode = true
        field.isInvalid = error != nil
        field.setAccessibilityLabel(label)
        addSubview(field)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var naturalHeight: CGFloat {
        let tail = error != nil || noteText != nil ? Opal.Space.tight + TypeRole.body.line : 0
        return TypeRole.label.line + Opal.Space.small + OpalField.height + tail
    }

    override func layout() {
        super.layout()
        field.frame = NSRect(x: 0, y: TypeRole.label.line + Opal.Space.small, width: bounds.width, height: OpalField.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        TypeRole.label.words(labelText, error != nil ? MessagesInk.danger : MessagesInk.soft).draw(at: .zero)
        let tailY = TypeRole.label.line + Opal.Space.small + OpalField.height + Opal.Space.tight
        if let error {
            TypeRole.body.words(error, MessagesInk.danger).draw(at: NSPoint(x: 0, y: tailY))
        } else if let noteText {
            TypeRole.body.words(noteText, MessagesInk.soft).draw(at: NSPoint(x: 0, y: tailY))
        }
    }
}

final class OpalSearchField: QuietView, NSTextFieldDelegate {
    static let height = OpalField.height

    let input = NSTextField(frame: .zero)
    let corner: Opal.Corner
    let surfaceFill: NSColor
    var shortcut: String? { didSet { needsLayout = true; needsDisplay = true } }
    var onChange: ((String) -> Void)?
    var onSubmit: ((String) -> Void)?
    var onEscape: (() -> Void)?
    var forcedFocus = false { didSet { updateRing(); needsDisplay = true } }
    var isArmed = true {
        didSet {
            input.isEnabled = isArmed
            alphaValue = isArmed ? 1 : 0.5
        }
    }

    private let focusRing = QuietFocus.Ring()

    init(placeholder: String = "Search", shortcut: String? = nil, corner: Opal.Corner = .control, surfaceFill: NSColor = Ink.hex(Opal.raised)) {
        self.shortcut = shortcut
        self.corner = corner
        self.surfaceFill = surfaceFill
        super.init(frame: NSRect(x: 0, y: 0, width: Opal.Space.block * 8, height: Self.height))
        wantsLayer = true
        clipsToBounds = false
        layer?.masksToBounds = false
        input.isBordered = false
        input.isBezeled = false
        input.drawsBackground = false
        input.focusRingType = .none
        input.usesSingleLineMode = true
        input.font = TypeRole.body.font
        input.textColor = MessagesInk.text
        input.placeholderAttributedString = TypeRole.body.placeholder(placeholder)
        input.delegate = self
        input.setAccessibilityLabel(placeholder)
        addSubview(input)
        focusRing.install(on: self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var text: String {
        get { input.stringValue }
        set { input.stringValue = newValue }
    }

    private var isEditing: Bool { forcedFocus || (input.currentEditor() != nil && window?.isKeyWindow == true) }

    private func updateRing() {
        focusRing.update(on: self, rect: bounds, corner: corner, shown: isEditing, animated: false)
    }

    override func mouseDown(with event: NSEvent) {
        guard isArmed else { return }
        window?.makeFirstResponder(input)
    }

    override func layout() {
        super.layout()
        let left = Opal.Space.small + Icon.standard.rawValue + Opal.Space.snug
        let shortcutWidth = shortcut.map { ceil(TypeRole.keys.words($0, MessagesInk.soft).size().width) + Opal.Space.cozy } ?? Opal.Space.cozy
        let natural = TypeRole.body.line
        input.frame = NSRect(x: left, y: ((bounds.height - natural) / 2).rounded(), width: max(bounds.width - left - shortcutWidth, 0), height: natural)
        updateRing()
    }

    override func draw(_ dirtyRect: NSRect) {
        Opal.surface(bounds, corner, fill: surfaceFill, edge: isEditing ? Ink.hex(Opal.violet) : Ink.hex(Opal.fieldEdge))
        Icon.standard.draw("magnifyingglass", MessagesInk.soft, in: NSRect(x: Opal.Space.small, y: (bounds.height - Icon.standard.rawValue) / 2, width: Icon.standard.rawValue, height: Icon.standard.rawValue))
        if let shortcut, input.stringValue.isEmpty {
            let words = TypeRole.keys.words(shortcut, MessagesInk.soft)
            let size = words.size()
            words.draw(at: NSPoint(x: bounds.width - Opal.Space.cozy - size.width, y: ((bounds.height - size.height) / 2).rounded()))
        }
    }

    func controlTextDidBeginEditing(_ obj: Notification) {
        (input.currentEditor() as? NSTextView)?.insertionPointColor = MessagesInk.link
        updateRing()
        needsDisplay = true
    }

    func controlTextDidChange(_ obj: Notification) {
        needsDisplay = true
        onChange?(input.stringValue)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        updateRing()
        needsDisplay = true
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)):
            onSubmit?(input.stringValue)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            onEscape?()
            return true
        default:
            return false
        }
    }
}
