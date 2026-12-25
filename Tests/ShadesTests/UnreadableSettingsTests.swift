import Foundation
@testable import Shades
import ShadesCore
import XCTest

final class UnreadableSettingsTests: XCTestCase {
    private let chosen = Settings(
        quickModel: ModelChoice(provider: "claudeAgent", model: "claude-sonnet-5-5", effort: "low"),
        frontierModel: ModelChoice(provider: "codex", model: "gpt-6", effort: "high"),
        fallbackModel: ModelChoice(provider: "codex", model: "gpt-6", effort: "medium"),
        summaryModel: ModelChoice(provider: "claudeAgent", model: "claude-haiku-5-5", effort: "low"),
        quickMode: .autoAcceptEdits,
        frontierMode: .auto,
        privateApps: ["com.example.vault"],
        vocabulary: ["Pawsniak"],
        talkKey: .rightCommand,
        dictateKey: .rightControl,
        phone: true,
        notifyFinished: .on,
        doNotDisturb: true,
        channelNotifications: ["/k/steve": ChannelNotifications(mac: .needsYou, phone: .nothing)],
        textSize: .larger,
        openInMessages: false,
        messagesFont: "Georgia",
        followUpBehavior: .queue,
        lockdown: Lockdown(kitten: "/k/steve", thread: "t"),
        server: Server(address: URL(string: "https://box.example.ts.net")!, environmentID: "e-1", signInHost: "box", sendsScreen: true),
        phoneHub: PhoneHubSettings(address: URL(string: "https://box.example.ts.net:4798")!),
        syncCommand: ["/usr/bin/true"],
        privateFolders: PrivateFolders(["/code/secret"])
    )

