@testable import Shades
import AppKit
import ShadesCore
import XCTest

@MainActor
final class ReturnKeysTests: XCTestCase {
    private let steve = Kitten(name: "Steve", role: "Design", covers: "Design", folder: "/k/steve")
    private let now = Date(timeIntervalSince1970: 1_795_000_000)

    private func opened(_ usual: FollowUpBehavior, sent: @escaping (_ words: String, _ isTheOtherWay: Bool) -> Void) -> ChannelsView {
        let thread = AgentThread(id: "a", title: "Work", projectTitle: "Steve", status: .running, model: "m", updatedAt: now, projectPath: "/k/steve", lastRunID: "run")
        var waiting = Waiting()
        waiting.followUpBehavior = usual
        let book = ChannelBook.build(
            kittens: [steve], threads: [thread],
            transcripts: ["a": [Exchange(id: "e", asker: .you, askedAt: now, ask: "Ask", reply: nil, repliedAt: nil)]],
            isReading: false, unreadable: 0, cantReachT3: false, waiting: waiting
        )
        let view = ChannelsView(frame: NSRect(x: 0, y: 0, width: 820, height: 560))
        view.onAction = { action in
            if case .send(let words, _, _, _, _, let alternate) = action { sent(words, alternate) }
        }
        view.show(book)
        view.select(.thread("a", in: .channel(.of(steve))))
        return view
    }

    func testReturnDoesWhatYouChoseAndCommandReturnTheOtherWhileAKittenWorks() {
        for usual in FollowUpBehavior.allCases {
            for commandReturn in [false, true] {
                var sent: [(words: String, isTheOtherWay: Bool)] = []
                let view = opened(usual) { sent.append(($0, $1)) }
                let composer = view.threadPane.composer
                composer.textView.string = "Check the footer"
                if commandReturn {
                    composer.textView.onCommandReturn?()
                } else {
                    _ = composer.textView(composer.textView, doCommandBy: #selector(NSResponder.insertNewline(_:)))
                }
                let queues = (commandReturn ? usual.other : usual) == .queue
                XCTAssertEqual(composer.queuedMessages.map(\.text), queues ? ["Check the footer"] : [], "\(usual) with \(commandReturn ? "⌘Return" : "Return")")
                XCTAssertEqual(sent.map(\.words), queues ? [] : ["Check the footer"])
                XCTAssertEqual(sent.map(\.isTheOtherWay), queues ? [] : [commandReturn], "sent the way the key says")
            }
        }
    }
}
