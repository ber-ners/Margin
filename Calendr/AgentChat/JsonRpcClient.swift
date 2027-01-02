//
//  JsonRpcClient.swift
//  Calendr
//
//  Bidirectional stdio JSON-RPC 2.0 client built on top of PosixLineProcess.
//  Supports both ACP (jsonrpc: "2.0") and Codex app-server (omits jsonrpc field).
//  Public macOS APIs only.
//

import Foundation

struct JsonRpcError: Error, LocalizedError, Sendable {
    let code: Int
    let message: String
    let data: JSONValue?

    var errorDescription: String? {
        if let data, !data.isNull {
            return "\(message) \(data.compactJSONString)"
        }
        return message
    }
}

extension JSONValue {
    var compactJSONString: String {
        guard let data = try? JSONEncoder().encode(self) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}

actor JsonRpcClient {
    typealias NotifyHandler = @Sendable (_ method: String, _ params: [String: JSONValue]) async -> Void
    typealias RequestHandler = @Sendable (_ method: String, _ params: [String: JSONValue], _ id: JSONValue) async throws -> JSONValue

    private let includeJsonRpcField: Bool
    private let onNotify: NotifyHandler
    private let onRequest: RequestHandler
    private let onNonJSON: @Sendable (String) -> Void
    private let onExit: @Sendable (ProcessExitInfo) -> Void

    private enum IncomingFrame: Sendable {
        case json(JSONValue)
        case exited(ProcessExitInfo)
    }

    private var process: PosixLineProcess?
    private var incomingQueue: BoundedFrameQueue<IncomingFrame>?
    private var incomingTask: Task<Void, Never>?
    private var nextID: Int = 0
    private var pending: [String: CheckedContinuation<JSONValue, Error>] = [:]

    init(
        includeJsonRpcField: Bool = true,
        onNotify: @escaping NotifyHandler = { _, _ in },
        onRequest: @escaping RequestHandler = { _, _, _ in .null },
        onNonJSON: @escaping @Sendable (String) -> Void = { _ in },
        onExit: @escaping @Sendable (ProcessExitInfo) -> Void = { _ in }
    ) {
        self.includeJsonRpcField = includeJsonRpcField
        self.onNotify = onNotify
        self.onRequest = onRequest
        self.onNonJSON = onNonJSON
        self.onExit = onExit
    }

    func start(
        executablePath: String,
        arguments: [String],
        workingDirectory: String,
        environment: [String: String]
    ) throws {
        let frameQueue = BoundedFrameQueue<IncomingFrame>(capacity: 2048)

        let proc: PosixLineProcess
        do {
            proc = try PosixLineProcess(
                executablePath: executablePath,
                arguments: arguments,
                workingDirectory: workingDirectory,
                environment: environment,
                onJSON: { message in
                    frameQueue.enqueue(.json(message))
                },
                onNonJSON: onNonJSON,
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

        // Single FIFO consumer loop guarantees stdout lines and exit events are
        // processed in exact emission order (never scrambled by unstructured Tasks).
        self.incomingTask = Task { [weak self] in
            defer { frameQueue.close() }
            for await frame in frameQueue.stream {
                frameQueue.didConsumeOne()
                guard let self else { break }
                switch frame {
                case .json(let msg):
                    await self.handleIncoming(msg)
                case .exited(let info):
                    await self.handleExit(info)
                }
            }
        }
    }

    var isAlive: Bool {
        process?.isAlive ?? false
    }

    func call(method: String, params: [String: JSONValue] = [:]) async throws -> JSONValue {
        try Task.checkCancellation()
        guard let process, process.isAlive else {
            throw PosixProcessError.processNotRunning
        }
        nextID += 1
        let reqID = nextID
        let key = String(reqID)

        var payload: [String: JSONValue] = [
            "id": .int(reqID),
            "method": .string(method),
            "params": .object(params)
        ]
        if includeJsonRpcField {
            payload["jsonrpc"] = .string("2.0")
        }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                pending[key] = continuation
                do {
                    try process.writeJSON(.object(payload))
                } catch {
                    pending.removeValue(forKey: key)
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            Task { await self.cancelPending(key: key) }
        }
    }

    private func cancelPending(key: String) {
        guard let continuation = pending.removeValue(forKey: key) else { return }
        continuation.resume(throwing: CancellationError())
    }

    func notify(method: String, params: [String: JSONValue]? = nil) {
        guard let process, process.isAlive else { return }
        var payload: [String: JSONValue] = ["method": .string(method)]
        if let params {
            payload["params"] = .object(params)
        }
        if includeJsonRpcField {
            payload["jsonrpc"] = .string("2.0")
        }
        try? process.writeJSON(.object(payload))
    }

    func close() {
        let waiting = pending
        pending.removeAll()
        for continuation in waiting.values {
            continuation.resume(throwing: CancellationError())
        }
        incomingQueue?.close()
        incomingQueue = nil
        process?.terminate()
        process = nil
        incomingTask?.cancel()
        incomingTask = nil
    }

    // MARK: - Incoming Dispatch

    private func handleIncoming(_ message: JSONValue) async {
        guard let obj = message.objectValue else { return }
        let method = obj["method"]?.stringValue
        let idValue = obj["id"]

        // Response to one of our outgoing RPC calls.
        if let idValue, !idValue.isNull, method == nil {
            let key = Self.idKey(idValue)
            guard let continuation = pending.removeValue(forKey: key) else { return }
            if let errorObj = obj["error"]?.objectValue {
                let code = errorObj["code"]?.intValue ?? -32603
                let text = errorObj["message"]?.stringValue ?? "RPC error"
                continuation.resume(throwing: JsonRpcError(code: code, message: text, data: errorObj["data"]))
            } else {
                continuation.resume(returning: obj["result"] ?? .null)
            }
            return
        }

        // Incoming server request expecting a response (e.g., permission approval or user input).
        if let method, let idValue, !idValue.isNull {
            let params = obj["params"]?.objectValue ?? [:]
            // Launch response handling in a child task so incoming notifications/other requests stay unblocked,
            // while still starting synchronously in actor turn order.
            let handler = onRequest
            let includeField = includeJsonRpcField
            let proc = process
            Task {
                var response: [String: JSONValue] = ["id": idValue]
                if includeField { response["jsonrpc"] = .string("2.0") }
                do {
                    let result = try await handler(method, params, idValue)
                    response["result"] = result
                } catch {
                    response["error"] = .object([
                        "code": .int(-32603),
                        "message": .string(error.localizedDescription)
                    ])
                }
                try? proc?.writeJSON(.object(response))
            }
            return
        }

        // Notification from the agent process.
        if let method {
            let params = obj["params"]?.objectValue ?? [:]
            await onNotify(method, params)
        }
    }

    private func handleExit(_ info: ProcessExitInfo) {
        let error = JsonRpcError(
            code: -32000,
            message: info.spawnError ?? "Agent exited (\(info.summaryLine))",
            data: nil
        )
        let waiting = pending
        pending.removeAll()
        for continuation in waiting.values {
            continuation.resume(throwing: error)
        }
        onExit(info)
    }

    private static func idKey(_ id: JSONValue) -> String {
        switch id {
        case .int(let n): return String(n)
        case .string(let s): return s
        case .double(let d): return String(Int(d))
        default: return id.compactJSONString
        }
    }
}
