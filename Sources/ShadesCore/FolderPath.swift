import Foundation

public enum FolderPath {
    public static func standard(_ path: String) -> String {
        isStandard(path) ? path : URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL.path
    }

    // Outside the repo: Foundation can look a path up on disk to standardize it, and on a Mac each look under /home, where a Linux server keeps its folders, waits about 10 ms for the automounter.
    private static func isStandard(_ path: String) -> Bool {
        guard path.hasPrefix("/"), !path.lowercased().hasPrefix("/private") else { return false }
        return path.dropFirst().split(separator: "/", omittingEmptySubsequences: false).allSatisfy { $0 != "" && $0 != "." && $0 != ".." }
    }
}
