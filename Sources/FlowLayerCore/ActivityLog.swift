import Foundation

public struct ActivityEntry: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var timestamp: Date
    public var level: ActivityLevel
    public var ruleId: String?
    public var ruleName: String?
    public var message: String
    public var details: [String: RuleValue]

    public init(
        id: String = UUID().uuidString,
        timestamp: Date = Date(),
        level: ActivityLevel,
        ruleId: String? = nil,
        ruleName: String? = nil,
        message: String,
        details: [String: RuleValue] = [:]
    ) {
        self.id = id
        self.timestamp = timestamp
        self.level = level
        self.ruleId = ruleId
        self.ruleName = ruleName
        self.message = message
        self.details = details
    }
}

public enum ActivityLevel: String, Codable, Sendable {
    case debug
    case info
    case warning
    case error
}

public protocol ActivityLogging: Sendable {
    func append(_ entry: ActivityEntry) async
    func entries(limit: Int) async -> [ActivityEntry]
}

public actor ActivityLogStore: ActivityLogging {
    private var values: [ActivityEntry] = []
    private let maxEntries: Int
    private let fileURL: URL?

    public init(maxEntries: Int = 1000, fileURL: URL? = nil) {
        self.maxEntries = maxEntries
        self.fileURL = fileURL
        if let fileURL,
           let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder.flowLayer.decode([ActivityEntry].self, from: data) {
            values = decoded
        }
    }

    public func append(_ entry: ActivityEntry) async {
        values.append(entry)
        if values.count > maxEntries {
            values.removeFirst(values.count - maxEntries)
        }
        persist()
    }

    public func entries(limit: Int = 100) async -> [ActivityEntry] {
        Array(values.suffix(limit).reversed())
    }

    private func persist() {
        guard let fileURL else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder.flowLayer.encode(values) {
            try? data.write(to: fileURL, options: [.atomic])
        }
    }
}

