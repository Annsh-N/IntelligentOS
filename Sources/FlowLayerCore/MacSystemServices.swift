import AppKit
import ApplicationServices
import Foundation
import UserNotifications

public final class MacPermissionProvider: PermissionProviding, @unchecked Sendable {
    public init() {}

    public func status(for permission: PermissionKind) async -> PermissionStatus {
        switch permission {
        case .accessibility:
            return AXIsProcessTrusted() ? PermissionStatus.granted : PermissionStatus.missing
        case .inputMonitoring:
            return CGPreflightListenEventAccess() ? PermissionStatus.granted : PermissionStatus.missing
        case .notifications:
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            return settings.authorizationStatus == .authorized ? PermissionStatus.granted : PermissionStatus.missing
        case .fileDownloads, .fileDesktop:
            return PermissionStatus.granted
        }
    }

    public func requestAccessibilityPrompt() {
        let key = "AXTrustedCheckOptionPrompt"
        AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }
}

public struct AppActionHandler: ActionHandling {
    private let resolver = ExpressionResolver()

    public init() {}

    public func canHandle(_ type: ActionType) -> Bool {
        [.appLaunch, .appHide, .appQuit].contains(type)
    }

    public func perform(_ step: ActionStep, context: ExecutionContext) async -> ActionResult {
        guard let appName = try? step.params["app"].map({ try resolver.resolve($0, context: context).description }) else {
            return ActionResult(success: false, message: "App action requires app")
        }
        if context.dryRun {
            return ActionResult(success: true, message: "Dry run \(step.type.rawValue) \(appName)", output: .string(appName))
        }
        switch step.type {
        case .appLaunch:
            let launched = NSWorkspace.shared.launchApplication(appName)
            return ActionResult(success: launched, message: launched ? "Launched \(appName)" : "Could not launch \(appName)", output: .string(appName))
        case .appHide:
            let matches = NSWorkspace.shared.runningApplications.filter { running in
                [running.localizedName, running.bundleIdentifier].compactMap { $0?.lowercased() }.contains { $0.contains(appName.lowercased()) }
            }
            for app in matches { app.hide() }
            return ActionResult(success: true, message: "Hid \(matches.count) app(s) matching \(appName)", output: .number(Double(matches.count)))
        case .appQuit:
            let matches = NSWorkspace.shared.runningApplications.filter { $0.localizedName == appName || $0.bundleIdentifier == appName }
            for app in matches { app.terminate() }
            return ActionResult(success: true, message: "Quit \(matches.count) app(s) matching \(appName)", output: .number(Double(matches.count)))
        default:
            return ActionResult(success: false, message: "Unsupported app action")
        }
    }
}

public struct ClipboardActionHandler: ActionHandling {
    private let resolver = ExpressionResolver()

    public init() {}

    public func canHandle(_ type: ActionType) -> Bool {
        [.clipboardSetSlot, .clipboardClearSlot, .clipboardCopyToSlot, .clipboardPasteFromSlot].contains(type)
    }

    public func perform(_ step: ActionStep, context: ExecutionContext) async -> ActionResult {
        let slot = (try? step.params["slot"].map { try resolver.resolve($0, context: context).description }) ?? "1"
        let key = "clipboard.slot.\(slot)"
        switch step.type {
        case .clipboardSetSlot:
            guard let value = try? step.params["value"].map({ try resolver.resolve($0, context: context).description }) else {
                return ActionResult(success: false, message: "clipboard.set_slot requires value")
            }
            if !context.dryRun {
                UserDefaults.standard.set(value, forKey: key)
            }
            return ActionResult(success: true, message: "Set clipboard slot \(slot)", output: .string(value))
        case .clipboardClearSlot:
            if !context.dryRun {
                UserDefaults.standard.removeObject(forKey: key)
            }
            return ActionResult(success: true, message: "Cleared clipboard slot \(slot)")
        case .clipboardCopyToSlot:
            let copied = NSPasteboard.general.string(forType: .string) ?? ""
            if !context.dryRun {
                UserDefaults.standard.set(copied, forKey: key)
            }
            return ActionResult(success: true, message: "Copied current clipboard text to slot \(slot)", output: .string(copied))
        case .clipboardPasteFromSlot:
            guard let value = UserDefaults.standard.string(forKey: key) else {
                return ActionResult(success: false, message: "Clipboard slot \(slot) is empty")
            }
            if !context.dryRun {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(value, forType: .string)
                synthesizePaste()
            }
            return ActionResult(success: true, message: "Pasted clipboard slot \(slot)", output: .string(value))
        default:
            return ActionResult(success: false, message: "Unsupported clipboard action")
        }
    }

