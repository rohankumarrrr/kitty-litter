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

    func testAutoIsAskFirstWhereT3WouldAllowEverythingAndNothingElseChanges() {
        for provider in ["antigravity", "grok", "opencode", "cursor", ""] {
            XCTAssertEqual(RuntimeMode.auto.held(on: provider), .approvalRequired, provider)
            XCTAssertFalse(RuntimeMode.auto.takesScreen(on: provider), provider)
        }
        for provider in ["claudeAgent", "codex"] {
            XCTAssertEqual(RuntimeMode.auto.held(on: provider), .auto, provider)
            XCTAssertTrue(RuntimeMode.auto.takesScreen(on: provider), provider)
        }
        for mode in RuntimeMode.allCases where mode != .auto {
            XCTAssertEqual(mode.held(on: "antigravity"), mode)
            XCTAssertEqual(mode.takesScreen(on: "antigravity"), mode.takesScreen)
        }
        for mode in RuntimeMode.allCases {
            XCTAssertTrue(mode.carrying(screen: true).held(on: "antigravity").takesScreen(on: "antigravity"), "\(mode)")
        }
    }
}
