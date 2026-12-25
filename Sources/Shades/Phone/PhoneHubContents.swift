import Foundation
import ShadesCore

struct PhoneHubContents {
    struct Listed: Equatable {
        var thread: AgentThread
        var owner: String?
        var home: ChannelID?
        var repository: String?
        var mayBeRead: Bool?
    }

    struct Thread: Equatable {
        var id: String
        var title: String
        var home: ChannelID
        var machine: Machine
        var hasYou: Bool
        var updatedAt: Date
        var owner: String?
        var messages: [ChannelMessage]
    }

    var syncedAt: Double?
    var rest: [String: Any] = [:]
    var listed: [String: Listed] = [:]
    var threads: [String: Thread] = [:]

    var object: [String: Any] {
        var object = rest
        object["syncedAt"] = syncedAt
        object["listed"] = listed.mapValues(PhoneHubSnapshot.encodeListed)
        object["threads"] = threads.mapValues { thread in
            var row = PhoneHubSnapshot.encodeThread(thread)
            row["messages"] = thread.messages.map(PhoneHubSnapshot.encodeMessage)
            return row
        }
        return object
    }
}
