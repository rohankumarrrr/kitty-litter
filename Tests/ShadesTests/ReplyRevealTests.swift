import AppKit
@testable import Shades
import ShadesCore
import XCTest

@MainActor
final class ReplyRevealTests: XCTestCase {
    private let steve = Kitten(name: "Steve", role: "The website", covers: "", folder: "/k/steve")
    private let base = Date(timeIntervalSince1970: 1_700_000_000)
    private let first = "I found the header."
    private let second = " " + String(repeating: "It takes its width from the page and its colour from the kitten. ", count: 10)
    private let third = "Now I'm checking the footer."
    private var pane: ChannelPane!
    private var window: NSWindow!

    override func setUp() async throws {
        Motion.forced = false
        pane = ChannelPane(role: .thread)
        let frame = NSRect(x: 0, y: 0, width: 760, height: 600)
        window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        pane.frame = frame
        window.contentView = pane
    }

    override func tearDown() async throws {
        window.contentView = nil
        Motion.forced = nil
    }

    private func book(_ reply: String, _ status: AgentStatus = .running) -> ChannelBook {
        let threads = ["t", "other"].map { id in
            AgentThread(id: id, title: "Work", projectTitle: nil, status: id == "t" ? status : .completed, model: "m", updatedAt: base, projectPath: steve.folder)
        }
        let said = { (id: String, reply: String) in
            [Exchange(id: id, asker: .you, askedAt: self.base, ask: "Check the page.", reply: reply, repliedAt: self.base.addingTimeInterval(5))]
        }
        return ChannelBook.build(
            kittens: [steve],
            threads: threads,
            transcripts: ["t": said("e", reply), "other": said("o", "Done.")],
            isReading: false,
            unreadable: 0,
            cantReachT3: false
        )
    }

    private func show(_ book: ChannelBook, thread: String = "t", opening: Bool = false) {
        pane.show(.thread(thread, in: .channel(.of(steve))), in: book, isNewSelection: opening)
        pane.layoutSubtreeIfNeeded()
    }

    private func finishTyping() {
        for _ in 0..<1_000 where pane.reveals.values.contains(where: { !$0.isCaughtUp }) { pane.tickStreamingReveals() }
    }

    private var onScreen: String? {
        pane.shownMessageRows.last { !$0.isYours }?.textBlocks.first?.string
    }

    func testAReplyYouOpenedPartWayIsNeverTypedOutAgainAsItGrows() throws {
        show(book(first), opening: true)
        XCTAssertEqual(onScreen, first, "what was written before you came is there at once")

        show(book(first + second))
        XCTAssertTrue(try XCTUnwrap(onScreen).hasPrefix(first))
        finishTyping()
        let read = try XCTUnwrap(onScreen)
        XCTAssertTrue(read.count > first.count)

        show(book(first + second + third))
        XCTAssertTrue(try XCTUnwrap(onScreen).hasPrefix(read), "it went back to [\(onScreen ?? "")]")
        finishTyping()
        XCTAssertTrue(try XCTUnwrap(onScreen).hasSuffix(third))
    }

    func testAFinishedReplyStaysPutWhenItsThreadGoesBackToWork() throws {
        show(book(first, .completed), opening: true)
        XCTAssertEqual(onScreen, first)

        show(book(first, .running))
        XCTAssertEqual(onScreen, first, "you'd read it already")

        show(book(first, .completed))
        show(book(first + second, .running))
        XCTAssertTrue(try XCTUnwrap(onScreen).hasPrefix(first), "only what's new is typed out")
        XCTAssertLessThan(try XCTUnwrap(onScreen).count, (first + second).count)
    }

    func testLeavingPartWayThroughAReplyNeverLeavesItCutWhenYouComeBack() throws {
        let whole = book(first + second)
        show(book(first), opening: true)
        show(whole)
        pane.tickStreamingReveals()
        XCTAssertLessThan(try XCTUnwrap(onScreen).count, (first + second).count - 1, "still being typed out")

        show(whole, thread: "other", opening: true)
        show(whole, opening: true)
        XCTAssertTrue(pane.reveals.values.allSatisfy(\.isCaughtUp), "nothing's left to finish it")
        XCTAssertEqual(onScreen?.trimmingCharacters(in: .whitespaces), (first + second).trimmingCharacters(in: .whitespaces))
    }

    func testRedrawingPartWayThroughAReplyCarriesOnFromWhereItWas() throws {
        show(book(first), opening: true)
        show(book(first + second))
        pane.tickStreamingReveals()
        let part = try XCTUnwrap(onScreen)
        XCTAssertLessThan(part.count, (first + second).count - 1)

        pane.restyle()
        XCTAssertEqual(onScreen, part, "neither all at once nor from the start")
        finishTyping()
        XCTAssertEqual(onScreen?.trimmingCharacters(in: .whitespaces), (first + second).trimmingCharacters(in: .whitespaces))
    }
}
