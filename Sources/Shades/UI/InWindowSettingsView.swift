import AppKit
import ShadesContext
import ShadesCore
import ShadesVoice

enum SettingsSection: String, CaseIterable, Equatable {
    case general
    case notifications
    case appearance
    case shortcuts
    case models
    case privacy
    case phone
    case health
    case setup
    case about

    enum Group: CaseIterable, Equatable {
        case you
        case everyKitten
        case app

        var title: String {
            switch self {
            case .you: "You"
            case .everyKitten: "Every kitten"
            case .app: CatWords.appName
            }
        }

        var sections: [SettingsSection] {
            switch self {
            case .you: [.general, .notifications, .appearance, .shortcuts]
            case .everyKitten: [.models, .privacy, .phone, .health]
            case .app: [.setup, .about]
            }
        }
    }

    var title: String {
        switch self {
        case .general: "General"
        case .notifications: CatWords.notifications
        case .appearance: "Appearance"
        case .shortcuts: "Shortcuts"
        case .models: "Models"
        case .privacy: "Approvals & Privacy"
        case .phone: "Phone"
        case .health: "Health"
        case .setup: "Setup"
        case .about: "About"
        }
    }

    var subtitle: String {
        switch self {
        case .general: "How threads open, how replies behave while a kitten works, and your voice keys."
        case .notifications: "Quiet mode, finished-work alerts, and what each kitten tells you."
        case .appearance: "Font and text size across The Kitty Litter."
        case .shortcuts: "Every keyboard shortcut active in this window."
        case .models: "Which models answer at the front door, take on real work, and sum up reports."
        case .privacy: "Lockdown focus and apps that are never captured."
        case .phone: "Use The Kitty Litter in your phone's browser over Tailscale."
        case .health: "macOS permissions and self-checks."
        case .setup: "Where settings live on this Mac and server status."
        case .about: "Version and credits."
        }
    }

    var symbol: String {
        switch self {
        case .general: "slider.horizontal.3"
        case .notifications: "bell"
        case .appearance: "textformat.size"
        case .shortcuts: "keyboard"
        case .models: "cpu"
        case .privacy: "lock.shield"
        case .phone: "iphone"
        case .health: "stethoscope"
        case .setup: "folder"
        case .about: "info.circle"
        }
    }
}

struct SettingsPermissionItem: Equatable {
    enum Access: Equatable {
        case granted, missing, notAsked

        init(_ isGranted: Bool) {
            self = isGranted ? .granted : .missing
        }

        init(_ microphone: MicrophoneSource.Authorization) {
            switch microphone {
            case .granted: self = .granted
            case .denied: self = .missing
            case .notAsked: self = .notAsked
            }
        }
    }

    var title: String
    var note: String
    var pane: Permissions.Pane
    var access: Access
}

final class SettingsBackButton: SettingsControl {
    static let height = Opal.Space.block
    var onPress: (() -> Void)?

    init() {
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Back to app")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func press(at point: NSPoint?) { onPress?() }

    override func draw(_ dirtyRect: NSRect) {
        if isHovered {
            Opal.surface(bounds, .control, fill: MessagesInk.tintHover)
        }
        let iconRect = NSRect(x: Opal.Space.small, y: ((bounds.height - Icon.standard.rawValue) / 2).rounded(), width: Icon.standard.rawValue, height: Icon.standard.rawValue)
        Icon.standard.draw("chevron.left", MessagesInk.soft, in: iconRect)
        let label = TypeRole.body.words("Back to app", isHovered ? MessagesInk.text : MessagesInk.soft, cut: .byTruncatingTail)
        let textX = iconRect.maxX + Opal.Space.snug
        label.draw(in: NSRect(x: textX, y: ((bounds.height - TypeRole.body.line) / 2).rounded(), width: max(bounds.width - textX - Opal.Space.small, 0), height: TypeRole.body.line))
        if showsFocus { QuietFocus.rowRing(bounds, .control) }
    }
}

final class SettingsSidebarRow: SettingsControl {
    static let height = Opal.Space.block + Opal.Space.tight

    let section: SettingsSection
    var isActive = false { didSet { if isActive != oldValue { needsDisplay = true } } }
    var badgeCount = 0 { didSet { if badgeCount != oldValue { needsDisplay = true; updateAccessibility() } } }
    var onPress: (() -> Void)?

