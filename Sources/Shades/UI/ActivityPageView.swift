import AppKit
import ShadesCore

struct ActivityRowAction {
    var title: String
    var style: QuietButton.Style = .outlined
    var run: () -> Void
}

struct ActivityIdeaItem {
    var id: String
    var title: String
    var detail: String
    var review: String?
    var metadata: String?
    var symbol: String = "lightbulb"
    var actions: [ActivityRowAction]
    var overflowActions: [OpalMenu.Entry] = []
    var onOpenThread: (() -> Void)?
}

struct ActivityIdeaGroup {
    var id: String
    var name: String
    var jacket: UInt32?
    var subtitle: String?
    var items: [ActivityIdeaItem]
}

final class ActivityBoardRow: QuietView {
    private static let tileSide = Opal.Space.row + Opal.Space.tight
    private static let narrowWrapWidth: CGFloat = Opal.Space.block * 20

    let rowID: String
    let symbol: String
    let title: String
    let detail: String
    let review: String?
    let metadata: String?
    let isStopped: Bool
    let alwaysShowsFullDetail: Bool
    let buttons: [QuietButton]
    let overflowButton: QuietButton?
    let overflowEntries: [OpalMenu.Entry]
    weak var menuHost: NSView?
    var showsDivider = true { didSet { if showsDivider != oldValue { needsDisplay = true } } }
    var onLayoutChange: (() -> Void)?
    var onOpenThread: (() -> Void)?

    private(set) var isExpanded = false
    private(set) var openMenu: OpalMenuView?
    private let fullDetailBlock: ChannelTextBlock?
    private let reviewBlock: ChannelTextBlock?
    private(set) var textTapRect: NSRect = .zero
    private var reviewRailRect: NSRect = .zero

