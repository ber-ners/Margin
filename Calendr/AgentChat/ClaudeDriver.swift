//
//  ClaudeDriver.swift
//  Calendr
//
//  Native Swift driver for Claude Code CLI over stream-json stdio.
//  Preserves the user's native Claude login state and routes permissions,
//  AskUserQuestion, ExitPlanMode, and rate-limit signals into AgentEvent.
//  Public macOS APIs only.
//

import Foundation

actor ClaudeDriver: AgentDriver {
    nonisolated let kind: AgentProviderKind = .claude
    nonisolated let events: AsyncStream<AgentEvent>

    private enum IncomingFrame: Sendable {
        case json(JSONValue)
        case exited(ProcessExitInfo)
    }

    private let eventBuffer: CoalescingAgentEventBuffer
    private let config: AgentDriverConfig
    private let driverInstanceID = String(UUID().uuidString.prefix(8)).lowercased()
    private var process: PosixLineProcess?
    private var incomingQueue: BoundedFrameQueue<IncomingFrame>?
    private var incomingTask: Task<Void, Never>?
    private(set) var nativeSessionID: String?

    private struct PendingAsk {
        let requestID: String
        let subtype: String
        let toolName: String?
        let input: [String: JSONValue]
        let permissionSuggestions: JSONValue?
        let questions: [AskQuestion]
        let isStrange: Bool
    }

    private var pendingAsks: [String: PendingAsk] = [:]
    private var initRequestID: String?
    private var initContinuation: CheckedContinuation<Void, Error>?
    private var isInTurn = false
    private var rateLimitedThisTurn = false
    private var messageCounter = 0

    // Partial streaming state (`--include-partial-messages`) to avoid duplicating
    // text/thinking when the finalized `assistant` frame arrives.
    private var activeStreamTextKey: Int?
    private var activeStreamThinkingKey: Int?
    private var streamedTextThisMessage = false
    private var streamedThinkingThisMessage = false
    private var activeToolTitles: [String: String] = [:]

    private static let quietTools: Set<String> = [
        "TodoWrite", "ToolSearch", "AskUserQuestion", "ExitPlanMode"
    ]

    init(config: AgentDriverConfig) {
        self.config = config
        self.nativeSessionID = config.resumeSessionID
        let buffer = CoalescingAgentEventBuffer()
        self.eventBuffer = buffer
        self.events = buffer.stream
    }

    func start() async throws {
        if let resumeID = config.resumeSessionID, !resumeID.isEmpty {
            Self.ensureResumeSymlink(sessionID: resumeID, cwd: config.workingDirectory)
        }

        var args = [
            "-p",
            "--input-format", "stream-json",
            "--output-format", "stream-json",
            "--include-partial-messages",
            "--verbose",
            "--permission-prompt-tool=stdio"
        ]
        if config.askBeforeAct {
            args += ["--permission-mode", "default"]
        }
        if let model = config.model, !model.isEmpty {
            args += ["--model", model]
        }
        if let effort = config.effort, !effort.isEmpty {
            args += ["--effort", effort]
        }
        if !config.systemNotes.isEmpty {
            args += ["--append-system-prompt", config.systemNotes]
        }
        if let resume = config.resumeSessionID, !resume.isEmpty {
            args += ["--resume", resume]
        }

        let frameQueue = BoundedFrameQueue<IncomingFrame>(capacity: 2048)

        let proc: PosixLineProcess
        do {
            proc = try PosixLineProcess(
                executablePath: config.executablePath,
                arguments: args,
                workingDirectory: config.workingDirectory,
                environment: config.environment,
                onJSON: { msg in
                    frameQueue.enqueue(.json(msg))
                },
                onNonJSON: { [weak self] line in
                    Task { await self?.emit(.log("Claude non-JSON: \(line.prefix(240))")) }
                },
                onExit: { info in
                    frameQueue.enqueueTerminal(.exited(info))
                }
            )
        } catch {
            frameQueue.close()
            throw error
        }

        self.incomingQueue = frameQueue
        self.process = proc

        self.incomingTask = Task { [weak self] in
            defer { frameQueue.close() }
            for await frame in frameQueue.stream {
                frameQueue.didConsumeOne()
                guard let self else { break }
                switch frame {
                case .json(let msg):
                    await self.handleMessage(msg)
                case .exited(let info):
                    await self.handleExit(info)
                }
            }
        }

        let reqID = "init-\(Int(Date().timeIntervalSince1970 * 1000))"
        self.initRequestID = reqID

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                if Task.isCancelled {
                    cont.resume(throwing: CancellationError())
                    return
                }
                self.initContinuation = cont
                do {
                    try proc.writeJSON(.object([
                        "type": .string("control_request"),
                        "request_id": .string(reqID),
                        "request": .object(["subtype": .string("initialize")])
                    ]))
                } catch {
                    self.initContinuation = nil
                    cont.resume(throwing: error)
                }
            }
        } onCancel: {
            Task { await self.cancelInit() }
        }
    }

    private func cancelInit() {
        if let cont = initContinuation {
            initContinuation = nil
            cont.resume(throwing: CancellationError())
        }
    }

    func send(_ text: String) async throws {
        guard let process, process.isAlive else {
            throw PosixProcessError.processNotRunning
        }
        try process.writeJSON(.object([
            "type": .string("user"),
            "message": .object([
                "role": .string("user"),
                "content": .string(text)
            ]),
            "parent_tool_use_id": .null
        ]))
        isInTurn = true
        emit(.turnPhase(phase: .running))
    }

    func answer(askID: String, reply: AskReply) async -> Bool {
        guard let pending = pendingAsks.removeValue(forKey: askID) else { return false }
        let wireReqID = pending.requestID
        let payload: JSONValue
        if pending.isStrange {
            if reply.optionID == "allow" {
                let inner: JSONValue = pending.subtype == "can_use_tool"
                    ? .object(["behavior": .string("allow"), "updatedInput": .object(pending.input)])
                    : .object([:])
                payload = .object([
                    "type": .string("control_response"),
                    "response": .object([
                        "subtype": .string("success"),
                        "request_id": .string(wireReqID),
                        "response": inner
                    ])
                ])
            } else {
                payload = .object([
                    "type": .string("control_response"),
                    "response": .object([
                        "subtype": .string("error"),
                        "request_id": .string(wireReqID),
                        "error": .string("User declined")
                    ])
                ])
            }
        } else if pending.toolName == "AskUserQuestion" {
            var answersObj: [String: JSONValue] = [:]
            for (index, question) in pending.questions.enumerated() {
                let selected = index < reply.answers.count ? reply.answers[index].joined(separator: ", ") : ""
                answersObj[question.question] = .string(selected)
            }
            var updatedInput = pending.input
            updatedInput["answers"] = .object(answersObj)
            payload = .object([
                "type": .string("control_response"),
                "response": .object([
                    "subtype": .string("success"),
                    "request_id": .string(wireReqID),
                    "response": .object([
                        "behavior": .string("allow"),
                        "updatedInput": .object(updatedInput)
                    ])
                ])
            ])
        } else if reply.optionID == "deny" {
            let msg = (reply.note?.isEmpty == false) ? reply.note! : "User denied"
            payload = .object([
                "type": .string("control_response"),
                "response": .object([
                    "subtype": .string("success"),
                    "request_id": .string(wireReqID),
                    "response": .object([
                        "behavior": .string("deny"),
                        "message": .string(msg)
                    ])
                ])
            ])
        } else {
            var resp: [String: JSONValue] = [
                "behavior": .string("allow"),
                "updatedInput": .object(pending.input)
            ]
            if reply.optionID == "always", let suggestions = pending.permissionSuggestions {
                resp["updatedPermissions"] = suggestions
            }
            payload = .object([
                "type": .string("control_response"),
                "response": .object([
                    "subtype": .string("success"),
                    "request_id": .string(wireReqID),
                    "response": .object(resp)
                ])
            ])
        }
        try? process?.writeJSON(payload)
        emit(.askResolved(id: askID))
        return true
    }

    func answerWithFreeText(_ text: String) async -> Bool {
        guard !pendingAsks.isEmpty else { return false }
        let items = Array(pendingAsks)
        pendingAsks.removeAll()
        for (askID, pending) in items {
            let payload: JSONValue
            if pending.isStrange {
                payload = .object([
                    "type": .string("control_response"),
                    "response": .object([
                        "subtype": .string("error"),
                        "request_id": .string(pending.requestID),
                        "error": .string("User replied directly: \(text)")
                    ])
                ])
            } else {
                payload = .object([
                    "type": .string("control_response"),
                    "response": .object([
                        "subtype": .string("success"),
                        "request_id": .string(pending.requestID),
                        "response": .object([
                            "behavior": .string("deny"),
                            "message": .string("The user did not pick an option and replied directly (follow this instruction): \(text)")
                        ])
                    ])
                ])
            }
            try? process?.writeJSON(payload)
            emit(.askResolved(id: askID))
        }
        isInTurn = true
        emit(.turnPhase(phase: .running))
        return true
    }

    func retune(model: String?, effort: String?) async -> Bool {
        // Claude Code CLI requires a clean restart with --resume for model/effort changes.
        return false
    }

    func interrupt() async {
        let items = Array(pendingAsks)
        pendingAsks.removeAll()
        for (askID, pending) in items {
            let payload: JSONValue
            if pending.isStrange {
                payload = .object([
                    "type": .string("control_response"),
                    "response": .object([
                        "subtype": .string("error"),
                        "request_id": .string(pending.requestID),
                        "error": .string("Interrupted by user")
                    ])
                ])
            } else {
                payload = .object([
                    "type": .string("control_response"),
                    "response": .object([
                        "subtype": .string("success"),
                        "request_id": .string(pending.requestID),
                        "response": .object([
                            "behavior": .string("deny"),
                            "message": .string("Interrupted by user"),
                            "interrupt": .bool(true)
                        ])
                    ])
                ])
            }
            try? process?.writeJSON(payload)
            emit(.askResolved(id: askID))
        }
        try? process?.writeJSON(.object([
            "type": .string("control_request"),
            "request_id": .string("stop-\(Int(Date().timeIntervalSince1970 * 1000))"),
            "request": .object(["subtype": .string("interrupt")])
        ]))
    }

    func close() async {
        if let cont = initContinuation {
            initContinuation = nil
            cont.resume(throwing: CancellationError())
        }
        pendingAsks.removeAll()
        incomingQueue?.close()
        incomingQueue = nil
        process?.terminate()
        process = nil
        incomingTask?.cancel()
        incomingTask = nil
        eventBuffer.finish()
    }

    // MARK: - Message Handling

    private func handleMessage(_ msg: JSONValue) {
        guard let type = msg["type"]?.stringValue else { return }

        if type == "system", msg["subtype"]?.stringValue == "init" {
            if let sid = msg["session_id"]?.stringValue, !sid.isEmpty, sid != nativeSessionID {
                nativeSessionID = sid
                emit(.nativeSessionID(sid))
            }
            return
        }

        if type == "control_response" {
            if msg["response"]?["request_id"]?.stringValue == initRequestID,
               let cont = initContinuation {
                initContinuation = nil
                if msg["response"]?["subtype"]?.stringValue == "error" {
                    let message = msg["response"]?["error"]?.stringValue
                        ?? msg["response"]?["message"]?.stringValue
                        ?? "Claude initialize failed"
                    cont.resume(throwing: JsonRpcError(code: -32000, message: message, data: nil))
                } else {
                    cont.resume()
                }
            }
            return
        }

        if type == "control_cancel_request" {
            if let reqID = msg["request_id"]?.stringValue {
                let askID = "claude-\(driverInstanceID)-\(reqID)"
                if pendingAsks.removeValue(forKey: askID) != nil {
                    emit(.askResolved(id: askID))
                }
            }
            return
        }

        if type == "control_request" {
            handleControlRequest(msg)
            return
        }

        if !isInTurn && (type == "assistant" || type == "user" || type == "stream_event") {
            isInTurn = true
            emit(.turnPhase(phase: .running))
        }

        if type == "stream_event" {
            handleStreamEvent(msg)
            return
        }

        if type == "user" {
            handleUserToolResults(msg)
            return
        }

        if type == "assistant" {
            let isRateLimited = msg["error"]?.stringValue == "rate_limit"
            if isRateLimited { rateLimitedThisTurn = true }
            if let parentID = msg["parent_tool_use_id"], !parentID.isNull {
                emit(.alive)
                return
            }
            let blocks = msg["message"]?["content"]?.arrayValue ?? []
            for block in blocks {
                let blockType = block["type"]?.stringValue
                if blockType == "thinking", let thinking = block["thinking"]?.stringValue {
                    let trimmed = thinking.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty && !isRateLimited && !streamedThinkingThisMessage {
                        messageCounter += 1
                        emit(.thinking(trimmed, append: false, messageKey: messageCounter))
                    }
                } else if blockType == "text", let text = block["text"]?.stringValue {
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty && !isRateLimited && !streamedTextThisMessage {
                        messageCounter += 1
                        emit(.aiText(trimmed, append: false, messageKey: messageCounter))
                    }
                } else if blockType == "tool_use", let name = block["name"]?.stringValue {
                    let input = block["input"]?.objectValue ?? [:]
                    if !Self.quietTools.contains(name) {
                        let toolID = block["id"]?.stringValue ?? UUID().uuidString
                        let label = AgentToolFormatter.label(toolName: name, input: input)
                        let detail = input["command"]?.stringValue
                            ?? input["file_path"]?.stringValue
                            ?? input["pattern"]?.stringValue
                            ?? input["query"]?.stringValue
                        activeToolTitles[toolID] = label
                        emit(.toolStep(ToolStepUpdate(
                            id: toolID,
                            title: label,
                            detail: detail.map { String($0.prefix(300)) },
                            status: .running
                        )))
                    }
                    let waitMS = Self.expectedWaitMS(toolName: name, input: input)
                    if waitMS > 0 { emit(.waitHint(milliseconds: waitMS)) }
                }
            }
            streamedTextThisMessage = false
            streamedThinkingThisMessage = false
            activeStreamTextKey = nil
            activeStreamThinkingKey = nil
            return
        }

        if type == "rate_limit_event" {
            let info = msg["rate_limit_info"]?.objectValue ?? [:]
            if info["status"]?.stringValue == "rejected" {
                rateLimitedThisTurn = true
            }
            if let resetsAt = info["resetsAt"]?.doubleValue, resetsAt > 0,
               info["status"]?.stringValue != "allowed" {
                emit(.rateLimitReset(Date(timeIntervalSince1970: resetsAt)))
            }
            return
        }

        if type == "system", let subtype = msg["subtype"]?.stringValue, subtype.localizedCaseInsensitiveContains("retry") {
            let reason = msg["error"]?.stringValue ?? subtype
            emit(.retrying(reason))
            return
        }

        if type == "result" {
            isInTurn = false
            streamedTextThisMessage = false
            streamedThinkingThisMessage = false
            activeStreamTextKey = nil
            activeStreamThinkingKey = nil
            activeToolTitles.removeAll()
            for id in Array(pendingAsks.keys) {
                pendingAsks.removeValue(forKey: id)
                emit(.askResolved(id: id))
            }
            let kind: AgentErrorKind? = rateLimitedThisTurn ? .rateLimit : nil
            rateLimitedThisTurn = false
            let isError = msg["is_error"]?.boolValue == true
            if isError {
                let raw = msg["result"]?.stringValue ?? msg["subtype"]?.stringValue ?? "Unknown error"
                emit(.turnPhase(phase: .error, error: String(raw.prefix(1000)), kind: kind))
            } else {
                emit(.turnPhase(phase: .done))
            }
        }
    }

    private func handleStreamEvent(_ msg: JSONValue) {
        if let parentID = msg["parent_tool_use_id"], !parentID.isNull {
            emit(.alive)
            return
        }
        guard let parsed = Self.parseStreamEvent(msg) else { return }
        switch parsed {
        case .messageStart:
            streamedTextThisMessage = false
            streamedThinkingThisMessage = false
            activeStreamTextKey = nil
            activeStreamThinkingKey = nil
        case .textBlockStart:
            messageCounter += 1
            activeStreamTextKey = messageCounter
        case .thinkingBlockStart:
            messageCounter += 1
            activeStreamThinkingKey = messageCounter
        case .textDelta(let text):
            guard !text.isEmpty else { return }
            if activeStreamTextKey == nil {
                messageCounter += 1
                activeStreamTextKey = messageCounter
            }
            streamedTextThisMessage = true
            emit(.aiText(text, append: true, messageKey: activeStreamTextKey!))
        case .thinkingDelta(let thinking):
            guard !thinking.isEmpty else { return }
            if activeStreamThinkingKey == nil {
                messageCounter += 1
                activeStreamThinkingKey = messageCounter
            }
            streamedThinkingThisMessage = true
            emit(.thinking(thinking, append: true, messageKey: activeStreamThinkingKey!))
        case .other:
            emit(.alive)
        }
    }

    private func handleUserToolResults(_ msg: JSONValue) {
        let blocks = msg["message"]?["content"]?.arrayValue ?? []
        for block in blocks where block["type"]?.stringValue == "tool_result" {
            guard let toolID = block["tool_use_id"]?.stringValue, !toolID.isEmpty else { continue }
            guard let title = activeToolTitles.removeValue(forKey: toolID) else { continue }
            let isError = block["is_error"]?.boolValue == true
            let summary: String?
            if let s = block["content"]?.stringValue {
                let clean = s.trimmingCharacters(in: .whitespacesAndNewlines)
                summary = clean.isEmpty ? nil : String(clean.prefix(240))
            } else if let arr = block["content"]?.arrayValue {
                let joined = arr.compactMap { $0["text"]?.stringValue }.joined(separator: "\n")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                summary = joined.isEmpty ? nil : String(joined.prefix(240))
            } else {
                summary = nil
            }
            emit(.toolStep(ToolStepUpdate(
                id: toolID,
                title: title,
                detail: nil,
                status: isError ? .failed : .completed,
                outputSummary: summary
            )))
        }
    }

    enum ParsedStreamEvent: Equatable, Sendable {
        case messageStart
        case textBlockStart
        case thinkingBlockStart
        case textDelta(String)
        case thinkingDelta(String)
        case other
    }

    static func parseStreamEvent(_ msg: JSONValue) -> ParsedStreamEvent? {
        guard msg["type"]?.stringValue == "stream_event",
              let event = msg["event"]?.objectValue,
              let eventType = event["type"]?.stringValue else {
            return nil
        }
        switch eventType {
        case "message_start":
            return .messageStart
        case "content_block_start":
            switch event["content_block"]?["type"]?.stringValue {
            case "text": return .textBlockStart
            case "thinking": return .thinkingBlockStart
            default: return .other
            }
        case "content_block_delta":
            guard let delta = event["delta"]?.objectValue,
                  let deltaType = delta["type"]?.stringValue else {
                return .other
            }
            if deltaType == "text_delta", let text = delta["text"]?.stringValue {
                return .textDelta(text)
            }
            if deltaType == "thinking_delta", let thinking = delta["thinking"]?.stringValue {
                return .thinkingDelta(thinking)
            }
            return .other
        default:
            return .other
        }
    }

    private func handleControlRequest(_ msg: JSONValue) {
        guard let reqID = msg["request_id"]?.stringValue,
              let req = msg["request"]?.objectValue else { return }
        let askID = "claude-\(driverInstanceID)-\(reqID)"
        let subtype = req["subtype"]?.stringValue ?? ""
        let toolName = req["tool_name"]?.stringValue
        let input = req["input"]?.objectValue ?? [:]

        if subtype != "can_use_tool" || (toolName == "AskUserQuestion" && (input["questions"]?.arrayValue?.isEmpty ?? true)) {
            let detail = String(JSONValue.object(req).compactJSONString.prefix(1500))
            let card = AskCard(
                id: askID,
                kind: .other,
                title: toolName ?? subtype,
                detail: detail,
                options: [
                    AskOption(id: "allow", label: Strings.AgentChat.allow),
                    AskOption(id: "deny", label: Strings.AgentChat.deny)
                ]
            )
            pendingAsks[askID] = PendingAsk(
                requestID: reqID, subtype: subtype, toolName: toolName,
                input: input, permissionSuggestions: nil, questions: [], isStrange: true
            )
            emit(.ask(card))
            return
        }

        if toolName == "AskUserQuestion" {
            let parsedQuestions = Self.parseAskUserQuestions(input["questions"]?.arrayValue ?? [])
            let card = AskCard(id: askID, kind: .question, title: Strings.AgentChat.questionTitle, questions: parsedQuestions)
            pendingAsks[askID] = PendingAsk(
                requestID: reqID, subtype: subtype, toolName: toolName,
                input: input, permissionSuggestions: nil, questions: parsedQuestions, isStrange: false
            )
            emit(.ask(card))
            return
        }

        if toolName == "ExitPlanMode" {
            let card = AskCard(
                id: askID,
                kind: .plan,
                title: Strings.AgentChat.planApprovalTitle,
                detail: input["plan"]?.stringValue ?? "",
                options: [
                    AskOption(id: "allow", label: Strings.AgentChat.approve),
                    AskOption(id: "deny", label: Strings.AgentChat.deny)
                ]
            )
            pendingAsks[askID] = PendingAsk(
                requestID: reqID, subtype: subtype, toolName: toolName,
                input: input, permissionSuggestions: nil, questions: [], isStrange: false
            )
            emit(.ask(card))
            return
        }

        if !config.askBeforeAct {
            try? process?.writeJSON(.object([
                "type": .string("control_response"),
                "response": .object([
                    "subtype": .string("success"),
                    "request_id": .string(reqID),
                    "response": .object([
                        "behavior": .string("allow"),
                        "updatedInput": .object(input)
                    ])
                ])
            ]))
            return
        }

        let detail = input["command"]?.stringValue
            ?? input["file_path"]?.stringValue
            ?? String(JSONValue.object(input).compactJSONString.prefix(600))
        var options = [AskOption(id: "allow", label: Strings.AgentChat.allow)]
        if let suggestions = req["permission_suggestions"]?.arrayValue, !suggestions.isEmpty {
            options.append(AskOption(id: "always", label: Strings.AgentChat.allowAlways))
        }
        options.append(AskOption(id: "deny", label: Strings.AgentChat.deny))

        let card = AskCard(
            id: askID,
            kind: .permission,
            title: AgentToolFormatter.label(toolName: toolName ?? "Tool", input: input),
            detail: detail,
            options: options
        )
        pendingAsks[askID] = PendingAsk(
            requestID: reqID, subtype: subtype, toolName: toolName,
            input: input, permissionSuggestions: req["permission_suggestions"],
            questions: [], isStrange: false
        )
        emit(.ask(card))
    }

    static func parseAskUserQuestions(_ rawQuestions: [JSONValue]) -> [AskQuestion] {
        var seenQuestionIDs = Set<String>()
        return rawQuestions.enumerated().map { qIndex, q in
            let rawQID = q["id"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let baseQID = rawQID.isEmpty ? "q-\(qIndex)" : rawQID
            let uniqueQID = seenQuestionIDs.insert(baseQID).inserted ? baseQID : "\(baseQID)#\(qIndex)"

            var seenOptionIDs = Set<String>()
            let opts: [AskOption] = (q["options"]?.arrayValue ?? []).enumerated().map { oIndex, opt in
                let lbl = opt["label"]?.stringValue ?? ""
                let baseOID = lbl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "opt-\(oIndex)" : lbl
                let uniqueOID = seenOptionIDs.insert(baseOID).inserted ? baseOID : "\(baseOID)#\(oIndex)"
                return AskOption(id: uniqueOID, label: lbl, description: opt["description"]?.stringValue ?? "")
            }
            return AskQuestion(
                id: uniqueQID,
                header: q["header"]?.stringValue ?? "",
                question: q["question"]?.stringValue ?? "",
                multiSelect: q["multiSelect"]?.boolValue == true,
                options: opts
            )
        }
    }

    private func handleExit(_ info: ProcessExitInfo) {
        emit(.log("Claude exited: \(info.summaryLine)"))
        if let cont = initContinuation {
            initContinuation = nil
            cont.resume(throwing: PosixProcessError.spawnFailed("claude", info.exitCode ?? 1))
        }
        let errorText: String? = (info.exitCode ?? 0) != 0 ? info.summaryLine : info.spawnError
        emit(.exited(error: errorText))
        eventBuffer.finish()
    }

    private func emit(_ event: AgentEvent) {
        eventBuffer.yield(event)
    }

    private static func expectedWaitMS(toolName: String, input: [String: JSONValue]) -> Int {
        switch toolName {
        case "Bash":
            if input["run_in_background"]?.boolValue == true { return 0 }
            return min(input["timeout"]?.intValue ?? 120_000, 3_600_000)
        case "Agent", "Task":
            return input["run_in_background"]?.boolValue == false ? 3_600_000 : 0
        default:
            return 0
        }
    }

    /// If the working directory changed, symlinks an existing Claude session JSONL
    /// into the new encoded directory so `--resume` succeeds seamlessly.
    static func isValidSessionID(_ sessionID: String) -> Bool {
        sessionID.range(of: #"^[A-Za-z0-9_-]{1,128}$"#, options: .regularExpression) != nil
    }

    private static func ensureResumeSymlink(sessionID: String, cwd: String) {
        guard Self.isValidSessionID(sessionID) else { return }
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")
        let resolvedCwd = URL(fileURLWithPath: cwd).resolvingSymlinksInPath().path
        let encoded = resolvedCwd.replacingOccurrences(of: #"[^a-zA-Z0-9]"#, with: "-", options: .regularExpression)
        let targetDir = root.appendingPathComponent(encoded, isDirectory: true)
        let targetFile = targetDir.appendingPathComponent("\(sessionID).jsonl")
        if FileManager.default.fileExists(atPath: targetFile.path) { return }

        guard let dirs = try? FileManager.default.contentsOfDirectory(atPath: root.path) else { return }
        for dir in dirs {
            let candidate = root.appendingPathComponent(dir).appendingPathComponent("\(sessionID).jsonl")
            if FileManager.default.fileExists(atPath: candidate.path) {
                try? FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)
                try? FileManager.default.createSymbolicLink(at: targetFile, withDestinationURL: candidate)
                return
            }
        }
    }
}
