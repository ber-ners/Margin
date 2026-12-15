//
//  AgentIPCServerTests.swift
//  CalendrTests
//
//  Loopback-only coverage for the agent JSON-RPC endpoint. Each test binds an
//  ephemeral port (0) on 127.0.0.1 and never touches a persisted user store.
//

import Foundation
import Network
import Testing
@testable import Calendr

@Suite("Agent IPC Server")
struct AgentIPCServerTests {

    private static let token = "test-agent-token-0123456789abcdef"

    private final class Harness {
        let database: LocalDatabase
        let store: LocalWorkspaceStore
        let captureStore: SQLiteCaptureStore
        let operationStore: AgentOperationStore
        let service: MarginAgentService
        let server: AgentIPCServer
        let session: URLSession

        init() throws {
            database = try LocalDatabase(path: ":memory:")
            let dateProvider = MockDateProvider(
                calendar: .gregorian.with(timeZone: .gmt),
                now: .make(year: 2026, month: 6, day: 15, hour: 9)
            )
            store = try LocalWorkspaceStore(database: database, now: { dateProvider.now })
            captureStore = SQLiteCaptureStore(database: database, dateProvider: dateProvider)
            operationStore = AgentOperationStore(database: database)
            service = MarginAgentService(
                localWorkspaceStore: store,
                captureStore: captureStore,
                focusStore: FocusStore(store: store, recoverInterruptedOnLaunch: false),
                dateProvider: dateProvider,
                operationStore: operationStore,
                policyProvider: { AgentIntegrationPolicy(enabled: true, accessMode: .readWrite, allowDelete: true) }
            )
            let port = Self.availableTestPort()
            server = try AgentIPCServer(
                tokenProvider: { AgentIPCServerTests.token },
                policyProvider: { AgentIntegrationPolicy(enabled: true, accessMode: .readWrite, allowDelete: true) },
                port: port
            )
            let handlerService = self.service
            session = URLSession(configuration: .ephemeral)
            server.configure { method, params, actor in
                try handlerService.handle(method: method, params: params, actor: actor)
            }
            try server.start()
        }

        deinit { server.stop(); session.invalidateAndCancel() }

        private static let testPortLock = NSLock()
        private static var nextTestPort = 47830

        static func availableTestPort() -> Int {
            // Keep each parallel harness on a distinct loopback port. Asking the
            // kernel for port 0 and closing it before NWListener binds leaves a
            // race on busy CI runners.
            testPortLock.lock()
            defer { testPortLock.unlock() }
            while nextTestPort < 60000 {
                let port = nextTestPort
                nextTestPort += 1
                let fd = socket(AF_INET, SOCK_STREAM, 0)
                guard fd >= 0 else { continue }
                defer { close(fd) }
                var address = sockaddr_in()
                address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                address.sin_family = sa_family_t(AF_INET)
                address.sin_port = in_port_t(UInt16(port).bigEndian)
                address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
                let bindResult = withUnsafePointer(to: &address) { pointer in
                    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
                if bindResult == 0 { return port }
            }
            return 47822
        }

        var baseURL: URL {
            get async throws {
                let deadline = Date().addingTimeInterval(5)
                while Date() < deadline {
                    if let port = server.boundPort, port > 0 {
                        return URL(string: "http://127.0.0.1:\(port)")!
                    }
                    try await Task.sleep(for: .milliseconds(10))
                }
                throw TestError.serverDidNotBind
            }
        }
    }

    private enum TestError: Error { case serverDidNotBind, invalidResponse }

    private struct RPCResult {
        let status: Int
        let body: Data
        var json: [String: Any] { (try? JSONSerialization.jsonObject(with: body) as? [String: Any]) ?? [:] }
    }

    private static func rpc(_ method: String, params: [String: Any] = [:]) -> Data {
        let payload: [String: Any] = [
            "jsonrpc": "2.0", "id": 1, "method": method, "params": params
        ]
        return try! JSONSerialization.data(withJSONObject: payload)
    }

