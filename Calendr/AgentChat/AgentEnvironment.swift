//
//  AgentEnvironment.swift
//  Calendr
//
//  Resolves the user's real login-shell PATH, builds a sanitized environment
//  for local CLI agents (preserving native CLI subscriptions without touching
//  credentials), discovers installed CLIs, and launches official login flows.
//  Public macOS APIs only.
//

import Foundation

enum AgentProviderKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case claude
    case codex
    case antigravity
    case codebuddy

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .antigravity: return "Antigravity"
        case .codebuddy: return "CodeBuddy"
        }
    }

    var executableName: String {
        switch self {
        case .claude: return "claude"
        case .codex: return "codex"
        case .antigravity: return "agy"
        case .codebuddy: return "codebuddy"
        }
    }

    var alternateExecutableNames: [String] {
        switch self {
        case .codebuddy: return ["cbc"]
        case .claude, .codex, .antigravity: return []
        }
    }

    var loginCommand: (binary: String, arguments: [String])? {
        switch self {
        case .claude: return ("claude", ["auth", "login"])
        case .codex: return ("codex", ["login"])
        case .antigravity: return nil
        case .codebuddy: return nil
        }
    }

    var defaultModels: [AgentModelOption] {
        switch self {
        case .claude:
            return [
                AgentModelOption(id: "", name: Strings.AgentChat.modelDefault, efforts: ["low", "medium", "high", "xhigh", "max"]),
                AgentModelOption(id: "opus", name: "Opus", efforts: ["low", "medium", "high", "xhigh", "max"]),
                AgentModelOption(id: "sonnet", name: "Sonnet", efforts: ["low", "medium", "high", "xhigh", "max"]),
                AgentModelOption(id: "haiku", name: "Haiku", efforts: ["low", "medium", "high"])
            ]
        case .codex:
            return [
                AgentModelOption(id: "", name: Strings.AgentChat.modelDefault, efforts: ["low", "medium", "high", "xhigh", "max", "ultra"])
            ]
        case .antigravity:
            return [
                AgentModelOption(id: "", name: Strings.AgentChat.modelDefault, efforts: [])
            ]
        case .codebuddy:
            return [
                AgentModelOption(id: "", name: Strings.AgentChat.modelDefault, efforts: ["minimal", "low", "medium", "high", "xhigh", "max"])
            ]
        }
    }
}

enum AgentEffortDisplay {
    static let canonicalOrder: [String] = [
        "minimal", "low", "medium", "high", "xhigh", "max", "ultra", "persistent"
    ]

    static let validSet: Set<String> = Set(canonicalOrder)

    static func sort(_ efforts: [String]) -> [String] {
        var seen = Set<String>()
        let unique = efforts.filter { seen.insert($0).inserted }
        return unique.sorted {
            (canonicalOrder.firstIndex(of: $0) ?? 99) < (canonicalOrder.firstIndex(of: $1) ?? 99)
        }
    }

    static func label(for rawEffort: String) -> String {
        switch rawEffort.lowercased() {
        case "": return Strings.AgentChat.effortAuto
        case "minimal": return Strings.AgentChat.effortMinimal
        case "low": return Strings.AgentChat.effortLow
        case "medium": return Strings.AgentChat.effortMedium
        case "high": return Strings.AgentChat.effortHigh
        case "xhigh": return Strings.AgentChat.effortXHigh
        case "max": return Strings.AgentChat.effortMax
        case "ultra": return Strings.AgentChat.effortUltra
        case "persistent": return Strings.AgentChat.effortPersistent
        default: return rawEffort
        }
    }
}

struct AgentModelOption: Equatable, Hashable, Codable, Identifiable, Sendable {
    let id: String
    let name: String
    let efforts: [String]
}

struct AgentSavedTune: Codable, Equatable, Sendable {
    var model: String
    var effort: String

    init(model: String = "", effort: String = "") {
        self.model = model
        self.effort = effort
    }
}

struct AgentChatPreferences: Codable, Equatable, Sendable {
    var defaultProvider: AgentProviderKind?
    var lastTuneByProvider: [String: AgentSavedTune]
    var askBeforeAct: Bool
    var limitMode: AgentLimitMode
    var limitFallbacks: [String]

    init(
        defaultProvider: AgentProviderKind? = nil,
        lastTuneByProvider: [String: AgentSavedTune] = [:],
        askBeforeAct: Bool = false,
        limitMode: AgentLimitMode = .wait,
        limitFallbacks: [String] = []
    ) {
        self.defaultProvider = defaultProvider
        self.lastTuneByProvider = lastTuneByProvider
        self.askBeforeAct = askBeforeAct
        self.limitMode = limitMode
        self.limitFallbacks = limitFallbacks
    }

    private enum CodingKeys: String, CodingKey {
        case defaultProvider, lastTuneByProvider, askBeforeAct, limitMode, limitFallbacks
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        defaultProvider = try c.decodeIfPresent(AgentProviderKind.self, forKey: .defaultProvider)
        lastTuneByProvider = try c.decodeIfPresent([String: AgentSavedTune].self, forKey: .lastTuneByProvider) ?? [:]
        askBeforeAct = try c.decodeIfPresent(Bool.self, forKey: .askBeforeAct) ?? false
        limitMode = try c.decodeIfPresent(AgentLimitMode.self, forKey: .limitMode) ?? .wait
        limitFallbacks = try c.decodeIfPresent([String].self, forKey: .limitFallbacks) ?? []
    }

    func savedTune(for provider: AgentProviderKind) -> AgentSavedTune {
        lastTuneByProvider[provider.rawValue] ?? AgentSavedTune()
    }
}

final class AgentPreferencesStore: @unchecked Sendable {
    static let shared = AgentPreferencesStore(
        fileURL: BuildConfig.dataRootURL
            .appendingPathComponent("agent-chat", isDirectory: true)
            .appendingPathComponent("preferences.json")
    )

    private let fileURL: URL
    private let fileManager: FileManager
    private let lock = NSLock()

    init(fileURL: URL, fileManager: FileManager = .default) {
        self.fileURL = fileURL
        self.fileManager = fileManager
    }

    func load() -> AgentChatPreferences {
        lock.withLock {
            guard let data = try? Data(contentsOf: fileURL),
                  let prefs = try? JSONDecoder().decode(AgentChatPreferences.self, from: data) else {
                return AgentChatPreferences()
            }
            return prefs
        }
    }

    func save(_ preferences: AgentChatPreferences) {
        lock.withLock {
            let dir = fileURL.deletingLastPathComponent()
            try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? encoder.encode(preferences) {
                try? data.write(to: fileURL, options: .atomic)
            }
        }
    }

