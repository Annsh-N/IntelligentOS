import Foundation

public struct RuleRunSummary: Equatable, Sendable {
    public var ruleId: String
    public var ruleName: String
    public var ran: Bool
    public var succeeded: Bool
    public var message: String
}

public actor RuleEngine {
    private var rules: [AutomationRule]
    private let memory: any MemoryStoring
    private let logger: any ActivityLogging
    private let registry: ActionRegistry
    private let evaluator = ConditionEvaluator()
    private let resolver = ExpressionResolver()
    private let permissionProvider: any PermissionProviding
    private var lastRuns: [String: [Date]] = [:]
    private var runningRuleIds = Set<String>()
    private var paused = false

    public init(
        rules: [AutomationRule],
        memory: any MemoryStoring,
        logger: any ActivityLogging,
        registry: ActionRegistry,
        permissionProvider: any PermissionProviding = StaticPermissionProvider(granted: Set(PermissionKind.allCases))
    ) {
        self.rules = rules.sorted { $0.priority > $1.priority }
        self.memory = memory
        self.logger = logger
        self.registry = registry
        self.permissionProvider = permissionProvider
    }

    public func replaceRules(_ newRules: [AutomationRule]) {
        rules = newRules.sorted { $0.priority > $1.priority }
    }

    public func setPaused(_ value: Bool) {
        paused = value
    }

    public func handle(_ event: AutomationEvent, dryRun: Bool = false) async -> [RuleRunSummary] {
        guard !paused else {
            await logger.append(ActivityEntry(level: .info, message: "Engine paused; ignored \(event.type.rawValue)"))
            return []
        }
        let matching = rules.filter { $0.enabled && $0.trigger.type == event.type && triggerParamsMatch($0.trigger, event: event) }
        var summaries: [RuleRunSummary] = []
        for rule in matching {
            summaries.append(await run(rule, event: event, dryRun: dryRun))
        }
        return summaries
    }

    public func runRule(id: String, dryRun: Bool = false) async -> RuleRunSummary? {
        guard let rule = rules.first(where: { $0.id == id }) else { return nil }
        return await run(rule, event: AutomationEvent(type: .manual, payload: ["ruleId": .string(id)]), dryRun: dryRun)
    }

    private func run(_ rule: AutomationRule, event: AutomationEvent, dryRun: Bool) async -> RuleRunSummary {
        guard await guardsPass(rule, event: event) else {
            return RuleRunSummary(ruleId: rule.id, ruleName: rule.name, ran: false, succeeded: false, message: "Guard blocked rule")
        }
        guard !runningRuleIds.contains(rule.id) || rule.conflictPolicy.ifAnotherRuleRunning == .queue else {
            await log(.info, rule: rule, "Skipped because rule is already running")
            return RuleRunSummary(ruleId: rule.id, ruleName: rule.name, ran: false, succeeded: true, message: "Already running")
        }
        runningRuleIds.insert(rule.id)
        defer { runningRuleIds.remove(rule.id) }

        var context = ExecutionContext(event: event, memory: await memory.snapshot(), dryRun: dryRun)
        do {
            for (key, expression) in rule.input {
                context.input[key] = try resolver.resolve(expression, context: context)
            }
            let conditionsPassed = try evaluator.evaluate(rule.conditions, context: context)
            let exceptionMatched = try rule.exceptions.map { try evaluator.evaluate($0, context: context) } ?? false
            guard conditionsPassed && !exceptionMatched else {
                let reason = conditionsPassed ? "Exception matched" : "Conditions did not pass"
                await log(.info, rule: rule, reason)
                return RuleRunSummary(ruleId: rule.id, ruleName: rule.name, ran: false, succeeded: true, message: reason)
            }
            for action in rule.actions {
                let result = await registry.perform(action, context: context)
                context.actionOutputs[action.id] = result.output
                await log(result.success ? .info : .error, rule: rule, result.message, details: ["action": .string(action.type.rawValue)])
                if !result.success && !action.continueOnFailure && rule.conflictPolicy.ifActionFails == .stop {
                    return RuleRunSummary(ruleId: rule.id, ruleName: rule.name, ran: true, succeeded: false, message: result.message)
                }
            }
            for update in rule.memoryUpdates {
                let value = try resolver.resolve(update.value, context: context)
                if !dryRun {
                    switch update.mode {
                    case .set: await memory.set(value, for: update.key)
                    case .append: await memory.append(value, for: update.key)
                    case .increment: await memory.increment(update.key, by: value.numberValue ?? 1)
                    }
                }
                await log(.info, rule: rule, "Updated memory \(update.key)")
            }
            recordRun(rule)
            return RuleRunSummary(ruleId: rule.id, ruleName: rule.name, ran: true, succeeded: true, message: "Rule completed")
        } catch {
            await log(.error, rule: rule, error.localizedDescription)
            return RuleRunSummary(ruleId: rule.id, ruleName: rule.name, ran: true, succeeded: false, message: error.localizedDescription)
        }
    }

    private func guardsPass(_ rule: AutomationRule, event: AutomationEvent) async -> Bool {
        for permission in rule.guards.requiredPermissions {
            if await permissionProvider.status(for: permission) != .granted {
                await log(.warning, rule: rule, "Missing permission \(permission.rawValue)")
                return false
            }
        }
        let cutoff = Date().addingTimeInterval(-60)
        let recentRuns = (lastRuns[rule.id] ?? []).filter { $0 > cutoff }
        if recentRuns.count >= rule.guards.maxRunsPerMinute {
            await log(.warning, rule: rule, "Rate limited")
            return false
        }
        if let app = event.payload["app"]?.description, rule.guards.neverTouchApps.contains(app) {
            await log(.warning, rule: rule, "Protected app \(app)")
            return false
        }
        if let path = event.payload["path"]?.description {
            let expanded = NSString(string: path).expandingTildeInPath
            if rule.guards.protectedPaths.contains(where: { expanded.hasPrefix(NSString(string: $0).expandingTildeInPath) }) {
                await log(.warning, rule: rule, "Protected path \(path)")
                return false
            }
        }
        return true
    }

    private func recordRun(_ rule: AutomationRule) {
        lastRuns[rule.id, default: []].append(Date())
    }

    private func triggerParamsMatch(_ trigger: Trigger, event: AutomationEvent) -> Bool {
        for (key, expected) in trigger.params {
            guard let actual = event.payload[key] else { return false }
            if actual != expected { return false }
        }
        return true
    }

    private func log(_ level: ActivityLevel, rule: AutomationRule, _ message: String, details: [String: RuleValue] = [:]) async {
        guard rule.audit.showInActivityLog else { return }
        await logger.append(ActivityEntry(level: level, ruleId: rule.id, ruleName: rule.name, message: message, details: details))
    }
}

public enum PermissionStatus: String, Codable, Sendable {
    case granted
    case missing
    case unknown
}

public protocol PermissionProviding: Sendable {
    func status(for permission: PermissionKind) async -> PermissionStatus
}

public struct StaticPermissionProvider: PermissionProviding {
    private let granted: Set<PermissionKind>

    public init(granted: Set<PermissionKind>) {
        self.granted = granted
    }

    public func status(for permission: PermissionKind) async -> PermissionStatus {
        granted.contains(permission) ? .granted : .missing
    }
}
