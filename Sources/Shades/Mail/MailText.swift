import Foundation

enum MailText {
    static func body(ofEmlx data: Data) -> String {
        let message = withoutLength(data)
        let raw = String(data: message, encoding: .isoLatin1) ?? ""
        let found = texts(in: raw.replacingOccurrences(of: "\r\n", with: "\n"))
        if let plain = found.plain, plain.count >= 200 || found.html == nil { return tidy(plain) }
        return found.html.map { tidy(fromHTML($0)) } ?? ""
    }

    private static func withoutLength(_ data: Data) -> Data {
        guard let newline = data.firstIndex(of: UInt8(ascii: "\n")),
              let length = Int(String(decoding: data[data.startIndex..<newline], as: UTF8.self).trimmingCharacters(in: .whitespaces)) else { return data }
        let start = data.index(after: newline)
        return data[start..<min(data.endIndex, start + length)]
    }

    private static func texts(in part: String) -> (plain: String?, html: String?) {
        let split = part.range(of: "\n\n")
        let headers = fields(split.map { String(part[..<$0.lowerBound]) } ?? part)
        let body = split.map { String(part[$0.upperBound...]) } ?? ""
        let type = contentType(headers["content-type"] ?? "text/plain")
        if headers["content-disposition"]?.lowercased().hasPrefix("attachment") == true { return (nil, nil) }
        if type.media.hasPrefix("multipart/"), let boundary = type.parameters["boundary"] {
            var found: (plain: String?, html: String?) = (nil, nil)
            for child in children(of: body, boundary: boundary) {
                let inner = texts(in: child)
                found = (found.plain ?? inner.plain, found.html ?? inner.html)
            }
            return found
        }
        guard type.media == "text/plain" || type.media == "text/html" else { return (nil, nil) }
        let text = decoded(body, encoding: headers["content-transfer-encoding"] ?? "", charset: type.parameters["charset"] ?? "utf-8")
        return type.media == "text/plain" ? (text, nil) : (nil, text)
    }

    private static func fields(_ header: String) -> [String: String] {
        var unfolded: [String] = []
        for line in header.split(separator: "\n", omittingEmptySubsequences: false) {
            if let first = line.first, first == " " || first == "\t", !unfolded.isEmpty {
                unfolded[unfolded.count - 1] += " " + line.trimmingCharacters(in: .whitespaces)
            } else {
                unfolded.append(String(line))
            }
        }
        var fields: [String: String] = [:]
        for line in unfolded {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            if fields[name] == nil { fields[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces) }
        }
        return fields
    }

    private static func contentType(_ value: String) -> (media: String, parameters: [String: String]) {
        let media = value.prefix { $0 != ";" }.trimmingCharacters(in: .whitespaces).lowercased()
        var parameters: [String: String] = [:]
        for match in value.matches(of: #/;\s*([A-Za-z0-9*_\-]+)\s*=\s*(?:"([^"]*)"|([^;\s]+))/#) {
            parameters[String(match.1).lowercased()] = String(match.2 ?? match.3 ?? "")
        }
        return (media, parameters)
    }

    private static func children(of body: String, boundary: String) -> [String] {
        let pieces = ("\n" + body).components(separatedBy: "\n--" + boundary)
        var children: [String] = []
        for piece in pieces.dropFirst() {
            if piece.hasPrefix("--") { break }
            guard let lineEnd = piece.firstIndex(of: "\n") else { continue }
            children.append(String(piece[piece.index(after: lineEnd)...]))
        }
        return children
    }