    func update(_ mutate: (inout AgentChatPreferences) -> Void) {
        lock.withLock {
            var current: AgentChatPreferences
            if let data = try? Data(contentsOf: fileURL),
               let decoded = try? JSONDecoder().decode(AgentChatPreferences.self, from: data) {
                current = decoded
            } else {
                current = AgentChatPreferences()
            }
            mutate(&current)
            let dir = fileURL.deletingLastPathComponent()
            try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? encoder.encode(current) {
                try? data.write(to: fileURL, options: .atomic)
            }
        }
    }
}

final class AgentModelCacheStore: @unchecked Sendable {
    static let shared = AgentModelCacheStore(
        fileURL: BuildConfig.dataRootURL
            .appendingPathComponent("agent-chat", isDirectory: true)
            .appendingPathComponent("models-cache.json")
    )

    private struct CachePayload: Codable {
        var modelsByProvider: [String: [AgentModelOption]]
        var updatedAtByProvider: [String: TimeInterval]
    }

    private let fileURL: URL
    private let fileManager: FileManager
    private let lock = NSLock()

    init(fileURL: URL, fileManager: FileManager = .default) {
        self.fileURL = fileURL
        self.fileManager = fileManager
    }

    func loadModels(for provider: AgentProviderKind) -> [AgentModelOption] {
        lock.withLock {
            guard let payload = readLocked() else { return [] }
            return payload.modelsByProvider[provider.rawValue] ?? []
        }
    }

    func updatedAt(for provider: AgentProviderKind) -> Date? {
        lock.withLock {
            guard let ts = readLocked()?.updatedAtByProvider[provider.rawValue], ts > 0 else { return nil }
            return Date(timeIntervalSince1970: ts)
        }
    }

    func saveModels(_ models: [AgentModelOption], for provider: AgentProviderKind, now: Date = Date()) {
        guard !models.isEmpty else { return }
        lock.withLock {
            var payload = readLocked() ?? CachePayload(modelsByProvider: [:], updatedAtByProvider: [:])
            payload.modelsByProvider[provider.rawValue] = models
            payload.updatedAtByProvider[provider.rawValue] = now.timeIntervalSince1970
            let dir = fileURL.deletingLastPathComponent()
            try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            if let data = try? encoder.encode(payload) {
                try? data.write(to: fileURL, options: .atomic)
            }
        }
    }

    private func readLocked() -> CachePayload? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode(CachePayload.self, from: data)
    }
}

struct DiscoveredAgentCLI: Equatable, Identifiable, Sendable {
    let kind: AgentProviderKind
    let executablePath: String
    let models: [AgentModelOption]

    var id: AgentProviderKind { kind }
}

struct AgentCLIHealthInfo: Equatable, Identifiable, Sendable {
    let kind: AgentProviderKind
    let executablePath: String?
    let version: String?
    let isSignedIn: Bool?

    var id: AgentProviderKind { kind }
    var isInstalled: Bool { executablePath != nil }
}

actor ShellPathResolver {
    static let shared = ShellPathResolver()

    private var cachedPath: String?
    private var inFlight: Task<String, Never>?

    func resolvedPATH() async -> String {
        if let cachedPath { return cachedPath }
        if let inFlight { return await inFlight.value }

        let task = Task.detached(priority: .utility) { () -> String in
            let shellPath = Self.probeLoginShellPATH()
            return Self.mergePATH(shellPath ?? ProcessInfo.processInfo.environment["PATH"] ?? "")
        }
        inFlight = task
        let value = await task.value
        cachedPath = value
        inFlight = nil
        return value
    }

    static func fallbackPATH(base: String = ProcessInfo.processInfo.environment["PATH"] ?? "") -> String {
        mergePATH(base)
    }

    static func mergePATH(_ existing: String, home: String = NSHomeDirectory(), prepending first: [String] = []) -> String {
        let front = [
            (home as NSString).appendingPathComponent(".local/bin"),
            (home as NSString).appendingPathComponent(".npm-global/bin"),
            (home as NSString).appendingPathComponent(".gemini/antigravity/bin"),
            (home as NSString).appendingPathComponent("Library/Application Support/Antigravity/bin"),
            "/opt/homebrew/bin",
            "/opt/homebrew/sbin",
            "/usr/local/bin"
        ]
        let back = ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        var seen = Set<String>()
        var result: [String] = []
        let parts = first + front + existing.split(separator: ":").map(String.init) + back
        for part in parts where !part.isEmpty {
            if seen.insert(part).inserted {
                result.append(part)
            }
        }
        return result.joined(separator: ":")
    }

    private static func probeLoginShellPATH() -> String? {
        let shell = FileManager.default.isExecutableFile(atPath: "/bin/zsh") ? "/bin/zsh" : "/bin/bash"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: shell)
        process.arguments = ["-lic", "printenv PATH"]
        let outPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice

        let bufferLock = NSLock()
        var data = Data()
        let readGroup = DispatchGroup()
        readGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            defer { readGroup.leave() }
            let handle = outPipe.fileHandleForReading
            while true {
                let chunk = handle.availableData
                if chunk.isEmpty { break }
                bufferLock.withLock {
                    if data.count < 262_144 {
                        data.append(chunk)
                    }
                }
            }
        }

        let semaphore = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in semaphore.signal() }

        do {
            try process.run()
        } catch {
            try? outPipe.fileHandleForWriting.close()
            try? outPipe.fileHandleForReading.close()
            return nil
        }
        try? outPipe.fileHandleForWriting.close()

        let waitResult = semaphore.wait(timeout: .now() + .seconds(4))
        if waitResult == .timedOut {
            let pid = process.processIdentifier
            process.terminate()
            if semaphore.wait(timeout: .now() + .milliseconds(400)) == .timedOut {
                _ = Darwin.kill(pid, SIGKILL)
                _ = semaphore.wait(timeout: .now() + .milliseconds(400))
            }
            _ = readGroup.wait(timeout: .now() + .seconds(1))
            try? outPipe.fileHandleForReading.close()
            return nil
        }

        _ = readGroup.wait(timeout: .now() + .seconds(2))
        try? outPipe.fileHandleForReading.close()
        guard process.terminationStatus == 0 else { return nil }
        let raw = bufferLock.withLock { String(decoding: data, as: UTF8.self) }
            .split(whereSeparator: \.isNewline)
            .last
            .map(String.init)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (raw?.isEmpty == false) ? raw : nil
    }
}

enum AgentEnvironmentBuilder {
    private static let strippedExactKeys: Set<String> = [
        "CLAUDECODE",
        "AI_AGENT",
        "BAGGAGE",
        "CLAUDE_PID",
        "ELECTRON_RUN_AS_NODE",
        "CODEBUDDY_JOB_ID",
        "CODEBUDDY_JOB_CONTROL_SOCKET",
        "CODEBUDDY_JOB_INNER_ENTRY",
        "CODEBUDDY_SESSION_KIND",
        "CODEBUDDY_RUNTIME_INSTANCE_ID",
        "CODEBUDDY_IS_SANDBOX",
        "CODEBUDDY_SIDECAR_READY_SOCKET",
        "CODEBUDDY_SIDECAR_READY_TOKEN",
        "CODEBUDDY_SIDECAR_READY_SESSION_ID"
    ]

