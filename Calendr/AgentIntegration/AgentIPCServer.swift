//
//  AgentIPCServer.swift
//  Calendr
//
//  Minimal loopback-only HTTP/1.1 + JSON-RPC 2.0 endpoint. All service calls
//  hop to the main queue so RxSwift subjects (workspace changes and capture
//  inbox) publish on the same thread as UI actions.
//  Public macOS APIs only (Network + Foundation).
//

import Foundation
import Network

struct AgentRuntimeServerStatus: Equatable, Sendable {
    enum State: String, Sendable { case stopped, listening, failed }

    let state: State
    let port: Int?
    let message: String?

    static let stopped = AgentRuntimeServerStatus(state: .stopped, port: nil, message: nil)
    static func listening(port: Int) -> AgentRuntimeServerStatus {
        AgentRuntimeServerStatus(state: .listening, port: port, message: nil)
    }
    static func failed(_ message: String) -> AgentRuntimeServerStatus {
        AgentRuntimeServerStatus(state: .failed, port: nil, message: message)
    }
}

private struct JSONRPCRequest: Decodable {
    let jsonrpc: String
    let id: JSONValue?
    let method: String
    let params: JSONValue?
}

private struct JSONRPCErrorPayload: Encodable {
    let code: Int
    let message: String
    let data: JSONValue?
}

private struct JSONRPCResponse: Encodable {
    let jsonrpc: String
    let id: JSONValue?
    let result: AgentServiceResponse?
    let error: JSONRPCErrorPayload?

    private enum CodingKeys: String, CodingKey { case jsonrpc, id, result, error }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(jsonrpc, forKey: .jsonrpc)
        try container.encodeIfPresent(id, forKey: .id)
        try container.encodeIfPresent(result, forKey: .result)
        try container.encodeIfPresent(error, forKey: .error)
    }

    static func success(id: JSONValue?, result: AgentServiceResponse) -> JSONRPCResponse {
        JSONRPCResponse(jsonrpc: "2.0", id: id, result: result, error: nil)
    }

    static func failure(id: JSONValue?, code: Int, message: String, data: JSONValue? = nil) -> JSONRPCResponse {
        JSONRPCResponse(jsonrpc: "2.0", id: id, result: nil,
                        error: JSONRPCErrorPayload(code: code, message: message, data: data))
    }
}

final class AgentIPCServer {
    typealias Handler = (String, [String: JSONValue]?, String) throws -> AgentDispatchResult
    typealias StatusHandler = (AgentRuntimeServerStatus) -> Void

    private static let maxBodyBytes = 4 * 1024 * 1024
    private static let allowedHosts: Set<String> = ["127.0.0.1", "localhost", "::1"]

    private let tokenProvider: () -> String?
    private let policyProvider: () -> AgentIntegrationPolicy
    private let handlerQueue: DispatchQueue
    private let statusHandler: StatusHandler
    private let requestedPort: Int
    private let queue = DispatchQueue(label: "io.github.ber-ners.Margin.agent.ipc", qos: .userInitiated)
    private let connectionLock = NSLock()
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var listener: NWListener?
    /// Optional IPv6 loopback listener (`::1`) sharing the IPv4 port so
    /// `http://localhost` and `http://[::1]` clients connect too.
    private var ipv6Listener: NWListener?
    private var isRunning = false
    private var hasFailed = false
    private var ephemeralPort: Int?

    var boundPort: Int? { (listener?.port?.rawValue).map(Int.init) ?? ephemeralPort }

    func isConfigured(forPort port: Int) -> Bool {
        queue.sync {
            guard listener != nil, !hasFailed else { return false }
            let activePort = (listener?.port?.rawValue).map(Int.init) ?? ephemeralPort
            if activePort == port { return true }
            return port > 0 && requestedPort == port
        }
    }

