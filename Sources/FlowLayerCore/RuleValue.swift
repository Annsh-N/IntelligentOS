import Foundation

public enum RuleValue: Codable, Equatable, Sendable, CustomStringConvertible {
    case string(String)
    case number(Double)
    case bool(Bool)
    case array([RuleValue])
    case object([String: RuleValue])
    case null

    public var description: String {
        switch self {
        case .string(let value): value
        case .number(let value): String(value)
        case .bool(let value): String(value)
        case .array(let values): values.map(\.description).joined(separator: ", ")
        case .object(let object): String(describing: object)
        case .null: ""
        }
    }

    public var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    public var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    public var numberValue: Double? {
        if case .number(let value) = self { return value }
        return nil
    }
}

public enum ValueExpression: Codable, Equatable, Sendable {
    case literal(RuleValue)
    case reference(String)
    case template(String)

    public static func string(_ value: String) -> ValueExpression {
        .literal(.string(value))
    }

    public static func bool(_ value: Bool) -> ValueExpression {
        .literal(.bool(value))
    }

    public static func number(_ value: Double) -> ValueExpression {
        .literal(.number(value))
    }

    enum CodingKeys: String, CodingKey {
        case value
        case ref
        case template
    }

    public init(from decoder: any Decoder) throws {
        if let keyed = try? decoder.container(keyedBy: CodingKeys.self) {
            if let ref = try keyed.decodeIfPresent(String.self, forKey: .ref) {
                self = .reference(ref)
                return
            }
            if let template = try keyed.decodeIfPresent(String.self, forKey: .template) {
                self = .template(template)
                return
            }
            if let value = try keyed.decodeIfPresent(RuleValue.self, forKey: .value) {
                self = .literal(value)
                return
            }
        }
        self = .literal(try RuleValue(from: decoder))
    }

    public func encode(to encoder: any Encoder) throws {
        switch self {
        case .literal(let value):
            try value.encode(to: encoder)
        case .reference(let ref):
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(ref, forKey: .ref)
        case .template(let template):
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(template, forKey: .template)
        }
    }
}

public enum RuleValueCodingError: Error {
    case unsupported
}

extension RuleValue {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([RuleValue].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: RuleValue].self) {
            self = .object(value)
        } else {
            throw RuleValueCodingError.unsupported
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }
}
