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

@Suite("Agent IPC Server", .serialized)
struct AgentIPCServerTests {

    private static let token = "test-agent-token-0123456789abcdef"

    private final class Harness {
        let database: LocalDatabase
        let store: LocalWorkspaceStore
        let captureStore: SQLiteCaptureStore
        let operationStore: AgentOperationStore
        let service: MarginAgentService
        private final class FailureBox { var message: String? }

        let server: AgentIPCServer
        let session: URLSession
        private let statusLock = NSLock()
        private let failureBox: FailureBox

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
            let statusLock = self.statusLock
            let box = FailureBox()
            server = try AgentIPCServer(
                tokenProvider: { AgentIPCServerTests.token },
                policyProvider: { AgentIntegrationPolicy(enabled: true, accessMode: .readWrite, allowDelete: true) },
                port: 0,
                statusHandler: { status in
                    if status.state == .failed, let message = status.message {
                        statusLock.withLock { box.message = message }
                    }
                }
            )
            self.failureBox = box
            let handlerService = self.service
            session = URLSession(configuration: .ephemeral)
            server.configure { method, params, actor in
                try handlerService.handle(method: method, params: params, actor: actor)
            }
            try server.start()
        }

        deinit { server.stop(); session.invalidateAndCancel() }

        var baseURL: URL {
            get async throws {
                let deadline = Date().addingTimeInterval(15)
                while Date() < deadline {
                    if let message = statusLock.withLock({ failureBox.message }) {
                        throw TestError.listenerFailed(message)
                    }
                    if let port = server.boundPort, port > 0 {
                        return URL(string: "http://127.0.0.1:\(port)")!
                    }
                    try await Task.sleep(for: .milliseconds(10))
                }
                throw TestError.serverDidNotBind
            }
        }
    }

    private enum TestError: Error { case serverDidNotBind, listenerFailed(String), invalidResponse }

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
        #expect(health["buildVariant"] as? String == (BuildConfig.isDebug ? "debug" : "release"))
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

    @Test func stoppingAndRestartingClearsTheBoundPort() async throws {
        let h = try Harness()
        _ = try await h.baseURL
        h.server.stop()
        #expect(h.server.boundPort == nil)
        try h.server.start()
        try h.server.start()
        let url = try await h.baseURL
        let (_, response) = try await h.session.data(from: url.appendingPathComponent("health"))
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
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
        let operationID = try #require(result["operationId"] as? String)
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

        let undo = try await post(h, body: Self.rpc("undo.apply", params: ["operationId": operationID]), headers: headers)
        #expect(undo.status == 200)
        #expect(undo.json["error"] == nil)
        #expect(try h.store.taskSnapshot().isEmpty)
    }

    @Test func missingUserSpecifiedRecordsHaveNonRetryableNotFoundErrors() async throws {
        let h = try Harness()
        let headers = ["Content-Type": "application/json", "Authorization": "Bearer \(Self.token)"]
        let missing = UUID().uuidString
        let calls: [(String, [String: Any])] = [
            ("lists.get", ["id": missing]), ("lists.update", ["id": missing]), ("lists.delete", ["id": missing]),
            ("tasks.get", ["id": missing]), ("tasks.update", ["id": missing]),
            ("tasks.setCompleted", ["id": missing, "isCompleted": true]), ("tasks.delete", ["id": missing]),
            ("events.get", ["id": missing]), ("events.update", ["id": missing]), ("events.delete", ["id": missing]),
            ("blocks.get", ["id": missing]), ("blocks.move", ["id": missing]),
            ("blocks.setCompleted", ["id": missing, "isCompleted": true]), ("blocks.delete", ["id": missing]),
            ("blocks.create", ["taskId": missing, "startDate": "2026-06-15T09:00:00Z",
                               "endDate": "2026-06-15T10:00:00Z"])
        ]
        for (method, params) in calls {
            let response = try await post(h, body: Self.rpc(method, params: params), headers: headers)
            #expect(response.status == 200, "HTTP for \(method)")
            let error = try #require(response.json["error"] as? [String: Any], "Missing error for \(method)")
            let data = try #require(error["data"] as? [String: Any], "Missing error data for \(method)")
            #expect(error["code"] as? Int == AgentErrorCode.notFound.rpcCode, "RPC code for \(method)")
            #expect(data["errorCode"] as? String == "NOT_FOUND", "Structured code for \(method)")
            #expect(data["retryable"] as? Bool == false, "Retryability for \(method)")
            #expect((error["message"] as? String)?.contains(missing) == true, "Record ID for \(method)")
        }
        #expect(try h.operationStore.listOperations(limit: 10, includeUndone: true).isEmpty)
    }

    @Test func sqliteQueryFailureIsNotMisreportedAsMissing() async throws {
        let h = try Harness()
        // The harness owns its own in-memory SQLite DB; deliberately remove the
        // queried table so preparation fails rather than returning an empty row set.
        try h.database.execute("ALTER TABLE events RENAME TO unavailable_events")
        let headers = ["Content-Type": "application/json", "Authorization": "Bearer \(Self.token)"]
        let response = try await post(h, body: Self.rpc("events.get", params: ["id": UUID().uuidString]), headers: headers)
        let error = try #require(response.json["error"] as? [String: Any])
        let data = try #require(error["data"] as? [String: Any])
        #expect(response.status == 200)
        #expect(error["code"] as? Int == AgentErrorCode.internalError.rpcCode)
        #expect(data["errorCode"] as? String == "INTERNAL_ERROR")
        #expect(data["retryable"] as? Bool == false)
    }

    @Test func keyedPlanCanBeResentAndReturnsTheSameReceipt() async throws {
        let h = try Harness()
        defer { h.server.stop() }
        let headers = ["Content-Type": "application/json", "Authorization": "Bearer \(Self.token)"]
        let requestID = UUID().uuidString
        let body = Self.rpc("plan.apply", params: [
            "requestId": requestID, "operations": [["type": "createTask", "title": "IPC plan task"]]
        ])
        let first = try await post(h, body: body, headers: headers)
        let replay = try await post(h, body: body, headers: headers)
        let firstResult = try #require(first.json["result"] as? [String: Any])
        let replayResult = try #require(replay.json["result"] as? [String: Any])
        #expect(firstResult["operationId"] as? String == requestID)
        #expect(NSDictionary(dictionary: firstResult) == NSDictionary(dictionary: replayResult))
        #expect(try h.store.taskSnapshot().count == 1)
    }

    @Test func readOnlyRpcRunsOffMainQueueAndBoundedDateQueriesWork() async throws {
        let h = try Harness()
        defer { h.server.stop() }
        let headers = ["Content-Type": "application/json", "Authorization": "Bearer \(Self.token)"]

        // Seed events and blocks across different months to verify SQL date window bounds.
        _ = try h.service.handle(method: "events.create", params: [
            "title": .string("Far past event"),
            "startDate": .string("2025-01-10T10:00:00Z"),
            "endDate": .string("2025-01-10T11:00:00Z")
        ])
        _ = try h.service.handle(method: "events.create", params: [
            "title": .string("Target window event"),
            "startDate": .string("2026-06-15T10:00:00Z"),
            "endDate": .string("2026-06-15T11:00:00Z")
        ])
        let taskRes = try h.service.handle(method: "tasks.create", params: ["title": .string("Scoped task")])
        let taskID = try #require(taskRes.response.data["task"]?["id"]?.stringValue)
        _ = try h.service.handle(method: "blocks.create", params: [
            "taskId": .string(taskID),
            "startDate": .string("2025-01-10T13:00:00Z"),
            "endDate": .string("2025-01-10T14:00:00Z"),
            "conflictPolicy": .string("allow")
        ])
        _ = try h.service.handle(method: "blocks.create", params: [
            "taskId": .string(taskID),
            "startDate": .string("2026-06-15T13:00:00Z"),
            "endDate": .string("2026-06-15T14:00:00Z"),
            "conflictPolicy": .string("allow")
        ])

        final class ThreadFlag: @unchecked Sendable {
            private let lock = NSLock()
            var readRanOnMain: Bool?
            func record(_ isMain: Bool) { lock.withLock { readRanOnMain = isMain } }
            var value: Bool? { lock.withLock { readRanOnMain } }
        }
        let flag = ThreadFlag()
        let service = h.service
        h.server.configure { method, params, actor in
            if method == "events.list" {
                flag.record(Thread.isMainThread)
            }
            return try service.handle(method: method, params: params, actor: actor)
        }

        let eventsResp = try await post(h, body: Self.rpc("events.list", params: [
            "from": "2026-06-15T00:00:00Z",
            "to": "2026-06-16T00:00:00Z"
        ]), headers: headers)
        #expect(eventsResp.status == 200)
        #expect(flag.value == false, "Read-only RPCs should execute off the main thread")
        let evResult = try #require(eventsResp.json["result"] as? [String: Any])
        let evData = try #require(evResult["data"] as? [String: Any])
        let events = try #require(evData["events"] as? [[String: Any]])
        #expect(events.map { $0["title"] as? String } == ["Target window event"])

        let blocksResp = try await post(h, body: Self.rpc("blocks.list", params: [
            "from": "2026-06-15T00:00:00Z",
            "to": "2026-06-16T00:00:00Z"
        ]), headers: headers)
        #expect(blocksResp.status == 200)
        let blkResult = try #require(blocksResp.json["result"] as? [String: Any])
        let blkData = try #require(blkResult["data"] as? [String: Any])
        let blocks = try #require(blkData["blocks"] as? [[String: Any]])
        #expect(blocks.count == 1)
    }
}
