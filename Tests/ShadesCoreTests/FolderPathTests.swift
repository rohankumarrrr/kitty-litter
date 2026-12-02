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

    func testEveryPathIsStandardizedAsFoundationDoes() {
        let home = NSHomeDirectory()
        let temp = NSTemporaryDirectory()
        let paths = [
            "/", "", "kittens/x", "~/kittens", "/..", "/../a", "/a/b/..", "/a/./b", "/a//b", "/a/b/", "/a/b//", "/a b/c", "/a/%20b", "/a/b?c#d", "/a/..b/c...", "/a/.b", "/A/b",
            "/tmp", "/tmp/", "/private", "/private/", "/private/tmp", "/private/tmp/nothing-here", "/private/etc", "/private/nothing-here", "/privately/a", "/Private/tmp", "/var/folders", "/private/var/folders",
            temp, "/private" + temp, home, home + "/", home + "//kittens/./x/../y/", home + "/kittens/\u{e9}", home + "/kittens/e\u{301}", "/Applications/Shades.app", "/etc", "/home", "/home/nobody-here/a",
        ]
        for path in paths {
            XCTAssertEqual(FolderPath.standard(path), URL(fileURLWithPath: path).standardizedFileURL.path, path)
        }
    }

    func testTheSameFolderWrittenAnotherWayIsTheSameFolder() {
        for written in ["/k/steve", "/k/steve/", "/k//steve", "/k/./steve", "/k/clawde/../steve"] {
            XCTAssertEqual(FolderPath.standard(written), "/k/steve", written)
        }
        XCTAssertEqual(FolderPath.standard("/private/tmp"), FolderPath.standard("/tmp"))
        XCTAssertNotEqual(FolderPath.standard("/k/steve"), FolderPath.standard("/k/steven"))
    }
}
