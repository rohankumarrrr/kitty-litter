import AppKit
@testable import Shades
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class WindowPictureTests: XCTestCase {
    private let pepper = Kitten(name: "Pepper", role: "Money", covers: "", folder: "/k/pepper", seesScreen: false)

    private var form: SettingsForm {
        SettingsForm(settings: Settings(), channels: [.init(id: .of(pepper), title: pepper.name)])
    }

    private struct Path: Hashable {
        var steps: [String] = []
    }

    private func makeController(stage: AppStage) -> AppController {
        let log = Log()
        let kittens = [pepper]
        let controller = AppController(
            dependencies: AppDependencies(
                backend: FakeBackend(),
                context: FakeContext(log: log),
                voice: FakeVoice(),
                inserter: FakeInserter(),
                keys: FakeKeys(),
                settings: Settings(),
                saveSettings: { _ in },
                kittens: { kittens },
                routerFolder: { "/shades/router" }
            ),
            stage: stage
        )
        stage.controller = controller
        return controller
    }

    private var moves: [(name: String, make: (ChannelsView) -> Void)] {
        let pepper = self.pepper
        let form = self.form
        return [
            ("open Routines", { $0.selectCustomSection(ChannelsView.routinesSectionID) }),
            ("open Usage", { $0.openUsage() }),
            ("open Settings", { $0.openSettings(form) }),
            ("close Settings", { $0.closeSettings() }),
            ("go to Activity", { $0.selectSection(.activity) }),
            ("go to Kittens", { $0.selectSection(.kittens) }),
            ("open Pepper", { $0.select(.channel(.of(pepper))) }),
            ("search", { XCTAssertTrue($0.perform(.search)) }),
        ]
    }

    func testAPictureOfTheWindowIsNeverTakenWhileItShowsAKittenThatRefusesIt() throws {
        let stage = AppStage(cat: CatController())
        let controller = makeController(stage: stage)
        let view = stage.channels.view
        let book = ChannelBook.build(kittens: [pepper], threads: [], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false)
        let moves = self.moves
        view.onHideSidebar = nil
        var shownPepper = 0
        var shownAPage = 0
        var searched = 0
        let steps = moves.map { move in Step<Path>(move.name) { Path(steps: $0.steps + [move.name]) } }
        let exploration = try explore(from: Path(), steps: steps, upTo: 3) { path in
            view.show(book)
            view.closeSettings()
            view.select(.activity)
            view.select(.channel(.of(pepper)))
            view.closeJump()
            for name in path.steps { moves.first { $0.name == name }?.make(view) }
            view.layoutSubtreeIfNeeded()
            let showsPepper = view.selection == .channel(.of(pepper)) && view.customPage == nil
            if showsPepper { shownPepper += 1 }
            if view.customPage != nil { shownAPage += 1 }
            if view.kittenPage.isHidden == showsPepper { return "Pepper's page is \(view.kittenPage.isHidden ? "hidden" : "showing") when it should be the other way" }
            if view.isJumpBoxOpen {
                searched += 1
                return controller.mayCaptureChannelsWindow() ? "a picture may be taken of words a search found" : nil
            }
            guard controller.mayCaptureChannelsWindow() == !showsPepper else {
                return showsPepper ? "a picture may be taken of Pepper's page" : "no picture may be taken of a page that isn't Pepper's"
            }
            return nil
        }
        XCTAssertNil(exploration.counterexample, "\(exploration.counterexample.map(\.description) ?? "")")
        XCTAssertGreaterThan(shownPepper, 0)
        XCTAssertGreaterThan(shownAPage, 0)
        XCTAssertGreaterThan(searched, 0)
    }

    func testOpeningSettingsFromAClosedWindowNeverCountsWhatsUnderItAsSeen() {
        let stage = AppStage(cat: CatController())
        let controller = makeController(stage: stage)
        let channels = stage.channels
        channels.window.alphaValue = 0
        channels.resize(to: ChannelsWindow.size, centeredIn: NSRect(x: -20_000, y: -20_000, width: 1_440, height: 900))
        defer { channels.window.close() }
        var seen: [ChannelSelection] = []
        channels.view.onSeen = { seen.append($0) }

        stage.showSettings(form, overMessages: false)
        XCTAssertTrue(channels.isOpen)
        XCTAssertTrue(channels.view.isSettingsOpen)
        XCTAssertEqual(seen, [], "it was never on the screen")
        XCTAssertEqual(channels.view.inWindowSettings.page.kittens.map(\.name), ["Pepper"], "and Settings still lists the kittens")

        channels.view.closeSettings()
        runMainLoop { !seen.isEmpty }
        XCTAssertEqual(seen, [.activity], "closing Settings shows it")
        withExtendedLifetime(controller) {}
    }

    func testClosingSettingsGoesBackToThePageItWasOpenedOver() {
        let stage = AppStage(cat: CatController())
        let view = stage.channels.view
        view.show(ChannelBook.build(kittens: [pepper], threads: [], transcripts: [:], isReading: false, unreadable: 0, cantReachT3: false))
        var opened = 0
        var closed = 0
        view.onUsageOpened = { opened += 1 }
        view.onUsageClosed = { closed += 1 }

        view.openUsage()
        XCTAssertEqual([opened, closed], [1, 0])
        view.openSettings(form)
        XCTAssertEqual([opened, closed], [1, 1], "Usage stops updating while Settings covers it")
        view.closeSettings()
        XCTAssertTrue(view.isUsageOpen)
        XCTAssertEqual([opened, closed], [2, 1], "and starts again when it's back")

        view.selectCustomSection(ChannelsView.routinesSectionID)
        view.openSettings(form)
        view.closeSettings()
        XCTAssertTrue(view.customPage === view.routinesPage)

        view.select(.channel(.of(pepper)))
        view.openSettings(form)
        view.closeSettings()
        XCTAssertNil(view.customPage)
        XCTAssertFalse(view.kittenPage.isHidden)
    }
}
