import Foundation
import ShadesCore
import XCTest

final class WorkspaceFileTests: XCTestCase {
    func testFindsMarkdownLinksAndInlineCodePathsInOrderAndDeduplicates() {
        let reply = """
        Wrote [the summary](outputs/summary.pdf) and exported `outputs/metrics.csv`.
        Also check [notes](./notes/plan.md), `outputs/summary.pdf`, `data/items.json`, and `log.txt`.
        """
        let refs = WorkspaceFile.references(in: reply)
        XCTAssertEqual(refs.map(\.path), [
            "outputs/summary.pdf",
            "outputs/metrics.csv",
            "notes/plan.md",
            "data/items.json",
            "log.txt",
        ])
        XCTAssertEqual(refs.map(\.kind), [.pdf, .csv, .markdown, .json, .text])
        XCTAssertEqual(refs[0].folder, "outputs")
        XCTAssertNil(refs[4].folder)
    }

    func testIgnoresFencedCodeBlocksImagesAndWebLinks() {
        let reply = """
        See [the web PDF](https://example.com/report.pdf) and ![chart](outputs/chart.pdf).

        ```
        outputs/in-fence.pdf
        [hidden](outputs/hidden.md)
        ```

        ~~~markdown
        `outputs/tilde-fence.csv`
        ~~~

        Real output: `outputs/final.md`.
        """
        let refs = WorkspaceFile.references(in: reply)
        XCTAssertEqual(refs.map(\.path), ["outputs/final.md"])
    }

    func testCapsReferencesPerMessage() {
        let reply = (1...15).map { "`outputs/file-\($0).txt`" }.joined(separator: " ")
        let refs = WorkspaceFile.references(in: reply)
        XCTAssertEqual(refs.count, WorkspaceFile.maxPerMessage)
        XCTAssertEqual(refs.first?.path, "outputs/file-1.txt")
        XCTAssertEqual(refs.last?.path, "outputs/file-10.txt")
    }

    func testRejectsTraversalHiddenDangerousAndMalformedPaths() {
        let hostile = [
            "",
            "/etc/passwd.txt",
            "/tmp/report.pdf",
            "~/secret.pdf",
            "~other/secret.txt",
            "../secret.pdf",
            "outputs/../../secret.pdf",
            "outputs/../secret.pdf",
            "%2e%2e/secret.pdf",
            "outputs/%2e%2e/secret.pdf",
            "outputs/%252e%252e/secret.pdf",
            "outputs%2fsecret.pdf",
            "outputs\\secret.pdf",
            "..\\secret.pdf",
            "outputs/a.pdf\0.txt",
            "outputs/a\nb.pdf",
            "file:///tmp/a.pdf",
            "https://example.com/a.pdf",
            "outputs/a.pdf?download=1",
            "outputs/a.pdf#page=2",
            ".env",
            ".claude/settings.json",
            ".git/config.txt",
            "outputs/.hidden.pdf",
            ".secret.md",
            "outputs/index.html",
            "outputs/page.htm",
            "outputs/vector.svg",
            "outputs/run.sh",
            "outputs/tool.command",
            "outputs/Bundle.app",
            "outputs/script.js",
            "outputs/pic.png",
            "outputs/doc.docx",
            "outputs/sheet.xlsx",
            "outputs//double.pdf",
            "outputs/.",
            "outputs/..",
            "outputs/trailing/",
            String(repeating: "a", count: 1030) + ".txt",
        ]
        for path in hostile {
            XCTAssertNil(WorkspaceFile.validate(path), "must reject \(path.debugDescription)")
            XCTAssertTrue(WorkspaceFile.references(in: "See [file](\(path)) and `\(path)`").isEmpty, "must not extract \(path.debugDescription)")
        }
    }

    func testResolveOnDiskBlocksSymlinkEscapesOutsideRoot() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("ws-test-\(UUID().uuidString)", isDirectory: true)
        let workspace = base.appendingPathComponent("workspace", isDirectory: true)
        let outside = base.appendingPathComponent("outside", isDirectory: true)
        try fm.createDirectory(at: workspace.appendingPathComponent("outputs", isDirectory: true), withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        let safeFile = workspace.appendingPathComponent("outputs/report.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: safeFile)

        let secretFile = outside.appendingPathComponent("secret.txt")
        try Data("top-secret".utf8).write(to: secretFile)

        let escapingFileLink = workspace.appendingPathComponent("outputs/escape.txt")
        try fm.createSymbolicLink(at: escapingFileLink, withDestinationURL: secretFile)

        let escapingDirLink = workspace.appendingPathComponent("linked")
        try fm.createSymbolicLink(at: escapingDirLink, withDestinationURL: outside)

        let expectedCanonical = realpath(safeFile.path, nil).map { ptr in
            defer { free(ptr) }
            return String(cString: ptr)
        }
        XCTAssertEqual(
            WorkspaceFile.resolveOnDisk(relativePath: "outputs/report.pdf", within: workspace.path)?.path,
            expectedCanonical
        )
        XCTAssertNil(WorkspaceFile.resolveOnDisk(relativePath: "outputs/escape.txt", within: workspace.path))
        XCTAssertNil(WorkspaceFile.resolveOnDisk(relativePath: "linked/secret.txt", within: workspace.path))
        XCTAssertNil(WorkspaceFile.resolveOnDisk(relativePath: "../outside/secret.txt", within: workspace.path))
    }

    func testContentValidationRequiresPDFHeaderAndRespectsSizeCaps() {
        let pdf = Data("%PDF-1.7\nbody".utf8)
        XCTAssertTrue(WorkspaceFile.isValidContent(pdf, for: .pdf))
        XCTAssertFalse(WorkspaceFile.isValidContent(Data("<html><script>alert(1)</script></html>".utf8), for: .pdf))
        XCTAssertFalse(WorkspaceFile.isValidContent(Data(), for: .pdf))
        XCTAssertFalse(WorkspaceFile.isValidContent(Data(), for: .markdown))
        XCTAssertTrue(WorkspaceFile.isValidContent(Data("# Hello".utf8), for: .markdown))
        let oversizedText = Data(repeating: 0x41, count: WorkspaceFileKind.text.maxBytes + 1)
        XCTAssertFalse(WorkspaceFile.isValidContent(oversizedText, for: .text))
    }

    func testSafeAttachmentNameStripsHeaderInjectionCharacters() {
        let hostile = "report\"; filename*=UTF-8''evil.html\r\nX-Injected: 1/a\\b.pdf"
        let safe = WorkspaceFile.safeAttachmentName(hostile)
        XCTAssertFalse(safe.contains("\""))
        XCTAssertFalse(safe.contains(";"))
        XCTAssertFalse(safe.contains("\r"))
        XCTAssertFalse(safe.contains("\n"))
        XCTAssertFalse(safe.contains("/"))
        XCTAssertFalse(safe.contains("\\"))
    }
}
