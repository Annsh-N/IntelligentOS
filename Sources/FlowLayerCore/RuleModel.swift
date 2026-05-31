import Foundation

public struct RuleSet: Codable, Equatable, Sendable {
    public var version: Int
    public var rules: [AutomationRule]

    public init(version: Int = 1, rules: [AutomationRule]) {
        self.version = version
        self.rules = rules
    }
}

public struct AutomationRule: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var enabled: Bool
    public var priority: Int
    public var trigger: Trigger
    public var input: [String: ValueExpression]
    public var conditions: ConditionGroup?
    public var exceptions: ConditionGroup?
    public var actions: [ActionStep]
    public var memoryUpdates: [MemoryUpdate]
    public var guards: RuleGuards
    public var conflictPolicy: ConflictPolicy
    public var audit: AuditPolicy

    public init(
        id: String,
        name: String,
        enabled: Bool = true,
        priority: Int = 50,
        trigger: Trigger,
        input: [String: ValueExpression] = [:],
        conditions: ConditionGroup? = nil,
        exceptions: ConditionGroup? = nil,
        actions: [ActionStep],
        memoryUpdates: [MemoryUpdate] = [],
        guards: RuleGuards = RuleGuards(),
        conflictPolicy: ConflictPolicy = ConflictPolicy(),
        audit: AuditPolicy = AuditPolicy()
    ) {
        self.id = id
        self.name = name
        self.enabled = enabled
        self.priority = priority
        self.trigger = trigger
        self.input = input
        self.conditions = conditions
        self.exceptions = exceptions
        self.actions = actions
        self.memoryUpdates = memoryUpdates
        self.guards = guards
        self.conflictPolicy = conflictPolicy
        self.audit = audit
    }
}

public struct Trigger: Codable, Equatable, Sendable {
    public var type: TriggerType
    public var params: [String: RuleValue]
    public var debounceMilliseconds: Int?
    public var throttleMilliseconds: Int?

    public init(
        type: TriggerType,
        params: [String: RuleValue] = [:],
        debounceMilliseconds: Int? = nil,
        throttleMilliseconds: Int? = nil
    ) {
        self.type = type
        self.params = params
        self.debounceMilliseconds = debounceMilliseconds
        self.throttleMilliseconds = throttleMilliseconds
    }
}

public enum TriggerType: String, Codable, CaseIterable, Sendable {
    case appLaunched = "app.launched"
    case appActivated = "app.activated"
    case cursorMoved = "cursor.moved"
    case cursorDisplayChanged = "cursor.display_changed"
    case displayConnected = "display.connected"
    case displayDisconnected = "display.disconnected"
    case hotkeyPressed = "hotkey.pressed"
    case clipboardChanged = "clipboard.changed"
    case fileCreated = "file.created"
    case fileModified = "file.modified"
    case scheduled = "time.scheduled"
    case manual = "manual.run"
}

public indirect enum ConditionGroup: Codable, Equatable, Sendable {
    case all([ConditionGroup])
    case any([ConditionGroup])
    case not(ConditionGroup)
    case condition(Condition)

    enum CodingKeys: String, CodingKey {
        case all
        case any
        case not
        case condition
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let groups = try container.decodeIfPresent([ConditionGroup].self, forKey: .all) {
            self = .all(groups)
        } else if let groups = try container.decodeIfPresent([ConditionGroup].self, forKey: .any) {
            self = .any(groups)
        } else if let group = try container.decodeIfPresent(ConditionGroup.self, forKey: .not) {
            self = .not(group)
        } else if let condition = try container.decodeIfPresent(Condition.self, forKey: .condition) {
            self = .condition(condition)
        } else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "ConditionGroup requires all, any, not, or condition"))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .all(let groups):
            try container.encode(groups, forKey: .all)
        case .any(let groups):
            try container.encode(groups, forKey: .any)
        case .not(let group):
            try container.encode(group, forKey: .not)
        case .condition(let condition):
            try container.encode(condition, forKey: .condition)
        }
    }
}

public struct Condition: Codable, Equatable, Sendable {
    public var type: ConditionType
    public var left: ValueExpression?
    public var op: ConditionOperator
    public var right: ValueExpression?

    public init(type: ConditionType = .compare, left: ValueExpression? = nil, op: ConditionOperator, right: ValueExpression? = nil) {
        self.type = type
        self.left = left
        self.op = op
        self.right = right
    }
}

