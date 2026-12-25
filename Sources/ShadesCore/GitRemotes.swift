import Foundation

enum GitRemotes {
    static func repositoryName(_ address: String) -> String? {
        guard let last = address.split(whereSeparator: { $0 == "/" || $0 == ":" }).last else { return nil }
        let name = (last.removingPercentEncoding ?? String(last)).trimmingCharacters(in: .whitespaces).lowercased()
        let bare = name.hasSuffix(".git") ? String(name.dropLast(4)) : name
        return bare.isEmpty ? nil : bare
    }

    static func repositoryNames(inConfig text: String) -> Set<String>? {
        var names: Set<String> = []
        var section = ""
        for line in text.split(whereSeparator: \.isNewline) {
            guard !line.hasSuffix("\\") else { return nil }
            var rest = line.drop(while: \.isWhitespace)
            if rest.first == "[" {
                guard let end = index(of: "]", in: rest) else { return nil }
                section = rest[..<end].dropFirst().prefix { !$0.isWhitespace && $0 != "." }.lowercased()
                // Outside the repo: git reads other files' settings through an include, and a url section rewrites the addresses of remotes.
                guard !["include", "includeif", "url"].contains(section) else { return nil }
                rest = rest[rest.index(after: end)...]
            }
            guard section == "remote", let equals = rest.firstIndex(of: "=") else { continue }
            let key = rest[..<equals].trimmingCharacters(in: .whitespaces).lowercased()
            guard key == "url" || key == "pushurl" else { continue }
            let value = rest[rest.index(after: equals)...]
            guard !value.contains("\\") else { return nil }
            let comment = ["#", ";"].compactMap { index(of: $0, in: value) }.min() ?? value.endIndex
            let address = value[..<comment].filter { $0 != "\"" }.trimmingCharacters(in: .whitespaces)
            if let name = repositoryName(address) { names.insert(name) }
        }
        return names
    }

    private static func index(of wanted: Character, in text: Substring) -> Substring.Index? {
        var isQuoted = false
        return text.indices.first { index in
            if text[index] == "\"" { isQuoted.toggle() }
            return !isQuoted && text[index] == wanted
        }
    }
}
