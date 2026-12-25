import AppKit
@testable import Shades
import ShadesCore
import XCTest

@MainActor
final class SettingsTests: XCTestCase {
    private var stage: FakeStage!
    private var backend: FakeBackend!
    private var clock = Date(timeIntervalSince1970: 100_000)
    private var kittens: [Kitten] = []
    private var savedSettings: Settings?
    private var controller: AppController!
    private let steve = Kitten(name: "Steve Pawsniak", role: "Careers", covers: "jobs", folder: "/k/steve")

    override func setUp() async throws {
        stage = FakeStage(log: Log())
        backend = FakeBackend()
        var settings = Settings()
        settings.quickMode = .approvalRequired
        controller = AppController(
            dependencies: AppDependencies(
                backend: backend,
                context: FakeContext(log: Log()),
                voice: FakeVoice(),
                inserter: FakeInserter(),
                keys: FakeKeys(),
                settings: settings,
                saveSettings: { [unowned self] in self.savedSettings = $0 },
                kittens: { [unowned self] in self.kittens },
                routerFolder: { "/shades/router" },
                inbox: Inbox(since: .distantPast),
                saveInbox: { _ in }
            ),
            stage: stage,
            now: { [unowned self] in self.clock }
        )
    }

    override func tearDown() async throws {
        MessagesInk.textSize = .standard
        MessagesInk.fontFamily = nil
    }

