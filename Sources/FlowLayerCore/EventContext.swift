import Foundation

public struct AutomationEvent: Codable, Equatable, Sendable {
    public var id: String
    public var type: TriggerType
    public var timestamp: Date
    public var payload: [String: RuleValue]

    public init(id: String = UUID().uuidString, type: TriggerType, timestamp: Date = Date(), payload: [String: RuleValue] = [:]) {
        self.id = id
        self.type = type
        self.timestamp = timestamp
        self.payload = payload
    }
}

public struct ExecutionContext: Sendable {
    public var event: AutomationEvent
    public var input: [String: RuleValue]
    public var memory: [String: RuleValue]
    public var actionOutputs: [String: RuleValue]
    public var dryRun: Bool

    public init(
        event: AutomationEvent,
        input: [String: RuleValue] = [:],
        memory: [String: RuleValue] = [:],
        actionOutputs: [String: RuleValue] = [:],
        dryRun: Bool = false
    ) {
        self.event = event
        self.input = input
        self.memory = memory
        self.actionOutputs = actionOutputs
        self.dryRun = dryRun
    }
}

public enum ExpressionError: Error, Equatable, LocalizedError {
    case missingReference(String)

    public var errorDescription: String? {
        switch self {
        case .missingReference(let reference): "Missing reference: \(reference)"
        }
    }
}

public struct ExpressionResolver: Sendable {
    public init() {}

    public func resolve(_ expression: ValueExpression, context: ExecutionContext) throws -> RuleValue {
        switch expression {
        case .literal(let value):
            return value
        case .reference(let path):
            guard let value = lookup(path, context: context) else {
                throw ExpressionError.missingReference(path)
            }
            return value
        case .template(let template):
            return .string(render(template, context: context))
        }
    }

    private func render(_ template: String, context: ExecutionContext) -> String {
        var rendered = template
        for token in tokens(in: template) {
            if let value = lookup(token, context: context) {
                rendered = rendered.replacingOccurrences(of: "{{\(token)}}", with: value.description)
            }
        }
        return rendered
    }

    private func tokens(in template: String) -> [String] {
        let pattern = #"\{\{([^}]+)\}\}"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(template.startIndex..<template.endIndex, in: template)
        return regex.matches(in: template, range: range).compactMap { match in
            guard let tokenRange = Range(match.range(at: 1), in: template) else { return nil }
            return String(template[tokenRange]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private func lookup(_ path: String, context: ExecutionContext) -> RuleValue? {
        let parts = path.split(separator: ".").map(String.init)
        guard let first = parts.first else { return nil }
        let remainder = Array(parts.dropFirst())
        let root: RuleValue?
        switch first {
        case "$event":
            root = .object(context.event.payload.merging([
                "id": .string(context.event.id),
                "type": .string(context.event.type.rawValue),
                "timestamp": .string(ISO8601DateFormatter().string(from: context.event.timestamp))
            ]) { current, _ in current })
        case "$input":
            root = .object(context.input)
        case "$memory":
            root = .object(context.memory)
        case "$actions":
            root = .object(context.actionOutputs)
        default:
            if let value = context.input[first] { return nested(value, path: remainder) }
            return nil
        }
        guard let root else { return nil }
        return nested(root, path: remainder)
    }

    private func nested(_ value: RuleValue, path: [String]) -> RuleValue? {
        guard let first = path.first else { return value }
        if case .object(let object) = value {
            let joined = path.joined(separator: ".")
            if let flatValue = object[joined] {
                return flatValue
            }
            return object[first].flatMap { nested($0, path: Array(path.dropFirst())) }
        }
        return nil
    }
}
