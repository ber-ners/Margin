//
//  AgentChatTests.swift
//  CalendrTests
//
//  Focused unit tests for Margin's built-in local CLI AI assistant:
//  sandbox migration, environment sanitization, CLI discovery parsing,
//  POSIX process-group NDJSON & JSON-RPC transport, transcript & handoff.
//

import XCTest
@testable import Calendr

final class AgentChatTests: XCTestCase {

    // MARK: - Sandbox Data Migration

    func testSandboxMigrationCopiesLegacyFilesAndPrefsWithoutDeletingOriginals() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("margin-mig-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let sourceDir = tempRoot.appendingPathComponent("old-container", isDirectory: true)
        let destDir = tempRoot.appendingPathComponent("new-app-support", isDirectory: true)
        let prefsURL = tempRoot.appendingPathComponent("old.plist")

        try fm.createDirectory(at: sourceDir, withIntermediateDirectories: true)
        try Data("sqlite-bytes".utf8).write(to: sourceDir.appendingPathComponent("margin.sqlite"))
        try Data("wal-bytes".utf8).write(to: sourceDir.appendingPathComponent("margin.sqlite-wal"))
        try Data("token123".utf8).write(to: sourceDir.appendingPathComponent(".agent-token"))

        let legacyPlist: NSDictionary = [
            "workspace_appearance": "glass",
            "NSWindow Frame Test": "ignored"
        ]
        legacyPlist.write(to: prefsURL, atomically: true)

        let suiteName = "margin.test.mig.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let first = SandboxDataMigrator.migrateIfNeeded(
            fromDataDirectory: sourceDir,
            toDataDirectory: destDir,
            fromPreferencesPlist: prefsURL,
            into: defaults,
            fileManager: fm
        )

        XCTAssertTrue(first.didMigrate)
        XCTAssertEqual(first.copiedFiles, [".agent-token", "margin.sqlite", "margin.sqlite-wal"])
        XCTAssertEqual(first.importedPreferenceKeys, 1)
        XCTAssertEqual(defaults.string(forKey: "workspace_appearance"), "glass")
        XCTAssertNil(defaults.object(forKey: "NSWindow Frame Test"))
        // Original container files remain intact as backup.
        XCTAssertTrue(fm.fileExists(atPath: sourceDir.appendingPathComponent("margin.sqlite").path))
        XCTAssertTrue(fm.fileExists(atPath: destDir.appendingPathComponent(SandboxDataMigrator.markerFileName).path))

