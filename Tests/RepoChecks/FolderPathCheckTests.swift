import XCTest

final class FolderPathCheckTests: XCTestCase {
    func testEveryFolderIsComparedThroughTheOnePlaceThatNeverLooksForItOnDisk() throws {
        let standardizing = try NSRegularExpression(pattern: #"fileURLWithPath:[^\n]*\.standardizedFileURL\b"#)
        for file in try Repo.files(under: ["Sources"], endingIn: [".swift"]) where file != "Sources/ShadesCore/FolderPath.swift" {
            for match in SwiftLexer(try Repo.read(file)).matches(of: standardizing, in: .code) {
                XCTFail("""
                \(file):\(match.line) standardizes a path itself. Without `isDirectory: true` that looks the path up on \
                disk, and for a folder under /home, where a Linux server's threads are, each look holds the main thread \
                for about 10 ms. Use `FolderPath.standard`.
                """)
            }
        }
    }
}