    /// Strips inherited Claude/Anthropic session variables so the spawned CLI
    /// uses the user's own local subscription state cleanly, ensures UTF-8
    /// locale so non-ASCII paths aren't escaped, and injects resolved PATH + extras.
    static func build(
        base: [String: String] = ProcessInfo.processInfo.environment,
        resolvedPATH: String,
        extra: [String: String] = [:],
        stripAPIKeys: Bool = false
    ) -> [String: String] {
        var env: [String: String] = [:]
        for (key, value) in base {
            if key.hasPrefix("CLAUDE_") || key.hasPrefix("ANTHROPIC_") { continue }
            if strippedExactKeys.contains(key) { continue }
            if stripAPIKeys && (key == "OPENAI_API_KEY" || key == "ANTHROPIC_API_KEY") { continue }
            env[key] = value
        }
        env["PATH"] = resolvedPATH
        if env["LANG"]?.isEmpty != false {
            env["LANG"] = "en_US.UTF-8"
        }
        for (key, value) in extra {
            env[key] = value
        }
        return env
    }

    static func findExecutable(for kind: AgentProviderKind, in pathString: String, fileManager: FileManager = .default) -> String? {
        for name in [kind.executableName] + kind.alternateExecutableNames {
            if let hit = findExecutable(named: name, in: pathString, fileManager: fileManager) {
                return hit
            }
        }
        return nil
    }

    static func findExecutable(named binary: String, in pathString: String, fileManager: FileManager = .default) -> String? {
        if binary.contains("/") {
            return fileManager.isExecutableFile(atPath: binary) ? binary : nil
        }
        for dir in pathString.split(separator: ":").map(String.init) where !dir.isEmpty {
            let candidate = (dir as NSString).appendingPathComponent(binary)
            var isDir: ObjCBool = false
            if fileManager.fileExists(atPath: candidate, isDirectory: &isDir),
               !isDir.boolValue,
               fileManager.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }
}

enum AgentCLIDiscovery {

    enum CodeBuddyProbeResult: Equatable, Sendable {
        case ready([AgentModelOption])
        case authRequired
        case failed
    }

    private final class ProbeBackoffState: @unchecked Sendable {
        static let antigravity = ProbeBackoffState()
        static let codebuddy = ProbeBackoffState()
        private let lock = NSLock()
        private var holdUntil: Date = .distantPast
        private var consecutiveFailures: Int = 0

        func isHolding(now: Date = Date()) -> Bool {
            lock.withLock { now < holdUntil }
        }

        func recordSuccess() {
            lock.withLock {
                consecutiveFailures = 0
                holdUntil = .distantPast
            }
        }

        func recordFailure(now: Date = Date()) {
            lock.withLock {
                consecutiveFailures += 1
                // Exponential backoff: 60s -> 180s -> 600s -> 1800s max.
                let seconds = min(1800.0, 60.0 * pow(3.0, Double(consecutiveFailures - 1)))
                holdUntil = now.addingTimeInterval(seconds)
            }
        }

        func reset() {
            lock.withLock {
                consecutiveFailures = 0
                holdUntil = .distantPast
            }
        }
    }

    private final class CodeBuddyAuthCache: @unchecked Sendable {
        static let shared = CodeBuddyAuthCache()
        private let lock = NSLock()
        private var value: Bool?

        var lastKnownSignedIn: Bool? {
            lock.withLock { value }
        }

        func set(_ signedIn: Bool?) {
            lock.withLock { value = signedIn }
        }
    }

    private actor CodeBuddyProbeCoordinator {
        static let shared = CodeBuddyProbeCoordinator()

        private struct CachedProbe {
            let result: CodeBuddyProbeResult
            let fetchedAt: Date
        }

        private var cached: CachedProbe?
        private var inFlight: Task<CodeBuddyProbeResult, Never>?

        func probe(
            executablePath: String,
            path: String,
            forceRefresh: Bool,
            timeoutSeconds: TimeInterval = 12.0
        ) async -> CodeBuddyProbeResult {
            if !forceRefresh, let cached, Date().timeIntervalSince(cached.fetchedAt) < 60 {
                return cached.result
            }
            if !forceRefresh, let inFlight {
                return await inFlight.value
            }
            if forceRefresh {
                ProbeBackoffState.codebuddy.reset()
            } else if ProbeBackoffState.codebuddy.isHolding() {
                return cached?.result ?? .failed
            }

            let task = Task<CodeBuddyProbeResult, Never> {
                await AgentCLIDiscovery.runCodeBuddyACPProbe(
                    executablePath: executablePath,
                    path: path,
                    timeoutSeconds: timeoutSeconds
                )
            }
            inFlight = task
            let result = await task.value
            inFlight = nil

            switch result {
            case .ready:
                ProbeBackoffState.codebuddy.recordSuccess()
                CodeBuddyAuthCache.shared.set(true)
                cached = CachedProbe(result: result, fetchedAt: Date())
            case .authRequired:
                ProbeBackoffState.codebuddy.recordFailure()
                CodeBuddyAuthCache.shared.set(false)
                cached = CachedProbe(result: result, fetchedAt: Date())
            case .failed:
                ProbeBackoffState.codebuddy.recordFailure()
            }
            return result
        }
    }

    private actor CodeBuddyProbeCollector {
        private var latestConfigOptions: [[String: JSONValue]] = []
        private var initialModelIDs: [String] = []
        private var hasReceivedLiveDiff = false
        private var waiter: CheckedContinuation<Void, Never>?

        func recordInitial(configOptions: [[String: JSONValue]], availableModels: [JSONValue]) {
            if !configOptions.isEmpty && latestConfigOptions.isEmpty {
                latestConfigOptions = configOptions
            }
            let ids = Self.extractModelIDs(configOptions: configOptions, availableModels: availableModels)
            if !ids.isEmpty {
                initialModelIDs = ids
            }
        }

        func handleUpdate(_ update: [String: JSONValue]) {
            guard update["sessionUpdate"]?.stringValue == "config_option_update",
                  let arr = update["configOptions"]?.arrayValue else { return }
            let opts = arr.compactMap(\.objectValue)
            guard !opts.isEmpty else { return }
            latestConfigOptions = opts
            let updatedIDs = Self.extractModelIDs(configOptions: opts, availableModels: [])
            if !updatedIDs.isEmpty && updatedIDs != initialModelIDs {
                hasReceivedLiveDiff = true
                if let cont = waiter {
                    waiter = nil
                    cont.resume()
                }
            }
        }

        func waitForLiveModels(maxSeconds: TimeInterval) async {
            if hasReceivedLiveDiff { return }
            let timeoutTask = Task {
                try? await Task.sleep(nanoseconds: UInt64(max(0.1, maxSeconds) * 1_000_000_000))
                self.finishWait()
            }
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                if hasReceivedLiveDiff {
                    cont.resume()
                } else {
                    waiter = cont
                }
            }
            timeoutTask.cancel()
        }

