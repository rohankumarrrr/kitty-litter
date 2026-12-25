import Foundation
import ShadesCore
import XCTest

final class FilePreviewTests: XCTestCase {
    func testClassifyCoversExtensionsMimeTypesAndNeverTreatsSVGAsImage() {
        XCTAssertEqual(FilePreviewKind.classify(name: "README.md"), .markdown)
        XCTAssertEqual(FilePreviewKind.classify(name: "guide.markdown"), .markdown)
        XCTAssertEqual(FilePreviewKind.classify(name: "package.json"), .json)
        XCTAssertEqual(FilePreviewKind.classify(name: "metrics.csv"), .csv)
        XCTAssertEqual(FilePreviewKind.classify(name: "metrics.tsv"), .tsv)
        XCTAssertEqual(FilePreviewKind.classify(name: "spec.pdf"), .pdf)
        XCTAssertEqual(FilePreviewKind.classify(name: "shot.png"), .image)
        XCTAssertEqual(FilePreviewKind.classify(name: "photo.WEBP"), .image)
        XCTAssertEqual(FilePreviewKind.classify(name: "App.swift"), .code)
        XCTAssertEqual(FilePreviewKind.classify(name: "page.html"), .code)
        XCTAssertEqual(FilePreviewKind.classify(name: "run.sh"), .code)
        XCTAssertEqual(FilePreviewKind.classify(name: "notes.txt"), .text)
        XCTAssertEqual(FilePreviewKind.classify(name: "run.log"), .text)
        XCTAssertEqual(FilePreviewKind.classify(name: "archive.zip"), .binary)
        XCTAssertEqual(FilePreviewKind.classify(name: "vector.svg", mimeType: "image/svg+xml"), .binary)
        XCTAssertEqual(FilePreviewKind.classify(name: "blob", mimeType: "image/svg+xml"), .binary)
        XCTAssertEqual(FilePreviewKind.classify(name: "blob", mimeType: "application/problem+json"), .json)
        XCTAssertEqual(FilePreviewKind.classify(name: "blob", mimeType: "text/plain; charset=utf-8"), .text)
        XCTAssertEqual(FilePreviewKind.classify(name: "blob", mimeType: "image/png"), .image)
        XCTAssertEqual(FilePreviewKind.classify(name: "blob", mimeType: "application/pdf"), .pdf)
        XCTAssertEqual(FilePreviewKind.classify(name: "blob", mimeType: "application/octet-stream"), .binary)
    }

    func testDelimitedTableParsesRFC4180CSVAndTSVAndRespectsCaps() {
        let csv = "\u{FEFF}Name,Note,Count\r\n\"Ada, Lovelace\",\"Said \"\"hi\"\"\nline two\",42\r\nBob,Plain\r\n"
        let table = DelimitedTable.parse(csv, delimiter: ",")
        XCTAssertEqual(table.headers, ["Name", "Note", "Count"])
        XCTAssertEqual(table.rows, [
            ["Ada, Lovelace", "Said \"hi\"\nline two", "42"],
            ["Bob", "Plain", ""],
        ])
        XCTAssertFalse(table.truncated)

        let tsv = "a\tb\n1\t2\n"
        let tsvTable = DelimitedTable.parse(tsv, delimiter: "\t")
        XCTAssertEqual(tsvTable.headers, ["a", "b"])
        XCTAssertEqual(tsvTable.rows, [["1", "2"]])

        let big = (0..<10).map { "c\($0),v\($0)" }.joined(separator: "\n")
        let capped = DelimitedTable.parse(big, delimiter: ",", maxRows: 3, maxColumns: 1)
        XCTAssertEqual(capped.headers, ["c0"])
        XCTAssertEqual(capped.rows.count, 3)
        XCTAssertTrue(capped.truncated)

        let empty = DelimitedTable.parse("", delimiter: ",")
        XCTAssertTrue(empty.headers.isEmpty)
        XCTAssertTrue(empty.rows.isEmpty)
    }

    func testATableWiderThanItShowsKeepsItsLastRow() {
        let wide = (1...3).map { row in (1...4).map { "r\(row)c\($0)" }.joined(separator: ",") }.joined(separator: "\n")
        for ending in ["", "\n"] {
            let table = DelimitedTable.parse(wide + ending, delimiter: ",", maxColumns: 2)
            XCTAssertEqual(table.headers, ["r1c1", "r1c2"])
            XCTAssertEqual(table.rows, [["r2c1", "r2c2"], ["r3c1", "r3c2"]], "ending in \(ending.debugDescription)")
            XCTAssertTrue(table.truncated)
        }
        let long = DelimitedTable.parse("a\nb\nc\nd", delimiter: ",", maxRows: 2)
        XCTAssertEqual(long.rows, [["b"], ["c"]])
        XCTAssertTrue(long.truncated)
    }

    func testPrettyJSONAndDecodeTextHandleValidBOMInvalidBinaryAndTruncation() {
        let raw = Data("\u{FEFF}{\"b\":2,\"a\":1}".utf8)
        let pretty = FilePreviewFormat.prettyJSON(from: raw)
        XCTAssertNotNil(pretty)
        XCTAssertTrue(pretty?.contains("\n") == true)
        XCTAssertLessThan(pretty!.range(of: "\"a\"")!.lowerBound, pretty!.range(of: "\"b\"")!.lowerBound)
        XCTAssertNil(FilePreviewFormat.prettyJSON(from: Data("{broken".utf8)))

        let text = FilePreviewFormat.decodeText(Data("hello world".utf8), maxCharacters: 5)
        XCTAssertEqual(text?.text, "hello")
        XCTAssertEqual(text?.truncated, true)

        XCTAssertNil(FilePreviewFormat.decodeText(Data([0x41, 0x00, 0x42])))
        XCTAssertNil(FilePreviewFormat.decodeText(Data([0xFF, 0xFE])))
    }

