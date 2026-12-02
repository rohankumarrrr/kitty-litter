import XCTest

final class ServerBoundaryTests: XCTestCase {
    func testTheServerTakesOnlyWordsAndTheWordsOnlyPromptIsBuiltWithNoScreen() throws {
        let agent = try Repo.read("Sources/ShadesCore/Agent.swift")
        let declared = try XCTUnwrap(agent.range(of: "public protocol ServerBackend"))
        let end = try XCTUnwrap(agent.range(of: "\n}", range: declared.upperBound..<agent.endIndex))
        let server = String(agent[declared.lowerBound..<end.upperBound])
        for carrier in ["AgentPrompt", "AgentAttachment", "ScreenSnapshot", "Data", "text:", "String..."] {
            XCTAssertFalse(server.contains(carrier), """
            `ServerBackend` in Sources/ShadesCore/Agent.swift now takes \(carrier), which can carry your screen. \
            Nothing from your screen goes to the server. Give it a `WordsOnlyPrompt`, which is built from your own \
            words and a kitten and nothing else.
            """)
        }

        let prompt = try XCTUnwrap(agent.range(of: "public struct WordsOnlyPrompt"))
        let promptEnd = try XCTUnwrap(agent.range(of: "\n}", range: prompt.upperBound..<agent.endIndex))
        let words = String(agent[prompt.lowerBound..<promptEnd.upperBound])
        XCTAssertEqual(words.components(separatedBy: "init(").count, 2, """
        `WordsOnlyPrompt` has more than one way to be made. Its one `init` builds its text from a kitten and your \
        own words with `snapshot: nil`, so a prompt for the server can't hold your screen. Keep it the only one.
        """)
        XCTAssertTrue(words.contains("snapshot: nil, screenshotPath: nil"), """
        `WordsOnlyPrompt` no longer builds its text with `snapshot: nil, screenshotPath: nil`. It's the only \
        prompt the server takes, so it never holds your screen.
        """)
        XCTAssertFalse(words.contains("public var"), "`WordsOnlyPrompt`'s parts are `let`, so its text can't be swapped for one that holds your screen after it's made.")

        let callers = try NSRegularExpression(pattern: #"WordsOnlyPrompt\("#)
        let app = ["Sources/Shades", "Sources/ShadesCore", "Sources/ShadesT3", "Sources/ShadesContext", "Sources/ShadesVoice"]
        for file in try Repo.files(under: app, endingIn: [".swift"]) where file != "Sources/Shades/App/AppController+Routing.swift" {
            for match in SwiftLexer(try Repo.read(file)).matches(of: callers, in: .code) {
                XCTFail("""
                \(file):\(match.line) makes a prompt for the server. Only `serverPlace(for:words:correction:)` in \
                `AppController+Routing.swift` does, after checking the kitten may run there, so one place decides \
                what leaves this Mac.
                """)
            }
        }
    }

    func testEveryCallOnTheBackendIsSentToTheRightMachine() throws {
        let agent = try Repo.read("Sources/ShadesCore/Agent.swift")
        let declared = try XCTUnwrap(agent.range(of: "public protocol AgentBackend"))
        let end = try XCTUnwrap(agent.range(of: "\n}", range: declared.upperBound..<agent.endIndex))
        let both = try Repo.read("Sources/Shades/App/BothMachines.swift")
        let named = try NSRegularExpression(pattern: #"func ([A-Za-z]+)\("#)
        let contract = String(agent[declared.lowerBound..<end.upperBound])
        let calls = Set(named.matches(in: contract, range: NSRange(contract.startIndex..., in: contract)).compactMap { Range($0.range(at: 1), in: contract).map { String(contract[$0]) } })
        XCTAssertGreaterThan(calls.count, 20)
        for call in calls.sorted() where !both.contains("func \(call)(") {
            XCTFail("""
            `AgentBackend.\(call)` isn't in Sources/Shades/App/BothMachines.swift, so with a server set it takes the \
            protocol's default and does nothing, on either machine. Add it there, and send it to the machine the \
            thread lives on if it names a thread.
            """)
        }
    }
}