    private func post(_ harness: Harness, path: String = "/rpc", body: Data?,
                      headers: [String: String] = [:]) async throws -> RPCResult {
        let base = try await harness.baseURL
        var request = URLRequest(url: base.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.httpBody = body
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        let (data, response) = try await harness.session.data(for: request)
        return RPCResult(status: (response as? HTTPURLResponse)?.statusCode ?? -1, body: data)
    }

    /// Sends a raw HTTP/1.1 request over Network.framework so the Host header
    /// is controlled exactly (URLSession rewrites it on some OS versions).
    private func rawRequest(_ harness: Harness, host: String, body: String) async throws -> Int {
        let port = try await harness.baseURL.port ?? 0
        let connection = NWConnection(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: UInt16(port))!, using: .tcp)
        return try await withCheckedThrowingContinuation { continuation in
            let lock = NSLock()
            var finished = false
            func finish(_ result: Result<Int, Error>) {
                lock.lock()
                guard !finished else { lock.unlock(); return }
                finished = true
                lock.unlock()
                switch result {
                case .success(let status): continuation.resume(returning: status)
                case .failure(let error): continuation.resume(throwing: error)
                }
            }
            let request = "POST /rpc HTTP/1.1\r\nHost: \(host)\r\nContent-Type: application/json\r\nAuthorization: Bearer \(Self.token)\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
            connection.stateUpdateHandler = { state in
                if case .ready = state {
                    connection.send(content: Data(request.utf8), completion: .contentProcessed { error in
                        if let error { finish(.failure(error)) }
                    })
                } else if case .failed(let error) = state {
                    finish(.failure(error))
                }
            }
            connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, _, error in
                if let error {
                    finish(.failure(error))
                    return
                }
                let text = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
                let status = Int(text.split(separator: " ").dropFirst().first ?? "0") ?? 0
                finish(.success(status))
                connection.cancel()
            }
            connection.start(queue: .global(qos: .userInitiated))
        }
    }

    @Test func healthDoesNotRequireAuthorization() async throws {
        let h = try Harness()
        defer { h.server.stop() }
        let base = try await h.baseURL
        let (data, response) = try await h.session.data(for: URLRequest(url: base.appendingPathComponent("/health")))
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        let health = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(health["ok"] as? Bool == true)
        #expect(health["app"] as? String == "Margin")
        #expect(health["apiVersion"] as? String == "1")
    }

    @Test func rpcRejectsMissingWrongTokenWrongContentTypeAndForeignOrigin() async throws {
        let h = try Harness()
        defer { h.server.stop() }
        let body = Self.rpc("tasks.list")
        let jsonType = ["Content-Type": "application/json"]

        let missing = try await post(h, body: body, headers: jsonType)
        #expect(missing.status == 401)
        let wrongToken = try await post(h, body: body, headers: jsonType.merging(["Authorization": "Bearer wrong"]) { $1 })
        #expect(wrongToken.status == 401)
        let plainText = try await post(h, body: body, headers: [
            "Content-Type": "text/plain", "Authorization": "Bearer \(Self.token)"
        ])
        #expect(plainText.status == 415)
        let foreignOrigin = try await post(h, body: body, headers: jsonType.merging([
            "Authorization": "Bearer \(Self.token)", "Origin": "https://evil.example"
        ]) { $1 })
        #expect(foreignOrigin.status == 403)
        let loopbackOrigin = try await post(h, body: body, headers: jsonType.merging([
            "Authorization": "Bearer \(Self.token)", "Origin": "http://localhost"
        ]) { $1 })
        #expect(loopbackOrigin.status == 200)
    }

    @Test func foreignHostIsRejectedWithRawHTTP() async throws {
        let h = try Harness()
        defer { h.server.stop() }
        let body = String(decoding: Self.rpc("tasks.list"), as: UTF8.self)
        let status = try await rawRequest(h, host: "evil.example", body: body)
        #expect(status == 403)
    }

    @Test func authenticatedRpcRoundTripUpdatesSQLiteAndUndo() async throws {
        let h = try Harness()
        defer { h.server.stop() }
        let headers = [
            "Content-Type": "application/json", "Authorization": "Bearer \(Self.token)"
        ]

        let create = try await post(h, body: Self.rpc("tasks.create", params: ["title": "IPC task"]), headers: headers)
        #expect(create.status == 200)
        let createJSON = create.json
        let result = try #require(createJSON["result"] as? [String: Any])
        let taskData = try #require(result["data"] as? [String: Any])
        let task = try #require(taskData["task"] as? [String: Any])
        let id = try #require(task["id"] as? String)
        #expect(try h.store.taskSnapshot().count == 1)
        #expect(try h.store.taskSnapshot().first?.id.uuidString == id)

        let list = try await post(h, body: Self.rpc("tasks.list"), headers: headers)
        #expect(list.status == 200)
        let listResult = try #require(list.json["result"] as? [String: Any])
        let listData = try #require(listResult["data"] as? [String: Any])
        let tasks = try #require(listData["tasks"] as? [[String: Any]])
        #expect(tasks.count == 1)
        #expect(tasks.first?["title"] as? String == "IPC task")

        let undo = try await post(h, body: Self.rpc("undo.apply"), headers: headers)
        #expect(undo.status == 200)
        #expect(try h.store.taskSnapshot().isEmpty)
    }
}
