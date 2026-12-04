import XCTest

final class FrontierModeTests: XCTestCase {
    func testAThreadTakesFrontiersModeOnlyThroughWhetherItCarriesYourScreen() throws {
        let reading = try NSRegularExpression(pattern: #"\.frontierMode\b(?!\.carrying\(screen:)"#)
        for file in try Repo.files(under: ["Sources"], endingIn: [".swift"]) where !file.hasPrefix("Sources/Shades/UI/") && !file.hasPrefix("Sources/ShadesCore/Settings") {
            for match in SwiftLexer(try Repo.read(file)).matches(of: reading, in: .code) {
                XCTFail("""
                \(file):\(match.line) reads Frontier's mode as it is. Ask `frontierMode(carrying:)` in \
                `AppController+Ask.swift`, which `startFrontier` uses too, so a thread's mode and its screen \
                come from one place.
                """)
            }
        }
    }
}
