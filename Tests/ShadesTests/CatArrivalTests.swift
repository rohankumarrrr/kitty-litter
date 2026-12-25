import AppKit
@testable import Shades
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
}