    func testSafeDownloadNameAndContentTypeNeutralizeInjectionAndActiveTypes() {
        let injected = "report\"; filename*=UTF-8''evil.html\r\nX-Injected: 1.pdf"
        let safe = FilePreviewFormat.safeDownloadName(injected, fallbackExtension: "pdf")
        XCTAssertFalse(safe.contains("\""))
        XCTAssertFalse(safe.contains(";"))
        XCTAssertFalse(safe.contains("\r"))
        XCTAssertFalse(safe.contains("\n"))
        XCTAssertTrue(safe.hasSuffix(".pdf"))

        let badExt = FilePreviewFormat.safeDownloadName("notes.txt\r\nX-Header: 1", fallbackExtension: "txt")
        XCTAssertTrue(badExt.hasSuffix(".txt"))
        XCTAssertFalse(badExt.contains("\r"))

        XCTAssertEqual(FilePreviewFormat.safeDownloadContentType(for: "page.html", mimeType: "text/html", kind: .code), "text/plain; charset=utf-8")
        XCTAssertEqual(FilePreviewFormat.safeDownloadContentType(for: "run.sh", mimeType: "application/x-sh", kind: .code), "text/plain; charset=utf-8")
        XCTAssertEqual(FilePreviewFormat.safeDownloadContentType(for: "vec.svg", mimeType: "image/svg+xml", kind: .binary), "application/octet-stream")
        XCTAssertEqual(FilePreviewFormat.safeDownloadContentType(for: "spec.pdf", mimeType: "application/pdf", kind: .pdf), "application/pdf")
        XCTAssertEqual(FilePreviewFormat.safeDownloadContentType(for: "data.json", mimeType: "application/json", kind: .json), "application/json; charset=utf-8")
        XCTAssertTrue(FilePreviewFormat.isUnsafeExternalExtension("html"))
        XCTAssertTrue(FilePreviewFormat.isUnsafeExternalExtension("sh"))
        XCTAssertTrue(FilePreviewFormat.isUnsafeExternalExtension("command"))
        XCTAssertFalse(FilePreviewFormat.isUnsafeExternalExtension("pdf"))
        XCTAssertFalse(FilePreviewFormat.isUnsafeExternalExtension("json"))

        for blank in ["", "   ", ".", "..", "/", "\\"] {
            XCTAssertEqual(FilePreviewFormat.safeDownloadName(blank), "file", "must not leak CWD for \(blank.debugDescription)")
        }
        let nonASCII = FilePreviewFormat.safeDownloadName("report.e\u{0301}")
        XCTAssertTrue(nonASCII.unicodeScalars.allSatisfy { $0.value >= 0x20 && $0.value < 0x7f }, "Content-Disposition filename must be printable ASCII")

        for dangerous in ["webarchive", "fileloc", "mobileconfig", "xhtml", "shtml", "svgz", "scptd", "mpkg", "php", "url", "sparseimage", "iso", "xip", "xml", "ts", "html", "sh", "command", "app", ""] {
            XCTAssertFalse(FilePreviewFormat.isSafeExternalExtension(dangerous), "must not allowlist .\(dangerous)")
        }
        for safe in ["pdf", "png", "jpg", "json", "csv", "tsv", "md", "txt", "mp4"] {
            XCTAssertTrue(FilePreviewFormat.isSafeExternalExtension(safe), "must allowlist .\(safe)")
        }

        let bigJSON = Data(("[" + Array(repeating: #"{"a":1,"b":"hello"}"#, count: 12_000).joined(separator: ",") + "]").utf8)
        XCTAssertNil(FilePreviewFormat.prettyJSON(from: bigJSON), "oversized JSON must skip pretty-print")
        XCTAssertEqual(FilePreviewFormat.readJSON(bigJSON), .tooLargeToFormat, "and still says it's fine")
    }

    func testOnlyJSONThatCantBeReadIsInvalid() {
        XCTAssertEqual(FilePreviewFormat.readJSON(Data(#"{"a":1}"#.utf8)), .pretty("{\n  \"a\" : 1\n}"))
        for plain in ["42", #""words""#, "true", "null"] {
            XCTAssertEqual(FilePreviewFormat.readJSON(Data(plain.utf8)), .nothingToFormat, plain)
        }
        let swellsPastTheLimit = Data(("[" + Array(repeating: "1", count: 60).joined(separator: ",") + "]").utf8)
        XCTAssertEqual(FilePreviewFormat.readJSON(swellsPastTheLimit, maxCharacters: 200), .tooLargeToFormat)
        XCTAssertEqual(FilePreviewFormat.readJSON(Data("{broken".utf8)), .invalid)
        XCTAssertEqual(FilePreviewFormat.readJSON(Data(("[" + String(repeating: "1,", count: 200)).utf8), maxCharacters: 200), .invalid, "a large one that's broken still says so")
    }
}