    private static func decoded(_ body: String, encoding: String, charset: String) -> String {
        let bytes = Data(body.unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) })
        let data: Data = switch encoding.lowercased() {
        case "base64": Data(base64Encoded: body, options: .ignoreUnknownCharacters) ?? Data()
        case "quoted-printable": fromQuotedPrintable(bytes)
        default: bytes
        }
        let named = CFStringConvertIANACharSetNameToEncoding(charset as CFString)
        let declared = named == kCFStringEncodingInvalidId ? nil : String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(named))
        return [declared, .utf8, .windowsCP1252].lazy.compactMap { $0.flatMap { String(data: data, encoding: $0) } }.first ?? ""
    }

    private static func fromQuotedPrintable(_ bytes: Data) -> Data {
        let input = [UInt8](bytes)
        var output: [UInt8] = []
        var index = 0
        while index < input.count {
            let byte = input[index]
            if byte == UInt8(ascii: "="), index + 1 < input.count, input[index + 1] == UInt8(ascii: "\n") {
                index += 2
            } else if byte == UInt8(ascii: "="), index + 2 < input.count, let value = UInt8(String(decoding: input[index + 1...index + 2], as: UTF8.self), radix: 16) {
                output.append(value)
                index += 3
            } else {
                output.append(byte)
                index += 1
            }
        }
        return Data(output)
    }

    private static func fromHTML(_ html: String) -> String {
        var text = html
            .replacing(#/(?i)<!--[\s\S]*?-->/#, with: "")
            .replacing(#/(?i)<(head|style|script|title)\b[^>]*>[\s\S]*?</\1\s*>/#, with: "")
        text = text.replacing(#/(?i)<a\b[^>]*?\bhref\s*=\s*["']([^"']*)["'][^>]*>([\s\S]*?)</a\s*>/#) { match in
            let words = String(match.2).replacing(#/<[^>]*>/#, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            let link = String(match.1)
            guard !words.isEmpty else { return "" }
            return link.lowercased().hasPrefix("http") ? "\(words) (\(link))" : words
        }
        return entities(text
            .replacing(#/(?i)<br\s*/?>|</(p|div|tr|li|h[1-6]|table|ul|ol|blockquote)\s*>/#, with: "\n")
            .replacing(#/(?i)</t[dh]\s*>/#, with: " ")
            .replacing(#/<[^>]*>/#, with: ""))
    }

    private static let named = [
        "nbsp": " ", "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'",
        "zwnj": "\u{200C}", "zwj": "\u{200D}", "shy": "", "zerowidthspace": "", "nobreak": "",
        "ensp": " ", "emsp": " ", "thinsp": " ", "hairsp": " ", "numsp": " ", "puncsp": " ",
        "rsquo": "’", "lsquo": "‘", "rdquo": "”", "ldquo": "“", "ndash": "–", "mdash": "—", "hellip": "…",
        "copy": "©", "reg": "®", "trade": "™", "bull": "•", "middot": "·",
    ]

    private static func entities(_ text: String) -> String {
        text.replacing(#/&(#[xX][0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);/#) { match in
            let name = String(match.1)
            if name.hasPrefix("#") {
                let hex = name.dropFirst().first.map { $0 == "x" || $0 == "X" } ?? false
                let number = UInt32(name.dropFirst(hex ? 2 : 1), radix: hex ? 16 : 10)
                return number.flatMap { Unicode.Scalar($0) }.map { String(Character($0)) } ?? String(match.0)
            }
            return named[name.lowercased()] ?? String(match.0)
        }
    }

    private static let filler: Set<Unicode.Scalar> = ["\u{034F}", "\u{00AD}", "\u{200B}", "\u{2060}", "\u{FEFF}"]
    private static let joiners: Set<Unicode.Scalar> = ["\u{200C}", "\u{200D}"]

    private static func withoutFiller(_ text: String) -> String {
        let shown = text.unicodeScalars.filter { !filler.contains($0) }
        var kept = String.UnicodeScalarView()
        for index in shown.indices {
            if joiners.contains(shown[index]) {
                let next = shown.index(after: index)
                guard let before = kept.last, next < shown.endIndex, joins(before), joins(shown[next]) else { continue }
            }
            kept.append(shown[index])
        }
        return String(kept)
    }

    private static func joins(_ scalar: Unicode.Scalar) -> Bool {
        !scalar.properties.isWhitespace && !joiners.contains(scalar)
    }

    private static func tidy(_ text: String) -> String {
        withoutFiller(text)
            .replacing(#/[\t\p{Zs}]+/#, with: " ")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .joined(separator: "\n")
            .replacing(#/\n{2,}/#, with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
