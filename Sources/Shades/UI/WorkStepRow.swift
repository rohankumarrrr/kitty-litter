import AppKit
import ShadesCore

final class RunningCatView: QuietView {
    static let poseKey = "workPose"
    private static let frameSeconds: CFTimeInterval = 0.2
    private static let poses: [CatPose] = [
        CatPose(frame: .run1, glint: .thinking(bright: true)),
        CatPose(frame: .run2, glint: .thinking(bright: true)),
        CatPose(frame: .run1, glint: .thinking(bright: false)),
        CatPose(frame: .run2, glint: .thinking(bright: false)),
    ]

    private let jacket: UInt32?
    private let isMoving: Bool

    init(jacket: UInt32?, isMoving: Bool) {
        self.jacket = jacket
        self.isMoving = isMoving
        super.init(frame: .zero)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { PictureDrawing.space == nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    var isAnimating: Bool { loop.isRunning }

    override func updateLayer() {
        guard let layer else { return }
        layer.magnificationFilter = .nearest
        layer.minificationFilter = .nearest
        layer.contents = CatStamp.image(Self.poses[0], jacket: jacket, on: self)
        loop.restart()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        loop.check()
    }

    private lazy var loop: MotionLoop = {
        let loop = MotionLoop(on: self, start: { [weak self] in self?.run(on: $0) }, stop: { $0.removeAnimation(forKey: Self.poseKey) })
        loop.isWanted = isMoving
        return loop
    }()

    private func run(on layer: CALayer) {
        let frames = Self.poses.map { CatStamp.image($0, jacket: jacket, on: self) }
        layer.add(Motion.frames(frames, each: Self.frameSeconds), forKey: Self.poseKey)
    }

    override func draw(_ dirtyRect: NSRect) {
        let tick = isMoving && !Motion.isReduced ? Int(CACurrentMediaTime() / Self.frameSeconds) % Self.poses.count : 0
        CatStamp.draw(Self.poses[tick], jacket: jacket, in: bounds, on: self)
    }
}

private final class ShimmerLineView: QuietView {
    private let words: NSAttributedString
    private lazy var shimmer = Shimmer(on: self)

    var isShimmering: Bool {
        get { shimmer.isOn }
        set { shimmer.isOn = newValue }
    }

    var isShimmerRunning: Bool { shimmer.isRunning }

    init(_ words: NSAttributedString) {
        self.words = words
        super.init(frame: .zero)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func naturalSize(maxWidth: CGFloat) -> NSSize {
        let box = words.boundingRect(with: NSSize(width: maxWidth, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading])
        return NSSize(width: min(ceil(box.width), maxWidth), height: ceil(box.height))
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        shimmer.fit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        shimmer.fit()
    }

    override func draw(_ dirtyRect: NSRect) {
        words.draw(with: bounds, options: [.usesLineFragmentOrigin, .usesFontLeading])
    }
}

private final class ChevronMark: QuietView {
    var isOpen = false { didSet { updateRotation(animated: true) } }

    init(isOpen: Bool) {
        self.isOpen = isOpen
        super.init(frame: NSRect(x: 0, y: 0, width: Icon.small.rawValue, height: Icon.small.rawValue))
        wantsLayer = true
        updateRotation(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        updateRotation(animated: false)
    }

    private func updateRotation(animated: Bool) {
        guard let layer else { return }
        let midX = bounds.midX
        let midY = bounds.midY
        let target: CATransform3D
        if isOpen {
            let toCenter = CATransform3DMakeTranslation(midX, midY, 0)
            let rotated = CATransform3DRotate(toCenter, .pi / 2, 0, 0, 1)
            target = CATransform3DTranslate(rotated, -midX, -midY, 0)
        } else {
            target = CATransform3DIdentity
        }
        if animated {
            Motion.change(layer, .change, .shape(target))
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.transform = target
            CATransaction.commit()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        Icon.small.draw("chevron.right", MessagesInk.soft, in: bounds)
    }
}

final class WorkFoldTrigger: QuietView, FocusUpdating {
    var onPress: (() -> Void)?
    private var hovering = false { didSet { if hovering != oldValue { needsDisplay = true } } }
    private var tracker: NSTrackingArea?
    private let focusRing = QuietFocus.Ring()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        focusRing.install(on: self)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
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
        if hovering {
            Opal.surface(bounds, .control, fill: MessagesInk.hover)
        }
    }
}

final class WorkStepRow: ChannelRowView {
    static let kindOrder: [RunWork.Kind] = [.command, .edit, .search, .read, .subtask, .tool]

    private static let discSide: CGFloat = Opal.Space.row
    private static let discOverlap: CGFloat = Opal.Space.snug
    private static let checkBoxSide: CGFloat = Icon.standard.rawValue
    private static let activeDotSide: CGFloat = Opal.Space.snug

    let run: RunWork
    let isGoing: Bool
    private(set) var isExpanded: Bool
    var onToggle: (() -> Void)?

    private let look: ChannelSpeakerLook
    private let now: Date
    private let hasFold: Bool
    private let kinds: [RunWork.Kind]
    private let summaryText: String

    private var trigger: WorkFoldTrigger?
    private var chevron: ChevronMark?
    private var catView: RunningCatView?
    private let summaryLine: ShimmerLineView
    private var liveSublines: [(kind: RunWork.Kind, label: ShimmerLineView)] = []
    private var liveSublineFrames: [(icon: NSRect, label: NSRect)] = []

    private var detailRowsBuilt = false
    private var detailItems: [(kind: RunWork.Kind?, text: NSAttributedString)] = []
    private var detailRailRect: NSRect = .zero
    private var detailFrames: [(icon: NSRect?, text: NSRect)] = []

    private var planCardRect: NSRect = .zero
    private var planTitleRect: NSRect = .zero
    private var planCountRect: NSRect = .zero
    private var planItemFrames: [(box: NSRect, text: NSRect, step: RunWork.ListedStep, words: NSAttributedString)] = []
    private var discRects: [(kind: RunWork.Kind, rect: NSRect)] = []

    init(run: RunWork, look: ChannelSpeakerLook, isGoing: Bool, isExpanded: Bool = false, now: Date = Date()) {
        self.run = run
        self.look = look
        self.isGoing = isGoing
        self.isExpanded = isExpanded
        self.now = now
        kinds = Self.kinds(in: run)
        let elapsedSeconds = Self.elapsedSeconds(of: run, isGoing: isGoing, now: now)
        hasFold = !run.taken.isEmpty || run.latest != nil || run.subtasks != nil || (!isGoing && elapsedSeconds >= 1)
        summaryText = Self.summary(of: run, isGoing: isGoing, now: now)
        summaryLine = ShimmerLineView(TypeRole.body.words(summaryText, MessagesInk.soft, cut: .byTruncatingTail))
        super.init(frame: .zero)

        if hasFold {
            let foldTrigger = WorkFoldTrigger(frame: .zero)
            foldTrigger.setAccessibilityLabel(summaryText)
            foldTrigger.onPress = { [weak self] in self?.toggle() }
            addSubview(foldTrigger)
            trigger = foldTrigger

            let mark = ChevronMark(isOpen: isExpanded)
            addSubview(mark)
            chevron = mark
        }

        if isGoing {
            let cat = RunningCatView(jacket: look.jacket, isMoving: true)
            addSubview(cat)
            catView = cat
        }

        summaryLine.isShimmering = isGoing
        addSubview(summaryLine)

        if isGoing && hasFold {
            for live in Self.liveItems(of: run) {
                let line = ShimmerLineView(TypeRole.caption.words(live.text, MessagesInk.soft, cut: .byTruncatingTail))
                line.isShimmering = true
                addSubview(line)
                liveSublines.append((live.kind, line))
            }
        }

        if isExpanded && hasFold {
            ensureDetailsBuilt()
        }

        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(accessibilityWords())
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var takesFocus: Bool { hasFold }
    override var isPressable: Bool { hasFold }

    var foldTrigger: WorkFoldTrigger? { trigger }
    var isSummaryShimmering: Bool { summaryLine.isShimmering }
    var isSummaryShimmerRunning: Bool { summaryLine.isShimmerRunning }
    var isCatPresent: Bool { catView != nil }
    var isDetailsBuilt: Bool { detailRowsBuilt }
    var summary: String { summaryText }
    var liveLineCount: Int { liveSublines.count }
    var hasPlanCard: Bool { !run.checklist.isEmpty }
    var planCardFrame: NSRect { planCardRect }

    static func isWorthShowing(_ run: RunWork, isGoing: Bool, now: Date = Date()) -> Bool {
        isGoing || !run.taken.isEmpty || !run.checklist.isEmpty || elapsedSeconds(of: run, isGoing: false, now: now) >= 1
    }

    static func elapsed(_ seconds: TimeInterval) -> String {
        let total = max(Int(seconds.rounded(.down)), 1)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let remainder = total % 60
        if hours > 0 {
            return minutes > 0 ? "\(hours)h \(minutes)m" : "\(hours)h"
        }
        if minutes > 0 {
            return "\(minutes)m"
        }
        return "\(remainder)s"
    }

    func toggle() {
        guard hasFold else { return }
        isExpanded.toggle()
        chevron?.isOpen = isExpanded
        if isExpanded { ensureDetailsBuilt() }
        setAccessibilityLabel(accessibilityWords())
        needsDisplay = true
        onToggle?()
    }

    override func press() {
        toggle()
    }

    private func ensureDetailsBuilt() {
        guard !detailRowsBuilt else { return }
        detailRowsBuilt = true
        var items: [(kind: RunWork.Kind?, text: NSAttributedString)] = []
        for kind in Self.kindOrder {
            guard let count = run.taken[kind], count > 0 else { continue }
            items.append((kind, TypeRole.caption.words(Self.completedLabel(kind, count: count), MessagesInk.soft)))
        }
        let seconds = Self.elapsedSeconds(of: run, isGoing: isGoing, now: now)
        if seconds >= 1 {
            let prefix = isGoing ? "Working for" : "Worked for"
            items.append((nil, TypeRole.caption.words("\(prefix) \(Self.elapsed(seconds))", MessagesInk.dim)))
        }
        if items.isEmpty {
            items.append((nil, TypeRole.caption.words(summaryText, MessagesInk.soft)))
        }
        detailItems = items
    }

    override func fit(width: CGFloat) -> CGFloat {
        let col = Self.column(in: width)
        var y = Opal.Space.snug
        discRects = []
        liveSublineFrames = []
        detailFrames = []
        detailRailRect = .zero
        planCardRect = .zero
        planItemFrames = []

        let rowHeight = max(Self.discSide, TypeRole.body.line)
        var cursorX = col.minX

        if let chevron {
            let markY = y + ((rowHeight - Icon.small.rawValue) / 2).rounded()
            chevron.frame = NSRect(x: cursorX, y: markY, width: Icon.small.rawValue, height: Icon.small.rawValue)
            cursorX += Icon.small.rawValue + Opal.Space.snug
        }

        if hasFold && !kinds.isEmpty {
            let shown = Array(kinds.prefix(3))
            for (index, kind) in shown.enumerated() {
                let discX = cursorX + CGFloat(index) * (Self.discSide - Self.discOverlap)
                let discY = y + ((rowHeight - Self.discSide) / 2).rounded()
                discRects.append((kind, NSRect(x: discX, y: discY, width: Self.discSide, height: Self.discSide)))
            }
            let totalDiscWidth = Self.discSide + CGFloat(max(shown.count - 1, 0)) * (Self.discSide - Self.discOverlap)
            cursorX += totalDiscWidth + Opal.Space.snug
        }

        if let catView {
            let catSide = Icon.standard.rawValue
            let catY = y + ((rowHeight - catSide) / 2).rounded()
            catView.frame = NSRect(x: cursorX, y: catY, width: catSide, height: catSide)
            cursorX += catSide + Opal.Space.snug
        }

        let summaryMaxWidth = max(col.maxX - cursorX, Opal.Space.section)
        let summarySize = summaryLine.naturalSize(maxWidth: summaryMaxWidth)
        let summaryY = y + ((rowHeight - summarySize.height) / 2).rounded()
        summaryLine.frame = NSRect(x: cursorX, y: summaryY, width: summarySize.width, height: summarySize.height)

        if let trigger {
            let hitWidth = min(max(summaryLine.frame.maxX - col.minX + Opal.Space.small, Opal.Space.section * 2), col.width)
            trigger.frame = NSRect(
                x: col.minX - Opal.Space.tight,
                y: y - Opal.Space.tight,
                width: hitWidth + Opal.Space.small,
                height: rowHeight + Opal.Space.small
            )
        }

        y += rowHeight

        if isGoing && !liveSublines.isEmpty {
            y += Opal.Space.tight
            let subLeft = col.minX + Opal.Space.roomy
            for (index, entry) in liveSublines.enumerated() {
                if index > 0 { y += Opal.Space.tight }
                let lineHeight = max(Icon.standard.rawValue, TypeRole.caption.line)
                let iconRect = NSRect(
                    x: subLeft,
                    y: y + ((lineHeight - Icon.standard.rawValue) / 2).rounded(),
                    width: Icon.standard.rawValue,
                    height: Icon.standard.rawValue
                )
                let labelX = iconRect.maxX + Opal.Space.snug
                let labelSize = entry.label.naturalSize(maxWidth: max(col.maxX - labelX, Opal.Space.section))
                let labelRect = NSRect(
                    x: labelX,
                    y: y + ((lineHeight - labelSize.height) / 2).rounded(),
                    width: labelSize.width,
                    height: labelSize.height
                )
                entry.label.frame = labelRect
                liveSublineFrames.append((iconRect, labelRect))
                y += lineHeight
            }
        }

        if isExpanded && hasFold {
            ensureDetailsBuilt()
            y += Opal.Space.small
            let detailStartY = y
            let railX = col.minX + Opal.Space.snug
            let itemX = railX + Opal.Space.medium
            for (index, item) in detailItems.enumerated() {
                if index > 0 { y += Opal.Space.small }
                let iconRect: NSRect?
                let textX: CGFloat
                let rowH = max(item.kind != nil ? Icon.standard.rawValue : 0, TypeRole.caption.line)
                if item.kind != nil {
                    iconRect = NSRect(
                        x: itemX,
                        y: y + ((rowH - Icon.standard.rawValue) / 2).rounded(),
                        width: Icon.standard.rawValue,
                        height: Icon.standard.rawValue
                    )
                    textX = itemX + Icon.standard.rawValue + Opal.Space.snug
                } else {
                    iconRect = nil
                    textX = itemX
                }
                let textWidth = max(col.maxX - textX, Opal.Space.section)
                let textHeight = ceil(item.text.boundingRect(with: NSSize(width: textWidth, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading]).height)
                let textRect = NSRect(x: textX, y: y + ((rowH - textHeight) / 2).rounded(), width: textWidth, height: textHeight)
                detailFrames.append((iconRect, textRect))
                y += max(rowH, textHeight)
            }
            detailRailRect = NSRect(x: railX, y: detailStartY, width: Opal.line, height: max(y - detailStartY, Opal.Space.small))
        }

        if !run.checklist.isEmpty {
            y += Opal.Space.medium
            let cardTop = y
            let innerLeft = col.minX + Opal.Space.large
            let innerRight = col.maxX - Opal.Space.large
            var cardY = cardTop + Opal.Space.medium

            let titleWords = TypeRole.name.words("To-dos", MessagesInk.strong)
            let doneCount = run.checklist.filter { $0.state == .done }.count
            let countWords = TypeRole.count.words("\(doneCount) of \(run.checklist.count)", MessagesInk.soft)
            let titleSize = titleWords.size()
            let countSize = countWords.size()
            let headerHeight = max(ceil(titleSize.height), ceil(countSize.height))
            planTitleRect = NSRect(x: innerLeft, y: cardY, width: ceil(titleSize.width), height: headerHeight)
            planCountRect = NSRect(x: innerRight - ceil(countSize.width), y: cardY, width: ceil(countSize.width), height: headerHeight)
            cardY += headerHeight + Opal.Space.medium

            let textLeft = innerLeft + Self.checkBoxSide + Opal.Space.small
            let textRoom = max(innerRight - textLeft, Opal.Space.section)
            for (index, step) in run.checklist.enumerated() {
                if index > 0 { cardY += Opal.Space.small }
                let words = Self.stepWords(step)
                let box = words.boundingRect(with: NSSize(width: textRoom, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading])
                let textHeight = ceil(box.height)
                let itemHeight = max(Self.checkBoxSide, textHeight)
                let checkRect = NSRect(
                    x: innerLeft,
                    y: cardY + ((TypeRole.body.line - Self.checkBoxSide) / 2).rounded(),
                    width: Self.checkBoxSide,
                    height: Self.checkBoxSide
                )
                let textRect = NSRect(x: textLeft, y: cardY, width: textRoom, height: textHeight)
                planItemFrames.append((checkRect, textRect, step, words))
                cardY += itemHeight
            }
            cardY += Opal.Space.medium
            planCardRect = NSRect(x: col.minX, y: cardTop, width: col.width, height: cardY - cardTop)
            y = planCardRect.maxY
        }

        return y + Opal.Space.snug
    }

    override func draw(_ dirtyRect: NSRect) {
        for (index, entry) in discRects.enumerated().reversed() {
            if index > 0 {
                MessagesInk.paper.setFill()
                NSBezierPath(ovalIn: entry.rect.insetBy(dx: -Opal.Space.hair, dy: -Opal.Space.hair)).fill()
            }
            MessagesInk.control.setFill()
            NSBezierPath(ovalIn: entry.rect).fill()
            Icon.standard.draw(Self.symbol(for: entry.kind), MessagesInk.soft, in: entry.rect)
        }

        for (index, frame) in liveSublineFrames.enumerated() {
            Icon.standard.draw(Self.symbol(for: liveSublines[index].kind), MessagesInk.soft, in: frame.icon)
        }

        if isExpanded && !detailFrames.isEmpty {
            MessagesInk.line.setFill()
            detailRailRect.fill()
            for (index, frame) in detailFrames.enumerated() {
                let item = detailItems[index]
                if let iconRect = frame.icon, let kind = item.kind {
                    Icon.standard.draw(Self.symbol(for: kind), MessagesInk.soft, in: iconRect)
                }
                item.text.draw(with: frame.text, options: [.usesLineFragmentOrigin, .usesFontLeading])
            }
        }

        if !planCardRect.isEmpty {
            Opal.surface(planCardRect, .card, fill: MessagesInk.raised, edge: MessagesInk.line)
            TypeRole.name.words("To-dos", MessagesInk.strong).draw(in: planTitleRect)
            let doneCount = run.checklist.filter { $0.state == .done }.count
            TypeRole.count.words("\(doneCount) of \(run.checklist.count)", MessagesInk.soft).draw(in: planCountRect)
            for item in planItemFrames {
                drawStepBox(item.step.state, in: item.box)
                item.words.draw(with: item.text, options: [.usesLineFragmentOrigin, .usesFontLeading])
            }
        }

        if isFocused, let trigger {
            QuietFocus.rowRing(trigger.frame, .control)
        }
    }

    private func drawStepBox(_ state: RunWork.ListedStep.State, in rect: NSRect) {
        switch state {
        case .done:
            Opal.surface(rect, .code, fill: MessagesInk.good)
            Icon.tiny.draw("checkmark", MessagesInk.paper, in: rect)
        case .underWay:
            Opal.surface(rect, .code, fill: MessagesInk.paper, edge: MessagesInk.accent)
            let dot = NSRect(
                x: rect.midX - Self.activeDotSide / 2,
                y: rect.midY - Self.activeDotSide / 2,
                width: Self.activeDotSide,
                height: Self.activeDotSide
            )
            MessagesInk.accent.setFill()
            NSBezierPath(ovalIn: dot).fill()
        case .waiting:
            Opal.surface(rect, .code, fill: MessagesInk.paper, edge: MessagesInk.fieldEdge)
        }
    }

    private func accessibilityWords() -> String {
        var parts = [summaryText]
        if !run.checklist.isEmpty {
            let done = run.checklist.filter { $0.state == .done }.count
            parts.append("To-dos, \(done) of \(run.checklist.count)")
            parts.append(contentsOf: run.checklist.map(\.words))
        }
        return parts.joined(separator: ", ")
    }

    private static func stepWords(_ step: RunWork.ListedStep) -> NSAttributedString {
        switch step.state {
        case .done:
            var attributes = TypeRole.body.attributes(MessagesInk.soft)
            attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            attributes[.strikethroughColor] = MessagesInk.soft
            return NSAttributedString(string: step.words, attributes: attributes)
        case .underWay:
            return TypeRole.body.words(step.words, MessagesInk.text)
        case .waiting:
            return TypeRole.body.words(step.words, MessagesInk.soft)
        }
    }

    private static func kinds(in run: RunWork) -> [RunWork.Kind] {
        var list = kindOrder.filter { (run.taken[$0] ?? 0) > 0 }
        if let latest = run.latest, !list.contains(latest.kind) {
            list.insert(latest.kind, at: 0)
        }
        if run.subtasks != nil, !list.contains(.subtask) {
            list.append(.subtask)
        }
        return list
    }

    private static func liveItems(of run: RunWork) -> [(kind: RunWork.Kind, text: String)] {
        var items: [(kind: RunWork.Kind, text: String)] = []
        if let latest = run.latest, latest.isUnderWay {
            let base = CatWords.step(latest.kind, isOne: latest.inARow == 1)
            let suffix = latest.inARow > 1 ? " · \(latest.inARow)" : ""
            items.append((latest.kind, "\(base)\(suffix)"))
        }
        if let subtasks = run.subtasks {
            let text = subtasks.inARow == 1 ? "Running a subtask" : "Running \(subtasks.inARow) subtasks"
            items.append((.subtask, text))
        }
        return items
    }

    private static func elapsedSeconds(of run: RunWork, isGoing: Bool, now: Date) -> TimeInterval {
        let end = isGoing ? now : (run.endedAt ?? run.movedAt)
        return max(end.timeIntervalSince(run.startedAt), 0)
    }

    private static func summary(of run: RunWork, isGoing: Bool, now: Date) -> String {
        let seconds = elapsedSeconds(of: run, isGoing: isGoing, now: now)
        if isGoing {
            if let latest = run.latest, latest.isUnderWay {
                return "\(CatWords.step(latest.kind, isOne: latest.inARow == 1))…"
            }
            if !run.taken.isEmpty || run.subtasks != nil {
                return seconds >= 1 ? "Working for \(elapsed(seconds))" : "Working…"
            }
            return CatWords.thinking
        }
        let total = run.taken.values.reduce(0, +)
        if total > 0 {
            return "Worked through \(total) \(total == 1 ? "step" : "steps")"
        }
        return "Worked for \(elapsed(max(seconds, 1)))"
    }

    private static func completedLabel(_ kind: RunWork.Kind, count: Int) -> String {
        switch kind {
        case .command: return count == 1 ? "Ran 1 command" : "Ran \(count) commands"
        case .edit: return count == 1 ? "Edited 1 file" : "Edited \(count) files"
        case .search: return count == 1 ? "Searched once" : "Searched \(count) times"
        case .read: return count == 1 ? "Read 1 file" : "Read \(count) files"
        case .subtask: return count == 1 ? "Ran 1 subtask" : "Ran \(count) subtasks"
        case .tool: return count == 1 ? "Used 1 tool" : "Used \(count) tools"
        }
    }

    private static func symbol(for kind: RunWork.Kind) -> String {
        switch kind {
        case .command: return "terminal"
        case .edit: return "pencil"
        case .search: return "magnifyingglass"
        case .read: return "doc.text"
        case .subtask: return "square.stack.3d.up"
        case .tool: return "wrench"
        }
    }
}