    private func synthesizePaste() {
        guard let source = CGEventSource(stateID: .hidSystemState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: false) else {
            return
        }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }
}

public struct WindowActionHandler: ActionHandling {
    private let resolver = ExpressionResolver()

    public init() {}

    public func canHandle(_ type: ActionType) -> Bool {
        [.windowFocus, .windowFocusTopmostOnDisplay, .windowMoveResize, .workspaceRestore].contains(type)
    }

    public func perform(_ step: ActionStep, context: ExecutionContext) async -> ActionResult {
        switch step.type {
        case .windowFocusTopmostOnDisplay:
            return focusTopmostOnDisplay(step, context: context)
        case .windowMoveResize:
            return moveResize(step, context: context)
        case .windowFocus:
            return focusApp(step, context: context)
        case .workspaceRestore:
            return restoreWorkspace(step, context: context)
        default:
            return ActionResult(success: false, message: "Unsupported window action")
        }
    }

    private func focusApp(_ step: ActionStep, context: ExecutionContext) -> ActionResult {
        guard let appName = try? step.params["app"].map({ try resolver.resolve($0, context: context).description }) else {
            return ActionResult(success: false, message: "window.focus requires app")
        }
        if context.dryRun { return ActionResult(success: true, message: "Dry run focus \(appName)") }
        guard let app = runningApp(named: appName) else {
            return ActionResult(success: false, message: "No running app named \(appName)")
        }
        app.activate(options: [.activateIgnoringOtherApps])
        return ActionResult(success: true, message: "Focused \(appName)", output: .string(appName))
    }

    private func focusTopmostOnDisplay(_ step: ActionStep, context: ExecutionContext) -> ActionResult {
        let displayId = (try? step.params["displayId"].map { try resolver.resolve($0, context: context).description }) ?? ""
        guard let screen = screen(matching: displayId) ?? NSScreen.main else {
            return ActionResult(success: false, message: "No display found for \(displayId)")
        }
        if context.dryRun {
            return ActionResult(success: true, message: "Dry run focus topmost window on display \(displayId)")
        }
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let candidates = windows.filter { info in
            guard let bounds = info[kCGWindowBounds as String] as? [String: CGFloat],
                  let layer = info[kCGWindowLayer as String] as? Int,
                  let owner = info[kCGWindowOwnerName as String] as? String else { return false }
            let rect = CGRect(x: bounds["X"] ?? 0, y: bounds["Y"] ?? 0, width: bounds["Width"] ?? 0, height: bounds["Height"] ?? 0)
            return layer == 0 && rect.intersects(screen.frame) && !["Window Server", "Dock"].contains(owner)
        }
        guard let owner = candidates.first?[kCGWindowOwnerName as String] as? String,
              let app = runningApp(named: owner) else {
            return ActionResult(success: false, message: "No focusable window on display \(displayId)")
        }
        app.activate(options: [])
        return ActionResult(success: true, message: "Focused topmost \(owner) on display \(displayId)", output: .string(owner))
    }

