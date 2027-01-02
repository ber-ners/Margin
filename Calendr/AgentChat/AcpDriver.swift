//
//  AcpDriver.swift
//  Calendr
//
//  Native Swift driver for Agent Client Protocol (ACP) CLI agents such as
//  Antigravity (`agy acp`) and CodeBuddy (`codebuddy --acp`). Handles
//  percent-encoded cwd verification, session/load replay draining,
//  level/config model retuning, permission requests, and prompt settle
//  detection for background tasks.
//  Public macOS APIs only.
//

import Foundation

actor AcpDriver: AgentDriver {
    enum TuneMode: Sendable {
        case levelSuffix // e.g. agy: gemini-4-neon-high via session/set_model
        case configOption // standard ACP session/set_config_option
    }

    nonisolated let kind: AgentProviderKind
    nonisolated let events: AsyncStream<AgentEvent>

    private let eventBuffer: CoalescingAgentEventBuffer
    private let config: AgentDriverConfig
    private let extraArguments: [String]
    private let tuneMode: TuneMode
    private let driverInstanceID = String(UUID().uuidString.prefix(8)).lowercased()

    private var rpc: JsonRpcClient?
    private(set) var nativeSessionID: String?
    private var currentModel: String?
    private var currentEffort: String?
    private var configOptions: [[String: JSONValue]] = []

    private var isLoadingHistory = false
    private var lastLoadNotifyAt = Date.distantPast
    private var hasSentNotes = false
    private var isPrompting = false
    private var promptSeq = 0
    private var settlingPromptSeq: Int?
    private var promptHasAIOutput = false
    private var activeToolIDs = Set<String>()
    private var toolTitlesByID: [String: String] = [:]
    private var thinkingMessageKey: Int?
    private var promptSettleTask: Task<Void, Never>?
    private var activePromptTask: Task<Void, Never>?
    private var pendingRetune = false
    private var messageCounter = 0

    private struct PendingAsk {
        let continuation: CheckedContinuation<JSONValue, Error>
        let optionIDToWireID: [String: String]
        let isStrange: Bool
    }
    private var pendingAsks: [String: PendingAsk] = [:]

    init(
        config: AgentDriverConfig,
        extraArguments: [String]? = nil,
        tuneMode: TuneMode = .levelSuffix
    ) {
        self.kind = config.kind
        self.config = config
        self.extraArguments = extraArguments ?? (config.askBeforeAct ? ["acp"] : ["acp", "--dangerously-skip-permissions"])
        self.tuneMode = tuneMode
        self.nativeSessionID = config.resumeSessionID
        self.currentModel = config.model
        self.currentEffort = config.effort
        let buffer = CoalescingAgentEventBuffer()
        self.eventBuffer = buffer
        self.events = buffer.stream
    }

    func start() async throws {
        let client = JsonRpcClient(
            includeJsonRpcField: true,
            onNotify: { [weak self] method, params in
                await self?.handleNotify(method: method, params: params)
            },
            onRequest: { [weak self] method, params, reqID in
                guard let self else { throw PosixProcessError.processNotRunning }
                return try await self.handleRequest(method: method, params: params, requestID: reqID)
            },
            onNonJSON: { [weak self] line in
                Task { await self?.emit(.log("ACP non-JSON: \(line.prefix(240))")) }
            },
            onExit: { [weak self] info in
                Task { await self?.handleExit(info) }
            }
        )

        try await client.start(
            executablePath: config.executablePath,
            arguments: extraArguments,
            workingDirectory: config.workingDirectory,
            environment: config.environment
        )
        self.rpc = client

        let initResult = try await client.call(method: "initialize", params: [
            "protocolVersion": .int(1),
            "clientCapabilities": .object([
                "fs": .object(["readTextFile": .bool(false), "writeTextFile": .bool(false)]),
                "terminal": .bool(false)
            ])
        ])
        let caps = initResult["agentCapabilities"]?.objectValue ?? [:]
        let supportsLoad = caps["loadSession"]?.boolValue == true || caps["load_session"]?.boolValue == true
        let supportsList = caps["sessionCapabilities"]?["list"] != nil

        var loadedExisting = false
        if let resumeID = nativeSessionID, !resumeID.isEmpty, supportsLoad {
            var cwdMismatch = false
            if supportsList,
               let listRes = try? await client.call(method: "session/list", params: [:]),
               let sessions = listRes["sessions"]?.arrayValue,
               let hit = sessions.first(where: { $0["sessionId"]?.stringValue == resumeID }),
               let hitCwd = hit["cwd"]?.stringValue, !hitCwd.isEmpty {
                if !Self.sameDirectory(hitCwd, config.workingDirectory) {
                    cwdMismatch = true
                    emit(.freshFallback("Session \(resumeID) is bound to another directory"))
                }
            }

            if !cwdMismatch {
                isLoadingHistory = true
                lastLoadNotifyAt = Date()
                do {
                    let loaded = try await client.call(method: "session/load", params: [
                        "sessionId": .string(resumeID),
                        "cwd": .string(config.workingDirectory),
                        "mcpServers": .array([])
                    ])
                    captureConfigOptions(from: loaded)
                    // Drain asynchronous history replay notifications before unlocking live stream.
                    await drainLoadReplays()
                    loadedExisting = true
                } catch {
                    emit(.freshFallback("\(resumeID): \(error.localizedDescription)"))
                }
                isLoadingHistory = false
            }
        }

        if !loadedExisting {
            let created = try await client.call(method: "session/new", params: [
                "cwd": .string(config.workingDirectory),
                "mcpServers": .array([])
            ])
            captureConfigOptions(from: created)
            if let sid = created["sessionId"]?.stringValue, !sid.isEmpty {
                nativeSessionID = sid
                emit(.nativeSessionID(sid))
            }
        }

        await applyTune()
    }

    func send(_ text: String) async throws {
        guard let rpc, let sessionID = nativeSessionID else {
            throw PosixProcessError.processNotRunning
        }

        // Guard against overlapping session/prompt RPCs if a previous prompt is still lingering.
        if let existingTask = activePromptTask {
            await rpc.notify(method: "session/cancel", params: ["sessionId": .string(sessionID)])
            existingTask.cancel()
            activePromptTask = nil
        }

        promptSettleTask?.cancel()
        promptSettleTask = nil
        settlingPromptSeq = nil
        activeToolIDs.removeAll()
        toolTitlesByID.removeAll()
        thinkingMessageKey = nil
        if pendingRetune {
            pendingRetune = false
            await applyTune()
        }

        messageCounter += 1
        isPrompting = true
        promptHasAIOutput = false
        promptSeq += 1
        let mySeq = promptSeq
        emit(.turnPhase(phase: .running))

        let promptText: String
        if !config.systemNotes.isEmpty && !hasSentNotes {
            promptText = "\(config.systemNotes)\n\n\(text)"
        } else {
            promptText = text
        }

        activePromptTask = Task { [weak self] in
            do {
                let result = try await rpc.call(method: "session/prompt", params: [
                    "sessionId": .string(sessionID),
                    "prompt": .array([.object(["type": .string("text"), "text": .string(promptText)])])
                ])
                await self?.finishPrompt(seq: mySeq, result: result, error: nil)
            } catch {
                await self?.finishPrompt(seq: mySeq, result: nil, error: error)
            }
        }
    }

    func answer(askID: String, reply: AskReply) async -> Bool {
        guard let pending = pendingAsks.removeValue(forKey: askID) else { return false }
        if pending.isStrange {
            if reply.optionID == "allow" {
                pending.continuation.resume(returning: .object([:]))
            } else {
                pending.continuation.resume(throwing: JsonRpcError(code: -32000, message: "User declined", data: nil))
            }
        } else if let picked = reply.optionID, let wireOptionID = pending.optionIDToWireID[picked] {
            pending.continuation.resume(returning: .object([
                "outcome": .object([
                    "outcome": .string("selected"),
                    "optionId": .string(wireOptionID)
                ])
            ]))
        } else {
            pending.continuation.resume(returning: .object([
                "outcome": .object(["outcome": .string("cancelled")])
            ]))
        }
        emit(.askResolved(id: askID))
        return true
    }

    func answerWithFreeText(_ text: String) async -> Bool {
        return false
    }

    func retune(model: String?, effort: String?) async -> Bool {
        guard rpc != nil, nativeSessionID != nil else { return false }
        if let model { currentModel = model }
        currentEffort = effort
        if isPrompting {
            pendingRetune = true
        } else {
            await applyTune()
        }
        return true
    }

    func interrupt() async {
        guard isPrompting else { return }
        promptSettleTask?.cancel()
        promptSettleTask = nil
        activeToolIDs.removeAll()
        let asks = pendingAsks
        pendingAsks.removeAll()
        for (id, pending) in asks {
            if pending.isStrange {
                pending.continuation.resume(throwing: JsonRpcError(code: -32000, message: "Cancelled", data: nil))
            } else {
                pending.continuation.resume(returning: .object([
                    "outcome": .object(["outcome": .string("cancelled")])
                ]))
            }
            emit(.askResolved(id: id))
        }
        if let sessionID = nativeSessionID {
            await rpc?.notify(method: "session/cancel", params: ["sessionId": .string(sessionID)])
        }
    }

    func close() async {
        promptSettleTask?.cancel()
        promptSettleTask = nil
        activePromptTask?.cancel()
        activePromptTask = nil
        settlingPromptSeq = nil
        failAllPendingAsks(with: PosixProcessError.processNotRunning, notifyResolved: false)
        await rpc?.close()
        rpc = nil
        eventBuffer.finish()
    }

    private func failAllPendingAsks(with error: Error, notifyResolved: Bool) {
        let asks = pendingAsks
        pendingAsks.removeAll()
        for (id, pending) in asks {
            pending.continuation.resume(throwing: error)
            if notifyResolved {
                emit(.askResolved(id: id))
            }
        }
    }

    // MARK: - Internal Helpers

    private func finishPrompt(seq: Int, result: JSONValue?, error: Error?) async {
        guard seq == promptSeq else { return }
        promptSettleTask?.cancel()
        promptSettleTask = nil
        activePromptTask = nil
        let wasSettling = (settlingPromptSeq == seq)
        settlingPromptSeq = nil
        activeToolIDs.removeAll()
        isPrompting = false
        if pendingRetune {
            pendingRetune = false
            await applyTune()
        }
        if wasSettling {
            hasSentNotes = true
            emit(.turnPhase(phase: .done))
            return
        }
        if let error {
            let raw = error.localizedDescription
            let isLimit = AgentErrorTranslator.classify(raw) == .rateLimit
            if isLimit, let resetDate = Self.parseResetDate(raw) {
                emit(.rateLimitReset(resetDate))
            }
            emit(.turnPhase(phase: .error, error: String(raw.prefix(1000)), kind: isLimit ? .rateLimit : nil))
            return
        }
        hasSentNotes = true
        if result?["stopReason"]?.stringValue == "refusal" {
            emit(.turnPhase(phase: .error, error: "Request was refused"))
        } else {
            emit(.turnPhase(phase: .done))
        }
    }

    private func armPromptSettle() {
        promptSettleTask?.cancel()
        guard isPrompting, promptHasAIOutput, activeToolIDs.isEmpty, pendingAsks.isEmpty else { return }
        let seq = promptSeq
        promptSettleTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.settleStalledPrompt(seq: seq)
        }
    }

    private func settleStalledPrompt(seq: Int) async {
        guard isPrompting, seq == promptSeq, activeToolIDs.isEmpty, pendingAsks.isEmpty else { return }
        settlingPromptSeq = seq
        if let sessionID = nativeSessionID {
            // Send session/cancel before settling so a follow-up session/prompt can never overlap
            // an in-flight RPC on the ACP server.
            await rpc?.notify(method: "session/cancel", params: ["sessionId": .string(sessionID)])
        }
        // Give the server a brief window to reply cleanly to the cancelled prompt RPC.
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        guard isPrompting, seq == promptSeq, activeToolIDs.isEmpty, pendingAsks.isEmpty else { return }
        activePromptTask?.cancel()
        activePromptTask = nil
        settlingPromptSeq = nil
        promptSeq += 1
        isPrompting = false
        hasSentNotes = true
        if pendingRetune {
            pendingRetune = false
            await applyTune()
        }
        emit(.turnPhase(phase: .done))
    }

    private func drainLoadReplays() async {
        let deadline = Date().addingTimeInterval(5.0)
        while Date() < deadline {
            try? await Task.sleep(nanoseconds: 80_000_000)
            if Date().timeIntervalSince(lastLoadNotifyAt) >= 0.22 {
                break
            }
        }
    }

    private func applyTune() async {
        guard let rpc, let sessionID = nativeSessionID else { return }
        let model = currentModel ?? ""
        let effort = currentEffort ?? ""

        if tuneMode == .levelSuffix {
            // Resolve base model: explicit selection first, otherwise fall back to current ACP config model
            // or the first exposed option so `agy acp` never rejects prompts with "plan model not specified".
            var resolvedModel = model
            let resolvedEffort = effort
            if resolvedModel.isEmpty {
                if let modelOpt = configOptions.first(where: { $0["id"]?.stringValue == "model" }) {
                    let candidate = modelOpt["currentValue"]?.stringValue
                        ?? modelOpt["options"]?.arrayValue?.first?["value"]?.stringValue
                        ?? modelOpt["options"]?.arrayValue?.first?.stringValue
                        ?? ""
                    if !candidate.isEmpty {
                        if !resolvedEffort.isEmpty {
                            let suffixes = AgentEffortDisplay.canonicalOrder
                            var stripped = candidate
                            for level in suffixes where candidate.hasSuffix("-\(level)") {
                                stripped = String(candidate.dropLast(level.count + 1))
                                break
                            }
                            resolvedModel = stripped
                        } else {
                            resolvedModel = candidate
                        }
                    }
                }
            }
            guard !resolvedModel.isEmpty else { return }
            let modelID = resolvedEffort.isEmpty ? resolvedModel : "\(resolvedModel)-\(resolvedEffort)"
            _ = try? await rpc.call(method: "session/set_model", params: [
                "sessionId": .string(sessionID),
                "modelId": .string(modelID)
            ])
            return
        }

        if !model.isEmpty {
            let hasModelOpt = configOptions.contains { $0["id"]?.stringValue == "model" }
            if hasModelOpt,
               let updated = try? await rpc.call(method: "session/set_config_option", params: [
                   "sessionId": .string(sessionID),
                   "configId": .string("model"),
                   "value": .string(model)
               ]) {
                captureConfigOptions(from: updated)
            } else {
                _ = try? await rpc.call(method: "session/set_model", params: [
                    "sessionId": .string(sessionID),
                    "modelId": .string(model)
                ])
            }
        }

        if !effort.isEmpty,
           let effortOption = configOptions.first(where: { opt in
               let id = opt["id"]?.stringValue ?? ""
               let cat = opt["category"]?.stringValue ?? ""
               return id != "model" && "\(id) \(cat)".range(of: "thought|effort|reason", options: [.regularExpression, .caseInsensitive]) != nil
           }),
           let configID = effortOption["id"]?.stringValue {
            if let updated = try? await rpc.call(method: "session/set_config_option", params: [
                "sessionId": .string(sessionID),
                "configId": .string(configID),
                "value": .string(effort)
            ]) {
                captureConfigOptions(from: updated)
            }
        }
    }

    private func captureConfigOptions(from value: JSONValue) {
        if let arr = value["configOptions"]?.arrayValue {
            configOptions = arr.compactMap(\.objectValue)
        }
    }

    private func handleNotify(method: String, params: [String: JSONValue]) {
        guard method == "session/update" else { return }
        if let sid = params["sessionId"]?.stringValue, let own = nativeSessionID, sid != own {
            return
        }
        if isLoadingHistory {
            lastLoadNotifyAt = Date()
            return
        }
        guard let update = params["update"]?.objectValue,
              let updateType = update["sessionUpdate"]?.stringValue else { return }

        switch updateType {
        case "config_option_update":
            captureConfigOptions(from: .object(update))
        case "agent_message_chunk":
            if let text = update["content"]?["text"]?.stringValue, !text.isEmpty, isPrompting {
                thinkingMessageKey = nil
                promptHasAIOutput = true
                armPromptSettle()
                emit(.aiText(text, append: true, messageKey: messageCounter))
            }
        case "agent_thought_chunk":
            let thought = update["content"]?["text"]?.stringValue ?? update["text"]?.stringValue ?? ""
            if isPrompting {
                promptSettleTask?.cancel()
                if !thought.isEmpty {
                    if thinkingMessageKey == nil {
                        messageCounter += 1
                        thinkingMessageKey = messageCounter
                    }
                    emit(.thinking(thought, append: true, messageKey: thinkingMessageKey!))
                } else {
                    emit(.alive)
                }
            }
        case "plan":
            if isPrompting {
                promptSettleTask?.cancel()
                let steps = Self.parsePlanEntries(update["entries"]?.arrayValue ?? [])
                if !steps.isEmpty {
                    emit(.planUpdate(steps))
                } else {
                    emit(.alive)
                }
            }
        case "tool_call":
            guard isPrompting else { return }
            thinkingMessageKey = nil
            promptSettleTask?.cancel()
            let tid = update["toolCallId"]?.stringValue ?? update["id"]?.stringValue ?? UUID().uuidString
            activeToolIDs.insert(tid)
            let title = String(Self.toolTitle(from: update).prefix(80))
            toolTitlesByID[tid] = title
            let detail = Self.extractToolDetail(from: update)
            emit(.toolStep(ToolStepUpdate(
                id: tid,
                title: title,
                detail: detail,
                status: .running
            )))
        case "tool_call_update":
            guard isPrompting else { return }
            let tid = update["toolCallId"]?.stringValue ?? update["id"]?.stringValue ?? ""
            let statusRaw = (update["status"]?.stringValue ?? "").lowercased()
            let isCompleted = statusRaw == "completed"
            let isFailed = statusRaw == "failed" || statusRaw == "cancelled" || statusRaw == "canceled"
            let finished = isCompleted || isFailed
            if !tid.isEmpty {
                if finished { activeToolIDs.remove(tid) } else { activeToolIDs.insert(tid) }
            }
            if finished { armPromptSettle() } else { promptSettleTask?.cancel() }
            if !tid.isEmpty {
                let explicitTitle = update["title"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
                let title: String
                if let explicitTitle, !explicitTitle.isEmpty {
                    title = String(explicitTitle.prefix(80))
                } else {
                    title = toolTitlesByID[tid] ?? String(Self.toolTitle(from: update).prefix(80))
                }
                toolTitlesByID[tid] = title
                let stepStatus: ToolStepStatus = isFailed ? .failed : (isCompleted ? .completed : .running)
                // Only extract tool output once finished so streaming partial JSON arguments in `content`
                // never pollute `outputSummary`.
                let summary = finished ? Self.extractToolOutputSummary(from: update) : nil
                emit(.toolStep(ToolStepUpdate(
                    id: tid,
                    title: title,
                    detail: Self.extractToolDetail(from: update),
                    status: stepStatus,
                    outputSummary: summary
                )))
            } else {
                emit(.alive)
            }
        default:
            if isPrompting { emit(.alive) }
        }
    }

    private func handleRequest(method: String, params: [String: JSONValue], requestID: JSONValue) async throws -> JSONValue {
        let askID = "acp-\(driverInstanceID)-\(requestID.compactJSONString)"

        if method != "session/request_permission" {
            let card = AskCard(
                id: askID,
                kind: .other,
                title: method,
                detail: String(JSONValue.object(params).compactJSONString.prefix(1500)),
                options: [
                    AskOption(id: "allow", label: Strings.AgentChat.allow),
                    AskOption(id: "deny", label: Strings.AgentChat.deny)
                ]
            )
            return try await waitForAsk(
                card: card,
                optionIDToWireID: ["allow": "allow", "deny": "deny"],
                isStrange: true
            )
        }

        let parsedOptions = Self.parsePermissionOptions(params["options"]?.arrayValue ?? [])
        let options = parsedOptions.options
        let optionIDToWireID = parsedOptions.optionIDToWireID

        let toolCallObj = params["toolCall"]?.objectValue ?? params

        if !config.askBeforeAct {
            if let autoOption = options.first(where: { $0.kind == "allow_always" })
                ?? options.first(where: { $0.kind == "allow_once" })
                ?? options.first(where: { ($0.kind ?? $0.id).lowercased().hasPrefix("allow") }),
               let wireOptionID = optionIDToWireID[autoOption.id] {
                let label = Self.permissionCardTitle(from: toolCallObj)
                emit(.toolUse(label: String(label.prefix(40))))
                return .object([
                    "outcome": .object([
                        "outcome": .string("selected"),
                        "optionId": .string(wireOptionID)
                    ])
                ])
            }
        }

        let card = AskCard(
            id: askID,
            kind: .permission,
            title: String(Self.permissionCardTitle(from: toolCallObj).prefix(60)),
            detail: Self.extractPermissionDetail(from: toolCallObj),
            options: options
        )
        return try await waitForAsk(
            card: card,
            optionIDToWireID: optionIDToWireID,
            isStrange: false
        )
    }

    private func waitForAsk(
        card: AskCard,
        optionIDToWireID: [String: String],
        isStrange: Bool
    ) async throws -> JSONValue {
        if let existing = pendingAsks.removeValue(forKey: card.id) {
            if existing.isStrange {
                existing.continuation.resume(throwing: CancellationError())
            } else {
                existing.continuation.resume(returning: .object([
                    "outcome": .object(["outcome": .string("cancelled")])
                ]))
            }
            emit(.askResolved(id: card.id))
        }
        return try await withCheckedThrowingContinuation { continuation in
            pendingAsks[card.id] = PendingAsk(
                continuation: continuation,
                optionIDToWireID: optionIDToWireID,
                isStrange: isStrange
            )
            emit(.ask(card))
        }
    }

    static func parsePermissionOptions(_ rawOptions: [JSONValue]) -> (options: [AskOption], optionIDToWireID: [String: String]) {
        var seen = Set<String>()
        var options: [AskOption] = []
        var optionIDToWireID: [String: String] = [:]
        for (idx, opt) in rawOptions.enumerated() {
            let wireID = opt["optionId"]?.stringValue ?? ""
            let baseID = wireID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "opt-\(idx)" : wireID
            let uniqueID = seen.insert(baseID).inserted ? baseID : "\(baseID)#\(idx)"
            let label = opt["name"]?.stringValue ?? (wireID.isEmpty ? uniqueID : wireID)
            options.append(AskOption(
                id: uniqueID,
                label: label,
                kind: opt["kind"]?.stringValue
            ))
            optionIDToWireID[uniqueID] = wireID
        }
        return (options, optionIDToWireID)
    }

    private func handleExit(_ info: ProcessExitInfo) {
        promptSettleTask?.cancel()
        promptSettleTask = nil
        activePromptTask?.cancel()
        activePromptTask = nil
        settlingPromptSeq = nil
        failAllPendingAsks(with: PosixProcessError.processNotRunning, notifyResolved: true)
        emit(.log("ACP (\(kind.rawValue)) exited: \(info.summaryLine)"))
        let errorText: String? = (info.exitCode ?? 0) != 0 ? info.summaryLine : info.spawnError
        emit(.exited(error: errorText))
        eventBuffer.finish()
    }

    private func emit(_ event: AgentEvent) {
        eventBuffer.yield(event)
    }

    static func parsePlanEntries(_ entries: [JSONValue]) -> [AgentPlanStep] {
        entries.enumerated().compactMap { index, item in
            let title = item["content"]?.stringValue
                ?? item["title"]?.stringValue
                ?? item["step"]?.stringValue
                ?? ""
            let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { return nil }
            let status = item["status"]?.stringValue ?? "pending"
            return AgentPlanStep(id: "plan-\(index)", title: clean, status: status)
        }
    }

    static func toolTitle(from update: [String: JSONValue]) -> String {
        if let explicit = update["title"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
           !explicit.isEmpty {
            return explicit
        }
        if let metaTool = update["_meta"]?["codebuddy.ai/toolName"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
           !metaTool.isEmpty {
            let input = update["rawInput"]?.objectValue ?? [:]
            return AgentToolFormatter.label(toolName: metaTool, input: input)
        }
        if let name = update["name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
           !name.isEmpty {
            return name
        }
        return "Tool"
    }

    static func permissionCardTitle(from toolCall: [String: JSONValue]) -> String {
        if let explicit = toolCall["title"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
           !explicit.isEmpty {
            return explicit
        }
        if let metaTool = toolCall["_meta"]?["codebuddy.ai/toolName"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
           !metaTool.isEmpty {
            let input = toolCall["rawInput"]?.objectValue ?? [:]
            return AgentToolFormatter.label(toolName: metaTool, input: input)
        }
        return Strings.AgentChat.permissionTitle
    }

    static func extractToolDetail(from update: [String: JSONValue]) -> String? {
        if let rawInput = update["rawInput"]?.objectValue {
            if let cmd = rawInput["command"]?.stringValue ?? rawInput["CommandLine"]?.stringValue, !cmd.isEmpty {
                return String(cmd.prefix(260))
            }
            if let path = rawInput["path"]?.stringValue ?? rawInput["file_path"]?.stringValue, !path.isEmpty {
                return String(path.prefix(260))
            }
            if let pattern = rawInput["pattern"]?.stringValue, !pattern.isEmpty {
                return String(pattern.prefix(260))
            }
            if let query = rawInput["query"]?.stringValue, !query.isEmpty {
                return String(query.prefix(260))
            }
        }
        if let locs = update["locations"]?.arrayValue,
           let firstPath = locs.first?["path"]?.stringValue, !firstPath.isEmpty {
            return String(firstPath.prefix(260))
        }
        return nil
    }

    static func extractPermissionDetail(from toolCall: [String: JSONValue]) -> String {
        if let detail = extractToolDetail(from: toolCall), !detail.isEmpty {
            return detail
        }
        if let rawInput = toolCall["rawInput"]?.objectValue, !rawInput.isEmpty {
            return String(JSONValue.object(rawInput).compactJSONString.prefix(600))
        }
        return ""
    }

    static func extractToolOutputSummary(from update: [String: JSONValue]) -> String? {
        if let contentArr = update["content"]?.arrayValue {
            let texts = contentArr.compactMap { $0["content"]?["text"]?.stringValue ?? $0["text"]?.stringValue }
            let joined = texts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty { return String(joined.prefix(240)) }
        }
        if let rawOut = update["rawOutput"] {
            if let text = rawOut.stringValue {
                let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty { return String(clean.prefix(240)) }
            } else if let text = rawOut["text"]?.stringValue ?? rawOut["content"]?["text"]?.stringValue {
                let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty { return String(clean.prefix(240)) }
            }
        }
        return nil
    }

    // MARK: - Path & Rate Limit Helpers

    static func sameDirectory(_ a: String, _ b: String) -> Bool {
        func normalize(_ raw: String) -> String {
            var cleaned = raw
            if cleaned.lowercased().hasPrefix("file://"),
               let parsed = URL(string: cleaned),
               parsed.isFileURL {
                cleaned = parsed.path
            } else {
                cleaned = cleaned.removingPercentEncoding ?? cleaned
            }
            while cleaned.count > 1 && cleaned.hasSuffix("/") {
                cleaned.removeLast()
            }
            return URL(fileURLWithPath: cleaned).resolvingSymlinksInPath().path
        }
        let na = normalize(a)
        let nb = normalize(b)
        if na.isEmpty || nb.isEmpty { return true }
        return na == nb
    }

    static func parseResetDate(_ raw: String, now: Date = Date()) -> Date? {
        if let regex = try? NSRegularExpression(
            pattern: #"(?:quotaResetTimeStamp|resetAt|reset_at)["']?\s*[:=]\s*["']?(\d{4}-\d{2}-\d{2}T[^"'\s,}]+)"#,
            options: [.caseInsensitive]
        ) {
            let range = NSRange(raw.startIndex..<raw.endIndex, in: raw)
            if let match = regex.firstMatch(in: raw, range: range),
               let r = Range(match.range(at: 1), in: raw) {
                let iso = ISO8601DateFormatter()
                iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                if let d = iso.date(from: String(raw[r])) ?? ISO8601DateFormatter().date(from: String(raw[r])),
                   d > now {
                    return d
                }
            }
        }
        return nil
    }
}
