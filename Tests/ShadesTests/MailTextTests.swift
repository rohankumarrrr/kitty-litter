@testable import Shades
import XCTest

final class MailTextTests: XCTestCase {
    private func text(_ body: String, _ type: String = "text/html") -> String {
        MailText.body(ofEmlx: Data("Content-Type: \(type); charset=utf-8\n\n\(body)".utf8))
    }

    func testTheFillerAnEmailPadsItsPreviewWithIsLeftOut() {
        let padding = ["&zwnj;&nbsp;", "&#847; ", "\u{034F}\u{200C}\u{00A0}", "&#8199;&shy;", "&emsp;&zwj;", "\u{200B}\u{2060}\u{FEFF}"]
        for filler in padding {
            let filled = String(repeating: filler, count: 40)
            XCTAssertEqual(text("<p>Your order shipped\(filled)</p><p>\(filled)</p><p>Track it</p>"), "Your order shipped\nTrack it", filler)
        }
        XCTAssertEqual(text("Two\u{2009}\u{2007} words\u{200C}\n\u{200D}\nhere\u{034F}", "text/plain"), "Two words\nhere")
    }

    func testAnEmojiOrAWordHeldTogetherByAJoinerStaysWhole() {
        XCTAssertEqual(text("<p>Love, the 👨‍👩‍👧 family ❤️‍🔥</p>"), "Love, the 👨‍👩‍👧 family ❤️‍🔥")
        XCTAssertEqual(text("<p>می\u{200C}خواهم</p>"), "می\u{200C}خواهم")
        XCTAssertEqual(text("<p>می&zwnj;خواهم</p>"), "می\u{200C}خواهم")
    }
}
