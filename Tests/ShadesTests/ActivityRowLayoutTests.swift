import AppKit
@testable import Shades
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class ActivityRowLayoutTests: XCTestCase {
    private let steve = Kitten(name: "Steve", role: "Professional", covers: "", folder: "/k/steve")
    private let at = Date(timeIntervalSince1970: 1_000_000)
    private let forced = Motion.forced

    override func setUp() async throws { Motion.forced = false }
    override func tearDown() async throws { Motion.forced = forced }

    private func waitingBook() -> ChannelBook {
        let entries = (1...2).map { index in
            InboxEntry(
                id: "dec-\(index)",
                kind: .decision,
                text: "Merge pull request \(index)? Its tests pass and it only touches the docs.",
                threadID: "t\(index)",
                threadTitle: "Steve: Task \(index)",
                at: at.addingTimeInterval(TimeInterval(-60 * index))
            )
        }
        let threads = (1...2).map { index in
            AgentThread(id: "t\(index)", title: "Steve: Task \(index)", projectTitle: "Steve", status: .completed, model: "m", updatedAt: at, projectPath: "/k/steve")
        }
        return ChannelBook.build(
            kittens: [steve],
            threads: threads,
            transcripts: Dictionary(uniqueKeysWithValues: threads.map { ($0.id, []) }),
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            waiting: Waiting(reports: entries),
            now: at
        )
    }

    func testRowsMadeAsTheSidebarMovesAreLaidOutOnlyAtTheirColumnWithEveryButtonInsideAndPressable() throws {
        let channels = ChannelsWindow()
        defer { channels.window.close() }
        channels.window.setFrame(NSRect(x: -20_000, y: -20_000, width: 1120, height: 800), display: false)
        channels.view.show(waitingBook(), selecting: .channel(.kitten(steve.folder)))
        channels.window.orderFrontRegardless()
        channels.view.layoutSubtreeIfNeeded()
        var actions: [MessagesAction] = []
        channels.view.onAction = { actions.append($0) }

        channels.view.selectSection(.activity)

        let page = channels.view.activityPage
        func column() -> CGFloat { PageShell.column(in: page.shell.bounds.width).width }
        var narrowest = CGFloat.greatestFiniteMagnitude
        let settled = runMainLoop {
            page.boardViews.forEach { narrowest = min(narrowest, $0.bounds.width) }
            return page.frame.width == channels.view.panel.width
                && !page.boardViews.isEmpty
                && page.boardViews.allSatisfy { abs($0.bounds.width - column()) < 0.5 }
        }
        XCTAssertTrue(settled, "Activity settles at its column")
        channels.view.layoutSubtreeIfNeeded()
        XCTAssertGreaterThanOrEqual(narrowest, column() - 0.5, "a board is never laid out narrower than its column, even while the sidebar moves")

        let rows = page.allBoardRows
        XCTAssertEqual(rows.map(\.rowID).sorted(), ["dec-1", "dec-2"])
        for row in rows {
            let board = try XCTUnwrap(row.superview)
            XCTAssertLessThanOrEqual(row.frame.maxX, board.bounds.width + 0.5, "\(row.rowID) fits its board")
            for button in row.buttons + [row.overflowButton].compactMap({ $0 }) {
                XCTAssertFalse(button.frame.isEmpty, "\(row.rowID)'s \(button.accessibilityLabel() ?? "") has a size")
                XCTAssertTrue(row.bounds.contains(button.frame), "\(row.rowID)'s \(button.accessibilityLabel() ?? "") at \(button.frame) sits inside its row \(row.bounds)")
            }
        }

        let first = try XCTUnwrap(rows.first { $0.rowID == "dec-1" })
        let done = try XCTUnwrap(first.buttons.first { $0.accessibilityLabel() == "Done" })
        XCTAssertTrue(try Press.hit(done) === done, "a click at Done's centre lands on Done")
        try Press.click(done)
        XCTAssertEqual(actions, [.inbox(.done(waitingBook().card("dec-1")))])

        let second = try XCTUnwrap(rows.first { $0.rowID == "dec-2" })
        let reply = try XCTUnwrap(second.buttons.first { $0.accessibilityLabel() == "Reply" })
        XCTAssertTrue(try Press.hit(reply) === reply, "a click at Reply's centre lands on Reply")
        try Press.key(" ", on: reply)
        XCTAssertEqual(channels.view.selection.thread, "t2", "Space on Reply opens its thread to reply")
    }
}