    init(
        id: String,
        symbol: String,
        title: String,
        detail: String,
        review: String? = nil,
        metadata: String? = nil,
        isStopped: Bool = true,
        alwaysShowsFullDetail: Bool = false,
        actions: [ActivityRowAction] = [],
        overflowEntries: [OpalMenu.Entry] = []
    ) {
        self.rowID = id
        self.symbol = symbol
        self.title = title
        self.detail = detail
        self.review = review
        self.metadata = metadata
        self.isStopped = isStopped
        self.alwaysShowsFullDetail = alwaysShowsFullDetail
        self.overflowEntries = overflowEntries
        self.buttons = actions.map { QuietButton($0.title, style: $0.style, size: .small, onPress: $0.run) }
        if !overflowEntries.isEmpty {
            let more = QuietButton("More actions", style: .text, size: .iconSmall)
            more.symbol = "ellipsis"
            more.opensMenu = true
            self.overflowButton = more
        } else {
            self.overflowButton = nil
        }
        if alwaysShowsFullDetail, !detail.isEmpty {
            fullDetailBlock = ChannelTextBlock(ChannelMarkdown.attributed(detail, as: .body))
        } else {
            fullDetailBlock = nil
        }
        reviewBlock = review.map { ChannelTextBlock(ChannelMarkdown.attributed($0, as: .body)) }

        super.init(frame: .zero)
        buttons.forEach(addSubview)
        if let overflowButton {
            overflowButton.onPress = { [weak self] in self?.toggleOverflowMenu() }
            addSubview(overflowButton)
        }
        fullDetailBlock?.show(in: self)
        reviewBlock?.show(in: self)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel([title, fullDetailBlock?.string ?? detail, reviewBlock?.string ?? review, metadata].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var allActionButtons: [QuietButton] {
        overflowButton.map { buttons + [$0] } ?? buttons
    }

    private var actionsTotalWidth: CGFloat {
        let all = allActionButtons
        guard !all.isEmpty else { return 0 }
        return all.reduce(0) { $0 + $1.frame.width } + Opal.Space.snug * CGFloat(all.count - 1)
    }

    func wrapsActions(for width: CGFloat) -> Bool {
        guard !allActionButtons.isEmpty else { return false }
        let side = Opal.Space.large
        let textLeft = side + Self.tileSide + Opal.Space.medium
        let inlineRoom = width - textLeft - side - actionsTotalWidth - Opal.Space.medium
        return width < Self.narrowWrapWidth || inlineRoom < Opal.Space.section * 4
    }

    private func textColumnWidth(for width: CGFloat) -> CGFloat {
        let side = Opal.Space.large
        let textLeft = side + Self.tileSide + Opal.Space.medium
        if !allActionButtons.isEmpty && !wrapsActions(for: width) {
            return max(width - textLeft - side - actionsTotalWidth - Opal.Space.medium, Opal.Space.section * 2)
        }
        return max(width - textLeft - side, Opal.Space.section * 2)
    }

    private func detailHeight(for textWidth: CGFloat) -> CGFloat {
        if let fullDetailBlock {
            return fullDetailBlock.fit(width: textWidth)
        }
        guard !detail.isEmpty else { return 0 }
        let words = TypeRole.body.words(detail, MessagesInk.soft)
        if isExpanded {
            return max(ceil(words.boundingRect(with: NSSize(width: textWidth, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height), TypeRole.body.line)
        }
        let maxLines = ceil(TypeRole.body.line * 2)
        let measured = ceil(words.boundingRect(with: NSSize(width: textWidth, height: maxLines), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine]).height)
        return min(max(measured, TypeRole.body.line), maxLines)
    }

    private var actionButtonHeight: CGFloat {
        allActionButtons.map(\.frame.height).max() ?? QuietButton.Size.small.height
    }

    private func wrappedActionOrigins(for width: CGFloat, textLeft: CGFloat, startY: CGFloat) -> (origins: [NSPoint], maxY: CGFloat) {
        let side = Opal.Space.large
        let maxRight = max(width - side, textLeft + Opal.Space.section)
        let rowHeight = actionButtonHeight
        var x = textLeft
        var y = startY
        var origins: [NSPoint] = []
        for button in allActionButtons {
            let buttonWidth = button.frame.width
            if x > textLeft && x + buttonWidth > maxRight {
                x = textLeft
                y += rowHeight + Opal.Space.snug
            }
            origins.append(NSPoint(x: x, y: y + ((rowHeight - button.frame.height) / 2).rounded()))
            x += buttonWidth + Opal.Space.snug
        }
        return (origins, y + rowHeight)
    }

    func naturalHeight(width: CGFloat) -> CGFloat {
        let side = Opal.Space.large
        let textLeft = side + Self.tileSide + Opal.Space.medium
        let textWidth = textColumnWidth(for: width)
        let titleHeight = max(ceil(TypeRole.name.words(title, MessagesInk.strong).boundingRect(with: NSSize(width: textWidth, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height), TypeRole.name.line)
        var textHeight = titleHeight
        let bodyH = detailHeight(for: textWidth)
        if bodyH > 0 { textHeight += Opal.Space.hair + bodyH }
        if let reviewBlock {
            textHeight += Opal.Space.small + reviewBlock.fit(width: max(textWidth - Opal.Space.medium, Opal.Space.section))
        }
        if let metadata, !metadata.isEmpty {
            textHeight += Opal.Space.tight + TypeRole.caption.line
        }
        let main = max(Self.tileSide, textHeight)
        if !allActionButtons.isEmpty, wrapsActions(for: width) {
            let wrapped = wrappedActionOrigins(for: width, textLeft: textLeft, startY: Opal.Space.medium + main + Opal.Space.small)
            return wrapped.maxY + Opal.Space.medium
        }
        return Opal.Space.medium * 2 + main
    }

    func toggleExpanded() {
        guard !alwaysShowsFullDetail, !detail.isEmpty else { return }
        isExpanded.toggle()
        needsLayout = true
        needsDisplay = true
        onLayoutChange?()
    }

    @discardableResult
    func toggleOverflowMenu() -> OpalMenuView? {
        if let openMenu {
            openMenu.dismiss()
            return nil
        }
        guard let overflowButton, !overflowEntries.isEmpty else { return nil }
        let menu = OpalMenuView(overflowEntries, density: .dropdown)
        overflowButton.isMenuOpen = true
        menu.onDismiss = { [weak self] in
            self?.openMenu = nil
            self?.overflowButton?.isMenuOpen = false
        }
        openMenu = menu
        menu.present(from: overflowButton, in: menuHost ?? window?.contentView)
        return menu
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard textTapRect.contains(point) else { return super.mouseUp(with: event) }
        if !alwaysShowsFullDetail && !detail.isEmpty {
            toggleExpanded()
        } else {
            onOpenThread?()
        }
    }

    override func layout() {
        super.layout()
        let side = Opal.Space.large
        let textLeft = side + Self.tileSide + Opal.Space.medium
        let textWidth = textColumnWidth(for: bounds.width)
        let titleHeight = max(ceil(TypeRole.name.words(title, MessagesInk.strong).boundingRect(with: NSSize(width: textWidth, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height), TypeRole.name.line)
        var y = Opal.Space.medium + titleHeight
        if let fullDetailBlock {
            y += Opal.Space.hair
            let h = fullDetailBlock.fit(width: textWidth)
            fullDetailBlock.place(at: NSPoint(x: textLeft, y: y), in: self)
            y += h
        } else if !detail.isEmpty {
            y += Opal.Space.hair + detailHeight(for: textWidth)
        }
        if let reviewBlock {
            y += Opal.Space.small
            let h = reviewBlock.fit(width: max(textWidth - Opal.Space.medium, Opal.Space.section))
            reviewBlock.place(at: NSPoint(x: textLeft + Opal.Space.medium, y: y), in: self)
            reviewRailRect = NSRect(x: textLeft, y: y, width: Opal.Space.hair, height: h)
            y += h
        } else {
            reviewRailRect = .zero
        }
        if let metadata, !metadata.isEmpty {
            y += Opal.Space.tight + TypeRole.caption.line
        }
        textTapRect = NSRect(x: textLeft, y: Opal.Space.medium, width: textWidth, height: max(y - Opal.Space.medium, Self.tileSide))

        let all = allActionButtons
        guard !all.isEmpty else { return }
        let mainBottom = max(Opal.Space.medium + Self.tileSide, y)
        if wrapsActions(for: bounds.width) {
            let wrapped = wrappedActionOrigins(for: bounds.width, textLeft: textLeft, startY: mainBottom + Opal.Space.small)
            for (button, origin) in zip(all, wrapped.origins) {
                button.frame.origin = origin
            }
        } else {
            var x = bounds.width - side - actionsTotalWidth
            let rowHeight = actionButtonHeight
            let buttonY = Opal.Space.medium + ((max(Self.tileSide, titleHeight) - rowHeight) / 2).rounded()
            for button in all {
                button.frame.origin = NSPoint(x: x, y: buttonY + ((rowHeight - button.frame.height) / 2).rounded())
                x += button.frame.width + Opal.Space.snug
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let side = Opal.Space.large
        if showsDivider {
            MessagesInk.line.setFill()
            NSRect(x: side, y: bounds.height - Opal.line, width: max(bounds.width - side * 2, 0), height: Opal.line).fill()
        }

        let tile = NSRect(x: side, y: Opal.Space.medium, width: Self.tileSide, height: Self.tileSide)
        if isStopped {
            Opal.surface(tile, .control, fill: Ink.hex(Opal.warningSurface), edge: MessagesInk.warning.withAlphaComponent(0.3))
            Icon.standard.draw(symbol, MessagesInk.warning, in: tile)
        } else {
            Opal.surface(tile, .control, fill: MessagesInk.paper, edge: MessagesInk.line)
            Icon.standard.draw(symbol, MessagesInk.soft, in: tile)
        }

        let textLeft = tile.maxX + Opal.Space.medium
        let textWidth = textColumnWidth(for: bounds.width)
        let titleWords = TypeRole.name.words(title, MessagesInk.strong)
        let titleHeight = max(ceil(titleWords.boundingRect(with: NSSize(width: textWidth, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height), TypeRole.name.line)
        var y = Opal.Space.medium
        titleWords.draw(with: NSRect(x: textLeft, y: y, width: textWidth, height: titleHeight), options: [.usesLineFragmentOrigin])
        y += titleHeight

        if fullDetailBlock != nil {
            y += Opal.Space.hair + detailHeight(for: textWidth)
        } else if !detail.isEmpty {
            y += Opal.Space.hair
            let h = detailHeight(for: textWidth)
            let options: NSString.DrawingOptions = isExpanded ? [.usesLineFragmentOrigin] : [.usesLineFragmentOrigin, .truncatesLastVisibleLine]
            TypeRole.body.words(detail, MessagesInk.soft).draw(with: NSRect(x: textLeft, y: y, width: textWidth, height: h), options: options)
            y += h
        }

        if let reviewBlock {
            MessagesInk.line.setFill()
            reviewRailRect.fill()
            y += Opal.Space.small + reviewBlock.height
        }

        if let metadata, !metadata.isEmpty {
            y += Opal.Space.tight
            TypeRole.caption.words(metadata, MessagesInk.soft, cut: .byTruncatingTail).draw(in: NSRect(x: textLeft, y: y, width: textWidth, height: TypeRole.caption.line))
        }
    }
}

final class ActivityKittenBoard: QuietView {
    private static let headerHeight = Opal.Space.block + Opal.Space.small
    private static let footerHeight = Opal.Space.small * 2 + QuietButton.Size.small.height
    private static let catSide = Opal.Space.row

    let kittenName: String
    let jacket: UInt32?
    let waitingText: String?
    let rows: [ActivityBoardRow]
    let footerButton: QuietButton?
    var onLayoutChange: (() -> Void)?

    init(name: String, jacket: UInt32?, waitingText: String?, rows: [ActivityBoardRow], footerAction: ActivityRowAction? = nil) {
        self.kittenName = name
        self.jacket = jacket
        self.waitingText = waitingText
        self.rows = rows
        self.footerButton = footerAction.map { QuietButton($0.title, style: .text, size: .small, onPress: $0.run) }
        super.init(frame: .zero)
        wantsLayer = true
        Opal.round(layer!, .group)
        layer?.masksToBounds = true
        for (index, row) in rows.enumerated() {
            row.showsDivider = index < rows.count - 1 || footerButton != nil
            row.onLayoutChange = { [weak self] in
                self?.needsLayout = true
                self?.onLayoutChange?()
            }
            addSubview(row)
        }
        if let footerButton { addSubview(footerButton) }
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func naturalHeight(width: CGFloat) -> CGFloat {
        Self.headerHeight + rows.reduce(0) { $0 + $1.naturalHeight(width: width) } + (footerButton == nil ? 0 : Self.footerHeight)
    }

    override func layout() {
        super.layout()
        var y = Self.headerHeight
        for row in rows {
            let h = row.naturalHeight(width: bounds.width)
            row.frame = NSRect(x: 0, y: y, width: bounds.width, height: h)
            y += h
        }
        if let footerButton {
            footerButton.sizeToFit()
            footerButton.frame.origin = NSPoint(x: Opal.Space.large, y: y + Opal.Space.small)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        Opal.surface(bounds, .group, fill: MessagesInk.paper, edge: MessagesInk.line)
        let header = NSRect(x: Opal.line, y: Opal.line, width: bounds.width - Opal.line * 2, height: Self.headerHeight - Opal.line)
        MessagesInk.raised.setFill()
        header.fill()
        MessagesInk.line.setFill()
        NSRect(x: 0, y: Self.headerHeight - Opal.line, width: bounds.width, height: Opal.line).fill()

        let catRect = NSRect(x: Opal.Space.large, y: ((Self.headerHeight - Self.catSide) / 2).rounded(), width: Self.catSide, height: Self.catSide)
        CatStamp.draw(CatPose(frame: .sit), jacket: jacket, in: catRect, on: self)

        let nameWords = TypeRole.unread.words(kittenName, MessagesInk.strong)
        let nameWidth = ceil(nameWords.size().width)
        let nameX = catRect.maxX + Opal.Space.cozy
        let nameY = ((Self.headerHeight - TypeRole.unread.line) / 2).rounded()
        nameWords.draw(in: NSRect(x: nameX, y: nameY, width: min(nameWidth, max(bounds.width - nameX - Opal.Space.large, 0)), height: TypeRole.unread.line))

        if let waitingText, !waitingText.isEmpty {
            let subWords = TypeRole.time.words(waitingText, MessagesInk.soft, cut: .byTruncatingTail)
            let subX = nameX + nameWidth + Opal.Space.small
            let subWidth = max(bounds.width - subX - Opal.Space.large, 0)
            if subWidth > 0 {
                subWords.draw(in: NSRect(x: subX, y: ((Self.headerHeight - TypeRole.time.line) / 2).rounded(), width: subWidth, height: TypeRole.time.line))
            }
        }

        MessagesInk.line.setStroke()
        NSBezierPath(bounds, .group, inset: Opal.line / 2).stroke()
    }
}

private final class PulsingStatusDot: QuietView {
    private static let pulseKey = "activityDotPulse"
    private let color: NSColor
    private let isPulsing: Bool
    private lazy var loop: MotionLoop = {
        let loop = MotionLoop(
            on: self,
            start: { $0.add(Motion.pulse(), forKey: Self.pulseKey) },
            stop: {
                $0.removeAnimation(forKey: Self.pulseKey)
                $0.opacity = 1
            }
        )
        loop.isWanted = isPulsing
        return loop
    }()

    init(color: NSColor, isPulsing: Bool) {
        self.color = color
        self.isPulsing = isPulsing
        super.init(frame: NSRect(x: 0, y: 0, width: OpalDot.side, height: OpalDot.side))
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var isAnimating: Bool { loop.isRunning }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        loop.check()
    }

    override func draw(_ dirtyRect: NSRect) {
        color.setFill()
        NSBezierPath(ovalIn: bounds).fill()
    }
}

private final class ActivityShimmerLabel: QuietView {
    private var text: NSAttributedString
    private lazy var shimmer = Shimmer(on: self)

    var isShimmering: Bool {
        get { shimmer.isOn }
        set { shimmer.isOn = newValue }
    }

    init(_ text: NSAttributedString, isShimmering: Bool) {
        self.text = text
        super.init(frame: .zero)
        wantsLayer = true
        self.isShimmering = isShimmering
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        shimmer.fit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        shimmer.fit()
    }

    override func draw(_ dirtyRect: NSRect) {
        text.draw(in: bounds)
    }
}

final class ActivityProgressRow: SettingsControl {
    static let horizontalBleed = Opal.Space.small
    private static let tileSide = Opal.Space.block
    private static let minHeight = Opal.Space.section

    let thread: AgentThread
    let waitingOn: WaitingOn?
    let kittenName: String?
    let isUserStopped: Bool
    let actions: [QuietButton]
    var showsDivider = true { didSet { if showsDivider != oldValue { needsDisplay = true } } }
    var onPress: (() -> Void)?

    private let now: () -> Date
    private let dotView: PulsingStatusDot?
    private let statusView: ActivityShimmerLabel?

    init(
        thread: AgentThread,
        waitingOn: WaitingOn?,
        kittenName: String? = nil,
        isUserStopped: Bool = false,
        actions: [ActivityRowAction] = [],
        now: @escaping () -> Date
    ) {
        self.thread = thread
        self.waitingOn = waitingOn
        self.kittenName = kittenName
        self.isUserStopped = isUserStopped
        self.now = now
        self.actions = actions.map { QuietButton($0.title, style: $0.style, size: .small, onPress: $0.run) }

        let isActivelyWorking: Bool
        let dotColor: NSColor?
        if isUserStopped {
            isActivelyWorking = false
            dotColor = MessagesInk.soft
        } else {
            switch waitingOn {
            case .working:
                isActivelyWorking = true
                dotColor = MessagesInk.good
            case .nothing:
                isActivelyWorking = false
                dotColor = MessagesInk.warning
            case .you:
                isActivelyWorking = false
                dotColor = MessagesInk.badge
            case .pullRequest, .worker, .backgroundTask, .claude, .schedule:
                isActivelyWorking = false
                dotColor = MessagesInk.soft
            case nil:
                isActivelyWorking = thread.status == .running
                dotColor = thread.dot(waitingOn).map(Ink.hex)
            }
        }
        dotView = dotColor.map { PulsingStatusDot(color: $0, isPulsing: isActivelyWorking) }

        let statusText = isUserStopped ? CatWords.stopped : Self.statusLine(thread: thread, waitingOn: waitingOn, now: now())
        if let statusText {
            let color = (!isUserStopped && waitingOn == .nothing) ? MessagesInk.warning : MessagesInk.soft
            let words = TypeRole.body.words(statusText, color, cut: .byTruncatingTail)
            statusView = ActivityShimmerLabel(words, isShimmering: isActivelyWorking)
        } else {
            statusView = nil
        }

        super.init(frame: .zero)
        if let dotView { addSubview(dotView) }
        if let statusView { addSubview(statusView) }
        self.actions.forEach(addSubview)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private static func statusLine(thread: AgentThread, waitingOn: WaitingOn?, now: Date) -> String? {
        if let waitingOn {
            return CatWords.waitingOn(waitingOn, sayingItsWords: true, now: now)
        }
        return CatWords.details(thread, waitingOn, now: now).dropFirst().first
    }

    override func accessibilityLabel() -> String? {
        var words = [thread.title]
        if let kittenName, !kittenName.isEmpty { words.append(kittenName) }
        if isUserStopped {
            words.append(CatWords.stopped)
        } else {
            words.append(contentsOf: CatWords.details(thread, waitingOn, now: now()).dropFirst())
            if let waitingOn { words.append(CatWords.waitingOn(waitingOn, sayingItsWords: true, now: now())) }
        }
        return words.joined(separator: ", ")
    }

    var naturalHeight: CGFloat {
        let lines = TypeRole.name.line + Opal.Space.hair + TypeRole.body.line
        return max(Self.minHeight, Opal.Space.small * 2 + max(Self.tileSide, lines))
    }

    private var kindSymbol: String {
        if case .working = waitingOn { return "bubble.left" }
        if thread.status == .running { return "bubble.left" }
        return "clock"
    }

    private var ageText: String {
        CatWords.age(of: thread.updatedAt, now: now())
    }

    private var trailingWidth: CGFloat {
        let ageW = ceil(TypeRole.time.words(ageText, MessagesInk.soft).size().width)
        let actionsW = actions.isEmpty ? 0 : actions.reduce(0) { $0 + $1.frame.width } + Opal.Space.snug * CGFloat(actions.count - 1) + Opal.Space.small
        return ageW + actionsW
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden else { return nil }
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        for button in actions.reversed() {
            if let hit = button.hitTest(local) { return hit }
        }
        return self
    }

    override func press(at point: NSPoint?) { onPress?() }

    override func layout() {
        super.layout()
        let tile = NSRect(x: Self.horizontalBleed, y: ((bounds.height - Self.tileSide) / 2).rounded(), width: Self.tileSide, height: Self.tileSide)
        if let dotView {
            dotView.frame.origin = NSPoint(x: tile.maxX - OpalDot.side + Opal.Space.hair, y: tile.minY - Opal.Space.hair)
        }
        var right = bounds.width - Self.horizontalBleed
        if !actions.isEmpty {
            for button in actions.reversed() {
                right -= button.frame.width
                button.frame.origin = NSPoint(x: right, y: ((bounds.height - button.frame.height) / 2).rounded())
                right -= Opal.Space.snug
            }
            right -= Opal.Space.small - Opal.Space.snug
        }
        let ageW = ceil(TypeRole.time.words(ageText, MessagesInk.soft).size().width)
        let textX = tile.maxX + Opal.Space.medium
        let textWidth = max(right - ageW - Opal.Space.medium - textX, 0)
        let totalText = TypeRole.name.line + Opal.Space.hair + TypeRole.body.line
        let textY = ((bounds.height - totalText) / 2).rounded()
        if let statusView {
            statusView.frame = NSRect(x: textX, y: textY + TypeRole.name.line + Opal.Space.hair, width: textWidth, height: TypeRole.body.line)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        if isHovered {
            Opal.surface(bounds, .control, fill: MessagesInk.raised)
        }
        if showsDivider && !isHovered {
            MessagesInk.line.setFill()
            NSRect(x: Self.horizontalBleed, y: bounds.height - Opal.line, width: max(bounds.width - Self.horizontalBleed * 2, 0), height: Opal.line).fill()
        }

        let tile = NSRect(x: Self.horizontalBleed, y: ((bounds.height - Self.tileSide) / 2).rounded(), width: Self.tileSide, height: Self.tileSide)
        Opal.surface(tile, .control, fill: MessagesInk.paper, edge: MessagesInk.line)
        Icon.standard.draw(kindSymbol, MessagesInk.soft, in: tile)
        if let dotView {
            MessagesInk.paper.setFill()
            NSBezierPath(ovalIn: dotView.frame.insetBy(dx: -Opal.Space.hair, dy: -Opal.Space.hair)).fill()
        }

        var right = bounds.width - Self.horizontalBleed
        if !actions.isEmpty {
            right -= actions.reduce(0) { $0 + $1.frame.width } + Opal.Space.snug * CGFloat(actions.count - 1) + Opal.Space.small
        }
        let ageWords = TypeRole.time.words(ageText, MessagesInk.soft)
        let ageSize = ageWords.size()
        let textX = tile.maxX + Opal.Space.medium
        let textWidth = max(right - ceil(ageSize.width) - Opal.Space.medium - textX, 0)
        let totalText = TypeRole.name.line + Opal.Space.hair + TypeRole.body.line
        let textY = ((bounds.height - totalText) / 2).rounded()

        TypeRole.name.words(thread.title, MessagesInk.strong, cut: .byTruncatingTail)
            .draw(in: NSRect(x: textX, y: textY, width: textWidth, height: TypeRole.name.line))
        ageWords.draw(at: NSPoint(x: right - ceil(ageSize.width), y: textY + ((TypeRole.name.line - ageSize.height) / 2).rounded()))

        if showsFocus { QuietFocus.rowRing(bounds, .control) }
    }
}

private final class ActivityKittenGroupHeader: QuietView {
    private static let catSide = Opal.Space.row
    static let height = Opal.Space.block

    let name: String
    let jacket: UInt32?

    init(name: String, jacket: UInt32?) {
        self.name = name
        self.jacket = jacket
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(name)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let catRect = NSRect(x: 0, y: ((bounds.height - Self.catSide) / 2).rounded(), width: Self.catSide, height: Self.catSide)
        CatStamp.draw(CatPose(frame: .sit), jacket: jacket, in: catRect, on: self)
        let words = TypeRole.label.words(name, MessagesInk.panelLabel)
        words.draw(in: NSRect(x: catRect.maxX + Opal.Space.small, y: ((bounds.height - TypeRole.label.line) / 2).rounded(), width: max(bounds.width - catRect.maxX - Opal.Space.small, 0), height: TypeRole.label.line))
    }
}

private final class ActivityPageTitle: QuietView {
    let title: String
    let summary: String?

    init(title: String, summary: String? = nil) {
        self.title = title
        self.summary = summary
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var naturalHeight: CGFloat { TypeRole.page.line }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        TypeRole.page.words(title, MessagesInk.strong).draw(in: NSRect(x: 0, y: 0, width: bounds.width, height: TypeRole.page.line))
        if let summary, !summary.isEmpty {
            let words = TypeRole.caption.words(summary, MessagesInk.soft)
            let size = words.size()
            words.draw(at: NSPoint(x: bounds.width - ceil(size.width), y: ((bounds.height - size.height) / 2).rounded()))
        }
    }
}

private final class ActivityNoteLine: QuietView {
    let text: String

    init(_ text: String) {
        self.text = text
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(text)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func naturalHeight(width: CGFloat) -> CGFloat {
        max(ceil(TypeRole.body.words(text, MessagesInk.soft).boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height), TypeRole.body.line) + Opal.Space.small
    }

    override func draw(_ dirtyRect: NSRect) {
        TypeRole.body.words(text, MessagesInk.soft).draw(with: bounds, options: [.usesLineFragmentOrigin])
    }
}

final class ActivityPageView: QuietView {
    private static let topBarHeight = Opal.Space.section
    static let ideasPerKittenPreview = 3

    var onOpen: ((_ thread: String, _ place: ChannelPlace?, _ typing: Bool, _ report: InboxEntry?) -> Void)?
    var onOpenInT3: ((String) -> Void)?
    var onAction: ((MessagesAction) -> Void)?
    var onAnswerQuestion: ((AgentQuestion) -> Void)?
    var onAnswerChoice: ((InboxEntry) -> Void)?
    var onShowSidebar: (() -> Void)?
    var inProgressRowActions: ((AgentThread, WaitingOn?) -> [ActivityRowAction])?
    var inProgressHeaderAction: ((ChannelBook) -> (title: String, run: () -> Void)?)?
    var ideasProvider: ((ChannelBook) -> [ActivityIdeaGroup])?
    var now: () -> Date = Date.init
    weak var menuHost: NSView?

    var showsSidebarButton = false {
        didSet {
            guard showsSidebarButton != oldValue else { return }
            sidebarButton.isHidden = !showsSidebarButton
            needsLayout = true
        }
    }

    let sidebarButton: QuietButton = {
        let button = QuietButton("", style: .quiet, size: .icon, leadingSymbol: "sidebar.leading")
        button.setAccessibilityLabel("Show sidebar")
        button.toolTip = "Show sidebar (⌘B)"
        button.isHidden = true
        return button
    }()

    let shell = PageShell()
    private let columnView = PageDocumentView()
    private(set) var boardViews: [ActivityKittenBoard] = []
    private(set) var progressRows: [ActivityProgressRow] = []
    private(set) var clearButtons: [InboxEntry.Kind: QuietButton] = [:]
    private(set) var inProgressHeaderButton: QuietButton?
    private(set) var ideasCount = 0

    private var book: ChannelBook?
    private var entries: [Entry] = []
    private var expandedIdeaGroups: Set<String> = []

    private enum Entry {
        case title(ActivityPageTitle)
        case note(ActivityNoteLine)
        case sectionHeader(PageSectionHeader)
        case board(ActivityKittenBoard)
        case empty(OpalEmptyState)
        case groupHeader(ActivityKittenGroupHeader)
        case progressRow(ActivityProgressRow)
        case spacer(CGFloat)
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        sidebarButton.onPress = { [weak self] in self?.onShowSidebar?() }
        addSubview(shell)
        addSubview(sidebarButton)
        shell.document.addSubview(columnView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }

    func show(_ book: ChannelBook) {
        self.book = book
        rebuild(for: book)
        layoutDocument()
    }

    func refreshTimes() {
        guard let book else { return }
        show(book)
    }

    func restyle() {
        guard let book else { return }
        show(book)
    }

    var allBoardRows: [ActivityBoardRow] {
        boardViews.flatMap(\.rows)
    }

    private func openThread(_ threadID: String, in book: ChannelBook, typing: Bool = false, replyingTo report: InboxEntry? = nil) {
        if book.knows(thread: threadID) {
            let place: ChannelPlace = book.home(ofThread: threadID).map(ChannelPlace.channel) ?? .activity
            onOpen?(threadID, place, typing, report)
        } else if typing || report != nil {
            let place: ChannelPlace = report.flatMap { book.kitten(of: $0.id).map { .channel(.of($0)) } } ?? .activity
            onOpen?(threadID, place, typing, report)
        } else {
            onOpenInT3?(threadID)
        }
    }

    private func openEntry(_ threadID: String, in book: ChannelBook) -> OpalMenu.Entry {
        let canOpenInApp = book.knows(thread: threadID)
        return .action(.init(
            title: canOpenInApp ? CatWords.viewThread : CatWords.openInT3,
            symbol: canOpenInApp ? "bubble.left.and.bubble.right" : "arrow.up.forward.app",
            run: { [weak self] in self?.openThread(threadID, in: book) }
        ))
    }

    private struct WaitingItem {
        var groupKey: String
        var groupName: String
        var jacket: UInt32?
        var at: Date?
        var row: ActivityBoardRow
    }

    private func ownerMeta(kitten: Kitten?, threadTitle: String, fallbackName: String? = nil) -> (key: String, name: String, jacket: UInt32?) {
        if let kitten {
            return (kitten.id, kitten.name, ChannelSpeakerLook.color(of: kitten))
        }
        if let fallbackName, !fallbackName.isEmpty {
            return ("own:\(fallbackName)", fallbackName, nil)
        }
        return ("shades", CatWords.shades, nil)
    }

    private func groupItems(_ items: [WaitingItem], in book: ChannelBook, isWaiting: Bool = true) -> [ActivityKittenBoard] {
        let kittenOrder = Dictionary(uniqueKeysWithValues: book.statuses.enumerated().map { ($0.element.kitten.id, $0.offset) })
        var order: [String] = []
        var grouped: [String: (name: String, jacket: UInt32?, earliest: Date?, rows: [ActivityBoardRow])] = [:]
        for item in items {
            if grouped[item.groupKey] == nil {
                order.append(item.groupKey)
                grouped[item.groupKey] = (item.groupName, item.jacket, item.at, [])
            }
            if let at = item.at {
                let current = grouped[item.groupKey]?.earliest
                if current == nil || at < current! {
                    grouped[item.groupKey]?.earliest = at
                }
            }
            grouped[item.groupKey]?.rows.append(item.row)
        }
        order.sort { lhs, rhs in
            let leftRank = kittenOrder[lhs] ?? (lhs == "shades" ? -1 : Int.max)
            let rightRank = kittenOrder[rhs] ?? (rhs == "shades" ? -1 : Int.max)
            if leftRank != rightRank { return leftRank < rightRank }
            return lhs < rhs
        }
        let currentNow = now()
        return order.compactMap { key in
            guard let group = grouped[key] else { return nil }
            let age = group.earliest.map { at in
                let elapsed = CatWords.age(of: at, now: currentNow)
                return isWaiting ? "waiting \(elapsed)" : elapsed
            }
            let board = ActivityKittenBoard(name: group.name, jacket: group.jacket, waitingText: age, rows: group.rows)
            board.onLayoutChange = { [weak self] in self?.layoutDocument() }
            return board
        }
    }

    private func item(for request: ApprovalRequest, in book: ChannelBook) -> WaitingItem {
        let kitten = book.kitten(of: request.id)
        let owner = ownerMeta(kitten: kitten, threadTitle: request.threadTitle)
        let threadID = book.thread(holding: request.id, else: request.threadID)
        let actions: [ActivityRowAction] = [
            ActivityRowAction(title: "Deny", style: .outlined) { [weak self] in self?.onAction?(.approval(request, .decline)) },
            ActivityRowAction(title: "Allow", style: .filled) { [weak self] in self?.onAction?(.approval(request, .accept)) },
        ]
        var overflow: [OpalMenu.Entry] = []
        if ApprovalPolicy.offersSessionAllow(request.kind) {
            overflow.append(.action(.init(title: "Allow for this session", symbol: "checkmark.shield", run: { [weak self] in
                self?.onAction?(.approval(request, .acceptForSession))
            })))
        }
        overflow.append(.action(.init(title: CatWords.ignore, symbol: "eye.slash", run: { [weak self] in
            self?.onAction?(.ignore(request))
        })))
        overflow.append(.separator)
        overflow.append(openEntry(threadID, in: book))

        let cleanTitle = kitten.map { ChannelBook.title(of: request.threadTitle, owner: $0) } ?? request.threadTitle
        let age = CatWords.age(of: request.createdAt, now: now())
        let meta = [cleanTitle.isEmpty ? nil : cleanTitle, age, CatWords.ignoreLeavesItWaiting].compactMap { $0 }.joined(separator: " · ")

        let row = ActivityBoardRow(
            id: request.id,
            symbol: "hand.raised",
            title: ApprovalCardCopy.title(for: request),
            detail: "`\(request.summary)`",
            metadata: meta,
            isStopped: true,
            alwaysShowsFullDetail: true,
            actions: actions,
            overflowEntries: overflow
        )
        row.menuHost = menuHost
        row.onOpenThread = { [weak self] in self?.openThread(threadID, in: book) }
        return WaitingItem(groupKey: owner.key, groupName: owner.name, jacket: owner.jacket, at: request.createdAt, row: row)
    }

    private func item(for question: AgentQuestion, in book: ChannelBook) -> WaitingItem {
        let kitten = book.kitten(of: question.id)
        let owner = ownerMeta(kitten: kitten, threadTitle: question.threadTitle)
        let threadID = book.thread(holding: question.id, else: question.threadID)
        let actions = [
            ActivityRowAction(title: "Answer", style: .filled) { [weak self] in
                self?.onAnswerQuestion?(question)
            },
        ]
        let overflow: [OpalMenu.Entry] = [openEntry(threadID, in: book)]
        let cleanTitle = kitten.map { ChannelBook.title(of: question.threadTitle, owner: $0) } ?? question.threadTitle
        let text = question.text.isEmpty ? CatWords.unreadableQuestion : question.text
        let optionsHint = question.options.isEmpty ? "" : question.options.joined(separator: " · ")

        let row = ActivityBoardRow(
            id: question.id,
            symbol: "questionmark.bubble",
            title: text,
            detail: optionsHint,
            metadata: cleanTitle.isEmpty ? nil : cleanTitle,
            isStopped: true,
            alwaysShowsFullDetail: false,
            actions: actions,
            overflowEntries: overflow
        )
        row.menuHost = menuHost
        row.onOpenThread = { [weak self] in self?.openThread(threadID, in: book) }
        return WaitingItem(groupKey: owner.key, groupName: owner.name, jacket: owner.jacket, at: nil, row: row)
    }

    private func item(for entry: InboxEntry, in book: ChannelBook) -> WaitingItem {
        let kitten = book.kitten(of: entry.id)
        let owner = ownerMeta(kitten: kitten, threadTitle: entry.threadTitle)
        let age = CatWords.age(of: entry.at, now: now())

        if let change = entry.change {
            var actions = [ActivityRowAction(title: "Deny", style: .outlined) { [weak self] in self?.onAction?(.inbox(.deny(id: entry.id))) }]
            if change.problem == nil {
                actions.append(ActivityRowAction(title: "Allow", style: .filled) { [weak self] in self?.onAction?(.inbox(.allow(id: entry.id))) })
            }
            let overflow: [OpalMenu.Entry] = [
                .action(.init(title: CatWords.ignore, symbol: "eye.slash", run: { [weak self] in self?.onAction?(.inbox(.ignore(id: entry.id))) })),
                .separator,
                openEntry(entry.threadID, in: book),
            ]
            let title = change.file.isEmpty ? "Settings change" : "\(change.replace == nil ? "Create" : "Change") \(change.file)"
            let row = ActivityBoardRow(
                id: entry.id,
                symbol: "hand.raised",
                title: title,
                detail: CatWords.changeCard(change, by: kitten?.name ?? "The kitten"),
                review: CatWords.changeReview(change),
                metadata: [entry.threadTitle, age].filter { !$0.isEmpty }.joined(separator: " · "),
                isStopped: true,
                alwaysShowsFullDetail: true,
                actions: actions,
                overflowEntries: overflow
            )
            row.menuHost = menuHost
            row.onOpenThread = { [weak self] in self?.openThread(entry.threadID, in: book) }
            return WaitingItem(groupKey: owner.key, groupName: owner.name, jacket: owner.jacket, at: entry.at, row: row)
        }

        if let ask = entry.ask {
            let actions = [
                ActivityRowAction(title: "Deny", style: .outlined) { [weak self] in self?.onAction?(.inbox(.deny(id: entry.id))) },
                ActivityRowAction(title: "Allow", style: .filled) { [weak self] in self?.onAction?(.inbox(.allow(id: entry.id))) },
            ]
            var overflow: [OpalMenu.Entry] = []
            if ask.readFromWords {
                overflow.append(.action(.init(title: "Reply", symbol: "arrowshape.turn.up.left", run: { [weak self] in
                    self?.openThread(entry.threadID, in: book, typing: true, replyingTo: entry)
                })))
            }
            overflow.append(.action(.init(title: CatWords.ignore, symbol: "eye.slash", run: { [weak self] in self?.onAction?(.inbox(.ignore(id: entry.id))) })))
            overflow.append(.separator)
            overflow.append(openEntry(entry.threadID, in: book))

            let row = ActivityBoardRow(
                id: entry.id,
                symbol: "hand.raised",
                title: ask.ask,
                detail: CatWords.askCard(ask, decision: ask.readFromWords ? entry.text : nil, by: kitten?.name ?? "The kitten"),
                review: CatWords.askReview(ask),
                metadata: [entry.threadTitle, age, entry.repliedAt != nil ? CatWords.inboxSent : nil].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
                isStopped: true,
                alwaysShowsFullDetail: true,
                actions: actions,
                overflowEntries: overflow
            )
            row.menuHost = menuHost
            row.onOpenThread = { [weak self] in self?.openThread(entry.threadID, in: book) }
            return WaitingItem(groupKey: owner.key, groupName: owner.name, jacket: owner.jacket, at: entry.at, row: row)
        }

        if let choice = entry.choice {
            let actions = [
                ActivityRowAction(title: "Choose", style: .filled) { [weak self] in
                    self?.onAnswerChoice?(entry)
                },
            ]
            let overflow: [OpalMenu.Entry] = [
                .action(.init(title: CatWords.replyWithOwnWords, symbol: "arrowshape.turn.up.left", run: { [weak self] in
                    self?.openThread(entry.threadID, in: book, typing: true, replyingTo: entry)
                })),
                .action(.init(title: CatWords.ignore, symbol: "eye.slash", run: { [weak self] in
                    self?.onAction?(.inbox(.ignore(id: entry.id)))
                })),
                .separator,
                openEntry(entry.threadID, in: book),
            ]
            let row = ActivityBoardRow(
                id: entry.id,
                symbol: "questionmark.bubble",
                title: choice.choose,
                detail: CatWords.choiceActivityDetail(choice, by: kitten?.name ?? "The kitten"),
                review: CatWords.choiceReview(choice),
                metadata: [entry.threadTitle, age, entry.repliedAt != nil ? CatWords.inboxSent : nil].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
                isStopped: true,
                alwaysShowsFullDetail: true,
                actions: actions,
                overflowEntries: overflow
            )
            row.menuHost = menuHost
            row.onOpenThread = { [weak self] in self?.openThread(entry.threadID, in: book) }
            return WaitingItem(groupKey: owner.key, groupName: owner.name, jacket: owner.jacket, at: entry.at, row: row)
        }

        var actions: [ActivityRowAction] = []
        if entry.kind == .decision {
            actions.append(ActivityRowAction(title: "Done", style: .outlined) { [weak self] in self?.onAction?(.inbox(.done(id: entry.id))) })
            actions.append(ActivityRowAction(title: "Reply", style: .filled) { [weak self] in
                self?.openThread(entry.threadID, in: book, typing: true, replyingTo: entry)
            })
        } else {
            actions.append(ActivityRowAction(title: "Ask", style: .outlined) { [weak self] in
                self?.openThread(entry.threadID, in: book, typing: true, replyingTo: entry)
            })
        }
        let overflow: [OpalMenu.Entry] = [openEntry(entry.threadID, in: book)]
        let cleanTitle = kitten.map { ChannelBook.title(of: entry.threadTitle, owner: $0) } ?? entry.threadTitle
        let row = ActivityBoardRow(
            id: entry.id,
            symbol: entry.kind == .decision ? "doc.text" : "checkmark.circle",
            title: cleanTitle.isEmpty ? entry.text : cleanTitle,
            detail: entry.text,
            review: entry.answer,
            metadata: [age, entry.repliedAt != nil ? CatWords.inboxSent : nil].compactMap { $0 }.joined(separator: " · "),
            isStopped: entry.kind == .decision,
            alwaysShowsFullDetail: false,
            actions: actions,
            overflowEntries: overflow
        )
        row.menuHost = menuHost
        row.onOpenThread = { [weak self] in self?.openThread(entry.threadID, in: book) }
        return WaitingItem(groupKey: owner.key, groupName: owner.name, jacket: owner.jacket, at: entry.at, row: row)
    }

    private func awayItems(in book: ChannelBook) -> (items: [WaitingItem], notes: [String], usedIDs: Set<String>) {
        let waiting = book.waiting
        var items: [WaitingItem] = []
        var notes: [String] = []
        var usedIDs: Set<String> = []
        for missed in waiting.away {
            switch missed {
            case .approval(let id):
                for request in waiting.approvals where request.id == id {
                    usedIDs.insert(request.id)
                    items.append(item(for: request, in: book))
                }
            case .question(let id):
                for question in waiting.questions where question.id == id {
                    usedIDs.insert(question.id)
                    items.append(item(for: question, in: book))
                }
            case .thread(let id):
                let reports = Inbox.panelOrder(waiting.reports.filter { $0.threadID == id })
                if !reports.isEmpty {
                    for entry in reports {
                        usedIDs.insert(entry.id)
                        items.append(item(for: entry, in: book))
                    }
                } else if let thread = book.threads[id] {
                    let ownerKitten = thread.owner.flatMap { book.kitten($0) }
                    let owner = ownerMeta(kitten: ownerKitten, threadTitle: book.title(ofThread: id))
                    let preview = thread.replies.last?.text ?? thread.parent.text ?? ""
                    let row = ActivityBoardRow(
                        id: "away-\(id)",
                        symbol: "bubble.left",
                        title: book.title(ofThread: id),
                        detail: preview,
                        metadata: CatWords.age(of: thread.latest.at, now: now()),
                        isStopped: false,
                        alwaysShowsFullDetail: false,
                        actions: [ActivityRowAction(title: CatWords.viewThread, style: .outlined) { [weak self] in self?.openThread(id, in: book) }]
                    )
                    row.menuHost = menuHost
                    row.onOpenThread = { [weak self] in self?.openThread(id, in: book) }
                    items.append(WaitingItem(groupKey: owner.key, groupName: owner.name, jacket: owner.jacket, at: thread.latest.at, row: row))
                } else if let thread = book.listed[id] {
                    let ownerKitten = KittenBoard.owner(of: thread, among: book.statuses.map(\.kitten))
                    let owner = ownerMeta(kitten: ownerKitten, threadTitle: thread.title)
                    let row = ActivityBoardRow(
                        id: "away-\(id)",
                        symbol: "clock",
                        title: thread.title,
                        detail: book.waitingOn[id].map { CatWords.waitingOn($0, sayingItsWords: true, now: now()) } ?? "",
                        metadata: CatWords.age(of: thread.updatedAt, now: now()),
                        isStopped: false,
                        alwaysShowsFullDetail: false,
                        actions: [ActivityRowAction(title: CatWords.viewThread, style: .outlined) { [weak self] in self?.openThread(id, in: book) }]
                    )
                    row.menuHost = menuHost
                    row.onOpenThread = { [weak self] in self?.openThread(id, in: book) }
                    items.append(WaitingItem(groupKey: owner.key, groupName: owner.name, jacket: owner.jacket, at: thread.updatedAt, row: row))
                }
            case .line(let text):
                notes.append(text)
            }
        }
        return (items, notes, usedIDs)
    }

    private func rebuild(for book: ChannelBook) {
        columnView.subviews.forEach { $0.removeFromSuperview() }
        entries = []
        boardViews = []
        progressRows = []
        clearButtons = [:]
        inProgressHeaderButton = nil

        let ideas = ideasProvider?(book) ?? []
        let expandableIdeas = Set(ideas.filter { $0.items.count > Self.ideasPerKittenPreview }.map(\.id))
        expandedIdeaGroups.formIntersection(expandableIdeas)
        ideasCount = ideas.reduce(0) { $0 + $1.items.count }

        let awayResult = awayItems(in: book)
        let above = awayResult.usedIDs
        let waiting = book.waiting

        var waitingItems: [WaitingItem] = []
        for request in waiting.approvals where !above.contains(request.id) {
            waitingItems.append(item(for: request, in: book))
        }
        for question in waiting.questions where !above.contains(question.id) {
            waitingItems.append(item(for: question, in: book))
        }
        let remainingReports = Inbox.panelOrder(waiting.reports.filter { !above.contains($0.id) })
        for entry in remainingReports where entry.kind == .decision {
            waitingItems.append(item(for: entry, in: book))
        }

        let totalWaitingCount = waitingItems.count + awayResult.items.count
        let titleSummary: String? = if ideasCount > 0, totalWaitingCount > 0 {
            "\(totalWaitingCount) waiting · \(ideasCount) found"
        } else if totalWaitingCount > 0 {
            "\(totalWaitingCount) waiting"
        } else if ideasCount > 0 {
            "\(ideasCount) found"
        } else {
            nil
        }

        let pageTitle = ActivityPageTitle(title: CatWords.activityTitle, summary: titleSummary)
        columnView.addSubview(pageTitle)
        entries.append(.title(pageTitle))

        if book.cantReachT3 {
            let note = ActivityNoteLine(CatWords.cantReachT3Yet)
            columnView.addSubview(note)
            entries.append(.spacer(Opal.Space.medium))
            entries.append(.note(note))
        }
        if book.unreadable > 0 {
            let note = ActivityNoteLine(CatWords.couldntRead(book.unreadable))
            columnView.addSubview(note)
            entries.append(.spacer(Opal.Space.small))
            entries.append(.note(note))
        }

        if !awayResult.items.isEmpty || !awayResult.notes.isEmpty {
            entries.append(.spacer(Opal.Space.block))
            let header = PageSectionHeader(title: CatWords.whileAwayTitle, count: awayResult.items.count + awayResult.notes.count)
            columnView.addSubview(header)
            entries.append(.sectionHeader(header))
            for board in groupItems(awayResult.items, in: book) {
                columnView.addSubview(board)
                boardViews.append(board)
                entries.append(.spacer(Opal.Space.medium))
                entries.append(.board(board))
            }
            for text in awayResult.notes {
                let note = ActivityNoteLine(text)
                columnView.addSubview(note)
                entries.append(.spacer(Opal.Space.small))
                entries.append(.note(note))
            }
        }

        entries.append(.spacer(Opal.Space.block))
        if !waitingItems.isEmpty {
            let header = PageSectionHeader(title: CatWords.waitingOnYou, count: waitingItems.count)
            columnView.addSubview(header)
            entries.append(.sectionHeader(header))
            for board in groupItems(waitingItems, in: book) {
                columnView.addSubview(board)
                boardViews.append(board)
                entries.append(.spacer(Opal.Space.medium))
                entries.append(.board(board))
            }
        } else if awayResult.items.isEmpty && awayResult.notes.isEmpty {
            let empty = OpalEmptyState(
                symbol: "bell",
                title: CatWords.nothingNeedsYou,
                message: "When a kitten asks a question or needs your go-ahead, it shows up here."
            )
            columnView.addSubview(empty)
            entries.append(.empty(empty))
        }

        for kind in [InboxEntry.Kind.shipped, .note] {
            let entriesOfKind = remainingReports.filter { $0.kind == kind }
            guard !entriesOfKind.isEmpty else { continue }
            entries.append(.spacer(Opal.Space.section))
            let clear = QuietButton("Clear", style: .text, size: .small) { [weak self] in
                self?.onAction?(.inbox(.clear(kind)))
            }
            clearButtons[kind] = clear
            let header = PageSectionHeader(title: CatWords.reportsTitle(kind), count: entriesOfKind.count, action: clear)
            columnView.addSubview(header)
            entries.append(.sectionHeader(header))
            let items = entriesOfKind.map { item(for: $0, in: book) }
            for board in groupItems(items, in: book, isWaiting: false) {
                columnView.addSubview(board)
                boardViews.append(board)
                entries.append(.spacer(Opal.Space.medium))
                entries.append(.board(board))
            }
        }

        var progressGroups: [(name: String, jacket: UInt32?, threads: [AgentThread])] = []
        if !book.waiting.shadesWork.isEmpty {
            progressGroups.append((CatWords.shades, nil, book.waiting.shadesWork))
        }
        for issueGroup in book.issues where !issueGroup.threads.isEmpty {
            progressGroups.append((issueGroup.kitten.name, ChannelSpeakerLook.color(of: issueGroup.kitten), issueGroup.threads))
        }
        let totalInProgress = progressGroups.reduce(0) { $0 + $1.threads.count }

        if totalInProgress > 0 || (book.isReading && !book.cantReachT3) {
            entries.append(.spacer(Opal.Space.section))
            let headerAction = inProgressHeaderAction?(book).map { spec in
                QuietButton(spec.title, style: .outlined, size: .small, onPress: spec.run)
            }
            inProgressHeaderButton = headerAction
            let header = PageSectionHeader(title: CatWords.inProgress, count: totalInProgress > 0 ? totalInProgress : nil, action: headerAction)
            columnView.addSubview(header)
            entries.append(.sectionHeader(header))

            if progressGroups.isEmpty {
                let note = ActivityNoteLine(CatWords.readingMessages)
                columnView.addSubview(note)
                entries.append(.spacer(Opal.Space.small))
                entries.append(.note(note))
            } else {
                for (groupIndex, group) in progressGroups.enumerated() {
                    entries.append(.spacer(groupIndex == 0 ? Opal.Space.small : Opal.Space.large))
                    let groupHeader = ActivityKittenGroupHeader(name: group.name, jacket: group.jacket)
                    columnView.addSubview(groupHeader)
                    entries.append(.groupHeader(groupHeader))
                    for (index, thread) in group.threads.enumerated() {
                        let waitingOn = book.waitingOn[thread.id]
                        let rowActions = inProgressRowActions?(thread, waitingOn) ?? []
                        let row = ActivityProgressRow(
                            thread: thread,
                            waitingOn: waitingOn,
                            kittenName: group.name,
                            isUserStopped: book.isUserStopped(thread),
                            actions: rowActions,
                            now: now
                        )
                        row.showsDivider = index < group.threads.count - 1
                        row.onPress = { [weak self] in self?.openThread(thread.id, in: book) }
                        columnView.addSubview(row)
                        progressRows.append(row)
                        entries.append(.progressRow(row))
                    }
                }
            }
        }

        if !ideas.isEmpty {
            entries.append(.spacer(Opal.Space.section))
            let header = PageSectionHeader(title: CatWords.ideasTitle, count: ideasCount)
            columnView.addSubview(header)
            entries.append(.sectionHeader(header))
            for group in ideas where !group.items.isEmpty {
                let isExpanded = expandedIdeaGroups.contains(group.id)
                let visible = isExpanded ? group.items : Array(group.items.prefix(Self.ideasPerKittenPreview))
                let hiddenCount = group.items.count - visible.count
                let rows = visible.map { idea -> ActivityBoardRow in
                    let row = ActivityBoardRow(
                        id: idea.id,
                        symbol: idea.symbol,
                        title: idea.title,
                        detail: idea.detail,
                        review: idea.review,
                        metadata: idea.metadata,
                        isStopped: false,
                        alwaysShowsFullDetail: true,
                        actions: idea.actions,
                        overflowEntries: idea.overflowActions
                    )
                    row.menuHost = menuHost
                    row.onOpenThread = idea.onOpenThread
                    return row
                }
                let footerAction: ActivityRowAction? = hiddenCount > 0 ? ActivityRowAction(
                    title: CatWords.showMoreIdeas(hiddenCount),
                    style: .text,
                    run: { [weak self] in self?.expandIdeaGroup(group.id) }
                ) : nil
                let board = ActivityKittenBoard(
                    name: group.name,
                    jacket: group.jacket,
                    waitingText: group.subtitle,
                    rows: rows,
                    footerAction: footerAction
                )
                board.onLayoutChange = { [weak self] in self?.layoutDocument() }
                columnView.addSubview(board)
                boardViews.append(board)
                entries.append(.spacer(Opal.Space.medium))
                entries.append(.board(board))
            }
        }
    }

    private func expandIdeaGroup(_ groupID: String) {
        expandedIdeaGroups.insert(groupID)
        if let book { show(book) }
    }

    override func layout() {
        super.layout()
        let barHeight = showsSidebarButton ? Self.topBarHeight : 0
        if showsSidebarButton {
            sidebarButton.frame.origin = NSPoint(x: Opal.Space.medium, y: ((barHeight - sidebarButton.frame.height) / 2).rounded())
        }
        shell.frame = NSRect(x: 0, y: barHeight, width: bounds.width, height: max(bounds.height - barHeight, 0))
        layoutDocument()
    }

    private func layoutDocument() {
        let width = shell.bounds.width
        guard width > 0 else { return }
        let col = PageShell.column(in: width)
        let topPad = showsSidebarButton ? Opal.Space.block : PageShell.topPadding
        var y = topPad
        for entry in entries {
            switch entry {
            case .title(let view):
                let h = view.naturalHeight
                view.frame = NSRect(x: 0, y: y, width: col.width, height: h)
                y += h
            case .note(let view):
                let h = view.naturalHeight(width: col.width)
                view.frame = NSRect(x: 0, y: y, width: col.width, height: h)
                y += h
            case .sectionHeader(let view):
                let h = view.naturalHeight
                view.frame = NSRect(x: 0, y: y, width: col.width, height: h)
                y += h
            case .board(let view):
                let h = view.naturalHeight(width: col.width)
                view.frame = NSRect(x: 0, y: y, width: col.width, height: h)
                y += h
            case .empty(let view):
                let h = view.naturalHeight(width: col.width)
                view.frame = NSRect(x: 0, y: y, width: col.width, height: h)
                y += h
            case .groupHeader(let view):
                let h = ActivityKittenGroupHeader.height
                view.frame = NSRect(x: 0, y: y, width: col.width, height: h)
                y += h
            case .progressRow(let view):
                let h = view.naturalHeight
                view.frame = NSRect(x: -ActivityProgressRow.horizontalBleed, y: y, width: col.width + ActivityProgressRow.horizontalBleed * 2, height: h)
                y += h
            case .spacer(let gap):
                y += gap
            }
        }
        let docHeight = max(y + PageShell.bottomPadding, shell.bounds.height)
        columnView.frame = NSRect(x: col.minX, y: 0, width: col.width, height: docHeight)
        shell.document.frame = NSRect(x: 0, y: 0, width: width, height: docHeight)
    }
}
