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

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .antigravity: return "Antigravity"
        }
    }

    var executableName: String {
        switch self {
        case .claude: return "claude"
        case .codex: return "codex"
        case .antigravity: return "agy"
        }
    }

    var loginCommand: (binary: String, arguments: [String])? {
        switch self {
        case .claude: return ("claude", ["auth", "login"])
        case .codex: return ("codex", ["login"])
        case .antigravity: return nil
        }
    }

    var defaultModels: [AgentModelOption] {
        switch self {
        case .claude:
            return [
                AgentModelOption(id: "", name: Strings.AgentChat.modelDefault, efforts: ["low", "medium", "high", "max"]),
                AgentModelOption(id: "sonnet", name: "Sonnet", efforts: ["low", "medium", "high", "max"]),
                AgentModelOption(id: "opus", name: "Opus", efforts: ["low", "medium", "high", "max"]),
                AgentModelOption(id: "haiku", name: "Haiku", efforts: ["low", "medium", "high"])
            ]
        case .codex:
            return [
                AgentModelOption(id: "", name: Strings.AgentChat.modelDefault, efforts: ["low", "medium", "high", "xhigh"])
            ]
        case .antigravity:
            return [
                AgentModelOption(id: "", name: Strings.AgentChat.modelDefault, efforts: ["low", "medium", "high", "xhigh"])
            ]
        }
    }
}

struct AgentModelOption: Equatable, Hashable, Codable, Identifiable, Sendable {
    let id: String
    let name: String
    let efforts: [String]
}

struct DiscoveredAgentCLI: Equatable, Identifiable, Sendable {
    let kind: AgentProviderKind
    let executablePath: String
    let models: [AgentModelOption]

    var id: AgentProviderKind { kind }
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

        let semaphore = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in semaphore.signal() }

        do {
            try process.run()
        } catch {
            return nil
        }

        let waitResult = semaphore.wait(timeout: .now() + .seconds(4))
        if waitResult == .timedOut {
            process.terminate()
            return nil
        }

        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        guard process.terminationStatus == 0 else { return nil }
        let raw = String(decoding: data, as: UTF8.self)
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
        "ELECTRON_RUN_AS_NODE"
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

    /// Instant (<5ms) synchronous discovery using standard fallback PATH + local cache files.
    /// Guarantees `discoveredCLIs` is populated immediately before async model enrichment completes.
    static func discoverFastSync() -> [DiscoveredAgentCLI] {
        let path = ShellPathResolver.fallbackPATH()
        let codexModels = loadCodexCachedModels()
        var found: [DiscoveredAgentCLI] = []
        for kind in AgentProviderKind.allCases {
            guard let executable = AgentEnvironmentBuilder.findExecutable(named: kind.executableName, in: path) else {
                continue
            }
            let models: [AgentModelOption]
            switch kind {
            case .claude:
                models = kind.defaultModels
            case .codex:
                models = codexModels.isEmpty
                    ? kind.defaultModels
                    : [AgentModelOption(id: "", name: Strings.AgentChat.modelDefault, efforts: ["low", "medium", "high", "xhigh"])] + codexModels
            case .antigravity:
                models = kind.defaultModels
            }
            found.append(DiscoveredAgentCLI(kind: kind, executablePath: executable, models: models))
        }
        return found
    }

    static func discoverInstalled() async -> [DiscoveredAgentCLI] {
        let path = await ShellPathResolver.shared.resolvedPATH()
        let codexModels = loadCodexCachedModels()
        let agyModels = await loadAntigravityModelsIfLoggedIn(path: path)

        var found: [DiscoveredAgentCLI] = []
        for kind in AgentProviderKind.allCases {
            guard let executable = AgentEnvironmentBuilder.findExecutable(named: kind.executableName, in: path) else {
                continue
            }
            let models: [AgentModelOption]
            switch kind {
            case .claude:
                models = kind.defaultModels
            case .codex:
                models = codexModels.isEmpty ? kind.defaultModels : [AgentModelOption(id: "", name: Strings.AgentChat.modelDefault, efforts: ["low", "medium", "high", "xhigh"])] + codexModels
            case .antigravity:
                models = agyModels.isEmpty ? kind.defaultModels : [AgentModelOption(id: "", name: Strings.AgentChat.modelDefault, efforts: ["low", "medium", "high", "xhigh"])] + agyModels
            }
            found.append(DiscoveredAgentCLI(kind: kind, executablePath: executable, models: models))
        }
        return found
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
        let validEfforts: Set<String> = ["low", "medium", "high", "xhigh", "max"]
        var out: [AgentModelOption] = []
        for item in rawModels {
            guard item["visibility"]?.stringValue == "list",
                  let slug = item["slug"]?.stringValue, !slug.isEmpty else { continue }
            let name = item["display_name"]?.stringValue ?? slug
            let efforts = (item["supported_reasoning_levels"]?.arrayValue ?? [])
                .compactMap { $0["effort"]?.stringValue }
                .filter { validEfforts.contains($0) }
            out.append(AgentModelOption(id: slug, name: name, efforts: efforts))
        }
        return out
    }

    /// Only probes `agy models` if Antigravity logs show a prior successful login,
    /// avoiding triggering an unexpected browser OAuth popup for logged-out users.
    static func isAntigravityLoggedIn(
        homeURL: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/antigravity-cli")
    ) -> Bool {
        let logDir = homeURL.appendingPathComponent("log")
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: logDir.path) else {
            return false
        }
        let sorted = files.filter { $0.hasSuffix(".log") }.sorted(by: >).prefix(8)
        for name in sorted {
            let fileURL = logDir.appendingPathComponent(name)
            if let text = try? String(contentsOf: fileURL, encoding: .utf8),
               text.contains("authenticated successfully") {
                return true
            }
        }
        return false
    }

    private static func loadAntigravityModelsIfLoggedIn(path: String) async -> [AgentModelOption] {
        guard isAntigravityLoggedIn(),
              let agyPath = AgentEnvironmentBuilder.findExecutable(named: "agy", in: path) else {
            return []
        }
        return await Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: agyPath)
            process.arguments = ["models"]
            process.environment = AgentEnvironmentBuilder.build(resolvedPATH: path)
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            process.standardInput = FileHandle.nullDevice

            let sem = DispatchSemaphore(value: 0)
            process.terminationHandler = { _ in sem.signal() }
            do { try process.run() } catch { return [] }
            if sem.wait(timeout: .now() + .seconds(5)) == .timedOut {
                process.terminate()
                return []
            }
            guard process.terminationStatus == 0 else { return [] }
            let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            return Self.parseAntigravityModels(output)
        }.value
    }

    static func parseAntigravityModels(_ output: String) -> [AgentModelOption] {
        let effortOrder = ["low", "medium", "high", "xhigh", "max"]
        var orderedIDs: [String] = []
        var byBase: [String: (name: String, efforts: [String])] = [:]

        for rawLine in output.split(whereSeparator: \.isNewline) {
            let cols = rawLine.split(separator: "\t", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard cols.count == 2, !cols[0].isEmpty, !cols[1].isEmpty else { continue }
            let id = cols[0]
            let label = cols[1]
            var base = id
            var effort: String?
            for level in effortOrder {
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
                byBase[base] = (cleanName, effort.map { [$0] } ?? [])
            }
        }

        return orderedIDs.compactMap { id in
            guard let entry = byBase[id] else { return nil }
            let sortedEfforts = entry.efforts.sorted {
                (effortOrder.firstIndex(of: $0) ?? 99) < (effortOrder.firstIndex(of: $1) ?? 99)
            }
            return AgentModelOption(id: id, name: entry.name, efforts: sortedEfforts)
        }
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
                    continuation.resume(returning: true)
                } catch {
                    continuation.resume(returning: false)
                }
            }
        }
    }
}