    private func moveResize(_ step: ActionStep, context: ExecutionContext) -> ActionResult {
        guard let appName = try? step.params["app"].map({ try resolver.resolve($0, context: context).description }) else {
            return ActionResult(success: false, message: "window.move_resize requires app")
        }
        let display = (try? step.params["display"].map { try resolver.resolve($0, context: context).description }) ?? "main"
        guard let screen = screen(matching: display) ?? NSScreen.main,
              let app = runningApp(named: appName) else {
            return ActionResult(success: false, message: "Cannot resolve app/display for \(appName)")
        }
        let frame = frameFromParams(step.params, screen: screen, context: context)
        if context.dryRun {
            return ActionResult(success: true, message: "Dry run move \(appName) to \(NSStringFromRect(frame))")
        }
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        var rawWindows: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &rawWindows) == .success,
              let windows = rawWindows as? [AXUIElement],
              let window = windows.first else {
            return ActionResult(success: false, message: "No accessible windows for \(appName)")
        }
        var position = frame.origin
        var size = frame.size
        guard let positionValue = AXValueCreate(.cgPoint, &position),
              let sizeValue = AXValueCreate(.cgSize, &size) else {
            return ActionResult(success: false, message: "Could not create AX frame values")
        }
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, positionValue)
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
        return ActionResult(success: true, message: "Moved \(appName)", output: .object([
            "x": .number(frame.origin.x),
            "y": .number(frame.origin.y),
            "width": .number(frame.width),
            "height": .number(frame.height)
        ]))
    }

    private func restoreWorkspace(_ step: ActionStep, context: ExecutionContext) -> ActionResult {
        let name = (try? step.params["name"].map { try resolver.resolve($0, context: context).description }) ?? "Work"
        if context.dryRun {
            return ActionResult(success: true, message: "Dry run restore workspace \(name)")
        }
        guard case .object(let workspace)? = context.memory["workspaces.\(name)"] else {
            return ActionResult(success: true, message: "Workspace \(name) has no saved definition yet", output: .string(name))
        }
        var launched = 0
        if case .array(let apps)? = workspace["apps"] {
            for app in apps {
                if NSWorkspace.shared.launchApplication(app.description) {
                    launched += 1
                }
            }
        }
        var moved = 0
        if case .array(let windows)? = workspace["windows"] {
            for window in windows {
                guard case .object(let item) = window,
                      let app = item["app"]?.description else { continue }
                var params: [String: ValueExpression] = ["app": .string(app)]
                for key in ["display", "units"] {
                    if let value = item[key] {
                        params[key] = .literal(value)
                    }
                }
                for key in ["x", "y", "width", "height"] {
                    if let value = item[key] {
                        params[key] = .literal(value)
                    }
                }
                let result = moveResize(ActionStep(type: .windowMoveResize, params: params), context: context)
                if result.success { moved += 1 }
            }
        }
        return ActionResult(success: true, message: "Restored workspace \(name): launched \(launched), moved \(moved)", output: .object([
            "name": .string(name),
            "launched": .number(Double(launched)),
            "moved": .number(Double(moved))
        ]))
    }

    private func runningApp(named name: String) -> NSRunningApplication? {
        let lower = name.lowercased()
        return NSWorkspace.shared.runningApplications.first { app in
            app.localizedName?.lowercased().contains(lower) == true || app.bundleIdentifier?.lowercased().contains(lower) == true
        }
    }

    private func screen(matching id: String) -> NSScreen? {
        if id == "main" || id == "external.main" { return NSScreen.screens.first ?? NSScreen.main }
        return NSScreen.screens.first { screen in
            let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            return number?.stringValue == id || screen.localizedName == id
        }
    }

    private func frameFromParams(_ params: [String: ValueExpression], screen: NSScreen, context: ExecutionContext) -> CGRect {
        let x = numeric("x", params: params, context: context) ?? 0
        let y = numeric("y", params: params, context: context) ?? 0
        let width = numeric("width", params: params, context: context) ?? 1
        let height = numeric("height", params: params, context: context) ?? 1
        let units = (try? params["units"].map { try resolver.resolve($0, context: context).description }) ?? "display_fraction"
        if units == "pixels" {
            return CGRect(x: x, y: y, width: width, height: height)
        }
        return CGRect(
            x: screen.frame.minX + screen.frame.width * x,
            y: screen.frame.minY + screen.frame.height * y,
            width: screen.frame.width * width,
            height: screen.frame.height * height
        )
    }

    private func numeric(_ key: String, params: [String: ValueExpression], context: ExecutionContext) -> CGFloat? {
        guard let expression = params[key] else { return nil }
        return try? CGFloat(resolver.resolve(expression, context: context).numberValue ?? 0)
    }
}

public final class MacAppObserver: TriggerObserver, @unchecked Sendable {
    private var tokens: [any NSObjectProtocol] = []

    public init() {}

    public func start(_ emit: @escaping @Sendable (AutomationEvent) -> Void) {
        stop()
        let center = NSWorkspace.shared.notificationCenter
        tokens.append(center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            emit(AutomationEvent(type: .appLaunched, payload: ["app": .string(app.localizedName ?? app.bundleIdentifier ?? "Unknown")]))
        })
        tokens.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            emit(AutomationEvent(type: .appActivated, payload: ["app": .string(app.localizedName ?? app.bundleIdentifier ?? "Unknown")]))
        })
    }

    public func stop() {
        for token in tokens {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
        }
        tokens.removeAll()
    }
}

