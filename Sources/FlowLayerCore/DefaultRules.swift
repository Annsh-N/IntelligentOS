import Foundation

public enum DefaultRules {
    public static var rules: [AutomationRule] {
        [
            downloadsReceiptFiling,
            desktopScreenshotCleanup,
            cursorFocus,
            externalDisplayWorkspace,
            clipboardSlotOne,
            presentationGuard
        ]
    }

    public static let downloadsReceiptFiling = AutomationRule(
        id: "download_receipt_filing",
        name: "File receipts from Downloads",
        trigger: Trigger(type: .fileCreated, params: ["folder": .string("~/Downloads")], debounceMilliseconds: 1000),
        input: [
            "path": .reference("$event.path"),
            "name": .reference("$event.name")
        ],
        conditions: .all([
            .condition(Condition(left: .reference("$input.name"), op: .containsAny, right: .literal(.array([.string("receipt"), .string("invoice")])))),
            .condition(Condition(type: .fileReady, left: .reference("$input.path"), op: .exists))
        ]),
        actions: [
            ActionStep(id: "move", type: .fileMove, params: [
                "from": .reference("$input.path"),
                "to": .template("~/Documents/FlowLayer/Receipts/{{ $event.year }}")
            ]),
            ActionStep(id: "tag", type: .fileTag, params: [
                "path": .reference("$actions.move"),
                "tags": .literal(.array([.string("Receipt"), .string("FlowLayer")]))
            ], continueOnFailure: true)
        ],
        memoryUpdates: [
            MemoryUpdate(key: "lastFiledReceipt", value: .reference("$actions.move")),
            MemoryUpdate(key: "stats.receiptsFiled", value: .number(1), mode: .increment)
        ],
        guards: RuleGuards(requiredPermissions: [.fileDownloads], maxRunsPerMinute: 20, protectedPaths: ["~/Documents/Do Not Touch"])
    )

    public static let desktopScreenshotCleanup = AutomationRule(
        id: "desktop_screenshot_cleanup",
        name: "Move desktop screenshots into dated folders",
        trigger: Trigger(type: .fileCreated, params: ["folder": .string("~/Desktop")], debounceMilliseconds: 1000),
        input: [
            "path": .reference("$event.path"),
            "name": .reference("$event.name")
        ],
        conditions: .all([
            .condition(Condition(left: .reference("$input.name"), op: .contains, right: .string("Screenshot"))),
            .condition(Condition(type: .fileReady, left: .reference("$input.path"), op: .exists))
        ]),
        actions: [
            ActionStep(id: "move", type: .fileMove, params: [
                "from": .reference("$input.path"),
                "to": .template("~/Pictures/Screenshots/{{ $event.year }}-{{ $event.month }}")
            ])
        ],
        memoryUpdates: [
            MemoryUpdate(key: "lastScreenshotFiled", value: .reference("$actions.move"))
        ],
        guards: RuleGuards(requiredPermissions: [.fileDesktop], maxRunsPerMinute: 60)
    )

    public static let cursorFocus = AutomationRule(
        id: "cursor_focus_display",
        name: "Keyboard follows cursor display",
        priority: 80,
        trigger: Trigger(type: .cursorDisplayChanged, debounceMilliseconds: 500, throttleMilliseconds: 300),
        input: [
            "displayId": .reference("$event.displayId"),
            "activeApp": .reference("$event.activeApp")
        ],
        conditions: .all([
            .condition(Condition(type: .appNotExcluded, left: .reference("$input.activeApp"), op: .notInList))
        ]),
        actions: [
            ActionStep(id: "focus", type: .windowFocusTopmostOnDisplay, params: [
                "displayId": .reference("$input.displayId"),
                "raise": .bool(false)
            ])
        ],
        memoryUpdates: [
            MemoryUpdate(key: "lastFocusedDisplay", value: .reference("$input.displayId"))
        ],
        guards: RuleGuards(requiredPermissions: [.accessibility], maxRunsPerMinute: 120)
    )

    public static let externalDisplayWorkspace = AutomationRule(
        id: "external_display_workspace",
        name: "Restore work setup when external display connects",
        priority: 65,
        trigger: Trigger(type: .displayConnected, debounceMilliseconds: 1500),
        actions: [
            ActionStep(id: "workspace", type: .workspaceRestore, params: [
                "name": .string("Work")
            ])
        ],
        memoryUpdates: [
            MemoryUpdate(key: "lastWorkspaceRestore", value: .string("Work"))
        ],
        guards: RuleGuards(requiredPermissions: [.accessibility], maxRunsPerMinute: 5)
    )

    public static let clipboardSlotOne = AutomationRule(
        id: "clipboard_slot_one_hotkey",
        name: "Copy current selection to Clipboard Slot 1",
        trigger: Trigger(type: .hotkeyPressed, params: ["keys": .string("hyper+c+1")]),
        actions: [
            ActionStep(id: "copy", type: .clipboardCopyToSlot, params: ["slot": .string("1")])
        ],
        memoryUpdates: [
            MemoryUpdate(key: "lastClipboardSlot", value: .string("1"))
        ],
        guards: RuleGuards(requiredPermissions: [.inputMonitoring], maxRunsPerMinute: 60)
    )

    public static let presentationGuard = AutomationRule(
        id: "presentation_guard",
        name: "Hide personal apps when meeting apps activate",
        priority: 90,
        trigger: Trigger(type: .appActivated),
        input: [
            "app": .reference("$event.app")
        ],
        conditions: .any([
            .condition(Condition(left: .reference("$input.app"), op: .inList, right: .literal(.array([.string("zoom.us"), .string("zoom"), .string("Keynote"), .string("Microsoft Teams")])))),
            .condition(Condition(left: .reference("$input.app"), op: .containsAny, right: .literal(.array([.string("Meet"), .string("Teams")]))))
        ]),
        actions: [
            ActionStep(id: "hideMessages", type: .appHide, params: ["app": .string("Messages")], continueOnFailure: true),
            ActionStep(id: "hideMail", type: .appHide, params: ["app": .string("Mail")], continueOnFailure: true),
            ActionStep(id: "notify", type: .notificationShow, params: [
                "title": .string("Presentation Guard"),
                "body": .string("Personal apps were hidden.")
            ], continueOnFailure: true)
        ],
        memoryUpdates: [
            MemoryUpdate(key: "presentationGuard.lastActivated", value: .reference("$event.timestamp"))
        ],
        guards: RuleGuards(requiredPermissions: [.accessibility], maxRunsPerMinute: 10)
    )
}
