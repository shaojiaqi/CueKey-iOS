import Foundation

public final class JudgeCache: @unchecked Sendable {
    public static let defaultTTLSeconds: TimeInterval = 5 * 60
    public static let defaultMaxEntries: Int = 16

    private struct Entry {
        let result: JudgeResult
        let storedAt: Date
        var lastAccessedAt: Date
    }

    private let ttlSeconds: TimeInterval
    private let maxEntries: Int
    private let nowProvider: () -> Date
    private let lock = NSLock()
    private var entries: [String: Entry] = [:]

    public init(
        ttlSeconds: TimeInterval = JudgeCache.defaultTTLSeconds,
        maxEntries: Int = JudgeCache.defaultMaxEntries,
        nowProvider: @escaping () -> Date = { Date() }
    ) {
        self.ttlSeconds = ttlSeconds
        self.maxEntries = max(1, maxEntries)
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
        guard var entry = entries[key] else { return nil }
        let now = nowProvider()
        if now.timeIntervalSince(entry.storedAt) > ttlSeconds {
            entries.removeValue(forKey: key)
            return nil
        }
        entry.lastAccessedAt = now
        entries[key] = entry
        var copy = entry.result
        copy.fromCache = true
        return copy
    }

    public func put(_ key: String, result: JudgeResult) {
        lock.lock()
        defer { lock.unlock() }
        pruneExpiredLocked()
        let now = nowProvider()
        var copy = result
        copy.fromCache = false
        entries[key] = Entry(result: copy, storedAt: now, lastAccessedAt: now)
        evictOverflowLocked()
    }

    public func clear() {
        lock.lock()
        defer { lock.unlock() }
        entries.removeAll(keepingCapacity: false)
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

    private func evictOverflowLocked() {
        guard entries.count > maxEntries else { return }
        let overflow = entries.count - maxEntries
        let oldestKeys = entries
            .sorted { $0.value.lastAccessedAt < $1.value.lastAccessedAt }
            .prefix(overflow)
            .map(\.key)
        for key in oldestKeys {
            entries.removeValue(forKey: key)
        }
    }
}