    init(_ section: SettingsSection) {
        self.section = section
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityIdentifier("settings-nav-\(section.rawValue)")
        updateAccessibility()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func updateAccessibility() {
        let label = badgeCount > 0 ? "\(section.title), \(badgeCount) to fix" : section.title
        setAccessibilityLabel(label)
    }

    override func press(at point: NSPoint?) { onPress?() }

    override func draw(_ dirtyRect: NSRect) {
        if isActive {
            Opal.surface(bounds, .control, fill: MessagesInk.press)
        } else if isHovered {
            Opal.surface(bounds, .control, fill: MessagesInk.tintHover)
        }
        let iconColor = isActive ? MessagesInk.strong : MessagesInk.soft
        let textColor = isActive ? MessagesInk.strong : MessagesInk.text
        let iconRect = NSRect(x: Opal.Space.cozy, y: ((bounds.height - Icon.standard.rawValue) / 2).rounded(), width: Icon.standard.rawValue, height: Icon.standard.rawValue)
        Icon.standard.draw(section.symbol, iconColor, in: iconRect)

        var rightLimit = bounds.width - Opal.Space.cozy
        if badgeCount > 0 {
            let countWords = TypeRole.count.words(String(badgeCount), MessagesInk.warning)
            let pillWidth = max(ceil(countWords.size().width) + Opal.Space.small, Opal.Space.medium + Opal.Space.snug)
            let pillHeight = Opal.Space.medium + Opal.Space.snug
            let pillRect = NSRect(x: rightLimit - pillWidth, y: ((bounds.height - pillHeight) / 2).rounded(), width: pillWidth, height: pillHeight)
            Opal.surface(pillRect, .control, fill: Ink.hex(Opal.warningSurface))
            let textSize = countWords.size()
            countWords.draw(at: NSPoint(x: pillRect.midX - textSize.width / 2, y: pillRect.midY - textSize.height / 2))
            rightLimit = pillRect.minX - Opal.Space.small
        }

        let textX = iconRect.maxX + Opal.Space.cozy
        let words = (isActive ? TypeRole.name : TypeRole.body).words(section.title, textColor, cut: .byTruncatingTail)
        let line = isActive ? TypeRole.name.line : TypeRole.body.line
        words.draw(in: NSRect(x: textX, y: ((bounds.height - line) / 2).rounded(), width: max(rightLimit - textX, 0), height: line))
        if showsFocus { QuietFocus.rowRing(bounds, .control) }
    }
}

private final class SettingsSidebarGroupLabel: QuietView {
    static let height = Opal.Space.block
    let title: String

    init(_ title: String) {
        self.title = title
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        TypeRole.label.words(title, MessagesInk.panelLabel)
            .draw(in: NSRect(x: Opal.Space.cozy, y: bounds.height - TypeRole.label.line - Opal.Space.snug, width: max(bounds.width - Opal.Space.cozy * 2, 0), height: TypeRole.label.line))
    }
}

final class SettingsSidebarView: QuietView {
    var onBack: (() -> Void)?
    var onSelect: ((SettingsSection) -> Void)?

    let backButton = SettingsBackButton()
    let scroll = QuietScrollView()
    private let document = PageDocumentView()
    private var groupLabels: [SettingsSidebarGroupLabel] = []
    private(set) var rows: [SettingsSection: SettingsSidebarRow] = [:]
    private(set) var activeSection: SettingsSection = .general

