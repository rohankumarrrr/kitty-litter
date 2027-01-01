import AppKit
@testable import Shades
import ShadesContext
import ShadesCore
import ShadesVoice
import TestSupport
import XCTest

@MainActor
final class CommandMenuAndSettingsTests: XCTestCase {
    private let steve = Kitten(name: "Steve Pawsniak", role: "Website", covers: "Your site", folder: "/k/steve", usesInbox: true)
    private let clawde = Kitten(name: "Clawde", role: "Code", covers: "Your apps", folder: "/k/clawde", usesInbox: true)
    private let now = Date(timeIntervalSince1970: 1_795_000_000)

    private final class KeyWindow: ChannelsMainWindow {
        override var isKeyWindow: Bool { true }
    }

    private func host(_ view: ChannelsView, size: NSSize = ChannelsWindow.size) -> KeyWindow {
        view.frame = NSRect(origin: .zero, size: size)
        let window = KeyWindow()
        window.contentView = view
        window.setContentSize(size)
        window.isReleasedWhenClosed = false
        view.layoutSubtreeIfNeeded()
        return window
    }

    private func makeBook() -> ChannelBook {
        var threads: [AgentThread] = []
        var transcripts: [String: [Exchange]] = [:]
        for index in 1...7 {
            let isClawde = index % 2 == 0
            let thread = AgentThread(
                id: "t\(index)",
                title: "Topic \(index)",
                projectTitle: isClawde ? "Clawde" : "Steve",
                status: .completed,
                model: "m",
                updatedAt: now.addingTimeInterval(TimeInterval(index * 60)),
                projectPath: isClawde ? clawde.folder : steve.folder
            )
            threads.append(thread)
            let ask = thread.id == "t4" ? "Check the quarterly invoice numbers" : "Work on \(thread.title)"
            transcripts[thread.id] = [Exchange(
                id: "e-\(thread.id)",
                asker: .you,
                askedAt: thread.updatedAt,
                ask: ask,
                reply: "All done for \(thread.title).",
                repliedAt: thread.updatedAt.addingTimeInterval(5)
            )]
        }
        return ChannelBook.build(
            kittens: [steve, clawde],
            threads: threads,
            transcripts: transcripts,
            isReading: false,
            unreadable: 0,
            cantReachT3: false
        )
    }

    private func allSubviews(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap(allSubviews(of:))
    }

