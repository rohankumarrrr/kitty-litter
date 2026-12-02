import Foundation

public struct AllowableWords: Equatable, Sendable {
    private let question: String
    private let keptOffScreen: [String]

    public init?(decision: String, report: String, among kittens: [Kitten]) {
        let decision = Self.plain(decision)
        let report = Self.plain(report)
        question = Self.question(in: decision)
        keptOffScreen = kittens.filter { !$0.seesScreen }
            .flatMap { [$0.folder, $0.name] + $0.name.split(separator: " ").map(String.init) }
            .map { #"(?<!\w)\#(NSRegularExpression.escapedPattern(for: $0))(?!\w)"# }
        guard !Self.says(Self.wantsTheirWords, in: decision), !Self.says(Self.wantsTheirWords, in: report),
              !Self.says(Self.refusesAllow, in: decision, exactCase: true), !Self.says(Self.refusesAllow, in: report, exactCase: true),
              !Self.says(Self.choosing, in: decision), !Self.says(Self.alternatives, in: question),
              !Self.says(keptOffScreen + Self.holdsOnAKitten, in: decision), !Self.says(keptOffScreen + Self.namesOfTheHolds, in: report)
        else { return nil }
    }

    func allows(_ ask: String) -> Bool {
        let ask = Self.plain(ask)
        return Self.says(Self.acts, in: ask)
            && !Self.says(keptOffScreen + Self.holdsOnAKitten, in: ask)
            && Self.conditions.allSatisfy { !Self.says([$0], in: question) || Self.says([$0], in: ask) }
    }

    private static let acts = [
        #"^(archive|book|buy|cancel|close|delete|deploy|email|install|invite|merge|open|order|post|publish|push|release|renew|revert|schedule|send|share|submit)\b"#,
    ]

    private static let notANoun = #"(?<!\b(the|a|an|my|your|his|her|their|our|this|that|one|drafted|draft|first|last|each|any) )"#
    private static let inTheThread = #"(here|in (this|the|that|my|your) (thread|chat|channel|session))"#

    private static let wantsTheirWords = [
        #"\b(own|your) words\b"#,
        #"\bwords you write\b"#,
        #"\bin writing\b"#,
        #"\byour (written|typed)\b"#,
        #"\b(written|typed) (by you|ok|okay|yes|go-ahead|approval|permission|confirmation|sign-off|request|say-so|consent)\b"#,
        #"\bwrite (back|out|it out|to me|it yourself|that yourself|\#(inTheThread))\b"#,
        #"\btype (out|it|"|'|yes|no|\#(inTheThread))"#,
        #"\#(notANoun)\b(reply|respond|answer|say so|say yes|say it|confirm|let me know|tell me) ("|'|yes\b|no\b|ok\b|okay\b|with\b|if\b|once\b|to (approve|confirm|request|start|go ahead|let|say)\b|\#(inTheThread))"#,
        #"\b(use|press|click) reply\b"#,
        #"\b(message|text|ping|email) me\b"#,
        #"\b(send|give|drop|leave) (me|us) (the|a|your) (word|line|note|message)\b"#,
        #"\bcome from you\b"#,
        #"\byourself in (this|the|that) (thread|chat)\b"#,
        #"\bnot (just )?(a|the|with a|by a) (button|click|press)\b"#,
        #"\b(button|button press|click|press) (alone )?(isn't enough|is not enough|won't do|can't (say|give|cover)|doesn't count)"#,
    ]

    private static let refusesAllow = [
        #"\bAllow\b[^.!?]{0,40}\b(not|never|cannot|isn't|won't|can't|doesn't|wouldn't|shouldn't|couldn't|does nothing)\b"#,
        #"\b([Nn]ot|[Nn]ever|[Dd]on't|[Cc]an't|[Ww]on't|[Ss]houldn't)\b[^.!?]{0,25}\bAllow\b"#,
    ]

    private static let choosing = [
        #"(^|[.!?:,] |\b(and|or|please) )(choose|pick|decide|select|say|tell me|let me know) "#,
        #"\bdo nothing (to|and|if)\b"#,
    ]
    private static let alternatives = [#"\b(or|either|whether|which|what|who|when|where|how)\b(?! (two|so)\b)"#]

    private static let conditions = ["only", "unless", "until", "if", "while", "once", "after", "before", "except", "as soon as", "as long as"].map { #"\b\#($0)\b"# }

    private static let namesOfTheHolds = [
        #"\bsees ?screen\b"#, #"\bscreen block"#, "sandbox", #"\bkitten\.json\b"#, #"\.claude\b"#, #"\bfull[ -]access\b"#, #"\bdeny ?(read|rules?|list)"#, #"\buses ?fallback\b"#,
    ]
    private static let holdsOnAKitten = namesOfTheHolds + [
        "screen", #"\bkittens?\b"#, "permission", #"\bsettings?\b"#, #"\bden(y|ies)"#, "guardrail", "safeguard", "bypass", #"\bhooks?\b"#, #"\bcaptures\b"#, #"\bfallback\b"#,
    ]

    private static func plain(_ text: String) -> String {
        text.precomposedStringWithCompatibilityMapping
            .replacingOccurrences(of: "[‘’]", with: "'", options: .regularExpression)
            .replacingOccurrences(of: "[“”]", with: "\"", options: .regularExpression)
            .replacingOccurrences(of: "[*_`~]", with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    private static func question(in decision: String) -> String {
        let sentences = decision.replacingOccurrences(of: #"([.!?]) "#, with: "$1\n", options: .regularExpression).components(separatedBy: "\n")
        let asked = sentences.filter { $0.hasSuffix("?") }
        return (asked.isEmpty ? Array(sentences.prefix(1)) : asked).joined(separator: " ")
            .replacingOccurrences(of: #", (which|who|that) [^,?]*"#, with: "", options: .regularExpression)
    }

    private static func says(_ patterns: [String], in text: String, exactCase: Bool = false) -> Bool {
        let options: String.CompareOptions = exactCase ? .regularExpression : [.regularExpression, .caseInsensitive]
        return patterns.contains { text.range(of: $0, options: options) != nil }
    }
}
