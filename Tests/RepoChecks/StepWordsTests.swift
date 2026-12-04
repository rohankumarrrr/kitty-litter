import XCTest

final class StepWordsTests: XCTestCase {
    private let mayShowThem: Set<String> = ["Sources/Shades/UI/IssueRowView.swift", "Sources/Shades/UI/ActivityPageView.swift", "Sources/Shades/UI/ReplyBar.swift", "Sources/Shades/Phone/PhoneView.swift"]
    private let mayReadThem: Set<String> = ["Sources/ShadesCore/RunWork.swift", "Sources/ShadesT3/T3Steps.swift", "Sources/Shades/App/CatWords.swift", "Sources/Shades/UI/WorkStepRow.swift"]

    func testAChecklistStepsWordsAreShownOnlyWhereItsThreadsRepliesAre() throws {
        let showing = try NSRegularExpression(pattern: #"\bsayingItsWords:\s*+(?!Bool\b|false\b|sayingItsWords\b)"#)
        let reading = try NSRegularExpression(pattern: #"\.checklist\b|\bcase \.step\(\s*let|\bListedStep\b"#)
        for file in try Repo.files(under: ["Sources/Shades", "Sources/ShadesCore", "Sources/ShadesT3"], endingIn: [".swift"]) where !file.hasPrefix("Sources/Shades/Demo/") {
            let lexer = SwiftLexer(try Repo.read(file))
            let found = (mayShowThem.contains(file) ? [] : lexer.matches(of: showing, in: .code)) + (mayReadThem.contains(file) ? [] : lexer.matches(of: reading, in: .code))
            for match in found {
                XCTFail("""
                \(file):\(match.line) takes a checklist step's words. An agent wrote them, so they may go only where that thread's \
                replies already go: never to a model, another thread or a notification, and to a phone only for a thread it \
                opens. Leave `sayingItsWords` out to get "Step 3 of 6" alone. If this is a place that shows the thread's \
                replies, add the file here and a test beside `WorkingOnTests` for each thread it mustn't say them for.
                """)
            }
        }
    }
}
