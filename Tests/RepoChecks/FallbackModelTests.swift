import XCTest

final class FallbackModelTests: XCTestCase {
    func testOnlyAFrontierThreadThatMayLeaveClaudeIsGivenTheFallbackModel() throws {
        let reading = try NSRegularExpression(pattern: #"\bsettings\.fallbackModel\b"#)
        for file in try Repo.files(under: ["Sources"], endingIn: [".swift"]) where file != "Sources/Shades/App/AppController+Fallback.swift" {
            for match in SwiftLexer(try Repo.read(file)).matches(of: reading, in: .code) {
                XCTFail("""
                \(file):\(match.line) picks the fallback model itself. Only Claude Code reads the router's settings and a \
                kitten's screen block, so the router never leaves Claude, nor does a kitten kept off your screen without `usesFallback`. Ask \
                `frontierModel(waitsForClaude:)` in `AppController+Fallback.swift`, which `startFrontier` uses, so one place \
                decides what may run on the fallback.
                """)
            }
        }
    }
}
