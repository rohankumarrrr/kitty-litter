@testable import Shades
import ShadesCore
import XCTest

final class SyncCommandTests: XCTestCase {
    func testItRunsTheNamedToolWithItsWordsAndNothingThroughAShell() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sync-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let made = folder.appendingPathComponent("made; touch other").path
        await SyncCommand.run(["/usr/bin/touch", made])
        XCTAssertTrue(FileManager.default.fileExists(atPath: made), "the word reached the tool whole")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 1, "nothing in a word ran as a command of its own")
    }

    func testAToolThatIsntAFullPathToSomethingThatRunsIsNeverRun() async throws {
        let made = FileManager.default.temporaryDirectory.appendingPathComponent("sync-\(UUID().uuidString)").path
        defer { try? FileManager.default.removeItem(atPath: made) }
        await SyncCommand.run(["touch", made])
        await SyncCommand.run(["/usr/bin/no-such-tool", made])
        await SyncCommand.run([])
        XCTAssertFalse(FileManager.default.fileExists(atPath: made))
    }

    func testOnlyAPlainFolderNameIsHandedOn() {
        for name in ["steve", "steve-pawsniak", "kitten_2", "v1.2"] { XCTAssertTrue(SyncCommand.isPlainName(name), name) }
        for name in ["--all", "-v", ".hidden", "", "a b", "a;b", "a/b", "$(id)", "a\nb"] { XCTAssertFalse(SyncCommand.isPlainName(name), name) }
    }

    func testTheCommandIsKeptInSettingsAndOneThatCantBeReadIsNone() throws {
        var settings = Settings()
        XCTAssertNil(settings.syncCommand, "off unless it's set")
        settings.syncCommand = ["/usr/bin/python3", "-I", "~/sync/kitten-sync.py", "--only"]
        XCTAssertEqual(try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(settings)).syncCommand, settings.syncCommand)
        let odd = try JSONDecoder().decode(Settings.self, from: Data(#"{"phone": true, "syncCommand": "rm -rf"}"#.utf8))
        XCTAssertNil(odd.syncCommand)
        XCTAssertTrue(odd.phone)
    }
}