    private func newFile() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder.appendingPathComponent("settings.json")
    }

    private func words(_ settings: Settings) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: Any])
    }

    private func write(_ settings: Settings, breaking key: String, to file: URL) throws -> Data {
        var words = try words(settings)
        words[key] = [["nothing": "reads this"]]
        let data = try JSONSerialization.data(withJSONObject: words)
        try data.write(to: file)
        return data
    }

    private func assertStrictest(_ settings: Settings, _ message: String = "", line: UInt = #line) {
        XCTAssertTrue(Settings.isPrivate("com.example.editor", in: settings.privateApps), message, line: line)
        XCTAssertTrue(Settings.isPrivate(nil, in: settings.privateApps), message, line: line)
        XCTAssertEqual(settings.lockdown, .holdingEverything, message, line: line)
        XCTAssertEqual(settings.quickMode, .approvalRequired, message, line: line)
        XCTAssertEqual(settings.frontierMode, .approvalRequired, message, line: line)
        XCTAssertEqual(settings.privateFolders, .unreadable, "every folder is private: \(message)", line: line)
        XCTAssertNil(settings.server, message, line: line)
        XCTAssertFalse(settings.phone, message, line: line)
    }

    func testOneValueThatCantBeReadLeavesEveryOtherSettingAsYouChoseIt() throws {
        let file = try newFile()
        let all = try words(chosen)
        let keys = all.keys.filter { $0 != "defaultModelsWhenSaved" }
        XCTAssertEqual(keys.count, 23, "every setting is broken in turn, so choose something for a new one here")
        for key in keys.sorted() {
            _ = try write(chosen, breaking: key, to: file)
            let read = Settings.load(from: file)
            XCTAssertEqual(read.couldntRead, key == "privateFolders" ? [] : [key], "the list of private folders keeps its own words when it can't be read, so nothing is lost")
            var kept = try words(read), wanted = all
            kept[key] = nil
            wanted[key] = nil
            XCTAssertEqual(kept as NSDictionary, wanted as NSDictionary, "\(key) took another setting with it")
        }
        try chosen.save(to: file)
        XCTAssertEqual(Settings.load(from: file), chosen)
    }

    func testAChoiceThatKeepsSomethingPrivateIsTheStrictestOneWhenItCantBeRead() throws {
        let file = try newFile()
        let checks: [(String, (Settings) -> Bool)] = [
            ("privateApps", { Settings.isPrivate("com.example.editor", in: $0.privateApps) }),
            ("lockdown", { $0.lockdown == .holdingEverything }),
            ("quickMode", { $0.quickMode == .approvalRequired }),
            ("frontierMode", { $0.frontierMode == .approvalRequired }),
            ("privateFolders", { $0.privateFolders != nil && $0.privateFolders?.folders == nil }),
            ("server", { $0.server == nil }),
            ("phone", { !$0.phone }),
        ]
        for (key, isStrict) in checks {
            XCTAssertFalse(isStrict(chosen), key)
            _ = try write(chosen, breaking: key, to: file)
            XCTAssertTrue(isStrict(Settings.load(from: file)), key)
            try Settings.load(from: file).saveKeepingWhatOnlyTheFlagsSet(to: file)
            XCTAssertTrue(isStrict(Settings.load(from: file)), "\(key) loosened once it was saved")
        }
    }

    func testAFileThatCantBeReadAtAllIsTheStrictestOfEverythingBeforeAndAfterItsSaved() throws {
        for broken in ["{", "", "not json", "[]", "null", #""settings""#] {
            let file = try newFile()
            try Data(broken.utf8).write(to: file)
            let read = Settings.load(from: file)
            XCTAssertEqual(read.couldntRead, [Settings.wholeFile], broken)
            assertStrictest(read, broken)

            var changed = read
            changed.textSize = .larger
            try changed.saveKeepingWhatOnlyTheFlagsSet(to: file)
            XCTAssertEqual(try Settings.unreadCopies(beside: file).map { try Data(contentsOf: $0) }, [Data(broken.utf8)], "what was there is kept")
            let next = Settings.load(from: file)
            assertStrictest(next, broken)
            XCTAssertEqual(next.textSize, .larger)
            XCTAssertEqual(next.couldntRead, [])
        }
    }

    func testAnEmptyValueIsntAChoiceForASettingThatNeedsOne() throws {
        let file = try newFile()
        for key in ["frontierMode", "quickMode", "privateApps"] {
            var words = try words(chosen)
            words[key] = NSNull()
            try JSONSerialization.data(withJSONObject: words).write(to: file)
            XCTAssertEqual(Settings.load(from: file).couldntRead, [key])
        }
        var words = try words(chosen)
        words["lockdown"] = NSNull()
        try JSONSerialization.data(withJSONObject: words).write(to: file)
        XCTAssertNil(Settings.load(from: file).lockdown, "nothing there is off")
        XCTAssertEqual(Settings.load(from: file).couldntRead, [])
    }

    func testARunningAppKeepsWhatItKnowsWhenItsFileBreaksUnderItButNeverWhatAFlagMayHaveMadeStricter() throws {
        let file = try newFile()
        try Data("{".utf8).write(to: file)
        try chosen.saveKeepingWhatOnlyTheFlagsSet(to: file)
        var wanted = chosen
        wanted.server?.sendsScreen = false
        wanted.privateFolders = .unreadable
        XCTAssertEqual(Settings.load(from: file), wanted)
    }

    func testAFolderListThatCantBeReadKeepsAKittensWorkFromTheSummaryModelToo() throws {
        let file = try newFile()
        _ = try write(chosen, breaking: "privateFolders", to: file)
        let folders = try XCTUnwrap(Settings.load(from: file).privateFolders)
        for folder in ["/k/steve", "/code/elsewhere", "/home/box/work"] {
            let thread = AgentThread(id: "t", title: "Work", projectTitle: "Steve", status: .completed, model: "m", updatedAt: .now, projectPath: folder)
            XCTAssertTrue(folders.holdsBack(thread), folder)
        }
    }

    func testEachFileItCouldntReadIsKeptAndNoneReplacesAnother() throws {
        let file = try newFile()
        for (count, broken) in ["{", "[1", "{\"phone\":"].enumerated() {
            try Data(broken.utf8).write(to: file)
            try Settings.load(from: file).saveKeepingWhatOnlyTheFlagsSet(to: file)
            try Settings.load(from: file).saveKeepingWhatOnlyTheFlagsSet(to: file)
            XCTAssertEqual(Settings.unreadCopies(beside: file).count, count + 1, "one for each break, not for each save")
        }
        XCTAssertEqual(try Settings.unreadCopies(beside: file).map { try String(contentsOf: $0, encoding: .utf8) }, ["{", "[1", "{\"phone\":"])
    }

    func testAFileYouMendedByHandIsKeptWhenSettingsReadBeforeThatAreSavedOverIt() throws {
        let file = try newFile()
        try Data("{".utf8).write(to: file)
        var running = Settings.load(from: file)
        try chosen.save(to: file)
        let mended = try Data(contentsOf: file)
        running.doNotDisturb = true
        try running.saveKeepingWhatOnlyTheFlagsSet(to: file)
        XCTAssertEqual(try Settings.unreadCopies(beside: file).map { try Data(contentsOf: $0) }, [Data("{".utf8), mended])

        running.areSaved()
        try running.saveKeepingWhatOnlyTheFlagsSet(to: file)
        XCTAssertEqual(Settings.unreadCopies(beside: file).count, 2, "what it saved itself needs no copy")
    }

    @MainActor
    func testEveryWayOfSavingKeepsWhatItCouldntRead() throws {
        let saves: [(String, (Settings, URL) throws -> Void)] = [
            ("the app", { try $0.saveKeepingWhatOnlyTheFlagsSet(to: $1) }),
            ("a flag", { _ = try DevFlags.keepSyncCommand(["/usr/bin/true"], in: $1) }),
            ("the move to full access", { Settings.moveKittensToFullAccessOnce(in: $1.deletingLastPathComponent()) }),
        ]
        for (name, save) in saves {
            let file = try newFile()
            let before = try write(chosen, breaking: "textSize", to: file)
            try save(Settings.load(from: file), file)
            XCTAssertNotEqual(try Data(contentsOf: file), before, "\(name) saved")
            XCTAssertEqual(try Settings.unreadCopies(beside: file).map { try Data(contentsOf: $0) }, [before], name)
            XCTAssertEqual(Settings.load(from: file).vocabulary, chosen.vocabulary, name)
        }

        let file = try newFile()
        try chosen.save(to: file)
        try chosen.save(to: file)
        XCTAssertEqual(Settings.unreadCopies(beside: file), [], "a file it can read leaves no copy")
    }

    func testStartingUpLeavesAValueItCantReadWhereItIsForANewerCopyToRead() throws {
        let file = try newFile()
        let before = try write(chosen, breaking: "defaultModelsWhenSaved", to: file)
        var broken = try XCTUnwrap(JSONSerialization.jsonObject(with: before) as? [String: Any])
        broken["textSize"] = "enormous"
        let written = try JSONSerialization.data(withJSONObject: broken)
        try written.write(to: file)
        Settings.saveModelsMovedToNewDefaults(in: file)
        XCTAssertEqual(try Data(contentsOf: file), written)
    }

    func testAFileItMayNotOpenIsKeptWholeAndWhatYouChangeIsStillSaved() throws {
        let file = try newFile()
        try chosen.save(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        var strict = Settings.load(from: file)
        assertStrictest(strict)
        strict.textSize = .larger
        try strict.saveKeepingWhatOnlyTheFlagsSet(to: file)
        assertStrictest(Settings.load(from: file))
        XCTAssertEqual(Settings.load(from: file).textSize, .larger)

        let copy = try XCTUnwrap(Settings.unreadCopies(beside: file).first)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: copy.path)
        XCTAssertEqual(Settings.load(from: copy), chosen)
    }

    func testAFileItCantKeepACopyOfIsNeverWrittenOver() throws {
        let file = try newFile()
        try Data("{".utf8).write(to: file)
        let folder = file.deletingLastPathComponent().path
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder) }
        XCTAssertThrowsError(try chosen.save(to: file))
        XCTAssertEqual(try Data(contentsOf: file), Data("{".utf8))
    }

    func testAFirstRunIsTheUsualChoices() throws {
        XCTAssertEqual(Settings.load(from: try newFile()), Settings())
    }

    private func finding(_ facts: HealthFacts) -> HealthFinding? {
        HealthCheck.findings(from: facts).first { $0.check == HealthCheck.settings }
    }

    func testTheSelfCheckSaysWhatHoldsNowAndWhatWouldFromTheNextStart() throws {
        XCTAssertNil(finding(HealthFacts()))
        let cases: [(HealthFacts, problem: String, fix: String)] = [
            (HealthFacts(settingsNotRead: ["lockdown", "textSize"], settingsBrokenOnDisk: ["lockdown", "textSize"]), "I couldn't read lockdown and textSize in settings.json when I started", "choose them again"),
            (HealthFacts(settingsNotRead: [Settings.wholeFile], settingsBrokenOnDisk: [Settings.wholeFile]), "strictest choices", "--phone-hub, --server and --sync-command"),
            (HealthFacts(settingsNotRead: ["server"], settingsBrokenOnDisk: ["server"]), "server", "Only --server can"),
            (HealthFacts(settingsNotRead: ["fallbackModel"], settingsBrokenOnDisk: ["fallbackModel"]), "fallbackModel", "only in the file"),
            (HealthFacts(settingsNotRead: [Settings.wholeFile]), "when I started", "Quit me and open me again"),
            (HealthFacts(settingsBrokenOnDisk: [Settings.wholeFile]), "I'm still using what you chose, but from my next start", "choose them again"),
            (HealthFacts(unreadSettingsKept: ["settings.broken.json"]), "changed when I last saved them", "settings.broken.json"),
        ]
        for (facts, problem, fix) in cases {
            let found = try XCTUnwrap(finding(facts))
            XCTAssertTrue(found.problem?.contains(problem) == true, "\(found.problem ?? "nothing") doesn't say \(problem)")
            XCTAssertTrue(found.fix?.contains(fix) == true, "\(found.fix ?? "nothing") doesn't say \(fix)")
            XCTAssertTrue(HealthCheck.report([found], pid: 1, version: "v", at: .now).ok, "an install isn't rolled back for it")
        }
        let onlyOnDisk = try XCTUnwrap(finding(HealthFacts(settingsBrokenOnDisk: [Settings.wholeFile])))
        XCTAssertFalse(onlyOnDisk.problem?.contains("Lockdown holds") == true, "it never says a choice holds that isn't the one in use")
    }

    func testTheSelfCheckReadsTheFileAndWhatWasKeptOfIt() async throws {
        let file = try newFile()
        _ = try write(chosen, breaking: "textSize", to: file)
        var facts = await SystemHealth.facts(settingsFile: file)
        XCTAssertEqual(facts.settingsBrokenOnDisk, ["textSize"])
        XCTAssertEqual(facts.unreadSettingsKept, [])
        try Settings.load(from: file).save(to: file)
        facts = await SystemHealth.facts(settingsFile: file)
        XCTAssertEqual(facts.settingsBrokenOnDisk, [])
        XCTAssertEqual(facts.unreadSettingsKept, ["settings.broken.json"])
    }
}
