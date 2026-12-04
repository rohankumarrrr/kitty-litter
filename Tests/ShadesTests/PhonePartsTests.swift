import JavaScriptCore
@testable import Shades
import XCTest

final class PhonePartsTests: XCTestCase {
    private struct Part {
        let name: String
        let words: String
        var isScript: Bool { name.lowercased().hasSuffix("script") }
    }

    private func parts() throws -> [Part] {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/Shades/Phone/Page").standardizedFileURL
        let written = try NSRegularExpression(pattern: "static let (\\w+) = #?\"\"\"\\n(.*?)\\n {8}\"\"\"", options: .dotMatchesLineSeparators)
        let parts = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).flatMap { file -> [Part] in
            let source = try String(contentsOf: file, encoding: .utf8)
            return written.matches(in: source, range: NSRange(source.startIndex..., in: source)).map { match in
                let words = source[Range(match.range(at: 2), in: source)!].components(separatedBy: "\n").map { String($0.dropFirst(8)) }
                return Part(name: "\(file.deletingPathExtension().lastPathComponent).\(source[Range(match.range(at: 1), in: source)!])", words: words.joined(separator: "\n"))
            }
        }
        XCTAssertGreaterThan(parts.count, 20, "it found too little to mean anything")
        return parts
    }

    func testEveryPartInThePagesFolderIsServedOnce() throws {
        let served = [PhonePage.html, PhonePage.style, PhonePage.script].joined(separator: "\n")
        for part in try parts() {
            XCTAssertEqual(served.components(separatedBy: part.words).count - 1, 1, """
                \(part.name) isn't in the page once. List it in PhonePage.styleParts or PhonePage.scriptParts, where it goes in \
                the order the phone reads it.
                """)
        }
    }

    func testEachPartOfTheScriptStandsOnItsOwnSoTwoPeopleCanWorkInTwoOfThem() throws {
        let context = try XCTUnwrap(JSContext())
        for part in try parts() where part.isScript {
            let script = JSStringCreateWithUTF8CString(part.words)
            defer { JSStringRelease(script) }
            XCTAssertTrue(JSCheckScriptSyntax(context.jsGlobalContextRef, script, nil, 1, nil), "\(part.name) starts or ends halfway through something")
        }
    }

    func testNoPartWritesAFunctionOrAButtonsActionAnotherHasWhichWouldQuietlyTakeItsPlace() throws {
        let written = try NSRegularExpression(pattern: "^(?:async )?function (\\w+)|^\\$\\('\\w+'\\)\\.on\\w+(?= =)", options: .anchorsMatchLines)
        var owners: [String: [String]] = [:]
        for part in try parts() where part.isScript {
            for match in written.matches(in: part.words, range: NSRange(part.words.startIndex..., in: part.words)) {
                let name = match.range(at: 1).location == NSNotFound ? match.range : match.range(at: 1)
                owners[String(part.words[Range(name, in: part.words)!]), default: []].append(part.name)
            }
        }
        XCTAssertGreaterThan(owners.count, 50, "it found too little to mean anything")
        XCTAssertEqual(owners.filter { $0.value.count > 1 }, [:], "the later one wins, and nothing says so")
    }
}
