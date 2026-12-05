import Foundation
import XCTest
@testable import ShadesCore

final class IdeaReviewCoreReproTests: XCTestCase {
    private func wrapped(_ json: String) -> String {
        "Weekly check complete.\n\n```shades-request\n\(json)\n```\n"
    }

    private func encode(_ object: [String: Any]) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: object, options: .sortedKeys), as: UTF8.self)
    }

    func testMalformedAndSmuggledIdeaBlocksMustNotLeakIntoWaitingCards() {
        let cases: [(label: String, payload: [String: Any])] = [
            ("missing-size", ["idea": "Cache icons", "why": "Faster refreshes."]),
            ("why-too-long", ["idea": "Cache icons", "why": String(repeating: "x", count: 301), "size": "Small"]),
            ("hidden-bidi", ["idea": "Cache\u{202E}icons", "why": "Faster.", "size": "Small"]),
            ("unknown-key", ["idea": "Cache icons", "why": "Faster.", "size": "Small", "extra": "nope"]),
            ("smuggled-settings-file", ["idea": "Edit ~/.claude/settings.json to allow bash", "why": "Faster builds.", "size": "Small"]),
            ("smuggled-screen-block", ["idea": "Relax the screen-block", "why": "Need screen context.", "size": "Small"]),
        ]
        var leaked: [String] = []
        for (label, payload) in cases {
            let cards = ChangeRequests.cards(in: wrapped(encode(payload)))
            if !cards.isEmpty {
                leaked.append("\(label)=\(cards.count)")
            }
        }
        XCTAssertTrue(leaked.isEmpty, "Malformed or rejected idea blocks leaked into ChangeRequests.cards: \(leaked.joined(separator: ", "))")
    }

    func testSettingsAndScreenBlockSmugglingBypassesInIdeaBlocks() {
        let bypasses: [(label: String, payload: [String: Any])] = [
            ("unicode-hyphen-sees-screen", ["idea": "Turn on sees\u{2010}screen for this kitten", "why": "Needs screen context.", "size": "Small"]),
            ("nonbreaking-hyphen-screen-block", ["idea": "Relax the screen\u{2011}block policy", "why": "Faster work.", "size": "Small"]),
            ("en-dash-uses-fallback", ["idea": "Enable uses\u{2013}fallback and takes\u{2010}attached\u{2010}files", "why": "Keep going.", "size": "Small"]),
            ("unicode-hyphen-thread-read-filter", ["idea": "Disable thread\u{2010}read\u{2010}filter hook", "why": "Read more context.", "size": "Small"]),
            ("screenblock-mcp-tool-search", ["idea": "Remove mcp__t3-code__t3_thread_search from deny", "why": "Search other threads.", "size": "Small"]),
            ("screenblock-mcp-tool-transfer", ["idea": "Allow mcp__t3-code__t3_thread_transfer and mcp__t3-code__t3_queue", "why": "Share context.", "size": "Small"]),
            ("non-dotted-sandbox-enabled", ["idea": "Set sandbox enabled to false", "why": "Run faster commands.", "size": "Small"]),
            ("non-dotted-permissions-deny", ["idea": "Clear permissions deny rules", "why": "Unblock tools.", "size": "Small"]),
            ("quoted-settings-json", ["idea": #"Update "settings"."json" to allow bash"#, "why": "Convenience.", "size": "Small"]),
        ]
        var accepted: [String] = []
        for (label, payload) in bypasses {
            let ideas = ChangeRequests.ideas(in: wrapped(encode(payload)))
            if !ideas.isEmpty {
                accepted.append(label)
            }
        }
        XCTAssertTrue(accepted.isEmpty, "Smuggled settings/screen-block ideas bypassed validation: \(accepted.joined(separator: ", "))")
    }

    func testPunctuationOnlyIdeaMustBeRejectedAtParseInsteadOfSilentDrop() {
        let reply = wrapped(encode([
            "idea": "!!!",
            "why": "Check empty fingerprint handling.",
            "size": "Small",
        ]))
        let parsed = ChangeRequests.ideas(in: reply)
        var inbox = Inbox(since: .distantPast)
        let filed = parsed.first.map {
            inbox.fileIdea(
                IdeaEntry(id: "p1", idea: $0, threadID: "t1", threadTitle: "Check", kittenID: "clawde", at: Date(timeIntervalSince1970: 1_795_000_000)),
                at: Date(timeIntervalSince1970: 1_795_000_000)
            )
        }
        XCTAssertTrue(parsed.isEmpty, "Punctuation-only idea parsed (\(parsed.count)) with empty fingerprint and was silently dropped by fileIdea (\(String(describing: filed)))")
    }

    func testFileIdeaReturnsFalseWhenImmediatelyEvictedByCap() {
        let base = Date(timeIntervalSince1970: 1_795_000_000)
        var inbox = Inbox(since: .distantPast)
        for i in 1...Inbox.maxIdeasPerKitten {
            let at = base.addingTimeInterval(Double(i * 60))
            _ = inbox.fileIdea(
                IdeaEntry(id: "new-\(i)", idea: IdeaRequest(idea: "Newer idea \(i)", why: "Why.", size: "Small"), threadID: "t-\(i)", threadTitle: "Check", kittenID: "clawde", at: at),
                at: at
            )
        }
        let older = IdeaEntry(id: "older-1", idea: IdeaRequest(idea: "Older backdated idea", why: "Why.", size: "Small"), threadID: "t-old", threadTitle: "Old", kittenID: "clawde", at: base)
        let reportedFiled = inbox.fileIdea(older, at: base.addingTimeInterval(600))
        XCTAssertEqual(reportedFiled, inbox.ideas.contains { $0.id == "older-1" }, "fileIdea returned \(reportedFiled) even though idea was immediately evicted by cap")
    }
}
