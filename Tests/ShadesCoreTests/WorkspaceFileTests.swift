import Foundation
@testable import ShadesCore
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

    func testCapsReferencesPerMessageAndSupportsUnlimitedExtraction() {
        let reply = (1...40).map { "`outputs/file-\($0).txt`" }.joined(separator: " ")
        let refs = WorkspaceFile.references(in: reply)
        XCTAssertEqual(refs.count, WorkspaceFile.maxPerMessage)
        XCTAssertEqual(refs.first?.path, "outputs/file-1.txt")
        XCTAssertEqual(refs.last?.path, "outputs/file-\(WorkspaceFile.maxPerMessage).txt")

        let all = WorkspaceFile.references(in: reply, limit: nil)
        XCTAssertEqual(all.count, 40)
        XCTAssertEqual(all.last?.path, "outputs/file-40.txt")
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
            ".env",
            ".claude/settings.json",
            ".git/config.txt",
            "outputs/.hidden.pdf",
            ".secret.md",
            "outputs/tool.command",
            "outputs/Bundle.app",
            "outputs/app.dmg",
            "outputs/installer.pkg",
            "outputs/link.webloc",
            "outputs/term.terminal",
            "outputs/run.scpt",
            "outputs/profile.mobileconfig",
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
        XCTAssertNil(WorkspaceFile.validate("outputs/a.pdf#page=2"))
        XCTAssertNil(WorkspaceFile.validate("outputs/a.swift:42"))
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
        let safe = WorkspaceFile.safeAttachmentName(hostile, kind: .pdf)
        XCTAssertFalse(safe.contains("\""))
        XCTAssertFalse(safe.contains(";"))
        XCTAssertFalse(safe.contains("\r"))
        XCTAssertFalse(safe.contains("\n"))
        XCTAssertFalse(safe.contains("/"))
        XCTAssertFalse(safe.contains("\\"))
        XCTAssertTrue(safe.hasSuffix(".pdf"))
    }

    func testSafeAttachmentNamePreservesAllowedExtensionWhenTruncatingLongNames() {
        let terminal = String(repeating: "a", count: 171) + ".terminal.txt"
        let html = String(repeating: "b", count: 175) + ".html.txt"
        let webloc = String(repeating: "c", count: 173) + ".webloc.txt"
        XCTAssertTrue(WorkspaceFile.safeAttachmentName(terminal, kind: .text).hasSuffix(".txt"))
        XCTAssertTrue(WorkspaceFile.safeAttachmentName(html, kind: .text).hasSuffix(".txt"))
        XCTAssertTrue(WorkspaceFile.safeAttachmentName(webloc, kind: .text).hasSuffix(".txt"))
    }

    func testResolveOnDiskRejectsInRootSymlinksToHiddenOrDisallowedFiles() throws {
        let fm = FileManager.default
        let workspace = fm.temporaryDirectory.appendingPathComponent("shades-inroot-symlink-\(UUID().uuidString)", isDirectory: true)
        let outputs = workspace.appendingPathComponent("outputs", isDirectory: true)
        let hiddenDir = workspace.appendingPathComponent(".claude", isDirectory: true)
        defer { try? fm.removeItem(at: workspace) }

        try fm.createDirectory(at: outputs, withIntermediateDirectories: true)
        try fm.createDirectory(at: hiddenDir, withIntermediateDirectories: true)
        let envFile = workspace.appendingPathComponent(".env")
        let settingsFile = hiddenDir.appendingPathComponent("settings.json")
        let htmlFile = workspace.appendingPathComponent("evil.html")
        let scriptFile = workspace.appendingPathComponent("run.sh")
        let pdfFile = workspace.appendingPathComponent("real.pdf")
        try Data("SECRET=1".utf8).write(to: envFile)
        try Data("{}".utf8).write(to: settingsFile)
        try Data("<script>alert(1)</script>".utf8).write(to: htmlFile)
        try Data("#!/bin/sh\n".utf8).write(to: scriptFile)
        try Data("%PDF-1.4\nbody".utf8).write(to: pdfFile)

        try fm.createSymbolicLink(at: outputs.appendingPathComponent("env.txt"), withDestinationURL: envFile)
        try fm.createSymbolicLink(at: outputs.appendingPathComponent("cfg.json"), withDestinationURL: settingsFile)
        try fm.createSymbolicLink(at: outputs.appendingPathComponent("page.txt"), withDestinationURL: htmlFile)
        try fm.createSymbolicLink(at: outputs.appendingPathComponent("tool.txt"), withDestinationURL: scriptFile)
        try fm.createSymbolicLink(at: outputs.appendingPathComponent("wrongkind.txt"), withDestinationURL: pdfFile)

        XCTAssertNil(WorkspaceFile.resolveOnDisk(relativePath: "outputs/env.txt", within: workspace.path))
        XCTAssertNil(WorkspaceFile.resolveOnDisk(relativePath: "outputs/cfg.json", within: workspace.path))
        XCTAssertNil(WorkspaceFile.resolveOnDisk(relativePath: "outputs/page.txt", within: workspace.path))
        XCTAssertNil(WorkspaceFile.resolveOnDisk(relativePath: "outputs/tool.txt", within: workspace.path))
        XCTAssertNil(WorkspaceFile.resolveOnDisk(relativePath: "outputs/wrongkind.txt", within: workspace.path))
    }

    func testExpandedCodeAndConfigFormatsArePreviewableWithSafeTextMediaType() {
        let allowed: [(String, WorkspaceFileKind, Bool)] = [
            ("docs/readme.markdown", .markdown, false),
            ("data/table.tsv", .tsv, false),
            ("config/app.yaml", .yaml, false),
            ("config/app.yml", .yaml, false),
            ("Cargo.toml", .toml, false),
            ("config/pom.xml", .xml, true),
            ("web/index.html", .html, true),
            ("web/style.css", .css, false),
            ("src/app.js", .javascript, true),
            ("src/App.jsx", .javascript, true),
            ("src/app.ts", .typescript, true),
            ("src/App.tsx", .typescript, true),
            ("scripts/parse.py", .python, true),
            ("Sources/App.swift", .swift, false),
            ("scripts/build.sh", .shell, true),
            ("db/schema.sql", .sql, false),
            ("logs/run.log", .log, false),
        ]
        for (path, expectedKind, textEditorOnly) in allowed {
            let ref = WorkspaceFile.validate(path)
            XCTAssertEqual(ref?.kind, expectedKind, path)
            XCTAssertEqual(ref?.kind.opensInTextEditorOnly, textEditorOnly, path)
            if expectedKind != .markdown && expectedKind != .tsv {
                XCTAssertEqual(ref?.kind.mediaType, "text/plain", "\(path) must serve as text/plain")
            }
        }
    }

    func testReferencesInPathologicalInputFinishesInLinearTime() {
        let inputs = [
            String(repeating: "[", count: 25_000),
            String(repeating: "[", count: 25_000) + "]",
            String(repeating: "` a `` b ", count: 3_000),
        ]
        for input in inputs {
            let start = DispatchTime.now().uptimeNanoseconds
            let refs = WorkspaceFile.references(in: input)
            let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000
            XCTAssertTrue(refs.isEmpty)
            XCTAssertLessThan(elapsed, 0.5)
        }
    }

    func testNormalizesAbsoluteFileURLsTildeServerEquivalentsAnchorsAndSpaces() {
        let roots = [
            "/Users/alice/kittens/helper",
            "/Users/alice/.t3/worktrees/app/feature-1",
            "/Users/alice/projects/app",
        ]

        XCTAssertEqual(
            WorkspaceFile.normalize("/Users/alice/kittens/helper/outputs/report.pdf", roots: roots)?.path,
            "outputs/report.pdf"
        )
        XCTAssertEqual(
            WorkspaceFile.normalize("file:///Users/alice/kittens/helper/outputs/My%20Report%20%28v2%29.pdf#page=2", roots: roots)?.path,
            "outputs/My Report (v2).pdf"
        )
        XCTAssertEqual(
            WorkspaceFile.normalize("file://localhost/Users/alice/kittens/helper/notes/summary.md#overview", roots: roots)?.path,
            "notes/summary.md"
        )
        XCTAssertEqual(
            WorkspaceFile.normalize("~/kittens/helper/notes/plan.md#L10-L20", roots: roots)?.path,
            "notes/plan.md"
        )
        XCTAssertEqual(
            WorkspaceFile.normalize("/Users/alice/.t3/worktrees/app/feature-1/Sources/App.swift:42:10", roots: roots)?.path,
            "Sources/App.swift"
        )
        XCTAssertEqual(
            WorkspaceFile.normalize("/home/srv/kittens/helper/outputs/summary.pdf", roots: roots, isServer: true)?.path,
            "outputs/summary.pdf"
        )

        let escaped = [
            "/Users/alice/kittens/helper-evil/secret.md",
            "/Users/bob/kittens/helper/secret.md",
            "/home/srv/kittens/helper/outputs/summary.pdf",
            "~/other/secret.md",
            "file://remote-host/Users/alice/kittens/helper/a.pdf",
            "/Users/alice/kittens/helper/.claude/settings.json",
            "/Users/alice/kittens/helper/../../etc/passwd.txt",
            "file:///Users/alice/kittens/helper/outputs/%2e%2e/secret.pdf",
            "file:///Users/alice/kittens/helper/outputs/%252e%252e/secret.pdf",
            "file:///Users/alice/kittens/helper/outputs/a%00b.pdf",
            "file:///Users/alice/kittens/helper/outputs/a%2fb.pdf",
        ]
        for bad in escaped {
            XCTAssertNil(WorkspaceFile.normalize(bad, roots: roots, isServer: false), "must reject \(bad)")
        }
    }

    func testExtractsSpacedLinksInlineCodeBareProseAndExpandedDynamicFileKinds() {
        let roots = ["/Users/alice/kittens/helper"]
        let reply = """
        Built [My Resume](outputs/My Resume (2026).pdf) and [Notes](<outputs/Meeting Notes.md>) and `outputs/Draft v2.tex`.
        Also check file:///Users/alice/kittens/helper/bib/refs.bib, ~/kittens/helper/images/diagram.png, and outputs/patch.diff:14.
        Plain file in prose: summary.pdf and docs/guide.rst.
        Ignored: `cat outputs/ignored.txt`, `git diff Sources/Ignored.swift`, https://example.com/web.pdf, github.com/org/repo/README.md, Node.js, v1.2, obj.field, and [`label.pdf`](https://example.com/remote.pdf).
        """
        let refs = WorkspaceFile.references(in: reply, roots: roots)
        XCTAssertEqual(refs.map(\.path), [
            "outputs/My Resume (2026).pdf",
            "outputs/Meeting Notes.md",
            "outputs/Draft v2.tex",
            "bib/refs.bib",
            "images/diagram.png",
            "outputs/patch.diff",
            "summary.pdf",
            "docs/guide.rst",
        ])

        let expanded: [(String, WorkspaceFileKind, Bool)] = [
            ("paper.tex", .latex, false),
            ("refs.bib", .bibtex, false),
            ("notes.rtf", .rtf, false),
            ("guide.rst", .rst, false),
            ("events.jsonl", .jsonl, false),
            ("stream.ndjson", .jsonl, false),
            ("Info.plist", .plist, true),
            ("app.ini", .config, false),
            ("app.cfg", .config, false),
            ("app.conf", .config, false),
            ("changes.diff", .diff, false),
            ("fix.patch", .diff, false),
            ("main.c", .c, false),
            ("header.h", .c, false),
            ("main.cpp", .cpp, false),
            ("main.cc", .cpp, false),
            ("main.hpp", .cpp, false),
            ("main.go", .go, false),
            ("lib.rs", .rust, false),
            ("script.rb", .ruby, true),
            ("Main.java", .java, false),
            ("Main.kt", .kotlin, false),
            ("App.m", .objc, false),
            ("App.mm", .objc, false),
            ("env.zsh", .shell, true),
            ("run.bash", .shell, true),
            ("icon.svg", .svg, true),
            ("shot.png", .image, false),
            ("photo.jpg", .image, false),
            ("photo.jpeg", .image, false),
            ("anim.gif", .image, false),
            ("pic.webp", .image, false),
            ("pic.heic", .image, false),
            ("schema.proto", .other, true),
            ("report.docx", .other, true),
        ]
        for (path, kind, textEditorOnly) in expanded {
            let ref = WorkspaceFile.validate(path)
            XCTAssertEqual(ref?.kind, kind, path)
            XCTAssertEqual(ref?.kind.opensInTextEditorOnly, textEditorOnly, path)
        }
        XCTAssertEqual(WorkspaceFile.validate("schema.proto")?.displayLabel, "PROTO")
        XCTAssertEqual(WorkspaceFile.validate("icon.svg")?.mediaType, "text/plain")
        XCTAssertEqual(WorkspaceFile.validate("shot.png")?.mediaType, "image/png")
        XCTAssertEqual(WorkspaceFile.validate("photo.jpeg")?.mediaType, "image/jpeg")
        XCTAssertFalse(WorkspaceFile.isValidContent(Data("<svg><script>alert(1)</script></svg>".utf8), for: .image))
        XCTAssertFalse(WorkspaceFile.isValidContent(Data("<!-- comment --><svg></svg>".utf8), for: .image))
        XCTAssertFalse(WorkspaceFile.isValidContent(Data([0xEF, 0xBB, 0xBF]) + Data("<svg></svg>".utf8), for: .image))
        XCTAssertTrue(WorkspaceFile.isValidContent(Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]), for: .image))
        XCTAssertTrue(WorkspaceFile.isValidContent(Data([0xFF, 0xD8, 0xFF, 0xE0]), for: .image))
        XCTAssertTrue(WorkspaceFile.isValidContent(Data("GIF89a".utf8), for: .image))
    }

    func testVersionsAndSettingsNamesInCodeArentFiles() {
        for code in ["1.4.2", "v2.0.1", "user.name", "settings.phone", "obj.field", "schema.proto"] {
            XCTAssertEqual(WorkspaceFile.references(in: "It's `\(code)` now.").map(\.path), [], code)
            XCTAssertNil(WorkspaceFile.normalizeInlineCode(code), code)
        }
        for code in ["report.docx", "budget.xlsx", "slides.pptx", "recording.m4a", "summary.pdf", "outputs/schema.proto", "outputs/1.4.2"] {
            XCTAssertEqual(WorkspaceFile.references(in: "Saved `\(code)`.").map(\.path), [code], code)
            XCTAssertEqual(WorkspaceFile.normalizeInlineCode(code)?.path, code)
        }
        XCTAssertEqual(WorkspaceFile.references(in: "Saved [the schema](schema.proto).").map(\.path), ["schema.proto"], "a link says it's a file")
    }

    func testARangeOfCommitsIsntAFile() {
        for code in ["origin/main..HEAD", "release/spring..release/summer.tidy"] {
            XCTAssertEqual(WorkspaceFile.references(in: "Looked through `\(code)`.").map(\.path), [], code)
            XCTAssertNil(WorkspaceFile.normalizeInlineCode(code), code)
        }
    }

    func testALineOfCodeInThreeBackticksDoesntHideTheFilesAfterIt() {
        XCTAssertEqual(WorkspaceFile.references(in: "```npm test```\nIt passed, and `outputs/plan.md` is ready.").map(\.path), ["outputs/plan.md"])
        XCTAssertEqual(
            WorkspaceFile.prepareSpacedMarkdownFileLinks(in: "```npm test```\n[plan](outputs/my plan.md)"),
            "```npm test```\n[plan](outputs/my%20plan.md)"
        )
        XCTAssertEqual(WorkspaceFile.references(in: "```sh\noutputs/plan.md\n```").map(\.path), [], "a real block still hides what's in it")
        XCTAssertEqual(WorkspaceFile.references(in: "~~~ `sh`\noutputs/plan.md\n~~~").map(\.path), [], "and one of tildes may have a backtick after them")
    }

    func testALineThatOnlyStartsLikeAReferenceIsReadAsWords() {
        let replies: [(String, [String])] = [
            ("[Done]: I saved outputs/plan.md and notes.md", ["outputs/plan.md", "notes.md"]),
            ("[^1]: see outputs/notes.md for more", ["outputs/notes.md"]),
            ("[Plan]: <outputs/plan.md> and outputs/notes.md", ["outputs/plan.md", "outputs/notes.md"]),
            ("[1]: outputs/plan.pdf \"The plan\"", ["outputs/plan.pdf"]),
            ("[1]: <outputs/My Plan.pdf> 'The plan'", ["outputs/My Plan.pdf"]),
        ]
        for (reply, files) in replies {
            XCTAssertEqual(WorkspaceFile.references(in: reply).map(\.path), files, reply)
        }
    }

    func testThePhoneHubKnowsTheSameFileNames() throws {
        let hub = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("hub/src/requests.mjs"), encoding: .utf8)
        let list = try XCTUnwrap(hub.firstMatch(of: #/const OTHER_FILE_EXTENSIONS = new Set\(\[(?<items>[\s\S]*?)\]\);/#)?.output.items)
        XCTAssertEqual(Set(list.matches(of: #/'(\w+)'/#).map { String($0.output.1) }), WorkspaceFile.otherFileExtensions, "Copy WorkspaceFile.otherFileExtensions into OTHER_FILE_EXTENSIONS in hub/src/requests.mjs.")
    }

    func testGuardrailsRejectCrossUserHomeNestedRootTruncationAndHandleComplexMarkdown() {
        XCTAssertNil(WorkspaceFile.normalize("/home/bob/kittens/helper/secret.md", roots: ["/home/alice/kittens/helper"], isServer: false))
        XCTAssertNil(WorkspaceFile.normalize("/home/bob/kittens/helper/secret.md", roots: ["/home/alice/kittens/helper"], isServer: true))
        XCTAssertEqual(
            WorkspaceFile.normalize("/Users/alice/work/sub/README.md", roots: ["/Users/alice/work", "/Users/alice/work/sub"])?.path,
            "sub/README.md"
        )

        XCTAssertEqual(
            WorkspaceFile.references(in: "[Draft [v2]](outputs/My%20Report.pdf)").map(\.path),
            ["outputs/My Report.pdf"]
        )
        XCTAssertEqual(
            WorkspaceFile.references(in: "[Draft [v2]](outputs/My Report.pdf)").map(\.path),
            ["outputs/My Report.pdf"]
        )
        XCTAssertEqual(
            WorkspaceFile.references(in: "[Spec][1]\n\n[1]: <outputs/My Report.pdf>").map(\.path),
            ["outputs/My Report.pdf"]
        )
        XCTAssertEqual(
            WorkspaceFile.references(in: "[Spec][1]\n\n[1]: schema/api.proto").map(\.path),
            ["schema/api.proto"]
        )
        XCTAssertEqual(
            WorkspaceFile.references(in: "[See\nschema](schema/api.proto)").map(\.path),
            ["schema/api.proto"]
        )
        XCTAssertEqual(
            WorkspaceFile.references(in: "See **outputs/report.pdf** and **outputs/plan.md is ready**.").map(\.path),
            ["outputs/report.pdf", "outputs/plan.md"]
        )
        let rewritten = WorkspaceFile.prepareSpacedMarkdownFileLinks(in: "[I](outputs/a>b c.md)")
        XCTAssertEqual(rewritten, "[I](outputs/a%3Eb%20c.md)")
        XCTAssertEqual(WorkspaceFile.normalize("outputs/a%3Eb%20c.md")?.path, "outputs/a>b c.md")
        XCTAssertEqual(
            WorkspaceFile.references(in: "Saved `outputs/Q1 - Final Report.pdf` and [fix `a]b`](outputs/code-label.pdf).").map(\.path),
            ["outputs/Q1 - Final Report.pdf", "outputs/code-label.pdf"]
        )
        XCTAssertEqual(
            WorkspaceFile.references(in: "Status [pending: see `outputs/swallowed.pdf` and [b](outputs/b.pdf)").map(\.path),
            ["outputs/swallowed.pdf", "outputs/b.pdf"]
        )
        XCTAssertEqual(
            WorkspaceFile.references(in: "[bad](unclosed and [Report](outputs/My Report.pdf)").map(\.path),
            ["outputs/My Report.pdf"]
        )
    }
}
