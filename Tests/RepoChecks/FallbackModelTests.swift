import XCTest

final class FallbackModelTests: XCTestCase {
    func testOnlyAppControllerFallbackReadsTheFallbackModel() throws {
        let reading = try NSRegularExpression(pattern: #"\bsettings\.fallbackModel\b"#)
        for file in try Repo.files(under: ["Sources"], endingIn: [".swift"]) where file != "Sources/Shades/App/AppController+Fallback.swift" {
            for match in SwiftLexer(try Repo.read(file)).matches(of: reading, in: .code) {
                XCTFail("""
                \(file):\(match.line) picks the fallback model itself. Only one place decides what may leave Claude, \
                so a kitten kept off your screen without `usesFallback` never gets it and a manually chosen non-Claude \
                front door is still rejected. Ask `frontierModel(waitsForClaude:)`, `effectiveQuickModel`, \
                `effectiveFrontDoorModel(for:)` or `isFallbackFrontDoor(_:)` in `AppController+Fallback.swift` instead.
                """)
            }
        }
    }
}
