import Foundation

public struct ChangeRequest: Codable, Equatable, Sendable {
    public var file: String
    public var replace: String?
    public var with: String
    public var why: String?
    public var before: String?
    public var opensScreenBlock: [String] = []
    public var widens: [String] = []
    public var review: String?
    public var problem: String?
    public var unreadable: ChangeRequests.Kind?
    public var alsoAskedIn: [String] = []

    public init(file: String, replace: String?, with: String, why: String?) {
        self.file = file
        self.replace = replace
        self.with = with
        self.why = why
    }

    public init(unreadable problem: ChangeRequests.Problem) {
        self.init(file: "", replace: nil, with: "", why: nil)
        self.problem = problem.reason
        unreadable = problem.kind
    }

    public var isLoosening: Bool { !opensScreenBlock.isEmpty || !widens.isEmpty }
}

public enum ChangeRequests {
    public static let fence = "shades-request"
    static let longest = 64_000
    static let whyLimit = 300
    static let askLimit = 500
    static let ideaLimit = 300
    static let sizeLimit = 60
    static let labelLimit = 120
    static let doesLimit = 300
    static let choiceOptionRange = 2...4

    public enum Request: Equatable, Sendable {
        case change(ChangeRequest)
        case ask(AskRequest)
        case choose(ChoiceRequest)
        case idea(IdeaRequest)
        case withdraw(String)
        case needsMac

        public var change: ChangeRequest? { if case .change(let change) = self { change } else { nil } }
        public var ask: AskRequest? { if case .ask(let ask) = self { ask } else { nil } }
        public var choice: ChoiceRequest? { if case .choose(let choice) = self { choice } else { nil } }
        public var idea: IdeaRequest? { if case .idea(let idea) = self { idea } else { nil } }
        public var isCard: Bool { change != nil || ask != nil || choice != nil }
        public var withdrawn: String? { if case .withdraw(let asked) = self { asked } else { nil } }
    }

    public static func all(in reply: String) -> [Result<Request, Problem>] {
        blocks(in: reply).map(read)
    }

    public static func cards(in reply: String) -> [Result<Request, Problem>] {
        all(in: reply).filter { result in
            switch result {
            case .success(let request): return request.isCard
            case .failure(let problem): return !problem.isIdea
            }
        }
    }

    public static func ideas(in reply: String) -> [IdeaRequest] {
        all(in: reply).compactMap { try? $0.get().idea }
    }

    public static func withdrawals(in reply: String) -> [String] {
        all(in: reply).compactMap { try? $0.get().withdrawn }
    }

    public static func needsMac(in reply: String?) -> Bool {
        reply.map { all(in: $0).contains(.success(.needsMac)) } == true
    }

    public static func withoutBlocks(_ reply: String, saying placeholder: String, withdrawn: String, needsMac: String, idea ideaPlaceholder: String? = nil, unreadable: String? = nil) -> String {
        let lines = reply.split(separator: "\n", omittingEmptySubsequences: false)
        var kept: [Substring] = []
        var next = 0
        for block in scan(lines) {
            kept += lines[next..<block.lines.lowerBound]
            switch read(block.body) {
            case .success(.withdraw): kept.append(Substring(withdrawn))
            case .success(.needsMac): kept.append(Substring(needsMac))
            case .success(.idea): kept.append(Substring(ideaPlaceholder ?? placeholder))
            case .failure(let problem) where problem.isIdea: kept.append(Substring(Prompts.ideaNotFiledLine(problem.reason)))
            case .failure: kept.append(Substring(unreadable ?? placeholder))
            case .success(.change), .success(.ask), .success(.choose): kept.append(Substring(placeholder))
            }
            next = block.lines.upperBound
        }
        kept += lines[next...]
        return kept.joined(separator: "\n")
    }

    public static func code(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        let longest = line.split(omittingEmptySubsequences: true) { $0 != "`" }.map(\.count).max() ?? 0
        guard longest > 0 else { return "`\(line)`" }
        let ticks = String(repeating: "`", count: longest + 1)
        return "\(ticks) \(line) \(ticks)"
    }