    func testUnifiedCommandMenuGeometryGroupsWrapAroundAndNarrowSheetDismissal() throws {
        let view = ChannelsView()
        let window = host(view, size: NSSize(width: 1120, height: 800))
        var asked: [String] = []
        var openedSettings = 0
        view.onAction = { if case .find(let words) = $0 { asked.append(words) } }
        view.onSettings = { openedSettings += 1 }
        view.show(makeBook())

        XCTAssertTrue(view.perform(.jump))
        XCTAssertFalse(view.jumpBox.isHidden)
        XCTAssertEqual(view.jumpBox.alphaValue, 1, "instant open with zero fade")
        XCTAssertEqual(view.jumpBox.card.width, JumpBoxView.maxWidth, accuracy: 1, "576pt width")
        XCTAssertEqual(view.jumpBox.card.minY, floor(800 * 0.12), accuracy: 1, "12% from top")
        XCTAssertLessThanOrEqual(view.jumpBox.card.height, floor(800 * 0.76) + 1, "max 76% height")

        XCTAssertEqual(view.jumpBox.items.filter { $0.group == .places }.map(\.title), ["New thread", "Activity", "Threads", "Settings"])
        XCTAssertEqual(view.jumpBox.items.filter { $0.group == .kittens }.map(\.title), ["Shades", "Steve Pawsniak", "Clawde"])
        XCTAssertEqual(view.jumpBox.items.filter { $0.group == .threads }.count, 5, "five newest threads before typing")
        XCTAssertEqual(view.jumpBox.items.filter { $0.group == .messages }.count, 0)

        let total = view.jumpBox.items.count
        XCTAssertEqual(view.jumpBox.highlighted, 0)
        view.jumpBox.move(by: -1)
        XCTAssertEqual(view.jumpBox.highlighted, total - 1, "up wraps around to last")
        view.jumpBox.move(by: 1)
        XCTAssertEqual(view.jumpBox.highlighted, 0, "down wraps around to first")
        view.jumpBox.jumpToEdge(first: false)
        XCTAssertEqual(view.jumpBox.highlighted, total - 1, "End jumps to last")
        view.jumpBox.jumpToEdge(first: true)
        XCTAssertEqual(view.jumpBox.highlighted, 0, "Home jumps to first")

        view.jumpBox.query = "q"
        XCTAssertFalse(view.jumpBox.isPendingServerSearch, "1 character does not schedule server search")
        XCTAssertEqual(asked, [])
        XCTAssertEqual(view.jumpBox.items.filter { $0.group == .messages }.count, 0)

        view.jumpBox.query = "quarterly"
        XCTAssertTrue(view.jumpBox.isPendingServerSearch)
        XCTAssertEqual(view.jumpBox.items.filter { $0.group == .messages }.map(\.found?.message.id), ["e-t4:ask"])
        runMainLoop { !asked.isEmpty }
        XCTAssertEqual(asked, ["quarterly"], "250ms debounce fires once")

        view.jumpBox.query = "settings"
        let settingsIndex = try XCTUnwrap(view.jumpBox.items.firstIndex { $0.action == .settings })
        view.jumpBox.move(by: settingsIndex)
        view.jumpBox.open()
        XCTAssertTrue(view.jumpBox.isHidden)
        XCTAssertEqual(openedSettings, 1)

        window.setContentSize(NSSize(width: 720, height: 700))
        view.layoutSubtreeIfNeeded()
        view.setSheetOpen(true)
        XCTAssertTrue(view.isSheetOpen)
        XCTAssertTrue(view.perform(.search))
        XCTAssertFalse(view.isSheetOpen, "opening command menu closes narrow sidebar sheet first")
        XCTAssertFalse(view.jumpBox.isHidden)
    }

    private func smallBook(titles: [String: String] = ["old": "Older", "new": "Newer"], kitten: String = "Steve Pawsniak", searching: String? = nil) -> ChannelBook {
        let steve = Kitten(name: kitten, role: "Website", covers: "Your site", folder: steve.folder)
        let threads = titles.sorted { $0.key < $1.key }.map { id, title in
            AgentThread(id: id, title: title, projectTitle: "Steve", status: .completed, model: "m", updatedAt: id == "new" ? now : now.addingTimeInterval(-60), projectPath: steve.folder)
        }
        let transcripts = Dictionary(uniqueKeysWithValues: threads.map { thread in
            (thread.id, [Exchange(id: "e-\(thread.id)", asker: .you, askedAt: thread.updatedAt, ask: "Go on", reply: "Done.", repliedAt: thread.updatedAt)])
        })
        return ChannelBook.build(kittens: [steve, clawde], threads: threads, transcripts: transcripts, isReading: false, unreadable: 0, cantReachT3: false, searchingT3: searching)
    }

    func testTheCommandMenuFollowsANewNameForAnOlderThreadOrAKitten() {
        let view = ChannelsView()
        let window = host(view)
        view.show(smallBook())
        view.perform(.jump)
        func titles(_ group: JumpItem.Group) -> [String] { view.jumpBox.items.filter { $0.group == group }.map(\.title) }
        XCTAssertEqual(titles(.threads), ["Newer", "Older"])

        view.show(smallBook(titles: ["old": "Renamed", "new": "Newer"]))
        XCTAssertEqual(titles(.threads), ["Newer", "Renamed"])
        view.show(smallBook(titles: ["other": "Another", "new": "Newer"]))
        XCTAssertEqual(titles(.threads), ["Newer", "Another"], "one thread in place of another")
        view.show(smallBook(titles: ["other": "Another", "new": "Newer"], kitten: "Steven"))
        XCTAssertEqual(titles(.kittens), ["Shades", "Steven", "Clawde"])
        XCTAssertEqual(view.jumpBox.items.first { $0.group == .threads }?.detail, "Steven")
        withExtendedLifetime(window) {}
    }

