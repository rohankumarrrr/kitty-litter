import XCTest

final class FollowUpBehaviorTests: XCTestCase {
    func testNoProductionCallHardcodesOrDefaultsToQueue() throws {
        let hardcodedQueue = try NSRegularExpression(pattern: #"\bbehavior\s*:\s*\.queue\b"#)
        let defaultQueue = try NSRegularExpression(pattern: #"\bFollowUpBehavior\s*=\s*\.queue\b"#)
        let hardcodedNoSteer = try NSRegularExpression(pattern: #"\bsteers\s*:\s*(?:Bool\s*=\s*)?false\b"#)

        for file in try Repo.files(under: ["Sources/Shades", "Sources/ShadesT3"], endingIn: [".swift"]) {
            let lexer = SwiftLexer(try Repo.read(file))
            for match in lexer.matches(of: hardcodedQueue, in: .code) {
                XCTFail("""
                \(file):\(match.line) hardcodes `behavior: .queue`. Follow-ups into existing threads must steer by \
                default and honor `settings.followUpBehavior` (or the user's explicit alternate action). Pass \
                `settings.followUpBehavior` instead.
                """)
            }
            for match in lexer.matches(of: defaultQueue, in: .code) {
                XCTFail("""
                \(file):\(match.line) defaults a `FollowUpBehavior` parameter to `.queue`, which lets callers \
                silently queue instead of steering. Require callers to pass `behavior: FollowUpBehavior` explicitly.
                """)
            }
            for match in lexer.matches(of: hardcodedNoSteer, in: .code) {
                XCTFail("""
                \(file):\(match.line) defaults or hardcodes `steers` to `false`. Require `steers: Bool` explicitly \
                and derive it from `behavior == .steer` (or `true` for quick follow-ups).
                """)
            }
        }
    }

    func testHubFollowUpsUseTheSharedSteerHelper() throws {
        let router = try Repo.read("hub/src/router.mjs")
        if router.contains("dispatchMessage(") {
            XCTFail("""
            hub/src/router.mjs calls `dispatchMessage(` directly. Use `this.t3.dispatchFollowUp(...)` so routed \
            forwards steer by default, respect `followUpBehavior`, and fall back cleanly when T3 rejects a steer.
            """)
        }

        let actions = try Repo.read("hub/src/actions.mjs")
        let pattern = try NSRegularExpression(pattern: #"dispatchMessage\s*\(\s*\{([\s\S]*?)\}\s*\)"#)
        let range = NSRange(actions.startIndex..., in: actions)
        for match in pattern.matches(in: actions, range: range) {
            guard let bodyRange = Range(match.range(at: 1), in: actions) else { continue }
            let body = String(actions[bodyRange])
            if !body.contains("messageId") {
                XCTFail("""
                hub/src/actions.mjs calls `dispatchMessage(` for a non-continuation follow-up. Use \
                `this.t3.dispatchFollowUp(...)` so direct replies and card answers steer by default, respect \
                `followUpBehavior`, and fall back cleanly when T3 rejects a steer.
                """)
            }
        }
    }
}
