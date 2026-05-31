import Foundation

public actor FlowLayerRuntime {
    public let memory: MemoryStore
    public let logger: ActivityLogStore
    public let registry: ActionRegistry
    public let engine: RuleEngine
    private let ruleStore: any RuleStoring
    private var observers: [any TriggerObserver] = []
    private var started = false

    public init(
        supportDirectory: URL = FlowLayerPaths.supportDirectory,
        ruleStore: (any RuleStoring)? = nil,
        permissionProvider: any PermissionProviding = MacPermissionProvider()
    ) async {
        let memoryURL = supportDirectory.appendingPathComponent("memory.json")
        let logURL = supportDirectory.appendingPathComponent("activity-log.json")
        let rulesURL = supportDirectory.appendingPathComponent("rules.json")
        self.memory = MemoryStore(fileURL: memoryURL)
        self.logger = ActivityLogStore(fileURL: logURL)
        self.registry = ActionRegistry()
        self.ruleStore = ruleStore ?? FileRuleStore(fileURL: rulesURL)

        let loadedRules: [AutomationRule]
        do {
            let ruleSet = try await self.ruleStore.load()
            try RuleValidator().validate(ruleSet)
            loadedRules = ruleSet.rules
        } catch {
            loadedRules = DefaultRules.rules
            await logger.append(ActivityEntry(level: .error, message: "Could not load rules; using defaults: \(error.localizedDescription)"))
        }

        self.engine = RuleEngine(
            rules: loadedRules,
            memory: memory,
            logger: logger,
            registry: registry,
            permissionProvider: permissionProvider
        )
        await registry.register(FileActionHandler())
        await registry.register(MemoryActionHandler(memory: memory))
        await registry.register(NotificationActionHandler())
        await registry.register(AppActionHandler())
        await registry.register(ClipboardActionHandler())
        await registry.register(WindowActionHandler())
    }

    public func startDefaultObservers() async {
        guard !started else { return }
        started = true
        observers = [
            PollingFolderObserver(folders: ["~/Downloads", "~/Desktop"]),
            ScheduledTriggerObserver(),
            MacAppObserver(),
            MacDisplayCursorObserver(),
            MacDisplayChangeObserver(),
            MacHotkeyObserver()
        ]
        for observer in observers {
            observer.start { [weak self] event in
                Task { await self?.handle(event) }
            }
        }
        await logger.append(ActivityEntry(level: .info, message: "FlowLayer runtime started"))
    }

    public func stop() async {
        for observer in observers {
            observer.stop()
        }
        observers.removeAll()
        started = false
        await logger.append(ActivityEntry(level: .info, message: "FlowLayer runtime stopped"))
    }

    public func handle(_ event: AutomationEvent, dryRun: Bool = false) async {
        _ = await engine.handle(event, dryRun: dryRun)
    }

    public func setPaused(_ paused: Bool) async {
        await engine.setPaused(paused)
        await memory.set(.bool(paused), for: "engine.paused")
        await logger.append(ActivityEntry(level: .info, message: paused ? "Automation paused" : "Automation resumed"))
    }

    public func reloadRules() async {
        do {
            let ruleSet = try await ruleStore.load()
            try RuleValidator().validate(ruleSet)
            await engine.replaceRules(ruleSet.rules)
            await logger.append(ActivityEntry(level: .info, message: "Reloaded \(ruleSet.rules.count) rule(s)"))
        } catch {
            await logger.append(ActivityEntry(level: .error, message: "Could not reload rules: \(error.localizedDescription)"))
        }
    }
}

public enum FlowLayerPaths {
    public static var supportDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FlowLayer", isDirectory: true)
    }

    public static var rulesFile: URL {
        supportDirectory.appendingPathComponent("rules.json")
    }
}
