import AppKit
import ShadesCore

final class MessageWords {
    let message: ChannelMessage
    let pulls: [String: String]
    let words: ChannelTextBlock?
    let failure: ChannelTextBlock?
    private let markup: Markup?
    private var paint: (bubble: UInt32?, size: TextSize, font: String?)

    init(_ message: ChannelMessage, look: ChannelSpeakerLook, pulls: [String: String] = [:]) {
        self.message = message
        self.pulls = pulls
        paint = (look.bubble, MessagesInk.textSize, MessagesInk.fontFamily)
        let said = message.text ?? (message.isStillGoing ? CatWords.stillGoing : nil)
        markup = said.map { Markup($0, pulls: pulls) }
        words = markup.map { ChannelTextBlock(ChannelMarkdown.attributed($0, color: Self.color(of: message, look: look))) }
        failure = message.failure.map { ChannelTextBlock(ChannelMarkdown.attributed($0, color: MessagesInk.danger)) }
    }

    func paint(for look: ChannelSpeakerLook) {
        let now = (look.bubble, MessagesInk.textSize, MessagesInk.fontFamily)
        guard paint != now, let markup else { return }
        paint = now
        words?.restyle(ChannelMarkdown.attributed(markup, color: Self.color(of: message, look: look)))
        failure?.restyle(ChannelMarkdown.attributed(message.failure ?? "", color: MessagesInk.danger))
    }

    private static func color(of message: ChannelMessage, look: ChannelSpeakerLook) -> NSColor {
        message.isStillGoing || message.isSending ? look.text(fadedTo: MessageRowView.stillGoingAlpha) : look.bubbleText
    }
}
