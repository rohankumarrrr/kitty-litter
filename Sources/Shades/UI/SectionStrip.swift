import AppKit
import ShadesCore

enum AppSection: String, CaseIterable, Equatable {
    case activity
    case kittens
    case threads

    var title: String {
        switch self {
        case .activity: CatWords.activityTitle
        case .kittens: CatWords.kittensTitle
        case .threads: CatWords.threadsTitle
        }
    }

    var symbol: String {
        switch self {
        case .activity: "bell"
        case .kittens: "cat"
        case .threads: "bubble.left.and.bubble.right"
        }
    }

    var hasPanel: Bool {
        switch self {
        case .activity: false
        case .kittens, .threads: true
        }
    }
}

final class SectionStrip: QuietView {
    static var width: CGFloat {
        let extra: CGFloat = switch MessagesInk.textSize {
        case .larger: Opal.Space.large
        case .large: Opal.Space.small
        default: 0
        }
        return Opal.Space.section + Opal.Space.small + extra
    }
    static let topClearance = Opal.Space.block + Opal.Space.tight
    static let headHeight = Opal.Space.section
    private static var itemHeight: CGFloat {
        Opal.Space.tight + StripSectionButton.tileSide + Opal.Space.hair + TypeRole.section.line + Opal.Space.tight
    }
    private static let itemGap = Opal.Space.tight
    private static let footButtonSide = Opal.Space.block + Opal.Space.tight
    private static let accountMinWidth = Opal.Space.section * 5 + Opal.Space.large

    struct CustomSection: Equatable {
        var id: String
        var title: String
        var symbol: String
        var hasPanel: Bool = false
        var badge: Int = 0
        var hasUnread: Bool = false
        var tooltip: String?
    }

    var onHome: (() -> Void)?
    var onSelectSection: ((AppSection) -> Void)?
    var onSelectCustomSection: ((String) -> Void)?
    var onDoNotDisturb: (() -> Void)?
    var onLockdown: ((Kitten) -> Void)?
    var onLockdownNewThread: (() -> Void)?
    var onLockdownOff: (() -> Void)?
    var onShortcuts: (() -> Void)?
    var onUsage: (() -> Void)?
    var onSettings: (() -> Void)?
    var extraAccountEntries: (() -> [OpalMenu.Entry])?
    weak var menuHost: NSView?

    var extraSections: [CustomSection] = [] {
        didSet {
            if extraSections != oldValue { rebuildExtraButtons() }
        }
    }

    let headButton = StripHeadButton()
    let accountButton = StripAccountButton()
    private(set) var sectionButtons: [AppSection: StripSectionButton] = [:]
    private(set) var customButtons: [String: StripSectionButton] = [:]
    private(set) var openAccountMenu: OpalMenuView?

    private let scroll = QuietScrollView()
    private let list = QuietView()
    private let openBar = CAGradientLayer()
    private let versionLabel: String

    private var activeSection: AppSection = .activity
    private var activeCustomID: String?
    private var currentBook: ChannelBook?
    private var hasPlacedBar = false

