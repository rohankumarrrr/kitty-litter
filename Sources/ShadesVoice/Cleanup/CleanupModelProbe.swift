import Foundation

package final class CleanupModelProbe {
    let model: LlamaModel
    package init(path: String) throws { model = try LlamaModel(path: path) }
    package func warmS1() throws { try model.warm(prefix: S1Mini.prefix(structure: .prose)) }
    package func s1(_ transcript: String, draft: Int, structure: String = "prose") throws -> String {
        let structure = S1Mini.Structure(rawValue: structure) ?? .prose
        return try model.complete(prompt: S1Mini.prompt(transcript: transcript, structure: structure), draftSource: transcript, draftLength: draft, maxTokens: S1Mini.maxTokens(forInputWords: transcript.split(separator: " ").count))
    }
    package func release() { model.release() }

    package static func downloadModel(to folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let target = folder.appendingPathComponent(S1Mini.fileName)
        try await ModelStore.fetch(from: S1Mini.url, to: target, byteCount: S1Mini.byteCount, sha256: S1Mini.sha256, progress: progress)
        return target
    }
}