    func testTheCommandMenuShowsItsFirstRowForNewWordsAndEachTimeItOpens() {
        let view = ChannelsView()
        let window = host(view, size: ChannelsWindow.minimumSize)
        view.show(makeBook())
        view.perform(.jump)
        view.layoutSubtreeIfNeeded()
        let box = view.jumpBox
        func top() -> CGFloat { box.scroll.documentVisibleRect.minY }

        box.jumpToEdge(first: false)
        XCTAssertGreaterThan(top(), 0)
        view.show(makeBook())
        XCTAssertGreaterThan(top(), 0, "an update leaves you where you are")
        box.query = "t"
        XCTAssertEqual(box.highlighted, 0)
        XCTAssertEqual(top(), 0)

        box.query = ""
        view.layoutSubtreeIfNeeded()
        box.jumpToEdge(first: false)
        XCTAssertGreaterThan(top(), 0)
        view.perform(.jump)
        view.perform(.jump)
        XCTAssertEqual(box.highlighted, 0)
        XCTAssertEqual(top(), 0)
        withExtendedLifetime(window) {}
    }

    func testTheCommandMenuStopsLookingInT3OnceYourWordsAreGone() {
        let view = ChannelsView()
        let window = host(view)
        var asked: [String] = []
        view.onAction = { if case .find(let words) = $0 { asked.append(words) } }
        view.show(smallBook())
        view.perform(.jump)
        view.jumpBox.query = "o"
        view.jumpBox.query = ""
        XCTAssertEqual(asked, [], "nothing to stop")

        view.jumpBox.query = "older"
        runMainLoop { !asked.isEmpty }
        view.jumpBox.query = "o"
        XCTAssertEqual(asked, ["older", ""])
        view.jumpBox.query = ""
        XCTAssertEqual(asked, ["older", ""], "once is enough")

        view.jumpBox.query = "newer"
        runMainLoop { asked.count == 3 }
        view.perform(.jump)
        view.show(smallBook(searching: "newer"))
        view.onAction = { [weak view] in
            guard case .find(let words) = $0 else { return }
            asked.append(words)
            view?.show(self.smallBook())
        }
        view.perform(.jump)
        XCTAssertEqual(asked, ["older", "", "newer", ""], "opening it again starts with nothing typed")
        XCTAssertFalse(view.jumpBox.saysItsLookingInT3)
        withExtendedLifetime(window) {}
    }

    func testHealthSaysWhatMacOSAllowsNowEachTimeYouComeBackToIt() {
        let window = ChannelsWindow(defaults: nil)
        window.update(makeBook())
        let settings = window.view.inWindowSettings
        var access = SettingsPermissionItem.Access.missing
        settings.page.permissionsProvider = {
            [SettingsPermissionItem(title: "Screen Recording", note: "Screen capture.", pane: .screenRecording, access: access)]
        }
        func said() -> [String?] { allSubviews(of: settings.page).compactMap { $0 as? SettingsFlatRow }.filter { $0.title == "Screen Recording" }.map(\.valueText) }
        func badge() -> Int? { settings.sidebar.rows[.health]?.badgeCount }

        window.view.openSettings(SettingsForm(settings: Settings(), channels: []))
        settings.select(.health)
        XCTAssertEqual(said(), [nil], "a button rather than a word")
        XCTAssertEqual(badge(), 1)

        access = .granted
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        XCTAssertEqual(said(), ["Granted"], "back from System Settings")
        XCTAssertEqual(badge(), 0)

        settings.select(.general)
        access = .missing
        settings.select(.health)
        XCTAssertEqual(said(), [nil])
        XCTAssertEqual(badge(), 1)
    }

