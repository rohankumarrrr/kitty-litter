import XCTest

final class SecureShellTests: XCTestCase {
    func testOnlyTheServersSignInRunsSSHAndNothingWeakensItsHostChecking() throws {
        let tool = try NSRegularExpression(pattern: #"(^|[/"])ssh("|$)"#)
        let weakening = try NSRegularExpression(pattern: #"StrictHostKeyChecking|KnownHostsFile|CheckHostIP|ProxyCommand"#)
        for file in try Repo.files(under: ["Sources"], endingIn: [".swift"]) {
            let source = SwiftLexer(try Repo.read(file))
            if file != "Sources/ShadesT3/T3Machine.swift" {
                for match in source.matches(of: tool, in: .literal) {
                    XCTFail("""
                    \(file):\(match.line) names ssh itself. A host or command that reaches ssh unchecked can be read as \
                    one of its options. Go through `SecureShell.arguments(for:on:)` in `T3Machine.swift`, which takes \
                    only a `T3Command`, checks the host from settings, and puts `--` before it.
                    """)
                }
            }
            for match in source.matches(of: weakening, in: .literal) {
                XCTFail("""
                \(file):\(match.line) sets an ssh option that decides which server is trusted. The server's sign-in \
                uses your own ssh settings and known hosts as they are, so take the option out.
                """)
            }
        }
    }
}
