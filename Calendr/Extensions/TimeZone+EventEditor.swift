//
//  TimeZone+EventEditor.swift
//  Calendr
//
//  Created by Paker on 14/06/2026.
//

import Foundation

struct TimeZoneOption: Equatable, Identifiable, Sendable {
    let identifier: String
    let displayName: String

    var id: String { identifier }
}

struct TimeZoneOptionsSnapshot: Equatable, Sendable {
    let cacheID: UInt64
    let options: [TimeZoneOption]

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.cacheID == rhs.cacheID
    }
}

private final class TimeZoneOptionsCache: @unchecked Sendable {
    static let shared = TimeZoneOptionsCache()

    private let lock = NSLock()
    private var nextCacheID: UInt64 = 1
    private var entries: [Int64: TimeZoneOptionsSnapshot] = [:]
    private var insertionOrder: [Int64] = []
    private let maxEntries = 4

    func snapshot(for date: Date) -> TimeZoneOptionsSnapshot {
        // DST transitions happen on 15/30/60-minute boundaries; bucketing by 15 minutes
        // keeps offsets accurate while avoiding O(443 log 443) sorting on every keystroke.
        let bucket = Int64(floor(date.timeIntervalSince1970 / 900.0))
        lock.lock()
        if let hit = entries[bucket] {
            lock.unlock()
            return hit
        }
        lock.unlock()

        let computed = TimeZone.options(for: date).map {
            TimeZoneOption(identifier: $0.identifier, displayName: $0.displayName(for: date))
        }

        lock.lock()
        defer { lock.unlock() }
        if let hit = entries[bucket] {
            return hit
        }
        let snapshot = TimeZoneOptionsSnapshot(cacheID: nextCacheID, options: computed)
        nextCacheID &+= 1
        entries[bucket] = snapshot
        insertionOrder.append(bucket)
        if insertionOrder.count > maxEntries {
            let evicted = insertionOrder.removeFirst()
            entries.removeValue(forKey: evicted)
        }
        return snapshot
    }

    func reset() {
        lock.lock()
        entries.removeAll()
        insertionOrder.removeAll()
        lock.unlock()
    }
}

extension TimeZone {

    static func options(for date: Date) -> [TimeZone] {
        return TimeZone.knownTimeZoneIdentifiers
            .compactMap { identifier -> (TimeZone, Int)? in
                guard let tz = TimeZone(identifier: identifier) else { return nil }
                return (tz, tz.secondsFromGMT(for: date))
            }
            .sorted {
                if $0.1 != $1.1 { return $0.1 < $1.1 }
                return $0.0.identifier.localizedCaseInsensitiveCompare($1.0.identifier) == .orderedAscending
            }
            .map(\.0)
    }

    static func displayOptions(for date: Date = .now) -> [TimeZoneOption] {
        TimeZoneOptionsCache.shared.snapshot(for: date).options
    }

    static func cachedOptionsSnapshot(for date: Date = .now) -> TimeZoneOptionsSnapshot {
        TimeZoneOptionsCache.shared.snapshot(for: date)
    }

    static func resetOptionsCache() {
        TimeZoneOptionsCache.shared.reset()
    }

    func gmtDisplayString(for date: Date) -> String {
        let offsetInSeconds = secondsFromGMT(for: date)

        let totalMinutes = abs(offsetInSeconds) / 60
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        let sign = offsetInSeconds >= 0 ? "+" : "-"

        return String(format: "GMT%@%02d:%02d", sign, hours, minutes)
    }

    func displayName(for date: Date) -> String {
        "(\(gmtDisplayString(for: date))) \(identifier)"
    }
}
