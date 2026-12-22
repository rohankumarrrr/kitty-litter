import Foundation
@testable import ShadesCore
import XCTest

final class DefaultModelTests: XCTestCase {
    private let opus55 = ModelChoice(provider: "claudeAgent", model: "claude-opus-5-5", effort: "xhigh")

    private func settingsFile(_ saved: [String: Any]) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("settings.json")
        try JSONSerialization.data(withJSONObject: saved).write(to: file)
        return file
    }

    private func json(_ model: ModelChoice) -> [String: String] {
        ["provider": model.provider, "model": model.model, "effort": model.effort]
    }

    private func models(in settings: Settings) -> [String: ModelChoice] {
        Dictionary(uniqueKeysWithValues: Mirror(reflecting: settings).children.compactMap { child in
            (child.value as? ModelChoice).flatMap { model in child.label.map { ($0, model) } }
        })
    }

    private func repoFile(_ path: String) throws -> String {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: repo.appendingPathComponent(path), encoding: .utf8)
    }

    func testAFileSavedWithOpus55AsTheDefaultMovesToTheDefaultNowAtLaunchAndKeepsItsEffort() throws {
        let file = try settingsFile(["quickModel": json(opus55), "frontierModel": ["provider": "claudeAgent", "model": "claude-opus-5-5", "effort": "max"], "vocabulary": ["Pawsniak"]])
        Settings.saveModelsMovedToNewDefaults(in: file)

        let written = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        XCTAssertEqual(written["quickModel"] as? [String: String], json(.quick), "written at launch, so the file says so before anything changes")
        XCTAssertEqual(written["frontierModel"] as? [String: String], ["provider": ModelChoice.frontier.provider, "model": ModelChoice.frontier.model, "effort": "max"])
        XCTAssertEqual(written["vocabulary"] as? [String], ["Pawsniak"])
    }

    func testAModelYouPickedStaysEvenWhenItWasOnceTheDefault() throws {
        let sonnet = ModelChoice(provider: "claudeAgent", model: "claude-sonnet-5-5", effort: "high")
        let file = try settingsFile(["quickModel": json(sonnet), "frontierModel": json(opus55)])
        Settings.saveModelsMovedToNewDefaults(in: file)
        var settings = Settings.load(from: file)
        XCTAssertEqual(settings.quickModel, sonnet)
        XCTAssertEqual(settings.frontierModel, .frontier)

        settings.frontierModel = opus55
        try settings.save(to: file)
        let picked = try Data(contentsOf: file)
        Settings.saveModelsMovedToNewDefaults(in: file)
        XCTAssertEqual(Settings.load(from: file).frontierModel, opus55, "going back to Opus 5.5 yourself lasts past a restart")
        XCTAssertEqual(try Data(contentsOf: file), picked)
    }

    func testEveryModelSettingLeftOnItsDefaultFollowsTheNextOne() throws {
        let retired = ModelChoice(provider: "retired", model: "retired-1", effort: "low")
        let defaults = models(in: Settings())
        XCTAssertFalse(defaults.isEmpty)
        for (setting, current) in defaults {
            let written = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(Settings())) as? [String: Any])
            XCTAssertEqual(
                (written["defaultModelsWhenSaved"] as? [String: [String: String]])?[setting], json(current),
                "Add \(setting) to Settings.defaultModels, or a new default never reaches a saved \(setting)."
            )

            let untouched = try settingsFile([setting: json(retired), "defaultModelsWhenSaved": [setting: json(retired)]])
            XCTAssertEqual(models(in: .load(from: untouched))[setting], current, "Read \(setting) with `model(_:default:)` in Settings.init(from:).")

            let withItsOwnEffort = try settingsFile([setting: ["provider": "retired", "model": "retired-1", "effort": "max"], "defaultModelsWhenSaved": [setting: json(retired)]])
            XCTAssertEqual(models(in: .load(from: withItsOwnEffort))[setting], ModelChoice(provider: current.provider, model: current.model, effort: "max"))
        }
    }

    func testThePhoneHubStartsOnTheSameModelsAsTheMac() throws {
        let hub = try repoFile("hub/src/router.mjs")
        for (name, model) in [("QUICK", ModelChoice.quick), ("FRONTIER", .frontier), ("FALLBACK", .fallback)] {
            let line = "export const DEFAULT_\(name)_MODEL = { provider: '\(model.provider)', model: '\(model.model)', effort: '\(model.effort)' };"
            XCTAssertTrue(hub.contains(line), "hub/src/router.mjs has another default than ModelChoice in Agent.swift. Make it `\(line)`")
        }
    }

    func testTheReadmeNamesTheDefaultModel() throws {
        XCTAssertEqual(ModelChoice.quick, .frontier, "README.md says one model is the default for both. Say each, and check each here.")
        let parts = ModelChoice.quick.model.split(separator: "-")
        let name = "\(parts[1].capitalized) \(parts.dropFirst(2).joined(separator: ".")) on \(ModelChoice.quick.effort) is the default"
        XCTAssertNotNil(try repoFile("README.md").range(of: name, options: .caseInsensitive), "README.md names another default model. Make it say \"\(name)\".")
    }
}