    public enum Kind: String, Codable, Sendable {
        case file, ask, choose, idea, withdraw, needs, unknown

        static func of(_ block: String) -> Kind {
            let keys = (try? JSONSerialization.jsonObject(with: Data(block.utf8)) as? [String: Any])?.keys
            return [Kind.idea, .needs, .withdraw, .choose, .ask, .file].first { keys?.contains($0.rawValue) == true } ?? .unknown
        }
    }

    public struct Problem: Error, Equatable, Sendable {
        public var reason: String
        public var kind: Kind
        public init(_ reason: String, kind: Kind = .unknown) {
            self.reason = reason
            self.kind = kind
        }

        public var isIdea: Bool { kind == .idea }
    }

    private struct WrittenOption: Decodable {
        var label: String
        var does: String

        private enum CodingKeys: String, CodingKey, CaseIterable {
            case label, does
        }

        init(from decoder: Decoder) throws {
            let keys = try decoder.container(keyedBy: AnyKey.self).allKeys.map(\.stringValue)
            if let unknown = keys.first(where: { CodingKeys(rawValue: $0) == nil }) {
                throw Problem("An option has a key The Kitty Litter doesn't know, `\(unknown)`.")
            }
            let container = try decoder.container(keyedBy: CodingKeys.self)
            label = try container.decode(String.self, forKey: .label)
            does = try container.decode(String.self, forKey: .does)
        }
    }

    private struct Written: Decodable {
        var file: String?
        var replace: String?
        var with: String?
        var create: String?
        var ask: String?
        var choose: String?
        var options: [WrittenOption]?
        var idea: String?
        var size: String?
        var why: String?
        var withdraw: String?
        var needs: String?

        private enum CodingKeys: String, CodingKey, CaseIterable {
            case file, replace, with, create, ask, choose, options, idea, size, why, withdraw, needs
        }

        init(from decoder: Decoder) throws {
            let keys = try decoder.container(keyedBy: AnyKey.self).allKeys.map(\.stringValue)
            if let unknown = keys.first(where: { CodingKeys(rawValue: $0) == nil }) {
                throw Problem("It has a key The Kitty Litter doesn't know, `\(unknown)`.")
            }
            let container = try decoder.container(keyedBy: CodingKeys.self)
            file = try container.decodeIfPresent(String.self, forKey: .file)
            replace = try container.decodeIfPresent(String.self, forKey: .replace)
            with = try container.decodeIfPresent(String.self, forKey: .with)
            create = try container.decodeIfPresent(String.self, forKey: .create)
            ask = try container.decodeIfPresent(String.self, forKey: .ask)
            choose = try container.decodeIfPresent(String.self, forKey: .choose)
            options = try container.decodeIfPresent([WrittenOption].self, forKey: .options)
            idea = try container.decodeIfPresent(String.self, forKey: .idea)
            size = try container.decodeIfPresent(String.self, forKey: .size)
            why = try container.decodeIfPresent(String.self, forKey: .why)
            withdraw = try container.decodeIfPresent(String.self, forKey: .withdraw)
            needs = try container.decodeIfPresent(String.self, forKey: .needs)
        }

        var hidesSomething: Bool {
            let fields: [String?] = [replace, with, create, ask, choose, idea, size, why, withdraw, needs]
            let offered: [String?] = (options ?? []).flatMap { [$0.label, $0.does] }
            return (fields + offered).contains { $0.map(ChangeRequests.hides(text:)) ?? false }
        }
    }

    private struct AnyKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    private static func read(_ block: String) -> Result<Request, Problem> {
        parse(block).mapError { Problem($0.reason, kind: .of(block)) }
    }

