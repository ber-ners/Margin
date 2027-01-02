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

    private static let maxHeaderBytes = 32 * 1024
    private static let maxBodyBytes = 4 * 1024 * 1024
    private static let maxConcurrentConnections = 64
    private static let allowedHosts: Set<String> = ["127.0.0.1", "localhost", "::1"]
    private static let singleValueHeaders: Set<String> = ["host", "origin", "authorization", "content-length"]

    private let tokenProvider: () -> String?
    private let policyProvider: () -> AgentIntegrationPolicy
    private let handlerQueue: DispatchQueue
    private let readHandlerQueue: DispatchQueue
    private let statusHandler: StatusHandler
    private let requestedPort: Int
    private let defaultActor: String
    private let queue = DispatchQueue(label: "io.github.ber-ners.Margin.agent.ipc", qos: .userInitiated)
    // Listeners and connections are owned by the serial Network callback queue.
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private let activeConnectionsLock = NSLock()
    private var activeConnectionIDs: Set<ObjectIdentifier> = []
    private var listener: NWListener?
    /// Optional IPv6 loopback listener (`::1`) sharing the IPv4 port so
    /// `http://localhost` and `http://[::1]` clients connect too.
    private var ipv6Listener: NWListener?
    private let portLock = NSLock()
    private var readyPort: Int?
    private var listenerActive = false

    // Settings and tests read this off queue. Never advertise a port before
    // NWListener reports ready, even if a fixed port was requested.
    var boundPort: Int? { portLock.withLock { readyPort } }

    func isConfigured(forPort port: Int) -> Bool {
        portLock.withLock { listenerActive && (requestedPort == port || readyPort == port) }
    }

    init(
        tokenProvider: @escaping () -> String?,
        policyProvider: @escaping () -> AgentIntegrationPolicy,
        port: Int = AgentIntegrationPolicy.defaultPortForBuild,
        defaultActor: String = "agent",
        handlerQueue: DispatchQueue = .main,
        readHandlerQueue: DispatchQueue = DispatchQueue(
            label: "io.github.ber-ners.Margin.agent.ipc.read",
            qos: .userInitiated
        ),
        statusHandler: @escaping StatusHandler = { _ in }
    ) throws {
        self.tokenProvider = tokenProvider
        self.policyProvider = policyProvider
        self.requestedPort = port
        self.defaultActor = defaultActor
        self.handlerQueue = handlerQueue
        self.readHandlerQueue = readHandlerQueue
        self.statusHandler = statusHandler
    }

    deinit { cancelListenersAndConnections() }

    func start() throws {
        try queue.sync {
            guard listener == nil else { return }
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
            newListener.stateUpdateHandler = { [weak self, weak newListener] state in
                guard let self, let newListener, self.listener === newListener else { return }
                switch state {
                case .ready:
                    guard let port = newListener.port else { return }
                    self.portLock.withLock { self.readyPort = Int(port.rawValue) }
                    self.startIPv6ListenerOnQueue(port: port)
                    self.statusHandler(.listening(port: Int(port.rawValue)))
                case .failed(let error):
                    self.cancelListenersAndConnections()
                    self.statusHandler(.failed(error.localizedDescription))
                case .cancelled:
                    self.cancelListenersAndConnections()
                    self.statusHandler(.stopped)
                default: break
                }
            }
            newListener.newConnectionHandler = { [weak self, weak newListener] connection in
                guard let self, let newListener, self.listener === newListener else { connection.cancel(); return }
                self.accept(connection)
            }
            listener = newListener
            portLock.withLock { listenerActive = true }
            newListener.start(queue: queue)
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
        v6.stateUpdateHandler = { [weak self, weak v6] state in
            guard let self, let v6, self.ipv6Listener === v6 else { return }
            switch state {
            case .failed, .cancelled:
                self.ipv6Listener = nil
                v6.cancel()
            default: break
            }
        }
        v6.newConnectionHandler = { [weak self, weak v6] connection in
            guard let self, let v6, self.ipv6Listener === v6 else { connection.cancel(); return }
            self.accept(connection)
        }
        ipv6Listener = v6
        v6.start(queue: queue)
    }

    func stop() {
        queue.sync { cancelListenersAndConnections() }
        statusHandler(.stopped)
    }

    private func cancelListenersAndConnections() {
        portLock.withLock {
            readyPort = nil
            listenerActive = false
        }
        listener?.cancel()
        listener = nil
        ipv6Listener?.cancel()
        ipv6Listener = nil
        let existing = Array(connections.values)
        connections.removeAll()
        activeConnectionsLock.withLock { activeConnectionIDs.removeAll() }
        for connection in existing { connection.cancel() }
    }

    // MARK: - Connection lifecycle

    private func accept(_ connection: NWConnection) {
        guard connections.count < Self.maxConcurrentConnections else {
            connection.cancel()
            return
        }
        let connID = ObjectIdentifier(connection)
        connections[connID] = connection
        activeConnectionsLock.withLock { _ = activeConnectionIDs.insert(connID) }

        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection else { return }
            if case .failed(let error) = state {
                self.finish(connection, error: error)
            } else if case .cancelled = state {
                let id = ObjectIdentifier(connection)
                self.connections.removeValue(forKey: id)
                self.activeConnectionsLock.withLock { _ = self.activeConnectionIDs.remove(id) }
            }
        }
        connection.start(queue: queue)
        // Bound unfinished requests only. A complete request may still be
        // waiting for its operation to finish on the main queue.
        let timeout = DispatchWorkItem { [weak self, weak connection] in
            guard let self, let connection else { return }
            self.finish(connection, error: nil)
        }
        queue.asyncAfter(deadline: .now() + 15, execute: timeout)

        var buffer = Data()
        func receive() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] content, _, isComplete, error in
                guard let self, self.connections[ObjectIdentifier(connection)] != nil else {
                    timeout.cancel()
                    connection.cancel()
                    return
                }
                if let content { buffer.append(content) }
                if let error {
                    timeout.cancel()
                    self.finish(connection, error: error)
                    return
                }
                if self.processBuffer(&buffer, on: connection) {
                    timeout.cancel()
                    return
                }
                if isComplete {
                    timeout.cancel()
                    if !buffer.isEmpty {
                        self.send(connection, status: 400, json: JSONRPCResponse.failure(
                            id: .null, code: AgentErrorCode.invalidParams.rpcCode,
                            message: "Incomplete HTTP request",
                            data: Self.errorData(code: .invalidParams)
                        ))
                    } else {
                        self.finish(connection, error: nil)
                    }
                    return
                }
                receive()
            }
        }
        receive()
    }

    /// Returns false only when more bytes are needed.
    private func processBuffer(_ buffer: inout Data, on connection: NWConnection) -> Bool {
        let separator = buffer.range(of: Data("\r\n\r\n".utf8))
        guard (separator?.upperBound ?? buffer.count) <= Self.maxHeaderBytes else {
            send(connection, status: 431, json: JSONRPCResponse.failure(
                id: .null, code: AgentErrorCode.invalidParams.rpcCode, message: "HTTP headers exceed 32 KB",
                data: Self.errorData(code: .invalidParams)
            ))
            return true
        }
        guard let separator else { return false }
        let headerData = buffer.subdata(in: buffer.startIndex..<separator.lowerBound)
        let bodyStart = separator.upperBound
        guard let headerText = String(data: headerData, encoding: .utf8) else {
            send(connection, status: 400, json: JSONRPCResponse.failure(
                id: .null, code: AgentErrorCode.invalidParams.rpcCode, message: "Invalid HTTP headers",
                data: Self.errorData(code: .invalidParams)
            ))
            return true
        }
        guard let parsed = Self.parseHeaderBlock(headerText) else {
            send(connection, status: 400, json: JSONRPCResponse.failure(
                id: .null, code: AgentErrorCode.invalidParams.rpcCode, message: "Malformed HTTP headers",
                data: Self.errorData(code: .invalidParams)
            ))
            return true
        }
        let requestLine = parsed.requestLine
        let headers = parsed.headers
        let requestMethod = requestLine.split(whereSeparator: \.isWhitespace).first.map(String.init)?.uppercased() ?? ""
        if headers["transfer-encoding"] != nil {
            send(connection, status: 501, json: JSONRPCResponse.failure(
                id: .null, code: AgentErrorCode.invalidParams.rpcCode,
                message: "Transfer-Encoding is not supported",
                data: Self.errorData(code: .invalidParams)
            ))
            return true
        }
        let contentLength: Int
        if let text = headers["content-length"] {
            guard !text.isEmpty,
                  text.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let parsedLength = Int(text),
                  parsedLength >= 0 else {
                send(connection, status: 400, json: JSONRPCResponse.failure(
                    id: .null, code: AgentErrorCode.invalidParams.rpcCode, message: "Invalid Content-Length",
                    data: Self.errorData(code: .invalidParams)
                ))
                return true
            }
            contentLength = parsedLength
        } else if requestMethod == "GET" {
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
        guard buffer.count >= bodyStart + contentLength else { return false }
        let body = buffer.subdata(in: bodyStart..<(bodyStart + contentLength))
        buffer.removeSubrange(buffer.startIndex..<(bodyStart + contentLength))
        handleRequest(requestLine: requestLine, headers: headers, body: body, on: connection)
        return true
    }

    private static func parseHeaderBlock(_ text: String) -> (requestLine: String, headers: [String: String])? {
        let lines = text.split(separator: "\r\n", omittingEmptySubsequences: false)
        guard let first = lines.first, !first.isEmpty else { return nil }
        var result: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { return nil }
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
            guard !key.isEmpty, !key.contains(where: \.isWhitespace) else { return nil }
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            if singleValueHeaders.contains(key), result[key] != nil {
                return nil
            }
            result[key] = value
        }
        return (String(first), result)
    }

    private func handleRequest(requestLine: String, headers: [String: String], body: Data, on connection: NWConnection) {
        let parts = requestLine.split(whereSeparator: \.isWhitespace).map(String.init)
        let method = parts.first?.uppercased() ?? ""
        let path = parts.dropFirst().first ?? ""
        let policy = policyProvider()

        guard Self.hostAllowed(headers["host"]) else {
            send(connection, status: 403, json: Self.forbiddenResponse(id: .null))
            return
        }
        if let origin = headers["origin"], !Self.originAllowed(origin) {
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
        let connID = ObjectIdentifier(connection)
        let targetQueue = MarginAgentService.isReadOnlyCall(method: request.method, params: params)
            ? readHandlerQueue
            : handlerQueue
        targetQueue.async { [weak self] in
            // A fully received write can sit on the handler queue while Settings
            // stops or replaces the listener. Check active connection IDs via lock
            // so the main thread never blocks behind AgentIPCServer.queue I/O.
            guard let self, self.activeConnectionsLock.withLock({
                self.activeConnectionIDs.contains(connID)
            }) else { return }
            do {
                let result = try serviceHandler(request.method, params, self.defaultActor)
                let response = JSONRPCResponse.success(id: request.id, result: result.response)
                self.queue.async {
                    guard self.connections[connID] === connection else { return }
                    self.send(connection, status: 200, json: response)
                }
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
                self.queue.async {
                    guard self.connections[connID] === connection else { return }
                    self.send(connection, status: 200, json: response)
                }
            } catch {
                let response = JSONRPCResponse.failure(
                    id: request.id, code: AgentErrorCode.internalError.rpcCode,
                    message: error.localizedDescription,
                    data: Self.errorData(code: .internalError)
                )
                self.queue.async {
                    guard self.connections[connID] === connection else { return }
                    self.send(connection, status: 200, json: response)
                }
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
        guard let raw = value?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return false }
        let lower = raw.lowercased()
        let hostPart: String
        let portPart: Substring?
        if lower.hasPrefix("[") {
            guard let closeIdx = lower.firstIndex(of: "]") else { return false }
            hostPart = String(lower[lower.index(after: lower.startIndex)..<closeIdx])
            let remainder = lower[lower.index(after: closeIdx)...]
            if remainder.isEmpty {
                portPart = nil
            } else if remainder.hasPrefix(":") {
                portPart = remainder.dropFirst()
            } else {
                return false
            }
        } else if let colonIdx = lower.firstIndex(of: ":") {
            hostPart = String(lower[..<colonIdx])
            portPart = lower[lower.index(after: colonIdx)...]
        } else {
            hostPart = lower
            portPart = nil
        }
        guard allowedHosts.contains(hostPart) else { return false }
        if let portPart {
            guard !portPart.isEmpty,
                  portPart.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let port = Int(portPart),
                  (1...65_535).contains(port) else {
                return false
            }
        }
        return true
    }

    private static func originAllowed(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              components.user == nil,
              components.password == nil,
              components.path.isEmpty,
              components.query == nil,
              components.fragment == nil,
              let host = components.host?.lowercased(),
              allowedHosts.contains(host) else {
            return false
        }
        if let port = components.port, !(1...65_535).contains(port) {
            return false
        }
        return true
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
        let writeTimeout = DispatchWorkItem { [weak self, weak connection] in
            guard let self, let connection else { return }
            self.finish(connection, error: nil)
        }
        queue.asyncAfter(deadline: .now() + 15, execute: writeTimeout)
        connection.send(content: data, completion: .contentProcessed { [weak self] _ in
            writeTimeout.cancel()
            self?.finish(connection, error: nil)
        })
    }

    private func finish(_ connection: NWConnection, error: Error?) {
        if let error {
            NSLog("Margin agent IPC connection error: \(error.localizedDescription)")
        }
        let id = ObjectIdentifier(connection)
        connections.removeValue(forKey: id)
        activeConnectionsLock.withLock { _ = activeConnectionIDs.remove(id) }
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
        case 431: return "Request Header Fields Too Large"
        case 501: return "Not Implemented"
        default: return "Internal Server Error"
        }
    }
}

