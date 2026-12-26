import ShadesCore
import XCTest

final class RuntimeModeTests: XCTestCase {
    func testEveryModeTakesYourScreenAndKeepsItsModeWhenCarryingIt() {
        for mode in RuntimeMode.allCases {
            XCTAssertTrue(mode.takesScreen, "\(mode)")
            XCTAssertEqual(mode.carrying(screen: true), mode, "\(mode)")
            XCTAssertEqual(mode.carrying(screen: false), mode, "\(mode)")
        }
    }

    func testAntigravityAlwaysRunsInFullAccessWhileClaudeAndCodexKeepAutoAndOtherProvidersAskFirst() {
        for provider in ["grok", "opencode", "cursor", ""] {
            XCTAssertEqual(RuntimeMode.auto.held(on: provider), .approvalRequired, provider)
            XCTAssertFalse(RuntimeMode.auto.takesScreen(on: provider), provider)
            XCTAssertTrue(RuntimeMode.fullAccess.takesScreen(on: provider), provider)
        }
        for provider in ["claudeAgent", "codex"] {
            for mode in RuntimeMode.allCases {
                XCTAssertEqual(mode.held(on: provider), mode, "\(mode) on \(provider)")
                XCTAssertEqual(mode.takesScreen(on: provider), mode.takesScreen, "\(mode) on \(provider)")
            }
        }
        for mode in RuntimeMode.allCases {
            XCTAssertEqual(mode.held(on: "antigravity"), .fullAccess, "\(mode) on antigravity")
            XCTAssertEqual(mode.takesScreen(on: "antigravity"), mode == .fullAccess, "\(mode) on antigravity")
        }
        for mode in RuntimeMode.allCases where mode != .auto {
            XCTAssertEqual(mode.held(on: "grok"), mode, "\(mode) on grok")
            XCTAssertEqual(mode.takesScreen(on: "grok"), mode.takesScreen, "\(mode) on grok")
        }
    }
}