    override init(frame: NSRect) {
        let rawVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
            ?? Bundle.main.infoDictionary?["CFBundleVersion"] as? String
            ?? ""
        versionLabel = rawVersion.isEmpty ? "" : String(rawVersion.prefix(7))
        super.init(frame: frame)
        setAccessibilityElement(false)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Sections")

        headButton.onPress = { [weak self] in self?.onHome?() }
        addSubview(headButton)

        scroll.documentView = list
        addSubview(scroll)

        list.wantsLayer = true
        openBar.bounds = CGRect(x: 0, y: 0, width: Opal.focusBandWidth, height: Opal.Space.roomy)
        Opal.roundCapsule(openBar, height: Opal.focusBandWidth)
        openBar.colors = [Opal.rimCyan, Opal.rimViolet, Opal.rimPink].map { Ink.hex($0).cgColor }
        openBar.startPoint = CGPoint(x: 0.5, y: 0)
        openBar.endPoint = CGPoint(x: 0.5, y: 1)
        list.layer?.addSublayer(openBar)

        for section in AppSection.allCases {
            let button = StripSectionButton(title: section.title, symbol: section.symbol, isPanelToggle: section.hasPanel)
            button.onPress = { [weak self] in self?.onSelectSection?(section) }
            list.addSubview(button)
            sectionButtons[section] = button
        }

        accountButton.onPress = { [weak self] in self?.toggleAccountMenu() }
        addSubview(accountButton)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func button(for section: AppSection) -> StripSectionButton? {
        sectionButtons[section]
    }

    func show(_ book: ChannelBook, activeSection: AppSection, activeCustomID: String? = nil, panelVisible: Bool) {
        currentBook = book
        let changed = self.activeSection != activeSection || self.activeCustomID != activeCustomID
        self.activeSection = activeSection
        self.activeCustomID = activeCustomID

        let lockedDown = book.waiting.lockdown != nil
        let activityBadge = book.waiting.count
        var kittensNeedsYou = 0
        var activeKittenIDs: Set<String> = []
        activeKittenIDs.reserveCapacity(book.statuses.count)
        for status in book.statuses where !status.kitten.planned {
            activeKittenIDs.insert(status.kitten.id)
            kittensNeedsYou += book.badge(of: .of(status.kitten))
        }
        var hasKittensUnread = false
        if kittensNeedsYou == 0 && !book.unreadThreads.isEmpty {
            for thread in book.unreadThreads {
                switch book.home(ofThread: thread) {
                case .shades:
                    hasKittensUnread = true
                case .kitten(let id) where activeKittenIDs.contains(id):
                    hasKittensUnread = true
                default:
                    break
                }
                if hasKittensUnread { break }
            }
        }
        let hasThreadsUnread = !book.unreadThreads.isEmpty

        update(.activity, badge: activityBadge, hasUnread: false, isOpen: activeCustomID == nil && activeSection == .activity, isDimmed: lockedDown && activeSection != .activity)
        update(.kittens, badge: kittensNeedsYou, hasUnread: hasKittensUnread, isOpen: activeCustomID == nil && activeSection == .kittens && panelVisible, isDimmed: lockedDown && activeSection != .kittens)
        update(.threads, badge: 0, hasUnread: hasThreadsUnread, isOpen: activeCustomID == nil && activeSection == .threads && panelVisible, isDimmed: lockedDown && activeSection != .threads)

        for section in extraSections {
            guard let button = customButtons[section.id] else { continue }
            button.badge = section.badge
            button.hasUnread = section.hasUnread
            button.isOpen = activeCustomID == section.id && (!section.hasPanel || panelVisible)
            let targetAlpha: CGFloat = lockedDown && activeCustomID != section.id ? 0.5 : 1
            if button.alphaValue != targetAlpha { button.alphaValue = targetAlpha }
            if button.toolTip != section.tooltip { button.toolTip = section.tooltip }
        }

        if !hasPlacedBar || changed {
            positionOpenBar(animated: hasPlacedBar && changed)
            hasPlacedBar = true
        }
    }

    func restyle() {
        sectionButtons.values.forEach { $0.needsDisplay = true }
        customButtons.values.forEach { $0.needsDisplay = true }
        headButton.needsDisplay = true
        accountButton.needsDisplay = true
        needsLayout = true
        needsDisplay = true
    }

    func toggleAccountMenu() {
        if let menu = openAccountMenu {
            menu.dismiss()
            return
        }
        let entries = accountMenuEntries()
        let menu = OpalMenuView(entries, density: .dropdown, minWidth: Self.accountMinWidth)
        accountButton.toolTip = nil
        menu.onDismiss = { [weak self] in
            self?.openAccountMenu = nil
            self?.accountButton.toolTip = "Account"
        }
        openAccountMenu = menu
        menu.presentBeside(accountButton, in: menuHost ?? window?.contentView)
    }

    func dismissAccountMenu() {
        openAccountMenu?.dismiss()
    }

    func accountMenuEntries() -> [OpalMenu.Entry] {
        let dndOn = currentBook?.waiting.doNotDisturb == true
        let activeLockdown = currentBook?.waiting.lockdown
        let kittens = currentBook?.statuses.map(\.kitten).filter { !$0.planned } ?? []

        var lockdownEntries: [OpalMenu.Entry] = kittens.map { kitten in
            .action(.init(
                title: kitten.name,
                isChecked: activeLockdown?.kitten == kitten.id,
                run: { [weak self] in self?.onLockdown?(kitten) }
            ))
        }
        if activeLockdown != nil {
            if !lockdownEntries.isEmpty { lockdownEntries.append(.separator) }
            lockdownEntries.append(.action(.init(
                title: "Start a New Thread",
                symbol: "square.and.pencil",
                run: { [weak self] in self?.onLockdownNewThread?() }
            )))
            lockdownEntries.append(.action(.init(
                title: "Turn Off Lockdown",
                symbol: "lock.open",
                run: { [weak self] in self?.onLockdownOff?() }
            )))
        }

        var entries: [OpalMenu.Entry] = [
            .action(.init(
                title: CatWords.doNotDisturb,
                symbol: dndOn ? "moon.fill" : "moon",
                isChecked: dndOn,
                run: { [weak self] in self?.onDoNotDisturb?() }
            )),
        ]
        if !lockdownEntries.isEmpty {
            entries.append(.action(.init(
                title: "Lockdown",
                symbol: activeLockdown != nil ? "lock.fill" : "lock",
                submenu: lockdownEntries
            )))
        }
        entries.append(.separator)
        entries.append(.action(.init(
            title: UsageWords.title,
            symbol: "chart.bar",
            shortcut: usageMeter,
            run: { [weak self] in self?.onUsage?() }
        )))
        entries.append(.action(.init(
            title: "Shortcuts",
            symbol: "keyboard",
            shortcut: "⌘/",
            run: { [weak self] in self?.onShortcuts?() }
        )))
        entries.append(.action(.init(
            title: CatWords.settingsButton,
            symbol: "gearshape",
            shortcut: "⌘,",
            run: { [weak self] in self?.onSettings?() }
        )))
        if let extra = extraAccountEntries?(), !extra.isEmpty {
            entries.append(.separator)
            entries.append(contentsOf: extra)
        }
        if !versionLabel.isEmpty {
            entries.append(.separator)
            entries.append(.label("\(CatWords.appName) \(versionLabel)"))
        }
        return entries
    }

    var usageMeter: String?

    private func update(_ section: AppSection, badge: Int, hasUnread: Bool, isOpen: Bool, isDimmed: Bool) {
        guard let button = sectionButtons[section] else { return }
        button.badge = badge
        button.hasUnread = hasUnread
        button.isOpen = isOpen
        let targetAlpha: CGFloat = isDimmed ? 0.5 : 1
        if button.alphaValue != targetAlpha { button.alphaValue = targetAlpha }
    }

    private func rebuildExtraButtons() {
        customButtons.values.forEach { $0.removeFromSuperview() }
        customButtons = [:]
        for section in extraSections {
            let button = StripSectionButton(title: section.title, symbol: section.symbol, isPanelToggle: section.hasPanel)
            button.badge = section.badge
            button.hasUnread = section.hasUnread
            button.toolTip = section.tooltip
            button.onPress = { [weak self] in self?.onSelectCustomSection?(section.id) }
            list.addSubview(button)
            customButtons[section.id] = button
        }
        needsLayout = true
    }

    private var orderedButtons: [StripSectionButton] {
        AppSection.allCases.compactMap { sectionButtons[$0] } + extraSections.compactMap { customButtons[$0.id] }
    }

    private var activeButton: StripSectionButton? {
        if let activeCustomID { return customButtons[activeCustomID] }
        return sectionButtons[activeSection]
    }

    private func positionOpenBar(animated: Bool) {
        guard let button = activeButton else {
            openBar.isHidden = true
            return
        }
        openBar.isHidden = false
        let target = CGPoint(x: Opal.focusBandWidth / 2, y: button.frame.minY + Opal.Space.medium + Opal.Space.roomy / 2)
        if animated {
            Motion.change(openBar, .slide, .position(target))
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            openBar.position = target
            CATransaction.commit()
        }
    }

    var openBarCenterY: CGFloat { openBar.position.y }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if point.y < Self.topClearance {
            window?.performDrag(with: event)
        }
    }

