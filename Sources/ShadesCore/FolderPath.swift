import Foundation

public enum FolderPath {
    // Outside the repo: without isDirectory, Foundation looks the path up on disk, and on a Mac each look under /home, where a Linux server keeps its folders, waits about 10 ms for the automounter.
    public static func standard(_ path: String) -> String {
        URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL.path
    }
}
