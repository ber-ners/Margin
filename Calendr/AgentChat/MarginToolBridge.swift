//
//  MarginToolBridge.swift
//  Calendr
//
//  Runs an internal, ephemeral loopback JSON-RPC bridge backed directly by
//  MarginAgentService so the built-in AI assistant can inspect schedules,
//  preview plans, create/move time blocks, and report undoable operation IDs
//  with zero manual setup by the user.
//  Public macOS APIs only.
//

import Foundation
import Security

final class MarginToolBridge {
    private let serviceProvider: () -> MarginAgentService?
    private let allowDeleteProvider: () -> Bool
    private let cliPathProvider: () -> String
    private let workspaceDirectory: URL

    private var server: AgentIPCServer?
    private var sessionToken: String?
    private let lock = NSLock()
    private var _onActionIntercepted: (@MainActor (MarginActionCardData) -> Void)?
    var onActionIntercepted: (@MainActor (MarginActionCardData) -> Void)? {
        get { lock.withLock { _onActionIntercepted } }
        set { lock.withLock { _onActionIntercepted = newValue } }
    }

    init(
        serviceProvider: @escaping () -> MarginAgentService?,
        allowDeleteProvider: @escaping () -> Bool,
        cliPathProvider: @escaping () -> String = {
            Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/marginctl").path
        },
        workspaceDirectory: URL = BuildConfig.dataRootURL
            .appendingPathComponent("agent-chat", isDirectory: true)
            .appendingPathComponent("workspace", isDirectory: true)
    ) {
        self.serviceProvider = serviceProvider
        self.allowDeleteProvider = allowDeleteProvider
        self.cliPathProvider = cliPathProvider
        self.workspaceDirectory = workspaceDirectory
    }

    struct ConnectionContext: Sendable {
        let workingDirectory: String
        let environmentExtras: [String: String]
        let systemNotes: String
    }

    /// Starts the ephemeral internal loopback endpoint on demand and returns
    /// the environment variables + concise Margin operational instructions to
    /// inject into the spawned local CLI agent.
    func prepareContext() async -> ConnectionContext {
        try? FileManager.default.createDirectory(at: workspaceDirectory, withIntermediateDirectories: true)

        let port = await ensureServerPort()
        let token = lock.withLock { sessionToken }
        let cliPath = cliPathProvider()
        let hasCLI = FileManager.default.isExecutableFile(atPath: cliPath)

        var extras: [String: String] = [:]
        if let port, let token {
            extras["MARGIN_AGENT_URL"] = "http://127.0.0.1:\(port)"
            extras["MARGIN_AGENT_TOKEN"] = token
        }
        if hasCLI {
            extras["MARGINCTL_BIN"] = cliPath
        }

        let notes = Self.buildSystemNotes(
            cliPath: hasCLI ? cliPath : nil,
            allowDelete: allowDeleteProvider()
        )

        return ConnectionContext(
            workingDirectory: workspaceDirectory.path,
            environmentExtras: extras,
            systemNotes: notes
        )
    }

    var isServerRunning: Bool {
        lock.withLock { server != nil }
    }

    func stop() {
        lock.withLock {
            server?.stop()
            server = nil
            sessionToken = nil
        }
    }

    private func ensureServerPort() async -> Int? {
        if let existingPort = lock.withLock({ server?.boundPort }) {
            return existingPort
        }

        let token: String = lock.withLock {
            if let existing = sessionToken { return existing }
            let generated = Self.generateToken()
            sessionToken = generated
            return generated
        }

        let startedServer: AgentIPCServer? = lock.withLock {
            if let existing = server { return existing }
            do {
                let ipc = try AgentIPCServer(
                    tokenProvider: { token },
                    policyProvider: { [weak self] in
                        AgentIntegrationPolicy(
                            enabled: true,
                            accessMode: .readWrite,
                            allowDelete: self?.allowDeleteProvider() ?? false,
                            port: AgentIntegrationPolicy.defaultPortForBuild
                        )
                    },
                    port: 0, // Ephemeral loopback port owned exclusively by the built-in chat assistant.
                    defaultActor: "builtin-chat",
                    handlerQueue: .main,
                    statusHandler: { _ in }
                )
                ipc.configure { [weak self] method, params, actor in
                    guard let self, let service = self.serviceProvider() else {
                        throw AgentServiceError(code: .invalidState, message: "Margin service is unavailable")
                    }
                    let result = try service.handle(method: method, params: params, actor: actor)
                    if let card = MarginActionCardBuilder.build(method: method, params: params, result: result) {
                        let callback = self.onActionIntercepted
                        if let callback {
                            Task { @MainActor in
                                callback(card)
                            }
                        }
                    }
                    return result
                }
                try ipc.start()
                self.server = ipc
                return ipc
            } catch {
                NSLog("MarginToolBridge failed to start internal loopback server: %@", error.localizedDescription)
                return nil
            }
        }

        guard let startedServer else { return nil }
        for _ in 0..<25 {
            if let port = startedServer.boundPort {
                return port
            }
            try? await Task.sleep(nanoseconds: 40_000_000)
        }
        return startedServer.boundPort
    }

