import Foundation

/// 외부 라이브러리 의존성 없이 MCP JSON-RPC 2.0 메시지를 타입 안전하게 직렬화·역직렬화하기 위한 재귀 값 타입입니다.
enum JSONValue: Sendable, Equatable, Codable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let flag = try? container.decode(Bool.self) {
            self = .bool(flag)
        } else if let integer = try? container.decode(Int64.self) {
            self = .int(integer)
        } else if let number = try? container.decode(Double.self) {
            self = .double(number)
        } else if let text = try? container.decode(String.self) {
            self = .string(text)
        } else if let list = try? container.decode([JSONValue].self) {
            self = .array(list)
        } else if let dict = try? container.decode([String: JSONValue].self) {
            self = .object(dict)
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unsupported JSON value"
            )
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null:
            try container.encodeNil()
        case .bool(let flag):
            try container.encode(flag)
        case .int(let integer):
            try container.encode(integer)
        case .double(let number):
            try container.encode(number)
        case .string(let text):
            try container.encode(text)
        case .array(let list):
            try container.encode(list)
        case .object(let dict):
            try container.encode(dict)
        }
    }

    var stringValue: String? {
        if case .string(let text) = self { return text }
        return nil
    }

    var boolValue: Bool? {
        if case .bool(let flag) = self { return flag }
        return nil
    }

    var intValue: Int? {
        switch self {
        case .int(let integer):
            return Int(exactly: integer)
        case .double(let number):
            return Int(exactly: number)
        default:
            return nil
        }
    }

    var doubleValue: Double? {
        switch self {
        case .double(let number):
            return number
        case .int(let integer):
            return Double(integer)
        default:
            return nil
        }
    }

    var arrayValue: [JSONValue]? {
        if case .array(let list) = self { return list }
        return nil
    }

    var objectValue: [String: JSONValue]? {
        if case .object(let dict) = self { return dict }
        return nil
    }

    subscript(key: String) -> JSONValue? {
        objectValue?[key]
    }
}