public enum ConditionType: String, Codable, CaseIterable, Sendable {
    case compare
    case permissionGranted = "permission.granted"
    case appNotExcluded = "app.not_excluded"
    case fileReady = "file.ready"
}

public enum ConditionOperator: String, Codable, CaseIterable, Sendable {
    case equals
    case notEquals
    case contains
    case containsAny
    case inList = "in"
    case notInList = "not_in"
    case exists
    case greaterThan
    case lessThan
    case matchesGlob
}

public struct ActionStep: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var type: ActionType
    public var params: [String: ValueExpression]
    public var continueOnFailure: Bool

    public init(id: String = UUID().uuidString, type: ActionType, params: [String: ValueExpression] = [:], continueOnFailure: Bool = false) {
        self.id = id
        self.type = type
        self.params = params
        self.continueOnFailure = continueOnFailure
    }
}

public enum ActionType: String, Codable, CaseIterable, Sendable {
    case appLaunch = "app.launch"
    case appHide = "app.hide"
    case appQuit = "app.quit"
    case windowFocus = "window.focus"
    case windowFocusTopmostOnDisplay = "window.focus_topmost_on_display"
    case windowMoveResize = "window.move_resize"
    case workspaceRestore = "workspace.restore"
    case clipboardCopyToSlot = "clipboard.copy_to_slot"
    case clipboardPasteFromSlot = "clipboard.paste_from_slot"
    case clipboardSetSlot = "clipboard.set_slot"
    case clipboardClearSlot = "clipboard.clear_slot"
    case fileMove = "file.move"
    case fileCopy = "file.copy"
    case fileRename = "file.rename"
    case fileTag = "file.tag"
    case fileTrash = "file.trash"
    case memorySet = "memory.set"
    case memoryAppend = "memory.append"
    case notificationShow = "notification.show"
    case rulePause = "rule.pause"
}

public struct MemoryUpdate: Codable, Equatable, Sendable {
    public var key: String
    public var value: ValueExpression
    public var mode: MemoryUpdateMode

    public init(key: String, value: ValueExpression, mode: MemoryUpdateMode = .set) {
        self.key = key
        self.value = value
        self.mode = mode
    }
}

public enum MemoryUpdateMode: String, Codable, Sendable {
    case set
    case append
    case increment
}

public struct RuleGuards: Codable, Equatable, Sendable {
    public var requiredPermissions: [PermissionKind]
    public var maxRunsPerMinute: Int
    public var requireConfirmation: Bool
    public var dryRunSupported: Bool
    public var neverTouchApps: [String]
    public var protectedPaths: [String]

    public init(
        requiredPermissions: [PermissionKind] = [],
        maxRunsPerMinute: Int = 30,
        requireConfirmation: Bool = false,
        dryRunSupported: Bool = true,
        neverTouchApps: [String] = ["1Password", "Keychain Access"],
        protectedPaths: [String] = []
    ) {
        self.requiredPermissions = requiredPermissions
        self.maxRunsPerMinute = maxRunsPerMinute
        self.requireConfirmation = requireConfirmation
        self.dryRunSupported = dryRunSupported
        self.neverTouchApps = neverTouchApps
        self.protectedPaths = protectedPaths
    }
}

public enum PermissionKind: String, Codable, CaseIterable, Sendable {
    case accessibility
    case inputMonitoring = "input_monitoring"
    case fileDownloads = "files.downloads"
    case fileDesktop = "files.desktop"
    case notifications
}

public struct ConflictPolicy: Codable, Equatable, Sendable {
    public var ifAnotherRuleRunning: RunningRulePolicy
    public var ifActionFails: ActionFailurePolicy

    public init(ifAnotherRuleRunning: RunningRulePolicy = .queue, ifActionFails: ActionFailurePolicy = .stop) {
        self.ifAnotherRuleRunning = ifAnotherRuleRunning
        self.ifActionFails = ifActionFails
    }
}

public enum RunningRulePolicy: String, Codable, Sendable {
    case skip
    case queue
}

public enum ActionFailurePolicy: String, Codable, Sendable {
    case stop
    case `continue`
}

public struct AuditPolicy: Codable, Equatable, Sendable {
    public var logLevel: LogLevel
    public var showInActivityLog: Bool

    public init(logLevel: LogLevel = .normal, showInActivityLog: Bool = true) {
        self.logLevel = logLevel
        self.showInActivityLog = showInActivityLog
    }
}

public enum LogLevel: String, Codable, Sendable {
    case quiet
    case normal
    case verbose
}
