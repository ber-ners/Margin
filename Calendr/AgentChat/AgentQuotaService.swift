//
//  AgentQuotaService.swift
//  Calendr
//
//  TTL-cached, deduplicated local CLI usage monitor for Claude, Codex, and
//  Antigravity. Reuses the user's already-signed-in CLIs without touching
//  tokens, preserves stale data on transient failures, retries Codex once on
//  auto-refreshing expired tokens, and scans Antigravity 24h QUOTA_EXHAUSTED logs.
//  Public macOS APIs only.
//

import Foundation

actor AgentQuotaService {
    typealias ProbeHandler = @Sendable (_ provider: AgentProviderKind, _ executablePath: String, _ force: Bool) async -> AgentProviderQuota?

    private struct CacheEntry {
        let quota: AgentProviderQuota
        let fetchedAt: Date
    }

    private struct NegativeCacheEntry {
        let consecutiveFailures: Int
        let retryAfter: Date
    }

    private static let initialNegativeBackoffSeconds: TimeInterval = 45
    private static let maxNegativeBackoffSeconds: TimeInterval = 600

    private let ttl: TimeInterval
    private let probeHandler: ProbeHandler
    private var cache: [AgentProviderKind: CacheEntry] = [:]
    private var negativeCache: [AgentProviderKind: NegativeCacheEntry] = [:]
    private var inFlight: [AgentProviderKind: Task<AgentProviderQuota?, Never>] = [:]

    init(
        ttl: TimeInterval = 180,
        probeHandler: @escaping ProbeHandler = { provider, executablePath, force in
            await AgentQuotaService.probeProvider(provider, executablePath: executablePath, force: force)
        }
    ) {
        self.ttl = ttl
        self.probeHandler = probeHandler
    }

    func invalidate(provider: AgentProviderKind? = nil) {
        if let provider {
            cache.removeValue(forKey: provider)
            negativeCache.removeValue(forKey: provider)
        } else {
            cache.removeAll()
            negativeCache.removeAll()
        }
    }

    func quota(
        for provider: AgentProviderKind,
        executablePath: String,
        force: Bool = false,
        now: Date = Date()
    ) async -> AgentProviderQuota? {
        if !force, let entry = cache[provider] {
            let expiredByTTL = now.timeIntervalSince(entry.fetchedAt) >= ttl
            let expiredByReset = Self.hasOverdueWindow(entry.quota, fetchedAt: entry.fetchedAt, now: now)
            if !expiredByTTL && !expiredByReset {
                return entry.quota
            }
        }

        if !force, let failure = negativeCache[provider], now < failure.retryAfter {
            return cache[provider]?.quota
        }

        if force {
            negativeCache.removeValue(forKey: provider)
        }

        if let existingTask = inFlight[provider] {
            return await existingTask.value
        }

        let previous = cache[provider]?.quota
        let probe = self.probeHandler
        let task = Task<AgentProviderQuota?, Never> {
            await probe(provider, executablePath, force)
        }
        inFlight[provider] = task
        let fetched = await task.value
        inFlight[provider] = nil

        if let fetched {
            negativeCache.removeValue(forKey: provider)
            cache[provider] = CacheEntry(quota: fetched, fetchedAt: now)
            return fetched
        }
        // Negative-cache backoff so failed CLI probes do not spawn probe storms on every panel focus.
        let failures = (negativeCache[provider]?.consecutiveFailures ?? 0) + 1
        let backoff = min(
            Self.maxNegativeBackoffSeconds,
            Self.initialNegativeBackoffSeconds * pow(2.0, Double(failures - 1))
        )
        negativeCache[provider] = NegativeCacheEntry(
            consecutiveFailures: failures,
            retryAfter: now.addingTimeInterval(backoff)
        )
        // Preserve previous snapshot on transient failure instead of flashing empty UI.
        return previous
    }

    func hasRemainingQuota(
        provider: AgentProviderKind,
        model: String,
        executablePath: String
    ) async -> Bool {
        guard let q = await quota(for: provider, executablePath: executablePath, force: false) else {
            // If quota cannot be read, assume available rather than blocking fallback unnecessarily.
            return true
        }
        if q.authNeeded { return false }
        let wins = q.windows(forModel: model)
        guard !wins.isEmpty else { return true }
        return !wins.contains { $0.leftPercent <= 0 }
    }

    // MARK: - Overdue Reset Detection & Log Scanning

    static func hasOverdueWindow(_ quota: AgentProviderQuota, fetchedAt: Date, now: Date) -> Bool {
        let allWindows = quota.windows + quota.byModelGroup.values.flatMap { $0 }
        return allWindows.contains { win in
            guard let resetAt = win.resetAt else { return false }
            return resetAt > fetchedAt && resetAt <= now
        }
    }

    /// Scans recent Antigravity logs (last 24h) for 429 `QUOTA_EXHAUSTED` entries and returns
    /// the latest reset timestamp per model name.
    static func scanAntigravityExhaustedLogs(
        logDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/antigravity-cli/log", isDirectory: true),
        now: Date = Date(),
        fileManager: FileManager = .default
    ) -> [String: Date] {
        guard let files = try? fileManager.contentsOfDirectory(atPath: logDirectory.path) else {
            return [:]
        }
        var latestByModel: [String: Date] = [:]
        for name in files where name.hasSuffix(".log") {
            let url = logDirectory.appendingPathComponent(name)
            guard let attrs = try? fileManager.attributesOfItem(atPath: url.path),
                  let mtime = attrs[.modificationDate] as? Date,
                  now.timeIntervalSince(mtime) <= 86_400 else { continue }
            guard let tail = readTailString(url: url, maxBytes: 512 * 1024),
                  tail.contains("QUOTA_EXHAUSTED") else { continue }
            for (model, resetDate) in parseAntigravityExhaustedText(tail) {
                if let prev = latestByModel[model] {
                    if resetDate > prev { latestByModel[model] = resetDate }
                } else {
                    latestByModel[model] = resetDate
                }
            }
        }
        return latestByModel
    }

    static func parseAntigravityExhaustedText(_ text: String) -> [String: Date] {
        guard let regex = try? NSRegularExpression(
            pattern: #""model"\s*:\s*"([^"]+)"[\s\S]{0,400}?"quotaResetTimeStamp"\s*:\s*"([^"]+)""#
        ) else { return [:] }
        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoBasic = ISO8601DateFormatter()

        var out: [String: Date] = [:]
        let fullRange = NSRange(text.startIndex..<text.endIndex, in: text)
        for match in regex.matches(in: text, range: fullRange) {
            guard let modelRange = Range(match.range(at: 1), in: text),
                  let dateRange = Range(match.range(at: 2), in: text) else { continue }
            let model = String(text[modelRange])
            let rawDate = String(text[dateRange])
            guard let resetDate = isoFrac.date(from: rawDate) ?? isoBasic.date(from: rawDate) else { continue }
            if let prev = out[model] {
                if resetDate > prev { out[model] = resetDate }
            } else {
                out[model] = resetDate
            }
        }
        return out
    }

    private static func readTailString(url: URL, maxBytes: Int) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let endOffset = try? handle.seekToEnd(), endOffset > 0 else { return nil }
        let start = endOffset > UInt64(maxBytes) ? endOffset - UInt64(maxBytes) : 0
        try? handle.seek(toOffset: start)
        guard let data = try? handle.readToEnd() else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - Provider Probes

    private static func probeProvider(_ provider: AgentProviderKind, executablePath: String, force: Bool = false) async -> AgentProviderQuota? {
        if provider == .codex {
            return await fetchCodexWithRefreshRetry(executablePath: executablePath)
        }
        return await AgentQuotaQuickProbe.fetch(for: provider, executablePath: executablePath, force: force)
    }

    /// Codex auto-refreshes expired OAuth tokens on startup; wait briefly and retry once
    /// before treating a 401/expired response as logged-out.
    private static func fetchCodexWithRefreshRetry(executablePath: String) async -> AgentProviderQuota? {
        let path = await ShellPathResolver.shared.resolvedPATH()
        let env = AgentEnvironmentBuilder.build(resolvedPATH: path)
        let client = JsonRpcClient(includeJsonRpcField: false)
        do {
            try await client.start(
                executablePath: executablePath,
                arguments: ["app-server"],
                workingDirectory: FileManager.default.temporaryDirectory.path,
                environment: env
            )
            _ = try await callWithTimeout(seconds: 10, onTimeout: { await client.close() }) {
                try await client.call(method: "initialize", params: [
                    "clientInfo": .object([
                        "name": .string("margin"),
                        "title": .string("Margin"),
                        "version": .string(BuildConfig.shortVersion)
                    ])
                ])
            }
            await client.notify(method: "initialized")

            let readLimits: @Sendable () async throws -> JSONValue = {
                try await callWithTimeout(seconds: 10, onTimeout: { await client.close() }) {
                    try await client.call(method: "account/rateLimits/read", params: [:])
                }
            }

            let response: JSONValue
            do {
                response = try await readLimits()
            } catch {
                let lower = error.localizedDescription.lowercased()
                if lower.contains("token_expired") || lower.contains("expired") || lower.contains("401") {
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    response = try await readLimits()
                } else {
                    throw error
                }
            }
            await client.close()
            if let limits = response["rateLimits"]?.objectValue {
                let windows = AgentQuotaMath.parseCodexRateLimits(limits)
                return AgentProviderQuota(windows: windows, byModelGroup: [:], authNeeded: false, updatedAt: Date())
            }
            return nil
        } catch {
            await client.close()
            let lower = error.localizedDescription.lowercased()
            if lower.contains("401") || lower.contains("unauth") || lower.contains("login") || lower.contains("expired") {
                return AgentProviderQuota(windows: [], byModelGroup: [:], authNeeded: true, updatedAt: Date())
            }
            return nil
        }
    }

    private static func callWithTimeout<T: Sendable>(
        seconds: TimeInterval,
        onTimeout: (@Sendable () async -> Void)? = nil,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(max(0.1, seconds) * 1_000_000_000))
                if let onTimeout {
                    await onTimeout()
                }
                throw PosixProcessError.spawnFailed("quota", ETIMEDOUT)
            }
            let first = try await group.next()!
            group.cancelAll()
            return first
        }
    }
}
