import Foundation

public enum ConditionError: Error, Equatable, LocalizedError {
    case invalidComparison(String)

    public var errorDescription: String? {
        switch self {
        case .invalidComparison(let reason): reason
        }
    }
}

public struct ConditionEvaluator: Sendable {
    private let resolver = ExpressionResolver()

    public init() {}

    public func evaluate(_ group: ConditionGroup?, context: ExecutionContext) throws -> Bool {
        guard let group else { return true }
        switch group {
        case .all(let groups):
            for group in groups {
                if try evaluate(group, context: context) == false { return false }
            }
            return true
        case .any(let groups):
            for group in groups {
                if try evaluate(group, context: context) { return true }
            }
            return false
        case .not(let group):
            return try !evaluate(group, context: context)
        case .condition(let condition):
            return try evaluate(condition, context: context)
        }
    }

    private func evaluate(_ condition: Condition, context: ExecutionContext) throws -> Bool {
        switch condition.type {
        case .compare:
            let left = try condition.left.map { try resolver.resolve($0, context: context) }
            let right = try condition.right.map { try resolver.resolve($0, context: context) }
            return try compare(left: left, op: condition.op, right: right)
        case .permissionGranted:
            let permission = try condition.right.map { try resolver.resolve($0, context: context).description }
            guard let permission else { return false }
            let key = "permissions.\(permission)"
            return context.memory[key]?.boolValue == true
        case .appNotExcluded:
            let app = try condition.left.map { try resolver.resolve($0, context: context).description }
            guard let app else { return false }
            let excluded = context.memory["settings.excludedApps"]
            if case .array(let values) = excluded {
                return !values.map(\.description).contains(app)
            }
            return true
        case .fileReady:
            let path = try condition.left.map { try resolver.resolve($0, context: context).description }
            guard let path else { return false }
            return FileReadinessChecker.isReady(path: NSString(string: path).expandingTildeInPath)
        }
    }

    private func compare(left: RuleValue?, op: ConditionOperator, right: RuleValue?) throws -> Bool {
        switch op {
        case .exists:
            if case .null? = left { return false }
            return left != nil
        case .equals:
            return left == right
        case .notEquals:
            return left != right
        case .contains:
            guard let left, let right else { return false }
            return left.description.localizedCaseInsensitiveContains(right.description)
        case .containsAny:
            guard let left, let right else { return false }
            let haystack = left.description.lowercased()
            if case .array(let values) = right {
                return values.contains { haystack.contains($0.description.lowercased()) }
            }
            return haystack.contains(right.description.lowercased())
        case .inList:
            guard let left, let right else { return false }
            if case .array(let values) = right {
                return values.contains(left)
            }
            return false
        case .notInList:
            return try !compare(left: left, op: .inList, right: right)
        case .greaterThan:
            guard let leftNumber = left?.numberValue, let rightNumber = right?.numberValue else { return false }
            return leftNumber > rightNumber
        case .lessThan:
            guard let leftNumber = left?.numberValue, let rightNumber = right?.numberValue else { return false }
            return leftNumber < rightNumber
        case .matchesGlob:
            guard let left, let right else { return false }
            return GlobMatcher(pattern: right.description).matches(left.description)
        }
    }
}

enum FileReadinessChecker {
    static func isReady(path: String) -> Bool {
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        let lower = url.lastPathComponent.lowercased()
        if lower.hasSuffix(".download") || lower.hasSuffix(".crdownload") || lower.hasSuffix(".part") {
            return false
        }
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber else {
            return false
        }
        return size.int64Value >= 0
    }
}

struct GlobMatcher {
    var pattern: String

    func matches(_ value: String) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: pattern)
            .replacingOccurrences(of: "\\*", with: ".*")
            .replacingOccurrences(of: "\\?", with: ".")
        guard let regex = try? NSRegularExpression(pattern: "^\(escaped)$", options: [.caseInsensitive]) else {
            return false
        }
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        return regex.firstMatch(in: value, range: range) != nil
    }
}

