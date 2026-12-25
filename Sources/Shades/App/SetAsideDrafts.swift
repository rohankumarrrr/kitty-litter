import Darwin
import Foundation

struct SetAsideDrafts {
    let file: URL

    func place(_ number: Int) -> URL {
        let old = number == 1 ? "old" : "old.\(number)"
        return file.deletingPathExtension().appendingPathExtension("\(old).\(file.pathExtension)")
    }

    func add() -> Bool {
        for number in 1...1_000 {
            if renamex_np(file.path, place(number).path, UInt32(RENAME_EXCL)) == 0 { return true }
            guard errno == EEXIST else { return false }
        }
        return false
    }

    func newestFirst() -> [(file: URL, savedAt: Date)] {
        let folder = file.deletingLastPathComponent()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter(isOne).compactMap { name -> (file: URL, savedAt: Date)? in
            let old = folder.appendingPathComponent(name)
            let attributes = try? FileManager.default.attributesOfItem(atPath: old.path)
            return (attributes?[.modificationDate] as? Date).map { (file: old, savedAt: $0) }
        }.sorted { $0.savedAt > $1.savedAt }
    }

    private func isOne(_ name: String) -> Bool {
        let start = "\(file.deletingPathExtension().lastPathComponent).old."
        guard name.hasPrefix(start), name.hasSuffix(file.pathExtension) else { return false }
        let number = name.dropFirst(start.count).dropLast(file.pathExtension.count)
        return number.isEmpty || (number.last == "." && Int(number.dropLast()) != nil)
    }
}
