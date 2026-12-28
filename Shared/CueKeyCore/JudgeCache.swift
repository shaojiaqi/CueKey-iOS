import Foundation

public final class JudgeCache: @unchecked Sendable {
    public static let defaultTTLSeconds: TimeInterval = 5 * 60

    private struct Entry {
        let result: JudgeResult
        let storedAt: Date
    }

    private let ttlSeconds: TimeInterval
    private let nowProvider: () -> Date
    private let lock = NSLock()
    private var entries: [String: Entry] = [:]

    public init(
        ttlSeconds: TimeInterval = JudgeCache.defaultTTLSeconds,
        nowProvider: @escaping () -> Date = { Date() }
    ) {
        self.ttlSeconds = ttlSeconds
        self.nowProvider = nowProvider
    }

    public func buildKey(
        mode: AssistMode,
        contextText: String,
        personaFingerprint: String,
        trackKey: String
    ) -> String {
        let normalized = contextText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return "\(mode.rawValue)|\(trackKey)|\(personaFingerprint)|\(normalized)"
    }

    public func get(_ key: String) -> JudgeResult? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[key] else { return nil }
        if nowProvider().timeIntervalSince(entry.storedAt) > ttlSeconds {
            entries.removeValue(forKey: key)
            return nil
        }
        var copy = entry.result
        copy.fromCache = true
        return copy
    }

    public func put(_ key: String, result: JudgeResult) {
        lock.lock()
        defer { lock.unlock() }
        pruneExpiredLocked()
        var copy = result
        copy.fromCache = false
        entries[key] = Entry(result: copy, storedAt: nowProvider())
    }

    public func clear() {
        lock.lock()
        defer { lock.unlock() }
        entries.removeAll()
    }

    public func count() -> Int {
        lock.lock()
        defer { lock.unlock() }
        pruneExpiredLocked()
        return entries.count
    }

    private func pruneExpiredLocked() {
        let now = nowProvider()
        entries = entries.filter { now.timeIntervalSince($0.value.storedAt) <= ttlSeconds }
    }
}
