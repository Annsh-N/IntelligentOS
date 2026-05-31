import AppKit
import FlowLayerCore
import SwiftUI

@main
struct FlowLayerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            PreferencesView(model: appDelegate.model)
                .frame(minWidth: 820, minHeight: 560)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        setupMenu()
        Task { await model.start() }
    }

    private func setupMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "FlowLayer"
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Open Preferences", action: #selector(openPreferences), keyEquivalent: ","))
        menu.addItem(NSMenuItem(title: "Pause / Resume", action: #selector(togglePause), keyEquivalent: "p"))
        menu.addItem(NSMenuItem(title: "Reload Rules", action: #selector(reloadRules), keyEquivalent: "r"))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Quit FlowLayer", action: #selector(quit), keyEquivalent: "q"))
        item.menu = menu
        statusItem = item
    }

    @objc private func openPreferences() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
    }

    @objc private func togglePause() {
        Task { await model.togglePause() }
    }

    @objc private func reloadRules() {
        Task { await model.reloadRules() }
    }

    @objc private func quit() {
        Task {
            await model.stop()
            NSApp.terminate(nil)
        }
    }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var paused = false
    @Published var activity: [ActivityEntry] = []
    @Published var permissions: [PermissionKind: PermissionStatus] = [:]
    @Published var memory: [String: RuleValue] = [:]

    private var runtime: FlowLayerRuntime?
    private let permissionProvider = MacPermissionProvider()

    func start() async {
        let runtime = await FlowLayerRuntime(permissionProvider: permissionProvider)
        self.runtime = runtime
        await runtime.startDefaultObservers()
        await refresh()
    }

    func stop() async {
        await runtime?.stop()
    }

    func togglePause() async {
        paused.toggle()
        await runtime?.setPaused(paused)
        await refresh()
    }

    func reloadRules() async {
        await runtime?.reloadRules()
        await refresh()
    }

    func refresh() async {
        guard let runtime else { return }
        activity = await runtime.logger.entries(limit: 80)
        memory = await runtime.memory.snapshot()
        var statuses: [PermissionKind: PermissionStatus] = [:]
        for permission in PermissionKind.allCases {
            statuses[permission] = await permissionProvider.status(for: permission)
        }
        permissions = statuses
    }

    func openRulesFile() {
        NSWorkspace.shared.open(FlowLayerPaths.rulesFile)
    }

    func openSupportFolder() {
        NSWorkspace.shared.open(FlowLayerPaths.supportDirectory)
    }

    func requestAccessibility() {
        permissionProvider.requestAccessibilityPrompt()
    }
}
