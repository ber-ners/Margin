//
//  AgentLimitOrchestrator.swift
//  Calendr
//
//  Handles rate-limit recovery policies for Margin's built-in AI assistant
//  (stop / wait-and-resume with exponential backoff / switch to fallback model),
//  persisting pending resume schedules across app restarts.
//  Public macOS APIs only.
//

import Foundation

enum AgentLimitMode: String, Codable, CaseIterable, Equatable, Sendable {
    case wait
    case switchFallback = "switch"
    case stop

    var displayTitle: String {
        switch self {
        case .wait: return Strings.AgentChat.limitModeWait
        case .switchFallback: return Strings.AgentChat.limitModeSwitch
        case .stop: return Strings.AgentChat.limitModeStop
        }
    }
}

struct AgentFallbackSpec: Equatable, Sendable {
    let provider: AgentProviderKind
    let model: String
    let effort: String

    var serialized: String {
        let base = "\(provider.rawValue):\(model)"
        return effort.isEmpty ? base : "\(base)|\(effort)"
    }

    /// Parses strings of form `"provider:model|effort"`, `"provider:model"`, or `"provider:"`.
    static func parse(_ raw: String) -> AgentFallbackSpec? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let colon = trimmed.firstIndex(of: ":") else { return nil }
        let providerStr = String(trimmed[..<colon]).lowercased()
        guard let provider = AgentProviderKind(rawValue: providerStr) else { return nil }
        let remainder = String(trimmed[trimmed.index(after: colon)...])
        if let pipe = remainder.lastIndex(of: "|") {
            let model = String(remainder[..<pipe])
            let effort = String(remainder[remainder.index(after: pipe)...])
            return AgentFallbackSpec(provider: provider, model: model, effort: effort)
        }
        return AgentFallbackSpec(provider: provider, model: remainder, effort: "")
    }
}

struct AgentLimitWaitRecord: Codable, Equatable, Sendable {
    let conversationID: String
    let hitAt: Date
    let dueAt: Date
    let retryDelaySeconds: TimeInterval
    let attemptCount: Int

    init(
        conversationID: String,
        hitAt: Date,
        dueAt: Date,
        retryDelaySeconds: TimeInterval,
        attemptCount: Int = 1
    ) {
        self.conversationID = conversationID
        self.hitAt = hitAt
        self.dueAt = dueAt
        self.retryDelaySeconds = retryDelaySeconds
        self.attemptCount = max(1, attemptCount)
    }

    private enum CodingKeys: String, CodingKey {
        case conversationID, hitAt, dueAt, retryDelaySeconds, attemptCount
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        conversationID = try c.decode(String.self, forKey: .conversationID)
        hitAt = try c.decode(Date.self, forKey: .hitAt)
        dueAt = try c.decode(Date.self, forKey: .dueAt)
        retryDelaySeconds = try c.decode(TimeInterval.self, forKey: .retryDelaySeconds)
        attemptCount = max(1, try c.decodeIfPresent(Int.self, forKey: .attemptCount) ?? 1)
    }
}

enum AgentLimitDecision: Equatable, Sendable {
    case stopped
    case switchTo(AgentFallbackSpec)
    case waitingUntil(Date)
}

@MainActor
final class AgentLimitOrchestrator {
    static let afterResetGraceSeconds: TimeInterval = 60
    static let initialUnknownRetrySeconds: TimeInterval = 30 * 60
    static let maxUnknownRetrySeconds: TimeInterval = 8 * 3600
    static let consecutiveHitWindowSeconds: TimeInterval = 10 * 60
    static let maxConsecutiveAutoRetries: Int = 4
    private static let maxRecordAgeSeconds: TimeInterval = 7 * 86_400
    private static let maxTimerDelaySeconds: TimeInterval = 30 * 86_400

    private static let permanentBillingRegex = try? NSRegularExpression(
        pattern: #"out of credits|credit balance|insufficient[_ ]?credits|credits? (?:exhausted|insufficient)|payment required|billing (?:limit|disabled|required|issue)|spend(?:ing)? (?:limit|cap)|余额不足|额度不足|请充值|欠费"#,
        options: [.caseInsensitive]
    )

    private final class TimerBox: @unchecked Sendable {
        private let lock = NSLock()
        private var tasks: [String: Task<Void, Never>] = [:]

        func set(_ id: String, task: Task<Void, Never>) {
            let previous = lock.withLock { () -> Task<Void, Never>? in
                let old = tasks[id]
                tasks[id] = task
                return old
            }
            previous?.cancel()
        }

        func remove(_ id: String, cancel: Bool) {
            let old = lock.withLock { tasks.removeValue(forKey: id) }
            if cancel { old?.cancel() }
        }

        func cancelAll() {
            let all = lock.withLock { () -> [Task<Void, Never>] in
                let values = Array(tasks.values)
                tasks.removeAll()
                return values
            }
            for task in all { task.cancel() }
        }
    }

