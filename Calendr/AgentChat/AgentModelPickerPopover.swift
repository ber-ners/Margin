//
//  AgentModelPickerPopover.swift
//  Calendr
//
//  Native macOS 3-column model, reasoning effort, and live quota popover
//  (Agent | Model | Reasoning + 5h/Weekly quota rings & bars) replacing
//  cramped native Menu dropdowns.
//  Public macOS APIs only.
//

import AppKit
import Darwin
import SwiftUI

// MARK: - Quota Data Models & Math

struct AgentQuotaWindow: Equatable, Sendable, Identifiable {
    let id: String
    let key: String // "five", "week", "model"
    let label: String
    let leftPercent: Int
    let resetAt: Date?

    init(id: String? = nil, key: String, label: String, leftPercent: Int, resetAt: Date?) {
        self.id = id ?? "\(key)-\(label)"
        self.key = key
        self.label = label
        self.leftPercent = leftPercent
        self.resetAt = resetAt
    }
}

struct AgentProviderQuota: Equatable, Sendable {
    let windows: [AgentQuotaWindow]
    let byModelGroup: [String: [AgentQuotaWindow]]
    let authNeeded: Bool
    let updatedAt: Date

    func windows(forModel modelID: String) -> [AgentQuotaWindow] {
        guard !byModelGroup.isEmpty else { return windows }
        let sortedGroups = byModelGroup.sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
        let lower = modelID.lowercased()
        if !lower.isEmpty {
            if lower.contains("claude"),
               let match = sortedGroups.first(where: { $0.key.lowercased().contains("claude") }) {
                return match.value
            }
            if lower.contains("gpt") || lower.contains("codex"),
               let match = sortedGroups.first(where: {
                   let k = $0.key.lowercased()
                   return k.contains("gpt") || k.contains("openai")
               }) {
                return match.value
            }
        }
        let isGemini = lower.isEmpty || lower.hasPrefix("gemini") || lower.hasPrefix("nano-banana") || lower.contains("orchestrator")
        if let exact = sortedGroups.first(where: { isGemini ? $0.key.lowercased().contains("gemini") : !$0.key.lowercased().contains("gemini") }) {
            return exact.value
        }
        return sortedGroups.first?.value ?? windows
    }
}

enum AgentQuotaMath {
    static func windowDurationSeconds(for key: String) -> TimeInterval? {
        switch key {
        case "five": return 5 * 3600
        case "week", "model": return 7 * 86_400
        default: return nil
        }
    }

    /// Computes remaining quota percentage divided by remaining window time percentage.
    /// `>= 1.0` means burning slower than time elapses (healthy); `< 0.67` means burning fast.
    static func paceRatio(window: AgentQuotaWindow, now: Date = Date()) -> Double? {
        guard let resetAt = window.resetAt,
              let whole = windowDurationSeconds(for: window.key) else {
            return nil
        }
        let remaining = resetAt.timeIntervalSince(now)
        guard remaining > 0, remaining <= whole else { return nil }
        let timeLeftPercent = (remaining / whole) * 100.0
        guard timeLeftPercent > 0.01 else { return nil }
        return Double(max(0, min(100, window.leftPercent))) / timeLeftPercent
    }

    static func paceColor(window: AgentQuotaWindow, now: Date = Date()) -> Color {
        let left = max(0, min(100, window.leftPercent))
        if left <= 0 {
            return Color(nsColor: NSColor(srgbRed: 244 / 255, green: 101 / 255, blue: 114 / 255, alpha: 1))
        }
        let ratio = paceRatio(window: window, now: now) ?? (Double(left) / 60.0)
        if ratio >= 1.65 {
            return Color(nsColor: NSColor(srgbRed: 20 / 255, green: 224 / 255, blue: 150 / 255, alpha: 1))
        } else if ratio >= 0.95 {
            return Color(nsColor: NSColor(srgbRed: 78 / 255, green: 214 / 255, blue: 138 / 255, alpha: 1))
        } else if ratio >= 0.58 {
            return Color(nsColor: NSColor(srgbRed: 244 / 255, green: 176 / 255, blue: 92 / 255, alpha: 1))
        } else {
            return Color(nsColor: NSColor(srgbRed: 244 / 255, green: 101 / 255, blue: 114 / 255, alpha: 1))
        }
    }

    static func timeRemainingFraction(window: AgentQuotaWindow, now: Date = Date()) -> Double? {
        guard let resetAt = window.resetAt,
              let whole = windowDurationSeconds(for: window.key) else { return nil }
        let remaining = resetAt.timeIntervalSince(now)
        guard remaining > 0, remaining <= whole else { return nil }
        return max(0, min(1, remaining / whole))
    }