    func testAnOlderSettingsFileOpensInMessagesAtTheUsualSize() throws {
        let old = try JSONDecoder().decode(Settings.self, from: Data(#"{"phone": true}"#.utf8))
        XCTAssertEqual(old.textSize, .standard)
        XCTAssertTrue(old.openInMessages)
        XCTAssertNil(old.messagesFont, "the system's font")
        XCTAssertEqual(old.followUpBehavior, .steer, "as T3 Code's composer does")
        XCTAssertEqual(old.notifyFinished, .off)
        XCTAssertNil(old.lockdown)
        XCTAssertNil(old.server)

        let legacyOn = try JSONDecoder().decode(Settings.self, from: Data(#"{"notifyFinished": true}"#.utf8))
        XCTAssertEqual(legacyOn.notifyFinished, .on)
        let legacyOff = try JSONDecoder().decode(Settings.self, from: Data(#"{"notifyFinished": false}"#.utf8))
        XCTAssertEqual(legacyOff.notifyFinished, .off)

        var changed = Settings()
        changed.textSize = .larger
        changed.openInMessages = false
        changed.messagesFont = "Georgia"
        changed.followUpBehavior = .queue
        changed.notifyFinished = .whenAway
        changed.lockdown = Lockdown(kitten: "/k/steve", thread: "t")
        changed.server = Server(address: URL(string: "https://box.example.ts.net")!, environmentID: "e-1", signInHost: "box")
        let read = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(changed))
        XCTAssertEqual(read, changed)
    }

    func testSendingYourScreenToTheServerIsOffUntilYouTurnItOnAndSettingTheServerAgainKeepsYourChoice() throws {
        let file = try settingsFolder().appendingPathComponent("settings.json")
        XCTAssertThrowsError(try DevFlags.keepServerScreen("on", in: file), "there's no server to send it to")
        _ = try DevFlags.keepServer(["https://box.example.ts.net", "e-1", "box"], in: file)
        XCTAssertEqual(Settings.load(from: file).server?.sendsScreen, false)
        let saved = #"{"server": {"address": "https://box.example.ts.net", "environmentID": "e-1", "signInHost": "box"}}"#
        XCTAssertEqual(try JSONDecoder().decode(Settings.self, from: Data(saved.utf8)).server?.sendsScreen, false, "a server saved before this never sends it")

        XCTAssertThrowsError(try DevFlags.keepServerScreen("yes", in: file))
        _ = try DevFlags.keepServerScreen("on", in: file)
        XCTAssertEqual(Settings.load(from: file).server?.sendsScreen, true)
        _ = try DevFlags.keepServer(["https://box.example.ts.net", "e-2", "box"], in: file)
        XCTAssertEqual(Settings.load(from: file).server?.sendsScreen, true)
        _ = try DevFlags.keepServerScreen("off", in: file)
        XCTAssertEqual(Settings.load(from: file).server?.sendsScreen, false)
    }

    func testTheRunningAppNeverWritesBackWhatOnlyTheFlagsSet() throws {
        let file = try settingsFolder().appendingPathComponent("settings.json")
        _ = try DevFlags.keepServer(["https://box.example.ts.net", "e-1", "box"], in: file)
        _ = try DevFlags.keepServerScreen("on", in: file)
        var heldByTheApp = Settings.load(from: file)
        XCTAssertEqual(heldByTheApp.server?.sendsScreen, true)

        _ = try DevFlags.keepServerScreen("off", in: file)
        heldByTheApp.textSize = .larger
        try heldByTheApp.saveKeepingWhatOnlyTheFlagsSet(to: file)
        XCTAssertEqual(Settings.load(from: file).server?.sendsScreen, false, "the running app turned your screen back on")
        XCTAssertEqual(Settings.load(from: file).textSize, .larger)

        _ = try DevFlags.keepServer(["off"], in: file)
        try heldByTheApp.saveKeepingWhatOnlyTheFlagsSet(to: file)
        XCTAssertNil(Settings.load(from: file).server, "or put back a server you took out")
    }

    func testACopyThatIsntTheInstalledAppNeverTurnsYourPhonePageOnOrOff() throws {
        for isOn in [true, false] {
            let file = try settingsFolder().appendingPathComponent("settings.json")
            var saved = Settings()
            saved.phone = isOn
            try saved.save(to: file)
            var heldByACopy = Settings.load(from: file)
            heldByACopy.phone = false
            heldByACopy.textSize = .larger
            try heldByACopy.saveKeepingWhatOnlyTheFlagsSet(isInstalledApp: false, to: file)
            XCTAssertEqual(Settings.load(from: file).phone, isOn, "a copy has no phone page of its own to say this for")
            XCTAssertEqual(Settings.load(from: file).textSize, .larger, "what you changed there is kept")

            var heldByTheApp = Settings.load(from: file)
            heldByTheApp.phone = !isOn
            try heldByTheApp.saveKeepingWhatOnlyTheFlagsSet(to: file)
            XCTAssertEqual(Settings.load(from: file).phone, !isOn, "and the installed app still turns it on and off")
        }
    }

    func testLockdownSetByItsFlagIsForThatRunOnlyAndOneYouPickIsKept() throws {
        let flag = Lockdown(kitten: "steve")
        for already in [nil, Lockdown(kitten: "cali")] {
            let file = try settingsFolder().appendingPathComponent("settings.json")
            try Settings(lockdown: already).save(to: file)
            var running = Settings.load(from: file)
            running.lockdown = Lockdown(kitten: "steve", thread: "t")
            running.textSize = .larger
            try running.saveKeepingWhatOnlyTheFlagsSet(lockdownForThisRun: flag, to: file)
            XCTAssertEqual(Settings.load(from: file).lockdown, already, "what the flag set isn't kept")
            XCTAssertEqual(Settings.load(from: file).textSize, .larger, "what you changed is")

            running.lockdown = Lockdown(kitten: "penny")
            try running.saveKeepingWhatOnlyTheFlagsSet(lockdownForThisRun: flag, to: file)
            XCTAssertEqual(Settings.load(from: file).lockdown, Lockdown(kitten: "penny"))
            running.lockdown = nil
            try running.saveKeepingWhatOnlyTheFlagsSet(lockdownForThisRun: flag, to: file)
            XCTAssertNil(Settings.load(from: file).lockdown, "and turning it off is yours too")
        }
        let none = try settingsFolder().appendingPathComponent("settings.json")
        try Settings(lockdown: flag).saveKeepingWhatOnlyTheFlagsSet(lockdownForThisRun: flag, to: none)
        XCTAssertNil(Settings.load(from: none).lockdown, "nor with no settings saved yet")
    }

    func testTheSyncCommandFlagKeepsItsWordsAndTurnsAwayOneThatIsntAFullPath() throws {
        let file = try settingsFolder().appendingPathComponent("settings.json")
        var before = Settings()
        before.vocabulary = ["Pawsniak"]
        try before.save(to: file)
        _ = try DevFlags.keepSyncCommand(["/usr/bin/python3", "-I", "~/sync/kitten-sync.py", "--only"], in: file)
        XCTAssertEqual(Settings.load(from: file).syncCommand, ["/usr/bin/python3", "-I", "~/sync/kitten-sync.py", "--only"])
        XCTAssertEqual(Settings.load(from: file).vocabulary, ["Pawsniak"])
        XCTAssertThrowsError(try DevFlags.keepSyncCommand(["python3", "sync.py"], in: file))
        XCTAssertThrowsError(try DevFlags.keepSyncCommand([], in: file))
        XCTAssertNotNil(Settings.load(from: file).syncCommand, "a refused one changes nothing")
        _ = try DevFlags.keepSyncCommand(["off"], in: file)
        XCTAssertNil(Settings.load(from: file).syncCommand)
    }

    func testOnlyTheFlagChangesThePrivateFolders() throws {
        let folder = try settingsFolder()
        let file = folder.appendingPathComponent("settings.json")
        XCTAssertNil(Settings().privateFolders, "nothing of yours is read until you say")
        let heldByTheApp = Settings()
        _ = try DevFlags.keepPrivateFolders([folder.path], in: file)
        XCTAssertEqual(Settings.load(from: file).privateFolders, PrivateFolders([folder.path]))
        try heldByTheApp.saveKeepingWhatOnlyTheFlagsSet(to: file)
        XCTAssertEqual(Settings.load(from: file).privateFolders, PrivateFolders([folder.path]), "the running app took it out")

        for refused in [[], ["secret"], [folder.path, "/no/such/folder"]] { XCTAssertThrowsError(try DevFlags.keepPrivateFolders(refused, in: file)) }
        XCTAssertEqual(Settings.load(from: file).privateFolders, PrivateFolders([folder.path]))
        _ = try DevFlags.keepPrivateFolders(["none"], in: file)
        XCTAssertEqual(Settings.load(from: file).privateFolders, PrivateFolders([]))
        _ = try DevFlags.keepPrivateFolders(["off"], in: file)
        XCTAssertNil(Settings.load(from: file).privateFolders)
    }

    private func savedList(in file: URL) throws -> NSObject? {
        try (JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])?["privateFolders"] as? NSObject
    }

    func testAPrivateListThatCantBeReadIsKeptAsItWasUntilYouGiveAGoodOne() throws {
        let folder = try settingsFolder()
        let file = folder.appendingPathComponent("settings.json")
        let lists = [#""/code/secret""#, #"["/code/a", 7]"#, #"["secret"]"#, #"{"folders": ["/code/a"], "on": true, "since": 1.5, "by": null}"#, "false"]
        for list in lists {
            let wanted = try JSONSerialization.jsonObject(with: Data(list.utf8), options: .fragmentsAllowed) as? NSObject
            try Data(#"{"phone": true, "privateFolders": \#(list)}"#.utf8).write(to: file)
            let read = Settings.load(from: file)
            XCTAssertTrue(read.phone)
            XCTAssertNotNil(read.privateFolders, "\(list) isn't the same as no list")
            XCTAssertNil(read.privateFolders?.folders, list)

            Settings.saveModelsMovedToNewDefaults(in: file)
            XCTAssertEqual(try savedList(in: file), wanted, "moving models over at launch")
            try Settings().saveKeepingWhatOnlyTheFlagsSet(to: file)
            XCTAssertEqual(try savedList(in: file), wanted, "the running app")
            _ = try DevFlags.keepSyncCommand(["off"], in: file)
            XCTAssertEqual(try savedList(in: file), wanted, "another flag")
            try Settings.load(from: file).save(to: file)
            XCTAssertEqual(Settings.load(from: file), Settings.load(from: file))
            XCTAssertNil(Settings.load(from: file).privateFolders?.folders)
        }
        _ = try DevFlags.keepPrivateFolders([folder.path], in: file)
        XCTAssertEqual(Settings.load(from: file).privateFolders, PrivateFolders([folder.path]))
    }

    func testSettingsThatCantBeReadHoldEveryThreadsWordsBackUntilYouGiveAList() throws {
        let file = try settingsFolder().appendingPathComponent("settings.json")
        XCTAssertNil(Settings.load(from: file).privateFolders, "none saved yet")
        for saved in ["{", "[]", "7", ""] {
            try Data(saved.utf8).write(to: file)
            XCTAssertEqual(Settings.load(from: file).privateFolders, .unreadable, saved)
            try Settings().saveKeepingWhatOnlyTheFlagsSet(to: file)
            XCTAssertNotNil(Settings.load(from: file).privateFolders, "\(saved): saving over it never turns it into no list")
            XCTAssertNil(Settings.load(from: file).privateFolders?.folders, saved)
        }
        for (saved, folders) in [(#"{"phone": 7, "privateFolders": ["/code/a"]}"#, ["/code/a"]), (#"{"phone": 7}"#, nil)] {
            try Data(saved.utf8).write(to: file)
            XCTAssertEqual(Settings.load(from: file).privateFolders?.folders, folders, "\(saved): another setting never spoils the list")
        }
    }

    func testAServerThatCantBeReadLeavesTheRestOfTheSettingsAsTheyWere() throws {
        let saved = #"{"phone": true, "server": {"address": "not an address", "environmentID": 7}}"#
        let read = try JSONDecoder().decode(Settings.self, from: Data(saved.utf8))
        XCTAssertNil(read.server)
        XCTAssertTrue(read.phone)

        let whole = #"{"server": {"address": "https://box.example.ts.net", "environmentID": "e-1", "signInHost": "box"}}"#
        XCTAssertEqual(
            try JSONDecoder().decode(Settings.self, from: Data(whole.utf8)).server,
            Server(address: URL(string: "https://box.example.ts.net")!, environmentID: "e-1", signInHost: "box")
        )
    }

    func testTheServerFlagSavesItBesideEverythingElseAndTurnsAwayOneItWouldntSignInTo() throws {
        let file = try settingsFolder().appendingPathComponent("settings.json")
        var before = Settings()
        before.vocabulary = ["Pawsniak"]
        try before.save(to: file)

        _ = try DevFlags.keepServer(["https://box.example.ts.net", "e-1", "box"], in: file)
        var kept = Settings.load(from: file)
        XCTAssertEqual(kept.server, Server(address: URL(string: "https://box.example.ts.net")!, environmentID: "e-1", signInHost: "box"))
        XCTAssertEqual(kept.vocabulary, ["Pawsniak"])

        for refused in [["http://box.example.ts.net", "e-1", "box"], ["https://box.example.ts.net", "e-1", "-oProxyCommand=x"], ["https://box.example.ts.net", "e-1"], []] {
            XCTAssertThrowsError(try DevFlags.keepServer(refused, in: file), "\(refused)")
        }
        XCTAssertEqual(Settings.load(from: file), kept, "a refused one changes nothing")

        _ = try DevFlags.keepServer(["off"], in: file)
        kept = Settings.load(from: file)
        XCTAssertNil(kept.server)
        XCTAssertEqual(kept.vocabulary, ["Pawsniak"])

        try Data("not json".utf8).write(to: file)
        XCTAssertThrowsError(try DevFlags.keepServer(["https://box.example.ts.net", "e-1", "box"], in: file))
        XCTAssertEqual(try Data(contentsOf: file), Data("not json".utf8), "a file it can't read is left for you to fix")
    }

    private func settingsFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func saved(in file: URL) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
    }

    func testAFreshInstallStartsKittensWithFullAccess() throws {
        let folder = try settingsFolder()
        Settings.moveKittensToFullAccessOnce(in: folder)
        XCTAssertEqual(Settings.load(from: folder.appendingPathComponent("settings.json")).frontierMode, .fullAccess)
        XCTAssertEqual(Settings().quickMode, .auto, "the cat's own answers keep theirs")
    }

    func testAFileSavedBeforeKittensHadFullAccessMovesToItOnceAndAModePickedAfterwardsStays() throws {
        let folder = try settingsFolder()
        let file = folder.appendingPathComponent("settings.json")
        try Data(#"{"frontierMode":"auto","quickMode":"auto","vocabulary":["Pawsniak"]}"#.utf8).write(to: file)
        Settings.moveKittensToFullAccessOnce(in: folder)
        let moved = try saved(in: file)
        XCTAssertEqual(moved["frontierMode"] as? String, "full-access", "written at launch, so the file says so before anything changes")
        XCTAssertEqual(moved["quickMode"] as? String, "auto")
        XCTAssertEqual(moved["vocabulary"] as? [String], ["Pawsniak"])

        var picked = Settings.load(from: file)
        picked.frontierMode = .auto
        try picked.save(to: file)
        Settings.moveKittensToFullAccessOnce(in: folder)
        XCTAssertEqual(Settings.load(from: file).frontierMode, .auto)
    }

    func testARollbackToAnOlderCopyCantMakeTheMoveHappenAgain() throws {
        let folder = try settingsFolder()
        let file = folder.appendingPathComponent("settings.json")
        try Data(#"{"frontierMode":"approval-required"}"#.utf8).write(to: file)
        Settings.moveKittensToFullAccessOnce(in: folder)
        XCTAssertEqual(Settings.load(from: file).frontierMode, .approvalRequired, "a stricter pick stays")

        try Data(#"{"frontierMode":"auto"}"#.utf8).write(to: file)
        Settings.moveKittensToFullAccessOnce(in: folder)
        XCTAssertEqual(Settings.load(from: file).frontierMode, .auto, "Auto picked in an older copy after a rollback stays, since the move already happened")
    }

    func testAFileThatCantBeReadIsLeftForYouToFixAndMovedOnceItCanBe() throws {
        let folder = try settingsFolder()
        let file = folder.appendingPathComponent("settings.json")
        let broken = Data(#"{"frontierMode": "#.utf8)
        try broken.write(to: file)
        Settings.moveKittensToFullAccessOnce(in: folder)
        XCTAssertEqual(try Data(contentsOf: file), broken)

        try Data(#"{"frontierMode":"auto"}"#.utf8).write(to: file)
        Settings.moveKittensToFullAccessOnce(in: folder)
        XCTAssertEqual(Settings.load(from: file).frontierMode, .fullAccess)
    }

    func testItListsTheCatAndEachKittenByNameWithWhatEachTellsYou() {
        kittens = [steve, Kitten(name: "Cali", role: "Scheduling", covers: "", folder: "/k/cali", planned: true)]
        controller.settingsPressed(overMessages: true)
        let shown = stage.settingsShown.last
        XCTAssertEqual(shown?.overMessages, true)
        XCTAssertEqual(shown?.form.channels.map(\.title), ["Shades", "Steve Pawsniak"], "as the sidebar lists them, with no #general and no kitten that's only planned")
        XCTAssertEqual(shown?.form.channels.map(\.id), [.shades, .of(steve)])
    }

    func testAChangeMadeElsewhereShowsInSettingsAndItsOwnChangesCantUndoIt() {
        kittens = [steve]
        controller.settingsPressed()
        let opened = stage.settingsShown.last!.form.settings

        controller.messagesAction(.notifications(.of(steve), ChannelNotifications(muted: true)))
        controller.doNotDisturbPressed()
        controller.lockdownPicked(steve)
        XCTAssertEqual(stage.settingsForms.last?.settings.notifications(for: "kitten:/k/steve"), ChannelNotifications(muted: true))
        XCTAssertEqual(stage.settingsForms.last?.settings.doNotDisturb, true)

        var edited = opened
        edited.vocabulary = ["Pawsniak"]
        controller.settingsEdited(edited)
        XCTAssertEqual(controller.settings.vocabulary, ["Pawsniak"])
        XCTAssertEqual(controller.settings.notifications(for: "kitten:/k/steve"), ChannelNotifications(muted: true), "still muted")
        XCTAssertTrue(controller.settings.doNotDisturb)
        XCTAssertEqual(controller.settings.lockdown?.kitten, steve.id, "still on")
        XCTAssertEqual(savedSettings?.vocabulary, ["Pawsniak"])
    }

    func testTextSizeGoesToMessages() {
        var larger = controller.settings
        larger.textSize = .larger
        controller.settingsEdited(larger)
        XCTAssertEqual(stage.textSizes, [.larger])
        controller.settingsEdited(larger)
        XCTAssertEqual(stage.textSizes, [.larger], "only when it changes")
    }

    func testWithOpenSetToT3OpenGoesThereEvenForAThreadMessagesShows() async {
        kittens = [steve]
        let steves = AgentThread(id: "s", title: "Tidy the site", projectTitle: "Steve", status: .completed, model: "m", updatedAt: clock, projectPath: "/k/steve")
        controller.threadsChanged([steves])
        XCTAssertTrue(controller.opensInMessages("s"))

        var t3 = controller.settings
        t3.openInMessages = false
        controller.settingsEdited(t3)
        XCTAssertFalse(controller.opensInMessages("s"), "the bubble says Open in T3")
        controller.bubbleAction(.show(threadID: "s"))
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(backend.opened, ["s"])
        XCTAssertTrue(stage.selections.isEmpty, "and Messages stays shut")
    }

    private func panel(_ settings: Settings = Settings()) -> (SettingsPanel, () -> [Settings]) {
        let panel = SettingsPanel()
        var changes: [Settings] = []
        panel.onChange = { changes.append($0) }
        let form = SettingsForm(settings: settings, channels: [.init(id: .shades, title: "Shades"), .init(id: .of(steve), title: "Steve Pawsniak")])
        panel.show(form, near: NSPoint(x: 900, y: 800))
        addTeardownBlock { panel.hide() }
        return (panel, { changes })
    }

    private func controls(in panel: SettingsPanel) -> [NSView] {
        func all(_ view: NSView) -> [NSView] { view.subviews + view.subviews.flatMap(all) }
        return panel.panel.contentView.map(all) ?? []
    }

    private func control<T: NSView>(_ name: String, in panel: SettingsPanel) -> T? {
        controls(in: panel).first { $0.accessibilityIdentifier() == name || ($0 as? QuietSwitch)?.title == name } as? T
    }

    func testPickingATextSizeTakesAtOnce() throws {
        let (panel, changes) = panel()
        panel.select(.messages)
        let size: QuietSegments = try XCTUnwrap(control("Text size", in: panel), "a handful of close choices side by side")
        XCTAssertEqual(size.titles, ["Small", "Default", "Large", "Larger"])
        size.pick("Larger")
        XCTAssertEqual(changes().map(\.textSize), [.larger])
        XCTAssertTrue(panel.isVisible, "with nothing to save")
        XCTAssertEqual(size.accessibilityValue() as? String, "Larger", "VoiceOver hears what's picked")

        let opens: QuietSegments = try XCTUnwrap(control("Open threads in", in: panel))
        opens.pick("T3")
        XCTAssertEqual(changes().last?.openInMessages, false)

        let replies: QuietSegments = try XCTUnwrap(control("Replies while it works", in: panel))
        XCTAssertEqual(replies.titles, ["Steer", "Queue"])
        replies.pick("Queue")
        XCTAssertEqual(changes().last?.followUpBehavior, .queue)
    }

    func testTurningThePhoneOnOffersToPairOneAtOnce() throws {
        let (panel, changes) = panel()
        panel.select(.messages)
        let phone: QuietSwitch = try XCTUnwrap(control("Phone", in: panel))
        phone.toggle()
        XCTAssertEqual(changes().last?.phone, true)
        let pair = controls(in: panel).compactMap { $0 as? QuietButton }.first { $0.accessibilityLabel() == "Pair a phone" }
        XCTAssertNotNil(pair, "without turning to another page and back")
    }

    func testTheArrowKeysMoveAlongASegmentedControl() throws {
        let (panel, changes) = panel()
        panel.select(.messages)
        let size: QuietSegments = try XCTUnwrap(control("Text size", in: panel))
        let right = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: panel.panel.windowNumber,
            context: nil, characters: "\u{F703}", charactersIgnoringModifiers: "\u{F703}", isARepeat: false, keyCode: 124
        ))
        size.keyDown(with: right)
        XCTAssertEqual(changes().map(\.textSize), [.large])
    }

    func testEveryChoiceFromAMenuIsAQuietButtonWithAPopUpsChevrons() {
        let (panel, _) = panel()
        var menus: [String] = []
        for page in SettingsPanel.Page.allCases {
            panel.select(page)
            XCTAssertFalse(controls(in: panel).contains { $0 is NSPopUpButton || $0 is NSSegmentedControl || $0 is NSButton }, "nothing of the system's on \(page.title)")
            menus += controls(in: panel).filter { $0.accessibilityRole() == .popUpButton }.map { view in
                XCTAssertEqual((view as? QuietButton)?.showsChevrons, true, "\(view.accessibilityIdentifier()) on \(page.title)")
                return "\(view.accessibilityLabel() ?? ""): \(view.accessibilityValue() as? String ?? "")"
            }
        }
        XCTAssertEqual(menus, [
            "Front door mode: Auto", "Frontier mode: Full access", "Hold to talk: Right Option", "Hold to dictate: fn",
            "When a session finishes: Off", "Shades: Everything", "Steve Pawsniak: Everything", "Font: Avenir Next",
        ])
    }

    func testPagesAreUnderlinedTabsThatTurnThePage() throws {
        let (panel, _) = panel()
        let tabs = controls(in: panel).compactMap { $0 as? SettingsTab }
        XCTAssertEqual(tabs.map(\.title), SettingsPanel.Page.allCases.map(\.title), "his pick: underlined words, never pills")
        XCTAssertEqual(tabs.filter(\.isOpen).map(\.title), ["Agents"])
        XCTAssertTrue(try XCTUnwrap(tabs.first { $0.title == "Privacy" }).accessibilityPerformPress())
        XCTAssertEqual(panel.page, .privacy)
        XCTAssertEqual(controls(in: panel).compactMap { $0 as? SettingsTab }.filter(\.isOpen).map(\.title), ["Privacy"])
    }

    func testDoneIsOnTheRightAndTheFolderOnTheLeft() throws {
        let (panel, _) = panel()
        let root = try XCTUnwrap(panel.panel.contentView)
        root.layoutSubtreeIfNeeded()
        let buttons = controls(in: panel).compactMap { $0 as? QuietButton }
        let done = try XCTUnwrap(buttons.first { $0.accessibilityLabel() == "Done" })
        let folder = try XCTUnwrap(buttons.first { $0.accessibilityLabel() == "Open settings folder" })
        let (doneFrame, folderFrame) = (done.convert(done.bounds, to: root), folder.convert(folder.bounds, to: root))
        XCTAssertEqual(doneFrame.maxX, root.bounds.maxX - 24, accuracy: 1, "where macOS puts the button that finishes")
        XCTAssertLessThan(folderFrame.maxX, doneFrame.minX)
        XCTAssertEqual(done.style, .filled, "the one primary")
    }

    func testCommandWClosesSettingsAsItDoesAnyWindow() throws {
        let (panel, _) = panel()
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: panel.panel.windowNumber,
            context: nil, characters: "w", charactersIgnoringModifiers: "w", isARepeat: false, keyCode: 13
        ))
        XCTAssertTrue(panel.panel.performKeyEquivalent(with: event))
        XCTAssertFalse(panel.isVisible)
    }

    func testSettingsWordsGrowWithTheTextSize() throws {
        let (panel, _) = panel()
        panel.select(.voice)
        func size(of words: String) throws -> CGFloat {
            let label = controls(in: panel).compactMap { $0 as? NSTextField }.first { $0.stringValue == words }
            return try XCTUnwrap(label?.attributedStringValue.attribute(.font, at: 0, effectiveRange: nil) as? NSFont).pointSize
        }
        let usual = try size(of: "Hold to talk")
        MessagesInk.textSize = .larger
        panel.select(.voice)
        XCTAssertEqual(try size(of: "Hold to talk"), usual + 4, "a setting's name is the body's size")
        let done = try XCTUnwrap(controls(in: panel).compactMap { $0 as? QuietButton }.first { $0.accessibilityLabel() == "Done" })
        XCTAssertEqual(done.frame.height, 28, "while buttons keep theirs")
    }

    func testSettingsIsOpalGlass() throws {
        let glass = Opal.raised
        let (panel, _) = panel()
        let root = try XCTUnwrap(panel.panel.contentView)
        let picture = try XCTUnwrap(ChannelImages.bitmap(of: root, scale: 1))
        let corner = try XCTUnwrap(picture.colorAt(x: 12, y: picture.pixelsHigh - 12)?.usingColorSpace(.sRGB))
        let drawn = [corner.redComponent, corner.greenComponent, corner.blueComponent].map { UInt32(($0 * 255).rounded()) }
        let want = [glass >> 16 & 0xff, glass >> 8 & 0xff, glass & 0xff]
        for (got, wanted) in zip(drawn, want) {
            XCTAssertLessThanOrEqual(abs(Int(got) - Int(wanted)), 3, "it floats, so it's Opal's glass: drew \(drawn), not \(want)")
        }
    }

    func testThePrivacyBoxShowsItsWholeList() throws {
        var settings = Settings()
        settings.privateApps += ["com.example.vault", "com.example.diary", "com.example.journal"]
        let (panel, _) = panel(settings)
        panel.select(.privacy)
        let apps: NSTextField = try XCTUnwrap(control("Private apps", in: panel))
        panel.panel.contentView?.layoutSubtreeIfNeeded()
        let inside = try XCTUnwrap(apps.cell?.drawingRect(forBounds: apps.bounds))
        // Outside the repo: a field's editor wraps a little sooner than the field's own drawing.
        let storage = NSTextStorage(attributedString: apps.attributedStringValue)
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: inside.width, height: .greatestFiniteMagnitude))
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        XCTAssertGreaterThanOrEqual(inside.height, layout.usedRect(for: container).height, "no app hides past the box's edge")
    }

    func testTypingInABoxTakesWhenSettingsCloses() throws {
        let (panel, changes) = panel()
        panel.select(.voice)
        let words: NSTextField = try XCTUnwrap(control("Extra words", in: panel))
        panel.panel.makeFirstResponder(words)
        words.currentEditor()?.string = "Pawsniak, Clawde"
        panel.hide()
        XCTAssertEqual(changes().last?.vocabulary, ["Pawsniak", "Clawde"])
    }

    func testEachChannelSaysWhatItTellsYou() {
        var settings = Settings(phone: true)
        settings.setNotifications(ChannelNotifications(muted: true), for: "kitten:/k/steve")
        settings.setNotifications(ChannelNotifications(mac: .everything, phone: .nothing), for: "shades")
        let (panel, _) = panel(settings)
        panel.select(.notifications)
        let labels = controls(in: panel).compactMap { $0 as? QuietButton }.map { "\($0.accessibilityLabel() ?? ""): \($0.accessibilityValue() as? String ?? "")" }
        XCTAssertTrue(labels.contains("Steve Pawsniak: Muted"), "\(labels)")
        XCTAssertTrue(labels.contains("Shades: Mac: Everything · Phone: Nothing"), "\(labels)")
        XCTAssertTrue(controls(in: panel).compactMap { $0 as? NSTextField }.contains { $0.stringValue == CatWords.kittensHeading.uppercased() || $0.stringValue == CatWords.kittensHeading }, "under Kittens, as in the sidebar")
        XCTAssertEqual(SettingsPanel.summary(ChannelNotifications(mac: .everything, phone: .nothing), phone: false), "Everything", "no phone, no phone in it")
    }

    func testDoNotDisturbIsTheOneSwitch() throws {
        let (panel, changes) = panel()
        var pressed = 0
        panel.onDoNotDisturb = { pressed += 1 }
        panel.select(.notifications)
        let quiet: QuietSwitch = try XCTUnwrap(control(CatWords.doNotDisturb, in: panel))
        quiet.toggle()
        XCTAssertEqual(pressed, 1)
        XCTAssertTrue(changes().isEmpty, "it doesn't set the switch itself")
    }

    func testWordsInMessagesGrowWithTheTextSize() {
        let text = "The pricing page feels cramped on a laptop, so here's a long enough message to wrap a few times."
        let block = ChannelTextBlock(ChannelMarkdown.attributed(text))
        let usual = block.fit(width: 240)
        MessagesInk.textSize = .larger
        block.restyle(ChannelMarkdown.attributed(text))
        XCTAssertGreaterThan(block.fit(width: 240), usual)
    }

    func testAFontGoesToMessagesAndPhone() {
        let link = PhoneLink(keys: MemoryPhoneKeys(), grace: 0, hold: { nil }, release: {}, act: { _ in }, sendPush: { _ in nil }, now: { self.clock })
        controller.phone = link

        var updated = controller.settings
        updated.messagesFont = "Georgia"
        controller.settingsEdited(updated)
        XCTAssertEqual(stage.fonts, ["Georgia"])
        XCTAssertEqual(link.fontFamily, "Georgia")

        updated.messagesFont = "SF Pro"
        controller.settingsEdited(updated)
        XCTAssertEqual(stage.fonts, ["Georgia", "SF Pro"])
        XCTAssertEqual(link.fontFamily, "SF Pro")

        updated.messagesFont = nil
        controller.settingsEdited(updated)
        XCTAssertEqual(stage.fonts, ["Georgia", "SF Pro", nil], "back to the default")
        XCTAssertNil(link.fontFamily)
    }

    func testMessagesDrawsInThePickedFontAndTheDefaultWhenItsNotHere() {
        let fallback = TypeRole.body.font
        XCTAssertEqual(fallback.familyName, "Avenir Next")

        MessagesInk.fontFamily = "SF Pro"
        let sfPro = TypeRole.body.font
        XCTAssertNotEqual(sfPro.familyName, "Avenir Next")
        XCTAssertEqual(sfPro.fontName, NSFont.systemFont(ofSize: sfPro.pointSize, weight: .regular).fontName)

        MessagesInk.fontFamily = "Georgia"
        XCTAssertEqual(TypeRole.body.font.familyName, "Georgia")
        XCTAssertEqual(TypeRole.body.strong.font.fontDescriptor.symbolicTraits.contains(.bold), true, "bold in Georgia too")
        let words = ChannelMarkdown.attributed("Plain `code` words")
        XCTAssertEqual((words.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.familyName, "Georgia")
        let codeRange = (words.string as NSString).range(of: "code")
        XCTAssertEqual(
            (words.attribute(.font, at: codeRange.location, effectiveRange: nil) as? NSFont)?.fontName,
            TypeRole.code.font.fontName
        )

        MessagesInk.fontFamily = "New York"
        XCTAssertNotEqual(TypeRole.body.font.fontName, sfPro.fontName, "the system's serif")
        XCTAssertNotEqual(TypeRole.body.font.fontName, fallback.fontName)
        MessagesInk.fontFamily = "A Font Nobody Has"
        XCTAssertEqual(TypeRole.body.font.fontName, fallback.fontName)
    }

    func testWordsAlreadyLaidOutFollowANewFont() throws {
        let book = ChannelBook.build(kittens: [], threads: [], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false)
        let look = ChannelSpeakerLook(.you, in: book)
        let message = ChannelMessage(exchangeID: "e", kind: .ask, speaker: .you, text: "Rewrite the pricing copy so it sounds like a person wrote it.", at: clock, threadID: "", threadTitle: "")
        let words = MessageWords(message, look: look)
        _ = words.words?.fit(width: 900)
        let system = try XCTUnwrap(words.words?.width)
        MessagesInk.fontFamily = "Courier"
        words.paint(for: look)
        _ = words.words?.fit(width: 900)
        XCTAssertGreaterThan(try XCTUnwrap(words.words?.width), system, "Courier's letters are wider")
    }

    func testTheFontMenuHasTheDefaultThenSystemsFacesThenEveryFamily() throws {
        let menu = FontMenu()
        let families = ["Georgia", ".Hidden", "Avenir Next"]
        let items = menu.items(current: nil, families: families)
        XCTAssertEqual(items.map(\.title), ["Avenir Next", "SF Pro", "New York", "SF Pro Rounded", "SF Mono", "", CatWords.allFonts])
        XCTAssertEqual(items.first?.state, .on)
        XCTAssertNil(items.first?.representedObject, "the default needs no override in the file")
        XCTAssertEqual(items[1].representedObject as? String, "SF Pro")
        XCTAssertEqual(items[2].representedObject as? String, "New York")
        XCTAssertEqual(items.last?.state, .off)
        let all = try XCTUnwrap(items.last?.submenu)
        XCTAssertEqual(all.items.map(\.title), ["Avenir Next", "Georgia"], "sorted, without the ones macOS keeps for itself")
        XCTAssertNil(all.items.first?.representedObject)
        XCTAssertEqual(all.items.first?.state, .off)

        let savedDefault = menu.items(current: "Avenir Next", families: families)
        XCTAssertEqual(savedDefault.first?.state, .on)
        XCTAssertEqual(savedDefault.last?.state, .off)

        let pickedSFPro = menu.items(current: "SF Pro", families: families)
        XCTAssertEqual(pickedSFPro.first?.state, .off)
        XCTAssertEqual(pickedSFPro[1].state, .on)
        XCTAssertEqual(pickedSFPro.last?.state, .off)

        let picked = menu.items(current: "Georgia", families: families)
        XCTAssertEqual(picked.first?.state, .off)
        XCTAssertEqual(picked.last?.state, .on)
        XCTAssertEqual(picked.last?.submenu?.items.first { $0.state == .on }?.title, "Georgia")

        let gone = menu.items(current: "A Font Nobody Has", families: families)
        XCTAssertEqual(gone[5].title, "A Font Nobody Has")
        XCTAssertFalse(gone[5].isEnabled, "written by hand, and not on this Mac")
    }

    func testFontIsFirstOnTheMessagesPage() {
        let (panel, _) = panel(Settings(messagesFont: "Georgia"))
        panel.select(.messages)
        let rows = controls(in: panel).filter { !($0 is SettingsTab) }.map { $0.accessibilityIdentifier() }.filter { !$0.isEmpty }
        XCTAssertEqual(rows.first, "Font", "with no theme above it, since Opal is the only look")
        let font = controls(in: panel).first { $0.accessibilityIdentifier() == "Font" } as? QuietButton
        XCTAssertEqual(font?.accessibilityValue() as? String, "Georgia")
    }
}
