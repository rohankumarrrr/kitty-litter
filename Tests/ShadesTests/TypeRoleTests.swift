import AppKit
@testable import Shades
import ShadesCore
import XCTest

@MainActor
final class TypeRoleTests: XCTestCase {
    private let textSize = MessagesInk.textSize
    private let family = MessagesInk.fontFamily

    override func tearDown() async throws {
        MessagesInk.textSize = textSize
        MessagesInk.fontFamily = family
    }

    func testWordsFillTheirLineAndSitInTheMiddleOfItAtEverySizeAndInEveryFace() throws {
        for face in MessagesInk.systemFaces.map(\.name) {
            for size in TextSize.allCases {
                MessagesInk.fontFamily = face
                MessagesInk.textSize = size
                for (name, role) in TypeRole.all {
                    let words = role.words("HH", MessagesInk.strong)
                    let label = "\(name) in \(face), \(size)"
                    XCTAssertEqual(words.size().height, role.line, accuracy: 0.01, label)
                    let ink = try XCTUnwrap(Self.ink(of: words))
                    let middle = role.line / 2
                    XCTAssertEqual((ink.lowerBound + ink.upperBound) / 2, middle, accuracy: max(role.font.pointSize * 0.09, 1), label)
                }
            }
        }
    }

    func testTwoLinesAreTheRolesLineApart() throws {
        for (name, role) in TypeRole.all {
            let one = role.words("H", MessagesInk.strong)
            let two = role.words("H\nH", MessagesInk.strong)
            XCTAssertEqual(two.size().height - one.size().height, role.line, accuracy: 0.01, name)
        }
    }

    func testEveryRoleGrowsWithTheTextSizeAndNoneOfThemCatchesUpWithABiggerOne() {
        var before: [CGFloat] = []
        for size in TextSize.allCases {
            MessagesInk.textSize = size
            let points = TypeRole.all.map { $0.role.font.pointSize }
            let lines = TypeRole.all.map { $0.role.line }
            for (now, then) in zip(points + lines, before) { XCTAssertGreaterThan(now, then, "\(size)") }
            before = points + lines
            XCTAssertLessThan(TypeRole.caption.font.pointSize, TypeRole.body.font.pointSize)
            XCTAssertLessThan(TypeRole.body.font.pointSize, TypeRole.said.font.pointSize)
            XCTAssertLessThan(TypeRole.title.font.pointSize, TypeRole.page.font.pointSize)
        }
    }

    func testWhatYouTypeLandsWhereThePlaceholderWas() throws {
        for size in TextSize.allCases {
            MessagesInk.textSize = size
            let box = PlaceholderTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 60))
            box.isRichText = false
            box.drawsBackground = false
            box.textContainerInset = .zero
            box.textContainer?.lineFragmentPadding = 0
            box.set(.said, MessagesInk.text)
            box.placeholder = "HH"
            let waiting = try XCTUnwrap(Self.ink(of: box))
            box.insertText("HH", replacementRange: NSRange(location: 0, length: 0))
            let typed = try XCTUnwrap(Self.ink(of: box))
            XCTAssertEqual(typed.lowerBound, waiting.lowerBound, accuracy: 1, "\(size)")
            box.string = ""
            box.insertText("HH", replacementRange: NSRange(location: 0, length: 0))
            XCTAssertEqual(try XCTUnwrap(Self.ink(of: box)), typed, "\(size): and again once it's been sent")
        }
    }

    func testAFaceTallerThanItsLineKeepsItsOwnSoNothingIsCut() {
        for family in NSFontManager.shared.availableFontFamilies.prefix(60) {
            MessagesInk.fontFamily = family
            let role = TypeRole.caption
            XCTAssertGreaterThanOrEqual(role.line, NSLayoutManager().defaultLineHeight(for: role.font), family)
        }
    }

    private static func ink(of words: NSAttributedString) -> Range<CGFloat>? {
        ink(height: ceil(words.size().height)) { words.draw(at: .zero) }
    }

    private static func ink(of view: NSView) -> Range<CGFloat>? {
        guard let rep = ChannelImages.bitmap(of: view, scale: 4) else { return nil }
        return rows(with: rep, scale: 4)
    }

    private static func ink(height: CGFloat, _ draw: () -> Void) -> Range<CGFloat>? {
        let scale = 4
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 80 * scale, pixelsHigh: Int(height) * scale, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = NSSize(width: 80, height: height)
        guard let context = NSGraphicsContext(bitmapImageRep: rep)?.cgContext else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        context.translateBy(x: 0, y: rep.size.height)
        context.scaleBy(x: 1, y: -1)
        draw()
        NSGraphicsContext.restoreGraphicsState()
        return rows(with: rep, scale: CGFloat(scale))
    }

    private static func rows(with rep: NSBitmapImageRep, scale: CGFloat) -> Range<CGFloat>? {
        let lit = (0..<rep.pixelsHigh).filter { y in (0..<rep.pixelsWide).contains { x in (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.4 } }
        guard let first = lit.first, let last = lit.last else { return nil }
        return CGFloat(first) / scale..<CGFloat(last + 1) / scale
    }
}
