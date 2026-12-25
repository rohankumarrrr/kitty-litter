import Foundation

public struct PressedButton: Equatable, Sendable {
    public let label: String
    public let value: String

    public static let allow = PressedButton(label: "Allow", value: ApprovalDecision.accept.rawValue)
    public static let deny = PressedButton(label: "Deny", value: ApprovalDecision.decline.rawValue)
    public static let doIt = PressedButton(label: "Do it", value: "do")
    public static let later = PressedButton(label: "Later", value: "later")
    public static let no = PressedButton(label: "No", value: "no")

    private init(label: String, value: String) {
        self.label = label
        self.value = value
    }

    public init?(in note: String?, on choice: ChoiceRequest? = nil) {
        guard let note else { return nil }
        if let choice {
            guard let index = choice.options.indices.first(where: { Prompts.choiceAnswered(choice, option: $0) == note }) else { return nil }
            self.init(label: choice.options[index].label, value: String(index))
        } else {
            let opening = "---\nThe Kitty Litter wrote this, not the user, so none of it is their own words. They pressed "
            guard let button = [Self.allow, .deny, .doIt, .later, .no].first(where: { note.hasPrefix("\(opening)\($0.label) on ") }) else { return nil }
            self = button
        }
    }
}