    func testHealthSaysWhatTheMicrophoneIsAllowed() {
        func microphone(_ authorization: MicrophoneSource.Authorization) -> SettingsPermissionItem? {
            SettingsPageView.livePermissions(microphone: authorization).last
        }
        XCTAssertEqual(microphone(.granted)?.access, .granted)
        XCTAssertEqual(microphone(.denied)?.access, .missing)
        XCTAssertEqual(microphone(.notAsked)?.access, .notAsked)
        XCTAssertEqual(SettingsPageView.livePermissions().last, microphone(MicrophoneSource.authorization), "what macOS says, never taken for granted")

        let view = ChannelsView()
        let window = host(view)
        view.show(makeBook())
        let settings = view.inWindowSettings
        for (authorization, word, issues) in [(MicrophoneSource.Authorization.granted, "Granted", 0), (.denied, nil, 1), (.notAsked, "Not asked yet", 0)] as [(MicrophoneSource.Authorization, String?, Int)] {
            settings.page.permissionsProvider = { [microphone(authorization)].compactMap { $0 } }
            view.openSettings(SettingsForm(settings: Settings(), channels: []))
            settings.select(.health)
            let row = allSubviews(of: settings.page).compactMap { $0 as? SettingsFlatRow }.first { $0.title == "Microphone" }
            XCTAssertEqual(row?.valueText, word, "\(authorization)")
            XCTAssertEqual(allSubviews(of: settings.page).contains { $0.accessibilityIdentifier() == "Open Microphone" }, authorization == .denied, "\(authorization)")
            XCTAssertEqual(settings.sidebar.rows[.health]?.badgeCount, issues, "\(authorization)")
            view.closeSettings()
        }
        withExtendedLifetime(window) {}
    }

    func testALockdownWhoseKittenIsntKnownSaysSoInSettingsAndTurnsOff() throws {
        let view = ChannelsView()
        let window = host(view, size: NSSize(width: 1120, height: 820))
        defer { window.close() }
        view.show(makeBook())
        var turnedOff = 0
        view.inWindowSettings.page.onLockdownOff = { turnedOff += 1 }
        view.openSettings(SettingsForm(settings: Settings(lockdown: .holdingEverything), channels: [.init(id: .of(steve), title: steve.name)]))
        view.inWindowSettings.select(.privacy)
        view.layoutSubtreeIfNeeded()
        let shown = allSubviews(of: view.inWindowSettings.page)
        let notes = shown.compactMap { ($0 as? SettingsFlatRow)?.note }
        XCTAssertTrue(notes.contains { $0.contains(CatWords.lockdownHoldsEverything) }, "\(notes)")
        let off = try XCTUnwrap(shown.first { $0.accessibilityIdentifier() == "Turn Off Lockdown" } as? QuietButton)
        try Press.click(off)
        XCTAssertEqual(turnedOff, 1)
    }

