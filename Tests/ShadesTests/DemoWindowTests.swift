import AppKit
@testable import Shades
import XCTest

final class DemoWindowTests: XCTestCase {
    static func runDemo(_ steps: String, prefix: String = "demo") throws -> [Substring] {
        let journey = FileManager.default.temporaryDirectory.appendingPathComponent("\(prefix)-\(UUID().uuidString).txt")
        try steps.write(to: journey, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: journey) }
        let demo = Process()
        demo.executableURL = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("shades")
        demo.arguments = ["--demo", "--no-script", "--commands", journey.path]
        let printed = Pipe()
        demo.standardOutput = printed
        try demo.run()
        let lines = String(decoding: printed.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n")
        demo.waitUntilExit()
        return lines
    }

    private func sizes(_ steps: String) throws -> [NSSize] {
        let lines = try Self.runDemo(steps, prefix: "size")
        return lines.filter { $0.hasPrefix("window channels ") }.compactMap { line in
            line.range(of: #"frame=\S+ \S+ \S+ \S+"#, options: .regularExpression).map { NSRectFromString(String(line[$0].dropFirst(6))).size }
        }
    }

    func testARunSetsItsWindowToAnySizeAndLeavesNoneOfItForTheNextRun() throws {
        let past = NSSize(width: 6_000, height: 3_000)
        let small = ChannelsWindow.minimumSize
        XCTAssertEqual(
            try sizes("size 6000 3000\nchannels\nwait 1\nwindows\nsize \(Int(small.width)) \(Int(small.height))\nkey sidebar\nwindows\n"),
            [past, small],
            "past any screen's size, whether the window's open yet or not"
        )
        XCTAssertEqual(try sizes("channels\nwait 1\nwindows\n"), [ChannelsWindow.size], "the next run starts as every run does")
    }
}