enum AgentErrorTranslator {
    static let sessionLostRegex = try! NSRegularExpression(
        pattern: #"no conversation found|(?:session|trajectory|thread|conversation)[^\n]{0,40}not found|could not find (?:session|trajectory|thread|conversation)"#,
        options: [.caseInsensitive]
    )

    static func isSessionLost(_ text: String) -> Bool {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return sessionLostRegex.firstMatch(in: text, range: range) != nil
    }

    static func classify(_ raw: String) -> AgentErrorKind? {
        let patterns: [(AgentErrorKind, String)] = [
            (.rateLimit, #"usage limit|hit your ([\w-]+ ){0,3}limit|limit reached|quota|resource_?exhausted|out of credits|credit balance|insufficient_quota|usageLimitExceeded"#),
            (.authRequired, #"\b401\b|unauthori[sz]ed|not logged in|log ?in (again|required)|please (run )?/?login|invalid (api )?key|authentication|oauth token|token (has )?expired|session expired|sign in"#),
            (.modelUnavailable, #"model[^.\n]{0,40}(not (found|available|supported)|does not exist|unsupported|no access|not allowed)|(invalid|unknown|unsupported) model|model_not_found"#),
            (.sessionLost, #"no conversation found|(?:session|trajectory|thread|conversation)[^\n]{0,40}not found|could not find (?:session|trajectory|thread|conversation)"#),
            (.busy, #"\b(429|529|503)\b|rate.?limit|too many requests|overloaded|server (is )?busy|capacity"#),
            (.network, #"ECONNRESET|ETIMEDOUT|ENOTFOUND|EAI_AGAIN|ECONNREFUSED|socket hang up|fetch failed|network (error|is unreachable)"#)
        ]
        let range = NSRange(raw.startIndex..<raw.endIndex, in: raw)
        for (kind, pattern) in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
               regex.firstMatch(in: raw, range: range) != nil {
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
