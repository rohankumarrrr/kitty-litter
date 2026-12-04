import ShadesCore
import XCTest

final class RuntimeModeTests: XCTestCase {
    func testAThreadCarryingYourScreenAlwaysRunsInAModeThatTakesItAndOneWithoutKeepsItsMode() {
        for mode in RuntimeMode.allCases {
            XCTAssertTrue(mode.carrying(screen: true).takesScreen, "\(mode)")
            XCTAssertEqual(mode.carrying(screen: false), mode, "\(mode)")
        }
        XCTAssertEqual(RuntimeMode.fullAccess.carrying(screen: true), .auto)
        XCTAssertEqual(RuntimeMode.approvalRequired.carrying(screen: true), .approvalRequired, "a stricter mode stays as it is")
        XCTAssertFalse(RuntimeMode.fullAccess.takesScreen)
    }

    func testAutoStaysOnClaudeCodexAndAntigravityAndIsAskFirstOnOtherProviders() {
        for provider in ["grok", "opencode", "cursor", ""] {
            XCTAssertEqual(RuntimeMode.auto.held(on: provider), .approvalRequired, provider)
            XCTAssertFalse(RuntimeMode.auto.takesScreen(on: provider), provider)
        }
        for provider in ["claudeAgent", "codex", "antigravity"] {
            XCTAssertEqual(RuntimeMode.auto.held(on: provider), .auto, provider)
            XCTAssertTrue(RuntimeMode.auto.takesScreen(on: provider), provider)
        }
        for mode in RuntimeMode.allCases where mode != .auto {
            for provider in ["grok", "antigravity"] {
                XCTAssertEqual(mode.held(on: provider), mode, "\(mode) on \(provider)")
                XCTAssertEqual(mode.takesScreen(on: provider), mode.takesScreen, "\(mode) on \(provider)")
            }
        }
        for mode in RuntimeMode.allCases {
            for provider in ["grok", "antigravity"] {
                XCTAssertTrue(mode.carrying(screen: true).held(on: provider).takesScreen(on: provider), "\(mode) on \(provider)")
            }
        }
    }
}
