import XCTest
@testable import FlowLayerCore

final class RuleEngineTests: XCTestCase {
    func testDownloadReceiptRuleMovesFileAndUpdatesMemory() async throws {
        let root = try temporaryDirectory()
        let downloads = root.appendingPathComponent("Downloads", isDirectory: true)
        let receipts = root.appendingPathComponent("Receipts", isDirectory: true)
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        let source = downloads.appendingPathComponent("client-receipt.pdf")
        try Data("receipt".utf8).write(to: source)

        let rule = AutomationRule(
            id: "receipt",
            name: "Receipt filing",
            trigger: Trigger(type: .fileCreated),
            input: ["path": .reference("$event.path"), "name": .reference("$event.name")],
            conditions: .all([
                .condition(Condition(left: .reference("$input.name"), op: .contains, right: .string("receipt"))),
                .condition(Condition(type: .fileReady, left: .reference("$input.path"), op: .exists))
            ]),
            actions: [
                ActionStep(id: "move", type: .fileMove, params: [
                    "from": .reference("$input.path"),
                    "to": .string(receipts.path)
                ])
            ],
            memoryUpdates: [
                MemoryUpdate(key: "lastReceipt", value: .reference("$actions.move"))
            ]
        )

        let memory = MemoryStore()
        let log = ActivityLogStore()
        let registry = ActionRegistry(handlers: [FileActionHandler()])
        let engine = RuleEngine(rules: [rule], memory: memory, logger: log, registry: registry)
        let event = AutomationEvent(type: .fileCreated, payload: ["path": .string(source.path), "name": .string(source.lastPathComponent)])

        let summaries = await engine.handle(event)

        XCTAssertEqual(summaries.first?.succeeded, true)
        let destination = receipts.appendingPathComponent(source.lastPathComponent)
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
        let lastReceipt = await memory.value(for: "lastReceipt")
        XCTAssertEqual(lastReceipt, .string(destination.path))
    }

    func testFileMoveCreatesUniqueNameForDuplicates() async throws {
        let root = try temporaryDirectory()
        let destinationFolder = root.appendingPathComponent("Filed", isDirectory: true)
        try FileManager.default.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
        let existing = destinationFolder.appendingPathComponent("invoice.pdf")
        try Data("existing".utf8).write(to: existing)
        let source = root.appendingPathComponent("invoice.pdf")
        try Data("new".utf8).write(to: source)

        let handler = FileActionHandler()
        let step = ActionStep(type: .fileMove, params: [
            "from": .string(source.path),
            "to": .string(destinationFolder.path)
        ])
        let result = await handler.perform(step, context: ExecutionContext(event: AutomationEvent(type: .manual)))

        XCTAssertTrue(result.success, result.message)
        XCTAssertTrue(FileManager.default.fileExists(atPath: destinationFolder.appendingPathComponent("invoice 2.pdf").path))
    }

    func testDryRunDoesNotMoveFileOrWriteMemory() async throws {
        let root = try temporaryDirectory()
        let source = root.appendingPathComponent("receipt.pdf")
        try Data("receipt".utf8).write(to: source)
        let destination = root.appendingPathComponent("Filed", isDirectory: true)
        let rule = AutomationRule(
            id: "dry",
            name: "Dry run",
            trigger: Trigger(type: .manual),
            actions: [
                ActionStep(id: "move", type: .fileMove, params: ["from": .string(source.path), "to": .string(destination.path)])
            ],
            memoryUpdates: [MemoryUpdate(key: "last", value: .reference("$actions.move"))]
        )
        let memory = MemoryStore()
        let engine = RuleEngine(
            rules: [rule],
            memory: memory,
            logger: ActivityLogStore(),
            registry: ActionRegistry(handlers: [FileActionHandler()])
        )

        _ = await engine.handle(AutomationEvent(type: .manual), dryRun: true)

        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.appendingPathComponent("receipt.pdf").path))
        let last = await memory.value(for: "last")
        XCTAssertNil(last)
    }

    func testExceptionsPreventActionExecution() async throws {
        let memory = MemoryStore()
        let handler = CountingActionHandler()
        let registry = ActionRegistry(handlers: [handler])
        let rule = AutomationRule(
            id: "presentation",
            name: "Presentation guard",
            trigger: Trigger(type: .appActivated),
            input: ["app": .reference("$event.app")],
            conditions: .condition(Condition(left: .reference("$input.app"), op: .contains, right: .string("Zoom"))),
            exceptions: .condition(Condition(left: .reference("$memory.presenting.disabled"), op: .equals, right: .bool(true))),
            actions: [ActionStep(type: .notificationShow)]
        )
        await memory.set(.bool(true), for: "presenting.disabled")
        let engine = RuleEngine(rules: [rule], memory: memory, logger: ActivityLogStore(), registry: registry)

        let result = await engine.handle(AutomationEvent(type: .appActivated, payload: ["app": .string("Zoom")]))

        XCTAssertEqual(result.first?.ran, false)
        let count = await handler.currentCount()
        XCTAssertEqual(count, 0)
    }

    func testMissingPermissionBlocksRule() async {
        let handler = CountingActionHandler()
        let rule = AutomationRule(
            id: "blocked",
            name: "Blocked",
            trigger: Trigger(type: .cursorDisplayChanged),
            actions: [ActionStep(type: .notificationShow)],
            guards: RuleGuards(requiredPermissions: [.accessibility])
        )
        let engine = RuleEngine(
            rules: [rule],
            memory: MemoryStore(),
            logger: ActivityLogStore(),
            registry: ActionRegistry(handlers: [handler]),
            permissionProvider: StaticPermissionProvider(granted: [])
        )

        let result = await engine.handle(AutomationEvent(type: .cursorDisplayChanged))

        XCTAssertEqual(result.first?.ran, false)
        let count = await handler.currentCount()
        XCTAssertEqual(count, 0)
    }

    func testValidatorRejectsUnsafeTrashWithoutConfirmation() {
        let rule = AutomationRule(
            id: "unsafe",
            name: "Unsafe",
            trigger: Trigger(type: .scheduled),
            actions: [ActionStep(type: .fileTrash, params: ["path": .string("~/Downloads/old.dmg")])]
        )

        XCTAssertThrowsError(try RuleValidator().validate(RuleSet(rules: [rule])))
    }

    func testRuleJSONUsesReadableReferencesAndRoundTrips() throws {
        let ruleSet = RuleSet(rules: [DefaultRules.downloadsReceiptFiling])
        let data = try JSONEncoder.flowLayer.encode(ruleSet)
        let json = String(decoding: data, as: UTF8.self)

        XCTAssertTrue(json.contains(#""ref" : "$event.path""#), json)
        XCTAssertTrue(json.contains(#""template" : "#), json)
        XCTAssertFalse(json.contains(#""_0""#), json)

        let decoded = try JSONDecoder.flowLayer.decode(RuleSet.self, from: data)
        XCTAssertEqual(decoded.rules.first?.id, DefaultRules.downloadsReceiptFiling.id)
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("FlowLayerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

private actor CountingActionHandler: ActionHandling {
    private(set) var count = 0

    nonisolated func canHandle(_ type: ActionType) -> Bool {
        true
    }

    func perform(_ step: ActionStep, context: ExecutionContext) async -> ActionResult {
        count += 1
        return ActionResult(success: true, message: "counted")
    }

    func currentCount() -> Int {
        count
    }
}
