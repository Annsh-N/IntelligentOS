import FlowLayerCore
import SwiftUI

struct PreferencesView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        TabView {
            BehaviorsView(model: model)
                .tabItem { Text("Behaviors") }
            PermissionsView(model: model)
                .tabItem { Text("Permissions") }
            ActivityLogView(entries: model.activity)
                .tabItem { Text("Activity Log") }
            MemoryView(memory: model.memory)
                .tabItem { Text("Memory") }
        }
        .padding()
        .task {
            await model.refresh()
        }
    }
}

struct BehaviorsView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading) {
                    Text("FlowLayer")
                        .font(.title2)
                    Text("Background macOS behavior rules from JSON.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(model.paused ? "Resume Automation" : "Pause Automation") {
                    Task { await model.togglePause() }
                }
                .keyboardShortcut("p")
            }

            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 12) {
                capability("Cursor Focus", "Keyboard follows the cursor display with app exclusions and rate limits.")
                capability("Window Placement", "Move, resize, focus, and restore app windows through public Accessibility APIs.")
                capability("Clipboard Slots", "Store and paste named clipboard slots without overriding normal copy/paste.")
                capability("File Filing", "Watch Downloads/Desktop and move, tag, rename, or trash files safely.")
                capability("Workspace Restore", "Restore named setups when apps or displays change.")
                capability("Presentation Guard", "Hide personal apps when meeting or presentation apps activate.")
            }

            HStack {
                Button("Open Rules JSON") { model.openRulesFile() }
                Button("Open Support Folder") { model.openSupportFolder() }
                Button("Reload Rules") { Task { await model.reloadRules() } }
                Spacer()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func capability(_ title: String, _ body: String) -> some View {
        GridRow {
            Text(title)
                .fontWeight(.semibold)
            Text(body)
                .foregroundStyle(.secondary)
        }
    }
}

struct PermissionsView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Permissions")
                .font(.title2)
            ForEach(PermissionKind.allCases, id: \.rawValue) { permission in
                HStack {
                    Text(permission.rawValue)
                        .frame(width: 180, alignment: .leading)
                    Text(model.permissions[permission]?.rawValue ?? "unknown")
                        .foregroundStyle(model.permissions[permission] == .granted ? .green : .orange)
                    Spacer()
                    if permission == .accessibility {
                        Button("Request") { model.requestAccessibility() }
                    }
                }
            }
            Text("Accessibility is required for window focus, move, resize, app hiding, and paste simulation. Input Monitoring is required for global hotkeys.")
                .foregroundStyle(.secondary)
            Spacer()
        }
    }
}

struct ActivityLogView: View {
    var entries: [ActivityEntry]

    var body: some View {
        List(entries) { entry in
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(entry.level.rawValue.uppercased())
                        .font(.caption)
                        .foregroundStyle(color(entry.level))
                    Text(entry.ruleName ?? "System")
                        .fontWeight(.semibold)
                    Spacer()
                    Text(entry.timestamp, style: .time)
                        .foregroundStyle(.secondary)
                }
                Text(entry.message)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        }
    }

    private func color(_ level: ActivityLevel) -> Color {
        switch level {
        case .debug: .secondary
        case .info: .primary
        case .warning: .orange
        case .error: .red
        }
    }
}

struct MemoryView: View {
    var memory: [String: RuleValue]

    var body: some View {
        List(memory.keys.sorted(), id: \.self) { key in
            HStack {
                Text(key)
                    .fontWeight(.medium)
                Spacer()
                Text(memory[key]?.description ?? "")
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
    }
}
