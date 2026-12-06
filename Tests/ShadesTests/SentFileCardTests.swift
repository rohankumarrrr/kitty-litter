import AppKit
@testable import Shades
import ShadesContext
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class SentFileCardTests: XCTestCase {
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

    private func book(reply: String) -> ChannelBook {
        let thread = AgentThread(id: "t1", title: "Fonts", projectTitle: "Steve", status: .completed, model: "m", updatedAt: at, projectPath: steve.folder)
        let exchange = Exchange(id: "e1", asker: .you, askedAt: at, ask: "Send the report.", reply: reply, repliedAt: at.addingTimeInterval(5))
        return ChannelBook.build(
            kittens: [steve],
            threads: [thread],
            transcripts: ["t1": [exchange]],
            isReading: false,
            unreadable: 0,
            cantReachT3: false
        )
    }

    private func host(_ book: ChannelBook) -> (window: NSWindow, view: ChannelsView, actions: [MessagesAction], box: Box) {
        let box = Box()
        let frame = NSRect(x: 0, y: 0, width: 1100, height: 640)
        let window = KeyWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.autorecalculatesKeyViewLoop = true
        let view = ChannelsView(frame: frame)
        window.contentView = view
        view.onAction = { box.actions.append($0) }
        view.show(book)
        view.select(.thread("t1", in: .channel(.of(steve))))
        view.layoutSubtreeIfNeeded()
        box.actions = []
        return (window, view, box.actions, box)
    }

    private final class Box {
        var actions: [MessagesAction] = []
    }

    @MainActor
    private final class OpenedBox {
        var items: [(url: URL, kind: WorkspaceFileKind, fileMode: Int, dirMode: Int, bytes: Data)] = []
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

    func testClickAndKeyboardOpenWorkspaceFileCardInAppAndExternalButtonEmitsAction() async throws {
        let reply = "Done. See [report.pdf](outputs/report.pdf), `outputs/data.csv`, and https://example.com/guide."
        let shown = host(book(reply: reply))
        shown.view.fetchWorkspaceFile = { _, path in
            guard let ref = WorkspaceFile.validate(path) else { return nil }
            let data = ref.kind == .pdf
                ? (Demo.samplePDF().flatMap { try? Data(contentsOf: $0) } ?? Data("%PDF-1.4\nhello".utf8))
                : Data("a,b\n1,2\n".utf8)
            return WorkspaceFileData(ref: ref, data: data)
        }
        let row = try XCTUnwrap(shown.view.threadPane.shownMessageRows.first { $0.message.id == "e1:reply" })

        XCTAssertEqual(row.fileCards.count, 2)
        XCTAssertEqual(row.fileCards[0].file.path, "outputs/report.pdf")
        XCTAssertEqual(row.fileCards[1].file.path, "outputs/data.csv")
        XCTAssertLessThanOrEqual(row.fileCards[0].frame.width, SentFileCardView.maxWidth)

        let yourRow = try XCTUnwrap(shown.view.threadPane.shownMessageRows.first { $0.message.id == "e1:ask" })
        XCTAssertTrue(yourRow.fileCards.isEmpty)

        try clickCenter(of: row.fileCards[0].openButton)
        XCTAssertTrue(shown.box.actions.isEmpty, "clicking a workspace file card previews in-app first")
        let pdfPreview = try XCTUnwrap(shown.view.threadPane.filePreview)
        XCTAssertEqual(pdfPreview.request, .workspace(threadID: "t1", file: row.fileCards[0].file))
        await until { !pdfPreview.openExternalButton.isHidden }
        try clickCenter(of: pdfPreview.openExternalButton)
        XCTAssertEqual(shown.box.actions.last, .openWorkspaceFile(threadID: "t1", file: row.fileCards[0].file))
        shown.view.threadPane.dismissFilePreview()
        XCTAssertNil(shown.view.threadPane.filePreview)

        let bodyPoint = NSPoint(x: row.fileCards[1].bounds.minX + 20, y: row.fileCards[1].bounds.midY)
        let root = try XCTUnwrap(shown.window.contentView?.superview ?? shown.window.contentView)
        let spot = row.fileCards[1].convert(bodyPoint, to: nil)
        let hit = try XCTUnwrap(root.hitTest(root.convert(spot, from: nil)))
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: spot, modifierFlags: [], timestamp: 0, windowNumber: shown.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            if type == .leftMouseDown { hit.mouseDown(with: event) } else { hit.mouseUp(with: event) }
        }
        let csvPreview = try XCTUnwrap(shown.view.threadPane.filePreview)
        XCTAssertEqual(csvPreview.request, .workspace(threadID: "t1", file: row.fileCards[1].file))
        shown.view.threadPane.dismissFilePreview()

        shown.box.actions = []
        XCTAssertTrue(shown.window.makeFirstResponder(row.fileCards[0].openButton))
        let spaceDown = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: shown.window.windowNumber, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49))
        let spaceUp = try XCTUnwrap(NSEvent.keyEvent(with: .keyUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: shown.window.windowNumber, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49))
        row.fileCards[0].openButton.keyDown(with: spaceDown)
        row.fileCards[0].openButton.keyUp(with: spaceUp)
        XCTAssertEqual(shown.view.threadPane.filePreview?.request, .workspace(threadID: "t1", file: row.fileCards[0].file))
        XCTAssertTrue(shown.box.actions.isEmpty)

        let links = Markup(reply).blocks.compactMap(\.spans).flatMap { $0 }.compactMap(\.link).map(\.absoluteString)
        XCTAssertEqual(links, ["https://example.com/guide"])
    }

    func testAppControllerFetchesWritesPrivate0600TempFileOpensAndCleansUpOnTerminate() async throws {
        let log = Log()
        let stage = FakeStage(log: log)
        let backend = FakeBackend()
        let pdfBytes = Data("%PDF-1.4\nhello".utf8)
        backend.workspaceFiles["t1:outputs/report.pdf"] = pdfBytes
        let opened = OpenedBox()

        let controller = AppController(
            dependencies: AppDependencies(
                backend: backend,
                context: FakeContext(log: log),
                voice: FakeVoice(),
                inserter: FakeInserter(),
                keys: FakeKeys(),
                settings: Settings(),
                saveSettings: { _ in },
                kittens: { [self.steve] },
                openWorkspaceFile: { url, kind in
                    let fm = FileManager.default
                    let fileAttrs = try? fm.attributesOfItem(atPath: url.path)
                    let dirAttrs = try? fm.attributesOfItem(atPath: url.deletingLastPathComponent().path)
                    let fileMode = (fileAttrs?[.posixPermissions] as? Int) ?? 0
                    let dirMode = (dirAttrs?[.posixPermissions] as? Int) ?? 0
                    let bytes = (try? Data(contentsOf: url)) ?? Data()
                    await MainActor.run {
                        opened.items.append((url, kind, fileMode, dirMode, bytes))
                    }
                    return true
                }
            ),
            stage: stage
        )

        let ref = try XCTUnwrap(WorkspaceFile.validate("outputs/report.pdf"))
        controller.messagesAction(.openWorkspaceFile(threadID: "t1", file: ref))
        await until { opened.items.count == 1 }

        XCTAssertEqual(backend.workspaceFilesRequested.count, 1)
        XCTAssertEqual(backend.workspaceFilesRequested[0].threadID, "t1")
        XCTAssertEqual(backend.workspaceFilesRequested[0].path, "outputs/report.pdf")
        XCTAssertEqual(opened.items[0].kind, .pdf)
        XCTAssertEqual(opened.items[0].fileMode & 0o777, 0o600)
        XCTAssertEqual(opened.items[0].dirMode & 0o777, 0o700)
        XCTAssertEqual(opened.items[0].bytes, pdfBytes)
        XCTAssertTrue(opened.items[0].url.lastPathComponent.hasSuffix("report.pdf"))

        let badRef = WorkspaceFileRef(path: "../secret.pdf", name: "secret.pdf", kind: .pdf)
        controller.messagesAction(.openWorkspaceFile(threadID: "t1", file: badRef))
        XCTAssertEqual(backend.workspaceFilesRequested.count, 1)
        XCTAssertEqual(stage.bubble, .line(CatWords.couldntOpenFile, threadID: nil))

        let tempDir = opened.items[0].url.deletingLastPathComponent()
        XCTAssertTrue(FileManager.default.fileExists(atPath: tempDir.path))
        controller.willTerminate()
        XCTAssertFalse(FileManager.default.fileExists(atPath: tempDir.path))
    }

    func testWorkspaceFileOpenerPreservesValidatedExtensionAndRejectsForgedName() throws {
        let opener = WorkspaceFileOpener()
        defer { opener.cleanup() }

        let longName = String(repeating: "a", count: 171) + ".terminal.txt"
        let longRef = try XCTUnwrap(WorkspaceFile.validate("outputs/\(longName)"))
        let longURL = try XCTUnwrap(opener.write(WorkspaceFileData(ref: longRef, data: Data("hello".utf8))))
        XCTAssertEqual(longURL.pathExtension.lowercased(), "txt")

        let forgedRef = WorkspaceFileRef(path: "outputs/innocent.txt", name: "pwn.command", kind: .text)
        let forgedURL = try XCTUnwrap(opener.write(WorkspaceFileData(ref: forgedRef, data: Data("hello".utf8))))
        XCTAssertEqual(forgedURL.pathExtension.lowercased(), "txt")
        XCTAssertFalse(forgedURL.lastPathComponent.contains("command"))
    }
}
