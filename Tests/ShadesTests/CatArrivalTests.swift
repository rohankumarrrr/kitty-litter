import AppKit
@testable import Shades
import TestSupport
import XCTest

@MainActor
final class CatArrivalTests: XCTestCase {
    func testPettingTheCatOnItsWayStopsItThereAndStillDoesWhatItWasComingFor() {
        let cat = CatController()
        let aside: CGFloat = cat.frame.minX > 400 ? -300 : 300
        var arrivals = 0
        cat.run(to: CGPoint(x: cat.frame.minX + aside, y: cat.frame.minY)) { arrivals += 1 }
        XCTAssertNotEqual(cat.destinationFrame, cat.frame, "it has somewhere to run to")

        _ = cat.pet()
        XCTAssertEqual(arrivals, 1, "an approval it was bringing you still asks")
        XCTAssertEqual(cat.destinationFrame, cat.frame, "beside where it stopped, not where it was going")

        _ = cat.pet()
        XCTAssertEqual(arrivals, 1, "and only once")
    }

    func testSendingTheCatSomewhereElseOnItsWayStillDoesWhatItWasComingFor() {
        Motion.forced = true
        defer { Motion.forced = nil }
        let cat = CatController()
        let aside: CGFloat = cat.frame.minX > 400 ? -100 : 100
        var done: [String] = []
        cat.run(to: CGPoint(x: cat.frame.minX + 3 * aside, y: cat.frame.minY)) { done.append("approval") }
        cat.run(to: CGPoint(x: cat.frame.minX + 2 * aside, y: cat.frame.minY)) { done.append("fix") }
        cat.run(to: CGPoint(x: cat.frame.minX + aside, y: cat.frame.minY))
        XCTAssertEqual(done, [], "still on its way")

        XCTAssertTrue(runMainLoop { cat.frame == cat.destinationFrame && !done.isEmpty })
        XCTAssertEqual(done, ["approval", "fix"], "once each, where it ends up")
    }
    func testUnpluggingTheDisplayTheCatIsRunningToBringsItToOneThatsStillThere() {
        Motion.forced = true
        defer { Motion.forced = nil }
        let cat = CatController()
        let aside: CGFloat = cat.frame.minX > 400 ? -300 : 300
        let kept = cat.frame.insetBy(dx: -50, dy: -50)
        var arrivals = 0
        cat.run(to: CGPoint(x: cat.frame.minX + aside, y: cat.frame.minY)) { arrivals += 1 }
        XCTAssertFalse(kept.contains(cat.destinationFrame), "it's on its way to the other one")

        cat.screensChanged(to: [kept])
        XCTAssertTrue(kept.contains(cat.destinationFrame), "it was still going to \(cat.destinationFrame), where there's nothing to show it")
        XCTAssertTrue(runMainLoop { arrivals > 0 })
        XCTAssertEqual(arrivals, 1, "what it was bringing you still comes")
        XCTAssertTrue(kept.contains(cat.frame))
    }
}