    static func shortResetCountdown(resetAt: Date, now: Date = Date()) -> String {
        let diff = resetAt.timeIntervalSince(now)
        guard diff > 0 else { return "" }
        let mins = Int(ceil(diff / 60.0))
        if mins < 60 {
            return "\(mins)m"
        }
        let hrs = mins / 60
        let remM = mins % 60
        if hrs < 24 {
            return remM > 0 ? "\(hrs)h \(remM)m" : "\(hrs)h"
        }
        let days = hrs / 24
        let remH = hrs % 24
        return remH > 0 ? "\(days)d \(remH)h" : "\(days)d"
    }

    static func parseClaudeUsage(_ text: String, now: Date = Date()) -> [AgentQuotaWindow] {
        guard let regex = try? NSRegularExpression(
            pattern: #"^\s*Current (session|week)(?:\s*\(([^)]+)\))?:\s*(\d+(?:\.\d+)?)% used"#,
            options: [.caseInsensitive]
        ) else { return [] }
        var out: [AgentQuotaWindow] = []
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            let range = NSRange(line.startIndex..<line.endIndex, in: line)
            guard let m = regex.firstMatch(in: line, range: range),
                  let kindRange = Range(m.range(at: 1), in: line),
                  let pctRange = Range(m.range(at: 3), in: line),
                  let used = Double(line[pctRange]) else { continue }
            let left = max(0, min(100, Int((100.0 - used).rounded())))
            let kindWord = line[kindRange].lowercased()
            let scope: String? = m.range(at: 2).location != NSNotFound
                ? Range(m.range(at: 2), in: line).map { String(line[$0]).trimmingCharacters(in: .whitespaces) }
                : nil
            if kindWord == "session" {
                out.append(AgentQuotaWindow(key: "five", label: Strings.AgentChat.quotaFiveHour, leftPercent: left, resetAt: nil))
            } else if scope == nil || scope?.lowercased() == "all models" {
                out.append(AgentQuotaWindow(key: "week", label: Strings.AgentChat.quotaWeekly, leftPercent: left, resetAt: nil))
            } else if let scope {
                out.append(AgentQuotaWindow(key: "model", label: scope, leftPercent: left, resetAt: nil))
            }
        }
        return makeUniqueWindows(out)
    }

    static func parseAntigravityUsage(_ text: String) -> [String: [AgentQuotaWindow]] {
        var groups: [String: [AgentQuotaWindow]] = [:]
        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoBasic = ISO8601DateFormatter()

        for rawLine in text.split(whereSeparator: \.isNewline) {
            let cols = rawLine.split(separator: "\t").map { $0.trimmingCharacters(in: .whitespaces) }
            guard cols.count >= 3 else { continue }
            let group = cols[0]
            let labelRaw = cols[1].lowercased()
            let pctRaw = cols[2]
            guard pctRaw.hasSuffix("%"),
                  let val = Double(pctRaw.dropLast()) else { continue }
            let key: String
            let label: String
            if labelRaw.contains("five") || labelRaw.contains("5") {
                key = "five"
                label = Strings.AgentChat.quotaFiveHour
            } else if labelRaw.contains("week") {
                key = "week"
                label = Strings.AgentChat.quotaWeekly
            } else {
                continue
            }
            let resetAt: Date? = cols.count >= 4 ? (isoFrac.date(from: cols[3]) ?? isoBasic.date(from: cols[3])) : nil
            let win = AgentQuotaWindow(
                key: key,
                label: label,
                leftPercent: max(0, min(100, Int(val.rounded()))),
                resetAt: resetAt
            )
            groups[group, default: []].append(win)
        }
        return groups.mapValues { makeUniqueWindows($0) }
    }

    static func parseCodexRateLimits(_ rateLimits: [String: JSONValue]) -> [AgentQuotaWindow] {
        var out: [AgentQuotaWindow] = []
        for field in ["primary", "secondary"] {
            guard let obj = rateLimits[field]?.objectValue,
                  let used = obj["usedPercent"]?.doubleValue else { continue }
            let mins = obj["windowDurationMins"]?.doubleValue ?? 0
            let isFive = mins > 0 && mins <= 24 * 60
            let key = isFive ? "five" : "week"
            let label = isFive ? Strings.AgentChat.quotaFiveHour : Strings.AgentChat.quotaWeekly
            let resetAt: Date? = (obj["resetsAt"]?.doubleValue).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
            out.append(AgentQuotaWindow(
                key: key,
                label: label,
                leftPercent: max(0, min(100, Int((100.0 - used).rounded()))),
                resetAt: resetAt
            ))
        }
        return makeUniqueWindows(out)
    }

    /// Guarantees every `AgentQuotaWindow.id` in a list is unique so SwiftUI `ForEach`
    /// never collides on duplicate buckets, missing durations, or repeated CLI lines.
    private static func makeUniqueWindows(_ windows: [AgentQuotaWindow]) -> [AgentQuotaWindow] {
        var counts: [String: Int] = [:]
        return windows.map { win in
            let base = win.id
            let occurrence = counts[base, default: 0]
            counts[base] = occurrence + 1
            guard occurrence > 0 else { return win }
            return AgentQuotaWindow(
                id: "\(base)#\(occurrence)",
                key: win.key,
                label: win.label,
                leftPercent: win.leftPercent,
                resetAt: win.resetAt
            )
        }
    }
}