        private func finishWait() {
            if let cont = waiter {
                waiter = nil
                cont.resume()
            }
        }

        func snapshotConfigOptions() -> [[String: JSONValue]] {
            latestConfigOptions
        }

        private static func extractModelIDs(configOptions: [[String: JSONValue]], availableModels: [JSONValue]) -> [String] {
            if let modelOpt = configOptions.first(where: { $0["id"]?.stringValue == "model" }),
               let options = modelOpt["options"]?.arrayValue {
                let ids = options.compactMap { $0["value"]?.stringValue ?? $0["modelId"]?.stringValue }
                if !ids.isEmpty { return ids }
            }
            return availableModels.compactMap { $0["modelId"]?.stringValue ?? $0["id"]?.stringValue }
        }
    }

    /// Instant (<5ms) synchronous discovery using standard fallback PATH + local cache files.
    /// Guarantees `discoveredCLIs` (and previously cached Antigravity / CodeBuddy models) are populated
    /// immediately before async model enrichment completes.
    static func discoverFastSync(
        cacheStore: AgentModelCacheStore = .shared
    ) -> [DiscoveredAgentCLI] {
        let path = ShellPathResolver.fallbackPATH()
        let liveCodex = loadCodexCachedModels()
        let codexModels = liveCodex.isEmpty ? cacheStore.loadModels(for: .codex) : liveCodex
        let cachedAgy = cacheStore.loadModels(for: .antigravity)
        let cachedCodeBuddy = cacheStore.loadModels(for: .codebuddy)
        var found: [DiscoveredAgentCLI] = []
        for kind in AgentProviderKind.allCases {
            guard let executable = AgentEnvironmentBuilder.findExecutable(for: kind, in: path) else {
                continue
            }
            let models = buildModelList(
                for: kind,
                codexModels: codexModels,
                agyModels: cachedAgy,
                codeBuddyModels: cachedCodeBuddy
            )
            found.append(DiscoveredAgentCLI(kind: kind, executablePath: executable, models: models))
        }
        return found
    }

    static func discoverInstalled(
        cacheStore: AgentModelCacheStore = .shared,
        forceRefresh: Bool = false
    ) async -> [DiscoveredAgentCLI] {
        if forceRefresh {
            ProbeBackoffState.antigravity.reset()
            ProbeBackoffState.codebuddy.reset()
        }
        let path = await ShellPathResolver.shared.resolvedPATH()
        let codexModels = loadCodexCachedModels()
        if !codexModels.isEmpty {
            cacheStore.saveModels(codexModels, for: .codex)
        }
        async let agyModelsTask = loadAntigravityModelsIfLoggedIn(
            path: path,
            cacheStore: cacheStore,
            forceRefresh: forceRefresh
        )
        async let codeBuddyModelsTask = loadCodeBuddyModels(
            path: path,
            cacheStore: cacheStore,
            forceRefresh: forceRefresh
        )
        let agyModels = await agyModelsTask
        let codeBuddyModels = await codeBuddyModelsTask

        var found: [DiscoveredAgentCLI] = []
        for kind in AgentProviderKind.allCases {
            guard let executable = AgentEnvironmentBuilder.findExecutable(for: kind, in: path) else {
                continue
            }
            let resolvedCodex = codexModels.isEmpty ? cacheStore.loadModels(for: .codex) : codexModels
            let models = buildModelList(
                for: kind,
                codexModels: resolvedCodex,
                agyModels: agyModels,
                codeBuddyModels: codeBuddyModels
            )
            found.append(DiscoveredAgentCLI(kind: kind, executablePath: executable, models: models))
        }
        return found
    }

    private static func buildModelList(
        for kind: AgentProviderKind,
        codexModels: [AgentModelOption],
        agyModels: [AgentModelOption],
        codeBuddyModels: [AgentModelOption]
    ) -> [AgentModelOption] {
        switch kind {
        case .claude:
            return kind.defaultModels
        case .codex:
            guard !codexModels.isEmpty else { return kind.defaultModels }
            let defaultEfforts = codexModels.first?.efforts ?? ["low", "medium", "high", "xhigh", "max", "ultra"]
            return [AgentModelOption(id: "", name: Strings.AgentChat.modelDefault, efforts: defaultEfforts)] + codexModels
        case .antigravity:
            guard !agyModels.isEmpty else { return kind.defaultModels }
            // Default ("") lets agy pick its configured model without attaching an invalid effort suffix.
            return [AgentModelOption(id: "", name: Strings.AgentChat.modelDefault, efforts: [])] + agyModels
        case .codebuddy:
            guard !codeBuddyModels.isEmpty else { return kind.defaultModels }
            let combinedEfforts = AgentEffortDisplay.sort(codeBuddyModels.flatMap(\.efforts))
            let defaultEfforts = combinedEfforts.isEmpty
                ? ["minimal", "low", "medium", "high", "xhigh", "max"]
                : combinedEfforts
            return [AgentModelOption(id: "", name: Strings.AgentChat.modelDefault, efforts: defaultEfforts)] + codeBuddyModels
        }
    }

    /// Reads Codex's locally cached model catalog (~/.codex/models_cache.json) without spawning a process.
    static func loadCodexCachedModels(
        fileURL: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex/models_cache.json")
    ) -> [AgentModelOption] {
        guard let data = try? Data(contentsOf: fileURL),
              let root = try? JSONDecoder().decode(JSONValue.self, from: data),
              let rawModels = root["models"]?.arrayValue else {
            return []
        }
        var out: [AgentModelOption] = []
        for item in rawModels {
            guard item["visibility"]?.stringValue == "list",
                  let slug = item["slug"]?.stringValue, !slug.isEmpty else { continue }
            let rawName = item["display_name"]?.stringValue ?? slug
            let name = normalizeModelName(id: slug, name: rawName)
            let efforts = AgentEffortDisplay.sort(
                (item["supported_reasoning_levels"]?.arrayValue ?? [])
                    .compactMap { $0["effort"]?.stringValue?.lowercased() }
                    .filter { AgentEffortDisplay.validSet.contains($0) }
            )
            out.append(AgentModelOption(id: slug, name: name, efforts: efforts))
        }
        return sortModelsByFamilyAndCapability(out)
    }

