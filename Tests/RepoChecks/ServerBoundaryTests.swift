import XCTest

final class ServerBoundaryTests: XCTestCase {
    func testTheServerTakesOnlyAServerPromptWhichHoldsYourScreenOnlyForAKittenThatMaySeeItInAModeThatTakesIt() throws {
        let agent = try Repo.read("Sources/ShadesCore/Agent.swift")
        let declared = try XCTUnwrap(agent.range(of: "public protocol ServerBackend"))
        let end = try XCTUnwrap(agent.range(of: "\n}", range: declared.upperBound..<agent.endIndex))
        let server = String(agent[declared.lowerBound..<end.upperBound])
        for carrier in ["AgentPrompt", "AgentAttachment", "ScreenSnapshot", "Data", "text:", "String..."] {
            XCTAssertFalse(server.contains(carrier), """
            `ServerBackend` in Sources/ShadesCore/Agent.swift now takes \(carrier), which can carry your screen \
            past the rules. Give it a `ServerPrompt`, which only holds your screen for a kitten that may see it, \
            in a mode that takes it.
            """)
        }

        let prompt = try XCTUnwrap(agent.range(of: "public struct ServerPrompt"))
        let promptEnd = try XCTUnwrap(agent.range(of: "\n}", range: prompt.upperBound..<agent.endIndex))
        let made = String(agent[prompt.lowerBound..<promptEnd.upperBound])
        XCTAssertEqual(made.components(separatedBy: "init").count, 3, """
        `ServerPrompt` has another way to be made. It has two: one from your words alone, with `snapshot: nil`, \
        and one with your screen, which gives nothing for a kitten kept off it and picks its own mode. Keep those the only ones.
        """)
        XCTAssertTrue(made.contains("snapshot: nil, screenshotPath: nil"), "`ServerPrompt`'s words-only `init` no longer builds its text with `snapshot: nil, screenshotPath: nil`.")
        XCTAssertTrue(made.contains("guard kitten.seesScreen else { return nil }"), """
        `ServerPrompt`'s `init` with a screen no longer starts with `guard kitten.seesScreen else { return nil }`. \
        A kitten with `seesScreen: false` never gets your screen, on the server either.
        """)
        XCTAssertTrue(made.contains("runtimeMode = frontierMode.carrying(screen: true).held(on: model.provider)"), """
        `ServerPrompt`'s `init` with a screen no longer sets its own mode with \
        `frontierMode.carrying(screen: true).held(on: model.provider)`. Providers without an Auto of their own \
        still hold Auto to ask-first, so the caller doesn't get to pick the mode of a thread that carries your screen.
        """)
        XCTAssertFalse(made.contains("screenshotPath: path") || made.contains("saveScreenshot"), "A path on this Mac means nothing on the server. The picture goes as an attachment.")
        XCTAssertFalse(made.contains("public var"), "`ServerPrompt`'s parts are `let`, so its text, pictures and mode can't be swapped after it's made.")

        let callers = try NSRegularExpression(pattern: #"ServerPrompt\("#)
        let app = ["Sources/Shades", "Sources/ShadesCore", "Sources/ShadesT3", "Sources/ShadesContext", "Sources/ShadesVoice"]
        for file in try Repo.files(under: app, endingIn: [".swift"]) where file != "Sources/Shades/App/AppController+Routing.swift" {
            for match in SwiftLexer(try Repo.read(file)).matches(of: callers, in: .code) {
                XCTFail("""
                \(file):\(match.line) makes a prompt for the server. Only `serverPlace(for:words:correction:screen:)` in \
                `AppController+Routing.swift` does, after checking the kitten may run there and that you turned on \
                sending your screen, so one place decides what leaves this Mac.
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
