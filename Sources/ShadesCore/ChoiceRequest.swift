import Foundation

public struct ChoiceRequest: Codable, Equatable, Sendable {
    public struct Option: Codable, Equatable, Sendable {
        public var label: String
        public var does: String

        public init(label: String, does: String) {
            self.label = label
            self.does = does
        }
    }

    public var choose: String
    public var options: [Option]
    public var why: String
    public var review: String?

    public init(choose: String, options: [Option], why: String, review: String? = nil) {
        self.choose = choose
        self.options = options
        self.why = why
        self.review = review
    }
}
