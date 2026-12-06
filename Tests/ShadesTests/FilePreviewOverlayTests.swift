import AppKit
import PDFKit
@testable import Shades
import ShadesContext
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class FilePreviewOverlayTests: XCTestCase {
    private let steve = Kitten(name: "Steve Pawsniak", role: "Professional", covers: "", folder: "/k/steve")
    private let at = Date(timeIntervalSince1970: 1_000_000)

    private final class KeyWindow: NSWindow {
        override var isKeyWindow: Bool { true }
    }

    override func setUp() async throws {
        QuietFocus.fullKeyboardAccess = { true }
    }

    override func tearDown() async throws {
        QuietFocus.fullKeyboardAccess = { NSApplication.shared.isFullKeyboardAccessEnabled }
    }

    private func clickCenter(of targetView: NSView, file: StaticString = #filePath, line: UInt = #line) throws {
        let window = try XCTUnwrap(targetView.window, file: file, line: line)
        window.contentView?.layoutSubtreeIfNeeded()
        let root = try XCTUnwrap(window.contentView?.superview ?? window.contentView, file: file, line: line)
        let center = NSPoint(x: targetView.bounds.midX, y: targetView.bounds.midY)
        let spot = targetView.convert(center, to: nil)
        let hit = try XCTUnwrap(root.hitTest(root.convert(spot, from: nil)), file: file, line: line)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(
                with: type,
                location: spot,
                modifierFlags: [],
                timestamp: 0,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: 1
            ), file: file, line: line)
            if type == .leftMouseDown { hit.mouseDown(with: event) } else { hit.mouseUp(with: event) }
        }
    }

    private func pressSpace(on targetView: NSView, in window: NSWindow) throws {
        XCTAssertTrue(window.makeFirstResponder(targetView))
        let down = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49))
        let up = try XCTUnwrap(NSEvent.keyEvent(with: .keyUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49))
        targetView.keyDown(with: down)
        targetView.keyUp(with: up)
    }

    private func host(files: [ExchangeFile], reply: String = "Done.") -> (window: KeyWindow, view: ChannelsView) {
        let thread = AgentThread(id: "t1", title: "Preview test", projectTitle: "Steve", status: .completed, model: "m", updatedAt: at, projectPath: steve.folder)
        let exchange = Exchange(id: "e1", asker: .you, askedAt: at, ask: "Inspect these", reply: reply, repliedAt: at.addingTimeInterval(5), files: files)
        let book = ChannelBook.build(kittens: [steve], threads: [thread], transcripts: ["t1": [exchange]], isReading: false, unreadable: 0, cantReachT3: false)
        let frame = NSRect(x: 0, y: 0, width: 1100, height: 700)
        let window = KeyWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.autorecalculatesKeyViewLoop = true
        let view = ChannelsView(frame: frame)
        window.contentView = view
        view.show(book)
        view.select(.thread("t1", in: .channel(.of(steve))))
        view.layoutSubtreeIfNeeded()
        return (window, view)
    }

    func testAttachedFileTileClickKeyboardCopyModeToggleExternalOpenEscapeAndFocusRestore() async throws {
        let jsonFile = ExchangeFile(name: "config.json", attachmentID: "att-json", mimeType: "application/json", byteCount: 64)
        let shown = host(files: [jsonFile])
        var copied: [String] = []
        var openedExternal: [(name: String, data: Data, mimeType: String?)] = []
        shown.view.onCopy = { copied.append($0) }
        shown.view.onOpenExternalAttachment = { name, data, mime in
            openedExternal.append((name, data, mime))
        }
        shown.view.fetchAttachment = { threadID, id, _ in
            guard threadID == "t1", id == "att-json" else { return nil }
            return DownloadedAttachment(id: id, mimeType: "application/json", data: Data(#"{"b":2,"a":1}"#.utf8))
        }

        let askRow = try XCTUnwrap(shown.view.threadPane.shownMessageRows.first { $0.message.id == "e1:ask" })
        XCTAssertEqual(askRow.fileTiles.count, 1)
        let tile = askRow.fileTiles[0]
        XCTAssertTrue(tile.isArmed)

        XCTAssertTrue(shown.window.makeFirstResponder(tile))
        try pressSpace(on: tile, in: shown.window)

        let overlay = try XCTUnwrap(shown.view.threadPane.filePreview)
        await until { overlay.textView != nil }
        XCTAssertEqual(overlay.displayMode, .formatted)
        XCTAssertTrue(overlay.textView?.string.contains("\n") == true)
        XCTAssertEqual(overlay.modeControl?.titles, [CatWords.prettyMode, CatWords.rawMode])

        try clickCenter(of: overlay.copyButton)
        XCTAssertEqual(copied.count, 1)
        XCTAssertTrue(copied[0].contains("\"a\""))

        overlay.modeControl?.pick(CatWords.rawMode)
        XCTAssertEqual(overlay.displayMode, .raw)
        XCTAssertEqual(overlay.textView?.string, #"{"b":2,"a":1}"#)

        try clickCenter(of: overlay.openExternalButton)
        XCTAssertEqual(openedExternal.count, 1)
        XCTAssertEqual(openedExternal[0].name, "config.json")

        XCTAssertTrue(shown.view.perform(.escape))
        XCTAssertNil(shown.view.threadPane.filePreview)
        XCTAssertFalse(shown.view.threadPane.isHidden, "Escape closes the preview before closing the thread")
        XCTAssertTrue(shown.window.firstResponder === tile, "focus returns to the clicked tile")
    }

    func testAllPreviewRenderersMarkdownCSVPDFImageBinaryAndErrorRetry() async throws {
        let mdFile = ExchangeFile(name: "notes.md", attachmentID: "att-md", mimeType: "text/markdown", byteCount: 30)
        let csvFile = ExchangeFile(name: "metrics.csv", attachmentID: "att-csv", mimeType: "text/csv", byteCount: 30)
        let pdfFile = ExchangeFile(name: "spec.pdf", attachmentID: "att-pdf", mimeType: "application/pdf", byteCount: 1200)
        let binFile = ExchangeFile(name: "archive.zip", attachmentID: "att-bin", mimeType: "application/zip", byteCount: 16)
        let failFile = ExchangeFile(name: "flaky.txt", attachmentID: "att-flaky", mimeType: "text/plain", byteCount: 10)
        let shown = host(files: [mdFile, csvFile, pdfFile, binFile, failFile])

        let pdfBytes = try Data(contentsOf: try XCTUnwrap(Demo.samplePDF()))
        var flakyAttempts = 0
        shown.view.fetchAttachment = { _, id, _ in
            switch id {
            case "att-md":
                return DownloadedAttachment(id: id, mimeType: "text/markdown", data: Data("# Title\n\n**Bold** item".utf8))
            case "att-csv":
                return DownloadedAttachment(id: id, mimeType: "text/csv", data: Data("Font,Size\nSilkscreen,12\nSF Pro,14\n".utf8))
            case "att-pdf":
                return DownloadedAttachment(id: id, mimeType: "application/pdf", data: pdfBytes)
            case "att-bin":
                return DownloadedAttachment(id: id, mimeType: "application/zip", data: Data([0x50, 0x4B, 0x03, 0x04, 0x00, 0xFF]))
            case "att-flaky":
                flakyAttempts += 1
                return flakyAttempts == 1 ? nil : DownloadedAttachment(id: id, mimeType: "text/plain", data: Data("recovered".utf8))
            default:
                return nil
            }
        }

        let askRow = try XCTUnwrap(shown.view.threadPane.shownMessageRows.first { $0.message.id == "e1:ask" })
        XCTAssertEqual(askRow.fileTiles.count, 5)

        try clickCenter(of: askRow.fileTiles[0])
        let mdOverlay = try XCTUnwrap(shown.view.threadPane.filePreview)
        await until { mdOverlay.textView != nil }
        XCTAssertEqual(mdOverlay.modeControl?.titles, [CatWords.renderedMode, CatWords.rawMode])
        mdOverlay.modeControl?.pick(CatWords.rawMode)
        XCTAssertEqual(mdOverlay.textView?.string, "# Title\n\n**Bold** item")
        try clickCenter(of: mdOverlay.closeButton)
        XCTAssertNil(shown.view.threadPane.filePreview)

        try clickCenter(of: askRow.fileTiles[1])
        let csvOverlay = try XCTUnwrap(shown.view.threadPane.filePreview)
        await until { csvOverlay.tableView != nil }
        XCTAssertEqual(csvOverlay.modeControl?.titles, [CatWords.tableMode, CatWords.rawMode])
        XCTAssertEqual(csvOverlay.tableView?.table.headers, ["Font", "Size"])
        XCTAssertEqual(csvOverlay.tableView?.table.rows.count, 2)
        csvOverlay.modeControl?.pick(CatWords.rawMode)
        XCTAssertEqual(csvOverlay.textView?.string, "Font,Size\nSilkscreen,12\nSF Pro,14\n")
        shown.view.threadPane.dismissFilePreview()

        try clickCenter(of: askRow.fileTiles[2])
        let pdfOverlay = try XCTUnwrap(shown.view.threadPane.filePreview)
        await until { pdfOverlay.pdfView != nil }
        XCTAssertEqual(pdfOverlay.pdfView?.document?.pageCount, 1)
        XCTAssertFalse(pdfOverlay.zoomInButton.isHidden)
        let beforeScale = try XCTUnwrap(pdfOverlay.pdfView?.scaleFactor)
        try clickCenter(of: pdfOverlay.zoomInButton)
        XCTAssertGreaterThan(try XCTUnwrap(pdfOverlay.pdfView?.scaleFactor), beforeScale)
        shown.view.threadPane.dismissFilePreview()

        try clickCenter(of: askRow.fileTiles[3])
        let binOverlay = try XCTUnwrap(shown.view.threadPane.filePreview)
        await until { !binOverlay.primaryOpenButton.isHidden }
        XCTAssertTrue(binOverlay.copyButton.isHidden)
        shown.view.threadPane.dismissFilePreview()

        try clickCenter(of: askRow.fileTiles[4])
        let flakyOverlay = try XCTUnwrap(shown.view.threadPane.filePreview)
        await until { !flakyOverlay.retryButton.isHidden }
        try clickCenter(of: flakyOverlay.retryButton)
        await until { flakyOverlay.textView?.string == "recovered" }
        XCTAssertEqual(flakyAttempts, 2)

        let backdropPoint = NSPoint(x: flakyOverlay.bounds.maxX - 6, y: flakyOverlay.bounds.midY)
        let spot = flakyOverlay.convert(backdropPoint, to: nil)
        let root = try XCTUnwrap(shown.window.contentView?.superview ?? shown.window.contentView)
        let hit = try XCTUnwrap(root.hitTest(root.convert(spot, from: nil)))
        XCTAssertTrue(hit === flakyOverlay)
        let down = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: spot, modifierFlags: [], timestamp: 0, windowNumber: shown.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        let up = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: spot, modifierFlags: [], timestamp: 0, windowNumber: shown.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        hit.mouseDown(with: down)
        hit.mouseUp(with: up)
        XCTAssertNil(shown.view.threadPane.filePreview, "clicking backdrop dismisses the preview")
    }

    func testImagePreviewAndExternalAttachmentWriteUsesSafeExtensionAndMode() throws {
        let opener = WorkspaceFileOpener()
        defer { opener.cleanup() }
        let safeURL = try XCTUnwrap(opener.writeAttachment(name: "evil.command", data: Data("echo hi".utf8), mimeType: "text/plain"))
        XCTAssertEqual(safeURL.pathExtension.lowercased(), "txt", "unsafe external attachment extensions are neutralized to .txt")
        let attrs = try FileManager.default.attributesOfItem(atPath: safeURL.path)
        XCTAssertEqual(((attrs[.posixPermissions] as? Int) ?? 0) & 0o777, 0o600)

        let png = try XCTUnwrap(Demo.samplePicture())
        let loaded = FilePreviewOverlay.Loaded(name: "shot.png", data: png, mimeType: "image/png")
        XCTAssertEqual(loaded.kind, .image)
        XCTAssertNotNil(loaded.image)

        for dangerous in ["page.webarchive", "home.fileloc", "wifi.mobileconfig", "page.xhtml", "run.scptd", "Install.mpkg", "lib.php", "cfg.xml", "app.ts", "disk.iso"] {
            let written = try XCTUnwrap(opener.writeAttachment(name: dangerous, data: Data("data".utf8), mimeType: nil))
            XCTAssertEqual(written.pathExtension.lowercased(), "txt", "\(dangerous) must be neutralized to .txt")
        }
    }

    func testGuardrailsTableOutOfRangeDrawLinkBarNoOpenLinkMenuModalIsolationAndLargeFileSpeed() async throws {
        let table = DelimitedTable(headers: ["A", "B"], rows: [["1", "2"]])
        let tableView = FilePreviewTableView(table: table)
        let rep = try XCTUnwrap(tableView.bitmapImageRepForCachingDisplay(in: NSRect(x: 0, y: 0, width: 100, height: 100)))
        tableView.cacheDisplay(in: NSRect(x: 0, y: 500, width: 100, height: 100), to: rep)

        let mdFile = ExchangeFile(name: "links.md", attachmentID: "att-links", mimeType: "text/markdown", byteCount: 64)
        let bigJSONFile = ExchangeFile(name: "big.json", attachmentID: "att-big-json", mimeType: "application/json", byteCount: 240_000)
        let bigMDFile = ExchangeFile(name: "big.md", attachmentID: "att-big-md", mimeType: "text/markdown", byteCount: 495_000)
        let shown = host(files: [mdFile, bigJSONFile, bigMDFile])
        var openedLinks: [URL] = []
        shown.view.onOpenLink = { openedLinks.append($0) }

        let bigJSONBytes = Data(("[" + Array(repeating: #"{"k":"v","n":1}"#, count: 15_000).joined(separator: ",") + "]").utf8)
        let bigMDBytes = Data(String(repeating: "# Heading\n\nParagraph with **bold** and `code`.\n\n", count: 10_000).utf8)
        shown.view.fetchAttachment = { _, id, _ in
            switch id {
            case "att-links":
                return DownloadedAttachment(id: id, mimeType: "text/markdown", data: Data("Check [phish](https://evil.example/phish)".utf8))
            case "att-big-json":
                return DownloadedAttachment(id: id, mimeType: "application/json", data: bigJSONBytes)
            case "att-big-md":
                return DownloadedAttachment(id: id, mimeType: "text/markdown", data: bigMDBytes)
            default:
                return nil
            }
        }

        let askRow = try XCTUnwrap(shown.view.threadPane.shownMessageRows.first { $0.message.id == "e1:ask" })
        try clickCenter(of: askRow.fileTiles[0])
        let overlay = try XCTUnwrap(shown.view.threadPane.filePreview)
        await until { overlay.textView != nil }

        let tv = try XCTUnwrap(overlay.textView)
        tv.setSelectedRange(NSRange(location: 0, length: 5))
        let menuTitles = (tv.menu(for: NSEvent())?.items ?? []).map(\.title)
        XCTAssertFalse(menuTitles.contains("Open Link"))
        XCTAssertFalse(menuTitles.contains("Open With"))

        XCTAssertFalse(shown.view.pickNewestDecisionKey(1), "number keys must not leak behind modal FilePreviewOverlay")

        tv.clicked(onLink: URL(string: "https://evil.example/phish")!, at: 6)
        XCTAssertTrue(openedLinks.isEmpty, "clicking link in markdown preview must confirm via LinkBar")
        XCTAssertFalse(shown.view.threadPane.linkBar.isHidden)

        try clickCenter(of: askRow.fileTiles[1])
        let jsonOverlay = try XCTUnwrap(shown.view.threadPane.filePreview)
        let jsonStart = DispatchTime.now().uptimeNanoseconds
        await until { jsonOverlay.textView != nil }
        let jsonSeconds = Double(DispatchTime.now().uptimeNanoseconds - jsonStart) / 1_000_000_000
        XCTAssertLessThan(jsonSeconds, 1.5, "large JSON preview must not freeze the UI")

        shown.view.select(.activity)
        XCTAssertNil(shown.view.threadPane.filePreview, "navigating away from thread must dismiss FilePreviewOverlay")

        let hugePDFData = Data("%PDF-1.4\n".utf8) + Data(repeating: 0x20, count: FilePreviewKind.pdf.maxPreviewBytes + 128)
        let oversizedPDF = FilePreviewOverlay.Loaded(name: "blob", data: hugePDFData, mimeType: "application/pdf")
        XCTAssertEqual(oversizedPDF.kind, .binary, "oversized PDF must fall back to binary")
    }
}