    private let fileURL: URL
    private let fileManager: FileManager
    private let timerBox = TimerBox()
    private var records: [String: AgentLimitWaitRecord] = [:]
    /// Preserves the most recently fired record per conversation so immediate consecutive
    /// rate-limit hits still escalate exponential backoff until a turn succeeds.
    private var lastExpiredRecords: [String: AgentLimitWaitRecord] = [:]
    /// Tracks already-attempted normalized `(provider, model)` keys per conversation during a
    /// fallback chain to prevent infinite ping-pong loops when multiple providers are rate-limited.
    private var triedFallbacks: [String: Set<String>] = [:]
    /// Caps consecutive auto-recovery attempts per conversation until a turn succeeds or user resets.
    private var consecutiveAttempts: [String: Int] = [:]

    var onResumeDue: ((String) -> Void)?

    init(
        fileURL: URL = BuildConfig.dataRootURL
            .appendingPathComponent("agent-chat", isDirectory: true)
            .appendingPathComponent("limit-waits.json"),
        fileManager: FileManager = .default
    ) {
        self.fileURL = fileURL
        self.fileManager = fileManager
        loadFromDisk()
    }

    deinit {
        timerBox.cancelAll()
    }

    func activeWait(for conversationID: String) -> AgentLimitWaitRecord? {
        records[conversationID]
    }

    static func isPermanentBillingOrCreditExhaustion(_ rawError: String) -> Bool {
        guard let regex = permanentBillingRegex else { return false }
        let range = NSRange(rawError.startIndex..<rawError.endIndex, in: rawError)
        return regex.firstMatch(in: rawError, range: range) != nil
    }

    static func normalizedFallbackKey(provider: AgentProviderKind, model: String) -> String {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return "\(provider.rawValue):\(trimmed)"
    }

    func restorePendingTimers(now: Date = Date()) {
        let cutoff = now.addingTimeInterval(-Self.maxRecordAgeSeconds)
        var changed = false
        for (id, rec) in records {
            if rec.hitAt < cutoff {
                records.removeValue(forKey: id)
                changed = true
                continue
            }
            consecutiveAttempts[id] = max(consecutiveAttempts[id, default: 0], rec.attemptCount)
            if rec.dueAt > now {
                armTimer(for: rec, now: now)
            } else {
                // Past due while app was closed — fire after brief settle delay if still recent (< 30m overdue).
                if now.timeIntervalSince(rec.dueAt) <= 1800 {
                    armTimer(for: AgentLimitWaitRecord(
                        conversationID: rec.conversationID,
                        hitAt: rec.hitAt,
                        dueAt: now.addingTimeInterval(5),
                        retryDelaySeconds: rec.retryDelaySeconds,
                        attemptCount: rec.attemptCount
                    ), now: now)
                } else {
                    records.removeValue(forKey: id)
                    changed = true
                }
            }
        }
        if changed { saveToDisk() }
    }

    func recordTurnSuccess(for conversationID: String) {
        lastExpiredRecords.removeValue(forKey: conversationID)
        triedFallbacks.removeValue(forKey: conversationID)
        consecutiveAttempts.removeValue(forKey: conversationID)
    }

    func reconcileAfterWake(now: Date = Date()) {
        restorePendingTimers(now: now)
    }

    func handleRateLimit(
        conversationID: String,
        currentProvider: AgentProviderKind,
        currentModel: String,
        resetAt: Date?,
        mode: AgentLimitMode,
        fallbacks: [String],
        discoveredCLIs: [DiscoveredAgentCLI],
        quotaService: AgentQuotaService,
        rawError: String? = nil,
        now: Date = Date()
    ) async -> AgentLimitDecision {
        switch mode {
        case .stop:
            clearWait(for: conversationID)
            return .stopped

        case .switchFallback:
            let priorAttempts = consecutiveAttempts[conversationID, default: 0]
            guard priorAttempts < Self.maxConsecutiveAutoRetries else {
                clearWait(for: conversationID, resetAttempts: false)
                return .stopped
            }

            let isPermanentExhaustion = rawError.map(Self.isPermanentBillingOrCreditExhaustion) ?? false
            let currentKey = Self.normalizedFallbackKey(provider: currentProvider, model: currentModel)
            let providerDefaultKey = Self.normalizedFallbackKey(provider: currentProvider, model: "")
            var visited = triedFallbacks[conversationID] ?? []
            visited.insert(currentKey)
            // Mark the provider's unspecified default key too so switching between "claude:opus"
            // and "claude:" (empty/default model on the same provider) can never ping-pong.
            visited.insert(providerDefaultKey)

            let specs = fallbacks.compactMap(AgentFallbackSpec.parse)
            for spec in specs {
                if isPermanentExhaustion && spec.provider == currentProvider {
                    continue
                }
                let candidateKey = Self.normalizedFallbackKey(provider: spec.provider, model: spec.model)
                if candidateKey == currentKey || visited.contains(candidateKey) {
                    continue
                }
                guard let cli = discoveredCLIs.first(where: { $0.kind == spec.provider }) else {
                    continue
                }
                let available = await quotaService.hasRemainingQuota(
                    provider: spec.provider,
                    model: spec.model,
                    executablePath: cli.executablePath
                )
                if available {
                    visited.insert(candidateKey)
                    triedFallbacks[conversationID] = visited
                    consecutiveAttempts[conversationID] = priorAttempts + 1
                    clearWait(for: conversationID, resetAttempts: false)
                    return .switchTo(spec)
                }
            }

            // Preserve visited fallbacks even when degrading to wait so resuming later
            // cannot ping-pong back through already rate-limited providers/models.
            triedFallbacks[conversationID] = visited
            if isPermanentExhaustion {
                clearWait(for: conversationID, resetAttempts: false)
                return .stopped
            }
            return scheduleWait(conversationID: conversationID, resetAt: resetAt, now: now)

        case .wait:
            if let rawError, Self.isPermanentBillingOrCreditExhaustion(rawError) {
                clearWait(for: conversationID, resetAttempts: false)
                return .stopped
            }
            let priorAttempts = consecutiveAttempts[conversationID, default: 0]
            guard priorAttempts < Self.maxConsecutiveAutoRetries else {
                clearWait(for: conversationID, resetAttempts: false)
                return .stopped
            }
            return scheduleWait(conversationID: conversationID, resetAt: resetAt, now: now)
        }
    }

