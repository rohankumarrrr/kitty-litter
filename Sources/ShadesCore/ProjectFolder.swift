import Foundation

public struct ProjectFolder: Sendable, Hashable {
    public var path: String
    public var repositories: [String]
    public var otherFolders: [String]?
    public var isPrivate: Bool?

    public init(path: String, repositories: [String] = [], otherFolders: [String]? = []) {
        self.path = path
        self.repositories = repositories
        self.otherFolders = otherFolders
    }

    public var withoutTheAnswer: ProjectFolder {
        var folder = self
        folder.isPrivate = nil
        return folder
    }
}
