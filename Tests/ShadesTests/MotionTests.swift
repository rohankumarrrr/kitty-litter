import AppKit
@testable import Shades
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class MotionTests: XCTestCase {
    private let forced = Motion.forced
    private let seen = MotionLoop.isSeen
    private var windows: [NSWindow] = []

    override func setUp() async throws { Motion.forced = false }

    override func tearDown() async throws {
        windows.forEach { $0.orderOut(nil) }
        windows = []
        Motion.forced = forced
        MotionLoop.isSeen = seen
    }

    private func shown(_ view: NSView) {
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 300, height: 200), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let root = QuietView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        root.wantsLayer = true
        window.contentView = root
        root.addSubview(view)
        view.wantsLayer = true
        window.orderFrontRegardless()
        windows.append(window)
        runMainLoop { view.layer?.presentation() != nil }
    }

    private func box() -> QuietView { QuietView(frame: NSRect(x: 40, y: 40, width: 100, height: 60)) }

    private func opacity(of view: NSView) -> Double {
        let echo = view.superview?.layer?.sublayers?.first { !($0.delegate is NSView) }
        guard let layer = view.isHidden ? echo : view.layer else { return 0 }
        guard let flight = layer.animation(forKey: "opacity") as? CABasicAnimation else { return Double(layer.opacity) }
        return (Motion.shown(layer, "opacity", in: flight) as? NSNumber)?.doubleValue ?? Double(layer.opacity)
    }

    func testTurningRoundPartwayStartsFromWhereItIsAndTakesOnlyTheTimeItHadTaken() throws {
        let view = box()
        shown(view)
        let layer = try XCTUnwrap(view.layer)
        Motion.change(layer, .pane, .opacity(0))
        let whole = try XCTUnwrap(layer.animation(forKey: "opacity")).duration
        XCTAssertTrue(runMainLoop { self.opacity(of: view) < 0.9 }, "it's on its way")
        let there = opacity(of: view)
        Motion.change(layer, .pane, .opacity(1))
        let back = try XCTUnwrap(layer.animation(forKey: "opacity") as? CABasicAnimation)
        let from = try XCTUnwrap(back.fromValue as? NSNumber).doubleValue
        XCTAssertLessThanOrEqual(from, there, "it never jumps back towards where it began")
        XCTAssertEqual(back.duration, whole * (1 - from), accuracy: 0.001, "and takes as much of the time as it had come")
        XCTAssertEqual(layer.opacity, 1, "while anything else sees where it's going")
    }

    func testHidingIsDoneAtOnceAndOnlyAPictureOfItPlaysOut() throws {
        let view = box()
        shown(view)
        let parent = try XCTUnwrap(view.superview)
        let layers = parent.layer?.sublayers?.count ?? 0
        Motion.hide(view, .dialog)
        XCTAssertTrue(view.isHidden, "gone as far as clicks, Tab and VoiceOver can tell")
        XCTAssertFalse(parent.hitTest(NSPoint(x: view.frame.midX, y: view.frame.midY)) === view)
        XCTAssertEqual(parent.layer?.sublayers?.count, layers + 1, "while a picture of it fades")
        XCTAssertTrue(runMainLoop { parent.layer?.sublayers?.count == layers }, "and then that's gone too")
    }

    func testEveryOrderOfShowingAndHidingCarriesOnFromWhatYouCouldSee() {
        for order in [[false, true], [false, true, false], [false, true, false, true], [false, false, true, true]] {
            let view = box()
            shown(view)
            for shows in order {
                let before = opacity(of: view)
                shows ? Motion.show(view, .menu(from: .zero)) : Motion.hide(view, .menu(from: .zero))
                let after = opacity(of: view)
                XCTAssertEqual(after, before, accuracy: 0.12, "\(order): \(shows ? "showing" : "hiding") doesn't jump")
                XCTAssertEqual(view.isHidden, !shows)
                let from = opacity(of: view)
                runMainLoop { self.opacity(of: view) != from }
            }
            let end: Double = order.last == true ? 1 : 0
            XCTAssertTrue(runMainLoop { self.opacity(of: view) == end }, "\(order) ends where it was sent")
        }
    }

    func testWhatAKeyOpensIsJustThereAndWhatArrivesStillArrives() throws {
        let menu = box(), message = box()
        shown(menu)
        shown(message)
        menu.isHidden = true
        Motion.byKey {
            Motion.show(menu, .menu(from: .zero))
            Motion.show(message, .arriving)
        }
        XCTAssertEqual(menu.alphaValue, 1)
        XCTAssertNil(menu.layer?.animation(forKey: "opacity"), "there in one frame")
        XCTAssertNotNil(message.layer?.animation(forKey: "opacity"), "a message you sent with Return comes in as any other")
        Motion.byKey { Motion.hide(menu, .menu(from: .zero)) }
        XCTAssertEqual(menu.superview?.layer?.sublayers?.count, 1, "and gone in one frame, with no picture left behind")
    }

    func testAKeysPressReachesMotionThroughTheWindow() throws {
        let view = KeyTaker(frame: NSRect(x: 0, y: 0, width: 40, height: 40))
        let panel = QuietPanel(allowsKey: true)
        panel.contentView = view
        view.wantsLayer = true
        let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0))
        panel.makeFirstResponder(view)
        panel.sendEvent(key)
        XCTAssertEqual(view.wasByKey, true)
        XCTAssertFalse(Motion.isThere(.open), "and only while it's being handled")
    }

    func testReduceMotionDropsTheMoveAndKeepsTheFade() throws {
        Motion.forced = true
        let view = box()
        shown(view)
        view.isHidden = true
        Motion.show(view, .arriving)
        let layer = try XCTUnwrap(view.layer)
        XCTAssertNil(layer.animation(forKey: "transform"))
        XCTAssertTrue(CATransform3DIsIdentity(layer.transform), "where it belongs from the first frame")
        XCTAssertNotNil(layer.animation(forKey: "opacity"))
        let button = QuietButton("Allow", style: .filled)
        shown(button)
        button.mouseDown(with: try mouse(.leftMouseDown, in: button))
        XCTAssertNil(button.layer?.animation(forKey: "transform"), "and a button holds still")
    }

    func testWhatsMadeOrShownWhileThingsMoveIsJustThereAndOnlyWhatWasShowingMoves() throws {
        let root = QuietView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        let moving = box()
        let appearing = box()
        appearing.isHidden = true
        root.addSubview(moving)
        root.addSubview(appearing)
        shown(root)
        let from = moving.frame
        let to = NSRect(x: 120, y: 40, width: 160, height: 60)
        let shownAt = NSRect(x: 10, y: 120, width: 80, height: 40)
        var made: QuietButton?
        Motion.layout(.sidebar, in: root) {
            moving.frame = to
            appearing.isHidden = false
            appearing.frame = shownAt
            let button = QuietButton("Done", style: .outlined, size: .small)
            root.addSubview(button)
            made = button
        }
        let button = try XCTUnwrap(made)
        XCTAssertEqual(button.frame.size, button.naturalSize, "a button made while things move is its own size at once")
        XCTAssertGreaterThan(button.frame.width, 0)
        XCTAssertNil(button.layer?.animationKeys())
        XCTAssertEqual(appearing.frame, shownAt, "what's newly shown is just there")
        XCTAssertNil(appearing.layer?.animationKeys())
        XCTAssertEqual(moving.frame, to, "what was showing is laid out where it's going at once")
        XCTAssertFalse(moving.layer?.animationKeys()?.isEmpty ?? true, "and moves there")
        XCTAssertTrue(runMainLoop { moving.layer?.animationKeys()?.isEmpty ?? true }, "and gets there")

        Motion.forced = true
        Motion.layout(.sidebar, in: root) { moving.frame = from }
        XCTAssertEqual(moving.frame, from)
        XCTAssertNil(moving.layer?.animationKeys(), "under Reduce Motion it's just there")
    }

    func testAButtonGivesWhileItsHeldAndOneThatOpensAMenuDoesnt() throws {
        let button = QuietButton("Allow", style: .filled)
        shown(button)
        button.mouseDown(with: try mouse(.leftMouseDown, in: button))
        XCTAssertEqual(try XCTUnwrap(button.layer).transform.m11, 0.97, accuracy: 0.0001)
        XCTAssertNotNil(button.layer?.animation(forKey: "transform"))
        button.mouseUp(with: try mouse(.leftMouseUp, in: button))
        XCTAssertEqual(button.layer?.transform.m11, 1)

        let popUp = QuietButton("Auto")
        popUp.showsChevrons = true
        shown(popUp)
        popUp.mouseDown(with: try mouse(.leftMouseDown, in: popUp))
        XCTAssertEqual(popUp.layer?.transform.m11, 1)
    }

    func testALoopRunsOnlyWhileSomebodyCanSeeItAndNeverUnderReduceMotion() throws {
        var isSeen = true
        MotionLoop.isSeen = { _ in isSeen }
        let words = box()
        shown(words)
        let shimmer = Shimmer(on: words)
        let window = try XCTUnwrap(words.window)
        func tell() { NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window) }
        shimmer.isOn = true
        XCTAssertTrue(shimmer.isRunning)
        XCTAssertNotNil(words.layer?.mask)

        isSeen = false
        tell()
        XCTAssertTrue(runMainLoop { !shimmer.isRunning }, "it stops once the window's covered")
        let band = try XCTUnwrap(words.layer?.mask as? CAGradientLayer)
        XCTAssertEqual(Set((band.colors as? [CGColor] ?? []).map(\.alpha)).count, 1, "with every word at one strength, and none brighter where the light stood")
        isSeen = true
        tell()
        XCTAssertTrue(runMainLoop { shimmer.isRunning }, "and goes on once it's uncovered")

        Motion.forced = true
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: NSWorkspace.shared)
        XCTAssertTrue(runMainLoop { !shimmer.isRunning })
        Motion.forced = false
        shimmer.isOn = false
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: NSWorkspace.shared)
        XCTAssertFalse(shimmer.isRunning, "nor once the work's done")
        XCTAssertNil(words.layer?.mask, "when the words are whole again")
    }

    func testTheBoxLightsOnlyWithTheKeyboardAndWordsInIt() throws {
        let box = BoxSurface(frame: NSRect(x: 20, y: 20, width: 200, height: 60))
        shown(box)
        box.isLit = true
        let lit = try XCTUnwrap(box.layer?.sublayers?.filter { $0.animation(forKey: "opacity") != nil })
        XCTAssertEqual(lit.count, 2, "the light round it and the light along its edge")
        XCTAssertEqual(lit.map(\.opacity), [1, 1])
    }

    func testAMessageThatsSentWhileItArrivesGoesOnArrivingAndWhatWasThereHoldsStill() throws {
        let steve = Kitten(name: "Steve", role: "Professional", covers: "", folder: "/k/steve")
        let at = Date(timeIntervalSince1970: 1_000_000)
        let thread = AgentThread(id: "t", title: "Work", projectTitle: "Steve", status: .completed, model: "m", updatedAt: at, projectPath: "/k/steve")
        func exchange(_ id: String, _ ask: String) -> Exchange { Exchange(id: id, asker: .you, askedAt: at, ask: ask, reply: nil, repliedAt: nil) }
        func book(_ said: [Exchange], sending: Bool = false) -> ChannelBook {
            let message = ChannelMessage(exchangeID: "s", kind: .ask, speaker: .you, text: "Bigger too", at: at, threadID: "t", threadTitle: "Work", isSending: true)
            return ChannelBook.build(kittens: [steve], threads: [thread], transcripts: ["t": said], isReading: false, unreadable: 0, cantReachT3: false, sent: sending ? [SentMessage(channel: .of(steve), message: message, isReply: true)] : [])
        }
        let view = ChannelsView(frame: NSRect(x: 0, y: 0, width: 900, height: 560))
        shown(view)
        view.show(book([exchange("a", "Make the label shorter")]))
        view.select(.thread("t", in: .channel(.of(steve))))
        view.layoutSubtreeIfNeeded()
        func rows() -> [MessageRowView] { view.threadPane.list.subviews.compactMap { $0 as? MessageRowView } }
        XCTAssertTrue(rows().allSatisfy { Motion.flight(of: $0).isEmpty }, "what was already said is just there")

        view.show(book([exchange("a", "Make the label shorter")], sending: true))
        let sending = try XCTUnwrap(rows().first { $0.message.text == "Bigger too" }, "\(rows().map { $0.message.text ?? "" })")
        XCTAssertEqual(Set(Motion.flight(of: sending).keys), ["opacity", "transform"])
        XCTAssertEqual(rows().filter { !Motion.flight(of: $0).isEmpty }.count, 1, "only the new one moves")

        view.show(book([exchange("a", "Make the label shorter"), exchange("b", "Bigger too")]))
        let sent = try XCTUnwrap(rows().first { $0.message.text == "Bigger too" })
        XCTAssertFalse(sent === sending)
        XCTAssertEqual(Set(Motion.flight(of: sent).keys), ["opacity", "transform"], "T3 having it doesn't cut its arrival off")
    }

    private final class KeyTaker: QuietView {
        var wasByKey: Bool?
        override var acceptsFirstResponder: Bool { true }
        override func keyDown(with event: NSEvent) { wasByKey = Motion.isThere(.open) }
    }

    private func mouse(_ type: NSEvent.EventType, in view: NSView) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil), modifierFlags: [], timestamp: 0, windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }
}
