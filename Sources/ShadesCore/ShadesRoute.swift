import Foundation

public struct ShadesRoute: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        case routing
        case answered
        case kitten
        case session
        case busySession
        case correction
        case handoff
        case directMention
        case lockdown
        case failed
    }

    public var id: String
    public var asked: String
    public var at: Date
    public var updatedAt: Date
    public var kind: Kind
    public var answer: String?
    public var kittenID: String?
    public var kittenName: String?
    public var threadID: String?
    public var threadTitle: String?
    public var note: String?
    public var fileLeftOut: Bool
    public var hasFiles: Bool?
    public var filesFromPhone: Bool?
    public var talkThreadID: String?

    public init(
        id: String,
        asked: String,
        at: Date,
        updatedAt: Date? = nil,
        kind: Kind = .routing,
        answer: String? = nil,
        kittenID: String? = nil,
        kittenName: String? = nil,
        threadID: String? = nil,
        threadTitle: String? = nil,
        note: String? = nil,
        fileLeftOut: Bool = false,
        hasFiles: Bool? = nil,
        filesFromPhone: Bool? = nil,
        talkThreadID: String? = nil
    ) {
        self.id = id
        self.asked = asked
        self.at = at
        self.updatedAt = updatedAt ?? at
        self.kind = kind
        self.answer = answer
        self.kittenID = kittenID
        self.kittenName = kittenName
        self.threadID = threadID
        self.threadTitle = threadTitle
        self.note = note
        self.fileLeftOut = fileLeftOut
        self.hasFiles = hasFiles
        self.filesFromPhone = filesFromPhone
        self.talkThreadID = talkThreadID
    }

    public var attachedFiles: Bool {
        hasFiles == true
    }

    public var answersAboutMacFiles: Bool {
        kind == .answered && attachedFiles && filesFromPhone != true
    }

    public var canRetry: Bool {
        kind == .failed && !attachedFiles
    }

    public var displayAnswer: String? {
        answer.map { Prompts.withoutBlocks(named: "screen|sessions|kittens", in: $0) }
    }

    public var isRouted: Bool {
        switch kind {
        case .kitten, .session, .busySession, .correction, .handoff, .directMention, .lockdown:
            return true
        case .routing, .answered, .failed:
            return false
        }
    }
}