    init(
        tokenProvider: @escaping () -> String?,
        policyProvider: @escaping () -> AgentIntegrationPolicy,
        port: Int = AgentIntegrationPolicy.defaultPortForBuild,
        handlerQueue: DispatchQueue = .main,
        statusHandler: @escaping StatusHandler = { _ in }
    ) throws {
        self.tokenProvider = tokenProvider
        self.policyProvider = policyProvider
        self.requestedPort = port
        self.handlerQueue = handlerQueue
        self.statusHandler = statusHandler
    }

    deinit { listener?.cancel(); ipv6Listener?.cancel() }

    func start() throws {
        try queue.sync {
            guard !isRunning else { return }
            hasFailed = false
            let nwPort: NWEndpoint.Port
            if requestedPort == 0 {
                nwPort = .any
            } else {
                guard (1024...65535).contains(requestedPort),
                      let port = NWEndpoint.Port(rawValue: UInt16(requestedPort)) else {
                    throw AgentServiceError(code: .invalidState, message: "Invalid agent IPC port")
                }
                nwPort = port
            }
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: nwPort)
            parameters.allowLocalEndpointReuse = true
            let newListener = try NWListener(using: parameters)
            newListener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    let port = newListener.port?.rawValue ?? UInt16(0)
                    self.queue.async {
                        self.ephemeralPort = self.requestedPort == 0 ? Int(port) : nil
                        self.isRunning = true
                        self.hasFailed = false
                    }
                    if self.requestedPort == 0, let concrete = NWEndpoint.Port(rawValue: port) {
                        self.startIPv6ListenerOnQueue(port: concrete)
                    }
                    self.statusHandler(.listening(port: Int(port)))
                case .failed(let error):
                    self.queue.async {
                        self.isRunning = false
                        self.hasFailed = true
                    }
                    self.statusHandler(.failed(error.localizedDescription))
                case .cancelled:
                    self.queue.async { self.isRunning = false }
                    self.statusHandler(.stopped)
                default: break
                }
            }
            newListener.newConnectionHandler = { [weak self] connection in
                guard let self else { connection.cancel(); return }
                self.accept(connection)
            }
            newListener.start(queue: queue)
            listener = newListener
            // An ephemeral (port 0) listener gets its concrete port only once
            // ready, so the IPv6 companion starts from the state handler.
            if requestedPort != 0 { startIPv6ListenerOnQueue(port: nwPort) }
        }
    }

    /// Best-effort companion listener on `::1`. Failure is non-fatal: the IPv4
    /// listener stays authoritative and the status is unchanged.
    /// Must run on `queue`.
    private func startIPv6ListenerOnQueue(port: NWEndpoint.Port) {
        guard listener != nil, ipv6Listener == nil else { return }
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv6(.loopback), port: port)
        parameters.allowLocalEndpointReuse = true
        guard let v6 = try? NWListener(using: parameters) else { return }
        v6.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                self?.queue.async {
                    self?.ipv6Listener?.cancel()
                    self?.ipv6Listener = nil
                }
            default:
                break
            }
        }
        v6.newConnectionHandler = { [weak self] connection in
            guard let self else { connection.cancel(); return }
            self.accept(connection)
        }
        v6.start(queue: queue)
        ipv6Listener = v6
    }

    func stop() {
        queue.sync {
            guard let listener else { return }
            listener.cancel()
            self.listener = nil
            ipv6Listener?.cancel()
            ipv6Listener = nil
            isRunning = false
            hasFailed = false
            ephemeralPort = nil
            let active = connections
            connections.removeAll()
            for connection in active.values { connection.cancel() }
        }
        statusHandler(.stopped)
    }

    // MARK: - Connection lifecycle

    private func accept(_ connection: NWConnection) {
        connectionLock.lock()
        connections[ObjectIdentifier(connection)] = connection
        connectionLock.unlock()

        connection.start(queue: queue)

        var buffer = Data()
        func receive() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] content, _, isComplete, error in
                guard let self else { connection.cancel(); return }
                if let content { buffer.append(content) }
                if let error {
                    self.finish(connection, error: error)
                    return
                }
                if let handled = self.processBuffer(&buffer, on: connection) {
                    if handled { return } // A response has been sent; close after it flushes.
                }
                if isComplete {
                    if !buffer.isEmpty {
                        self.send(connection, status: 400, json: JSONRPCResponse.failure(
                            id: .null, code: AgentErrorCode.invalidParams.rpcCode,
                            message: "Incomplete HTTP request",
                            data: Self.errorData(code: .invalidParams)
                        ))
                    } else {
                        connection.cancel()
                    }
                    return
                }
                receive()
            }
        }
        receive()
    }

    /// Returns nil when more bytes are needed, true when a response was queued.
    private func processBuffer(_ buffer: inout Data, on connection: NWConnection) -> Bool? {
        guard let separator = buffer.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let headerData = buffer.subdata(in: buffer.startIndex..<separator.lowerBound)
        let bodyStart = separator.upperBound
        guard let headerText = String(data: headerData, encoding: .utf8) else {
            send(connection, status: 400, json: JSONRPCResponse.failure(
                id: .null, code: AgentErrorCode.invalidParams.rpcCode, message: "Invalid HTTP headers",
                data: Self.errorData(code: .invalidParams)
            ))
            return true
        }
        let headers = Self.parseHeaders(headerText)
        let requestMethod = (headers[""] ?? "").split(whereSeparator: \.isWhitespace).first.map(String.init)?.uppercased() ?? ""
        if headers["transfer-encoding"]?.lowercased().contains("chunked") == true {
            send(connection, status: 501, json: JSONRPCResponse.failure(
                id: .null, code: AgentErrorCode.invalidParams.rpcCode,
                message: "Transfer-Encoding chunked is not supported",
                data: Self.errorData(code: .invalidParams)
            ))
            return true
        }
        let contentLength: Int
        if let text = headers["content-length"], let parsed = Int(text), parsed >= 0 {
            contentLength = parsed
        } else if requestMethod == "GET", headers["content-length"] == nil {
            contentLength = 0
        } else {
            send(connection, status: 411, json: JSONRPCResponse.failure(
                id: .null, code: AgentErrorCode.invalidParams.rpcCode, message: "Content-Length is required",
                data: Self.errorData(code: .invalidParams)
            ))
            return true
        }
        guard contentLength <= Self.maxBodyBytes else {
            send(connection, status: 413, json: JSONRPCResponse.failure(
                id: .null, code: AgentErrorCode.invalidParams.rpcCode, message: "Request body exceeds 4 MB",
                data: Self.errorData(code: .invalidParams)
            ))
            return true
        }
        guard buffer.count >= bodyStart + contentLength else { return nil }
        let body = buffer.subdata(in: bodyStart..<(bodyStart + contentLength))
        buffer.removeSubrange(buffer.startIndex..<(bodyStart + contentLength))
        handleRequest(headers: headers, body: body, on: connection)
        return true
    }

    private static func parseHeaders(_ text: String) -> [String: String] {
        var result: [String: String] = [:]
        for (index, line) in text.split(separator: "\r\n", omittingEmptySubsequences: false).enumerated() {
            if index == 0 {
                result[""] = String(line)
                continue
            }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            result[key] = value
        }
        return result
    }

    private func handleRequest(headers: [String: String], body: Data, on connection: NWConnection) {
        let requestLine = headers[""] ?? ""
        let parts = requestLine.split(whereSeparator: \.isWhitespace).map(String.init)
        let method = parts.first?.uppercased() ?? ""
        let path = parts.dropFirst().first ?? ""
        let policy = policyProvider()

        guard Self.hostAllowed(headers["host"]) else {
            send(connection, status: 403, json: Self.forbiddenResponse(id: .null))
            return
        }
        if let origin = headers["origin"], !Self.hostAllowed(Self.host(from: origin)) {
            send(connection, status: 403, json: Self.forbiddenResponse(id: .null))
            return
        }

        if method == "GET", path == "/health" || path.hasPrefix("/health?") {
            let health: JSONValue = .object([
                "ok": .bool(true),
                "app": .string("Margin"),
                "buildVariant": .string(BuildConfig.isDebug ? "debug" : "release"),
                "apiVersion": .string("1"),
                "protocol": .string("jsonrpc-2.0"),
                "enabled": .bool(policy.enabled),
                "accessMode": .string(policy.accessMode.rawValue),
                "allowDelete": .bool(policy.allowDelete),
                "port": .int(boundPort ?? policy.port)
            ])
            sendData(connection, status: 200, body: (try? JSONEncoder().encode(health)) ?? Data("{}".utf8))
            return
        }

        guard method == "POST", path == "/rpc" || path.hasPrefix("/rpc?") else {
            send(connection, status: 404, json: JSONRPCResponse.failure(
                id: .null, code: AgentErrorCode.methodNotFound.rpcCode, message: "Unknown endpoint",
                data: Self.errorData(code: .methodNotFound)
            ))
            return
        }
        guard headers["content-type"]?.lowercased().hasPrefix("application/json") == true else {
            send(connection, status: 415, json: JSONRPCResponse.failure(
                id: .null, code: AgentErrorCode.invalidParams.rpcCode, message: "Content-Type must be application/json",
                data: Self.errorData(code: .invalidParams)
            ))
            return
        }
        guard let authorization = headers["authorization"], authorization.hasPrefix("Bearer ") else {
            send(connection, status: 401, json: Self.unauthorizedResponse(id: .null))
            return
        }
        let presented = String(authorization.dropFirst("Bearer ".count)).trimmingCharacters(in: .whitespaces)
        guard let token = tokenProvider(), constantTimeEquals(presented, token) else {
            send(connection, status: 401, json: Self.unauthorizedResponse(id: .null))
            return
        }
        guard let request = try? JSONDecoder().decode(JSONRPCRequest.self, from: body) else {
            send(connection, status: 200, json: JSONRPCResponse.failure(
                id: .null, code: AgentErrorCode.invalidParams.rpcCode, message: "Malformed JSON-RPC request",
                data: Self.errorData(code: .invalidParams)
            ))
            return
        }
        guard request.jsonrpc == "2.0" else {
            send(connection, status: 200, json: JSONRPCResponse.failure(
                id: request.id, code: AgentErrorCode.invalidParams.rpcCode, message: "jsonrpc must be 2.0",
                data: Self.errorData(code: .invalidParams)
            ))
            return
        }
        var params: [String: JSONValue]?
        if let value = request.params {
            guard let object = value.objectValue else {
                send(connection, status: 200, json: JSONRPCResponse.failure(
                    id: request.id, code: AgentErrorCode.invalidParams.rpcCode, message: "params must be an object",
                    data: Self.errorData(code: .invalidParams)
                ))
                return
            }
            params = object
        }

        guard let serviceHandler = registeredHandler() else {
            send(connection, status: 503, json: JSONRPCResponse.failure(
                id: request.id, code: AgentErrorCode.internalError.rpcCode,
                message: "Agent service is not configured",
                data: Self.errorData(code: .internalError)
            ))
            return
        }
        handlerQueue.async { [weak self] in
            guard let self else { return }
            do {
                let result = try serviceHandler(request.method, params, "agent")
                let response = JSONRPCResponse.success(id: request.id, result: result.response)
                self.queue.async { self.send(connection, status: 200, json: response) }
            } catch let error as AgentServiceError {
                var errorData: [String: JSONValue] = [
                    "errorCode": .string(error.code.rawValue),
                    "code": .string(error.code.rawValue),
                    "retryable": .bool(error.retryable)
                ]
                if let hint = error.hint { errorData["hint"] = .string(hint) }
                if let details = error.details { errorData["details"] = details }
                let data: JSONValue? = .object(errorData)
                let response = JSONRPCResponse.failure(
                    id: request.id, code: error.code.rpcCode, message: error.message, data: data
                )
                self.queue.async { self.send(connection, status: 200, json: response) }
            } catch {
                let response = JSONRPCResponse.failure(
                    id: request.id, code: AgentErrorCode.internalError.rpcCode,
                    message: error.localizedDescription,
                    data: Self.errorData(code: .internalError)
                )
                self.queue.async { self.send(connection, status: 200, json: response) }
            }
        }
    }

    private var configuredHandler: Handler?
    private let handlerLock = NSLock()

    func configure(handler: @escaping Handler) {
        handlerLock.lock()
        configuredHandler = handler
        handlerLock.unlock()
    }

    private func registeredHandler() -> Handler? {
        handlerLock.lock()
        defer { handlerLock.unlock() }
        return configuredHandler
    }



    private static func forbiddenResponse(id: JSONValue) -> JSONRPCResponse {
        JSONRPCResponse.failure(id: id, code: AgentErrorCode.permissionDenied.rpcCode,
                                message: "Only loopback Host and Origin values are allowed",
                                data: Self.errorData(code: .permissionDenied))
    }

    private static func unauthorizedResponse(id: JSONValue) -> JSONRPCResponse {
        JSONRPCResponse.failure(id: id, code: AgentErrorCode.unauthorized.rpcCode,
                                message: "Invalid or missing bearer token",
                                data: Self.errorData(code: .unauthorized))
    }

    private static func errorData(code: AgentErrorCode, retryable: Bool = false) -> JSONValue {
        .object([
            "errorCode": .string(code.rawValue),
            "code": .string(code.rawValue),
            "retryable": .bool(retryable)
        ])
    }

    private static func hostAllowed(_ value: String?) -> Bool {
        guard let value else { return false }
        let host = Self.host(from: value)
        return allowedHosts.contains(host)
    }

    private static func host(from value: String) -> String {
        var text = value.trimmingCharacters(in: .whitespaces)
        if let schemeRange = text.range(of: "://") { text = String(text[schemeRange.upperBound...]) }
        if let slash = text.firstIndex(of: "/") { text = String(text[..<slash]) }
        if text.hasPrefix("["), let end = text.firstIndex(of: "]") {
            return String(text[text.index(after: text.startIndex)..<end]).lowercased()
        }
        if let colon = text.lastIndex(of: ":") { text = String(text[..<colon]) }
        return text.lowercased()
    }

    // MARK: - HTTP output

    private func send(_ connection: NWConnection, status: Int, json: JSONRPCResponse) {
        let body = (try? JSONEncoder().encode(json)) ?? Data("{}".utf8)
        sendData(connection, status: status, body: body)
    }

    private func sendData(_ connection: NWConnection, status: Int, body: Data) {
        let reason = Self.reason(for: status)
        var data = Data("HTTP/1.1 \(status) \(reason)\r\n".utf8)
        data.append(Data("Content-Type: application/json; charset=utf-8\r\n".utf8))
        data.append(Data("Content-Length: \(body.count)\r\n".utf8))
        data.append(Data("Connection: close\r\n".utf8))
        data.append(Data("Cache-Control: no-store\r\n".utf8))
        data.append(Data("X-Content-Type-Options: nosniff\r\n\r\n".utf8))
        data.append(body)
        connection.send(content: data, completion: .contentProcessed { [weak self] _ in
            self?.finish(connection, error: nil)
        })
    }

    private func finish(_ connection: NWConnection, error: Error?) {
        if let error {
            NSLog("Margin agent IPC connection error: \(error.localizedDescription)")
        }
        connectionLock.lock()
        connections.removeValue(forKey: ObjectIdentifier(connection))
        connectionLock.unlock()
        connection.cancel()
    }

    private static func reason(for status: Int) -> String {
        switch status {
        case 200: return "OK"
        case 400: return "Bad Request"
        case 401: return "Unauthorized"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 405: return "Method Not Allowed"
        case 411: return "Length Required"
        case 413: return "Payload Too Large"
        case 415: return "Unsupported Media Type"
        case 501: return "Not Implemented"
        default: return "Internal Server Error"
        }
    }
}