/// Lightweight local CLI quota fetcher (reads only from the user's already-authenticated CLI,
/// never touching tokens or credentials directly).
enum AgentQuotaQuickProbe {
    static func fetch(for provider: AgentProviderKind, executablePath: String, force: Bool = false) async -> AgentProviderQuota? {
        let path = await ShellPathResolver.shared.resolvedPATH()
        let env = AgentEnvironmentBuilder.build(resolvedPATH: path)

        switch provider {
        case .codex:
            return await fetchCodex(executablePath: executablePath, env: env)
        case .antigravity:
            guard AgentCLIDiscovery.isAntigravityLoggedIn() else {
                return AgentProviderQuota(windows: [], byModelGroup: [:], authNeeded: true, updatedAt: Date())
            }
            return await fetchAntigravity(executablePath: executablePath, env: env)
        case .claude:
            return await fetchClaude(executablePath: executablePath, env: env)
        case .codebuddy:
            return await fetchCodeBuddy(executablePath: executablePath, path: path, force: force)
        }
    }

    private static func fetchCodex(executablePath: String, env: [String: String]) async -> AgentProviderQuota? {
        let client = JsonRpcClient(includeJsonRpcField: false)
        do {
            try await client.start(
                executablePath: executablePath,
                arguments: ["app-server"],
                workingDirectory: FileManager.default.temporaryDirectory.path,
                environment: env
            )
            _ = try await withTimeout(seconds: 10, onTimeout: { await client.close() }) {
                try await client.call(method: "initialize", params: [
                    "clientInfo": .object([
                        "name": .string("margin"),
                        "title": .string("Margin"),
                        "version": .string(BuildConfig.shortVersion)
                    ])
                ])
            }
            await client.notify(method: "initialized")
            let res = try await withTimeout(seconds: 10, onTimeout: { await client.close() }) {
                try await client.call(method: "account/rateLimits/read", params: [:])
            }
            await client.close()
            if let limits = res["rateLimits"]?.objectValue {
                let windows = AgentQuotaMath.parseCodexRateLimits(limits)
                return AgentProviderQuota(windows: windows, byModelGroup: [:], authNeeded: false, updatedAt: Date())
            }
            return nil
        } catch {
            await client.close()
            let msg = error.localizedDescription.lowercased()
            if msg.contains("401") || msg.contains("unauth") || msg.contains("login") || msg.contains("expired") {
                return AgentProviderQuota(windows: [], byModelGroup: [:], authNeeded: true, updatedAt: Date())
            }
            return nil
        }
    }

    private static func fetchAntigravity(executablePath: String, env: [String: String]) async -> AgentProviderQuota? {
        let now = Date()
        let rawOutput = await runQuickCommand(
            executablePath: executablePath,
            arguments: ["-p", "/usage"],
            env: env,
            timeoutSeconds: 20
        )
        var groups = rawOutput.map { AgentQuotaMath.parseAntigravityUsage(stripANSI($0)) } ?? [:]
        // Merge recent 24h QUOTA_EXHAUSTED log resets for active lockouts.
        let exhausted = AgentQuotaService.scanAntigravityExhaustedLogs(now: now)
        for (model, resetAt) in exhausted where resetAt > now {
            let groupKey = model.lowercased().contains("claude") ? "Claude" : "Gemini"
            if groups[groupKey] == nil || groups[groupKey]?.isEmpty == true {
                groups[groupKey] = [
                    AgentQuotaWindow(key: "five", label: "5h", leftPercent: 0, resetAt: resetAt)
                ]
            }
        }
        guard !groups.isEmpty else { return nil }
        let sortedGroups = groups.sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
        let primary = sortedGroups.first(where: { $0.key.lowercased().contains("gemini") })?.value
            ?? sortedGroups.first?.value
            ?? []
        return AgentProviderQuota(windows: primary, byModelGroup: groups, authNeeded: false, updatedAt: now)
    }

