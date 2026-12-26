import AppKit
import ShadesCore

final class MessageWords {
    let message: ChannelMessage
    let pulls: [String: String]
    let words: ChannelTextBlock?
    let failure: ChannelTextBlock?
    var isPartShown = false
    private let markup: Markup?
    private var paint: (bubble: UInt32?, size: TextSize, font: String?)

    init(_ message: ChannelMessage, look: ChannelSpeakerLook, pulls: [String: String] = [:]) {
        self.message = message
        self.pulls = pulls
        paint = (look.bubble, MessagesInk.textSize, MessagesInk.fontFamily)
        let said = message.text ?? (message.isStillGoing ? CatWords.stillGoing : nil)
        let allowWorkspaceFiles = message.kind == .reply && message.allowsWorkspaceFiles && !message.isStillGoing
        markup = said.map {
            Markup(
                $0,
                pulls: pulls,
                workspaceRoots: message.workspaceRoots,
                isServer: message.isOnServer,
                allowWorkspaceFiles: allowWorkspaceFiles
            )
        }
        words = markup.map { ChannelTextBlock(ChannelMarkdown.attributed($0, as: Self.role(of: look), color: Self.color(of: message, look: look))) }
        words?.isAtWork = Self.isAtWork(message)
        failure = message.failure.map { ChannelTextBlock(ChannelMarkdown.attributed($0, as: .body, color: MessagesInk.text)) }
    }

    func paint(for look: ChannelSpeakerLook) {
        let now = (look.bubble, MessagesInk.textSize, MessagesInk.fontFamily)
        guard paint != now || isPartShown, let markup else { return }
        paint = now
        isPartShown = false
        words?.restyle(ChannelMarkdown.attributed(markup, as: Self.role(of: look), color: Self.color(of: message, look: look)))
        failure?.restyle(ChannelMarkdown.attributed(message.failure ?? "", as: .body, color: MessagesInk.text))
    }

    private static func role(of look: ChannelSpeakerLook) -> TypeRole { look.isYou ? .said : .reply }

    private static func isAtWork(_ message: ChannelMessage) -> Bool { message.isStillGoing && message.text == nil }

    private static func color(of message: ChannelMessage, look: ChannelSpeakerLook) -> NSColor {
        isAtWork(message) || !(message.isStillGoing || message.isSending) ? look.bubbleText : look.text(fadedTo: MessageRowView.stillGoingAlpha)
    }
}
