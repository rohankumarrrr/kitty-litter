import ShadesCore
import XCTest

final class FolderPathTests: XCTestCase {
    private func quickest(_ path: String) -> Duration {
        (0..<20).map { _ in
            let started = SuspendingClock.now
            _ = FolderPath.standard(path)
            return SuspendingClock.now - started
        }.min() ?? .zero
    }

    func testAFolderOnALinuxServerIsComparedWithoutLookingForItOnThisMac() {
        let here = quickest("/Users/nobody-here/kittens/clawde")
        XCTAssertLessThan(
            quickest("/home/nobody-here/kittens/clawde"),
            here * 100,
            "a look under /home waits for macOS's automounter, about 10 ms each, and a folder is compared for every thread"
        )
    }

    func testTheSameFolderWrittenAnotherWayIsTheSameFolder() {
        for written in ["/k/steve", "/k/steve/", "/k//steve", "/k/./steve", "/k/clawde/../steve"] {
            XCTAssertEqual(FolderPath.standard(written), "/k/steve", written)
        }
        XCTAssertEqual(FolderPath.standard("/private/tmp"), FolderPath.standard("/tmp"))
        XCTAssertNotEqual(FolderPath.standard("/k/steve"), FolderPath.standard("/k/steven"))
    }
}
