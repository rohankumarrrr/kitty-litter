import AppKit
@testable import Shades
import TestSupport
import XCTest

@MainActor
final class ScrollBarTests: XCTestCase {
    private func scrollViews(in view: NSView) -> [NSScrollView] {
        view.subviews.flatMap { ([$0 as? NSScrollView].compactMap { $0 }) + scrollViews(in: $0) }
    }

    private func every() throws -> [(name: String, scroll: NSScrollView)] {
        let bubble = BubbleView(frame: .zero)
        let answer = String(repeating: "The pricing page has three plans, and the middle one is highlighted. ", count: 30)
        _ = bubble.update(.reply(text: answer, done: true, threadID: nil, note: nil), keepingWidth: false, limitHeight: 600)
        let views: [(String, NSView)] = [
            ("The Kitty Litter", ChannelsView(frame: NSRect(origin: .zero, size: ChannelsWindow.size))),
            ("the bubble", bubble),
            ("the Ask box", try XCTUnwrap(InputPanel().panel.contentView)),
        ]
        let found = views.flatMap { name, view in scrollViews(in: view).map { (name, $0) } }
        XCTAssertEqual(Set(found.map(\.0)).count, views.count)
        return found
    }

    private func fill(_ scroll: NSScrollView) {
        scroll.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        scroll.documentView?.setFrameSize(NSSize(width: 400, height: 2_000))
        scroll.hasVerticalScroller = true
        scroll.tile()
    }

    func testAScrollBarNeverTakesRoomFromWhatItScrolls() throws {
        for (name, scroll) in try every() {
            fill(scroll)
            XCTAssertEqual(scroll.scrollerStyle, .overlay, "\(name): AppKit turns it down for a scroller that doesn't say it can be one")
            XCTAssertEqual(scroll.contentSize.width, 400, "\(name): so its right edge is the same with the bar and without it")
        }
    }

    func testItStaysThatWayWhenAMouseIsPluggedIn() throws {
        for (name, scroll) in try every() {
            fill(scroll)
            scroll.scrollerStyle = .legacy
            scroll.tile()
            XCTAssertEqual(scroll.contentSize.width, 400, "\(name): AppKit sets the style itself when a mouse comes or goes")
        }
    }

    func testItShowsWhileAMousesWheelTurnsAndGoesAfter() throws {
        Offstage.isOn = true
        defer { Offstage.isOn = false }
        let scroll = QuietScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let window = NSWindow(contentRect: scroll.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = scroll
        scroll.documentView = QuietView()
        fill(scroll)
        window.orderFrontRegardless()
        defer { window.close() }
        func isBarDrawn() -> Bool {
            guard let picture = ChannelImages.bitmap(of: scroll, scale: 1) else { return false }
            return (0..<picture.pixelsHigh).contains { y in
                (384..<400).contains { (picture.colorAt(x: $0, y: y)?.alphaComponent ?? 0) > 0.2 }
            }
        }
        runMainLoop(until: { !isBarDrawn() })
        XCTAssertFalse(isBarDrawn(), "out of the way until you scroll")

        let wheel = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: -3, wheel2: 0, wheel3: 0).flatMap(NSEvent.init(cgEvent:)))
        XCTAssertFalse(wheel.hasPreciseScrollingDeltas, "a mouse's wheel, not a trackpad")
        scroll.scrollWheel(with: wheel)
        runMainLoop(until: { scroll.contentView.bounds.minY > 0 && isBarDrawn() })
        XCTAssertGreaterThan(scroll.contentView.bounds.minY, 0)
        XCTAssertTrue(isBarDrawn(), "where you are, while you scroll")
        runMainLoop(until: { !isBarDrawn() })
        XCTAssertFalse(isBarDrawn(), "and gone once you stop")
    }
}