public final class MacDisplayCursorObserver: TriggerObserver, @unchecked Sendable {
    private var timer: (any DispatchSourceTimer)?
    private let queue = DispatchQueue(label: "flowlayer.cursor-observer")
    private var lastDisplayId: String?

    public init() {}

    public func start(_ emit: @escaping @Sendable (AutomationEvent) -> Void) {
        stop()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.5, repeating: 0.5)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let point = NSEvent.mouseLocation
            guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) else { return }
            let id = ((screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.stringValue) ?? screen.localizedName
            if let last = self.lastDisplayId, last != id {
                let app = NSWorkspace.shared.frontmostApplication?.localizedName ?? "Unknown"
                emit(AutomationEvent(type: .cursorDisplayChanged, payload: [
                    "displayId": .string(id),
                    "previousDisplayId": .string(last),
                    "activeApp": .string(app),
                    "x": .number(point.x),
                    "y": .number(point.y)
                ]))
            }
            self.lastDisplayId = id
        }
        self.timer = timer
        timer.resume()
    }

    public func stop() {
        timer?.cancel()
        timer = nil
    }
}

public final class MacDisplayChangeObserver: TriggerObserver, @unchecked Sendable {
    private var token: (any NSObjectProtocol)?
    private var displayIds = Set<String>()

    public init() {}

    public func start(_ emit: @escaping @Sendable (AutomationEvent) -> Void) {
        stop()
        displayIds = currentDisplayIds()
        token = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            let current = self.currentDisplayIds()
            for id in current.subtracting(self.displayIds) {
                emit(AutomationEvent(type: .displayConnected, payload: ["displayId": .string(id)]))
            }
            for id in self.displayIds.subtracting(current) {
                emit(AutomationEvent(type: .displayDisconnected, payload: ["displayId": .string(id)]))
            }
            self.displayIds = current
        }
    }

    public func stop() {
        if let token {
            NotificationCenter.default.removeObserver(token)
        }
        token = nil
    }

    private func currentDisplayIds() -> Set<String> {
        Set(NSScreen.screens.map { screen in
            ((screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.stringValue) ?? screen.localizedName
        })
    }
}

public final class MacHotkeyObserver: TriggerObserver, @unchecked Sendable {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var pendingLeader: String?
    private var pendingUntil = Date.distantPast
    private var emit: (@Sendable (AutomationEvent) -> Void)?

    public init() {}

    public func start(_ emit: @escaping @Sendable (AutomationEvent) -> Void) {
        stop()
        self.emit = emit
        let mask = (1 << CGEventType.keyDown.rawValue)
        let callback: CGEventTapCallBack = { proxy, type, event, refcon in
            guard type == .keyDown,
                  let refcon else { return Unmanaged.passUnretained(event) }
            let observer = Unmanaged<MacHotkeyObserver>.fromOpaque(refcon).takeUnretainedValue()
            observer.handle(event)
            return Unmanaged.passUnretained(event)
        }
        tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: CGEventMask(mask),
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        )
        guard let tap else { return }
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        if let source {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
        }
    }

    public func stop() {
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        if let tap {
            CFMachPortInvalidate(tap)
        }
        source = nil
        tap = nil
        pendingLeader = nil
        emit = nil
    }

    private func handle(_ event: CGEvent) {
        guard event.flags.contains(.maskCommand),
              event.flags.contains(.maskAlternate),
              event.flags.contains(.maskControl),
              event.flags.contains(.maskShift) else { return }
        let key = keyName(for: event.getIntegerValueField(.keyboardEventKeycode))
        let now = Date()
        if ["c", "v"].contains(key) {
            pendingLeader = key
            pendingUntil = now.addingTimeInterval(1.2)
            return
        }
        guard let leader = pendingLeader, now <= pendingUntil, ["1", "2", "3", "4", "5"].contains(key) else {
            pendingLeader = nil
            return
        }
        let sequence = "hyper+\(leader)+\(key)"
        pendingLeader = nil
        emit?(AutomationEvent(type: .hotkeyPressed, payload: ["keys": .string(sequence)]))
    }

    private func keyName(for code: Int64) -> String {
        switch code {
        case 8: "c"
        case 9: "v"
        case 18: "1"
        case 19: "2"
        case 20: "3"
        case 21: "4"
        case 23: "5"
        default: ""
        }
    }
}