    private static func parse(_ block: String) -> Result<Request, Problem> {
        guard block.utf8.count <= longest else {
            return .failure(Problem("It's longer than a request needs to be."))
        }
        let written: Written
        do {
            try StrictJSON.validate(Data(block.utf8))
            written = try JSONDecoder().decode(Written.self, from: Data(block.utf8))
        } catch StrictJSON.Failure.repeatedKey {
            return .failure(Problem("It has the same key twice, so it could be read two ways."))
        } catch let problem as Problem {
            return .failure(problem)
        } catch {
            return .failure(Problem("It isn't JSON in The Kitty Litter's request form, with a `file`, an `ask`, a `choose`, an `idea`, a `withdraw` or a `needs`."))
        }
        guard !written.hidesSomething else { return .failure(hidden) }
        let why = written.why.map(oneLine)
        let shortWhy = why.map { clipped($0, to: whyLimit) }.flatMap { $0.isEmpty ? nil : $0 }
        if let needs = written.needs {
            guard written.file == nil, written.replace == nil, written.with == nil, written.create == nil, written.ask == nil, written.choose == nil, written.options == nil, written.idea == nil, written.size == nil, written.withdraw == nil else {
                return .failure(Problem("A `needs` goes alone, with only a `why`. What starts on the Mac is the person's own message, so it takes no other words."))
            }
            guard needs == "mac" else { return .failure(Problem("Its `needs` can only be `mac`.")) }
            return .success(.needsMac)
        }
        if let withdraw = written.withdraw.map(oneLine) {
            guard written.file == nil, written.replace == nil, written.with == nil, written.create == nil, written.ask == nil, written.choose == nil, written.options == nil, written.idea == nil, written.size == nil, written.why == nil else {
                return .failure(Problem("A `withdraw` goes alone, naming the `file`, `ask`, `choose` or `idea` it takes back."))
            }
            guard !withdraw.isEmpty else { return .failure(Problem("Its `withdraw` is empty, so there's nothing to take back.")) }
            return .success(.withdraw(withdraw))
        }
        if let idea = written.idea.map(oneLine) {
            guard written.file == nil, written.replace == nil, written.with == nil, written.create == nil, written.ask == nil, written.choose == nil, written.options == nil else {
                return .failure(Problem("An `idea` goes alone, with `why` and `size`. A settings change is a block of its own."))
            }
            guard !idea.isEmpty else { return .failure(Problem("Its `idea` is empty, so there's nothing to propose.")) }
            guard !IdeaRequest.fingerprint(of: clipped(idea, to: ideaLimit)).isEmpty else {
                return .failure(Problem("Its `idea` needs readable words to propose."))
            }
            guard let rawWhy = why, !rawWhy.isEmpty else {
                return .failure(Problem("An `idea` needs a `why` saying why it matters."))
            }
            guard let size = written.size.map(oneLine), !size.isEmpty else {
                return .failure(Problem("An `idea` needs a `size` saying how big the work is."))
            }
            let filed = IdeaRequest(idea: clipped(idea, to: ideaLimit), why: clipped(rawWhy, to: whyLimit), size: clipped(size, to: sizeLimit))
            if [idea, rawWhy, size, filed.idea, filed.why, filed.size].contains(where: touchesSettingsFiles) {
                return .failure(Problem("A settings change never goes in an `idea` block. Use a `file` change block instead."))
            }
            return .success(.idea(filed))
        }
        guard written.size == nil else {
            return .failure(Problem("`size` only belongs in an `idea` block."))
        }
        if let choose = written.choose.map(oneLine) {
            guard written.file == nil, written.replace == nil, written.with == nil, written.create == nil, written.ask == nil else {
                return .failure(Problem("A `choose` goes alone, with `options` and `why`. A settings change is a block of its own."))
            }
            guard !choose.isEmpty else { return .failure(Problem("Its `choose` is empty, so there's no question to answer.")) }
            guard choose.count <= askLimit else { return .failure(Problem("Its `choose` is \(choose.count) characters, and it takes at most \(askLimit).")) }
            guard let rawWhy = why, !rawWhy.isEmpty else {
                return .failure(Problem("A `choose` needs a `why` saying why the decision matters."))
            }
            guard rawWhy.count <= whyLimit else {
                return .failure(Problem("Its `why` is \(rawWhy.count) characters, and it takes at most \(whyLimit)."))
            }
            guard let rawOptions = written.options, choiceOptionRange.contains(rawOptions.count) else {
                return .failure(Problem("A `choose` needs between 2 and 4 `options`."))
            }
            var options: [ChoiceRequest.Option] = []
            var seenLabels: Set<String> = []
            for raw in rawOptions {
                let label = oneLine(raw.label)
                let does = oneLine(raw.does)
                guard !label.isEmpty, !does.isEmpty else {
                    return .failure(Problem("Each option needs a non-empty `label` and `does`."))
                }
                guard label.count <= labelLimit else {
                    return .failure(Problem("An option's `label` is \(label.count) characters, and it takes at most \(labelLimit)."))
                }
                guard does.count <= doesLimit else {
                    return .failure(Problem("An option's `does` is \(does.count) characters, and it takes at most \(doesLimit)."))
                }
                guard seenLabels.insert(label.lowercased()).inserted else {
                    return .failure(Problem("Two options share the same label `\(label)`."))
                }
                options.append(ChoiceRequest.Option(label: label, does: does))
            }
            let texts = [choose, rawWhy] + options.flatMap { [$0.label, $0.does] }
            if texts.contains(where: touchesSettingsFiles) {
                return .failure(Problem("A settings change never goes in a `choose` block. Use a `file` change block instead."))
            }
            return .success(.choose(ChoiceRequest(choose: choose, options: options, why: rawWhy)))
        }
        guard written.options == nil else {
            return .failure(Problem("`options` only belongs in a `choose` block."))
        }
        if let ask = written.ask.map(oneLine) {
            guard written.file == nil, written.replace == nil, written.with == nil, written.create == nil else {
                return .failure(Problem("An `ask` goes alone, with only a `why`. A settings change is a block of its own."))
            }
            guard !ask.isEmpty else { return .failure(Problem("Its `ask` is empty, so there's nothing to say yes to.")) }
            guard ask.count <= askLimit else { return .failure(Problem("Its `ask` is \(ask.count) characters, and it takes at most \(askLimit).")) }
            return .success(.ask(AskRequest(ask: ask, why: shortWhy, readFromWords: false)))
        }
        guard let file = written.file else { return .failure(Problem("It needs a `file` to change, an `ask`, a `choose`, or an `idea`.")) }
        let request: ChangeRequest
        switch (written.replace, written.with, written.create) {
        case (let replace?, let with?, nil):
            guard !replace.isEmpty else { return .failure(Problem("Its `replace` is empty, so there's nothing to find.")) }
            request = ChangeRequest(file: file, replace: replace, with: with, why: shortWhy)
        case (nil, nil, let create?):
            request = ChangeRequest(file: file, replace: nil, with: create, why: shortWhy)
        default:
            return .failure(Problem("It needs `replace` and `with`, or `create` alone."))
        }
        for text in [request.replace, request.with].compactMap({ $0 }) {
            guard text.count <= longest else { return .failure(Problem("It's longer than a settings change needs to be.")) }
        }
        return .success(.change(request))
    }