    override func layout() {
        super.layout()
        headButton.frame = NSRect(x: 0, y: Self.topClearance, width: bounds.width, height: Self.headHeight)

        let versionHeight = versionLabel.isEmpty ? 0 : TypeRole.caption.line + Opal.Space.tight
        let footHeight = Self.footButtonSide + versionHeight + Opal.Space.tight
        let scrollTop = headButton.frame.maxY
        let scrollHeight = max(bounds.height - scrollTop - footHeight - Opal.Space.tight, 0)
        scroll.frame = NSRect(x: 0, y: scrollTop, width: bounds.width, height: scrollHeight)

        var y = Self.itemGap
        for button in orderedButtons {
            button.frame = NSRect(x: 0, y: y, width: bounds.width, height: Self.itemHeight)
            y += Self.itemHeight + Self.itemGap
        }
        list.frame = NSRect(x: 0, y: 0, width: bounds.width, height: max(y, scrollHeight))

        let footY = bounds.height - footHeight
        accountButton.frame = NSRect(
            x: ((bounds.width - Self.footButtonSide) / 2).rounded(),
            y: footY,
            width: Self.footButtonSide,
            height: Self.footButtonSide
        )
        positionOpenBar(animated: false)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !versionLabel.isEmpty else { return }
        let words = TypeRole.caption.words(versionLabel, MessagesInk.soft, align: .center, cut: .byTruncatingTail)
        words.draw(in: NSRect(x: 0, y: accountButton.frame.maxY + Opal.Space.tight, width: bounds.width, height: TypeRole.caption.line))
    }
}

