import XCTest

final class OverlayScrollTests: XCTestCase {
    func testEveryScrollBarFloatsOverWhatItScrolls() throws {
        let plain = try NSRegularExpression(pattern: #"\bNSScrollView\(|\bclass \w+: *(NSScrollView|NSScroller)\b"#)
        for file in try Repo.files(under: ["Sources"], endingIn: [".swift"]) where file != "Sources/Shades/UI/QuietScrollView.swift" {
            for match in SwiftLexer(try Repo.read(file)).matches(of: plain, in: .code) {
                XCTFail("""
                \(file):\(match.line) has `\(match.text)`, whose bar takes room from what it scrolls: AppKit gives a scroller \
                class of ours its old bars unless it says it can float, and gives every scroll view them when a mouse is \
                plugged in. Use `OverlayScrollView`, and build a scroller on `OverlayScroller`.
                """)
            }
        }
    }
}
