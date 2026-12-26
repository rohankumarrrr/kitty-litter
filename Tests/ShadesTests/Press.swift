import AppKit
@testable import Shades
import XCTest

@MainActor
final class TestWindow: ChannelsPanel {
    override var isKeyWindow: Bool { true }
}

@MainActor
final class HiddenPanel: QuietPanel {
    var key = false {
        didSet { Press.keyWindow = key ? self : nil }
    }
    private var shown = false
    override var isVisible: Bool { shown }
    override var isKeyWindow: Bool { key }
    override func orderFrontRegardless() { shown = true }
    override func orderFront(_ sender: Any?) { shown = true }
    override func makeKeyAndOrderFront(_ sender: Any?) { shown = true }
    override func makeKey() {}
    override func orderOut(_ sender: Any?) { shown = false }
}

@MainActor
enum Press {
    // Outside the repo: from macOS 27, Tab moves on only in the app's key window, which a window that's never shown can't be.
    nonisolated(unsafe) static weak var keyWindow: NSWindow? {
        didSet { _ = reportsKeyWindow }
    }

    nonisolated private static let reportsKeyWindow: Void = {
        guard let real = class_getInstanceMethod(NSApplication.self, #selector(getter: NSApplication.keyWindow)),
              let standIn = class_getInstanceMethod(NSApplication.self, #selector(getter: NSApplication.pressKeyWindow))
        else { return }
        method_exchangeImplementations(real, standIn)
    }()
    static func hit(_ control: NSView, at point: NSPoint? = nil, file: StaticString = #filePath, line: UInt = #line) throws -> NSView {
        let window = try XCTUnwrap(control.window, "\(type(of: control)) is in a window", file: file, line: line)
        window.contentView?.layoutSubtreeIfNeeded()
        let root = try XCTUnwrap(window.contentView?.superview ?? window.contentView, file: file, line: line)
        let centre = control.convert(point ?? NSPoint(x: control.bounds.midX, y: control.bounds.midY), to: nil)
        return try XCTUnwrap(root.hitTest(root.convert(centre, from: nil)), "something is under the pointer", file: file, line: line)
    }

    @discardableResult
    static func click(_ control: NSView, at point: NSPoint? = nil, file: StaticString = #filePath, line: UInt = #line) throws -> NSView {
        let target = try hit(control, at: point, file: file, line: line)
        let window = try XCTUnwrap(control.window, file: file, line: line)
        let centre = control.convert(point ?? NSPoint(x: control.bounds.midX, y: control.bounds.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: centre, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1), file: file, line: line)
            type == .leftMouseDown ? target.mouseDown(with: event) : target.mouseUp(with: event)
        }
        return target
    }

    static func key(_ characters: String, keyCode: UInt16 = 0, modifiers: NSEvent.ModifierFlags = [], on view: NSView, file: StaticString = #filePath, line: UInt = #line) throws {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: view.window?.windowNumber ?? 0, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode), file: file, line: line)
            type == .keyDown ? view.keyDown(with: event) : view.keyUp(with: event)
        }
    }

    static func subviews(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap(subviews)
    }

    static func allButtons(in view: NSView) -> [QuietButton] {
        ([view] + subviews(of: view)).compactMap { $0 as? QuietButton }
    }

    static func menuTitles(of menu: OpalMenuView) -> [String] {
        menu.entries.compactMap { entry in
            if case .action(let action) = entry { return action.title }
            return nil
        }
    }

    static func menuBar(for controller: AppController) -> MenuBar {
        let bar = outOfSight { MenuBar() }
        bar.onAsk = { [unowned controller] in controller.askPressed() }
        bar.onFix = { [unowned controller] in controller.fixPressed() }
        bar.onKittens = { [unowned controller] in controller.kittensPressed() }
        bar.onMessages = { [unowned controller] in controller.channelsPressed() }
        bar.onSettings = { [unowned controller] in controller.settingsPressed() }
        bar.isDoNotDisturb = { [unowned controller] in controller.settings.doNotDisturb }
        bar.onDoNotDisturb = { [unowned controller] in controller.doNotDisturbPressed() }
        bar.lockdownKittens = { [unowned controller] in controller.loadKittens().filter { !$0.planned } }
        bar.lockedDownKitten = { [unowned controller] in controller.settings.lockdown?.kitten }
        bar.onLockdown = { [unowned controller] in controller.lockdownPicked($0) }
        bar.onLockdownNewThread = { [unowned controller] in controller.lockdownNewThread() }
        bar.onLockdownOff = { [unowned controller] in controller.lockdownOff() }
        bar.held = [.ask, .fix, .messages]
        return bar
    }
}

@MainActor
extension XCTestCase {
    func hostWindow(_ view: ChannelsView, size: NSSize = NSSize(width: 1120, height: 800)) -> ChannelsPanel {
        view.frame = NSRect(origin: .zero, size: size)
        let window = TestWindow()
        window.setContentSize(size)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        return window
    }

    func sendKey(_ characters: String, keyCode: UInt16, modifiers: NSEvent.ModifierFlags = [], in window: NSWindow) throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: keyCode
        ))
        window.sendEvent(event)
    }

    func key(_ characters: String, keyCode: UInt16, modifiers: NSEvent.ModifierFlags = [], in panel: NSWindow, file: StaticString = #filePath, line: UInt = #line) throws {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode), file: file, line: line)
            if type == .keyUp || !panel.performKeyEquivalent(with: event) { panel.sendEvent(event) }
        }
    }

    func tab(to control: NSView, in panel: NSWindow, file: StaticString = #filePath, line: UInt = #line) {
        panel.recalculateKeyViewLoop()
        panel.makeFirstResponder(panel.contentView?.nextValidKeyView)
        var stops: [String] = []
        for _ in 0..<120 {
            if panel.firstResponder === control { return }
            stops.append((panel.firstResponder as? NSView)?.accessibilityLabel() ?? "\(type(of: panel.firstResponder!))")
            panel.selectNextKeyView(nil)
        }
        XCTFail("Tab never reaches \(control.accessibilityLabel() ?? "\(type(of: control))"), only \(stops)", file: file, line: line)
    }

    func clickMenuItem(_ title: String, in menu: OpalMenuView, file: StaticString = #filePath, line: UInt = #line) throws {
        let index = try XCTUnwrap(menu.entries.firstIndex {
            if case .action(let action) = $0 { return action.title == title }
            return false
        }, "menu has \(title)", file: file, line: line)
        let rect = menu.rowFrames[index]
        let point = NSPoint(x: rect.midX, y: rect.midY)
        let hit = try Press.hit(menu, at: point, file: file, line: line)
        XCTAssertTrue(hit === menu, "click on \(title) hits menu", file: file, line: line)
        try Press.click(menu, at: point, file: file, line: line)
    }

    func press(_ control: NSView, in view: NSView, file: StaticString = #filePath, line: UInt = #line) throws {
        view.layoutSubtreeIfNeeded()
        let hit = try Press.hit(control, file: file, line: line)
        XCTAssertTrue(hit === control || hit.isDescendant(of: control), "hit lands on \(type(of: control))", file: file, line: line)
        try Press.click(control, file: file, line: line)
        view.layoutSubtreeIfNeeded()
    }
}

extension NSApplication {
    // Outside the repo: once the methods are exchanged, this call runs NSApplication's own keyWindow.
    @objc fileprivate var pressKeyWindow: NSWindow? { Press.keyWindow ?? self.pressKeyWindow }
}
