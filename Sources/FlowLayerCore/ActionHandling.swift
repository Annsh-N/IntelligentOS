import Foundation

public struct ActionResult: Equatable, Sendable {
    public var success: Bool
    public var message: String
    public var output: RuleValue

    public init(success: Bool, message: String, output: RuleValue = .null) {
        self.success = success
        self.message = message
        self.output = output
    }
}

public protocol ActionHandling: Sendable {
    func canHandle(_ type: ActionType) -> Bool
    func perform(_ step: ActionStep, context: ExecutionContext) async -> ActionResult
}

public actor ActionRegistry: Sendable {
    private var handlers: [any ActionHandling]

    public init(handlers: [any ActionHandling] = []) {
        self.handlers = handlers
    }

    public func register(_ handler: any ActionHandling) {
        handlers.append(handler)
    }

    public func perform(_ step: ActionStep, context: ExecutionContext) async -> ActionResult {
        guard let handler = handlers.first(where: { $0.canHandle(step.type) }) else {
            return ActionResult(success: false, message: "No handler registered for \(step.type.rawValue)")
        }
        return await handler.perform(step, context: context)
    }
}

public struct NotificationActionHandler: ActionHandling {
    private let resolver = ExpressionResolver()

    public init() {}

    public func canHandle(_ type: ActionType) -> Bool {
        type == .notificationShow
    }

    public func perform(_ step: ActionStep, context: ExecutionContext) async -> ActionResult {
        let title = (try? step.params["title"].map { try resolver.resolve($0, context: context).description }) ?? "FlowLayer"
        let body = (try? step.params["body"].map { try resolver.resolve($0, context: context).description }) ?? ""
        return ActionResult(success: true, message: "Notification: \(title)", output: .object(["title": .string(title), "body": .string(body)]))
    }
}

public struct MemoryActionHandler: ActionHandling {
    private let memory: any MemoryStoring
    private let resolver = ExpressionResolver()

    public init(memory: any MemoryStoring) {
        self.memory = memory
    }

    public func canHandle(_ type: ActionType) -> Bool {
        [.memorySet, .memoryAppend].contains(type)
    }

    public func perform(_ step: ActionStep, context: ExecutionContext) async -> ActionResult {
        guard let keyExpression = step.params["key"],
              let valueExpression = step.params["value"],
              let key = try? resolver.resolve(keyExpression, context: context).description,
              let value = try? resolver.resolve(valueExpression, context: context) else {
            return ActionResult(success: false, message: "memory action requires key and value")
        }
        if context.dryRun {
            return ActionResult(success: true, message: "Dry run memory update \(key)", output: value)
        }
        switch step.type {
        case .memorySet:
            await memory.set(value, for: key)
        case .memoryAppend:
            await memory.append(value, for: key)
        default:
            break
        }
        return ActionResult(success: true, message: "Updated memory \(key)", output: value)
    }
}

public struct FileActionHandler: ActionHandling {
    private let resolver = ExpressionResolver()

    public init() {}

    public func canHandle(_ type: ActionType) -> Bool {
        [.fileMove, .fileCopy, .fileRename, .fileTag, .fileTrash].contains(type)
    }

    public func perform(_ step: ActionStep, context: ExecutionContext) async -> ActionResult {
        do {
            switch step.type {
            case .fileMove:
                return try moveOrCopy(step, context: context, copy: false)
            case .fileCopy:
                return try moveOrCopy(step, context: context, copy: true)
            case .fileRename:
                return try rename(step, context: context)
            case .fileTag:
                return try tag(step, context: context)
            case .fileTrash:
                return try trash(step, context: context)
            default:
                return ActionResult(success: false, message: "Unsupported file action")
            }
        } catch {
            return ActionResult(success: false, message: error.localizedDescription)
        }
    }

    private func stringParam(_ name: String, step: ActionStep, context: ExecutionContext) throws -> String {
        guard let expression = step.params[name] else { throw CocoaError(.coderValueNotFound) }
        return try resolver.resolve(expression, context: context).description
    }

    private func moveOrCopy(_ step: ActionStep, context: ExecutionContext, copy: Bool) throws -> ActionResult {
        let from = URL(fileURLWithPath: NSString(string: try stringParam("from", step: step, context: context)).expandingTildeInPath)
        let toRaw = try stringParam("to", step: step, context: context)
        var destination = URL(fileURLWithPath: NSString(string: toRaw).expandingTildeInPath)
        if destination.pathExtension.isEmpty {
            destination.appendPathComponent(from.lastPathComponent)
        }
        destination = uniqueURL(destination)
        if context.dryRun {
            return ActionResult(success: true, message: "Dry run \(copy ? "copy" : "move") \(from.path) to \(destination.path)", output: .string(destination.path))
        }
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if copy {
            try FileManager.default.copyItem(at: from, to: destination)
        } else {
            try FileManager.default.moveItem(at: from, to: destination)
        }
        return ActionResult(success: true, message: "\(copy ? "Copied" : "Moved") \(from.lastPathComponent)", output: .string(destination.path))
    }

    private func rename(_ step: ActionStep, context: ExecutionContext) throws -> ActionResult {
        let from = URL(fileURLWithPath: NSString(string: try stringParam("from", step: step, context: context)).expandingTildeInPath)
        let name = try stringParam("name", step: step, context: context)
        let destination = uniqueURL(from.deletingLastPathComponent().appendingPathComponent(name))
        if context.dryRun {
            return ActionResult(success: true, message: "Dry run rename to \(destination.lastPathComponent)", output: .string(destination.path))
        }
        try FileManager.default.moveItem(at: from, to: destination)
        return ActionResult(success: true, message: "Renamed file", output: .string(destination.path))
    }

    private func tag(_ step: ActionStep, context: ExecutionContext) throws -> ActionResult {
        let path = URL(fileURLWithPath: NSString(string: try stringParam("path", step: step, context: context)).expandingTildeInPath)
        let tags = try resolver.resolve(step.params["tags"] ?? .literal(.array([])), context: context)
        if context.dryRun {
            return ActionResult(success: true, message: "Dry run tag \(path.lastPathComponent)", output: tags)
        }
        let tagNames: [String]
        if case .array(let values) = tags {
            tagNames = values.map(\.description)
        } else {
            tagNames = [tags.description]
        }
        try (path as NSURL).setResourceValue(tagNames, forKey: .tagNamesKey)
        return ActionResult(success: true, message: "Tagged \(path.lastPathComponent)", output: tags)
    }

    private func trash(_ step: ActionStep, context: ExecutionContext) throws -> ActionResult {
        let path = URL(fileURLWithPath: NSString(string: try stringParam("path", step: step, context: context)).expandingTildeInPath)
        if context.dryRun {
            return ActionResult(success: true, message: "Dry run trash \(path.lastPathComponent)", output: .string(path.path))
        }
        var resultingURL: NSURL?
        try FileManager.default.trashItem(at: path, resultingItemURL: &resultingURL)
        return ActionResult(success: true, message: "Moved \(path.lastPathComponent) to Trash", output: .string((resultingURL as URL?)?.path ?? path.path))
    }

    private func uniqueURL(_ url: URL) -> URL {
        guard FileManager.default.fileExists(atPath: url.path) else { return url }
        let directory = url.deletingLastPathComponent()
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        for index in 2..<10_000 {
            let candidateName = ext.isEmpty ? "\(base) \(index)" : "\(base) \(index).\(ext)"
            let candidate = directory.appendingPathComponent(candidateName)
            if !FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return directory.appendingPathComponent("\(base) \(UUID().uuidString).\(ext)")
    }
}