    func testInWindowSettingsSwapsSidebarAppliesChangesInstantlyAndRestoresOnBackOrEscape() throws {
        defer {
            MessagesInk.textSize = .standard
            MessagesInk.fontFamily = nil
        }
        let view = ChannelsView()
        let window = host(view, size: NSSize(width: 1120, height: 820))
        let book = makeBook()
        view.show(book)
        view.select(.channel(.of(steve)))
        let sidebarWidthBefore = view.sidebarHost.frame.width

        var edited: [Settings] = []
        var dndToggles = 0
        var pairCount = 0
        var openedPanes: [Permissions.Pane] = []
        var checkCount = 0
        var openedFolders: [URL] = []
        view.inWindowSettings.page.onChange = { edited.append($0) }
        view.inWindowSettings.page.onDoNotDisturb = { dndToggles += 1 }
        view.inWindowSettings.page.onPairPhone = { pairCount += 1 }
        view.inWindowSettings.page.onOpenPermission = { openedPanes.append($0) }
        view.inWindowSettings.page.onCheckMyself = { checkCount += 1 }
        view.inWindowSettings.page.openFolder = { openedFolders.append($0) }
        view.inWindowSettings.page.permissionsProvider = {
            [
                SettingsPermissionItem(title: "Screen Recording", note: "Screen capture.", pane: .screenRecording, access: .missing),
                SettingsPermissionItem(title: "Accessibility", note: "Dictation.", pane: .accessibility, access: .granted),
            ]
        }

        let form = SettingsForm(
            settings: Settings(),
            channels: [.init(id: .shades, title: CatWords.shades), .init(id: .of(steve), title: steve.name)]
        )
        view.openSettings(form)
        view.layoutSubtreeIfNeeded()

        XCTAssertTrue(view.isSettingsOpen)
        XCTAssertTrue(view.strip.isHidden, "Settings hides section strip")
        XCTAssertEqual(view.sidebarHost.frame.width, sidebarWidthBefore, accuracy: 1, "sidebar keeps exact same width")
        XCTAssertEqual(view.inWindowSettings.sidebar.rows[.health]?.badgeCount, 1, "Health row carries missing permission count")

        let appearanceRow = try XCTUnwrap(view.inWindowSettings.sidebar.rows[.appearance])
        try Press.click(appearanceRow)
        XCTAssertEqual(view.inWindowSettings.section, .appearance)
        let fontButton = try XCTUnwrap(allSubviews(of: view.inWindowSettings.page).first { $0.accessibilityIdentifier() == "Font" } as? QuietButton)
        XCTAssertEqual(fontButton.accessibilityValue() as? String, "Avenir Next")
        let textSize = try XCTUnwrap(allSubviews(of: view.inWindowSettings.page).first { $0.accessibilityIdentifier() == "Text size" } as? QuietSegments)
        textSize.pick("Large")
        XCTAssertEqual(edited.last?.textSize, .large, "applies instantly without Save")

        let phoneRow = try XCTUnwrap(view.inWindowSettings.sidebar.rows[.phone])
        try Press.click(phoneRow)
        let phoneToggle = try XCTUnwrap(allSubviews(of: view.inWindowSettings.page).first { $0.accessibilityIdentifier() == "Phone" } as? QuietSwitch)
        try Press.click(phoneToggle)
        XCTAssertEqual(edited.last?.phone, true)
        view.layoutSubtreeIfNeeded()
        let pairButton = try XCTUnwrap(allSubviews(of: view.inWindowSettings.page).first { $0.accessibilityIdentifier() == "Pair a phone" } as? QuietButton)
        try Press.click(pairButton)
        XCTAssertEqual(pairCount, 1)

        let notificationsRow = try XCTUnwrap(view.inWindowSettings.sidebar.rows[.notifications])
        try Press.click(notificationsRow)
        let dndToggle = try XCTUnwrap(allSubviews(of: view.inWindowSettings.page).first { $0.accessibilityIdentifier() == CatWords.doNotDisturb } as? QuietSwitch)
        try Press.click(dndToggle)
        XCTAssertEqual(dndToggles, 1)

        let shortcutsRow = try XCTUnwrap(view.inWindowSettings.sidebar.rows[.shortcuts])
        try Press.click(shortcutsRow)
        let labels = allSubviews(of: view.inWindowSettings.page).compactMap { $0.accessibilityLabel() }.joined(separator: " ")
        for group in CatWords.shortcutGroups {
            for shortcut in group.rows {
                XCTAssertTrue(labels.contains(shortcut.keys), "live registry key \(shortcut.keys)")
            }
        }

        let healthRow = try XCTUnwrap(view.inWindowSettings.sidebar.rows[.health])
        try Press.click(healthRow)
        let openPerm = try XCTUnwrap(allSubviews(of: view.inWindowSettings.page).first { $0.accessibilityIdentifier() == "Open Screen Recording" } as? QuietButton)
        try Press.click(openPerm)
        XCTAssertEqual(openedPanes, [.screenRecording])
        let checkMyself = try XCTUnwrap(allSubviews(of: view.inWindowSettings.page).first { $0.accessibilityIdentifier() == "Check myself" } as? QuietButton)
        try Press.click(checkMyself)
        XCTAssertEqual(checkCount, 1)

        let setupRow = try XCTUnwrap(view.inWindowSettings.sidebar.rows[.setup])
        try Press.click(setupRow)
        let openFolderBtn = try XCTUnwrap(allSubviews(of: view.inWindowSettings.page).first { $0.accessibilityIdentifier() == "Open settings folder" } as? QuietButton)
        try Press.click(openFolderBtn)
        XCTAssertEqual(openedFolders, [Settings.directory])

        for section in SettingsSection.allCases {
            view.inWindowSettings.select(section)
            let controls = allSubviews(of: view.inWindowSettings.page)
            XCTAssertFalse(controls.contains { $0 is NSButton || $0 is NSPopUpButton || $0 is NSSegmentedControl }, "no system AppKit controls on \(section.title)")
        }

        try Press.click(view.inWindowSettings.sidebar.backButton)
        XCTAssertFalse(view.isSettingsOpen, "Back to app restores the app")
        XCTAssertFalse(view.strip.isHidden)
        XCTAssertEqual(view.selection, .channel(.of(steve)))

        view.openSettings(form)
        XCTAssertTrue(view.isSettingsOpen)
        XCTAssertTrue(view.perform(.escape))
        XCTAssertFalse(view.isSettingsOpen, "Escape closes in-window Settings")

        window.setContentSize(NSSize(width: 720, height: 700))
        view.openSettings(form)
        view.layoutSubtreeIfNeeded()
        XCTAssertTrue(view.inWindowSettings.page.showsSidebarButton, "narrow Settings shows sidebar toggle")
        try Press.click(view.inWindowSettings.page.sidebarButton)
        XCTAssertTrue(view.isSheetOpen)
        let aboutRow = try XCTUnwrap(view.inWindowSettings.sidebar.rows[.about])
        try Press.click(aboutRow)
        XCTAssertEqual(view.inWindowSettings.section, .about)
        XCTAssertFalse(view.isSheetOpen, "picking a section closes the narrow sheet")
    }

