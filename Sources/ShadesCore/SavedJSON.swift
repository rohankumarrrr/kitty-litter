import Foundation

enum SavedJSON: Codable, Sendable, Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case text(String)
    case list([SavedJSON])
    case object([String: SavedJSON])

    init(from decoder: Decoder) throws {
        let saved = try decoder.singleValueContainer()
        if saved.decodeNil() {
            self = .null
        } else if let value = try? saved.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? saved.decode(Double.self) {
            self = .number(value)
        } else if let value = try? saved.decode(String.self) {
            self = .text(value)
        } else if let value = try? saved.decode([SavedJSON].self) {
            self = .list(value)
        } else {
            self = .object(try saved.decode([String: SavedJSON].self))
        }
    }

    func encode(to encoder: Encoder) throws {
        var saved = encoder.singleValueContainer()
        switch self {
        case .null: try saved.encodeNil()
        case .bool(let value): try saved.encode(value)
        case .number(let value): try saved.encode(value)
        case .text(let value): try saved.encode(value)
        case .list(let value): try saved.encode(value)
        case .object(let value): try saved.encode(value)
        }
    }
}
