import Foundation

enum SyncCommand {
    static let limit: TimeInterval = 10

    static func isPlainName(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first, first != "-", first != "." else { return false }
        return name.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || "-_.".unicodeScalars.contains($0) }
    }

    static func run(_ words: [String]) async {
        let words = words.map { NSString(string: $0).expandingTildeInPath }
        guard let tool = words.first, tool.hasPrefix("/"), FileManager.default.isExecutableFile(atPath: tool) else { return }
        await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = Array(words.dropFirst())
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return }
            let stop = DispatchWorkItem { process.terminate() }
            DispatchQueue.global().asyncAfter(deadline: .now() + limit, execute: stop)
            process.waitUntilExit()
            stop.cancel()
        }.value
    }
}
