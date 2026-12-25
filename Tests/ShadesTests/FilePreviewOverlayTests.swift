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

    private func overlay(_ name: String, _ data: Data, _ mimeType: String, in size: NSSize) -> (window: KeyWindow, overlay: FilePreviewOverlay) {
        let frame = NSRect(origin: .zero, size: size)
        let window = KeyWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let overlay = FilePreviewOverlay(request: .attachment(threadID: "t1", file: ChannelFile(name: name, mimeType: mimeType)), onClose: {})
        overlay.frame = frame
        window.contentView = overlay
        overlay.showLoaded(FilePreviewOverlay.Loaded(name: name, data: data, mimeType: mimeType))
        overlay.layoutSubtreeIfNeeded()
        return (window, overlay)
    }

    func testAPDFsZoomSaysTheSizeItsReallyShownAt() throws {
        let bytes = try Data(contentsOf: try XCTUnwrap(Demo.samplePDF()))
        let (window, overlay) = overlay("spec.pdf", bytes, "application/pdf", in: NSSize(width: 1100, height: 700))
        let pdf = try XCTUnwrap(overlay.pdfView)
        func shown() -> String? { overlay.zoomResetButton.accessibilityLabel() }
        func real() -> String { "\(Int((pdf.scaleFactor * 100).rounded()))%" }

        let fitted = pdf.scaleFactor
        XCTAssertNotEqual(real(), "100%", "it opens as wide as the preview, which isn't its real size")
        XCTAssertEqual(shown(), real())

        try clickCenter(of: overlay.zoomInButton)
        XCTAssertGreaterThan(pdf.scaleFactor, fitted)
        XCTAssertEqual(shown(), real())
        try clickCenter(of: overlay.zoomResetButton)
        overlay.layoutSubtreeIfNeeded()
        XCTAssertEqual(pdf.scaleFactor, fitted, accuracy: 0.01)
        XCTAssertEqual(shown(), real())

        window.setContentSize(NSSize(width: 760, height: 700))
        overlay.layoutSubtreeIfNeeded()
        pdf.layoutSubtreeIfNeeded()
        overlay.layoutSubtreeIfNeeded()
        XCTAssertLessThan(pdf.scaleFactor, fitted)
        XCTAssertEqual(shown(), real(), "and follows the window")
    }

    func testCopyPressedTwiceStillLosesItsTick() throws {
        let (window, overlay) = overlay("notes.txt", Data("Plain words".utf8), "text/plain", in: NSSize(width: 1100, height: 700))
        let before = overlay.copyButton.leadingSymbol
        try clickCenter(of: overlay.copyButton)
        XCTAssertEqual(overlay.copyButton.leadingSymbol, "checkmark")
        try clickCenter(of: overlay.copyButton)
        XCTAssertEqual(overlay.copyButton.leadingSymbol, "checkmark")
        XCTAssertTrue(runMainLoop { overlay.copyButton.leadingSymbol != "checkmark" })
        XCTAssertEqual(overlay.copyButton.leadingSymbol, before)
        withExtendedLifetime(window) {}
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

    func testAJSONFileIsCalledBrokenOnlyWhenItIs() async throws {
        func list(_ count: Int) -> String { "[" + Array(repeating: #"{"k":"v","n":1}"#, count: count).joined(separator: ",") + "]" }
        let files: [(name: String, text: String, notice: String?)] = [
            ("small.json", #"{"a":1}"#, nil),
            ("number.json", "42", nil),
            ("large.json", list(15_000), CatWords.largeJSONNotice),
            ("cut.json", list(40_000), CatWords.previewTruncated),
            ("broken.json", "{broken", CatWords.invalidJSONNotice),
        ]
        let shown = host(files: files.map { ExchangeFile(name: $0.name, attachmentID: $0.name, mimeType: "application/json", byteCount: $0.text.utf8.count) })
        shown.view.fetchAttachment = { _, id, _ in
            files.first { $0.name == id }.map { DownloadedAttachment(id: id, mimeType: "application/json", data: Data($0.text.utf8)) }
        }
        let row = try XCTUnwrap(shown.view.threadPane.shownMessageRows.first { $0.message.id == "e1:ask" })
        for (index, file) in files.enumerated() {
            row.fileTiles[index].onPress?()
            let overlay = try XCTUnwrap(shown.view.threadPane.filePreview, file.name)
            await until { overlay.textView != nil }
            XCTAssertEqual(overlay.noticeLine, file.notice, file.name)
            shown.view.threadPane.dismissFilePreview(restoreFocus: false)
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

    func testInlineFileLinksOpenPreviewDirectlyOnClickAndKeyboardBeyondCardCap() async throws {
        let extraFiles = (1...35).map { "`outputs/doc\($0).md`" }.joined(separator: ", ")
        let reply = "Saved [Final Spec](file:///k/steve/outputs/Final%20Spec.pdf), `/k/steve/outputs/draft.tex:12`, and \(extraFiles)."
        let shown = host(files: [], reply: reply)
        var openedLinks: [URL] = []
        shown.view.onOpenLink = { openedLinks.append($0) }

        let pdfBytes = try Data(contentsOf: try XCTUnwrap(Demo.samplePDF()))
        shown.view.fetchWorkspaceFile = { threadID, path in
            guard threadID == "t1", let ref = WorkspaceFile.validate(path) else { return nil }
            switch path {
            case "outputs/Final Spec.pdf":
                return WorkspaceFileData(ref: ref, data: pdfBytes)
            case "outputs/draft.tex":
                return WorkspaceFileData(ref: ref, data: Data("\\section{Overview}\nHello.".utf8))
            case "outputs/doc35.md":
                return WorkspaceFileData(ref: ref, data: Data("# Thirty-Five\n\nStill previewable inline.".utf8))
            default:
                return nil
            }
        }

        let replyRow = try XCTUnwrap(shown.view.threadPane.shownMessageRows.first { $0.message.id == "e1:reply" })
        XCTAssertEqual(replyRow.fileCards.count, WorkspaceFile.maxPerMessage)

        let textView = try XCTUnwrap(replyRow.textBlocks.first?.view)
        let storage = try XCTUnwrap(textView.textStorage)
        let layoutManager = try XCTUnwrap(textView.layoutManager)
        let textContainer = try XCTUnwrap(textView.textContainer)
        layoutManager.ensureLayout(for: textContainer)

        var fileRanges: [(path: String, range: NSRange)] = []
        storage.enumerateAttribute(.channelFile, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            if let path = value as? String { fileRanges.append((path, range)) }
        }
        let pdfRange = try XCTUnwrap(fileRanges.first { $0.path == "outputs/Final Spec.pdf" }?.range)
        let doc35Range = try XCTUnwrap(fileRanges.first { $0.path == "outputs/doc35.md" }?.range)

        let pdfGlyphs = layoutManager.glyphRange(forCharacterRange: pdfRange, actualCharacterRange: nil)
        let pdfRect = layoutManager.boundingRect(forGlyphRange: pdfGlyphs, in: textContainer)
        textView.scrollToVisible(pdfRect)
        shown.window.contentView?.layoutSubtreeIfNeeded()
        let pdfPoint = NSPoint(x: pdfRect.midX, y: pdfRect.midY)
        let pdfSpot = textView.convert(pdfPoint, to: nil)
        let root = try XCTUnwrap(shown.window.contentView?.superview ?? shown.window.contentView)
        let hit = try XCTUnwrap(root.hitTest(root.convert(pdfSpot, from: nil)))
        XCTAssertTrue(hit === textView)

        let down = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: pdfSpot, modifierFlags: [], timestamp: 0, windowNumber: shown.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        let up = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: pdfSpot, modifierFlags: [], timestamp: 0, windowNumber: shown.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        hit.mouseDown(with: down)
        hit.mouseUp(with: up)

        let pdfOverlay = try XCTUnwrap(shown.view.threadPane.filePreview)
        await until { pdfOverlay.pdfView != nil }
        XCTAssertTrue(openedLinks.isEmpty, "inline file link must open in-app preview directly without LinkBar or browser")
        XCTAssertTrue(shown.view.threadPane.linkBar.isHidden)
        shown.view.threadPane.dismissFilePreview()

        XCTAssertTrue(shown.window.makeFirstResponder(textView))
        textView.setSelectedRange(NSRange(location: doc35Range.location, length: 0))
        let returnKey = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: shown.window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        textView.keyDown(with: returnKey)

        let mdOverlay = try XCTUnwrap(shown.view.threadPane.filePreview)
        await until { mdOverlay.textView != nil }
        XCTAssertEqual(mdOverlay.modeControl?.titles, [CatWords.renderedMode, CatWords.rawMode])
        mdOverlay.modeControl?.pick(CatWords.rawMode)
        XCTAssertEqual(mdOverlay.textView?.string, "# Thirty-Five\n\nStill previewable inline.")
        shown.view.threadPane.dismissFilePreview()
    }

    func testLinkBarShowsPreviewOnlyForPublicHTTPSDirectFilesAndOpensRemotePreview() async throws {
        let reply = "See [Spec](https://docs.example/files/spec.pdf), [Docs](https://docs.example/guide), and [Local](http://127.0.0.1/a.pdf)."
        let shown = host(files: [], reply: reply)
        var openedLinks: [URL] = []
        shown.view.onOpenLink = { openedLinks.append($0) }

        let pdfBytes = try Data(contentsOf: try XCTUnwrap(Demo.samplePDF()))
        var fetchedURLs: [URL] = []
        shown.view.threadPane.fetchRemoteFile = { url in
            fetchedURLs.append(url)
            return RemoteFilePreview.Downloaded(name: "spec.pdf", url: url, kind: .pdf, mimeType: "application/pdf", data: pdfBytes)
        }

        let replyRow = try XCTUnwrap(shown.view.threadPane.shownMessageRows.first { $0.message.id == "e1:reply" })
        let textView = try XCTUnwrap(replyRow.textBlocks.first?.view)

        let docsURL = URL(string: "https://docs.example/guide")!
        textView.clicked(onLink: docsURL, at: 0)
        XCTAssertFalse(shown.view.threadPane.linkBar.isHidden)
        XCTAssertTrue(shown.view.threadPane.linkBar.preview.isHidden, "HTML page link must not show Preview")

        let localURL = URL(string: "http://127.0.0.1/a.pdf")!
        textView.clicked(onLink: localURL, at: 0)
        XCTAssertTrue(shown.view.threadPane.linkBar.preview.isHidden, "non-HTTPS loopback link must not show Preview")

        let pdfURL = URL(string: "https://docs.example/files/spec.pdf")!
        textView.clicked(onLink: pdfURL, at: 0)
        shown.view.layoutSubtreeIfNeeded()
        XCTAssertFalse(shown.view.threadPane.linkBar.preview.isHidden, "public HTTPS direct PDF link must show Preview")

        try clickCenter(of: shown.view.threadPane.linkBar.preview)
        XCTAssertTrue(shown.view.threadPane.linkBar.isHidden)
        XCTAssertTrue(openedLinks.isEmpty, "Preview must not launch external browser")

        let overlay = try XCTUnwrap(shown.view.threadPane.filePreview)
        await until { overlay.pdfView != nil }
        XCTAssertEqual(fetchedURLs, [pdfURL])
        XCTAssertEqual(overlay.openExternalButton.accessibilityLabel(), CatWords.openInBrowser)

        try clickCenter(of: overlay.openExternalButton)
        XCTAssertEqual(openedLinks, [pdfURL], "Open in Browser inside remote preview must open the URL")
        shown.view.threadPane.dismissFilePreview()

        textView.clicked(onLink: pdfURL, at: 0)
        shown.view.layoutSubtreeIfNeeded()
        try pressSpace(on: shown.view.threadPane.linkBar.preview, in: shown.window)
        let secondOverlay = try XCTUnwrap(shown.view.threadPane.filePreview)
        await until { secondOverlay.pdfView != nil }
        XCTAssertEqual(fetchedURLs.count, 2, "Space on LinkBar Preview button activates remote preview")
        shown.view.threadPane.dismissFilePreview()
    }

    func testDynamicOtherWorkspaceFileRendersUTF8AndNeutralizesUnsafeExtensionOnExternalOpen() throws {
        let utf8Loaded = FilePreviewOverlay.Loaded(name: "schema.proto", data: Data("syntax = \"proto3\";\n".utf8), mimeType: "text/plain")
        XCTAssertEqual(utf8Loaded.kind, .text)
        XCTAssertEqual(utf8Loaded.rawText, "syntax = \"proto3\";\n")

        let binLoaded = FilePreviewOverlay.Loaded(name: "weights.bin", data: Data([0x00, 0xFF, 0xFE, 0x01]), mimeType: "application/octet-stream")
        XCTAssertEqual(binLoaded.kind, .binary)
        XCTAssertNil(binLoaded.rawText)

        let opener = WorkspaceFileOpener()
        defer { opener.cleanup() }
        let protoRef = try XCTUnwrap(WorkspaceFile.validate("api/schema.proto"))
        let written = try XCTUnwrap(opener.write(WorkspaceFileData(ref: protoRef, data: Data("syntax = \"proto3\";\n".utf8))))
        XCTAssertEqual(written.pathExtension.lowercased(), "txt", "unknown .other extension opens safely as .txt")
    }

    func testRemoteFilePreviewSSRFGuardrailsRejectUnsafeHostsRedirectsAndBodies() async throws {
        let blockedURLs = [
            "http://docs.example/spec.pdf",
            "file:///etc/passwd.pdf",
            "data:application/pdf;base64,JVBERi0=",
            "javascript:alert(1)",
            "https://user:pass@docs.example/spec.pdf",
            "https://localhost/spec.pdf",
            "https://host.local/spec.pdf",
            "https://service.internal/spec.pdf",
            "https://mac.tailnet.ts.net/spec.pdf",
            "https://router.lan/spec.pdf",
            "https://intranet/spec.pdf",
            "https://127.0.0.1/spec.pdf",
            "https://10.0.0.1/spec.pdf",
            "https://172.16.0.1/spec.pdf",
            "https://192.168.1.1/spec.pdf",
            "https://169.254.169.254/spec.pdf",
            "https://100.64.0.1/spec.pdf",
            "https://224.0.0.1/spec.pdf",
            "https://0.0.0.0/spec.pdf",
            "https://[::1]/spec.pdf",
            "https://[::]/spec.pdf",
            "https://[fe80::1]/spec.pdf",
            "https://[fc00::1]/spec.pdf",
            "https://[ff02::1]/spec.pdf",
            "https://[::ffff:127.0.0.1]/spec.pdf",
            "https://[64:ff9b::1]/spec.pdf",
            "https://docs.example/page.html",
            "https://docs.example/vector.svg",
            "https://docs.example/archive.zip",
        ]
        for raw in blockedURLs {
            let url = try XCTUnwrap(URL(string: raw))
            XCTAssertNil(RemoteFilePreview.previewableKind(for: url), "must reject \(raw)")
        }

        let publicURL = URL(string: "https://docs.example/spec.pdf")!
        XCTAssertEqual(RemoteFilePreview.previewableKind(for: publicURL), .pdf)

        let privateResolved = await RemoteFilePreview.fetch(
            publicURL,
            resolve: { _ in [[93, 184, 216, 34], [127, 0, 0, 1]] },
            get: { _ in XCTFail("must not connect when any resolved IP is private"); return nil }
        )
        XCTAssertNil(privateResolved)

        let reservedResolved = await RemoteFilePreview.fetch(
            publicURL,
            resolve: { _ in [[198, 18, 0, 1]] },
            get: { _ in XCTFail("must not connect to RFC 6890 benchmark range"); return nil }
        )
        XCTAssertNil(reservedResolved)

        let nat64Resolved = await RemoteFilePreview.fetch(
            publicURL,
            resolve: { _ in [[0x00, 0x64, 0xff, 0x9b, 0, 0, 0, 0, 0, 0, 0, 0, 127, 0, 0, 1]] },
            get: { _ in XCTFail("must not connect to NAT64 well-known prefix"); return nil }
        )
        XCTAssertNil(nat64Resolved)

        let downgradeRedirect = await RemoteFilePreview.fetch(
            publicURL,
            resolve: { _ in [[93, 184, 216, 34]] },
            get: { req in
                XCTAssertEqual(req.address, [93, 184, 216, 34])
                return PictureResponse(status: 302, headers: ["location": "http://cdn.example/spec.pdf"], body: Data())
            }
        )
        XCTAssertNil(downgradeRedirect, "must reject HTTPS to HTTP downgrade redirect")

        var redirectHosts: [String] = []
        let privateRedirect = await RemoteFilePreview.fetch(
            publicURL,
            resolve: { host in
                redirectHosts.append(host)
                return host == "cdn.example" ? [[169, 254, 169, 254]] : [[93, 184, 216, 34]]
            },
            get: { req in
                if req.url.host == "cdn.example" {
                    XCTFail("must not fetch redirect target resolving to link-local IP")
                }
                return PictureResponse(status: 302, headers: ["location": "https://cdn.example/spec.pdf"], body: Data())
            }
        )
        XCTAssertNil(privateRedirect)
        XCTAssertEqual(redirectHosts, ["docs.example", "cdn.example"])

        var hops = 0
        let tooManyRedirects = await RemoteFilePreview.fetch(
            publicURL,
            resolve: { _ in [[93, 184, 216, 34]] },
            get: { _ in
                hops += 1
                return PictureResponse(status: 302, headers: ["location": "https://docs.example/hop-\(hops).pdf"], body: Data())
            }
        )
        XCTAssertNil(tooManyRedirects)
        XCTAssertEqual(hops, RemoteFilePreview.redirectsFollowed + 1)

        let htmlMasquerade = await RemoteFilePreview.fetch(
            publicURL,
            resolve: { _ in [[93, 184, 216, 34]] },
            get: { _ in PictureResponse(status: 200, headers: ["content-type": "text/html; charset=utf-8"], body: Data("%PDF-1.4\n<html></html>".utf8)) }
        )
        XCTAssertNil(htmlMasquerade, "must reject HTML content-type even on .pdf URL")

        let svgMasquerade = await RemoteFilePreview.fetch(
            URL(string: "https://docs.example/pic.png")!,
            resolve: { _ in [[93, 184, 216, 34]] },
            get: { _ in PictureResponse(status: 200, headers: ["content-type": "image/svg+xml"], body: Data("<svg/>".utf8)) }
        )
        XCTAssertNil(svgMasquerade, "must reject SVG masquerading as .png")

        let badPDFHeader = await RemoteFilePreview.fetch(
            publicURL,
            resolve: { _ in [[93, 184, 216, 34]] },
            get: { _ in PictureResponse(status: 200, headers: ["content-type": "application/pdf"], body: Data("not a pdf".utf8)) }
        )
        XCTAssertNil(badPDFHeader)

        let oversizedMD = await RemoteFilePreview.fetch(
            URL(string: "https://docs.example/readme.md")!,
            resolve: { _ in [[93, 184, 216, 34]] },
            get: { _ in PictureResponse(status: 200, headers: ["content-type": "text/markdown"], body: Data(repeating: 0x41, count: FilePreviewKind.markdown.maxPreviewBytes + 1)) }
        )
        XCTAssertNil(oversizedMD)

        let validPDF = await RemoteFilePreview.fetch(
            publicURL,
            resolve: { _ in [[93, 184, 216, 34]] },
            get: { req in
                XCTAssertEqual(req.address, [93, 184, 216, 34])
                return PictureResponse(status: 200, headers: ["content-type": "application/pdf"], body: Data("%PDF-1.4\nbody".utf8))
            }
        )
        XCTAssertEqual(validPDF?.kind, .pdf)
        XCTAssertEqual(validPDF?.name, "spec.pdf")

        let specialAddresses: [[UInt8]] = [
            [192, 88, 99, 1],
            [0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff, 0, 0, 127, 0, 0, 1],
            [0x20, 0x02, 0x7f, 0x00, 0x00, 0x01, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1],
            [0x20, 0x01, 0x00, 0x00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1],
            [0x20, 0x01, 0x00, 0x02, 0x00, 0x00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1],
            [0x20, 0x01, 0x00, 0x10, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1],
        ]
        for addr in specialAddresses {
            XCTAssertFalse(WebPicture.isPublic(address: addr))
            let fetched = await RemoteFilePreview.fetch(
                publicURL,
                resolve: { _ in [addr] },
                get: { _ in XCTFail("must not connect to special non-public address"); return nil }
            )
            XCTAssertNil(fetched)
        }

        XCTAssertEqual(RemoteFilePreview.previewableKind(for: URL(string: "https://10.0.0.1.cdn.example.com/spec.pdf")!), .pdf)
        XCTAssertNil(RemoteFilePreview.previewableKind(for: URL(string: "https://0x7f.0.0.1/spec.pdf")!))
        XCTAssertNil(RemoteFilePreview.previewableKind(for: URL(string: "https://0177.0.0.1/spec.pdf")!))
        XCTAssertNil(RemoteFilePreview.previewableKind(for: URL(string: "https://012.0.0.1/spec.pdf")!))

        let svgAsPNG = await RemoteFilePreview.fetch(
            URL(string: "https://docs.example/pic.png")!,
            resolve: { _ in [[93, 184, 216, 34]] },
            get: { _ in PictureResponse(status: 200, headers: ["content-type": "image/png"], body: Data("<!-- x --><svg></svg>".utf8)) }
        )
        XCTAssertNil(svgAsPNG, "SVG payload sent as image/png must be rejected by magic bytes")
    }

    func testShadesTalkOnMacProducesNoWorkspaceFileCardsOrInlineFileLinks() throws {
        let talkThread = AgentThread(id: "t-talk", title: "Quick look", projectTitle: "Shades router", status: .completed, model: "m", updatedAt: at, projectPath: "/shades/router")
        let exchange = Exchange(id: "e1", asker: .you, askedAt: at, ask: "What is this?", reply: "See [README.md](README.md) and `outputs/notes.pdf`.", repliedAt: at)
        let book = ChannelBook.build(
            kittens: [steve],
            threads: [talkThread],
            transcripts: ["t-talk": [exchange]],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            withShades: ["t-talk"]
        )
        let reply = try XCTUnwrap(book.threads["t-talk"]?.messages.first { $0.kind == .reply })
        XCTAssertEqual(reply.workspaceFiles, [])
        let words = MessageWords(reply, look: ChannelSpeakerLook(.cat, in: book))
        let storage = try XCTUnwrap(words.words?.view.textStorage)
        var inlineFiles: [String] = []
        storage.enumerateAttribute(.channelFile, in: NSRange(location: 0, length: storage.length)) { value, _, _ in
            if let path = value as? String { inlineFiles.append(path) }
        }
        XCTAssertEqual(inlineFiles, [])
    }
}
