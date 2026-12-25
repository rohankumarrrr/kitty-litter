import AppKit
import AVFoundation
import ImageIO
@testable import Shades
import ShadesContext
import ShadesCore
import UniformTypeIdentifiers
import XCTest

final class DropTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("drop-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    private func png(width: Int, height: Int, named name: String) throws -> URL {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(srgbRed: 0.2, green: 0.4, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let url = folder.appendingPathComponent(name)
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    private func mp4(named name: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 64,
            AVVideoHeightKey: 64,
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
                kCVPixelBufferWidthKey as String: 64,
                kCVPixelBufferHeightKey as String: 64,
            ]
        )
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, 64, 64, kCVPixelFormatType_32ARGB, nil, &buffer)
        let pixelBuffer = try XCTUnwrap(buffer)
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        if let base = CVPixelBufferGetBaseAddress(pixelBuffer) {
            memset(base, 0x90, CVPixelBufferGetBytesPerRow(pixelBuffer) * 64)
        }
        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
        XCTAssertTrue(adaptor.append(pixelBuffer, withPresentationTime: .zero))
        input.markAsFinished()
        let finished = DispatchSemaphore(value: 0)
        writer.finishWriting { finished.signal() }
        XCTAssertEqual(finished.wait(timeout: .now() + 5), .success)
        XCTAssertEqual(writer.status, .completed)
        return url
    }

    func testAPDFGivesItsTextFileAttachmentAndWhereItIs() throws {
        let pdf = try XCTUnwrap(Demo.samplePDF())
        let snapshot = try XCTUnwrap(Drop.file(pdf).snapshot())
        XCTAssertEqual(snapshot.droppedNames.first, "syllabus.pdf")
        XCTAssertEqual(snapshot.url, pdf)
        XCTAssertTrue(snapshot.pageText?.contains("Week 2: Probability") == true)
        XCTAssertNil(snapshot.screenshotJPEG)
        XCTAssertEqual(snapshot.files.count, 1)
        XCTAssertEqual(snapshot.files.first?.mimeType, "application/pdf")
        XCTAssertEqual(snapshot.files.first?.name, "syllabus.pdf")
        XCTAssertNil(snapshot.appName)
    }

    func testAPictureComesAsAJPEGNoBiggerThanAScreenshot() throws {
        let picture = try png(width: 4000, height: 1000, named: "wide.png")
        let snapshot = try XCTUnwrap(Drop.file(picture).snapshot())
        XCTAssertEqual(snapshot.droppedNames.first, "wide.png")
        let jpeg = try XCTUnwrap(snapshot.screenshotJPEG)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(jpeg as CFData, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, UTType.jpeg.identifier)
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.width, 2048)
        XCTAssertEqual(image.height, 512)
    }

    func testAPictureWithNoExtensionIsStillRead() throws {
        let picture = try png(width: 10, height: 10, named: "Screenshot")
        XCTAssertEqual(try XCTUnwrap(Drop.file(picture).snapshot()).droppedNames.first, "Screenshot")
    }

    func testAVideoSnapshotsAsFileAttachmentAndDrawsAPosterThumbnail() throws {
        let video = try mp4(named: "clip.mp4")
        let drop = Drop.file(video)
        XCTAssertTrue(drop.isVideo)
        XCTAssertEqual(drop.mimeType, "video/mp4")
        XCTAssertNil(drop.refusalReason)
        let poster = try XCTUnwrap(drop.thumbnail(side: 120))
        XCTAssertNotNil(CGImageSourceCreateWithData(poster as CFData, nil))
        let snapshot = try XCTUnwrap(drop.snapshot())
        XCTAssertNil(snapshot.screenshotJPEG)
        XCTAssertEqual(snapshot.files.count, 1)
        XCTAssertEqual(snapshot.files.first?.mimeType, "video/mp4")
        XCTAssertEqual(snapshot.files.first?.name, "clip.mp4")
        XCTAssertEqual(snapshot.attachments.count, 1)
    }

    func testATypeScriptFileIsReadAsCodeAndAVideoOfTheSameNameAsAVideo() throws {
        let code = Data("Greeting: for (const cat of cats) { greet(cat) }\n".utf8)
        var stream = Data(count: 188 * 3), camera = Data(count: 192 * 3)
        for packet in 0..<3 {
            stream[188 * packet] = 0x47
            camera[192 * packet + 4] = 0x47
        }
        for (name, data, isVideo) in [("cat.ts", code, false), ("cat.mts", code, false), ("clip.ts", stream, true), ("clip.MTS", camera, true)] {
            let file = folder.appendingPathComponent(name)
            try data.write(to: file)
            for drop in [Drop.file(file), Drop.bytes(data, name: name)] {
                XCTAssertEqual(drop.isVideo, isVideo, name)
                XCTAssertEqual(drop.mimeType, isVideo ? "video/mp2t" : "text/typescript", name)
                XCTAssertEqual(try XCTUnwrap(drop.snapshot()).files.first?.mimeType, drop.mimeType, name)
            }
        }
    }

    func testWhatsTooBigIsToldTheLimitItWentOver() {
        let tooBig = Data(count: AgentAttachment.maxFileBytes + 1)
        XCTAssertEqual(Drop.picture(tooBig).refusalReason, "Images can be up to 50 MB.")
        XCTAssertEqual(Drop.bytes(tooBig, name: "a.zip").refusalReason, "Files can be up to 50 MB.")
        XCTAssertNil(Drop.picture(tooBig.dropLast()).refusalReason)
    }

    func testALinkIsOnlyItsAddress() throws {
        let link = try XCTUnwrap(URL(string: "https://jobs.example.com/listing/123"))
        let snapshot = try XCTUnwrap(Drop.link(link).snapshot())
        XCTAssertEqual(snapshot.url, link)
        XCTAssertEqual(snapshot.droppedNames.first, "jobs.example.com")
        XCTAssertNil(snapshot.pageText)
        XCTAssertNil(snapshot.screenshotJPEG)
        XCTAssertTrue(snapshot.files.isEmpty)
    }

    func testGeneralFilesAndBlankPDFsAttachWhileEmptyFoldersAndMissingAreRefused() throws {
        let archive = folder.appendingPathComponent("notes.zip")
        try Data("archive-bytes".utf8).write(to: archive)
        let archiveSnapshot = try XCTUnwrap(Drop.file(archive).snapshot())
        XCTAssertEqual(archiveSnapshot.files.first?.mimeType, "application/zip")
        XCTAssertEqual(archiveSnapshot.files.first?.data, Data("archive-bytes".utf8))

        let blank = folder.appendingPathComponent("blank.pdf")
        var page = CGRect(x: 0, y: 0, width: 612, height: 792)
        let pdf = try XCTUnwrap(CGContext(blank as CFURL, mediaBox: &page, nil))
        pdf.beginPDFPage(nil)
        pdf.endPDFPage()
        pdf.closePDF()
        let blankSnapshot = try XCTUnwrap(Drop.file(blank).snapshot())
        XCTAssertNil(blankSnapshot.pageText)
        XCTAssertEqual(blankSnapshot.files.first?.mimeType, "application/pdf")

        let empty = folder.appendingPathComponent("empty.txt")
        try Data().write(to: empty)
        XCTAssertNotNil(Drop.file(empty).refusalReason)
        XCTAssertNil(Drop.file(empty).snapshot())

        XCTAssertNotNil(Drop.file(folder).refusalReason)
        XCTAssertNil(Drop.file(folder).snapshot(), "a folder")

        let missing = folder.appendingPathComponent("missing.txt")
        XCTAssertNotNil(Drop.file(missing).refusalReason)
        XCTAssertNil(Drop.file(missing).snapshot())
    }

    func testAFileComesFirstThenAPictureThenALink() throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("shades-drop-test-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let file = try png(width: 10, height: 10, named: "small.png")
        let link = try XCTUnwrap(URL(string: "https://example.com/page"))
        let picture = try Data(contentsOf: file)

        pasteboard.clearContents()
        pasteboard.writeObjects([link as NSURL, file as NSURL])
        XCTAssertEqual(Drop(pasteboard), .file(file))

        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(link.absoluteString, forType: .URL)
        item.setData(picture, forType: .png)
        pasteboard.writeObjects([item])
        XCTAssertEqual(Drop(pasteboard), .picture(picture), "a picture from a browser comes with its address")

        pasteboard.clearContents()
        pasteboard.writeObjects([link as NSURL])
        XCTAssertEqual(Drop(pasteboard), .link(link))

        pasteboard.clearContents()
        pasteboard.writeObjects([URL(string: "mailto:someone@example.com")! as NSURL])
        XCTAssertNil(Drop(pasteboard), "only web links")

        pasteboard.clearContents()
        pasteboard.setString("some words", forType: .string)
        XCTAssertNil(Drop(pasteboard))
    }
}
