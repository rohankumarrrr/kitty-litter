import Foundation
import XCTest

final class OpalScaleTests: XCTestCase {
    struct Scale {
        var name: String
        var places = ["Sources/Shades", "Sources/ShadesContext"]
        var byHand: String
        var left: [String: Int]
        var instead: String
        var tokens: String?
        var home = OpalScaleTests.home
    }

    static let home: Set<String> = OpalRoleTests.designSystem.union([
        "Sources/Shades/UI/OpalScale.swift",
        "Sources/Shades/UI/TypeRole.swift",
        "Sources/Shades/UI/Icon.swift",
        "Sources/Shades/UI/BoxSurface.swift",
    ])

    private static let number = #"(?:[2-9]|[1-9][0-9]+)(?:\.[0-9]+)?(?![\w.])"#

    static let scales = [
        Scale(
            name: "type",
            byHand: #"\.font *:|\.(systemFont|monospacedSystemFont|monospacedDigitSystemFont|boldSystemFont)\(|\bNSMutableParagraphStyle\(\)|\.(lineSpacing|lineHeightMultiple)\b|\.kern\b|\.baselineOffset\b"#,
            left: [
                "Sources/Shades/Demo/Demo.swift": 2,
                "Sources/Shades/Demo/DemoRecorder.swift": 3,
                "Sources/Shades/UI/ChannelText.swift": 2,
                "Sources/Shades/UI/FontMenu.swift": 1,
                "Sources/Shades/UI/MessagesShortcuts.swift": 1,
            ],
            instead: """
            Words take their size, line, weight and tracking together from a TypeRole, so nobody sets one without the \
            others: `TypeRole.body.words(text, color)`, `.attributes(color)`, or `textView.set(.said, color)`.
            """
        ),
        Scale(
            name: "corner",
            byHand: #"\broundedRect:|\bcornerRadius\s*=(?!\s*Opal\.Corner)"#,
            left: [
                "Sources/Shades/Demo/Demo.swift": 2,
                "Sources/Shades/Demo/DemoRecorder.swift": 6,
                "Sources/ShadesContext/RegionOverlayView.swift": 1,
            ],
            instead: """
            Corners come from Opal.Corner: `NSBezierPath(rect, .control)`, `NSBezierPath(capsule: rect)` for what's fully \
            round, `Opal.surface(rect, .card, fill:edge:)` for a fill with its line, or `Opal.Corner.control.rawValue` on a layer.
            """,
            tokens: "Corner"
        ),
        Scale(
            name: "shadow",
            byHand: #"\bNSShadow\(|\bshadow(Color|Offset|Radius|BlurRadius|Opacity|Path)\b"#,
            left: [:],
            instead: """
            A shadow says how far something floats, and nothing in the page has one: `Opal.Lift.menu.raise(view)`, or \
            `.control` or `.dialog`.
            """
        ),
        Scale(
            name: "icon",
            byHand: #"\bsystemSymbolName:|\bSymbolConfiguration\("#,
            left: ["Sources/Shades/UI/ChannelComposer.swift": 1],
            instead: "An icon is one size of `Icon`, always regular: `Icon.standard.draw(\"bell\", color, in: rect)` or `.image(\"bell\", color)`."
        ),
        Scale(
            name: "space",
            places: ["Sources/Shades/UI"],
            byHand: #"(?<![\w.])(?:dx|dy|spacing|x|y): *-?"# + number
                + #"|(?<=[\w)\]]) [+-] "# + number + #"(?! *[*/])"#
                + #"|\b\w*(?:[gG]ap|[pP]ad|[pP]adding|[iI]nset|[mM]argin|[rR]oom|[sS]pacing)\w*(?:: *CGFloat)? = "# + number,
            left: [
                "Sources/Shades/UI/AppStage.swift": 3,
                "Sources/Shades/UI/BubbleLayout.swift": 3,
                "Sources/Shades/UI/ChannelComposer.swift": 6,
                "Sources/Shades/UI/ChannelText.swift": 1,
                "Sources/Shades/UI/ChannelsWindow.swift": 1,
                "Sources/Shades/UI/MenuBar.swift": 6,
                "Sources/Shades/UI/MessagesShortcuts.swift": 1,
                "Sources/Shades/UI/SettingsControls.swift": 15,
                "Sources/Shades/UI/SettingsPanel.swift": 2,
            ],
            instead: "Space comes from Opal.Space, such as `Opal.Space.small`.",
            tokens: "Space"
        ),
        Scale(
            name: "motion",
            byHand: #"\bCAMediaTimingFunction\(|\bCA(Basic|Spring|Keyframe|Property)Animation\(|\bCATransition\(|\bNSAnimationContext\b|\banimator\(\)|\bsetAnimationDuration\(|\.(duration|timingFunction|repeatCount)\s*="#,
            left: [
                "Sources/ShadesContext/RegionOverlayView.swift": 3,
                "Sources/ShadesContext/RegionPicker.swift": 3,
            ],
            instead: """
            Only `Motion` moves anything, so every move has a name, carries on from where it is, is just there for a key and \
            stills under Reduce Motion: `Motion.show(view, .dialog)`, `.hide(view, .dialog)`, `.change(layer, .change, .opacity(1))`, \
            `.give(view, isHeld)`, `Motion.fade(window, to: 1, .arrive)`, and a `Shimmer` or a `MotionLoop` for what loops.
            """,
            home: ["Sources/Shades/UI/Motion.swift"]
        ),
    ]