    /// Detects whether Antigravity has an active local sign-in without triggering an OAuth browser popup.
    /// Checks oauth token file, auth state cache, and the most recent logs sorted by embedded timestamp.
    static func isAntigravityLoggedIn(
        homeURL: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/antigravity-cli"),
        fileManager: FileManager = .default
    ) -> Bool {
        let tokenURL = homeURL.appendingPathComponent("antigravity-oauth-token")
        if let attrs = try? fileManager.attributesOfItem(atPath: tokenURL.path),
           let size = attrs[.size] as? NSNumber,
           size.intValue > 0 {
            return true
        }

        let authStateURL = homeURL.appendingPathComponent("cache/acp-auth-state.json")
        if let stateText = try? String(contentsOf: authStateURL, encoding: .utf8) {
            let lowered = stateText.lowercased()
            if lowered.contains("\"authenticated\":true")
                || lowered.contains("\"authenticated\": true")
                || lowered.contains("\"loggedin\":true")
                || lowered.contains("\"logged_in\":true") {
                return true
            }
        }

        let logDir = homeURL.appendingPathComponent("log")
        guard let files = try? fileManager.contentsOfDirectory(atPath: logDir.path) else {
            return false
        }
        let timestampRegex = try? NSRegularExpression(pattern: #"\d{8}_\d{6}"#)
        let timestamped: [(name: String, stamp: String)] = files.compactMap { name in
            guard name.hasSuffix(".log") else { return nil }
            let range = NSRange(name.startIndex..<name.endIndex, in: name)
            if let match = timestampRegex?.firstMatch(in: name, range: range),
               let r = Range(match.range, in: name) {
                return (name, String(name[r]))
            }
            return (name, "")
        }
        let sorted = timestamped
            .sorted { lhs, rhs in
                if lhs.stamp != rhs.stamp { return lhs.stamp > rhs.stamp }
                return lhs.name > rhs.name
            }
            .prefix(12)

        for entry in sorted {
            let fileURL = logDir.appendingPathComponent(entry.name)
            if let text = try? String(contentsOf: fileURL, encoding: .utf8),
               text.contains("authenticated successfully") {
                return true
            }
        }
        return false
    }

    static func loadAntigravityModelsIfLoggedIn(
        path: String,
        cacheStore: AgentModelCacheStore = .shared,
        forceRefresh: Bool = false,
        timeoutSeconds: TimeInterval = 20.0
    ) async -> [AgentModelOption] {
        let cached = cacheStore.loadModels(for: .antigravity)
        guard isAntigravityLoggedIn(),
              let agyPath = AgentEnvironmentBuilder.findExecutable(named: "agy", in: path) else {
            return cached
        }
        if !forceRefresh, ProbeBackoffState.antigravity.isHolding() {
            return cached
        }
        if !forceRefresh,
           !cached.isEmpty,
           let updatedAt = cacheStore.updatedAt(for: .antigravity),
           Date().timeIntervalSince(updatedAt) < 600 {
            return cached
        }

        let probed: [AgentModelOption]? = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let result: [AgentModelOption]? = {
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: agyPath)
                    process.arguments = ["models"]
                    process.environment = AgentEnvironmentBuilder.build(resolvedPATH: path)
                    let pipe = Pipe()
                    process.standardOutput = pipe
                    process.standardError = FileHandle.nullDevice
                    process.standardInput = FileHandle.nullDevice

                    // Continuously drain stdout in the background so large output never deadlocks.
                    let bufferLock = NSLock()
                    var stdoutData = Data()
                    let readDone = DispatchGroup()
                    readDone.enter()
                    DispatchQueue.global(qos: .utility).async {
                        let handle = pipe.fileHandleForReading
                        while true {
                            let chunk = handle.availableData
                            if chunk.isEmpty { break }
                            bufferLock.withLock { stdoutData.append(chunk) }
                        }
                        readDone.leave()
                    }

                    let exitSem = DispatchSemaphore(value: 0)
                    process.terminationHandler = { _ in exitSem.signal() }
                    do {
                        try process.run()
                    } catch {
                        try? pipe.fileHandleForWriting.close()
                        try? pipe.fileHandleForReading.close()
                        return nil
                    }
                    try? pipe.fileHandleForWriting.close()

                    let waitResult = exitSem.wait(timeout: .now() + timeoutSeconds)
                    if waitResult == .timedOut {
                        let pid = process.processIdentifier
                        process.terminate()
                        if exitSem.wait(timeout: .now() + .milliseconds(500)) == .timedOut {
                            _ = Darwin.kill(pid, SIGKILL)
                            _ = exitSem.wait(timeout: .now() + .milliseconds(500))
                        }
                        _ = readDone.wait(timeout: .now() + .seconds(1))
                        try? pipe.fileHandleForReading.close()
                        return nil
                    }
                    _ = readDone.wait(timeout: .now() + .seconds(2))
                    try? pipe.fileHandleForReading.close()
                    guard process.terminationStatus == 0 else { return nil }
                    let raw = bufferLock.withLock { String(decoding: stdoutData, as: UTF8.self) }
                    let parsed = Self.parseAntigravityModels(raw)
                    return parsed.isEmpty ? nil : parsed
                }()
                continuation.resume(returning: result)
            }
        }

        if let probed, !probed.isEmpty {
            ProbeBackoffState.antigravity.recordSuccess()
            cacheStore.saveModels(probed, for: .antigravity)
            return probed
        }
        ProbeBackoffState.antigravity.recordFailure()
        return cached
    }

    static func probeCodeBuddyStatus(
        executablePath: String,
        path: String,
        forceRefresh: Bool = false,
        cacheStore: AgentModelCacheStore = .shared,
        timeoutSeconds: TimeInterval = 12.0
    ) async -> CodeBuddyProbeResult {
        let result = await CodeBuddyProbeCoordinator.shared.probe(
            executablePath: executablePath,
            path: path,
            forceRefresh: forceRefresh,
            timeoutSeconds: timeoutSeconds
        )
        if case .ready(let models) = result, !models.isEmpty {
            cacheStore.saveModels(models, for: .codebuddy)
        }
        return result
    }

    static func loadCodeBuddyModels(
        path: String,
        cacheStore: AgentModelCacheStore = .shared,
        forceRefresh: Bool = false,
        timeoutSeconds: TimeInterval = 12.0
    ) async -> [AgentModelOption] {
        let cached = cacheStore.loadModels(for: .codebuddy)
        guard let executable = AgentEnvironmentBuilder.findExecutable(for: .codebuddy, in: path) else {
            return cached
        }
        if !forceRefresh, ProbeBackoffState.codebuddy.isHolding() {
            return cached
        }
        if !forceRefresh,
           !cached.isEmpty,
           let updatedAt = cacheStore.updatedAt(for: .codebuddy),
           Date().timeIntervalSince(updatedAt) < 600 {
            return cached
        }

        let result = await probeCodeBuddyStatus(
            executablePath: executable,
            path: path,
            forceRefresh: forceRefresh,
            cacheStore: cacheStore,
            timeoutSeconds: timeoutSeconds
        )
        if case .ready(let models) = result, !models.isEmpty {
            return models
        }
        return cached
    }

    private static func runCodeBuddyACPProbe(
        executablePath: String,
        path: String,
        timeoutSeconds: TimeInterval
    ) async -> CodeBuddyProbeResult {
        let env = AgentEnvironmentBuilder.build(resolvedPATH: path)
        let collector = CodeBuddyProbeCollector()
        let client = JsonRpcClient(
            includeJsonRpcField: true,
            onNotify: { method, params in
                guard method == "session/update",
                      let update = params["update"]?.objectValue else { return }
                await collector.handleUpdate(update)
            }
        )

        do {
            try await client.start(
                executablePath: executablePath,
                arguments: ["--acp", "--no-session-persistence"],
                workingDirectory: FileManager.default.temporaryDirectory.path,
                environment: env
            )

            let created: JSONValue = try await withThrowingTaskGroup(of: JSONValue.self) { group in
                group.addTask {
                    _ = try await client.call(method: "initialize", params: [
                        "protocolVersion": .int(1),
                        "clientCapabilities": .object([
                            "fs": .object(["readTextFile": .bool(false), "writeTextFile": .bool(false)]),
                            "terminal": .bool(false)
                        ])
                    ])
                    return try await client.call(method: "session/new", params: [
                        "cwd": .string(FileManager.default.temporaryDirectory.path),
                        "mcpServers": .array([])
                    ])
                }
                group.addTask {
                    try await Task.sleep(nanoseconds: UInt64(max(1.0, timeoutSeconds) * 1_000_000_000))
                    await client.close()
                    throw PosixProcessError.spawnFailed("codebuddy", ETIMEDOUT)
                }
                let first = try await group.next()!
                group.cancelAll()
                return first
            }

            let initialConfig = created["configOptions"]?.arrayValue?.compactMap(\.objectValue) ?? []
            let initialModels = created["models"]?["availableModels"]?.arrayValue ?? []
            await collector.recordInitial(configOptions: initialConfig, availableModels: initialModels)
            // CodeBuddy pushes its live server model catalog via `config_option_update` ~0.5s after `session/new`.
            await collector.waitForLiveModels(maxSeconds: 2.2)

            let latestConfig = await collector.snapshotConfigOptions()
            await client.close()

            let parsed = parseCodeBuddyModels(
                configOptions: latestConfig.isEmpty ? initialConfig : latestConfig,
                availableModels: initialModels
            )
            return .ready(parsed)
        } catch {
            await client.close()
            if AgentErrorTranslator.classify(error.localizedDescription) == .authRequired {
                return .authRequired
            }
            return .failed
        }
    }

    static func parseCodeBuddyModels(
        configOptions: [[String: JSONValue]],
        availableModels: [JSONValue] = []
    ) -> [AgentModelOption] {
        let fallbackEfforts: [String] = {
            guard let effortOpt = configOptions.first(where: { opt in
                let id = opt["id"]?.stringValue ?? ""
                let cat = opt["category"]?.stringValue ?? ""
                return id != "model" && "\(id) \(cat)".range(
                    of: "thought|effort|reason",
                    options: [.regularExpression, .caseInsensitive]
                ) != nil
            }),
            let rawOpts = effortOpt["options"]?.arrayValue else {
                return []
            }
            return AgentEffortDisplay.sort(
                rawOpts.compactMap { ($0["value"]?.stringValue ?? $0.stringValue)?.lowercased() }
                    .filter { AgentEffortDisplay.validSet.contains($0) }
            )
        }()

        let rawItems: [JSONValue]
        if let modelOpt = configOptions.first(where: { $0["id"]?.stringValue == "model" }),
           let options = modelOpt["options"]?.arrayValue,
           !options.isEmpty {
            rawItems = options
        } else {
            rawItems = availableModels
        }

        var seen = Set<String>()
        var parsed: [(id: String, name: String, efforts: [String])] = []
        for item in rawItems {
            let id = (item["value"]?.stringValue ?? item["modelId"]?.stringValue ?? item["id"]?.stringValue ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, seen.insert(id).inserted else { continue }
            let rawName = item["name"]?.stringValue ?? id
            let normalizedName = normalizeModelName(id: id, name: rawName)
            let metaEfforts = item["_meta"]?["effortOptions"]?.arrayValue
            let efforts: [String]
            if let metaEfforts {
                efforts = AgentEffortDisplay.sort(
                    metaEfforts
                        .compactMap { ($0["value"]?.stringValue ?? $0.stringValue)?.lowercased() }
                        .filter { AgentEffortDisplay.validSet.contains($0) }
                )
            } else {
                efforts = fallbackEfforts
            }
            parsed.append((id: id, name: normalizedName, efforts: efforts))
        }

        // Disambiguate duplicate display names (e.g. `hy4.1-flash` vs `hy4.1-flash-paid` both named "Hy4.1 flash").
        var nameCounts: [String: Int] = [:]
        for entry in parsed {
            nameCounts[entry.name.lowercased(), default: 0] += 1
        }

        return parsed.map { entry in
            var finalName = entry.name
            if (nameCounts[entry.name.lowercased()] ?? 0) > 1 {
                let lowerID = entry.id.lowercased()
                let lowerName = entry.name.lowercased()
                if lowerID.hasSuffix("-paid") && !lowerName.contains("paid") {
                    finalName = "\(entry.name) (Paid)"
                } else if lowerID.hasSuffix("-free") && !lowerName.contains("free") {
                    finalName = "\(entry.name) (Free)"
                } else if lowerID.hasSuffix("-x") && !lowerName.hasSuffix("x") {
                    finalName = "\(entry.name) (X)"
                }
            }
            return AgentModelOption(id: entry.id, name: finalName, efforts: entry.efforts)
        }
    }

    static func parseAntigravityModels(_ output: String) -> [AgentModelOption] {
        let effortSuffixes = AgentEffortDisplay.canonicalOrder
        var orderedIDs: [String] = []
        var byBase: [String: (name: String, efforts: [String])] = [:]

        for rawLine in output.split(whereSeparator: \.isNewline) {
            let cols = rawLine.split(separator: "\t", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard cols.count == 2, !cols[0].isEmpty, !cols[1].isEmpty else { continue }
            let id = cols[0]
            let label = cols[1]
            var base = id
            var effort: String?
            for level in effortSuffixes {
                if id.hasSuffix("-\(level)") {
                    base = String(id.dropLast(level.count + 1))
                    effort = level
                    break
                }
            }
            if var existing = byBase[base] {
                if let effort, !existing.efforts.contains(effort) {
                    existing.efforts.append(effort)
                    byBase[base] = existing
                }
            } else {
                let cleanName = effort != nil
                    ? label.replacingOccurrences(of: #"\s*\([^)]*\)\s*$"#, with: "", options: .regularExpression)
                    : label
                orderedIDs.append(base)
                byBase[base] = (normalizeModelName(id: base, name: cleanName), effort.map { [$0] } ?? [])
            }
        }

        let parsed: [AgentModelOption] = orderedIDs.compactMap { id in
            guard let entry = byBase[id] else { return nil }
            return AgentModelOption(
                id: id,
                name: entry.name,
                efforts: AgentEffortDisplay.sort(entry.efforts)
            )
        }
        return sortModelsByFamilyAndCapability(parsed)
    }

    /// Preserves vendor-provided display names; supplements numeric version only when
    /// the display name is generic and lacks the version encoded in the model ID.
    static func normalizeModelName(id: String, name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return id }
        let versionRegex = try? NSRegularExpression(
            pattern: #"^(?:(?:claude-(?:fable|opus|sonnet|haiku)|gpt|step|glm)-|(?:deepseek|kimi|mimo|minimax)-[vkm])(\d+(?:[.-]\d{1,2})?)(?=$|[-_:])"#,
            options: [.caseInsensitive]
        )
        let idRange = NSRange(id.startIndex..<id.endIndex, in: id)
        guard let match = versionRegex?.firstMatch(in: id, range: idRange),
              let r = Range(match.range(at: 1), in: id) else {
            return trimmed
        }
        let version = String(id[r]).replacingOccurrences(of: "-", with: ".")
        let shownVersions = (try? NSRegularExpression(pattern: #"\d+(?:\.\d+)?"#))?
            .matches(in: trimmed, range: NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed))
            .compactMap { Range($0.range, in: trimmed).map { String(trimmed[$0]) } } ?? []
        if shownVersions.contains(version) {
            return trimmed
        }
        return "\(trimmed) \(version)"
    }

    /// Groups models by family in first-seen order, ranking higher-tier models first
    /// within each family (aligned with CatBox `byPrice`).
    static func sortModelsByFamilyAndCapability(_ models: [AgentModelOption]) -> [AgentModelOption] {
        guard models.count > 1 else { return models }
        func family(of id: String) -> String {
            let lower = id.lowercased()
            return lower.split(whereSeparator: { "-_.:".contains($0) }).first.map(String.init) ?? lower
        }
        func tierRank(of id: String) -> Double {
            let lower = id.lowercased()
            let tiers: [(String, Double)] = [
                ("fable|mythos", 40),
                ("carbon|^gemini-pro-orchestrator$", 22),
                ("opus", 20),
                ("orchestrator", 18),
                ("neon", 15),
                ("sonnet", 10),
                ("helium", 9),
                ("hydrogen", 7.5),
                ("mini|flash", 3),
                ("haiku", 1)
            ]
            for (pattern, score) in tiers {
                if lower.range(of: pattern, options: .regularExpression) != nil {
                    return score
                }
            }
            return -1
        }
        var familyOrder: [String] = []
        for m in models {
            let f = family(of: m.id)
            if !familyOrder.contains(f) { familyOrder.append(f) }
        }
        return models.enumerated()
            .sorted { a, b in
                let fa = familyOrder.firstIndex(of: family(of: a.element.id)) ?? 999
                let fb = familyOrder.firstIndex(of: family(of: b.element.id)) ?? 999
                if fa != fb { return fa < fb }
                let ra = tierRank(of: a.element.id)
                let rb = tierRank(of: b.element.id)
                if ra != rb { return ra > rb }
                return a.offset < b.offset
            }
            .map(\.element)
    }

    /// Launches the official CLI login command (e.g. `claude auth login` or `codex login`)
    /// so the user completes OAuth directly in their browser.
    static func launchLogin(for kind: AgentProviderKind) async -> Bool {
        guard let spec = kind.loginCommand else { return false }
        let path = await ShellPathResolver.shared.resolvedPATH()
        guard let executable = AgentEnvironmentBuilder.findExecutable(named: spec.binary, in: path) else {
            return false
        }
        let env = AgentEnvironmentBuilder.build(resolvedPATH: path)
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = spec.arguments
                process.environment = env
                process.currentDirectoryURL = FileManager.default.temporaryDirectory
                process.standardInput = FileHandle.nullDevice
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                do {
                    try process.run()
                    let pid = process.processIdentifier
                    AgentPidRegistry.shared.register(pid: pid, command: executable)
                    process.terminationHandler = { _ in
                        AgentPidRegistry.shared.unregister(pid: pid)
                    }
                    continuation.resume(returning: true)
                } catch {
                    continuation.resume(returning: false)
                }
            }
        }
    }

    static func parseVersionOutput(_ raw: String) -> String? {
        for line in raw.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if trimmed.count <= 42 {
                return trimmed
            }
            return String(trimmed.prefix(42)) + "…"
        }
        return nil
    }

    static func probeVersion(
        executablePath: String,
        path: String,
        timeoutSeconds: TimeInterval = 3.0
    ) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let version: String? = {
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: executablePath)
                    process.arguments = ["--version"]
                    process.environment = AgentEnvironmentBuilder.build(resolvedPATH: path)
                    let outPipe = Pipe()
                    let errPipe = Pipe()
                    process.standardOutput = outPipe
                    process.standardError = errPipe
                    process.standardInput = FileHandle.nullDevice

                    let bufferLock = NSLock()
                    var outData = Data()
                    var errData = Data()
                    let readGroup = DispatchGroup()
                    for (pipe, isErr) in [(outPipe, false), (errPipe, true)] {
                        readGroup.enter()
                        DispatchQueue.global(qos: .utility).async {
                            let handle = pipe.fileHandleForReading
                            while true {
                                let chunk = handle.availableData
                                if chunk.isEmpty { break }
                                bufferLock.withLock {
                                    if isErr { errData.append(chunk) } else { outData.append(chunk) }
                                }
                            }
                            readGroup.leave()
                        }
                    }

                    let exitSem = DispatchSemaphore(value: 0)
                    process.terminationHandler = { _ in exitSem.signal() }
                    do {
                        try process.run()
                    } catch {
                        try? outPipe.fileHandleForWriting.close()
                        try? errPipe.fileHandleForWriting.close()
                        try? outPipe.fileHandleForReading.close()
                        try? errPipe.fileHandleForReading.close()
                        return nil
                    }
                    try? outPipe.fileHandleForWriting.close()
                    try? errPipe.fileHandleForWriting.close()

                    if exitSem.wait(timeout: .now() + timeoutSeconds) == .timedOut {
                        let pid = process.processIdentifier
                        process.terminate()
                        if exitSem.wait(timeout: .now() + .milliseconds(500)) == .timedOut {
                            _ = Darwin.kill(pid, SIGKILL)
                            _ = exitSem.wait(timeout: .now() + .milliseconds(500))
                        }
                        _ = readGroup.wait(timeout: .now() + .seconds(1))
                        try? outPipe.fileHandleForReading.close()
                        try? errPipe.fileHandleForReading.close()
                        return nil
                    }
                    _ = readGroup.wait(timeout: .now() + .seconds(1))
                    try? outPipe.fileHandleForReading.close()
                    try? errPipe.fileHandleForReading.close()
                    let combined = bufferLock.withLock {
                        let primary = String(decoding: outData, as: UTF8.self)
                        return primary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? String(decoding: errData, as: UTF8.self)
                            : primary
                    }
                    return Self.parseVersionOutput(combined)
                }()
                continuation.resume(returning: version)
            }
        }
    }

    static func inspectCLIHealthSync() -> [AgentCLIHealthInfo] {
        let path = ShellPathResolver.fallbackPATH()
        return AgentProviderKind.allCases.map { kind in
            let exec = AgentEnvironmentBuilder.findExecutable(for: kind, in: path)
            let signedIn: Bool?
            if exec == nil {
                signedIn = nil
            } else if kind == .antigravity {
                signedIn = isAntigravityLoggedIn()
            } else if kind == .codebuddy {
                signedIn = CodeBuddyAuthCache.shared.lastKnownSignedIn
            } else {
                signedIn = nil
            }
            return AgentCLIHealthInfo(kind: kind, executablePath: exec, version: nil, isSignedIn: signedIn)
        }
    }

    static func inspectCLIHealth() async -> [AgentCLIHealthInfo] {
        let path = await ShellPathResolver.shared.resolvedPATH()
        return await withTaskGroup(of: AgentCLIHealthInfo.self) { group in
            for kind in AgentProviderKind.allCases {
                group.addTask {
                    let exec = AgentEnvironmentBuilder.findExecutable(for: kind, in: path)
                    let version: String?
                    if let exec {
                        version = await probeVersion(executablePath: exec, path: path)
                    } else {
                        version = nil
                    }
                    let signedIn: Bool?
                    if exec == nil {
                        signedIn = nil
                    } else if kind == .antigravity {
                        signedIn = isAntigravityLoggedIn()
                    } else if kind == .codebuddy, let exec {
                        let status = await probeCodeBuddyStatus(executablePath: exec, path: path)
                        switch status {
                        case .ready: signedIn = true
                        case .authRequired: signedIn = false
                        case .failed: signedIn = CodeBuddyAuthCache.shared.lastKnownSignedIn
                        }
                    } else {
                        signedIn = nil
                    }
                    return AgentCLIHealthInfo(
                        kind: kind,
                        executablePath: exec,
                        version: version,
                        isSignedIn: signedIn
                    )
                }
            }
            var byKind: [AgentProviderKind: AgentCLIHealthInfo] = [:]
            for await info in group {
                byKind[info.kind] = info
            }
            return AgentProviderKind.allCases.compactMap { byKind[$0] }
        }
    }
}

