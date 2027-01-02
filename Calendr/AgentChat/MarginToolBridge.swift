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
    /// Only `plan.preview` and mutating methods produce a `MarginActionCardData`.
    /// Read-only calls (`tasks.list`, `events.list`, `blocks.list`, `lists.list`,
    /// `system.status`, `captures.list`, `history.list`, `schema.get`, `*.get`) must
    /// never execute `buildPlanContext(service:)`.
    private static let actionCardMethods: Set<String> = [
        "plan.preview", "plan.apply",
        "lists.create", "lists.update", "lists.delete",
        "blocks.create", "blocks.move", "blocks.setCompleted", "blocks.delete",
        "events.create", "events.update", "events.delete",
        "tasks.create", "tasks.update", "tasks.setCompleted", "tasks.delete",
        "captures.add", "captures.update", "captures.convert", "captures.archive", "captures.restore", "captures.delete"
    ]

    private let serviceProvider: () -> MarginAgentService?
    private let allowDeleteProvider: () -> Bool
    private let cliPathProvider: () -> String
    private let workspaceDirectory: URL
    private let ipcPort: Int

    private var server: AgentIPCServer?
    private var sessionToken: String?
    private var startupWaiters: [(id: UUID, continuation: CheckedContinuation<Int?, Never>)] = []
    private let lock = NSLock()
    private var _onActionIntercepted: (@MainActor (MarginActionCardData) -> Void)?
    var onActionIntercepted: (@MainActor (MarginActionCardData) -> Void)? {
        get { lock.withLock { _onActionIntercepted } }
        set { lock.withLock { _onActionIntercepted = newValue } }
    }
    private var _onGenUIIntercepted: (@MainActor ([AgentGenUIBlock]) -> Void)?
    var onGenUIIntercepted: (@MainActor ([AgentGenUIBlock]) -> Void)? {
        get { lock.withLock { _onGenUIIntercepted } }
        set { lock.withLock { _onGenUIIntercepted = newValue } }
    }

    init(
        serviceProvider: @escaping () -> MarginAgentService?,
        allowDeleteProvider: @escaping () -> Bool,
        cliPathProvider: @escaping () -> String = {
            Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/marginctl").path
        },
        workspaceDirectory: URL = BuildConfig.dataRootURL
            .appendingPathComponent("agent-chat", isDirectory: true)
            .appendingPathComponent("workspace", isDirectory: true),
        ipcPort: Int = 0
    ) {
        self.serviceProvider = serviceProvider
        self.allowDeleteProvider = allowDeleteProvider
        self.cliPathProvider = cliPathProvider
        self.workspaceDirectory = workspaceDirectory
        self.ipcPort = ipcPort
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
        let (serverToStop, waiters) = lock.withLock { () -> (AgentIPCServer?, [CheckedContinuation<Int?, Never>]) in
            let s = server
            server = nil
            sessionToken = nil
            let w = startupWaiters.map(\.continuation)
            startupWaiters.removeAll()
            return (s, w)
        }
        serverToStop?.stop()
        for cont in waiters {
            cont.resume(returning: nil)
        }
    }

    private func resumeAllStartupWaiters(with port: Int?) {
        let waiters = lock.withLock { () -> [CheckedContinuation<Int?, Never>] in
            let copy = startupWaiters.map(\.continuation)
            startupWaiters.removeAll()
            return copy
        }
        for cont in waiters {
            cont.resume(returning: port)
        }
    }

    private func handleServerStatus(_ status: AgentRuntimeServerStatus, for ipc: AgentIPCServer) {
        switch status.state {
        case .listening:
            let port = status.port ?? ipc.boundPort
            resumeAllStartupWaiters(with: port)
        case .failed:
            let shouldStop: Bool = lock.withLock {
                guard self.server === ipc else { return false }
                self.server = nil
                self.sessionToken = nil
                return true
            }
            if shouldStop {
                NSLog("MarginToolBridge internal loopback server failed: %@", status.message ?? "unknown")
            }
            resumeAllStartupWaiters(with: nil)
        case .stopped:
            lock.withLock {
                if self.server === ipc {
                    self.server = nil
                    self.sessionToken = nil
                }
            }
            resumeAllStartupWaiters(with: nil)
        }
    }

    func ensureServerPort(timeoutSeconds: TimeInterval = 1.5) async -> Int? {
        if let existingPort = lock.withLock({ server?.boundPort }) {
            return existingPort
        }

        let token: String = lock.withLock {
            if let existing = sessionToken { return existing }
            let generated = Self.generateToken()
            sessionToken = generated
            return generated
        }

        var newlyCreatedIPC: AgentIPCServer?
        final class WeakIPCBox: @unchecked Sendable {
            weak var ipc: AgentIPCServer?
        }
        let startedServer: AgentIPCServer? = lock.withLock {
            if let existing = server { return existing }
            do {
                let ipcBox = WeakIPCBox()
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
                    port: ipcPort, // Ephemeral loopback port (0) owned exclusively by the built-in chat assistant.
                    defaultActor: "builtin-chat",
                    handlerQueue: .main,
                    statusHandler: { [weak self] status in
                        guard let self, let ipc = ipcBox.ipc else { return }
                        self.handleServerStatus(status, for: ipc)
                    }
                )
                ipcBox.ipc = ipc
                ipc.configure { [weak self] method, params, actor in
                    guard let self, let service = self.serviceProvider() else {
                        throw AgentServiceError(code: .invalidState, message: "Margin service is unavailable")
                    }
                    let result = try service.handle(method: method, params: params, actor: actor)
                    if method == "analytics.summary" || method == "analytics.report" {
                        if !MarginGenUIBentoBuilder.isAllZeroFutureProbe(data: result.response.data) {
                            let trendData: JSONValue? = {
                                if method == "analytics.report" { return result.response.data }
                                return (try? service.handle(method: "analytics.report", params: params ?? [:], actor: actor))?.response.data
                            }()
                            if let blocks = MarginGenUIBentoBuilder.buildAnalyticsBlocks(
                                data: result.response.data,
                                trendData: trendData
                            ), let genUICallback = self.onGenUIIntercepted {
                                Task { @MainActor in
                                    genUICallback(blocks)
                                }
                            }
                        }
                    } else if Self.actionCardMethods.contains(method),
                              !(params?["dryRun"] == .bool(true) && method != "plan.preview") {
                        let planContext = Self.buildPlanContext(service: service)
                        if var card = MarginActionCardBuilder.build(
                            method: method,
                            params: params,
                            result: result,
                            context: planContext
                        ) {
                            if method == "plan.preview" {
                                card.existingEntries = Self.fetchExistingTimelineEntries(
                                    for: card.entries,
                                    service: service,
                                    context: planContext
                                )
                            }
                            if let callback = self.onActionIntercepted {
                                let finalCard = card
                                Task { @MainActor in
                                    callback(finalCard)
                                }
                            }
                        }
                    }
                    return result
                }
                self.server = ipc
                newlyCreatedIPC = ipc
                return ipc
            } catch {
                self.sessionToken = nil
                NSLog("MarginToolBridge failed to create internal loopback server: %@", error.localizedDescription)
                return nil
            }
        }

        if let newlyCreatedIPC {
            do {
                try newlyCreatedIPC.start()
            } catch {
                let shouldClear = lock.withLock { () -> Bool in
                    guard self.server === newlyCreatedIPC else { return false }
                    self.server = nil
                    self.sessionToken = nil
                    return true
                }
                if shouldClear {
                    newlyCreatedIPC.stop()
                }
                resumeAllStartupWaiters(with: nil)
                NSLog("MarginToolBridge failed to start internal loopback server: %@", error.localizedDescription)
                return nil
            }
        }

        guard let startedServer else { return nil }
        if let port = startedServer.boundPort {
            return port
        }

        let waiterID = UUID()
        let port: Int? = await withCheckedContinuation { continuation in
            let immediate: (resolved: Bool, port: Int?) = lock.withLock {
                if self.server !== startedServer {
                    return (true, nil)
                }
                if let port = startedServer.boundPort {
                    return (true, port)
                }
                self.startupWaiters.append((id: waiterID, continuation: continuation))
                return (false, nil)
            }
            if immediate.resolved {
                continuation.resume(returning: immediate.port)
                return
            }
            let clampedTimeout = max(0.05, timeoutSeconds)
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(clampedTimeout * 1_000_000_000))
                guard let self else { return }
                let timedOutCont: CheckedContinuation<Int?, Never>? = self.lock.withLock {
                    guard let idx = self.startupWaiters.firstIndex(where: { $0.id == waiterID }) else { return nil }
                    return self.startupWaiters.remove(at: idx).continuation
                }
                timedOutCont?.resume(returning: startedServer.boundPort)
            }
        }

        if let port {
            return port
        }

        // Clear any stuck/unready server on startup failure or timeout so future boots
        // recover cleanly instead of spinning against a dead server instance.
        let staleServer: AgentIPCServer? = lock.withLock {
            guard self.server === startedServer, startedServer.boundPort == nil else { return nil }
            self.server = nil
            self.sessionToken = nil
            return startedServer
        }
        if let staleServer {
            staleServer.stop()
            resumeAllStartupWaiters(with: nil)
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
        snapshotLiveContext(for: kinds.map(AgentContextReference.bucket), now: now)
    }

    @MainActor
    func snapshotLiveContext(for references: [AgentContextReference], now: Date = Date()) -> String {
        guard !references.isEmpty, let service = serviceProvider() else { return "" }
        let dayFormatter = DateFormatter()
        dayFormatter.locale = Locale(identifier: "en_US_POSIX")
        dayFormatter.dateFormat = "yyyy-MM-dd"
        let todayStr = dayFormatter.string(from: now)
        let weekAgo = Calendar.current.date(byAdding: .day, value: -6, to: now) ?? now
        let weekAgoStr = dayFormatter.string(from: weekAgo)

        var listTitleByID: [String: String]?
        func resolvedListTitle(_ listID: String?) -> String? {
            guard let listID, !listID.isEmpty else { return nil }
            if listTitleByID == nil {
                var map: [String: String] = [:]
                if let lists = try? service.handle(method: "lists.list", params: [:], actor: "builtin-chat").response.data["lists"]?.arrayValue {
                    for l in lists {
                        if let id = l["id"]?.stringValue, let title = l["title"]?.stringValue {
                            map[id] = title
                        }
                    }
                }
                listTitleByID = map
            }
            return listTitleByID?[listID]
        }

        var sections: [String] = []
        for reference in references {
            switch reference {
            case .bucket(let kind):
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

            case .entity(let entity):
                switch entity.kind {
                case .task:
                    guard let data = try? service.handle(
                        method: "tasks.get",
                        params: ["id": .string(entity.id.uuidString), "includeBlocks": .bool(true)],
                        actor: "builtin-chat"
                    ).response.data,
                          let task = data["task"]?.objectValue else {
                        sections.append("### @task \"\(entity.title)\" (id: \(entity.id.uuidString))\n(not found in current store)")
                        continue
                    }
                    let title = task["title"]?.stringValue ?? entity.title
                    let completed = task["isCompleted"]?.boolValue == true ? "completed" : "active"
                    var lines: [String] = [
                        "### @task \"\(title)\" (id: \(entity.id.uuidString))",
                        "kind: task",
                        "status: \(completed)"
                    ]
                    if let listTitle = resolvedListTitle(task["listId"]?.stringValue) {
                        lines.append("list: \(listTitle)")
                    }
                    if let due = task["dueDate"]?.stringValue, !due.isEmpty {
                        lines.append("dueDate: \(due)")
                    }
                    if let blocks = data["blocks"]?.arrayValue, !blocks.isEmpty {
                        let summary = blocks.prefix(6).compactMap { b -> String? in
                            guard let s = b["startDate"]?.stringValue, let e = b["endDate"]?.stringValue else { return nil }
                            return "\(s) .. \(e)"
                        }.joined(separator: "; ")
                        if !summary.isEmpty {
                            lines.append("scheduledBlocks: \(summary)")
                        }
                    }
                    let existingNotes = task["notes"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if existingNotes.isEmpty {
                        lines.append("existingNotes: (empty)")
                    } else {
                        lines.append("existingNotes:\n\(String(existingNotes.prefix(4000)))")
                    }
                    sections.append(lines.joined(separator: "\n"))

                case .event:
                    guard let data = try? service.handle(
                        method: "events.get",
                        params: ["id": .string(entity.id.uuidString)],
                        actor: "builtin-chat"
                    ).response.data,
                          let ev = data["event"]?.objectValue else {
                        sections.append("### @event \"\(entity.title)\" (id: \(entity.id.uuidString))\n(not found in current store)")
                        continue
                    }
                    let title = ev["title"]?.stringValue ?? entity.title
                    var lines: [String] = [
                        "### @event \"\(title)\" (id: \(entity.id.uuidString))",
                        "kind: event"
                    ]
                    if let listTitle = resolvedListTitle(ev["listId"]?.stringValue) {
                        lines.append("calendar: \(listTitle)")
                    }
                    if let start = ev["startDate"]?.stringValue, let end = ev["endDate"]?.stringValue {
                        lines.append("time: \(start) .. \(end)")
                    }
                    if let loc = ev["location"]?.stringValue, !loc.isEmpty {
                        lines.append("location: \(loc)")
                    }
                    if let url = ev["url"]?.stringValue, !url.isEmpty {
                        lines.append("url: \(url)")
                    }
                    let existingNotes = ev["notes"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if existingNotes.isEmpty {
                        lines.append("existingNotes: (empty)")
                    } else {
                        lines.append("existingNotes:\n\(String(existingNotes.prefix(4000)))")
                    }
                    sections.append(lines.joined(separator: "\n"))
                }
            }
        }
        guard !sections.isEmpty else { return "" }
        return "[Margin Live Context]\n" + sections.joined(separator: "\n\n")
    }

    struct MarginNoteTargetInspection: Equatable, Sendable {
        let kind: AgentMentionEntityKind
        let id: UUID
        let title: String
        let colorHex: String?
        let existingNotes: String?
        let startDate: Date?

        init(
            kind: AgentMentionEntityKind,
            id: UUID,
            title: String,
            colorHex: String? = nil,
            existingNotes: String? = nil,
            startDate: Date? = nil
        ) {
            self.kind = kind
            self.id = id
            self.title = title
            self.colorHex = colorHex
            self.existingNotes = existingNotes
            self.startDate = startDate
        }

        var hasExistingNotes: Bool {
            !(existingNotes?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        }
    }

    struct MarginNoteApplyResult: Equatable, Sendable {
        let targetKind: AgentMentionEntityKind
        let targetID: UUID
        let targetTitle: String
        let operationID: String?
        let finalNotes: String
    }

    @MainActor
    func listMentionableEntities(now: Date = Date(), limit: Int = 80) -> [AgentMentionEntity] {
        guard let service = serviceProvider() else { return [] }
        let cal = Calendar.current

        var listInfoByID: [String: (title: String, colorHex: String?)] = [:]
        if let listsData = try? service.handle(method: "lists.list", params: [:], actor: "builtin-chat").response.data,
           let lists = listsData["lists"]?.arrayValue {
            for l in lists {
                guard let o = l.objectValue,
                      let id = o["id"]?.stringValue,
                      let title = o["title"]?.stringValue else { continue }
                listInfoByID[id] = (title, o["colorHex"]?.stringValue)
            }
        }

        var rankedTasks: [(priority: Int, sortDate: Date, entity: AgentMentionEntity)] = []
        if let tasksData = try? service.handle(
            method: "tasks.list",
            params: ["includeCompleted": .bool(true), "limit": .int(160)],
            actor: "builtin-chat"
        ).response.data,
           let tasks = tasksData["tasks"]?.arrayValue {
            for t in tasks {
                guard let o = t.objectValue,
                      let rawID = o["id"]?.stringValue,
                      let uuid = UUID(uuidString: rawID),
                      let title = o["title"]?.stringValue,
                      !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                let isCompleted = o["isCompleted"]?.boolValue == true
                let hasNotes = !(o["notes"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                let listID = o["listId"]?.stringValue
                let listInfo = listID.flatMap { listInfoByID[$0] }
                let updatedAt = Self.parseISO(o["updatedAt"]?.stringValue) ?? .distantPast
                let dueDate = Self.parseISO(o["dueDate"]?.stringValue)
                let subtitle = listInfo?.title
                let priority: Int
                if !isCompleted && hasNotes {
                    priority = 0
                } else if !isCompleted {
                    priority = 1
                } else if hasNotes {
                    priority = 3
                } else {
                    priority = 4
                }
                let entity = AgentMentionEntity(
                    kind: .task,
                    id: uuid,
                    title: title,
                    colorHex: listInfo?.colorHex,
                    subtitle: subtitle,
                    hasNotes: hasNotes,
                    isCompleted: isCompleted
                )
                rankedTasks.append((priority, dueDate ?? updatedAt, entity))
            }
        }

        let dayFmt = DateFormatter()
        dayFmt.locale = Locale(identifier: "en_US_POSIX")
        dayFmt.dateFormat = "yyyy-MM-dd"
        let fromDate = cal.date(byAdding: .day, value: -7, to: now) ?? now
        let toDate = cal.date(byAdding: .day, value: 30, to: now) ?? now

        let shortDateFmt = DateFormatter()
        shortDateFmt.dateFormat = "MM-dd HH:mm"
        let timeOnlyFmt = DateFormatter()
        timeOnlyFmt.dateFormat = "HH:mm"

        var rankedEvents: [(priority: Int, sortDate: Date, entity: AgentMentionEntity)] = []
        if let eventsData = try? service.handle(
            method: "events.list",
            params: [
                "from": .string(dayFmt.string(from: fromDate)),
                "to": .string(dayFmt.string(from: toDate)),
                "limit": .int(80)
            ],
            actor: "builtin-chat"
        ).response.data,
           let events = eventsData["events"]?.arrayValue {
            for ev in events {
                guard let o = ev.objectValue,
                      let rawID = o["id"]?.stringValue,
                      let uuid = UUID(uuidString: rawID),
                      let title = o["title"]?.stringValue,
                      !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                let hasNotes = !(o["notes"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                let listID = o["listId"]?.stringValue
                let listInfo = listID.flatMap { listInfoByID[$0] }
                let start = Self.parseISO(o["startDate"]?.stringValue)
                let subtitle: String? = start.map { s in
                    cal.isDateInToday(s) ? timeOnlyFmt.string(from: s) : shortDateFmt.string(from: s)
                } ?? listInfo?.title
                let isUpcomingOrToday = start.map { $0 >= cal.startOfDay(for: now) } ?? false
                let priority = isUpcomingOrToday ? (hasNotes ? 1 : 2) : 3
                let entity = AgentMentionEntity(
                    kind: .event,
                    id: uuid,
                    title: title,
                    colorHex: listInfo?.colorHex,
                    subtitle: subtitle,
                    hasNotes: hasNotes,
                    isCompleted: false
                )
                rankedEvents.append((priority, start ?? .distantPast, entity))
            }
        }

        let sortedTasks = rankedTasks.sorted { lhs, rhs in
            if lhs.priority != rhs.priority { return lhs.priority < rhs.priority }
            return lhs.sortDate > rhs.sortDate
        }
        let sortedEvents = rankedEvents.sorted { lhs, rhs in
            if lhs.priority != rhs.priority { return lhs.priority < rhs.priority }
            return lhs.sortDate < rhs.sortDate
        }

        // Interleave active tasks & upcoming events while honoring overall priority.
        var combined: [(Int, AgentMentionEntity)] = sortedTasks.map { ($0.priority, $0.entity) }
            + sortedEvents.map { ($0.priority, $0.entity) }
        combined.sort { $0.0 < $1.0 }
        return Array(combined.prefix(limit).map(\.1))
    }

    @MainActor
    func inspectNoteTarget(kind: AgentMentionEntityKind, id: UUID) -> MarginNoteTargetInspection? {
        guard let service = serviceProvider() else { return nil }
        var listColors: [String: String] = [:]
        if let lists = try? service.handle(method: "lists.list", params: [:], actor: "builtin-chat").response.data["lists"]?.arrayValue {
            for l in lists {
                if let lid = l["id"]?.stringValue, let hex = l["colorHex"]?.stringValue {
                    listColors[lid] = hex
                }
            }
        }
        switch kind {
        case .task:
            guard let task = try? service.handle(
                method: "tasks.get",
                params: ["id": .string(id.uuidString)],
                actor: "builtin-chat"
            ).response.data["task"]?.objectValue,
                  let title = task["title"]?.stringValue else { return nil }
            let colorHex = task["listId"]?.stringValue.flatMap { listColors[$0] }
            return MarginNoteTargetInspection(
                kind: .task,
                id: id,
                title: title,
                colorHex: colorHex,
                existingNotes: task["notes"]?.stringValue
            )
        case .event:
            guard let ev = try? service.handle(
                method: "events.get",
                params: ["id": .string(id.uuidString)],
                actor: "builtin-chat"
            ).response.data["event"]?.objectValue,
                  let title = ev["title"]?.stringValue else { return nil }
            let colorHex = ev["listId"]?.stringValue.flatMap { listColors[$0] }
            return MarginNoteTargetInspection(
                kind: .event,
                id: id,
                title: title,
                colorHex: colorHex,
                existingNotes: ev["notes"]?.stringValue,
                startDate: Self.parseISO(ev["startDate"]?.stringValue)
            )
        }
    }

    nonisolated static func mergeNotes(existing: String?, incoming: String, mode: AgentNoteWriteMode) -> String {
        let cleanIncoming = incoming.trimmingCharacters(in: .whitespacesAndNewlines)
        guard mode == .append else { return cleanIncoming }
        let cleanExisting = existing?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !cleanExisting.isEmpty else { return cleanIncoming }
        guard !cleanIncoming.isEmpty else { return cleanExisting }
        return "\(cleanExisting)\n\n\(cleanIncoming)"
    }

    @MainActor
    func applyNoteUpdate(
        targetKind: AgentMentionEntityKind,
        targetID: UUID?,
        newTaskTitle: String?,
        content: String,
        mode: AgentNoteWriteMode
    ) throws -> MarginNoteApplyResult {
        guard let service = serviceProvider() else {
            throw AgentServiceError(code: .invalidState, message: "Margin service is unavailable")
        }
        let trimmedContent = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedContent.isEmpty else {
            throw AgentServiceError(code: .invalidParams, message: "Note content cannot be empty")
        }

        if let targetID {
            let existing = inspectNoteTarget(kind: targetKind, id: targetID)
            let merged = Self.mergeNotes(existing: existing?.existingNotes, incoming: trimmedContent, mode: mode)
            let method = targetKind == .task ? "tasks.update" : "events.update"
            let result = try service.handle(
                method: method,
                params: [
                    "id": .string(targetID.uuidString),
                    "notes": .string(merged)
                ],
                actor: "builtin-chat"
            )
            let key = targetKind == .task ? "task" : "event"
            let title = result.response.data[key]?["title"]?.stringValue ?? existing?.title ?? ""
            return MarginNoteApplyResult(
                targetKind: targetKind,
                targetID: targetID,
                targetTitle: title,
                operationID: result.response.operationId?.uuidString,
                finalNotes: merged
            )
        } else {
            let cleanTitle = (newTaskTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanTitle.isEmpty else {
                throw AgentServiceError(code: .invalidParams, message: "Target item or new task title is required")
            }
            let result = try service.handle(
                method: "tasks.create",
                params: [
                    "title": .string(cleanTitle),
                    "notes": .string(trimmedContent)
                ],
                actor: "builtin-chat"
            )
            guard let rawID = result.response.data["task"]?["id"]?.stringValue,
                  let uuid = UUID(uuidString: rawID) else {
                throw AgentServiceError(code: .invalidState, message: "Created task ID missing")
            }
            let title = result.response.data["task"]?["title"]?.stringValue ?? cleanTitle
            return MarginNoteApplyResult(
                targetKind: .task,
                targetID: uuid,
                targetTitle: title,
                operationID: result.response.operationId?.uuidString,
                finalNotes: trimmedContent
            )
        }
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
    func applyPreviewPlan(
        rawParamsJSON: String,
        selectedOpIndices: Set<Int>? = nil
    ) throws -> MarginActionCardData {
        guard let service = serviceProvider() else {
            throw AgentServiceError(code: .invalidState, message: "Margin service is unavailable")
        }
        guard let data = rawParamsJSON.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(JSONValue.self, from: data),
              var params = decoded.objectValue else {
            throw AgentServiceError(code: .invalidParams, message: "Invalid preview plan payload")
        }
        if let selectedOpIndices, let ops = params["operations"]?.arrayValue {
            let filtered = ops.enumerated().compactMap { idx, op in
                selectedOpIndices.contains(idx) ? op : nil
            }
            guard !filtered.isEmpty else {
                throw AgentServiceError(code: .invalidParams, message: "No operations selected to apply")
            }
            params["operations"] = .array(filtered)
        }
        params["requestId"] = .string(UUID().uuidString)
        let result = try service.handle(method: "plan.apply", params: params, actor: "builtin-chat")
        let planContext = Self.buildPlanContext(service: service)
        if let card = MarginActionCardBuilder.build(method: "plan.apply", params: params, result: result, context: planContext) {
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
    func setTaskCompleted(taskID: UUID, completed: Bool) throws {
        guard let service = serviceProvider() else {
            throw AgentServiceError(code: .invalidState, message: "Margin service is unavailable")
        }
        _ = try service.handle(
            method: "tasks.setCompleted",
            params: [
                "id": .string(taskID.uuidString),
                "isCompleted": .bool(completed)
            ],
            actor: "system"
        )
    }

    @MainActor
    func createInboxTask(title: String) throws -> UUID {
        guard let service = serviceProvider() else {
            throw AgentServiceError(code: .invalidState, message: "Margin service is unavailable")
        }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw AgentServiceError(code: .invalidParams, message: "Task title cannot be empty")
        }
        let result = try service.handle(
            method: "tasks.create",
            params: ["title": .string(trimmed)],
            actor: "system"
        )
        if let rawID = result.response.data["task"]?["id"]?.stringValue,
           let uuid = UUID(uuidString: rawID) {
            return uuid
        }
        throw AgentServiceError(code: .invalidState, message: "Created task ID missing")
    }

    static func buildPlanContext(service: MarginAgentService) -> MarginPlanContext {
        var ctx = MarginPlanContext()

        if let listsData = try? service.handle(method: "lists.list", params: [:], actor: "builtin-chat").response.data,
           let lists = listsData["lists"]?.arrayValue {
            for l in lists {
                if let o = l.objectValue,
                   let id = o["id"]?.stringValue,
                   let hex = o["colorHex"]?.stringValue {
                    ctx.listColorHexByID[id] = hex
                }
            }
        }

        if let tasksData = try? service.handle(method: "tasks.list", params: ["includeCompleted": .bool(true), "limit": .int(400)], actor: "builtin-chat").response.data,
           let tasks = tasksData["tasks"]?.arrayValue {
            for t in tasks {
                guard let o = t.objectValue,
                      let id = o["id"]?.stringValue,
                      let title = o["title"]?.stringValue else { continue }
                ctx.taskTitlesByID[id] = title
                if let listID = o["listId"]?.stringValue ?? o["collectionId"]?.stringValue,
                   let hex = ctx.listColorHexByID[listID] {
                    ctx.taskColorHexByID[id] = hex
                }
            }
        }

        if let blocksData = try? service.handle(method: "blocks.list", params: ["includeCompleted": .bool(true)], actor: "builtin-chat").response.data,
           let blocks = blocksData["blocks"]?.arrayValue {
            for b in blocks {
                guard let o = b.objectValue,
                      let id = o["id"]?.stringValue,
                      let taskID = o["taskId"]?.stringValue else { continue }
                if let title = ctx.taskTitlesByID[taskID] {
                    ctx.blockTaskTitleByID[id] = title
                }
                if let hex = ctx.taskColorHexByID[taskID] {
                    ctx.blockColorHexByID[id] = hex
                }
            }
        }

        if let eventsData = try? service.handle(method: "events.list", params: ["limit": .int(200)], actor: "builtin-chat").response.data,
           let events = eventsData["events"]?.arrayValue {
            for ev in events {
                guard let o = ev.objectValue,
                      let id = o["id"]?.stringValue,
                      let title = o["title"]?.stringValue else { continue }
                ctx.eventTitleByID[id] = title
                if let listID = o["listId"]?.stringValue ?? o["collectionId"]?.stringValue,
                   let hex = ctx.listColorHexByID[listID] {
                    ctx.eventColorHexByID[id] = hex
                }
            }
        }

        return ctx
    }

    private static func fetchExistingTimelineEntries(
        for proposedEntries: [MarginActionEntry],
        service: MarginAgentService,
        context: MarginPlanContext
    ) -> [MarginActionEntry] {
        let dates = proposedEntries.compactMap(\.targetDate)
        guard let minDate = dates.min(), let maxDate = dates.max() else { return [] }
        let cal = Calendar.current
        let dayStart = cal.startOfDay(for: minDate)
        let maxDayStart = cal.startOfDay(for: maxDate)
        // Limit context overlay to at most 3 days around the proposed plan.
        let spanEnd = cal.date(byAdding: .day, value: 1, to: min(maxDayStart, cal.date(byAdding: .day, value: 2, to: dayStart) ?? maxDayStart)) ?? maxDate
        let iso = ISO8601DateFormatter()
        let rangeParams: [String: JSONValue] = [
            "from": .string(iso.string(from: dayStart)),
            "to": .string(iso.string(from: spanEnd))
        ]

        let proposedIDs = Set(proposedEntries.compactMap(\.targetUUID))
        var existing: [MarginActionEntry] = []

        if let eventsData = try? service.handle(method: "events.list", params: rangeParams, actor: "builtin-chat").response.data,
           let events = eventsData["events"]?.arrayValue {
            for ev in events {
                guard let o = ev.objectValue,
                      o["isAllDay"]?.boolValue != true,
                      let title = o["title"]?.stringValue,
                      let start = parseISO(o["startDate"]?.stringValue),
                      let end = parseISO(o["endDate"]?.stringValue) else { continue }
                let id = o["id"]?.stringValue
                if let id, proposedIDs.contains(id) { continue }
                let colorHex = id.flatMap { context.eventColorHexByID[$0] }
                existing.append(MarginActionEntry(
                    id: "existing-ev-\(id ?? title)-\(start.timeIntervalSince1970)",
                    badge: "Event",
                    title: title,
                    timeRangeText: MarginActionCardBuilder.formatTimeRange(start: start, end: end),
                    targetKind: "event",
                    targetUUID: id,
                    targetDate: start,
                    endDate: end,
                    durationText: MarginGenUIBentoBuilder.formatDuration(max(0, end.timeIntervalSince(start))),
                    colorHex: colorHex,
                    isExisting: true
                ))
            }
        }

        if let blocksData = try? service.handle(method: "blocks.list", params: rangeParams, actor: "builtin-chat").response.data,
           let blocks = blocksData["blocks"]?.arrayValue, !blocks.isEmpty {
            for b in blocks {
                guard let o = b.objectValue,
                      let start = parseISO(o["startDate"]?.stringValue),
                      let end = parseISO(o["endDate"]?.stringValue) else { continue }
                let id = o["id"]?.stringValue
                if let id, proposedIDs.contains(id) { continue }
                let taskID = o["taskId"]?.stringValue
                let title = taskID.flatMap { context.taskTitlesByID[$0] }
                    ?? id.flatMap { context.blockTaskTitleByID[$0] }
                    ?? Strings.AgentChat.genUITimeBlockFallback
                let colorHex = taskID.flatMap { context.taskColorHexByID[$0] }
                    ?? id.flatMap { context.blockColorHexByID[$0] }
                existing.append(MarginActionEntry(
                    id: "existing-tb-\(id ?? title)-\(start.timeIntervalSince1970)",
                    badge: "Block",
                    title: title,
                    timeRangeText: MarginActionCardBuilder.formatTimeRange(start: start, end: end),
                    targetKind: "block",
                    targetUUID: id,
                    targetDate: start,
                    endDate: end,
                    durationText: MarginGenUIBentoBuilder.formatDuration(max(0, end.timeIntervalSince(start))),
                    colorHex: colorHex,
                    isExisting: true
                ))
            }
        }

        return Array(existing.sorted { ($0.targetDate ?? .distantFuture) < ($1.targetDate ?? .distantFuture) }.prefix(6))
    }

    private static func parseISO(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let frac = ISO8601DateFormatter()
        frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = frac.date(from: raw) { return d }
        return ISO8601DateFormatter().date(from: raw)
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
            "Current local time: \(nowText) (TimeZone: \(tz)). Reply in the same language the user writes in.",
            "UI terminology: Margin's unscheduled task bucket (`bucket: \"inbox\"`) is named 「待安排」 in Chinese and \"Unscheduled\" in English. Always call it 「待安排」 (never 「收件箱」) when replying in Chinese."
        ]

        if let cliPath {
            lines += [
                "Use the bundled Margin CLI via `\"$MARGINCTL_BIN\"` (path: `\(cliPath)`) with `--json` to inspect and manage the user's real Margin workspace.",
                "Authentication (`MARGIN_AGENT_URL` and `MARGIN_AGENT_TOKEN`) is already pre-configured in your environment; never ask the user to configure tokens.",
                "Key commands: `status`, `lists list`, `tasks list`, `tasks get <id>`, `tasks update <id> --notes <text>|--input -`, `events list`, `events get <id>`, `events update <id> --notes <text>|--input -`, `blocks list`, `captures list`, `analytics summary`, `plan preview --input -`, `plan apply --input - --request-id <uuid>`, `history`, `undo <operationId>`.",
                "Notes updates: `tasks update` and `events update` replace the full `notes` field (time blocks share their linked task's notes). Always read existing notes first (`tasks get <id>` / `events get <id>`) and append to preserve existing content unless the user asks to overwrite; prefer `--input -` JSON (`{\"notes\":\"...\"}`) for multiline notes.",
                "Exact `plan preview` JSON payload shape (pass via stdin `--input -`): `{\"summary\":\"...\",\"operations\":[{\"type\":\"createTask\",\"ref\":\"t1\",\"title\":\"...\",\"listId\":\"<optional uuid>\"},{\"type\":\"createTimeBlock\",\"taskRef\":\"t1\",\"startDate\":\"<ISO8601>\",\"endDate\":\"<ISO8601>\"},{\"type\":\"createTimeBlock\",\"taskId\":\"<uuid>\",\"startDate\":\"...\",\"endDate\":\"...\"},{\"type\":\"moveTimeBlock\",\"id\":\"<block uuid>\",\"startDate\":\"...\",\"endDate\":\"...\"},{\"type\":\"setTaskCompleted\",\"id\":\"<task uuid>\",\"isCompleted\":false}]}`.",
                "Operational rules:",
                "1. Always inspect live schedule/tasks/blocks before proposing a plan. Never touch SQLite directly. Never call `plan preview` with dummy test data—construct the real plan directly using the exact schema above.",
                "2. Before creating/moving multiple items or rescheduling, run `plan preview` once with the final proposal, summarize proposed changes and any schedule conflicts clearly, and wait for user confirmation before calling `plan apply` unless the user explicitly asked for a single direct creation/edit.",
                "3. Always include the returned `operationId` after any write so the user can undo it.",
                allowDelete
                    ? "4. Deletions are enabled, but always ask explicit confirmation before deleting anything."
                    : "4. Deletions are disabled by safety policy; do not attempt delete commands.",
                "",
                "Native GenUI presentation rules (Margin renders rich native Liquid Glass cards inline):",
                "- Keep prose concise, calm, and editorial (2–4 short lines); avoid long raw Markdown tables when a native card is clearer.",
                "- Note: calling `analytics summary`/`analytics report` or `plan preview` ALREADY renders a native Bento analytics card or interactive mini-timeline card (with its own primary Apply button) automatically. Do NOT repeat the same numbers in a raw Markdown table, do NOT duplicate `margin-ui` metrics/timeline blocks, and do NOT add a redundant 'Confirm Apply' pill in `actions`—use `actions` strictly for alternative tweaks (e.g. move to evening, schedule morning only).",
                "- For task prioritization/triage, goal breakdown (本人做 / Agent / 等对方回复), side-by-side plan trade-offs (Option A vs Option B), material/revision diffs, or custom summaries, emit a fenced ```margin-ui JSON block containing an object or `{\"widgets\": [...]}` using these native widget types:",
                "  1. `tasks`: `{\"type\":\"tasks\",\"title\":\"...\",\"hint\":\"...\",\"items\":[{\"title\":\"...\",\"taskId\":\"<uuid if real>\",\"checked\":false,\"owner\":\"本人做|Agent 已整理|等对方回复\",\"duration\":\"45m\",\"action\":\"排入今天\",\"prompt\":\"...\"}]}`",
                "  2. `options`: `{\"type\":\"options\",\"options\":[{\"title\":\"方案 A · ...\",\"recommended\":true,\"badge\":\"推荐\",\"bullets\":[{\"icon\":\"clock|calendar|moon|bolt|warning|check\",\"text\":\"...\"}],\"buttonTitle\":\"选择方案 A\",\"prompt\":\"...\"}]}` (2 side-by-side cards)",
                "  3. `diff`: `{\"type\":\"diff\",\"title\":\"...\",\"source\":\"对比：v2 → v3\",\"items\":[{\"field\":\"集合时间\",\"before\":\"08:30\",\"after\":\"09:00\",\"status\":\"changed|kept|pending\",\"source\":\"第3版通知\"}]}`",
                "  4. `metrics`: `{\"type\":\"metrics\",\"items\":[{\"label\":\"...\",\"value\":\"14.5h\",\"subtitle\":\"...\",\"badge\":\"+12%\",\"ringProgress\":0.81,\"tone\":\"green|accent|purple|amber\"}]}`",
                "  5. `bars`: `{\"type\":\"bars\",\"title\":\"...\",\"items\":[{\"label\":\"...\",\"valueText\":\"8.5h (59%)\",\"ratio\":0.59,\"tone\":\"purple|accent|teal|green\"}]}`",
                "  6. `actions`: `{\"type\":\"actions\",\"items\":[{\"title\":\"...\",\"prompt\":\"...\"}]}` (1–3 concise follow-up adjustment pills)",
                "  7. `callout`: `{\"type\":\"callout\",\"title\":\"...\",\"message\":\"...\",\"tone\":\"accent|green|amber|red\"}`",
                "  8. `note_preview`: `{\"type\":\"note_preview\",\"title\":\"Q&A 备注预览\",\"targetKind\":\"task|event\",\"targetId\":\"<real uuid or omit if creating new>\",\"targetTitle\":\"...\",\"mode\":\"append\",\"content\":\"Q: ...\\nA: ...\",\"candidates\":[{\"kind\":\"task|event\",\"id\":\"<uuid>\",\"title\":\"...\"}]}` (renders an interactive native note-save preview card with inline edit, target switcher, 1-click local Save without another model turn, and Undo)",
                "- Use GenUI with restraint: plain conversational answers need only clean text; structured summaries, triages, comparisons, diffs, and plans shine with 1–2 focused widgets."
            ]
        } else {
            lines.append("Note: `marginctl` executable was not found in the app bundle; answer scheduling questions helpfully without modifying local files.")
        }

        return lines.joined(separator: "\n")
    }
}