    private static let hidden = Problem("It has characters that don't show, so you couldn't see exactly what it asks.")

    static let settingsFilePatterns = [
        #"\.claude\b"#,
        #"\bsettings(\.local)?\.json\b"#,
        #"\bkitten\.json\b"#,
        #"\.mcp\.json\b"#,
        #"\bsees[-_\s]*screen\b"#,
        #"\bscreen[-_\s]*block\b"#,
        #"\buses[-_\s]*fallback\b"#,
        #"\btakes[-_\s]*attached[-_\s]*files\b"#,
        #"\bauto[-_\s]*allow[-_\s]*bash[-_\s]*if[-_\s]*sandboxed\b"#,
        #"\ballow[-_\s]*unsandboxed[-_\s]*commands\b"#,
        #"\bsandbox\s*[.\-_\s]\s*enabled\b"#,
        #"\bfail[-_\s]*if[-_\s]*unavailable\b"#,
        #"\bpermissions\s*[.\-_\s]\s*(deny|allow)\b"#,
        #"\b(pre|post)[-_\s]*tool[-_\s]*use\b"#,
        #"\bthread[-_\s]*read[-_\s]*filter\b"#,
        #"\bmcp[-_]*t3[-_]*code[-_]*t3[-_]*(thread[-_]*search|thread[-_]*transfer|queue)\b"#,
        #"\.t3/(userdata|scratch)\b"#,
        #"\.codex\b"#,
        #"shades/captures\b"#,
    ]

