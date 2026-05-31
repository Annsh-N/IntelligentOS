import Foundation

public protocol TriggerObserver: Sendable {
    func start(_ emit: @escaping @Sendable (AutomationEvent) -> Void)
    func stop()
}

public final class PollingFolderObserver: TriggerObserver, @unchecked Sendable {
    private let folders: [String]
    private let interval: TimeInterval
    private var known = Set<String>()
    private var timer: (any DispatchSourceTimer)?
    private let queue = DispatchQueue(label: "flowlayer.folder-observer")

    public init(folders: [String], interval: TimeInterval = 2) {
        self.folders = folders
        self.interval = interval
    }

    public func start(_ emit: @escaping @Sendable (AutomationEvent) -> Void) {
        stop()
        known = scan()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + interval, repeating: interval)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let current = self.scan()
            let created = current.subtracting(self.known)
            self.known = current
            for path in created {
                let url = URL(fileURLWithPath: path)
                let folder = self.folders.first { path.hasPrefix(NSString(string: $0).expandingTildeInPath) } ?? url.deletingLastPathComponent().path
                let components = Calendar.current.dateComponents([.year, .month, .day], from: Date())
                emit(AutomationEvent(type: .fileCreated, payload: [
                    "path": .string(path),
                    "name": .string(url.lastPathComponent),
                    "folder": .string(folder.tildeAbbreviated()),
                    "year": .string(String(components.year ?? 0)),
                    "month": .string(String(format: "%02d", components.month ?? 0)),
                    "day": .string(String(format: "%02d", components.day ?? 0))
                ]))
            }
        }
        self.timer = timer
        timer.resume()
    }

    public func stop() {
        timer?.cancel()
        timer = nil
    }

    private func scan() -> Set<String> {
        var result = Set<String>()
        for folder in folders {
            let path = NSString(string: folder).expandingTildeInPath
            guard let entries = try? FileManager.default.contentsOfDirectory(atPath: path) else { continue }
            for entry in entries where !entry.hasPrefix(".") && !entry.hasSuffix(".download") && !entry.hasSuffix(".crdownload") {
                result.insert(URL(fileURLWithPath: path).appendingPathComponent(entry).path)
            }
        }
        return result
    }
}

public final class ScheduledTriggerObserver: TriggerObserver, @unchecked Sendable {
    private let interval: TimeInterval
    private var timer: (any DispatchSourceTimer)?
    private let queue = DispatchQueue(label: "flowlayer.schedule-observer")

    public init(interval: TimeInterval = 60) {
        self.interval = interval
    }

    public func start(_ emit: @escaping @Sendable (AutomationEvent) -> Void) {
        stop()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + interval, repeating: interval)
        timer.setEventHandler {
            let now = Date()
            let components = Calendar.current.dateComponents([.hour, .minute, .weekday], from: now)
            emit(AutomationEvent(type: .scheduled, payload: [
                "hour": .number(Double(components.hour ?? 0)),
                "minute": .number(Double(components.minute ?? 0)),
                "weekday": .number(Double(components.weekday ?? 0))
            ]))
        }
        self.timer = timer
        timer.resume()
    }

    public func stop() {
        timer?.cancel()
        timer = nil
    }
}

extension String {
    func tildeAbbreviated() -> String {
        let home = NSHomeDirectory()
        if hasPrefix(home) {
            return replacingOccurrences(of: home, with: "~")
        }
        return self
    }
}