enum AgentErrorTranslator {
    static let sessionLostRegex = try! NSRegularExpression(
        pattern: #"no conversation found|(?:session|trajectory|thread|conversation)[^\n]{0,40}not found|could not find (?:session|trajectory|thread|conversation)"#,
        options: [.caseInsensitive]
    )

    private static let compiledClassificationPatterns: [(AgentErrorKind, NSRegularExpression)] = {
        let specs: [(AgentErrorKind, String)] = [
            (.rateLimit, #"usage limit|hit your ([\w-]+ ){0,3}limit|limit reached|quota|resource_?exhausted|out of credits|credit balance|insufficient[_ ]?(?:quota|credits)|credits? (?:exhausted|insufficient)|usageLimitExceeded|额度不足|配额"#),
            (.authRequired, #"\b401\b|unauthori[sz]ed|not logged in|log ?in (again|required)|please (run )?/?login|invalid (api )?key|authentication|oauth token|token (has )?expired|session expired|sign in"#),
            (.modelUnavailable, #"model[^.\n]{0,40}(not (found|available|supported)|does not exist|unsupported|no access|not allowed)|(invalid|unknown|unsupported) model|model_not_found"#),
            (.sessionLost, #"no conversation found|(?:session|trajectory|thread|conversation)[^\n]{0,40}not found|could not find (?:session|trajectory|thread|conversation)"#),
            (.busy, #"\b(429|529|503)\b|rate.?limit|too many requests|overloaded|server (is )?busy|capacity"#),
            (.network, #"ECONNRESET|ETIMEDOUT|ENOTFOUND|EAI_AGAIN|ECONNREFUSED|socket hang up|fetch failed|network (error|is unreachable)"#)
        ]
        return specs.compactMap { kind, pattern in
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
            return (kind, regex)
        }
    }()

    static func isSessionLost(_ text: String) -> Bool {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return sessionLostRegex.firstMatch(in: text, range: range) != nil
    }

    static func classify(_ raw: String) -> AgentErrorKind? {
        let range = NSRange(raw.startIndex..<raw.endIndex, in: raw)
        for (kind, regex) in compiledClassificationPatterns {
            if regex.firstMatch(in: raw, range: range) != nil {
                return kind
            }
        }
        return nil
    }

    static func friendlyMessage(
        raw: String,
        kind knownKind: AgentErrorKind? = nil,
        agentName: String = "",
        resetAt: Date? = nil
    ) -> String {
        let kind = knownKind ?? classify(raw)
        guard let kind else {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? Strings.AgentChat.errorGeneric : String(trimmed.prefix(300))
        }
        switch kind {
        case .rateLimit:
            if let resetAt, resetAt > Date() {
                let formatter = DateFormatter()
                formatter.timeStyle = .short
                formatter.dateStyle = Calendar.current.isDateInToday(resetAt) ? .none : .short
                return Strings.AgentChat.errorRateLimitReset(formatter.string(from: resetAt))
            }
            return Strings.AgentChat.errorRateLimit
        case .authRequired:
            return agentName.isEmpty
                ? Strings.AgentChat.errorAuthRequired
                : "\(agentName): \(Strings.AgentChat.errorAuthRequired)"
        case .modelUnavailable:
            return Strings.AgentChat.errorModelUnavailable
        case .sessionLost:
            return Strings.AgentChat.errorSessionLost
        case .busy:
            return Strings.AgentChat.errorBusy
        case .network:
            return Strings.AgentChat.errorNetwork
        }
    }
}
