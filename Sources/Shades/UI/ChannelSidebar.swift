import AppKit
import ShadesCore

struct ChannelSidebarItem: Equatable {
    var place: ChannelPlace
    var title: String
    var badge = 0
    var unread = 0
    var isUnread: Bool { unread > 0 }

    static func groups(in book: ChannelBook) -> [(heading: String?, items: [ChannelSidebarItem])] {
        let activity = ChannelSidebarItem(place: .activity, title: CatWords.activityTitle, badge: book.waiting.count)
        let threads = ChannelSidebarItem(place: .threads, title: CatWords.threadsTitle, unread: book.unreadThreads(in: .threads).count)
        let shades = ChannelSidebarItem(place: .channel(.shades), title: CatWords.shades, unread: book.unreadThreads(in: .channel(.shades)).count)
        let kittens = book.statuses.filter { !$0.kitten.planned }.map { status in
            let id = ChannelID.of(status.kitten)
            return ChannelSidebarItem(place: .channel(id), title: book.name(of: id), badge: book.badge(of: id), unread: book.unreadThreads(in: .channel(id)).count)
        }
        return [(nil, [activity, threads]), (CatWords.kittensHeading, [shades] + kittens)]
    }

    static func places(in book: ChannelBook) -> [ChannelPlace] {
        groups(in: book).flatMap(\.items).map(\.place)
    }
}
