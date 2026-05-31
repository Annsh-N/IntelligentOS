import Foundation

public protocol RuleStoring: Sendable {
    func load() async throws -> RuleSet
    func save(_ ruleSet: RuleSet) async throws
}

public actor FileRuleStore: RuleStoring {
    private let fileURL: URL
    private let defaults: RuleSet

    public init(fileURL: URL, defaults: RuleSet = RuleSet(rules: DefaultRules.rules)) {
        self.fileURL = fileURL
        self.defaults = defaults
    }

    public func load() async throws -> RuleSet {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            try await save(defaults)
            return defaults
        }
        let data = try Data(contentsOf: fileURL)
        return try JSONDecoder.flowLayer.decode(RuleSet.self, from: data)
    }

    public func save(_ ruleSet: RuleSet) async throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder.flowLayer.encode(ruleSet)
        try data.write(to: fileURL, options: [.atomic])
    }
}

public enum RuleValidationError: Error, Equatable, LocalizedError {
    case duplicateId(String)
    case missingAction(String)
    case unsafeActionRequiresConfirmation(String)
    case invalidGuard(String)

    public var errorDescription: String? {
        switch self {
        case .duplicateId(let id): "Duplicate rule id: \(id)"
        case .missingAction(let id): "Rule \(id) has no actions or memory updates."
        case .unsafeActionRequiresConfirmation(let id): "Rule \(id) uses a destructive action without confirmation."
        case .invalidGuard(let id): "Rule \(id) has invalid guard values."
        }
    }
}

public struct RuleValidator: Sendable {
    public init() {}

    public func validate(_ ruleSet: RuleSet) throws {
        var ids = Set<String>()
        for rule in ruleSet.rules {
            guard ids.insert(rule.id).inserted else { throw RuleValidationError.duplicateId(rule.id) }
            guard !rule.actions.isEmpty || !rule.memoryUpdates.isEmpty else { throw RuleValidationError.missingAction(rule.id) }
            guard rule.guards.maxRunsPerMinute > 0 else { throw RuleValidationError.invalidGuard(rule.id) }
            let destructive = rule.actions.contains { $0.type == .fileTrash || $0.type == .appQuit }
            if destructive && !rule.guards.requireConfirmation {
                throw RuleValidationError.unsafeActionRequiresConfirmation(rule.id)
            }
        }
    }
}
