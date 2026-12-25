@testable import ShadesCore
import XCTest

final class PrivateMarksTests: XCTestCase {
    private var home: URL!
    private var kettle: URL!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("marks-\(UUID().uuidString)")
        kettle = home.appendingPathComponent("kettle")
        try FileManager.default.createDirectory(at: kettle, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: home)
    }

    private func write(_ text: String, to path: String) throws {
        let file = home.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    private func repository(at path: String, _ remotes: String...) throws {
        let config = remotes.enumerated().map { "[remote \"r\($0.offset)\"]\n\turl = \($0.element)\n" }
        try write("[core]\n\tbare = false\n" + config.joined(), to: path + "/.git/config")
    }

    private func marks(_ folders: String..., limit: Int = PrivateMarks.mostToLookAt, home top: String = "/nobody") throws -> PrivateMarks {
        PrivateMarks(try XCTUnwrap(PrivateFolders(folders.map { home.appendingPathComponent($0).path })), lookingAtMost: limit, home: top)
    }

    private func there(_ path: String, _ repositories: String..., otherFolders: [String]? = []) -> ProjectFolder {
        ProjectFolder(path: path, repositories: repositories, otherFolders: otherFolders)
    }

    private func answer(_ marks: PrivateMarks, _ project: ProjectFolder?, worktree: String? = nil, on mac: String? = nil) -> Bool? {
        marks.isPrivate(project, folders: [project?.path, worktree].compactMap { $0 }, on: mac)
    }

    func testEveryWayOfWritingARemoteIsTheSameRepository() throws {
        let ways = [
            "https://github.com/someone/teapot.git", "https://github.com/someone/teapot", "git@github.com:someone/teapot.git", "ssh://git@github.com:22/Someone/Teapot.git/",
            "https://token@GitHub.com/someone/TEAPOT.GIT", "\"https://github.com/someone/teapot\" ; ours", "https://github.com/someone/teapot # ours", "https://github.com/someone/tea%70ot",
        ]
        for way in ways {
            try repository(at: "kettle", way)
            XCTAssertEqual(answer(try marks("kettle"), there("/srv/work/copy", "github.com/someone/teapot")), true, way)
            XCTAssertEqual(answer(try marks("kettle"), there("/srv/work/copy", "github.com/someone/garden")), false, way)
        }
    }

    func testAForkCountsByEachOfItsRemotesOnEitherSide() throws {
        try repository(at: "kettle", "https://github.com/someone/teapot", "https://github.com/upstream/samovar")
        let both = try marks("kettle")
        XCTAssertEqual(answer(both, there("/srv/a", "github.com/upstream/samovar")), true)
        XCTAssertEqual(answer(both, there("/srv/a", "github.com/upstream/other", "github.com/someone/teapot")), true)
        XCTAssertEqual(answer(both, there("/srv/a", "github.com/upstream/other", "github.com/someone/other")), false)
    }

    func testARepositoryAroundAPrivateFolderOrInsideOneCounts() throws {
        try repository(at: "", "https://github.com/someone/house")
        try repository(at: "kettle/a/b/spout", "https://github.com/someone/spout")
        try write("ref: refs/heads/main", to: "kettle/lid.git/HEAD")
        try write("[remote \"origin\"]\n\turl = https://github.com/someone/lid\n", to: "kettle/lid.git/config")
        for name in ["objects", "refs"] { try FileManager.default.createDirectory(at: kettle.appendingPathComponent("lid.git/\(name)"), withIntermediateDirectories: true) }
        let found = try marks("kettle")
        for name in ["house", "spout", "lid"] { XCTAssertEqual(answer(found, there("/srv/work", "github.com/someone/\(name)")), true, name) }
        XCTAssertEqual(answer(found, there("/srv/work", "github.com/someone/garden")), false)
    }

    func testAWorktreeASubmoduleAndALinkedFolderLeadToTheirRepositories() throws {
        try repository(at: "main", "https://github.com/someone/teapot")
        try write("gitdir: \(home.path)/main/.git/worktrees/kettle\n", to: "kettle/.git")
        XCTAssertEqual(answer(try marks("kettle"), there("/srv/work", "github.com/someone/teapot")), true, "a worktree")

        try write("[remote \"origin\"]\n\turl = ../lid.git\n", to: "main/.git/modules/lid/config")
        try write("gitdir: ../.git/modules/lid\n", to: "main/lid/.git")
        XCTAssertEqual(answer(try marks("main/lid"), there("/srv/work", "github.com/someone/lid")), true, "a submodule")

        try FileManager.default.createSymbolicLink(at: home.appendingPathComponent("link"), withDestinationURL: home.appendingPathComponent("main"))
        let linked = try marks("link")
        XCTAssertEqual(answer(linked, there("/srv/work", "github.com/someone/teapot")), true, "a link to it")
        XCTAssertEqual(answer(linked, there("/srv/main", "github.com/someone/garden")), true, "by the name of what it leads to")
        XCTAssertEqual(answer(linked, there("/srv/link", "github.com/someone/garden")), true, "and by its own")
    }

    func testAPrivateFoldersNameAnywhereInThePathCountsHoweverItsWritten() throws {
        let plain = try marks("kettle")
        for path in ["/srv/kettle", "/srv/Kettle/app", "/srv/garden/tools/KETTLE", "/home/someone/kettle", "/home/kettle/Kettle/app", "/root/kettle"] {
            XCTAssertEqual(answer(plain, there(path, "github.com/someone/garden")), true, path)
        }
        XCTAssertEqual(answer(plain, there("/srv/garden", "github.com/someone/garden"), worktree: "/srv/worktrees/kettle/one"), true, "its worktree")
        for path in ["/srv/kettle-notes", "/srv/mykettle", "/srv/ket/tle"] {
            XCTAssertEqual(answer(plain, there(path, "github.com/someone/garden")), false, path)
        }
        for path in ["/home/kettle", "/home/kettle/garden", "/home/Kettle/work/garden", "/Users/kettle/garden"] {
            XCTAssertEqual(answer(plain, there(path, "github.com/someone/garden")), false, "the server account's own name: \(path)")
        }
        try FileManager.default.createDirectory(at: home.appendingPathComponent("root"), withIntermediateDirectories: true)
        let root = try marks("root")
        for (path, isPrivate) in ["/root": false, "/root/garden": false, "/home/root/garden": false, "/root/Root/garden": true, "/srv/root/garden": true, "/home/someone/root": true] {
            XCTAssertEqual(answer(root, there(path, "github.com/someone/garden")), isPrivate, path)
        }
        let accented = PrivateMarks(try XCTUnwrap(PrivateFolders([home.path + "/caf\u{e9}"])))
        XCTAssertEqual(answer(accented, there("/srv/cafe\u{301}", "github.com/someone/garden")), true, "an accent stored the other way")
    }

    func testACloneOfARepositoryCalledWhatAPrivateFolderIsCountsWhereverItSits() throws {
        for hasRepository in [false, true] {
            if hasRepository { try repository(at: "kettle", "https://github.com/someone/teapot") }
            let found = try marks("kettle")
            for name in ["kettle", "Kettle", "KETTLE.git"] {
                XCTAssertEqual(answer(found, there("/srv/work", "github.com/someone/\(name)")), true, name)
            }
            XCTAssertEqual(answer(found, there("/srv/work", "github.com/upstream/garden", "github.com/someone/kettle")), true, "its own origin")
            XCTAssertEqual(answer(found, there("/srv/work", "github.com/kettle/garden")), false, "an account's name isn't a repository's")
            XCTAssertEqual(answer(found, there("/srv/work", "github.com/someone/kettle-notes")), false)
        }
    }

    func testAServerFolderThisMacCantTellIsHeldBack() throws {
        try repository(at: "kettle", "https://github.com/someone/teapot")
        let whole = try marks("kettle")
        XCTAssertNil(answer(whole, nil), "no project")
        XCTAssertNil(answer(whole, there("/srv/work")), "no repository")
        XCTAssertNil(answer(whole, there("/srv/work", "github.com/someone/garden", otherFolders: ["/srv/more"])), "folders of its own elsewhere")
        XCTAssertNil(answer(whole, there("/srv/work", "github.com/someone/garden", otherFolders: nil)), "a list of them it can't read")
        XCTAssertEqual(answer(whole, there("/srv/work", "github.com/someone/teapot", otherFolders: ["/srv/more"])), true)
    }

    func testWhileAPrivateFolderCantBeReadEveryServerFolderThisMacCantPlaceIsHeldBack() throws {
        let garden = there("/srv/work", "github.com/someone/garden")
        let include = "[include]\n\tpath = ~/more\n", rewritten = "[url \"https://github.com/someone/\"]\n\tinsteadOf = mine:\n"
        for config in [include, "[includeIf \"onbranch:main\"]\n\tpath = more\n", rewritten, "[remote \"origin\"\n", "[remote \"origin\"]\n\turl = \"https://github.com/a\\\\b\"\n", "[alias]\n\tx = \\\n[remote]\n"] {
            try write(config, to: "kettle/.git/config")
            let found = try marks("kettle")
            XCTAssertNil(answer(found, garden), config)
            XCTAssertEqual(answer(found, garden, on: home.path + "/garden"), false, "one this Mac placed: \(config)")
            XCTAssertNil(answer(found, garden, on: home.path), "unless a private folder sits inside it")
        }
        try FileManager.default.removeItem(at: kettle.appendingPathComponent(".git/config"))
        XCTAssertNil(answer(try marks("kettle"), garden), "no settings at all")
        try FileManager.default.removeItem(at: kettle.appendingPathComponent(".git"))
        XCTAssertEqual(answer(try marks("kettle"), garden), false, "one that simply has no repository goes by its name")
        XCTAssertNil(answer(try marks("kettle", "gone"), garden), "a missing one")
        XCTAssertEqual(answer(try marks("kettle", "gone"), there("/srv/gone", "github.com/someone/garden")), true, "still known by its name")
    }

    func testTheLookInsideAPrivateFolderEndsAndNeverGoesThroughTheHomeFolder() throws {
        for name in 0..<30 { try write("", to: "kettle/files/\(name)") }
        let garden = there("/srv/work", "github.com/someone/garden")
        XCTAssertEqual(answer(try marks("kettle", limit: 31), garden), false)
        XCTAssertNil(answer(try marks("kettle", limit: 30), garden), "one too many")
        XCTAssertNil(answer(try marks("kettle", home: kettle.path), garden), "the home folder")
        XCTAssertNil(answer(try marks("kettle", home: kettle.path + "/someone"), garden), "above it")
        try write("", to: "Library/Mail/x")
        XCTAssertNil(answer(try marks("Library/Mail", home: home.path), garden), "in its Library")
        XCTAssertEqual(answer(try marks("kettle", home: home.path), garden), false, "but a folder of yours in it is fine")
    }

    func testAnEmptyListMarksNothing() throws {
        let none = PrivateMarks(try XCTUnwrap(PrivateFolders([])))
        XCTAssertEqual(answer(none, there("/srv/work", "github.com/someone/garden")), false)
        XCTAssertEqual(none, PrivateMarks(try XCTUnwrap(PrivateFolders([])), home: "/"))
    }
}