    override init(frame: NSRect) {
        super.init(frame: frame)
        backButton.onPress = { [weak self] in self?.onBack?() }
        addSubview(backButton)

        scroll.documentView = document
        addSubview(scroll)

        for group in SettingsSection.Group.allCases {
            let label = SettingsSidebarGroupLabel(group.title)
            document.addSubview(label)
            groupLabels.append(label)
            for section in group.sections {
                let row = SettingsSidebarRow(section)
                row.isActive = section == activeSection
                row.onPress = { [weak self] in
                    self?.select(section)
                    self?.onSelect?(section)
                }
                document.addSubview(row)
                rows[section] = row
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func select(_ section: SettingsSection) {
        activeSection = section
        for (key, row) in rows {
            row.isActive = key == section
        }
    }

    func setIssueCount(_ count: Int, for section: SettingsSection) {
        rows[section]?.badgeCount = count
    }

    func restyle() {
        backButton.needsDisplay = true
        groupLabels.forEach { $0.needsDisplay = true }
        rows.values.forEach { $0.needsDisplay = true }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let side = Opal.Space.small
        let innerWidth = max(bounds.width - side * 2, Opal.Space.section)
        let topY = SectionStrip.topClearance + Opal.Space.small
        backButton.frame = NSRect(x: side, y: topY, width: innerWidth, height: SettingsBackButton.height)

        let scrollTop = backButton.frame.maxY + Opal.Space.small
        scroll.frame = NSRect(x: 0, y: scrollTop, width: bounds.width, height: max(bounds.height - scrollTop, 0))

        var y = Opal.Space.tight
        for (groupIndex, group) in SettingsSection.Group.allCases.enumerated() {
            if groupIndex > 0 { y += Opal.Space.large }
            let label = groupLabels[groupIndex]
            label.frame = NSRect(x: side, y: y, width: innerWidth, height: SettingsSidebarGroupLabel.height)
            y += SettingsSidebarGroupLabel.height
            for section in group.sections {
                if let row = rows[section] {
                    row.frame = NSRect(x: side, y: y, width: innerWidth, height: SettingsSidebarRow.height)
                    y += SettingsSidebarRow.height + Opal.line
                }
            }
        }
        document.frame = NSRect(x: 0, y: 0, width: bounds.width, height: max(y + Opal.Space.large, scroll.bounds.height))
    }
}

private final class SettingsTitleBlock: QuietView {
    let title: String
    let subtitle: String

    init(title: String, subtitle: String) {
        self.title = title
        self.subtitle = subtitle
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel("\(title). \(subtitle)")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func naturalHeight(width: CGFloat) -> CGFloat {
        let subH = max(ceil(TypeRole.body.words(subtitle, MessagesInk.soft).boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height), TypeRole.body.line)
        return TypeRole.page.line + Opal.Space.small + subH
    }

    override func draw(_ dirtyRect: NSRect) {
        TypeRole.page.words(title, MessagesInk.strong).draw(in: NSRect(x: 0, y: 0, width: bounds.width, height: TypeRole.page.line))
        let subY = TypeRole.page.line + Opal.Space.small
        TypeRole.body.words(subtitle, MessagesInk.soft)
            .draw(with: NSRect(x: 0, y: subY, width: bounds.width, height: max(bounds.height - subY, TypeRole.body.line)), options: [.usesLineFragmentOrigin])
    }
}

final class SettingsFlatRow: QuietView {
    private static let minHeight = Opal.Space.section

    let title: String
    let note: String?
    let control: NSView?
    let valueText: String?
    let isStacked: Bool
    var showsDivider = true { didSet { if showsDivider != oldValue { needsDisplay = true } } }
    private var cachedTextHeight: (width: CGFloat, textSize: TextSize, fontFamily: String?, height: CGFloat)?

    init(title: String, note: String? = nil, control: NSView? = nil, valueText: String? = nil, stacked: Bool = false) {
        self.title = title
        self.note = note
        self.control = control
        self.valueText = valueText
        self.isStacked = stacked
        super.init(frame: .zero)
        if let control { addSubview(control) }
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var trailingWidth: CGFloat {
        if let control, !isStacked {
            return control.frame.width
        }
        if let valueText, !valueText.isEmpty {
            return ceil(TypeRole.body.words(valueText, MessagesInk.soft).size().width)
        }
        return 0
    }

    private func shouldStack(for width: CGFloat) -> Bool {
        if isStacked { return true }
        guard control != nil else { return false }
        return trailingWidth + Opal.Space.large + Opal.Space.section * 2 > width
    }

    private func textWidth(for width: CGFloat) -> CGFloat {
        if shouldStack(for: width) || trailingWidth == 0 {
            return max(width, Opal.Space.section)
        }
        return max(width - trailingWidth - Opal.Space.large, Opal.Space.section * 2)
    }

    private func textHeight(for width: CGFloat) -> CGFloat {
        if let cached = cachedTextHeight,
           abs(cached.width - width) < 0.5,
           cached.textSize == MessagesInk.textSize,
           cached.fontFamily == MessagesInk.fontFamily
        {
            return cached.height
        }
        var h = TypeRole.name.line
        if let note, !note.isEmpty {
            let w = textWidth(for: width)
            let noteH = max(ceil(TypeRole.body.words(note, MessagesInk.soft).boundingRect(with: NSSize(width: w, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height), TypeRole.body.line)
            h += Opal.Space.hair + noteH
        }
        cachedTextHeight = (width, MessagesInk.textSize, MessagesInk.fontFamily, h)
        return h
    }

    func naturalHeight(width: CGFloat) -> CGFloat {
        let th = textHeight(for: width)
        if shouldStack(for: width), let control {
            return Opal.Space.small + th + Opal.Space.cozy + control.frame.height + Opal.Space.small
        }
        let contentH = max(th, control?.frame.height ?? 0)
        return max(Self.minHeight, Opal.Space.small * 2 + contentH)
    }

    override func layout() {
        super.layout()
        guard let control else { return }
        if shouldStack(for: bounds.width) {
            let th = textHeight(for: bounds.width)
            let w = isStacked ? bounds.width : min(control.frame.width, bounds.width)
            control.frame = NSRect(x: 0, y: Opal.Space.small + th + Opal.Space.cozy, width: w, height: control.frame.height)
        } else {
            control.frame.origin = NSPoint(x: max(bounds.width - control.frame.width, 0), y: ((bounds.height - control.frame.height) / 2).rounded())
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        if showsDivider {
            MessagesInk.line.setFill()
            NSRect(x: 0, y: bounds.height - Opal.line, width: bounds.width, height: Opal.line).fill()
        }
        let stacked = shouldStack(for: bounds.width)
        let w = textWidth(for: bounds.width)
        let th = textHeight(for: bounds.width)
        let y = stacked ? Opal.Space.small : ((bounds.height - th) / 2).rounded()
        TypeRole.name.words(title, MessagesInk.text, cut: .byTruncatingTail)
            .draw(in: NSRect(x: 0, y: y, width: w, height: TypeRole.name.line))
        if let note, !note.isEmpty {
            let noteY = y + TypeRole.name.line + Opal.Space.hair
            let noteH = max(th - TypeRole.name.line - Opal.Space.hair, TypeRole.body.line)
            TypeRole.body.words(note, MessagesInk.soft)
                .draw(with: NSRect(x: 0, y: noteY, width: w, height: noteH), options: [.usesLineFragmentOrigin])
        }
        if control == nil, let valueText, !valueText.isEmpty {
            let words = TypeRole.body.words(valueText, MessagesInk.soft)
            let size = words.size()
            words.draw(at: NSPoint(x: bounds.width - ceil(size.width), y: ((bounds.height - size.height) / 2).rounded()))
        }
    }
}

private final class SettingsShortcutRow: QuietView {
    static let height = Opal.Space.block + Opal.Space.small

    let does: String
    let keys: String
    var showsDivider = true

    init(does: String, keys: String) {
        self.does = does
        self.keys = keys
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel("\(does), \(keys)")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        if showsDivider {
            MessagesInk.line.setFill()
            NSRect(x: 0, y: bounds.height - Opal.line, width: bounds.width, height: Opal.line).fill()
        }
        let keyWords = TypeRole.keys.words(keys, MessagesInk.text)
        let keySize = keyWords.size()
        let capWidth = ceil(keySize.width) + Opal.Space.small * 2
        let capHeight = max(ceil(keySize.height) + Opal.Space.tight * 2, Opal.Space.row)
        let capRect = NSRect(x: bounds.width - capWidth, y: ((bounds.height - capHeight) / 2).rounded(), width: capWidth, height: capHeight)
        Opal.surface(capRect, .control, fill: MessagesInk.paper, edge: MessagesInk.line)
        keyWords.draw(at: NSPoint(x: capRect.midX - keySize.width / 2, y: capRect.midY - keySize.height / 2))

        let textWidth = max(capRect.minX - Opal.Space.medium, 0)
        TypeRole.body.words(does, MessagesInk.text, cut: .byTruncatingTail)
            .draw(in: NSRect(x: 0, y: ((bounds.height - TypeRole.body.line) / 2).rounded(), width: textWidth, height: TypeRole.body.line))
    }
}

private final class InWindowSettingsHandler: NSObject {
    private let run: () -> Void

    init(_ run: @escaping () -> Void) {
        self.run = run
    }

    @objc func fire() { run() }
}

final class SettingsPageView: QuietView {
    private static let topBarHeight = Opal.Space.section

    var onChange: ((Settings) -> Void)?
    var onDoNotDisturb: (() -> Void)?
    var onNotifications: ((ChannelID, ChannelNotifications) -> Void)?
    var onPairPhone: (() -> Void)?
    var onLockdown: ((Kitten) -> Void)?
    var onLockdownOff: (() -> Void)?
    var onOpenPermission: ((Permissions.Pane) -> Void)?
    var onCheckMyself: (() -> Void)?
    var onShowSidebar: (() -> Void)?
    var openFolder: (URL) -> Void = { NSWorkspace.shared.open($0) }
    var permissionsProvider: (() -> [SettingsPermissionItem])?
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
    private(set) var section: SettingsSection = .general
    private(set) var form: SettingsForm?
    private(set) var kittens: [Kitten] = []
    private var renderedKey: (form: SettingsForm, section: SettingsSection, kittens: [Kitten], textSize: TextSize, fontFamily: String?, permissions: [SettingsPermissionItem]?)?
    private var entries: [Entry] = []
    private var handlers: [InWindowSettingsHandler] = []
    private let notificationsMenu = NotificationsMenu()
    private let fontMenu = FontMenu()
    private(set) var activeMenu: OpalMenuView?

    private enum Entry {
        case title(SettingsTitleBlock)
        case sectionHeader(PageSectionHeader)
        case row(SettingsFlatRow)
        case shortcut(SettingsShortcutRow)
        case spacer(CGFloat)
    }

    private static let finishedChoices: [(String, FinishedNotifications)] = [
        ("Off", .off),
        ("When I'm away", .whenAway),
        ("On", .on),
    ]
    private static let modes: [(String, RuntimeMode)] = [
        ("Ask before everything", .approvalRequired),
        ("Accept edits", .autoAcceptEdits),
        ("Auto", .auto),
        ("Full access", .fullAccess),
    ]
    private static let keys: [(String, HoldKey)] = HoldKey.allCases.map { (CatWords.keyName($0), $0) }
    private static let sizes: [(String, TextSize)] = [("Small", .small), ("Default", .standard), ("Large", .large), ("Larger", .larger)]
    private static let opens: [(String, Bool)] = [(CatWords.appName, true), ("T3", false)]
    private static let followUps: [(String, FollowUpBehavior)] = [("Steer", .steer), ("Queue", .queue)]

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

    func show(_ form: SettingsForm, section: SettingsSection, kittens: [Kitten] = [], cachedPermissions: [SettingsPermissionItem]? = nil) {
        self.form = form
        self.section = section
        self.kittens = kittens
        let effectivePermissions = section == .health ? (permissionsProvider?() ?? cachedPermissions ?? Self.cachedLivePermissions) : nil
        let isSame = renderedKey.map {
            $0.form == form
                && $0.section == section
                && $0.kittens == kittens
                && $0.textSize == MessagesInk.textSize
                && $0.fontFamily == MessagesInk.fontFamily
                && $0.permissions == effectivePermissions
        } == true
        if !isSame {
            rebuild(permissions: effectivePermissions)
            renderedKey = (form, section, kittens, MessagesInk.textSize, MessagesInk.fontFamily, effectivePermissions)
            layoutDocument()
        }
        shell.scroll.contentView.scroll(to: .zero)
        shell.scroll.reflectScrolledClipView(shell.scroll.contentView)
    }

    func update(_ form: SettingsForm, kittens: [Kitten] = [], cachedPermissions: [SettingsPermissionItem]? = nil) {
        self.form = form
        if !kittens.isEmpty { self.kittens = kittens }
        let effectivePermissions = section == .health ? (permissionsProvider?() ?? cachedPermissions ?? Self.cachedLivePermissions) : nil
        let isSame = renderedKey.map {
            $0.form == form
                && $0.section == section
                && $0.kittens == self.kittens
                && $0.textSize == MessagesInk.textSize
                && $0.fontFamily == MessagesInk.fontFamily
                && $0.permissions == effectivePermissions
        } == true
        guard !isSame else { return }
        let offset = shell.scroll.contentView.bounds.origin
        rebuild(permissions: effectivePermissions)
        renderedKey = (form, section, self.kittens, MessagesInk.textSize, MessagesInk.fontFamily, effectivePermissions)
        layoutDocument()
        shell.scroll.contentView.scroll(to: offset)
        shell.scroll.reflectScrolledClipView(shell.scroll.contentView)
    }

    func restyle() {
        renderedKey = nil
        guard let form else { return }
        update(form)
    }

    private func edit(_ change: (inout Settings) -> Void) {
        guard var form else { return }
        change(&form.settings)
        guard form != self.form else { return }
        self.form = form
        onChange?(form.settings)
    }

    private func addGroup(title: String? = nil, rows: [SettingsFlatRow], isFirst: Bool) {
        entries.append(.spacer(isFirst ? Opal.Space.block : PageShell.sectionGap))
        if let title {
            let header = PageSectionHeader(title: title)
            columnView.addSubview(header)
            entries.append(.sectionHeader(header))
        }
        for (index, row) in rows.enumerated() {
            row.showsDivider = index < rows.count - 1
            columnView.addSubview(row)
            entries.append(.row(row))
        }
    }

    private func rebuild(permissions: [SettingsPermissionItem]? = nil) {
        activeMenu?.dismiss()
        activeMenu = nil
        columnView.subviews.forEach { $0.removeFromSuperview() }
        entries = []
        handlers = []

        let titleBlock = SettingsTitleBlock(title: section.title, subtitle: section.subtitle)
        columnView.addSubview(titleBlock)
        entries.append(.title(titleBlock))

        guard let form else { return }
        let settings = form.settings

        switch section {
        case .general:
            let openSeg = segments(Self.opens, settings.openInMessages, id: "Open threads in") { $0.openInMessages = $1 }
            let followSeg = segments(Self.followUps, settings.followUpBehavior, id: "Replies while it works") { $0.followUpBehavior = $1 }
            addGroup(title: "Threads", rows: [
                SettingsFlatRow(title: "Open threads in", note: "Threads it doesn't follow open in T3.", control: openSeg),
                SettingsFlatRow(title: "Replies while it works", note: "Steer joins its run, Queue waits for it. ⌘Return does the other.", control: followSeg),
            ], isFirst: true)

            let talk = popup(Self.keys, settings.talkKey, id: "Hold to talk") { $0.talkKey = $1 }
            let dictate = popup(Self.keys, settings.dictateKey, id: "Hold to dictate") { $0.dictateKey = $1 }
            let words = field(settings.vocabulary.joined(separator: ", "), placeholder: "Words I should know", id: "Extra words") {
                $0.vocabulary = Self.list($1)
            }
            addGroup(title: "Voice", rows: [
                SettingsFlatRow(title: "Hold to talk", note: "Talk to Shades while you hold it.", control: talk),
                SettingsFlatRow(title: "Hold to dictate", note: "Type by voice into any app while you hold it.", control: dictate),
                SettingsFlatRow(title: "Extra words", note: "Names to listen for, separated by commas.", control: words, stacked: true),
            ], isFirst: false)

        case .notifications:
            let dnd = toggle(CatWords.doNotDisturb, settings.doNotDisturb, id: CatWords.doNotDisturb) { [weak self] _ in
                self?.onDoNotDisturb?()
            }
            let finished = popup(Self.finishedChoices, settings.notifyFinished, id: "When a session finishes") {
                $0.notifyFinished = $1
            }
            addGroup(title: "Quiet", rows: [
                SettingsFlatRow(title: CatWords.doNotDisturb, note: "Nothing pops up until you turn it off. What came in waits in Activity.", control: dnd),
                SettingsFlatRow(title: "When a session finishes", note: "Anything that needs you always notifies. When I'm away tells your phone about work you asked for.", control: finished),
            ], isFirst: true)

            let channelRows = form.channels.map { channel -> SettingsFlatRow in
                let current = settings.notifications(for: channel.id.settingsKey)
                let summary = SettingsPanel.summary(current, phone: settings.phone)
                let button = menuButton(summary, id: channel.title) { [weak self] anchor in
                    self?.notificationsMenu.show(current, phone: settings.phone, under: anchor) { [weak self] picked in
                        self?.onNotifications?(channel.id, picked)
                    }
                }
                return SettingsFlatRow(title: channel.title, control: button)
            }
            if !channelRows.isEmpty {
                addGroup(title: CatWords.kittensHeading, rows: channelRows, isFirst: false)
            }

        case .appearance:
            let fontName = settings.messagesFont ?? MessagesInk.defaultFont
            let fontButton = menuButton(fontName, id: "Font") { [weak self] anchor in
                self?.fontMenu.show(current: settings.messagesFont, under: anchor) { [weak self] picked in
                    self?.edit { $0.messagesFont = picked }
                    self?.restyle()
                }
            }
            let sizeSeg = segments(Self.sizes, settings.textSize, id: "Text size") { $0.textSize = $1 }
            addGroup(title: "Reading", rows: [
                SettingsFlatRow(title: "Font", note: "Typeface used across messages and pages.", control: fontButton),
                SettingsFlatRow(title: "Text size", note: "Scales type and reading column width together.", control: sizeSeg),
            ], isFirst: true)

        case .shortcuts:
            for (groupIndex, group) in CatWords.shortcutGroups.enumerated() {
                entries.append(.spacer(groupIndex == 0 ? Opal.Space.block : PageShell.sectionGap))
                let header = PageSectionHeader(title: group.title)
                columnView.addSubview(header)
                entries.append(.sectionHeader(header))
                for (rowIndex, shortcut) in group.rows.enumerated() {
                    let row = SettingsShortcutRow(does: shortcut.does, keys: shortcut.keys)
                    row.showsDivider = rowIndex < group.rows.count - 1
                    columnView.addSubview(row)
                    entries.append(.shortcut(row))
                }
            }

        case .models:
            let quickField = modelField(settings.quickModel, id: "Front door model") { $0.quickModel = SettingsPanel.model($1, fallback: $0.quickModel) }
            let quickMode = popup(Self.modes, settings.quickMode, id: "Front door mode") { $0.quickMode = $1 }
            addGroup(title: "Front door", rows: [
                SettingsFlatRow(title: "Model", note: "Answers you, and passes real work on. It has to be a Claude model.", control: quickField, stacked: true),
                SettingsFlatRow(title: "Mode", control: quickMode),
            ], isFirst: true)

            let frontierField = modelField(settings.frontierModel, id: "Frontier model") { $0.frontierModel = SettingsPanel.model($1, fallback: $0.frontierModel) }
            let frontierMode = popup(Self.modes, settings.frontierMode, id: "Frontier mode") { $0.frontierMode = $1 }
            addGroup(title: "Frontier", rows: [
                SettingsFlatRow(title: "Model", note: "Does the real work you hand off.", control: frontierField, stacked: true),
                SettingsFlatRow(title: "Mode", control: frontierMode),
            ], isFirst: false)

            let summaryField = modelField(settings.summaryModel, id: "Summary model") { $0.summaryModel = SettingsPanel.model($1, fallback: $0.summaryModel) }
            addGroup(title: "Summaries", rows: [
                SettingsFlatRow(title: "Model", note: "Sums up each session's report when it ends.", control: summaryField, stacked: true),
            ], isFirst: false)

        case .privacy:
            var lockdownRows: [SettingsFlatRow] = []
            if let lockdown = settings.lockdown {
                let note = kittens.first { $0.id == lockdown.kitten }.map { "Active for \($0.name). Only that kitten's work runs in focus." }
                let offButton = actionButton("Turn Off Lockdown", style: .outlined, id: "Turn Off Lockdown") { [weak self] in
                    self?.onLockdownOff?()
                }
                lockdownRows.append(SettingsFlatRow(title: "Lockdown", note: note ?? "\(CatWords.lockdownHoldsEverything), since I don't know its kitten.", control: offButton))
            } else if !kittens.isEmpty {
                let pickButton = menuButton("Off", id: "Lockdown") { [weak self] anchor in
                    guard let self else { return }
                    let entries: [OpalMenu.Entry] = self.kittens.map { kitten in
                        .action(.init(title: kitten.name, run: { [weak self] in self?.onLockdown?(kitten) }))
                    }
                    self.presentMenu(entries, from: anchor)
                }
                lockdownRows.append(SettingsFlatRow(title: "Lockdown", note: "Focus the whole app on a single kitten until turned off.", control: pickButton))
            } else {
                lockdownRows.append(SettingsFlatRow(title: "Lockdown", note: "Focus the whole app on a single kitten until turned off.", valueText: "Off"))
            }
            addGroup(title: "Focus", rows: lockdownRows, isFirst: true)

            let appsField = field(settings.privateApps.joined(separator: ", "), placeholder: "Bundle IDs, comma separated", lines: 4, id: "Private apps") {
                $0.privateApps = Self.list($1)
            }
            addGroup(title: "Screen privacy", rows: [
                SettingsFlatRow(title: "Private apps", note: "Nothing is captured while one of these apps is in front. A \(Settings.everyApp) keeps every app private.", control: appsField, stacked: true),
            ], isFirst: false)

        case .phone:
            let phoneToggle = toggle("\(CatWords.appName) on my phone", settings.phone, id: "Phone") { [weak self] on in
                self?.edit { $0.phone = on }
                self?.restyle()
            }
            var phoneRows = [
                SettingsFlatRow(title: "\(CatWords.appName) on my phone", note: "In your phone's browser, over Tailscale.", control: phoneToggle),
            ]
            if settings.phone {
                let pairButton = actionButton("Pair…", style: .outlined, id: "Pair a phone") { [weak self] in
                    self?.onPairPhone?()
                }
                phoneRows.append(SettingsFlatRow(title: "Pair a phone", note: "Scan a one-time code with its camera.", control: pairButton))
            }
            addGroup(title: "Mobile", rows: phoneRows, isFirst: true)

        case .health:
            let items = permissions ?? permissionsProvider?() ?? Self.cachedLivePermissions ?? Self.livePermissions()
            let permissionRows = items.map { item -> SettingsFlatRow in
                switch item.access {
                case .granted: return SettingsFlatRow(title: item.title, note: item.note, valueText: "Granted")
                case .notAsked: return SettingsFlatRow(title: item.title, note: item.note, valueText: "Not asked yet")
                case .missing: break
                }
                let openButton = actionButton("Open Settings", style: .outlined, id: "Open \(item.title)") { [weak self] in
                    self?.onOpenPermission?(item.pane)
                }
                return SettingsFlatRow(title: item.title, note: item.note, control: openButton)
            }
            addGroup(title: "Permissions", rows: permissionRows, isFirst: true)

            let checkButton = actionButton("Check myself", style: .outlined, id: "Check myself") { [weak self] in
                self?.onCheckMyself?()
            }
            addGroup(title: "Self-check", rows: [
                SettingsFlatRow(title: "Run health check", note: "Verifies T3 Code, permissions, inbox, and kittens.", control: checkButton),
            ], isFirst: false)

        case .setup:
            let folderButton = actionButton("Open settings folder", style: .outlined, id: "Open settings folder") { [weak self] in
                self?.openFolder(Settings.directory)
            }
            let serverStatus = settings.server != nil ? "Configured via CLI" : "Not configured"
            addGroup(title: "Files & server", rows: [
                SettingsFlatRow(title: "Settings folder", note: "Opens the folder holding settings.json and your inbox.", control: folderButton),
                SettingsFlatRow(title: "Remote server", note: "Managed from the command line so the running app never overwrites it.", valueText: serverStatus),
            ], isFirst: true)

        case .about:
            let rawVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
                ?? Bundle.main.infoDictionary?["CFBundleVersion"] as? String
                ?? "Development"
            addGroup(title: CatWords.appName, rows: [
                SettingsFlatRow(title: "Version", valueText: rawVersion),
                SettingsFlatRow(title: "Design", note: "Layout and interaction language adapted from CopilotKit/OpenBot (MIT) in Opal Horizon's colours.", valueText: "Opal Horizon"),
            ], isFirst: true)
        }
    }

    private static var cachedLivePermissions: [SettingsPermissionItem]?

    nonisolated static func livePermissions(microphone: MicrophoneSource.Authorization = MicrophoneSource.authorization) -> [SettingsPermissionItem] {
        let microphoneNote = "Lets Shades hear hold-to-talk and dictation." + (microphone == .notAsked ? " macOS asks the first time you talk." : "")
        return [
            SettingsPermissionItem(title: "Screen Recording", note: "Lets Shades see your screen when you ask.", pane: .screenRecording, access: .init(Permissions.hasScreenRecording)),
            SettingsPermissionItem(title: "Accessibility", note: "Lets Shades read selected text and insert dictation.", pane: .accessibility, access: .init(Permissions.hasAccessibility)),
            SettingsPermissionItem(title: "Input Monitoring", note: "Lets hold-to-talk and dictation keys listen globally.", pane: .inputMonitoring, access: .init(CGPreflightListenEventAccess())),
            SettingsPermissionItem(title: "Microphone", note: microphoneNote, pane: .microphone, access: .init(microphone)),
        ]
    }

    static func refreshLivePermissions(completion: @escaping @MainActor ([SettingsPermissionItem]) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let items = Self.livePermissions()
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    Self.cachedLivePermissions = items
                    completion(items)
                }
            }
        }
    }

    private func presentMenu(_ entries: [OpalMenu.Entry], from anchor: NSView) {
        if let activeMenu {
            activeMenu.dismiss()
            return
        }
        let menu = OpalMenuView(entries, density: .dropdown)
        menu.onDismiss = { [weak self] in self?.activeMenu = nil }
        activeMenu = menu
        menu.present(from: anchor, in: menuHost ?? window?.contentView)
    }

    private func popup<T: Equatable>(_ choices: [(String, T)], _ selected: T, id: String, onPick: @escaping (inout Settings, T) -> Void) -> QuietButton {
        let selectedTitle = choices.first { $0.1 == selected }?.0 ?? choices.first?.0 ?? ""
        let button = menuButton(selectedTitle, id: id) { [weak self] anchor in
            guard let self else { return }
            let entries: [OpalMenu.Entry] = choices.map { title, value in
                .action(.init(title: title, isChecked: value == selected, run: { [weak self] in
                    self?.edit { onPick(&$0, value) }
                    self?.restyle()
                }))
            }
            self.presentMenu(entries, from: anchor)
        }
        return button
    }

    private func menuButton(_ title: String, id: String, onPress: @escaping (NSView) -> Void) -> QuietButton {
        let button = QuietButton(title, style: .outlined, size: .small)
        button.showsChevrons = true
        button.setAccessibilityRole(.popUpButton)
        button.setAccessibilityIdentifier(id)
        button.setAccessibilityLabel(id)
        button.setAccessibilityValue(title)
        button.onPress = { [weak button] in
            guard let button else { return }
            onPress(button)
        }
        return button
    }

    private func actionButton(_ title: String, style: QuietButton.Style, id: String, onPress: @escaping () -> Void) -> QuietButton {
        let button = QuietButton(title, style: style, size: .small, onPress: onPress)
        button.setAccessibilityIdentifier(id)
        button.setAccessibilityLabel(id)
        return button
    }

    private func segments<T: Equatable>(_ choices: [(String, T)], _ selected: T, id: String, onPick: @escaping (inout Settings, T) -> Void) -> QuietSegments {
        let control = QuietSegments(choices.map(\.0), selected: choices.firstIndex { $0.1 == selected } ?? 0)
        control.setAccessibilityIdentifier(id)
        control.setAccessibilityLabel(id)
        control.onPick = { [weak self] index in
            self?.edit { onPick(&$0, choices[index].1) }
            self?.restyle()
        }
        return control
    }

    private func toggle(_ title: String, _ on: Bool, id: String, onToggle: @escaping (Bool) -> Void) -> QuietSwitch {
        let control = QuietSwitch()
        control.title = title
        control.isOn = on
        control.setAccessibilityIdentifier(id)
        control.onChange = onToggle
        return control
    }

    private func modelField(_ model: ModelChoice, id: String, onEnd: @escaping (inout Settings, String) -> Void) -> OpalField {
        field("\(model.provider) / \(model.model) / \(model.effort)", placeholder: "provider / model / effort", id: id, onEnd: onEnd)
    }

    private func field(_ value: String, placeholder: String, lines: Int = 1, id: String, onEnd: @escaping (inout Settings, String) -> Void) -> OpalField {
        let field = OpalField(value, placeholder: placeholder)
        field.setAccessibilityIdentifier(id)
        field.setAccessibilityLabel(id)
        if lines > 1 {
            field.usesSingleLineMode = false
            field.lineBreakMode = .byWordWrapping
            field.cell?.wraps = true
            field.cell?.isScrollable = false
            field.setFrameSize(NSSize(width: PageShell.maxContentWidth, height: TypeRole.body.line * CGFloat(lines) + Opal.Space.large))
        } else {
            field.usesSingleLineMode = true
            field.lineBreakMode = .byTruncatingTail
            field.cell?.isScrollable = true
            field.setFrameSize(NSSize(width: PageShell.maxContentWidth, height: TypeRole.body.line + Opal.Space.medium))
        }
        field.cell?.sendsActionOnEndEditing = true
        let handler = InWindowSettingsHandler { [weak self, weak field] in
            guard let text = field?.stringValue else { return }
            self?.edit { onEnd(&$0, text) }
        }
        handlers.append(handler)
        field.target = handler
        field.action = #selector(InWindowSettingsHandler.fire)
        return field
    }

    private static func list(_ text: String) -> [String] {
        text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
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
        var y = showsSidebarButton ? Opal.Space.block : PageShell.topPadding
        for entry in entries {
            switch entry {
            case .title(let view):
                let h = view.naturalHeight(width: col.width)
                view.frame = NSRect(x: 0, y: y, width: col.width, height: h)
                y += h
            case .sectionHeader(let view):
                let h = view.naturalHeight
                view.frame = NSRect(x: 0, y: y, width: col.width, height: h)
                y += h
            case .row(let view):
                let h = view.naturalHeight(width: col.width)
                view.frame = NSRect(x: 0, y: y, width: col.width, height: h)
                y += h
            case .shortcut(let view):
                let h = SettingsShortcutRow.height
                view.frame = NSRect(x: 0, y: y, width: col.width, height: h)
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

@MainActor
final class InWindowSettingsController {
    let sidebar = SettingsSidebarView()
    let page = SettingsPageView()

    var onClose: (() -> Void)?
    private(set) var section: SettingsSection = .general
    private(set) var form: SettingsForm?
    private(set) var kittens: [Kitten] = []

    init() {
        sidebar.onBack = { [weak self] in self?.onClose?() }
        sidebar.onSelect = { [weak self] section in
            self?.select(section)
        }
    }

    func show(_ form: SettingsForm, section: SettingsSection? = nil, kittens: [Kitten] = []) {
        self.form = form
        if !kittens.isEmpty { self.kittens = kittens }
        if let section { self.section = section }
        sidebar.select(self.section)
        page.show(form, section: self.section, kittens: self.kittens)
        refreshPermissions()
    }

    func update(_ form: SettingsForm, kittens: [Kitten] = []) {
        self.form = form
        if !kittens.isEmpty { self.kittens = kittens }
        page.update(form, kittens: self.kittens)
        refreshPermissions()
    }

    func select(_ section: SettingsSection) {
        self.section = section
        sidebar.select(section)
        if let form {
            page.show(form, section: section, kittens: kittens)
        }
        if section == .health { refreshPermissions() }
    }

    func refreshPermissions() {
        if let provider = page.permissionsProvider { return showPermissions(provider()) }
        SettingsPageView.refreshLivePermissions { [weak self] in self?.showPermissions($0) }
    }

    private func showPermissions(_ items: [SettingsPermissionItem]) {
        sidebar.setIssueCount(items.filter { $0.access == .missing }.count, for: .health)
        guard section == .health, let form else { return }
        page.update(form, kittens: kittens, cachedPermissions: items)
    }

    func restyle() {
        sidebar.restyle()
        page.restyle()
    }
}
