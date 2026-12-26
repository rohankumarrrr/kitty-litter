import AppKit
@testable import Shades
import ShadesCore
import XCTest

@MainActor
final class PressUsageTests: XCTestCase {
    private let steve = Kitten(name: "Steve Pawsniak", role: "Professional", covers: "", folder: "/k/steve")
    private let now = Date(timeIntervalSince1970: 1_765_332_000)

    private final class KeyWindow: ChannelsMainWindow {
        override var isKeyWindow: Bool { true }
    }

    private final class Calls {
        var opened = 0
        var closed = 0
    }

    override func tearDown() async throws {
        QuietFocus.fullKeyboardAccess = { NSApplication.shared.isFullKeyboardAccessEnabled }
    }

    private var local: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        return calendar
    }

    private func window() -> (KeyWindow, ChannelsView, Calls) {
        let panel = KeyWindow()
        let view = ChannelsView(frame: NSRect(origin: .zero, size: ChannelsWindow.size))
        panel.contentView = view
        panel.setContentSize(ChannelsWindow.size)
        let calls = Calls()
        view.onUsageOpened = { calls.opened += 1 }
        view.onUsageClosed = { calls.closed += 1 }
        view.show(ChannelBook.build(kittens: [steve], threads: [], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false))
        view.layoutSubtreeIfNeeded()
        return (panel, view, calls)
    }

    private func openPage(_ view: ChannelsView) -> UsagePageView {
        view.openUsage()
        let page = view.usagePage
        page.now = { self.now }
        page.local = local
        page.show(UsageBoard.demo(at: now, local: local))
        view.layoutSubtreeIfNeeded()
        return page
    }

    private func click(_ control: NSView, _ name: String, at point: NSPoint? = nil, file: StaticString = #filePath, line: UInt = #line) throws {
        control.scrollToVisible(control.bounds)
        control.window?.contentView?.layoutSubtreeIfNeeded()
        let hit = try Press.hit(control, at: point, file: file, line: line)
        XCTAssertTrue(hit === control, "a click on \(name) lands on it, not on \(type(of: hit))", file: file, line: line)
        try Press.click(control, at: point, file: file, line: line)
    }

    private func arrow(right: Bool, in panel: NSWindow) throws {
        let characters = String(Character(UnicodeScalar(right ? NSRightArrowFunctionKey : NSLeftArrowFunctionKey)!))
        try key(characters, keyCode: right ? 124 : 123, modifiers: [.numericPad, .function], in: panel)
    }

    func testUsageInTheAccountMenuOpensThePageByMouseAndAnotherSectionClosesIt() throws {
        let (_, view, calls) = window()
        view.strip.usageMeter = "29% left"
        try click(view.strip.accountButton, "Account")
        let menu = try XCTUnwrap(view.strip.openAccountMenu)
        let usage = menu.entries.compactMap { entry -> OpalMenu.Action? in
            if case .action(let action) = entry { return action }
            return nil
        }.first { $0.title == UsageWords.title }
        XCTAssertEqual(usage?.shortcut, "29% left", "the row carries Claude's week left")
        try clickMenuItem(UsageWords.title, in: menu)
        XCTAssertTrue(view.isUsageOpen)
        XCTAssertEqual(calls.opened, 1)
        XCTAssertTrue(view.customPage === view.usagePage)

        try click(try XCTUnwrap(view.strip.sectionButtons[.activity]), "Activity")
        XCTAssertFalse(view.isUsageOpen)
        XCTAssertEqual(calls.closed, 1, "leaving the page stops its updates")
    }

    func testUsageInTheAccountMenuOpensThePageByKeyboard() throws {
        QuietFocus.fullKeyboardAccess = { true }
        let (panel, view, calls) = window()
        tab(to: view.strip.accountButton, in: panel)
        try key(" ", keyCode: 49, in: panel)
        XCTAssertNotNil(view.strip.openAccountMenu)
        try key("u", keyCode: 32, in: panel)
        try key("\r", keyCode: 36, in: panel)
        XCTAssertTrue(view.isUsageOpen)
        XCTAssertEqual(calls.opened, 1)
    }

    func testTheRangeAndMeasureSwitchWhatThePageAddsUpByMouse() throws {
        let (_, view, _) = window()
        let page = openPage(view)
        XCTAssertEqual(page.chart.bars.count, 7, "this limit week, a bar a day")

        let picker = page.spanPicker
        let weeks = NSPoint(x: picker.bounds.width / 2, y: picker.bounds.midY)
        try click(picker, "5 weeks", at: weeks)
        XCTAssertEqual(page.span, .weeks)
        XCTAssertEqual(page.chart.bars.count, 5)
        try click(picker, "This month", at: NSPoint(x: picker.bounds.width * 5 / 6, y: picker.bounds.midY))
        XCTAssertEqual(page.span, .month)
        XCTAssertEqual(page.chart.bars.count, local.range(of: .day, in: .month, for: now)?.count)

        try click(page.measurePicker, "Tokens", at: NSPoint(x: page.measurePicker.bounds.width * 3 / 4, y: page.measurePicker.bounds.midY))
        XCTAssertEqual(page.measure, .tokens)
    }

    func testTheRangeAndMeasureSwitchByKeyboard() throws {
        QuietFocus.fullKeyboardAccess = { true }
        let (panel, view, _) = window()
        let page = openPage(view)
        tab(to: page.spanPicker, in: panel)
        try arrow(right: true, in: panel)
        XCTAssertEqual(page.span, .weeks)
        tab(to: page.measurePicker, in: panel)
        try arrow(right: true, in: panel)
        XCTAssertEqual(page.measure, .tokens)
    }

    func testABarShowsItsExactNumbersWhenClickedAndArrowsMoveIt() throws {
        QuietFocus.fullKeyboardAccess = { true }
        let (panel, view, _) = window()
        let page = openPage(view)
        let chart = page.chart
        let first = chart.slot(0)
        try click(chart, "the first bar", at: NSPoint(x: first.midX, y: first.midY))
        XCTAssertEqual(chart.picked, 0)
        XCTAssertEqual(chart.detail, UsageWords.barDetail(chart.bars[0], span: .week, calendar: local))
        XCTAssertTrue(chart.detail.contains("$"), "a past day says what it cost")

        tab(to: chart, in: panel)
        try arrow(right: true, in: panel)
        XCTAssertEqual(chart.picked, 1)
        try arrow(right: false, in: panel)
        XCTAssertEqual(chart.picked, 0)
    }

    func testClickingAModelShowsOnlyItAndShowAllClearsItByMouse() throws {
        let (_, view, _) = window()
        let page = openPage(view)
        let before = page.chart.bars.map(\.totals.pricedUSD)
        let sonnet = try XCTUnwrap(page.lineRows.first { $0.kind == .model && $0.line.key == "claude-sonnet-5-5" })
        try click(sonnet, "the Sonnet row")
        XCTAssertEqual(page.filter.model, "claude-sonnet-5-5")
        XCTAssertNotEqual(page.chart.bars.map(\.totals.pricedUSD), before)
        XCTAssertFalse(page.clearFilterButton.isHidden)
        try click(page.clearFilterButton, "Show all")
        XCTAssertTrue(page.filter.isEmpty)
        XCTAssertEqual(page.chart.bars.map(\.totals.pricedUSD), before)

        let folder = try XCTUnwrap(page.lineRows.first { $0.kind == .source })
        try click(folder, "a record folder")
        XCTAssertTrue(page.filter.isEmpty, "a folder row only shows its share")
        let codex = try XCTUnwrap(page.lineRows.first { $0.kind == .provider && $0.line.key == "codex" })
        try click(codex, "the Codex row")
        XCTAssertEqual(page.filter.provider, "codex")
        XCTAssertFalse(page.lineRows.contains { $0.kind == .source }, "one folder left needs no breakdown")
    }

    func testClickingAModelByKeyboard() throws {
        QuietFocus.fullKeyboardAccess = { true }
        let (panel, view, _) = window()
        let page = openPage(view)
        let opus = try XCTUnwrap(page.lineRows.first { $0.kind == .model && $0.line.key == "claude-opus-5-5" })
        tab(to: opus, in: panel)
        try key(" ", keyCode: 49, in: panel)
        XCTAssertEqual(page.filter.model, "claude-opus-5-5")
        tab(to: page.clearFilterButton, in: panel)
        try key(" ", keyCode: 49, in: panel)
        XCTAssertTrue(page.filter.isEmpty)
    }

    func testAModelWithNoAPIPriceShowsItsTokensAsUnpricedNeverAsZeroDollars() throws {
        let (_, view, _) = window()
        let page = openPage(view)
        let opus = try XCTUnwrap(page.lineRows.first { $0.kind == .model && $0.line.key == "claude-opus-5-5" })
        XCTAssertTrue(opus.value.hasPrefix("Unpriced"), opus.value)
        XCTAssertFalse(opus.value.contains("$0"))
        let gemini = try XCTUnwrap(page.lineRows.first { $0.kind == .provider && $0.line.key == "antigravity" })
        XCTAssertTrue(gemini.value.hasPrefix("Unpriced"), gemini.value)
    }
}