    func clearWait(for conversationID: String, resetAttempts: Bool = true) {
        timerBox.remove(conversationID, cancel: true)
        lastExpiredRecords.removeValue(forKey: conversationID)
        if resetAttempts {
            consecutiveAttempts.removeValue(forKey: conversationID)
            triedFallbacks.removeValue(forKey: conversationID)
        }
        if records.removeValue(forKey: conversationID) != nil {
            saveToDisk()
        }
    }

    func stopAll() {
        timerBox.cancelAll()
    }

    // MARK: - Pure Wait Schedule Calculation

    static func computeNextWait(
        resetAt: Date?,
        previous: AgentLimitWaitRecord?,
        now: Date = Date()
    ) -> (dueAt: Date, retryDelaySeconds: TimeInterval) {
        if let resetAt, resetAt > now {
            return (resetAt.addingTimeInterval(afterResetGraceSeconds), 0)
        }
        // Keep previous known future reset timestamp if it hasn't arrived yet.
        if let prev = previous, prev.retryDelaySeconds == 0, prev.dueAt > now {
            return (prev.dueAt, 0)
        }
        let nextDelay: TimeInterval
        if let prev = previous,
           prev.retryDelaySeconds > 0,
           now.timeIntervalSince(prev.dueAt) <= consecutiveHitWindowSeconds {
            nextDelay = min(maxUnknownRetrySeconds, prev.retryDelaySeconds * 2)
        } else {
            nextDelay = initialUnknownRetrySeconds
        }
        return (now.addingTimeInterval(nextDelay), nextDelay)
    }

    // MARK: - Internal Scheduling & Persistence

    private func scheduleWait(conversationID: String, resetAt: Date?, now: Date) -> AgentLimitDecision {
        let nextAttempt = consecutiveAttempts[conversationID, default: 0] + 1
        consecutiveAttempts[conversationID] = nextAttempt
        let previous = records[conversationID] ?? lastExpiredRecords[conversationID]
        let computed = Self.computeNextWait(resetAt: resetAt, previous: previous, now: now)
        let record = AgentLimitWaitRecord(
            conversationID: conversationID,
            hitAt: now,
            dueAt: computed.dueAt,
            retryDelaySeconds: computed.retryDelaySeconds,
            attemptCount: nextAttempt
        )
        records[conversationID] = record
        lastExpiredRecords.removeValue(forKey: conversationID)
        saveToDisk()
        armTimer(for: record, now: now)
        return .waitingUntil(record.dueAt)
    }

    private func armTimer(for record: AgentLimitWaitRecord, now: Date) {
        let clampedDelay = min(Self.maxTimerDelaySeconds, max(1.0, record.dueAt.timeIntervalSince(now)))
        let convID = record.conversationID
        let task = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(clampedDelay * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.timerBox.remove(convID, cancel: false)
            if let expired = self.records.removeValue(forKey: convID) {
                self.lastExpiredRecords[convID] = expired
            }
            self.saveToDisk()
            self.onResumeDue?(convID)
        }
        timerBox.set(convID, task: task)
    }

    private func loadFromDisk() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String: AgentLimitWaitRecord].self, from: data) else {
            return
        }
        records = decoded
        for (id, rec) in decoded {
            consecutiveAttempts[id] = max(consecutiveAttempts[id, default: 0], rec.attemptCount)
        }
    }

    private func saveToDisk() {
        let dir = fileURL.deletingLastPathComponent()
        try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(records) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