    private static func generateToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = bytes.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, $0.count, $0.baseAddress!) }
        if status == errSecSuccess {
            return bytes.map { String(format: "%02x", $0) }.joined()
        }
        // Fallback to two UUIDv4 values (256 bits) if SecRandomCopyBytes fails unexpectedly.
        return (UUID().uuidString + UUID().uuidString).replacingOccurrences(of: "-", with: "").lowercased()
    }

    /// Builds a concise, bounded live snapshot from MarginAgentService for `@context` mentions.
    @MainActor
    func snapshotLiveContext(for kinds: [AgentContextMentionKind], now: Date = Date()) -> String {
        guard !kinds.isEmpty, let service = serviceProvider() else { return "" }
        let dayFormatter = DateFormatter()
        dayFormatter.locale = Locale(identifier: "en_US_POSIX")
        dayFormatter.dateFormat = "yyyy-MM-dd"
        let todayStr = dayFormatter.string(from: now)
        let weekAgo = Calendar.current.date(byAdding: .day, value: -6, to: now) ?? now
        let weekAgoStr = dayFormatter.string(from: weekAgo)

        var sections: [String] = []
        for kind in kinds {
            switch kind {
            case .today:
                let events = try? service.handle(method: "events.list", params: ["from": .string(todayStr), "to": .string(todayStr)], actor: "builtin-chat").response.data
                let blocks = try? service.handle(method: "blocks.list", params: ["from": .string(todayStr), "to": .string(todayStr)], actor: "builtin-chat").response.data
                let tasks = try? service.handle(method: "tasks.list", params: ["bucket": .string("today")], actor: "builtin-chat").response.data
                let chunk = [
                    events.map { "events: \($0.compactJSONString)" },
                    blocks.map { "blocks: \($0.compactJSONString)" },
                    tasks.map { "todayTasks: \($0.compactJSONString)" }
                ].compactMap { $0 }.joined(separator: "\n")
                if !chunk.isEmpty {
                    sections.append("### @today (\(todayStr))\n\(String(chunk.prefix(1600)))")
                }
            case .inbox:
                let inboxTasks = try? service.handle(method: "tasks.list", params: ["bucket": .string("inbox")], actor: "builtin-chat").response.data
                let captures = try? service.handle(method: "captures.list", params: [:], actor: "builtin-chat").response.data
                let chunk = [
                    inboxTasks.map { "inboxTasks: \($0.compactJSONString)" },
                    captures.map { "captures: \($0.compactJSONString)" }
                ].compactMap { $0 }.joined(separator: "\n")
                if !chunk.isEmpty {
                    sections.append("### @inbox\n\(String(chunk.prefix(1400)))")
                }
            case .focus:
                if let res = try? service.handle(method: "analytics.summary", params: ["from": .string(weekAgoStr), "to": .string(todayStr)], actor: "builtin-chat").response.data {
                    sections.append("### @focus (\(weekAgoStr)..\(todayStr))\n\(String(res.compactJSONString.prefix(1200)))")
                }
            case .lists:
                if let res = try? service.handle(method: "lists.list", params: [:], actor: "builtin-chat").response.data {
                    sections.append("### @lists\n\(String(res.compactJSONString.prefix(1000)))")
                }
            }
        }
        guard !sections.isEmpty else { return "" }
        return "[Margin Live Context]\n" + sections.joined(separator: "\n\n")
    }

    @MainActor
    func undoLatestOperation() -> (success: Bool, summary: String) {
        guard let service = serviceProvider() else {
            return (false, Strings.AgentChat.errorGeneric)
        }
        guard let history = try? service.handle(method: "history.list", params: ["limit": .int(5)], actor: "builtin-chat").response.data,
              let ops = history["operations"]?.arrayValue,
              let latest = ops.first(where: { $0["isUndone"]?.boolValue != true }),
              let opID = latest["operationId"]?.stringValue ?? latest["id"]?.stringValue else {
            return (false, Strings.AgentChat.errorGeneric)
        }
        do {
            // Direct user-initiated /undo acts as "system" so it succeeds regardless of allowDelete or actor origin.
            _ = try service.handle(method: "undo.apply", params: ["operationId": .string(opID)], actor: "system")
            let label = latest["summary"]?.stringValue ?? opID
            return (true, "\(Strings.AgentChat.cardUndone): \(label)")
        } catch {
            return (false, error.localizedDescription)
        }
    }

    @MainActor
    func applyPreviewPlan(rawParamsJSON: String) throws -> MarginActionCardData {
        guard let service = serviceProvider() else {
            throw AgentServiceError(code: .invalidState, message: "Margin service is unavailable")
        }
        guard let data = rawParamsJSON.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(JSONValue.self, from: data),
              var params = decoded.objectValue else {
            throw AgentServiceError(code: .invalidParams, message: "Invalid preview plan payload")
        }
        params["requestId"] = .string(UUID().uuidString)
        let result = try service.handle(method: "plan.apply", params: params, actor: "builtin-chat")
        if let card = MarginActionCardBuilder.build(method: "plan.apply", params: params, result: result) {
            return card
        }
        return MarginActionCardData(
            kind: .writeResult,
            state: .applied,
            title: Strings.AgentChat.cardPlanApplied,
            method: "plan.apply",
            entries: [],
            operationID: result.response.operationId?.uuidString
        )
    }

    @MainActor
    func undoOperation(operationID: String) throws {
        guard let service = serviceProvider() else {
            throw AgentServiceError(code: .invalidState, message: "Margin service is unavailable")
        }
        // User-clicked Undo card is an explicit local user action ("system") and must succeed
        // regardless of external allowDelete or which actor wrote the operation.
        _ = try service.handle(
            method: "undo.apply",
            params: ["operationId": .string(operationID)],
            actor: "system"
        )
    }

    /// Generates a lightweight local-time anchor prepended to turns when time advances
    /// across sessions/hours/days so long-lived CLI processes never rely on stale startup time.
    static func dynamicTimeAnchor(now: Date = Date(), timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm (EEEE)"
        return "[Current local time: \(formatter.string(from: now)) \(timeZone.identifier)]"
    }

    private static func buildSystemNotes(cliPath: String?, allowDelete: Bool) -> String {
        let nowText = ISO8601DateFormatter().string(from: Date())
        let tz = TimeZone.current.identifier
        var lines: [String] = [
            "You are the built-in scheduling and task assistant inside Margin (native macOS time-blocking app).",
            "Current local time: \(nowText) (TimeZone: \(tz)). Reply in the same language the user writes in."
        ]

        if let cliPath {
            lines += [
                "Use the bundled Margin CLI via `\"$MARGINCTL_BIN\"` (path: `\(cliPath)`) with `--json` to inspect and manage the user's real Margin workspace.",
                "Authentication (`MARGIN_AGENT_URL` and `MARGIN_AGENT_TOKEN`) is already pre-configured in your environment; never ask the user to configure tokens.",
                "Key commands: `status`, `lists list`, `tasks list`, `events list`, `blocks list`, `captures list`, `analytics summary`, `plan preview`, `plan apply --request-id <uuid>`, `history`, `undo <operationId>`.",
                "Operational rules:",
                "1. Always inspect live schedule/tasks/blocks before proposing a plan. Never touch SQLite directly.",
                "2. Before creating/moving multiple items or rescheduling, run `plan preview` first, summarize proposed changes and any schedule conflicts clearly, and ask the user for confirmation before calling `plan apply` unless the user explicitly asked for a single direct creation/edit.",
                "3. Always include the returned `operationId` after any write so the user can undo it.",
                allowDelete
                    ? "4. Deletions are enabled, but always ask explicit confirmation before deleting anything."
                    : "4. Deletions are disabled by safety policy; do not attempt delete commands."
            ]
        } else {
            lines.append("Note: `marginctl` executable was not found in the app bundle; answer scheduling questions helpfully without modifying local files.")
        }

        return lines.joined(separator: "\n")
    }
}