    static func touchesSettingsFiles(_ text: String) -> Bool {
        let plain = text.precomposedStringWithCompatibilityMapping
            .replacingOccurrences(of: "[\u{2010}-\u{2015}\u{2212}]", with: "-", options: .regularExpression)
            .replacingOccurrences(of: #"[*_`~"'\\]"#, with: "", options: .regularExpression)
        return settingsFilePatterns.contains { plain.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil }
    }

    static func clipped(_ text: String, to limit: Int) -> String {
        text.count > limit ? String(text.prefix(limit - 1)) + "…" : text
    }

    static func wasClipped(_ text: String, to limit: Int) -> Bool {
        text.count == limit && text.hasSuffix("…")
    }

    static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }

    static func hides(text: String) -> Bool {
        text.unicodeScalars.contains(where: hides)
    }

    public static func showingWhatHides(in text: String) -> String {
        guard hides(text: text) else { return text }
        return text.unicodeScalars.reduce(into: "") { shown, scalar in
            shown += hides(scalar) ? "\\u{\(String(scalar.value, radix: 16))}" : String(scalar)
        }
    }

    public static func withoutWhatHides(in text: String) -> String {
        guard hides(text: text) else { return text }
        return String(String.UnicodeScalarView(text.unicodeScalars.filter { !hides($0) }))
    }

    private static func hides(_ scalar: Unicode.Scalar) -> Bool {
        if scalar == "\n" || scalar == "\t" || scalar == "\r" { return false }
        if scalar.properties.isDefaultIgnorableCodePoint || scalar.properties.isNoncharacterCodePoint { return true }
        switch scalar.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .unassigned, .surrogate: return true
        default: return false
        }
    }

    static func blocks(in reply: String) -> [String] {
        scan(reply.split(separator: "\n", omittingEmptySubsequences: false)).map(\.body)
    }

    private static func scan(_ lines: [Substring]) -> [(lines: Range<Int>, body: String)] {
        var found: [(lines: Range<Int>, body: String)] = []
        var open: (fence: Fence, at: Int)?
        for (index, line) in lines.enumerated() {
            if let (fence, start) = open {
                guard fence.closes(line) else { continue }
                if fence.info == Self.fence { found.append((start..<index + 1, lines[(start + 1)..<index].joined(separator: "\n"))) }
                open = nil
            } else if let fence = Fence(opening: line) {
                open = (fence, index)
            }
        }
        return found
    }

    private struct Fence {
        var mark: Character
        var count: Int
        var info: String

        init?(opening line: Substring) {
            let indent = line.prefix { $0 == " " }
            guard indent.count < 4, let mark = line.dropFirst(indent.count).first, Self.isTick(mark) || mark == "~" else { return nil }
            let rest = line.dropFirst(indent.count)
            let marks = rest.prefix { Self.isSame($0, mark) }
            guard marks.count >= 3 else { return nil }
            let info = rest.dropFirst(marks.count).trimmingCharacters(in: .whitespaces)
            guard mark == "~" || !info.contains(where: Self.isTick) else { return nil }
            self.mark = mark
            count = marks.count
            self.info = String(info.prefix { !$0.isWhitespace })
        }

        private static func isTick(_ letter: Character) -> Bool { isSame(letter, "`") }
        private static func isSame(_ one: Character, _ other: Character) -> Bool { one.unicodeScalars.elementsEqual(other.unicodeScalars) }

        func closes(_ line: Substring) -> Bool {
            let indent = line.prefix { $0 == " " }
            let rest = line.dropFirst(indent.count)
            let marks = rest.prefix { Self.isSame($0, mark) }
            return indent.count < 4 && marks.count >= count && rest.dropFirst(marks.count).allSatisfy { $0 == " " || $0 == "\t" }
        }
    }
}