        // Second call is an idempotent no-op.
        let second = SandboxDataMigrator.migrateIfNeeded(
            fromDataDirectory: sourceDir,
            toDataDirectory: destDir,
            fromPreferencesPlist: prefsURL,
            into: defaults,
            fileManager: fm
        )
        XCTAssertFalse(second.didMigrate)
        XCTAssertEqual(second.skippedReason, "already-migrated")
    }

    func testSandboxMigrationDoesNotOverwriteExistingDestinationData() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("margin-mig-existing-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let sourceDir = tempRoot.appendingPathComponent("old", isDirectory: true)
        let destDir = tempRoot.appendingPathComponent("new", isDirectory: true)
        try fm.createDirectory(at: sourceDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: destDir, withIntermediateDirectories: true)
        try Data("old-db".utf8).write(to: sourceDir.appendingPathComponent("margin.sqlite"))
        try Data("new-db".utf8).write(to: destDir.appendingPathComponent("margin.sqlite"))

        let result = SandboxDataMigrator.migrateIfNeeded(
            fromDataDirectory: sourceDir,
            toDataDirectory: destDir,
            fileManager: fm
        )

        XCTAssertFalse(result.didMigrate)
        XCTAssertEqual(result.skippedReason, "destination-has-data")
        let content = try String(contentsOf: destDir.appendingPathComponent("margin.sqlite"), encoding: .utf8)
        XCTAssertEqual(content, "new-db")
    }

    // MARK: - Environment & Discovery

    func testAgentEnvironmentSanitizesSessionVarsAndPreservesExtras() {
        let base = [
            "HOME": "/Users/tester",
            "CLAUDECODE": "1",
            "CLAUDE_SESSION": "abc",
            "ANTHROPIC_BASE_URL": "https://example.invalid",
            "ELECTRON_RUN_AS_NODE": "1",
            "USER": "tester"
        ]
        let mergedPath = ShellPathResolver.mergePATH("/custom/bin:/usr/bin", home: "/Users/tester")
        let built = AgentEnvironmentBuilder.build(
            base: base,
            resolvedPATH: mergedPath,
            extra: ["MARGIN_AGENT_URL": "http://127.0.0.1:47821"]
        )

        XCTAssertNil(built["CLAUDECODE"])
        XCTAssertNil(built["CLAUDE_SESSION"])
        XCTAssertNil(built["ANTHROPIC_BASE_URL"])
        XCTAssertNil(built["ELECTRON_RUN_AS_NODE"])
        XCTAssertEqual(built["USER"], "tester")
        XCTAssertEqual(built["LANG"], "en_US.UTF-8")
        XCTAssertEqual(built["MARGIN_AGENT_URL"], "http://127.0.0.1:47821")
        XCTAssertTrue(built["PATH"]?.contains("/opt/homebrew/bin") == true)
        XCTAssertTrue(built["PATH"]?.contains("/Users/tester/.local/bin") == true)
    }

    func testAntigravityModelParsingGroupsEffortLevels() {
        let raw = """
        gemini-4-neon-high\tGemini Neon (High)
        gemini-4-neon-low\tGemini Neon (Low)
        gemini-4-neon-xhigh\tGemini Neon (XHigh)
        orchestrator\tOrchestrator
        """
        let parsed = AgentCLIDiscovery.parseAntigravityModels(raw)
        XCTAssertEqual(parsed.count, 2)
        XCTAssertEqual(parsed[0].id, "gemini-4-neon")
        XCTAssertEqual(parsed[0].name, "Gemini Neon")
        XCTAssertEqual(parsed[0].efforts, ["low", "high", "xhigh"])
        XCTAssertEqual(parsed[1].id, "orchestrator")
        XCTAssertEqual(parsed[1].efforts, [])
    }

    func testErrorClassificationAndAcpHelpers() {
        XCTAssertEqual(AgentErrorTranslator.classify("You've hit your 5-hour usage limit"), .rateLimit)
        XCTAssertEqual(AgentErrorTranslator.classify("401 Unauthorized: token has expired"), .authRequired)
        XCTAssertEqual(AgentErrorTranslator.classify("trajectory 12345 not found"), .sessionLost)
        XCTAssertEqual(AgentErrorTranslator.classify("ECONNRESET socket hang up"), .network)

        XCTAssertTrue(AcpDriver.sameDirectory("file:///tmp/test%20dir/", "/tmp/test dir"))
        let futureISO = ISO8601DateFormatter().string(from: Date().addingTimeInterval(3600))
        let parsedReset = AcpDriver.parseResetDate("{\"quotaResetTimeStamp\":\"\(futureISO)\"}")
        XCTAssertNotNil(parsedReset)
    }

    // MARK: - Transcript Store & Handoff

    func testTranscriptPersistenceAndHandoffLead() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("margin-chat-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let store = AgentTranscriptStore(rootDirectory: tempRoot, fileManager: fm)
        let convID = "conv-1"
        let items: [ChatMessageItem] = [
            .user("Plan my afternoon"),
            .tools(firstLabel: "Run marginctl tasks list", provider: .claude),
            .assistant("I found 3 tasks and drafted a 2-hour deep work block.", key: 1, provider: .claude),
            .ask(AskCard(id: "req-1", kind: .permission, title: "Apply plan"), provider: .claude)
        ]

        store.saveItems(items, conversationID: convID)
        let loaded = store.loadItems(conversationID: convID)
        XCTAssertEqual(loaded.count, 4)
        // Stale pending ask cards from disk are marked resolved on reload.
        XCTAssertEqual(loaded[3].askCard?.isResolved, true)

        let handoff = store.buildHandoffLead(
            conversationID: convID,
            items: loaded,
            from: .claude,
            to: .codex
        )
        XCTAssertTrue(handoff.contains("Claude"))
        XCTAssertTrue(handoff.contains("Codex"))
        XCTAssertTrue(handoff.contains("Plan my afternoon"))
        XCTAssertTrue(handoff.contains("marginctl tasks list"))
    }

    // MARK: - POSIX Process Group & Bidirectional JSON-RPC

    func testJsonRpcClientHandlesCallAndServerRequest() async throws {
        let script = """
        import json, sys
        for raw in sys.stdin:
            msg = json.loads(raw)
            if msg.get("method") == "ping":
                sys.stdout.write(json.dumps({"jsonrpc":"2.0","id":msg["id"],"result":{"pong":msg["params"]["v"]}}) + "\\n")
                sys.stdout.flush()
            elif msg.get("method") == "ask_client":
                sys.stdout.write(json.dumps({"jsonrpc":"2.0","id":99,"method":"client/confirm","params":{"item":"block"}}) + "\\n")
                sys.stdout.flush()
                reply = json.loads(sys.stdin.readline())
                sys.stdout.write(json.dumps({"jsonrpc":"2.0","id":msg["id"],"result":{"confirmed":reply["result"]["ok"]}}) + "\\n")
                sys.stdout.flush()
        """

        let client = JsonRpcClient(
            includeJsonRpcField: true,
            onRequest: { method, _, _ in
                XCTAssertEqual(method, "client/confirm")
                return .object(["ok": .bool(true)])
            }
        )

        try await client.start(
            executablePath: "/usr/bin/python3",
            arguments: ["-u", "-c", script],
            workingDirectory: FileManager.default.temporaryDirectory.path,
            environment: ["PATH": "/usr/bin:/bin"]
        )

        let pong = try await client.call(method: "ping", params: ["v": .string("hello")])
        XCTAssertEqual(pong["pong"]?.stringValue, "hello")

        let confirmed = try await client.call(method: "ask_client", params: [:])
        XCTAssertEqual(confirmed["confirmed"]?.boolValue, true)

        await client.close()
    }

    func testJsonRpcClientPreservesStrictFIFONotificationOrder() async throws {
        let script = """
        import json, sys
        for raw in sys.stdin:
            msg = json.loads(raw)
            if msg.get("method") == "burst":
                for i in range(60):
                    sys.stdout.write(json.dumps({"jsonrpc":"2.0","method":"chunk","params":{"seq":i}}) + "\\n")
                sys.stdout.write(json.dumps({"jsonrpc":"2.0","id":msg["id"],"result":{"ok":True}}) + "\\n")
                sys.stdout.flush()
        """

        actor Collector {
            var received: [Int] = []
            func append(_ n: Int) { received.append(n) }
            func snapshot() -> [Int] { received }
        }
        let collector = Collector()

        let client = JsonRpcClient(
            includeJsonRpcField: true,
            onNotify: { method, params in
                if method == "chunk", let seq = params["seq"]?.intValue {
                    await collector.append(seq)
                }
            }
        )

        try await client.start(
            executablePath: "/usr/bin/python3",
            arguments: ["-u", "-c", script],
            workingDirectory: FileManager.default.temporaryDirectory.path,
            environment: ["PATH": "/usr/bin:/bin"]
        )

        let res = try await client.call(method: "burst", params: [:])
        XCTAssertEqual(res["ok"]?.boolValue, true)
        let received = await collector.snapshot()
        XCTAssertEqual(received, Array(0..<60))

        await client.close()
    }
}