    func testNobodyPicksATextStyleACornerAShadowAnIconASpaceATimeOrACurveByHand() throws {
        for scale in Self.scales {
            let pattern = try NSRegularExpression(pattern: scale.byHand)
            let tokens = try scale.tokens.map(Self.tokens) ?? []
            var found: [String: [Match]] = [:]
            for file in try Repo.files(under: scale.places, endingIn: [".swift"]) where !scale.home.contains(file) {
                found[file] = SwiftLexer(try Repo.read(file)).matches(of: pattern, in: .code).map { Match(line: $0.line, text: $0.text + Self.hint(for: $0.text, among: tokens)) }
            }
            Allowance(name: "OpalScaleTests' \(scale.name)", left: scale.left).check(found) { file, count, allowed in
                """
                \(file) has \(count) of its own for \(scale.name), where \(allowed) are allowed. \(scale.instead) If none \
                fits, add one to docs/design.md, then to the code and the design sheet.
                """
            }
        }
    }

    func testAHandPickedNumberIsToldWhichTokenToUse() throws {
        let space = try Self.tokens(of: "Space")
        XCTAssertEqual(Self.hint(for: "dx: 8", among: space), "  (use Opal.Space.small)")
        XCTAssertEqual(Self.hint(for: "+ 14", among: space), "  (use Opal.Space.medium or Opal.Space.large)")
        XCTAssertEqual(Self.hint(for: "cornerRadius =", among: try Self.tokens(of: "Corner")), "")
        let pattern = try NSRegularExpression(pattern: try XCTUnwrap(Self.scales.first { $0.name == "space" }).byHand)
        let caught = { (code: String) in SwiftLexer(code).matches(of: pattern, in: .code).map(\.text) }
        XCTAssertEqual(caught("rect.insetBy(dx: 8, dy: 1)"), ["dx: 8"])
        XCTAssertEqual(caught("let top = head.maxY + 14"), [" + 14"])
        XCTAssertEqual(caught("private static let pad: CGFloat = 12"), ["pad: CGFloat = 12"])
        XCTAssertEqual(caught("let middle = bounds.midY - size.height / 2 + Opal.Space.small * 2"), [])
        XCTAssertEqual(caught("rows[index + 1]; bounds.height - 1"), [])
    }

    private static func tokens(of scale: String) throws -> [(name: String, value: Double)] {
        let source = try Repo.read("Sources/Shades/UI/OpalScale.swift")
        let body = try XCTUnwrap(source.components(separatedBy: "enum \(scale)").dropFirst().first?.components(separatedBy: "\n    }").first)
        let pattern = try NSRegularExpression(pattern: #"(?:static let|case) (\w+)(?:: CGFloat)? = ([0-9.]+)"#)
        let found = pattern.matches(in: body, range: NSRange(body.startIndex..., in: body)).compactMap { match -> (name: String, value: Double)? in
            guard let name = Range(match.range(at: 1), in: body), let value = Range(match.range(at: 2), in: body), let number = Double(body[value]) else { return nil }
            return ("Opal.\(scale).\(body[name])", number)
        }
        XCTAssertFalse(found.isEmpty, "OpalScale.swift still has \(scale)")
        return found
    }

    private static func hint(for text: String, among tokens: [(name: String, value: Double)]) -> String {
        guard let digits = text.range(of: #"[0-9]+(\.[0-9]+)?"#, options: .regularExpression), let value = Double(text[digits]) else { return "" }
        if let exact = tokens.first(where: { $0.value == value }) { return "  (use \(exact.name))" }
        let near = [tokens.last { $0.value < value }, tokens.first { $0.value > value }].compactMap { $0?.name }
        return near.isEmpty ? "" : "  (use \(near.joined(separator: " or ")))"
    }
}
