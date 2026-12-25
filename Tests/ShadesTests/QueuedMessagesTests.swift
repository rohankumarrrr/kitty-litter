@testable import Shades
import ShadesContext
import ShadesCore
import XCTest

@MainActor
final class QueuedMessagesTests: XCTestCase {
    private let steve = Kitten(name: "Steve", role: "Design", covers: "Design", folder: "/k/steve")
    private let now = Date(timeIntervalSince1970: 1_795_000_000)
    private var sent: [(words: String, thread: String, files: [String])] = []
    private var answered: [[[String]]] = []

    override func setUp() async throws {
        sent = []
        answered = []
    }

    private func book(working: Set<String>, asking: Set<String> = []) -> ChannelBook {
        let threads = ["a", "b"].map { id in
            AgentThread(
                id: id, title: "Work \(id)", projectTitle: "Steve", status: working.contains(id) ? .running : .completed, model: "m",
                updatedAt: now, projectPath: "/k/steve", lastRunID: "run-\(id)"
            )
        }
        let said = Dictionary(uniqueKeysWithValues: threads.map { thread in
            (thread.id, [Exchange(id: "e-\(thread.id)", asker: .you, askedAt: now, ask: "Ask", reply: working.contains(thread.id) ? nil : "Done", repliedAt: now)])
        })
        let form = AnswerForm(parts: [.init(key: "where", text: "Which branch?", options: [], values: [], takesOwnWords: true)])
        let questions = asking.sorted().map { AgentQuestion(id: "q-\($0)", threadID: $0, threadTitle: "Work \($0)", text: "Which branch?", form: form) }
        return ChannelBook.build(
            kittens: [steve], threads: threads, transcripts: said, isReading: false, unreadable: 0, cantReachT3: false,
            waiting: Waiting(questions: questions, owners: Dictionary(uniqueKeysWithValues: questions.map { ($0.id, steve.id) }))
        )
    }

    private func at(_ thread: String?) -> ChannelSelection {
        thread.map { .thread($0, in: .channel(.of(steve))) } ?? .channel(.of(steve))
    }

    private func opened(_ thread: String, working: Set<String>) -> ChannelsView {
        let view = ChannelsView(frame: NSRect(x: 0, y: 0, width: 820, height: 560))
        view.onAction = { [weak self] action in
            if case .answer(_, let answers) = action { self?.answered.append(answers) }
            guard case .send(let words, .thread(let id, _, _), _, _, let files, _) = action else { return }
            self?.sent.append((words, id, files.map(\.name)))
        }
        view.show(book(working: working))
        view.select(at(thread))
        return view
    }

    private func queue(_ words: String, in view: ChannelsView) {
        view.threadPane.composer.textView.string = words
        view.threadPane.composer.textView.onCommandReturn?()
    }

    private func queue(_ words: String, with files: [String], in view: ChannelsView) {
        for name in files { view.threadPane.composer.attach([.bytes(Data(name.utf8), name: name)]) }
        queue(words, in: view)
    }

    private func queued(in view: ChannelsView) -> [String] {
        view.threadPane.composer.queuedMessages.map(\.text)
    }

    func testAQueueIsStillThereWhenYouComeBackToItsThread() {
        for elsewhere in ["b", nil] {
            let view = opened("a", working: ["a", "b"])
            queue("Then check the footer", in: view)
            queue("And the header", in: view)
            XCTAssertEqual(queued(in: view), ["Then check the footer", "And the header"])

            view.select(at(elsewhere))
            if elsewhere != nil { XCTAssertEqual(queued(in: view), [], "another thread's box shows a queue that isn't its own") }
            view.show(book(working: ["a", "b"]))
            view.select(at("a"))
            XCTAssertEqual(queued(in: view), ["Then check the footer", "And the header"], "going to \(elsewhere ?? "a channel") lost what you'd queued")
            XCTAssertTrue(sent.isEmpty, "and its run is still going")
        }
    }

    func testAQueueGoesToItsOwnThreadWhenTheRunEndsWhileYoureElsewhere() {
        for elsewhere in ["b", nil] {
            sent = []
            let view = opened("a", working: ["a", "b"])
            queue("Then check the footer", in: view)
            view.select(at(elsewhere))
            if elsewhere != nil { queue("Only for b", in: view) }
            view.show(book(working: ["b"]))
            XCTAssertEqual(sent.map(\.words), ["Then check the footer"], "at \(elsewhere ?? "a channel")")
            XCTAssertEqual(sent.map(\.thread), ["a"])
            view.show(book(working: ["b"]))
            XCTAssertEqual(sent.count, 1, "and only once")
            if elsewhere != nil { XCTAssertEqual(queued(in: view), ["Only for b"], "the one you're in keeps its own") }
        }
    }

    func testEveryFileYouQueuedGoesHoweverManyMessagesTheyWereIn() {
        let names = (1...13).map { "page-\($0).txt" }
        for elsewhere in ["a", "b"] {
            sent = []
            let view = opened("a", working: ["a", "b"])
            queue("Check these", with: Array(names[0..<7]), in: view)
            queue("And these", with: Array(names[7...]) + ["page-1.txt"], in: view)
            view.select(at(elsewhere))
            view.show(book(working: ["b"]))
            XCTAssertEqual(sent.map(\.words), ["Check these\nAnd these"])
            XCTAssertEqual(sent.flatMap(\.files), names, "each one once, from \(elsewhere)")
        }
    }

    func testAQueuedMessageNeverAnswersAQuestionThatCameUpAfterIt() throws {
        for isSentNow in [true, false] {
            sent = []
            let view = opened("a", working: ["a", "b"])
            queue("Then check the footer", in: view)
            view.show(book(working: ["a", "b"], asking: ["a"]))
            guard case .question? = view.threadPane.composer.target else { return XCTFail("the box points at the question now") }
            if isSentNow {
                try XCTUnwrap(view.threadPane.composer.queueView.rows.first).sendNow.onPress?()
            } else {
                view.show(book(working: ["b"], asking: ["a"]))
            }
            XCTAssertEqual(sent.map(\.words), ["Then check the footer"])
            XCTAssertEqual(sent.map(\.thread), ["a"])
            XCTAssertEqual(answered, [], "words you queued before it asked answered its question")
        }
    }

    func testEveryOrderOfLeavingComingBackAndTheRunEndingSendsItOnceToItsThread() {
        let steps = ["go to b", "go to the channel", "go to a", "a's run ends", "nothing changes"]
        for order in orders(of: steps) {
            sent = []
            var working: Set<String> = ["a", "b"]
            let view = opened("a", working: working)
            queue("Then check the footer", in: view)
            for step in order {
                switch step {
                case "go to b": view.select(at("b"))
                case "go to the channel": view.select(at(nil))
                case "go to a": view.select(at("a"))
                case "a's run ends":
                    working.remove("a")
                    view.show(book(working: working))
                default: view.show(book(working: working))
                }
                let waits = view.threadPane.composer.queuedMessages.count + view.threadPane.parkedQueues.values.map(\.count).reduce(0, +)
                XCTAssertEqual(waits + sent.count, 1, "\(order), at \"\(step)\": it was lost or doubled")
            }
            XCTAssertEqual(sent.map(\.words), ["Then check the footer"], "\(order)")
            XCTAssertEqual(sent.map(\.thread), ["a"], "\(order)")
        }
    }

    private func orders(of steps: [String]) -> [[String]] {
        guard steps.count > 1 else { return [steps] }
        return steps.indices.flatMap { index -> [[String]] in
            var rest = steps
            let first = rest.remove(at: index)
            return orders(of: rest).map { [first] + $0 }
        }
    }
}