final class StripHeadButton: SettingsControl {
    private static let hitSide = Opal.Space.block + Opal.Space.tight
    private static let catSide = Opal.Space.row

    var onPress: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(CatWords.appName)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var circleRect: NSRect {
        NSRect(
            x: ((bounds.width - Self.hitSide) / 2).rounded(),
            y: ((bounds.height - Self.hitSide) / 2).rounded(),
            width: Self.hitSide,
            height: Self.hitSide
        )
    }

    override func press(at point: NSPoint?) { onPress?() }

    override func draw(_ dirtyRect: NSRect) {
        let circle = circleRect
        if isHovered {
            MessagesInk.tintHover.setFill()
            NSBezierPath(ovalIn: circle).fill()
        }
        let cat = NSRect(
            x: ((bounds.width - Self.catSide) / 2).rounded(),
            y: ((bounds.height - Self.catSide) / 2).rounded(),
            width: Self.catSide,
            height: Self.catSide
        )
        CatStamp.draw(CatPose(frame: .sit), jacket: nil, in: cat, on: self)
        if showsFocus { QuietFocus.ring(capsule: circle) }
    }
}

final class StripSectionButton: SettingsControl {
    static let tileSide = Opal.Space.block + Opal.Space.tight

    let title: String
    let symbol: String
    let isPanelToggle: Bool
    var isOpen = false {
        didSet {
            guard isOpen != oldValue else { return }
            setAccessibilityValue(isOpen ? 1 : 0)
            needsDisplay = true
        }
    }
    var badge = 0 {
        didSet {
            guard badge != oldValue else { return }
            updateMarks()
        }
    }
    var hasUnread = false {
        didSet {
            guard hasUnread != oldValue else { return }
            updateMarks()
        }
    }
    var onPress: (() -> Void)?

