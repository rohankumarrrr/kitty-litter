import AppKit
@testable import Shades
import ShadesContext
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class PressWindowsTests: XCTestCase {
    private let steve = Kitten(name: "Steve Pawsniak", role: "Professional", covers: "jobs", folder: "/k/steve")
    private let pepper = Kitten(name: "Pepper", role: "Money", covers: "money", folder: "/k/pepper", planned: true)
    private let at = Date(timeIntervalSince1970: 100_000)
    private let screen = NSRect(x: 0, y: 0, width: 1200, height: 800)
    private let motion = Motion.forced

    private var stage: FakeStage!
    private var backend: FakeBackend!
    private var voice: FakeVoice!
    private var kittens: [Kitten] = []
    private var controller: AppController!

    override func setUp() async throws {
        Motion.forced = true
        QuietFocus.fullKeyboardAccess = { false }
        let log = Log()
        stage = FakeStage(log: log)
        backend = FakeBackend()
        voice = FakeVoice()
        controller = AppController(
            dependencies: AppDependencies(
                backend: backend,
                context: FakeContext(log: log),
                voice: voice,
                inserter: FakeInserter(),
                keys: FakeKeys(),
                settings: Settings(),
                saveSettings: { _ in },
                kittens: { [unowned self] in self.kittens },
                routerFolder: { "/shades/router" }
            ),
            stage: stage,
            now: { [unowned self] in self.at }
        )
        controller.threadListWait = 0
    }

    override func tearDown() async throws {
        Motion.forced = motion
        Press.keyWindow = nil
        QuietFocus.fullKeyboardAccess = { NSApplication.shared.isFullKeyboardAccessEnabled }
        MessagesInk.textSize = .standard
        MessagesInk.fontFamily = nil
    }

    private func settle() async {
        await controller.flow?.value
        await controller.replyTask?.value
        await controller.voiceTask?.value
        for _ in 0..<20 { await Task.yield() }
    }

    private func subviews(of view: NSView?) -> [NSView] {
        guard let view else { return [] }
        return view.subviews + view.subviews.flatMap(subviews)
    }

    private func button(_ title: String, in view: NSView?, file: StaticString = #filePath, line: UInt = #line) throws -> QuietButton {
        try XCTUnwrap(subviews(of: view).compactMap { $0 as? QuietButton }.first { $0.accessibilityLabel() == title }, "no button [\(title)]", file: file, line: line)
    }

    private func click(_ control: NSView, _ name: String, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertTrue(try Press.hit(control, file: file, line: line) === control, "a click lands on \(name)", file: file, line: line)
        try Press.click(control, file: file, line: line)
    }

    private func bubble() -> (BubbleController, HiddenPanel) {
        let panel = HiddenPanel(allowsKey: true)
        let bubble = BubbleController(panel: panel)
        bubble.anchor = { [screen] in (NSRect(x: 500, y: 100, width: 64, height: 64), screen) }
        bubble.view.onAction = { [unowned controller] in controller!.bubbleAction($0) }
        bubble.view.opensInMessages = { [unowned controller] in controller!.opensInMessages($0) }
        addTeardownBlock { bubble.hide() }
        return (bubble, panel)
    }

    private func waitForArming(_ button: QuietButton) {
        runMainLoop { button.isArmed }
    }

    func testOpenInT3InTheBubbleOpensTheThreadInT3() async throws {
        let (bubble, _) = bubble()
        bubble.show(.reply(text: "The answer.", done: true, threadID: "mcp:launch:8f2c", note: nil))
        try click(try button(CatWords.openInT3, in: bubble.view), CatWords.openInT3)
        await until { !backend.opened.isEmpty }
        XCTAssertEqual(backend.opened, ["mcp:launch:8f2c"])
    }

    func testOpenInTheBubbleShowsAKittensThreadBesideItsChannel() throws {
        kittens = [steve]
        controller.threadsChanged([AgentThread(id: "s", title: "Tidy the site", projectTitle: "Steve", status: .completed, model: "m", updatedAt: at, projectPath: steve.folder)])
        controller.post(caption: "Steve finished", text: "The site's tidy.", threadID: "s")
        let (bubble, _) = bubble()
        bubble.show(stage.bubble)
        try click(try button("Open", in: bubble.view), "Open")
        XCTAssertEqual(stage.selections.last, .thread("s", in: .channel(.of(steve))))
        XCTAssertTrue(backend.opened.isEmpty, "not T3")
    }

    func testCopyInTheBubbleCopiesTheAnswer() throws {
        let (bubble, _) = bubble()
        bubble.show(.reply(text: "The answer.", done: true, threadID: nil, note: nil))
        try click(try button("Copy", in: bubble.view), "Copy")
        XCTAssertEqual(stage.copied, "The answer.")
    }

    func testReplaceInTheBubbleTakesClicksOnceItsArmed() throws {
        let (bubble, _) = bubble()
        var actions: [BubbleAction] = []
        bubble.view.onAction = { actions.append($0) }
        bubble.show(.reply(text: "Shorter.", done: true, threadID: nil, note: nil, canReplace: true))
        let replace = try button("Replace", in: bubble.view)
        try click(replace, "Replace")
        XCTAssertEqual(actions, [], "not while a click meant for something else could still land on it")
        waitForArming(replace)
        try click(replace, "Replace")
        XCTAssertEqual(actions, [.replace("Shorter.")])
    }

    func testEachOfAnApprovalsChoicesAnswersIt() async throws {
        for (index, (title, decision)) in [("Allow", ApprovalDecision.accept), ("Deny", .decline), ("Allow for this session", .acceptForSession)].enumerated() {
            let request = ApprovalRequest(id: "r\(index)", threadID: "steve-1", threadTitle: "Tidy up", kind: .command, summary: "npm test", createdAt: at)
            controller.addApproval(request)
            let (bubble, _) = bubble()
            bubble.show(stage.bubble)
            let choice = try button(title, in: bubble.view)
            waitForArming(choice)
            try click(choice, title)
            await until { backend.responses.count > index }
            XCTAssertEqual(backend.responses.last?.0, request.id, title)
            XCTAssertEqual(backend.responses.last?.1, decision, title)
            bubble.hide()
        }
    }

    func testOpenSystemSettingsInTheBubbleOpensThePageItNames() throws {
        let (bubble, _) = bubble()
        bubble.show(.line(CatWords.needsMicrophone, threadID: nil))
        try click(try button(CatWords.openSystemSettings, in: bubble.view), CatWords.openSystemSettings)
        XCTAssertEqual(stage.openedSettings, [.microphone])
    }

    func testOpenOnWhatCameInOpensActivity() throws {
        let (bubble, _) = bubble()
        bubble.show(.inbox("Steve finished something."))
        try click(try button("Open", in: bubble.view), "Open")
        XCTAssertEqual(stage.selections.last, .activity)
    }

    private func tabs(through bubble: BubbleController, _ panel: HiddenPanel) throws -> [String] {
        panel.key = true
        XCTAssertTrue(panel.makeFirstResponder(bubble.view.textView), "a click into its words")
        var reached: [String] = []
        for _ in 0..<5 {
            guard let from = panel.firstResponder as? NSView else { break }
            try Press.key("\t", keyCode: 48, on: from)
            if panel.firstResponder === bubble.view.textView { break }
            reached.append((panel.firstResponder as? QuietButton)?.accessibilityLabel() ?? panel.firstResponder.map { "\(type(of: $0))" } ?? "nothing")
        }
        return reached
    }

    func testTabFromTheBubblesWordsReachesItsButtonsAndSpacePressesOne() async throws {
        QuietFocus.fullKeyboardAccess = { true }
        let (bubble, panel) = bubble()
        bubble.show(.reply(text: "The answer.", done: true, threadID: "t", note: nil))
        let reached = try tabs(through: bubble, panel)
        XCTAssertEqual(Array(reached.prefix(2)), ["Copy", CatWords.openInT3], "Tab went to \(reached)")
        for _ in 0..<2 { try Press.key("\t", keyCode: 48, on: try XCTUnwrap(panel.firstResponder as? NSView)) }
        let open = try XCTUnwrap(panel.firstResponder as? QuietButton)
        try Press.key(" ", keyCode: 49, on: open)
        await until { !backend.opened.isEmpty }
        XCTAssertEqual(backend.opened, ["t"])
    }

    func testTabReachesEveryButtonInABubbleWhoseWordsCanBeClickedInto() async throws {
        QuietFocus.fullKeyboardAccess = { true }
        let request = ApprovalRequest(id: "r", threadID: "steve-1", threadTitle: "Tidy up", kind: .command, summary: "npm test", createdAt: at)
        let shows: [(BubbleContent, [String])] = [
            (.reply(text: "Shorter.", done: true, threadID: nil, note: nil, canReplace: true), ["Copy", "Replace"]),
            (.approval(request, position: 1, total: 1), ["Allow for this session", "Deny", "Allow"]),
            (.line(CatWords.needsMicrophone, threadID: nil), [CatWords.openSystemSettings]),
            (.notice(caption: "Steve finished", text: "The site's tidy.", threadID: "t"), [CatWords.openInT3]),
        ]
        for (content, buttons) in shows {
            let (bubble, panel) = bubble()
            bubble.show(content)
            XCTAssertEqual(try tabs(through: bubble, panel), buttons, "\(buttons)")
            bubble.hide()
        }

        controller.addApproval(request)
        let (bubble, panel) = bubble()
        bubble.show(stage.bubble)
        waitForArming(try button("Allow", in: bubble.view))
        panel.key = true
        panel.makeFirstResponder(bubble.view.textView)
        for _ in 0..<3 { try Press.key("\t", keyCode: 48, on: try XCTUnwrap(panel.firstResponder as? NSView)) }
        let allow = try XCTUnwrap(panel.firstResponder as? QuietButton)
        XCTAssertEqual(allow.accessibilityLabel(), "Allow")
        try Press.key(" ", keyCode: 49, on: allow)
        await until { !backend.responses.isEmpty }
        XCTAssertEqual(backend.responses.map(\.1), [.accept], "Space on Allow allows")
    }

    func testABubbleWithNothingToSelectNeverTakesTheKeyboard() throws {
        let (bubble, _) = bubble()
        bubble.show(.inbox("Steve finished something."))
        XCTAssertFalse(bubble.view.textView.needsPanelToBecomeKey)
    }

    private func askBox() async throws -> (InputPanel, HiddenPanel) {
        let panel = HiddenPanel(allowsKey: true)
        let input = InputPanel(panel: panel)
        input.anchor = { [screen] in (NSRect(x: 500, y: 100, width: 64, height: 64), screen) }
        input.onMic = { [unowned controller] in controller!.micPressed(in: .ask) }
        panel.key = true
        input.show(try XCTUnwrap(stage.input, "the controller asked for the box"))
        return (input, panel)
    }

    private func field(_ panel: HiddenPanel) throws -> PlaceholderTextView {
        try XCTUnwrap(subviews(of: panel.contentView).compactMap { $0 as? PlaceholderTextView }.first)
    }

    private func typeKeys(_ text: String, into view: NSView) throws {
        for character in text { try Press.key(String(character), on: view) }
    }

    func testTypingInTheAskBoxAndPressingReturnAsksIt() async throws {
        controller.askPressed()
        await controller.flow?.value
        let (input, panel) = try await askBox()
        let field = try field(panel)
        XCTAssertTrue(try Press.hit(field) === field, "a click lands in the box")
        XCTAssertTrue(panel.firstResponder === field, "it has the keyboard as it opens")
        try typeKeys("What is this?", into: field)
        XCTAssertEqual(input.typedText, "What is this?")
        try Press.key("\r", keyCode: 36, on: field)
        XCTAssertFalse(input.isVisible)
        await settle()
        XCTAssertTrue(backend.sent.first?.prompt.text.contains("What is this?") == true, "what you typed is asked: \(backend.sent.map(\.prompt.text))")
    }

    func testEscInTheAskBoxPutsItAway() async throws {
        controller.askPressed()
        await controller.flow?.value
        var cancelled = 0
        let cancel = stage.input?.onCancel
        stage.input?.onCancel = { cancelled += 1; cancel?() }
        let (input, panel) = try await askBox()
        try typeKeys("Never mind", into: try field(panel))
        try Press.key("\u{1b}", keyCode: 53, on: try field(panel))
        XCTAssertFalse(input.isVisible)
        XCTAssertEqual(cancelled, 1)
        XCTAssertTrue(backend.sent.isEmpty, "nothing's asked")
    }

    func testTheAskBoxsMicListensForWhatYouSay() async throws {
        controller.askPressed()
        await controller.flow?.value
        let (input, _) = try await askBox()
        try click(input.mic, "the mic")
        XCTAssertEqual(voice.began, 1)
        XCTAssertEqual(stage.listeningIn, .ask)
    }

    func testCtrlTabFromTheAskBoxReachesItsMicAndSpacePressesIt() async throws {
        QuietFocus.fullKeyboardAccess = { true }
        controller.askPressed()
        await controller.flow?.value
        let (input, panel) = try await askBox()
        // Outside the repo: AppKit works out a window's Tab loop as it first shows, which this panel never does.
        panel.recalculateKeyViewLoop()
        try Press.key("\t", keyCode: 48, modifiers: .control, on: try field(panel))
        XCTAssertTrue(panel.firstResponder === input.mic, "Ctrl-Tab went to \(panel.firstResponder.map { "\(type(of: $0))" } ?? "nothing")")
        try Press.key(" ", keyCode: 49, on: input.mic)
        XCTAssertEqual(voice.began, 1)
    }

    func testADroppedFileShowsInTheAskBoxAndReturnAsksAboutIt() async throws {
        controller.dropped(ScreenSnapshot(pageText: "Week 1: cats.", droppedNames: ["syllabus.pdf"]))
        await controller.flow?.value
        let (_, panel) = try await askBox()
        let chip = try XCTUnwrap(subviews(of: panel.contentView).first { $0.accessibilityLabel() == "syllabus.pdf" }, "its name shows")
        XCTAssertFalse(chip.isHidden)
        XCTAssertFalse(chip.frame.intersects(try field(panel).enclosingScrollView?.frame ?? .zero), "over what you type, not on it")
        try Press.key("\r", keyCode: 36, on: try field(panel))
        await settle()
        XCTAssertTrue(backend.sent.first?.prompt.text.contains("Week 1: cats.") == true, "it goes with the question: \(backend.sent.map(\.prompt.text))")
    }

    func testTheAskBoxGlowsOnlyWithFocusAndWordsAndSendButtonSubmits() async throws {
        controller.askPressed()
        await controller.flow?.value
        let (input, panel) = try await askBox()
        let field = try field(panel)
        XCTAssertFalse(input.isLit, "flat at rest even with the caret in it")
        XCTAssertFalse(input.send.isArmed)

        try typeKeys("Check this", into: field)
        XCTAssertTrue(input.isLit, "lights once focused and non-empty")
        XCTAssertTrue(input.send.isArmed)

        try click(input.send, "Send")
        XCTAssertFalse(input.isVisible)
        XCTAssertFalse(input.isLit)
        await settle()
        XCTAssertTrue(backend.sent.first?.prompt.text.contains("Check this") == true)
    }

    func testLiveDictationInTheAskBoxTurnsMicIntoStopAndResetsOnHide() async throws {
        controller.askPressed()
        await controller.flow?.value
        let (input, _) = try await askBox()
        input.mic.showListening(true)
        XCTAssertEqual(input.mic.symbol, "stop.fill")
        try click(input.mic, "Done speaking")
        XCTAssertEqual(voice.began, 1)

        input.hide()
        XCTAssertFalse(input.mic.isLit)
        XCTAssertEqual(input.mic.symbol, "mic")
    }

    func testAskBoxAttachmentThumbnailAndRemoveButtonWorkByClick() async throws {
        controller.askPressed()
        await controller.flow?.value
        let (input, panel) = try await askBox()
        var removed = 0
        let picture = NSImage(size: NSSize(width: 64, height: 64))
        input.setAttachment("photo.png", thumbnail: picture) { removed += 1 }
        let tile = try XCTUnwrap(subviews(of: panel.contentView).first { $0.accessibilityLabel() == "photo.png" })
        XCTAssertEqual(tile.frame.size, NSSize(width: 80, height: 80))
        let removeButton = try button(CatWords.remove("photo.png"), in: panel.contentView)
        try click(removeButton, "Remove photo.png")
        XCTAssertEqual(removed, 1)
    }

    func testEachKittensTileOpensWhereItsWorkIs() throws {
        kittens = [steve, pepper]
        controller.threadsChanged([AgentThread(id: "s", title: "Tidy the site", projectTitle: "Steve", status: .completed, model: "m", updatedAt: at, projectPath: steve.folder)])
        let statuses = controller.kittenStatuses
        XCTAssertEqual(statuses.map(\.kitten.name), ["Steve Pawsniak", "Pepper"])
        for status in statuses {
            let panel = HiddenPanel()
            let view = KittenPanel(panel: panel)
            view.anchor = { [screen] in (NSRect(x: 500, y: 100, width: 64, height: 64), screen) }
            view.onOpen = { [unowned controller] in controller!.kittenPressed($0) }
            view.show(statuses)
            let tile = try XCTUnwrap(subviews(of: panel.contentView).compactMap { $0 as? KittenRow }.first { $0.status.id == status.id })
            try click(tile, status.kitten.name)
            let opened = status.threadID.map { ChannelSelection.thread($0, in: .channel(.of(status.kitten))) } ?? .channel(.of(status.kitten))
            XCTAssertEqual(stage.selections.last, opened, status.kitten.name)
            XCTAssertFalse(view.isVisible, "and the view goes")
        }
    }

    func testVoiceOverPressesAKittensTileAndTabNeverReachesOne() throws {
        kittens = [steve]
        QuietFocus.fullKeyboardAccess = { true }
        let panel = HiddenPanel()
        let view = KittenPanel(panel: panel)
        view.onOpen = { [unowned controller] in controller!.kittenPressed($0) }
        view.show(controller.kittenStatuses)
        XCTAssertFalse(panel.canBecomeKey)
        let tile = try XCTUnwrap(subviews(of: panel.contentView).compactMap { $0 as? KittenRow }.first)
        XCTAssertFalse(tile.acceptsFirstResponder)
        XCTAssertTrue(tile.accessibilityPerformPress())
        XCTAssertEqual(stage.selections.last, .channel(.of(steve)))
    }

    private func phoneController() async throws -> (AppController, FakeStage, UInt16) {
        let stage = FakeStage(log: Log())
        var settings = Settings()
        settings.phone = true
        let controller = AppController(
            dependencies: .fakes(backend: backend, settings: settings) {
                $0.routerFolder = { "/shades/router" }
                $0.servePhone = { _ in "https://mac.example.ts.net:4797" }
            },
            stage: stage
        )
        controller.startPhone()
        addTeardownBlock { controller.stopPhone() }
        await controller.phoneTask?.value
        await until { stage.pairings.last??.code != nil }
        return (controller, stage, try XCTUnwrap(controller.phoneListening))
    }

    private func pairs(_ code: String, port: UInt16) async throws -> Int {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/pair")!)
        request.httpMethod = "POST"
        request.httpBody = Data(#"{"code":"\#(code)"}"#.utf8)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "X-Shades")
        let (_, response) = try await URLSession(configuration: .ephemeral).data(for: request)
        return (response as? HTTPURLResponse)?.statusCode ?? 0
    }

    func testThePairingCodeShowsAndScansAndCancelStopsIt() async throws {
        let (controller, stage, port) = try await phoneController()
        let card = try XCTUnwrap(stage.pairings.last ?? nil)
        let panel = HiddenPanel(allowsKey: false)
        let pairing = PairingPanel(panel: panel)
        pairing.onClose = { controller.pairingClosed() }
        pairing.show(card, centeredIn: screen)

        let labels = subviews(of: panel.contentView).compactMap { $0 as? NSTextField }
        let code = try XCTUnwrap(labels.first { $0.stringValue == card.code }, "the code shows")
        XCTAssertTrue(try Press.hit(code) === code, "nothing covers it")
        let picture = try XCTUnwrap(subviews(of: panel.contentView).compactMap { $0 as? NSImageView }.first?.image)
        let scanned = try XCTUnwrap(picture.cgImage(forProposedRect: nil, context: nil, hints: nil).flatMap { image in
            CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: nil)?.features(in: CIImage(cgImage: image)).compactMap { ($0 as? CIQRCodeFeature)?.messageString }.first
        })
        XCTAssertEqual(scanned, card.link)
        XCTAssertEqual(card.link, "https://mac.example.ts.net:4797/#pair=\(card.code)")

        try click(try button(CatWords.pairCancel, in: panel.contentView), CatWords.pairCancel)
        XCTAssertFalse(pairing.isVisible)
        let status = try await pairs(card.code, port: port)
        XCTAssertNotEqual(status, 200, "the code stops working once it's gone")
    }

    private func choose(_ title: String, in bar: MenuBar) async throws {
        let item = try XCTUnwrap(bar.shownItems.first { $0.title == title }, "no item [\(title)]")
        XCTAssertTrue(item.isEnabled, title)
        let menu = try XCTUnwrap(item.menu)
        menu.performActionForItem(at: menu.index(of: item))
        await drain()
    }

    private func drain() async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in DispatchQueue.main.async { done.resume() } }
        await settle()
    }

    func testEachMenuBarItemDoesWhatItSays() async throws {
        kittens = [steve]
        let bar = Press.menuBar(for: controller)
        try await choose(CatWords.appName, in: bar)
        XCTAssertEqual(stage.channelsShown.count, 1, "The Kitty Litter opens")
        try await choose("Ask…", in: bar)
        XCTAssertNotNil(stage.input, "the Ask box opens")
        stage.hideInput()
        try await choose("Fix What I'm Looking At", in: bar)
        XCTAssertTrue(stage.log.all.contains("pickRegion"), "Fix asks where to look")
        try await choose(CatWords.kittensTitle, in: bar)
        XCTAssertEqual(stage.kittens?.map(\.kitten.name), ["Steve Pawsniak"], "the kittens view opens")
        try await choose(CatWords.doNotDisturb, in: bar)
        XCTAssertTrue(controller.settings.doNotDisturb)
        XCTAssertEqual(bar.shownItems.first { $0.title == CatWords.doNotDisturb }?.state, .on, "ticked while it's on")
        try await choose("Settings…", in: bar)
        XCTAssertEqual(stage.settingsShown.count, 1, "Settings opens")
        var ran = 0
        bar.extras = [MenuBar.Extra(title: "Set Up Permissions…") { ran += 1 }]
        try await choose("Set Up Permissions…", in: bar)
        XCTAssertEqual(ran, 1)
    }

    private func choose(_ title: String, under parent: String, in bar: MenuBar) async throws {
        let row = try XCTUnwrap(bar.shownItems.first { $0.title == parent }, "no item [\(parent)]")
        let submenu = try XCTUnwrap(row.submenu, "[\(parent)] has no submenu")
        let item = try XCTUnwrap(submenu.items.first { $0.title == title }, "no item [\(title)] under [\(parent)]")
        XCTAssertTrue(item.isEnabled, title)
        submenu.performActionForItem(at: submenu.index(of: item))
        await drain()
    }

    func testLockdownIsPickedAndTurnedOffFromTheMenuWithItsKittenTicked() async throws {
        let planned = Kitten(name: "Later", role: "Later", covers: "later", folder: "/k/later", planned: true)
        kittens = [steve, planned]
        let bar = Press.menuBar(for: controller)
        let off = try XCTUnwrap(bar.shownItems.first { $0.title == CatWords.lockdown })
        XCTAssertEqual(off.state, .off)
        XCTAssertEqual(off.submenu?.items.map(\.title), ["Steve Pawsniak"], "only a kitten that's set up")

        try await choose("Steve Pawsniak", under: CatWords.lockdown, in: bar)
        XCTAssertEqual(controller.settings.lockdown, Lockdown(kitten: steve.id))
        let on = try XCTUnwrap(bar.shownItems.first { $0.title == CatWords.lockdownOn("Steve Pawsniak") }, "its name shows in the menu")
        XCTAssertEqual(on.state, .on)
        XCTAssertEqual(on.submenu?.items.first?.state, .on, "its kitten is ticked")

        var started = controller.settings
        started.lockdown?.thread = "t"
        controller.apply(started)
        try await choose(CatWords.lockdownNewThread, under: CatWords.lockdownOn("Steve Pawsniak"), in: bar)
        XCTAssertEqual(controller.settings.lockdown, Lockdown(kitten: steve.id), "still on, with no thread to carry on in")

        try await choose("Steve Pawsniak", under: CatWords.lockdownOn("Steve Pawsniak"), in: bar)
        XCTAssertNil(controller.settings.lockdown)
    }

    func testLockdownOnAKittenThatsGoneCanStillBeTurnedOff() async throws {
        kittens = [steve]
        let bar = Press.menuBar(for: controller)
        try await choose("Steve Pawsniak", under: CatWords.lockdown, in: bar)
        kittens = []
        XCTAssertEqual(bar.shownItems.first { $0.title == CatWords.lockdown }?.state, .on)
        try await choose(CatWords.lockdownOff, under: CatWords.lockdown, in: bar)
        XCTAssertNil(controller.settings.lockdown)
    }

    func testPairPhoneInTheMenuShowsANewCode() async throws {
        let (controller, stage, _) = try await phoneController()
        let shown = stage.pairings.count
        let bar = outOfSight { MenuBar() }
        bar.canPairPhone = { controller.phone != nil }
        bar.onPairPhone = { controller.pairPhone() }
        try await choose(CatWords.pairItem, in: bar)
        await until { stage.pairings.count > shown }
        XCTAssertNotNil(stage.pairings.last ?? nil)
    }

    func testEachShortcutTheMenuShowsChoosesItsItem() async throws {
        let bar = Press.menuBar(for: controller)
        for (title, shortcut) in [(CatWords.appName, Shortcut.messages), ("Ask…", .ask), ("Fix What I'm Looking At", .fix)] {
            let item = try XCTUnwrap(bar.shownItems.first { $0.title == title })
            XCTAssertEqual(item.keyEquivalent, shortcut.key, title)
            XCTAssertEqual(item.keyEquivalentModifierMask, shortcut.keyModifiers, title)
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: shortcut.keyModifiers, timestamp: 0, windowNumber: 0, context: nil, characters: shortcut.key, charactersIgnoringModifiers: shortcut.key, isARepeat: false, keyCode: UInt16(shortcut.keyCode)))
            XCTAssertTrue(try XCTUnwrap(item.menu).performKeyEquivalent(with: event), title)
            await drain()
        }
        XCTAssertEqual(stage.channelsShown.count, 1, "⌃⌘B opens The Kitty Litter")
        XCTAssertTrue(stage.log.all.contains("showInput"), "⌥Space opens the Ask box")
        XCTAssertTrue(stage.log.all.contains("pickRegion"), "⌃⌥F asks where to look")
    }
}