    private static func fetchClaude(executablePath: String, env: [String: String]) async -> AgentProviderQuota? {
        guard let output = await runQuickCommand(
            executablePath: executablePath,
            arguments: ["-p", "/usage", "--strict-mcp-config"],
            env: env,
            timeoutSeconds: 18
        ) else { return nil }
        let cleaned = stripANSI(output)
        let windows = AgentQuotaMath.parseClaudeUsage(cleaned)
        let authNeeded = windows.isEmpty && (cleaned.lowercased().contains("login") || cleaned.lowercased().contains("unauth"))
        return AgentProviderQuota(windows: windows, byModelGroup: [:], authNeeded: authNeeded, updatedAt: Date())
    }

    private static func fetchCodeBuddy(executablePath: String, path: String, force: Bool) async -> AgentProviderQuota? {
        let status = await AgentCLIDiscovery.probeCodeBuddyStatus(
            executablePath: executablePath,
            path: path,
            forceRefresh: force
        )
        switch status {
        case .ready:
            return AgentProviderQuota(windows: [], byModelGroup: [:], authNeeded: false, updatedAt: Date())
        case .authRequired:
            return AgentProviderQuota(windows: [], byModelGroup: [:], authNeeded: true, updatedAt: Date())
        case .failed:
            return nil
        }
    }