    private let countView = OpalCount(0, size: .tile)
    private let dotView = OpalDot(.unread)

    init(title: String, symbol: String, isPanelToggle: Bool) {
        self.title = title
        self.symbol = symbol
        self.isPanelToggle = isPanelToggle
        super.init(frame: .zero)
        countView.isHidden = true
        dotView.isHidden = true
        addSubview(countView)
        addSubview(dotView)
        setAccessibilityElement(true)
        setAccessibilityRole(isPanelToggle ? .button : .radioButton)
        setAccessibilityValue(0)
        updateAccessibility()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var tileRect: NSRect {
        NSRect(
            x: ((bounds.width - Self.tileSide) / 2).rounded(),
            y: Opal.Space.tight,
            width: Self.tileSide,
            height: Self.tileSide
        )
    }

    private func updateMarks() {
        countView.isHidden = badge <= 0
        if badge > 0 { countView.value = badge }
        dotView.isHidden = badge > 0 || !hasUnread
        updateAccessibility()
        needsLayout = true
        needsDisplay = true
    }

    private func updateAccessibility() {
        var parts = [title]
        if badge > 0 {
            parts.append(badge == 1 ? "1 thing needs you" : "\(badge) things need you")
        } else if hasUnread {
            parts.append(CatWords.unreadLabel)
        }
        setAccessibilityLabel(parts.joined(separator: ", "))
    }

    override func press(at point: NSPoint?) { onPress?() }

    override func layout() {
        super.layout()
        let tile = tileRect
        if !countView.isHidden {
            countView.frame.origin = NSPoint(
                x: min(bounds.width - countView.frame.width, tile.maxX - countView.frame.width + Opal.Space.hair),
                y: max(0, tile.minY - Opal.Space.hair)
            )
        }
        if !dotView.isHidden {
            dotView.frame.origin = NSPoint(
                x: tile.maxX - OpalDot.side + Opal.Space.hair,
                y: max(0, tile.minY - Opal.Space.hair)
            )
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let tile = tileRect
        if isOpen {
            MessagesInk.tintOpen.setFill()
            NSBezierPath(tile, .group).fill()
        } else if isHovered {
            MessagesInk.tintHover.setFill()
            NSBezierPath(tile, .group).fill()
        }
        let ink = isOpen || isHovered ? MessagesInk.strong : MessagesInk.stripMuted
        Icon.strip.draw(symbol, ink, in: tile)
        let label = TypeRole.section.words(title, ink, align: .center, cut: .byTruncatingTail)
        label.draw(in: NSRect(x: 0, y: tile.maxY + Opal.Space.hair, width: bounds.width, height: TypeRole.section.line))
        if showsFocus { QuietFocus.rowRing(bounds, .group) }
    }
}

final class StripAccountButton: SettingsControl {
    private static let avatarSide = Opal.Space.row + Opal.Space.tight

    var onPress: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        toolTip = "Account"
        setAccessibilityElement(true)
        setAccessibilityRole(.popUpButton)
        setAccessibilityLabel("Account")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func press(at point: NSPoint?) { onPress?() }

    override func draw(_ dirtyRect: NSRect) {
        if isHovered {
            MessagesInk.tintHover.setFill()
            NSBezierPath(ovalIn: bounds).fill()
        }
        let avatar = NSRect(
            x: ((bounds.width - Self.avatarSide) / 2).rounded(),
            y: ((bounds.height - Self.avatarSide) / 2).rounded(),
            width: Self.avatarSide,
            height: Self.avatarSide
        )
        if let image = MessagesInk.pictureImage {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(ovalIn: avatar).addClip()
            image.draw(in: avatar, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
        } else {
            MessagesInk.control.setFill()
            NSBezierPath(ovalIn: avatar).fill()
            Icon.standard.draw("person.fill", MessagesInk.soft, in: avatar)
        }
        if showsFocus { QuietFocus.ring(capsule: bounds) }
    }
}
