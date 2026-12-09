import XCTest

final class ImplicitAnimationTests: XCTestCase {
    func testNothingTurnsOnImplicitAnimation() throws {
        let turningOn = try NSRegularExpression(pattern: #"\ballowsImplicitAnimation\b"#)
        for file in try Repo.files(under: ["Sources"], endingIn: [".swift"]) {
            for match in SwiftLexer(try Repo.read(file)).matches(of: turningOn, in: .code) {
                XCTFail("""
                \(file):\(match.line) uses \(match.text). With it on, AppKit animates every frame set inside, so a view \
                made there starts at zero: a button reads 0 by 0 right after it sizes itself, and a page made there is \
                laid out 1 point wide. Move things with `Motion.layout(_:in:_:)`, which runs the work at once and then \
                moves only what was already showing.
                """)
            }
        }
    }
}
