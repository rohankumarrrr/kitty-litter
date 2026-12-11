import XCTest

final class UsageScopeTests: XCTestCase {
    func testOnlyTheMacAppsOwnT3SessionAsksToReadUsage() throws {
        let named = try NSRegularExpression(pattern: #"diagnostics:read"#)
        let used = try NSRegularExpression(pattern: #"\bT3Wire\.readsUsage\b"#)
        for file in try Repo.files(under: ["Sources"], endingIn: [".swift"]) {
            let source = SwiftLexer(try Repo.read(file))
            if file != "Sources/ShadesT3/T3Wire.swift" {
                for match in source.matches(of: named, in: .literal) {
                    XCTFail("""
                    \(file):\(match.line) names T3's diagnostics:read scope. It lets a session add up every transcript on \
                    the machine, so only this Mac's own session holds it, through `T3Wire.readsUsage` in `T3Machine.thisMac`. \
                    The phone gets numbers the Mac already added up, through the hub snapshot.
                    """)
                }
            }
            let uses = source.matches(of: used, in: .code)
            if file == "Sources/ShadesT3/T3Machine.swift" {
                let server = try Repo.read(file).components(separatedBy: "static func server(").last ?? ""
                if server.contains("readsUsage") {
                    XCTFail("\(file) gives your server's session the usage scope. Only `T3Machine.thisMac` asks for `T3Wire.readsUsage`.")
                }
            } else if file != "Sources/ShadesT3/T3Wire.swift" {
                for match in uses {
                    XCTFail("\(file):\(match.line) asks for `T3Wire.readsUsage`. Only `T3Machine.thisMac` does, so no other session holds it.")
                }
            }
        }
        for file in try Repo.files(under: ["hub"], endingIn: [".mjs", ".js", ".json", ".sh"]) where !file.contains("node_modules") {
            for (number, line) in try Repo.read(file).components(separatedBy: .newlines).enumerated() where line.contains("diagnostics") {
                XCTFail("""
                \(file):\(number + 1) asks T3 for diagnostics. The phone hub's token is saved where kittens on your server can \
                read it, so it never reads usage from T3. The Mac adds usage up and sends the totals in its snapshot.
                """)
            }
        }
    }
}
