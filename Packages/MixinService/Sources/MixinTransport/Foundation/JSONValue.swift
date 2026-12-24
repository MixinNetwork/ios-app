import Foundation

public enum JSONValue: Sendable, Equatable, Decodable {
    
    case string(String)
    case integer(Int64)
    case number(Double)
    case object([String: JSONValue])
    case array([JSONValue])
    case bool(Bool)
    case null
    
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let object = try? container.decode([String: JSONValue].self) {
            self = .object(object)
        } else if let array = try? container.decode([JSONValue].self) {
            self = .array(array)
        } else if let string = try? container.decode(String.self) {
            self = .string(string)
        } else if let bool = try? container.decode(Bool.self) {
            self = .bool(bool)
        } else if let integer = try? container.decode(Int64.self) {
            self = .integer(integer)
        } else if let number = try? container.decode(Double.self) {
            self = .number(number)
        } else if container.decodeNil() {
            self = .null
        } else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription: "Invalid JSON value.",
                ),
            )
        }
    }
    
    public func value<Path: Collection<String>>(at path: Path) -> JSONValue? {
        guard case let .object(object) = self, let key = path.first, let value = object[key] else {
            return nil
        }
        let remaining = path.dropFirst()
        return remaining.isEmpty ? value : value.value(at: remaining)
    }
    
}