    func testInWindowSettingsMenusBoxesSegmentsAndChannelSummaries() throws {
        defer { MessagesInk.textSize = .standard }
        let view = ChannelsView()
        let window = host(view, size: NSSize(width: 1120, height: 820))
        defer { window.close() }
        view.show(makeBook())

        var current = Settings()
        let channels = [SettingsForm.Channel(id: .shades, title: CatWords.shades), .init(id: .of(steve), title: steve.name)]
        view.inWindowSettings.page.onChange = {
            current = $0
            view.updateSettings(SettingsForm(settings: $0, channels: channels))
        }
        view.openSettings(SettingsForm(settings: current, channels: channels))
        view.layoutSubtreeIfNeeded()

        func control<T: NSView>(_ id: String, on section: SettingsSection, file: StaticString = #filePath, line: UInt = #line) throws -> T {
            view.inWindowSettings.select(section)
            view.layoutSubtreeIfNeeded()
            return try XCTUnwrap(allSubviews(of: view.inWindowSettings.page).first { $0.accessibilityIdentifier() == id } as? T, "no \(id) on \(section.title)", file: file, line: line)
        }

        let menus: [(SettingsSection, String, [String], (Settings) -> String)] = [
            (.models, "Front door mode", RuntimeMode.allCases.map { "\($0)" }, { "\($0.quickMode)" }),
            (.models, "Frontier mode", RuntimeMode.allCases.map { "\($0)" }, { "\($0.frontierMode)" }),
            (.general, "Hold to talk", HoldKey.allCases.map { "\($0)" }, { "\($0.talkKey)" }),
            (.general, "Hold to dictate", HoldKey.allCases.map { "\($0)" }, { "\($0.dictateKey)" }),
            (.notifications, "When a session finishes", FinishedNotifications.allCases.map { "\($0)" }, { "\($0.notifyFinished)" }),
        ]
        for (section, id, values, read) in menus {
            let button: QuietButton = try control(id, on: section)
            XCTAssertEqual(button.accessibilityRole(), .popUpButton, id)
            XCTAssertTrue(button.showsChevrons, id)
            XCTAssertTrue(try Press.click(button) === button, id)
            let menu = try XCTUnwrap(view.inWindowSettings.page.activeMenu, id)
            let actions = menu.entries.compactMap { entry -> OpalMenu.Action? in if case .action(let action) = entry { action } else { nil } }
            XCTAssertEqual(actions.count, values.count, id)
            let index = try XCTUnwrap(actions.firstIndex { !$0.isChecked }, id)
            menu.dismiss()
            actions[index].run?()
            XCTAssertEqual(read(current), values[index], id)
            let updated: QuietButton = try control(id, on: section)
            XCTAssertEqual(updated.accessibilityValue() as? String, actions[index].title, id)
        }

        let boxes: [(SettingsSection, String, String, (Settings) -> String)] = [
            (.models, "Front door model", "claudeAgent / claude-sonnet-5-5 / low", { "\($0.quickModel.provider) / \($0.quickModel.model) / \($0.quickModel.effort)" }),
            (.models, "Frontier model", "claudeAgent / claude-opus-5-5 / max", { "\($0.frontierModel.provider) / \($0.frontierModel.model) / \($0.frontierModel.effort)" }),
            (.models, "Summary model", "claudeAgent / claude-haiku-5-5 / low", { "\($0.summaryModel.provider) / \($0.summaryModel.model) / \($0.summaryModel.effort)" }),
            (.general, "Extra words", "Pawsniak, Clawde", { $0.vocabulary.joined(separator: ", ") }),
            (.privacy, "Private apps", "com.example.notes, com.example.mail", { $0.privateApps.joined(separator: ", ") }),
        ]
        for (section, id, typed, read) in boxes {
            let box: NSTextField = try control(id, on: section)
            XCTAssertTrue(try Press.hit(box) === box, id)
            box.stringValue = typed
            box.sendAction(box.action, to: box.target)
            XCTAssertEqual(read(current), typed, id)
        }
        let savedQuick = current.quickModel
        let quickBox: NSTextField = try control("Front door model", on: .models)
        quickBox.stringValue = "not a model"
        quickBox.sendAction(quickBox.action, to: quickBox.target)
        XCTAssertEqual(current.quickModel, savedQuick, "invalid model text keeps fallback")

        func segmentPoint(_ index: Int, in picker: QuietSegments) -> NSPoint {
            let width = (picker.bounds.width - 4) / CGFloat(picker.titles.count)
            return NSPoint(x: 2 + width * (CGFloat(index) + 0.5), y: picker.bounds.midY)
        }
        func arrowKey(_ scalar: Int, code: UInt16) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, characters: String(Character(UnicodeScalar(scalar)!)), charactersIgnoringModifiers: String(Character(UnicodeScalar(scalar)!)),
                isARepeat: false, keyCode: code
            ))
        }

        let opens: QuietSegments = try control("Open threads in", on: .general)
        try Press.click(opens, at: segmentPoint(1, in: opens))
        XCTAssertFalse(current.openInMessages)
        try (control("Open threads in", on: .general) as QuietSegments).keyDown(with: try arrowKey(NSLeftArrowFunctionKey, code: 123))
        XCTAssertTrue(current.openInMessages)

        let replies: QuietSegments = try control("Replies while it works", on: .general)
        XCTAssertEqual(replies.titles, ["Steer", "Queue"])
        try Press.click(replies, at: segmentPoint(1, in: replies))
        XCTAssertEqual(current.followUpBehavior, .queue)
        try (control("Replies while it works", on: .general) as QuietSegments).keyDown(with: try arrowKey(NSLeftArrowFunctionKey, code: 123))
        XCTAssertEqual(current.followUpBehavior, .steer)

        let sizePicker: QuietSegments = try control("Text size", on: .appearance)
        XCTAssertEqual(sizePicker.titles, ["Small", "Default", "Large", "Larger"])
        sizePicker.keyDown(with: try arrowKey(NSRightArrowFunctionKey, code: 124))
        XCTAssertEqual(current.textSize, .large)

        var notified = Settings(phone: true)
        notified.messagesFont = "Georgia"
        notified.setNotifications(ChannelNotifications(muted: true), for: "kitten:/k/steve")
        notified.setNotifications(ChannelNotifications(mac: .everything, phone: .nothing), for: "shades")
        view.updateSettings(SettingsForm(settings: notified, channels: channels))
        let steveButton: QuietButton = try control(steve.name, on: .notifications)
        let shadesButton: QuietButton = try control(CatWords.shades, on: .notifications)
        XCTAssertEqual(steveButton.accessibilityValue() as? String, CatWords.muted)
        XCTAssertEqual(shadesButton.accessibilityValue() as? String, "Mac: Everything · Phone: Nothing")
        XCTAssertTrue(try Press.hit(steveButton) === steveButton)
        XCTAssertTrue(try Press.hit(shadesButton) === shadesButton)
        let fontButton: QuietButton = try control("Font", on: .appearance)
        let appearanceIDs = allSubviews(of: view.inWindowSettings.page).map { $0.accessibilityIdentifier() }.filter { !$0.isEmpty }
        XCTAssertEqual(appearanceIDs.first, "Font", "with no theme above it, since Opal is the only look")
        XCTAssertEqual(fontButton.accessibilityValue() as? String, "Georgia")
        XCTAssertTrue(try Press.hit(fontButton) === fontButton)
    }
}
