import ShadesCore
import XCTest

final class RunWorkTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    private func after(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }

    private func run(_ latest: RunWork.Latest? = nil, moved: Double = 10, _ checklist: [RunWork.ListedStep] = []) -> RunWork {
        RunWork(id: "r", startedAt: start, movedAt: after(moved), latest: latest, checklist: checklist)
    }

    func testWhatItsOnIsTheChecklistsStepThenTheKindOfStep() {
        let commands = RunWork.Latest(kind: .command, inARow: 3, since: after(4), endedAt: after(10.5))
        let list = [RunWork.ListedStep("Read it", state: .done), RunWork.ListedStep("Run the tests", state: .underWay, since: after(6)), RunWork.ListedStep("Ship it", state: .waiting, since: after(6))]
        XCTAssertEqual(run(commands, list).workingOn(at: after(11)), WorkingOn(run: "r", what: .step(2, of: 3, words: "Run the tests"), time: .on(since: after(6))))
        var between = list
        between[1].state = .done
        XCTAssertEqual(run(commands, between).workingOn(at: after(11)).what, .step(3, of: 3, words: "Ship it"), "between two steps it's on the next")
        between[2].state = .done
        XCTAssertEqual(run(commands, between).workingOn(at: after(11)), WorkingOn(run: "r", what: .kind(.command, isOne: false), time: .on(since: after(4))), "a checklist that's all done says nothing about now")
        XCTAssertEqual(run(RunWork.Latest(kind: .command, since: after(4))).workingOn(at: after(11)).what, .kind(.command, isOne: true))
        XCTAssertEqual(run().workingOn(at: after(11)), WorkingOn(run: "r", what: nil, time: .on(since: start)))
    }

    func testItsOnlyQuietWhenNothingIsUnderWayAndNothingHasMovedForAWhile() {
        let between = RunWork.Latest(kind: .command, since: after(4), endedAt: after(10))
        let quiet = WorkingOn.Time.quiet(since: after(10))
        XCTAssertEqual(run(between).workingOn(at: after(10.9)), WorkingOn(run: "r", what: .kind(.command, isOne: true), time: .on(since: after(4))))
        XCTAssertEqual(run(between).workingOn(at: after(12.9)), WorkingOn(run: "r", what: .thinking, time: .on(since: after(10))))
        XCTAssertEqual(run(between).workingOn(at: after(13)).time, quiet)
        XCTAssertEqual(run(RunWork.Latest(kind: .command, since: after(4))).workingOn(at: after(90)).time, .on(since: after(4)), "a long command says how long it's been instead")
        XCTAssertEqual(run(between, [RunWork.ListedStep("Run the tests", state: .underWay, since: after(6))]).workingOn(at: after(13)), WorkingOn(run: "r", what: .step(1, of: 1, words: "Run the tests"), time: quiet))
        XCTAssertEqual(run().workingOn(at: after(13)).time, quiet, "a run that never got going")
    }

    func testAListedStepIsOneShortPlainLine() {
        XCTAssertEqual(RunWork.ListedStep("  Run\n\tthe   tests\u{2028}now \u{202E}", state: .waiting).words, "Run the tests now")
        let long = RunWork.ListedStep(String(repeating: "word ", count: 60), state: .waiting).words
        XCTAssertEqual(long.count, RunWork.ListedStep.longest)
        XCTAssertTrue(long.hasSuffix("…"))
    }
}