    private static func stripANSI(_ text: String) -> String {
        text.replacingOccurrences(of: #"\u{001B}\[[0-9;]*[A-Za-z]"#, with: "", options: .regularExpression)
    }

    static func runQuickCommand(
        executablePath: String,
        arguments: [String],
        env: [String: String],
        timeoutSeconds: TimeInterval,
        maxOutputBytes: Int = 1_048_576
    ) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let output = runQuickCommandSync(
                    executablePath: executablePath,
                    arguments: arguments,
                    env: env,
                    timeoutSeconds: timeoutSeconds,
                    maxOutputBytes: maxOutputBytes
                )
                continuation.resume(returning: output)
            }
        }
    }

    /// Spawns the probe in its own POSIX process group (`POSIX_SPAWN_SETPGROUP`), kills the
    /// entire group `-pid` on timeout so grandchildren never hold pipe FDs open, caps captured
    /// stdout/stderr bytes, and closes the read FD strictly inside the reader's `defer`.
    private static func runQuickCommandSync(
        executablePath: String,
        arguments: [String],
        env: [String: String],
        timeoutSeconds: TimeInterval,
        maxOutputBytes: Int
    ) -> String? {
        var outPipe: [Int32] = [-1, -1]
        guard Darwin.pipe(&outPipe) == 0 else { return nil }
        _ = fcntl(outPipe[0], F_SETFD, FD_CLOEXEC)
        _ = fcntl(outPipe[1], F_SETFD, FD_CLOEXEC)

        let devNull = Darwin.open("/dev/null", O_RDONLY)
        if devNull >= 0 {
            _ = fcntl(devNull, F_SETFD, FD_CLOEXEC)
        }

        var fileActions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&fileActions)
        defer { posix_spawn_file_actions_destroy(&fileActions) }

        if devNull >= 0 {
            posix_spawn_file_actions_adddup2(&fileActions, devNull, STDIN_FILENO)
            posix_spawn_file_actions_addclose(&fileActions, devNull)
        }
        posix_spawn_file_actions_adddup2(&fileActions, outPipe[1], STDOUT_FILENO)
        posix_spawn_file_actions_adddup2(&fileActions, outPipe[1], STDERR_FILENO)
        posix_spawn_file_actions_addclose(&fileActions, outPipe[0])
        posix_spawn_file_actions_addclose(&fileActions, outPipe[1])

        let workingDir = FileManager.default.temporaryDirectory.path
        _ = workingDir.withCString { cdir in
            posix_spawn_file_actions_addchdir_np(&fileActions, cdir)
        }

        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        defer { posix_spawnattr_destroy(&attr) }

        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETPGROUP))
        posix_spawnattr_setpgroup(&attr, 0)

        let argvStrings = [executablePath] + arguments
        let envStrings = env.map { "\($0.key)=\($0.value)" }
        let cArgv = argvStrings.map { strdup($0) } + [nil]
        let cEnv = envStrings.map { strdup($0) } + [nil]
        defer {
            for ptr in cArgv { free(ptr) }
            for ptr in cEnv { free(ptr) }
        }

        var pid: pid_t = 0
        let spawnStatus = posix_spawn(&pid, executablePath, &fileActions, &attr, cArgv, cEnv)

        // Close parent's write end and /dev/null immediately so reader sees EOF when group exits.
        Darwin.close(outPipe[1])
        if devNull >= 0 {
            Darwin.close(devNull)
        }

        guard spawnStatus == 0, pid > 0 else {
            Darwin.close(outPipe[0])
            return nil
        }

        let readFD = outPipe[0]
        let capBytes = max(0, maxOutputBytes)
        let bufferLock = NSLock()
        var data = Data()
        let readGroup = DispatchGroup()
        readGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            defer {
                Darwin.close(readFD)
                readGroup.leave()
            }
            var chunk = [UInt8](repeating: 0, count: 16_384)
            while true {
                let count = Darwin.read(readFD, &chunk, chunk.count)
                if count > 0 {
                    bufferLock.withLock {
                        let remaining = max(0, capBytes - data.count)
                        if remaining > 0 {
                            data.append(contentsOf: chunk[0..<min(count, remaining)])
                        }
                    }
                } else if count < 0 && errno == EINTR {
                    continue
                } else {
                    break
                }
            }
        }

        let waitSem = DispatchSemaphore(value: 0)
        let statusLock = NSLock()
        var exitStatus: Int32 = -1
        DispatchQueue.global(qos: .utility).async {
            var st: Int32 = 0
            while waitpid(pid, &st, 0) < 0 {
                if errno == EINTR { continue }
                break
            }
            statusLock.withLock { exitStatus = st }
            waitSem.signal()
        }

        let clampedTimeout = max(0.05, timeoutSeconds)
        if waitSem.wait(timeout: .now() + clampedTimeout) == .timedOut {
            _ = AgentPidRegistry.killProcessGroup(pid, signal: SIGTERM)
            if waitSem.wait(timeout: .now() + .milliseconds(400)) == .timedOut {
                _ = AgentPidRegistry.killProcessGroup(pid, signal: SIGKILL)
                _ = waitSem.wait(timeout: .now() + .milliseconds(500))
            }
            // Ensure no grandchildren survive holding the write end open.
            _ = AgentPidRegistry.killProcessGroup(pid, signal: SIGKILL)
            _ = readGroup.wait(timeout: .now() + .seconds(1))
            return nil
        }

        // Wait briefly for pipe EOF; if a lingering grandchild in pgid == pid still holds stdout/stderr,
        // kill the remaining process group so the reader drains and closes readFD cleanly.
        if readGroup.wait(timeout: .now() + .milliseconds(300)) == .timedOut {
            _ = AgentPidRegistry.killProcessGroup(pid, signal: SIGKILL)
            _ = readGroup.wait(timeout: .now() + .seconds(1))
        }

        let raw = bufferLock.withLock { String(decoding: data, as: UTF8.self) }
        let st = statusLock.withLock { exitStatus }
        let exitedZero = (st & 0x7f) == 0 && ((st >> 8) & 0xff) == 0
        guard exitedZero || !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return raw
    }

    private static func withTimeout<T: Sendable>(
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

// MARK: - Compact Dual-Ring Quota Indicator

struct AgentQuotaDualRingView: View {
    let windows: [AgentQuotaWindow]
    var size: CGFloat = 14
    var interactiveTooltip: Bool = true

    var body: some View {
        let five = windows.first(where: { $0.key == "five" })
        let week = windows.first(where: { $0.key == "week" }) ?? windows.first(where: { $0.key == "model" })
        if five != nil || week != nil {
            let ring = ZStack {
                if let five {
                    Circle()
                        .stroke(Color.primary.opacity(0.14), lineWidth: 2)
                    Circle()
                        .trim(from: 0, to: CGFloat(max(0, min(100, five.leftPercent))) / 100.0)
                        .stroke(
                            AgentQuotaMath.paceColor(window: five),
                            style: StrokeStyle(lineWidth: 2, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                }
                if let week {
                    let inset: CGFloat = five == nil ? 0 : 3.5
                    Circle()
                        .stroke(Color.primary.opacity(0.12), lineWidth: five == nil ? 2 : 1.7)
                        .padding(inset)
                    Circle()
                        .trim(from: 0, to: CGFloat(max(0, min(100, week.leftPercent))) / 100.0)
                        .stroke(
                            AgentQuotaMath.paceColor(window: week),
                            style: StrokeStyle(lineWidth: five == nil ? 2 : 1.7, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .padding(inset)
                }
            }
            .frame(width: size, height: size)

            if interactiveTooltip {
                ring.help(tooltipText(five: five, week: week))
            } else {
                ring.allowsHitTesting(false)
            }
        }
    }

    private func tooltipText(five: AgentQuotaWindow?, week: AgentQuotaWindow?) -> String {
        var parts: [String] = []
        for w in [five, week].compactMap({ $0 }) {
            var line = "\(w.label): \(Strings.AgentChat.quotaRemaining(w.leftPercent))"
            if let reset = w.resetAt {
                let cd = AgentQuotaMath.shortResetCountdown(resetAt: reset)
                if !cd.isEmpty { line += " (\(cd))" }
            }
            parts.append(line)
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Unified Trigger Pill (Replaces 3 Broken Native Menus)

struct AgentModelTriggerPill: View {
    @Bindable var coordinator: AgentChatCoordinator
    let theme: AgentChatThemeState

    @State private var isPresented = false
    @State private var isHovered = false

    var body: some View {
        Button {
            isPresented.toggle()
            if isPresented {
                coordinator.refreshQuotaIfNeeded(force: false)
            }
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(statusDotColor)
                    .frame(width: 6, height: 6)
                    .fixedSize()

                Text(primaryTriggerTitle)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(theme.primaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)

                if let effortBadge = compactEffortLabel {
                    Text(effortBadge)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(theme.secondaryText)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(theme.pillActiveBackground.opacity(0.75), in: Capsule())
                }

                if !activeQuotaWindows.isEmpty {
                    AgentQuotaDualRingView(windows: activeQuotaWindows, size: 13, interactiveTooltip: false)
                        .fixedSize()
                }

                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(theme.subtleText)
                    .fixedSize()
            }
            .padding(.horizontal, 7.5)
            .padding(.vertical, 4.5)
            .background(
                (isPresented || isHovered) ? theme.pillHoverBackground : theme.pillBackground,
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        isPresented ? Color.accentColor.opacity(0.45) : theme.hairline,
                        lineWidth: 1
                    )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!coordinator.hasInstalledCLIs)
        .onHover { isHovered = $0 }
        .help(triggerTooltip)
        .popover(isPresented: $isPresented, arrowEdge: .top) {
            AgentModelPickerPopoverView(
                coordinator: coordinator,
                theme: theme,
                onDismiss: { isPresented = false }
            )
        }
    }

    private var statusDotColor: Color {
        if !coordinator.hasInstalledCLIs { return theme.subtleText }
        if coordinator.quotaByProvider[coordinator.selectedProvider]?.authNeeded == true {
            return theme.warningAccent
        }
        if coordinator.isDiscovering { return Color.accentColor }
        return theme.healthyGreen
    }

    private var primaryTriggerTitle: String {
        if !coordinator.selectedModel.isEmpty,
           let model = coordinator.availableModels.first(where: { $0.id == coordinator.selectedModel }) {
            return model.name
        }
        return coordinator.selectedProvider.displayName
    }

    private var triggerTooltip: String {
        let provider = coordinator.selectedProvider.displayName
        let model = coordinator.availableModels.first(where: { $0.id == coordinator.selectedModel })?.name
            ?? Strings.AgentChat.modelDefault
        if let effort = compactEffortLabel {
            return "\(provider) · \(model) (\(effort))"
        }
        return "\(provider) · \(model)"
    }

    private var compactEffortLabel: String? {
        guard !coordinator.availableEfforts.isEmpty else { return nil }
        if coordinator.selectedEffort.isEmpty {
            return nil
        }
        return AgentEffortDisplay.label(for: coordinator.selectedEffort)
    }

    private var activeQuotaWindows: [AgentQuotaWindow] {
        guard let q = coordinator.quotaByProvider[coordinator.selectedProvider] else { return [] }
        return q.windows(forModel: coordinator.selectedModel)
    }
}

// MARK: - 3-Column Native Popover (Agent | Model | Reasoning + Quota)

struct AgentModelPickerPopoverView: View {
    @Bindable var coordinator: AgentChatCoordinator
    let theme: AgentChatThemeState
    let onDismiss: () -> Void

    @State private var browsingProvider: AgentProviderKind

    init(
        coordinator: AgentChatCoordinator,
        theme: AgentChatThemeState,
        onDismiss: @escaping () -> Void
    ) {
        self.coordinator = coordinator
        self.theme = theme
        self.onDismiss = onDismiss
        let initial = coordinator.pendingSwitchTarget?.provider ?? coordinator.selectedProvider
        self._browsingProvider = State(initialValue: initial)
    }

    private var browsingModels: [AgentModelOption] {
        coordinator.models(for: browsingProvider)
    }

    private var browsingModelID: String {
        if let pending = coordinator.pendingSwitchTarget, pending.provider == browsingProvider {
            return pending.model
        }
        if browsingProvider == coordinator.selectedProvider {
            return coordinator.selectedModel
        }
        return coordinator.savedTune(for: browsingProvider).model
    }

    private var browsingEffort: String {
        if let pending = coordinator.pendingSwitchTarget, pending.provider == browsingProvider {
            return pending.effort
        }
        if browsingProvider == coordinator.selectedProvider {
            return coordinator.selectedEffort
        }
        return coordinator.savedTune(for: browsingProvider).effort
    }

    private var browsingEfforts: [String] {
        coordinator.efforts(for: browsingProvider, model: browsingModelID)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                agentColumn
                    .frame(width: 126)

                verticalHairline

                modelColumn
                    .frame(width: 232)

                verticalHairline

                effortColumn
                    .frame(width: 118)
            }
            .frame(height: 236)

            Rectangle()
                .fill(theme.hairline)
                .frame(height: 1)

            quotaFooter
        }
        .frame(width: 478)
        .background(theme.popoverSurface)
        .onChange(of: coordinator.selectedProvider) { _, nextProvider in
            if coordinator.pendingSwitchTarget == nil {
                browsingProvider = nextProvider
            }
        }
    }

    private var verticalHairline: some View {
        Rectangle()
            .fill(theme.hairline)
            .frame(width: 1)
    }

    private func columnHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(theme.subtleText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.top, 9)
            .padding(.bottom, 6)
    }

    // MARK: Column 1: Agent

    private var agentColumn: some View {
        VStack(spacing: 0) {
            columnHeader(Strings.AgentChat.pickerAgent)
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(coordinator.discoveredCLIs) { cli in
                        let selected = cli.kind == browsingProvider
                        let quota = coordinator.quotaByProvider[cli.kind]
                        PickerOptionRow(isSelected: selected, theme: theme) {
                            browsingProvider = cli.kind
                            coordinator.selectProvider(cli.kind)
                        } content: {
                            HStack(spacing: 6) {
                                Text(cli.kind.displayName)
                                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                                    .foregroundStyle(theme.primaryText)
                                    .lineLimit(1)
                                Spacer(minLength: 2)
                                if quota?.authNeeded == true {
                                    Text(Strings.AgentChat.pickerNotSignedIn)
                                        .font(.system(size: 9.5, weight: .medium))
                                        .foregroundStyle(theme.warningAccent)
                                } else if let wins = quota?.windows, !wins.isEmpty {
                                    AgentQuotaDualRingView(windows: wins, size: 13, interactiveTooltip: false)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 8)
            }
        }
    }

    // MARK: Column 2: Model

    private var modelColumn: some View {
        let quota = coordinator.quotaByProvider[browsingProvider]
        let models = browsingModels
        let activeModel = browsingModelID
        return VStack(spacing: 0) {
            HStack {
                columnHeader(Strings.AgentChat.pickerModel)
                if coordinator.isDiscovering {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.65)
                        .padding(.trailing, 10)
                        .padding(.top, 4)
                }
            }

            ScrollView {
                VStack(spacing: 2) {
                    ForEach(Array(models.enumerated()), id: \.offset) { _, model in
                        let selected = model.id == activeModel
                        let modelWindows = quota?.windows(forModel: model.id) ?? []
                        PickerOptionRow(isSelected: selected, theme: theme) {
                            let targetEffort = resolvedEffortForSelection(
                                provider: browsingProvider,
                                model: model,
                                currentEffort: browsingEffort
                            )
                            if browsingProvider == coordinator.selectedProvider && coordinator.pendingSwitchTarget == nil {
                                coordinator.selectTune(model: model.id, effort: targetEffort)
                            } else {
                                coordinator.selectProvider(browsingProvider, model: model.id, effort: targetEffort)
                            }
                        } content: {
                            HStack(spacing: 6) {
                                Text(model.name)
                                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                                    .foregroundStyle(theme.primaryText)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                Spacer(minLength: 4)
                                if !modelWindows.isEmpty, !model.id.isEmpty {
                                    AgentQuotaDualRingView(windows: modelWindows, size: 12, interactiveTooltip: false)
                                }
                                if selected {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                    }
                }
                .id(browsingProvider)
                .padding(.horizontal, 6)
                .padding(.bottom, 8)
            }
        }
    }

    // MARK: Column 3: Reasoning Effort

    private var effortColumn: some View {
        let activeModel = browsingModelID
        let activeEffort = browsingEffort
        let supported = browsingEfforts
        let allowsAuto = browsingProvider != .antigravity || activeModel.isEmpty || supported.isEmpty
        var seenLevels = Set<String>()
        let options: [String] = ((allowsAuto ? [""] : []) + supported).filter { seenLevels.insert($0).inserted }

        return VStack(spacing: 0) {
            columnHeader(Strings.AgentChat.pickerEffort)
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(Array(options.enumerated()), id: \.offset) { _, level in
                        let selected = level == activeEffort || (options.count == 1 && level.isEmpty)
                        PickerOptionRow(isSelected: selected, theme: theme) {
                            if browsingProvider == coordinator.selectedProvider && coordinator.pendingSwitchTarget == nil {
                                coordinator.selectTune(model: activeModel, effort: level)
                            } else {
                                coordinator.selectProvider(browsingProvider, model: activeModel, effort: level)
                            }
                        } content: {
                            HStack(spacing: 4) {
                                Text(AgentEffortDisplay.label(for: level))
                                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                                    .foregroundStyle(supported.isEmpty && level.isEmpty ? theme.secondaryText : theme.primaryText)
                                Spacer(minLength: 2)
                                if selected {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                    }
                }
                .id("\(browsingProvider.rawValue)-\(activeModel)")
                .padding(.horizontal, 6)
                .padding(.bottom, 8)
            }
        }
    }

    private func resolvedEffortForSelection(
        provider: AgentProviderKind,
        model: AgentModelOption,
        currentEffort: String
    ) -> String {
        var resolved = model.efforts.contains(currentEffort) ? currentEffort : ""
        if provider == .antigravity, !model.id.isEmpty, !model.efforts.isEmpty, resolved.isEmpty {
            resolved = model.efforts.contains("high") ? "high" : (model.efforts.first ?? "")
        }
        return resolved
    }

    // MARK: Footer: Live Quota & Auth

    private var quotaFooter: some View {
        let quota = coordinator.quotaByProvider[browsingProvider]
        let windows = quota?.windows(forModel: browsingModelID) ?? []

        return HStack(spacing: 10) {
            if quota?.authNeeded == true {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.warningAccent)
                Text("\(browsingProvider.displayName) · \(Strings.AgentChat.pickerNotSignedIn)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.secondaryText)
                Spacer()
                if browsingProvider.loginCommand != nil {
                    Button(Strings.AgentChat.signInAction) {
                        onDismiss()
                        coordinator.triggerLogin(for: browsingProvider)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                }
            } else if !windows.isEmpty {
                HStack(spacing: 12) {
                    ForEach(Array(windows.prefix(2).enumerated()), id: \.offset) { _, win in
                        quotaBarCell(win)
                    }
                }
                Spacer(minLength: 4)
                refreshQuotaButton
            } else if coordinator.isFetchingQuota {
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.7)
                Text(Strings.AgentChat.pickerQuotaLoading)
                    .font(.system(size: 11))
                    .foregroundStyle(theme.subtleText)
                Spacer()
            } else {
                Text(Strings.AgentChat.pickerQuotaUnavailable)
                    .font(.system(size: 11))
                    .foregroundStyle(theme.subtleText)
                Spacer()
                refreshQuotaButton
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private var refreshQuotaButton: some View {
        Button {
            coordinator.refreshQuotaIfNeeded(force: true)
        } label: {
            Image(systemName: "arrow.clockwise")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(theme.secondaryText)
                .frame(width: 22, height: 22)
                .background(theme.pillBackground, in: Circle())
        }
        .buttonStyle(.plain)
        .help(Strings.AgentChat.quotaRefresh)
    }

    private func quotaBarCell(_ win: AgentQuotaWindow) -> some View {
        let color = AgentQuotaMath.paceColor(window: win)
        let fraction = CGFloat(max(0, min(100, win.leftPercent))) / 100.0
        let timeMark = AgentQuotaMath.timeRemainingFraction(window: win)

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Text(win.label)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(theme.primaryText)
                Text("\(win.leftPercent)%")
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(theme.secondaryText)
                if let resetAt = win.resetAt {
                    let cd = AgentQuotaMath.shortResetCountdown(resetAt: resetAt)
                    if !cd.isEmpty {
                        Text("(\(cd))")
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(theme.subtleText)
                    }
                }
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(theme.hairline)
                    Capsule()
                        .fill(color)
                        .frame(width: max(3, geo.size.width * fraction))
                    if let timeMark {
                        Rectangle()
                            .fill(theme.primaryText.opacity(0.55))
                            .frame(width: 1.5, height: 7)
                            .offset(x: geo.size.width * CGFloat(timeMark))
                    }
                }
            }
            .frame(width: 155, height: 5)
        }
    }
}

private struct PickerOptionRow<Content: View>: View {
    let isSelected: Bool
    let theme: AgentChatThemeState
    let action: () -> Void
    @ViewBuilder let content: () -> Content

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            content()
                .padding(.horizontal, 8)
                .padding(.vertical, 5.5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    isSelected
                        ? theme.pillActiveBackground
                        : (isHovered ? theme.pillBackground : Color.clear),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .onHover { isHovered = $0 }
    }
}
