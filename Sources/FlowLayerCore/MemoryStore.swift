import Foundation

public protocol MemoryStoring: Sendable {
    func snapshot() async -> [String: RuleValue]
    func value(for key: String) async -> RuleValue?
    func set(_ value: RuleValue, for key: String) async
    func append(_ value: RuleValue, for key: String) async
    func increment(_ key: String, by amount: Double) async
}

public actor MemoryStore: MemoryStoring {
    private var values: [String: RuleValue]
    private let fileURL: URL?

    public init(initial: [String: RuleValue] = [:], fileURL: URL? = nil) {
        self.fileURL = fileURL
        if let fileURL,
           let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder.flowLayer.decode([String: RuleValue].self, from: data) {
            self.values = decoded.merging(initial) { persisted, _ in persisted }
        } else {
            self.values = initial
        }
    }

    public func snapshot() async -> [String: RuleValue] {
        values
    }

    public func value(for key: String) async -> RuleValue? {
        values[key]
    }

    public func set(_ value: RuleValue, for key: String) async {
        values[key] = value
        persist()
    }

    public func append(_ value: RuleValue, for key: String) async {
        var array: [RuleValue]
        if case .array(let existing)? = values[key] {
            array = existing
        } else if let existing = values[key] {
            array = [existing]
        } else {
            array = []
        }
        array.append(value)
        values[key] = .array(array)
        persist()
    }

    public func increment(_ key: String, by amount: Double = 1) async {
        let current = values[key]?.numberValue ?? 0
        values[key] = .number(current + amount)
        persist()
    }

    private func persist() {
        guard let fileURL else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder.flowLayer.encode(values) {
            try? data.write(to: fileURL, options: [.atomic])
        }
    }
}

