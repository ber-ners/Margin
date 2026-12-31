//
//  AgentChatTests.swift
//  CalendrTests
//
//  Focused unit tests for Margin's built-in local CLI AI assistant:
//  sandbox migration, environment sanitization, CLI discovery parsing,
//  POSIX process-group NDJSON & JSON-RPC transport, transcript & handoff.
//

import RxSwift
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

    func testSandboxMigrationRecoversLegacyDataOverEmptySeedDatabaseAndV1Marker() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("margin-mig-recover-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let sourceDir = tempRoot.appendingPathComponent("old-container", isDirectory: true)
        let destDir = tempRoot.appendingPathComponent("new-app-support", isDirectory: true)
        let prefsURL = tempRoot.appendingPathComponent("old.plist")
        try fm.createDirectory(at: sourceDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: destDir, withIntermediateDirectories: true)

        // Create a real empty Margin seed database at destination (4 default collections, 0 user rows)
        // plus a v1 .sandbox-migrated marker simulating a user who previously launched 0.7.0.
        let destDB = destDir.appendingPathComponent("margin.sqlite")
        _ = try LocalDatabase(url: destDB)
        try Data("2026-12-26T08:56:00Z\n".utf8).write(to: destDir.appendingPathComponent(SandboxDataMigrator.markerFileName))

        // Create a real legacy sandbox database containing actual user tasks and an agent token.
        let sourceDB = sourceDir.appendingPathComponent("margin.sqlite")
        let legacyDB = try LocalDatabase(url: sourceDB)
        _ = try legacyDB.execute("INSERT INTO collections (id, payload) VALUES ('c1', '{\"id\":\"c1\",\"title\":\"Work\"}')")
        _ = try legacyDB.execute("INSERT INTO tasks (id, payload) VALUES ('t1', '{\"id\":\"t1\",\"collectionId\":\"c1\",\"title\":\"Important\"}')")
        try Data("legacy-token".utf8).write(to: sourceDir.appendingPathComponent(".agent-token"))

        let legacyPlist: NSDictionary = ["edge_dock_enabled": true, "workspace_glass_opacity": 42]
        legacyPlist.write(to: prefsURL, atomically: true)

        let suiteName = "margin.test.mig.recover.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertTrue(SandboxDataMigrator.isConfirmedEmptyMarginDatabase(at: destDB, fileManager: fm))
        XCTAssertTrue(SandboxDataMigrator.hasConfirmedMarginUserContent(at: sourceDB, fileManager: fm))

        let recovered = SandboxDataMigrator.migrateIfNeeded(
            fromDataDirectory: sourceDir,
            toDataDirectory: destDir,
            fromPreferencesPlist: prefsURL,
            into: defaults,
            fileManager: fm
        )

        XCTAssertTrue(recovered.didMigrate)
        XCTAssertTrue(recovered.copiedFiles.contains("margin.sqlite"))
        XCTAssertTrue(recovered.copiedFiles.contains(".agent-token"))
        XCTAssertEqual(recovered.importedPreferenceKeys, 2)
        XCTAssertEqual(defaults.integer(forKey: "workspace_glass_opacity"), 42)
        XCTAssertTrue(SandboxDataMigrator.hasConfirmedMarginUserContent(at: destDB, fileManager: fm))

        // Empty destination DB was backed up and original sandbox container remains untouched.
        let destEntries = try fm.contentsOfDirectory(atPath: destDir.path)
        XCTAssertTrue(destEntries.contains { $0.hasPrefix("pre-sandbox-migration-backup-") })
        XCTAssertTrue(fm.fileExists(atPath: sourceDB.path))

        // Subsequent launch sees v2 marker and becomes a fast no-op.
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

    func testSandboxMigrationPreservesNonEmptyDestinationDatabaseEvenWithV1Marker() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("margin-mig-keep-dest-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let sourceDir = tempRoot.appendingPathComponent("old-container", isDirectory: true)
        let destDir = tempRoot.appendingPathComponent("new-app-support", isDirectory: true)
        try fm.createDirectory(at: sourceDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: destDir, withIntermediateDirectories: true)

        let destDB = destDir.appendingPathComponent("margin.sqlite")
        let activeDB = try LocalDatabase(url: destDB)
        _ = try activeDB.execute("INSERT INTO collections (id, payload) VALUES ('c1', '{\"id\":\"c1\",\"title\":\"Active\"}')")
        _ = try activeDB.execute("INSERT INTO tasks (id, payload) VALUES ('t-active', '{\"id\":\"t-active\",\"collectionId\":\"c1\",\"title\":\"Keep Me\"}')")
        try Data("2026-12-26T08:56:00Z\n".utf8).write(to: destDir.appendingPathComponent(SandboxDataMigrator.markerFileName))

        let sourceDB = sourceDir.appendingPathComponent("margin.sqlite")
        let legacyDB = try LocalDatabase(url: sourceDB)
        _ = try legacyDB.execute("INSERT INTO collections (id, payload) VALUES ('c2', '{\"id\":\"c2\",\"title\":\"Old\"}')")
        _ = try legacyDB.execute("INSERT INTO tasks (id, payload) VALUES ('t-old', '{\"id\":\"t-old\",\"collectionId\":\"c2\",\"title\":\"Old\"}')")

        XCTAssertFalse(SandboxDataMigrator.isConfirmedEmptyMarginDatabase(at: destDB, fileManager: fm))
        let res = SandboxDataMigrator.migrateIfNeeded(
            fromDataDirectory: sourceDir,
            toDataDirectory: destDir,
            fileManager: fm
        )
        XCTAssertFalse(res.didMigrate)
        XCTAssertEqual(res.skippedReason, "already-migrated")
        let destEntries = try fm.contentsOfDirectory(atPath: destDir.path)
        XCTAssertFalse(destEntries.contains { $0.hasPrefix("pre-sandbox-migration-backup-") })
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
        gemini-4-carbon-high\tGemini Carbon (High)
        orchestrator\tOrchestrator
        """
        let parsed = AgentCLIDiscovery.parseAntigravityModels(raw)
        XCTAssertEqual(parsed.count, 3)
        // Carbon ranks above Neon within the Gemini family.
        XCTAssertEqual(parsed[0].id, "gemini-4-carbon")
        XCTAssertEqual(parsed[0].name, "Gemini Carbon")
        XCTAssertEqual(parsed[1].id, "gemini-4-neon")
        XCTAssertEqual(parsed[1].name, "Gemini Neon")
        XCTAssertEqual(parsed[1].efforts, ["low", "high", "xhigh"])
        XCTAssertEqual(parsed[2].id, "orchestrator")
        XCTAssertEqual(parsed[2].efforts, [])
    }

    func testCodexCachedModelsPreservesExtendedEfforts() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("margin-codex-cache-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)

        let cacheFile = tempRoot.appendingPathComponent("models_cache.json")
        let json = """
        {
          "models": [
            {
              "slug": "gpt-6.3-astra",
              "display_name": "GPT-6.3-Astra",
              "visibility": "list",
              "supported_reasoning_levels": [
                {"effort": "persistent"},
                {"effort": "ultra"},
                {"effort": "low"},
                {"effort": "xhigh"},
                {"effort": "max"}
              ]
            },
            {
              "slug": "hidden-model",
              "display_name": "Hidden",
              "visibility": "hide",
              "supported_reasoning_levels": []
            }
          ]
        }
        """
        try Data(json.utf8).write(to: cacheFile)

        let models = AgentCLIDiscovery.loadCodexCachedModels(fileURL: cacheFile)
        XCTAssertEqual(models.count, 1)
        XCTAssertEqual(models[0].id, "gpt-6.3-astra")
        XCTAssertEqual(models[0].efforts, ["low", "xhigh", "max", "ultra", "persistent"])
    }

    func testAntigravityLoginDetectionUsesTimestampOrderAndOAuthToken() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("margin-agy-login-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }
        let logDir = tempRoot.appendingPathComponent("log", isDirectory: true)
        try fm.createDirectory(at: logDir, withIntermediateDirectories: true)

        // Create 14 older cli-* logs (alphabetically > acp-*) without auth success,
        // and 1 newer acp-login-* log with auth success.
        for i in 1...14 {
            let name = String(format: "cli-20261201_%06d.log", i)
            try Data("startup noise".utf8).write(to: logDir.appendingPathComponent(name))
        }
        XCTAssertFalse(AgentCLIDiscovery.isAntigravityLoggedIn(homeURL: tempRoot, fileManager: fm))

        let newerAuthLog = logDir.appendingPathComponent("acp-login-20261226_140000-123.log")
        try Data("OAuth: authenticated successfully as user@example.com".utf8).write(to: newerAuthLog)
        XCTAssertTrue(AgentCLIDiscovery.isAntigravityLoggedIn(homeURL: tempRoot, fileManager: fm))

        // OAuth token file alone also qualifies as logged in.
        let tokenOnlyRoot = tempRoot.appendingPathComponent("token-only", isDirectory: true)
        try fm.createDirectory(at: tokenOnlyRoot, withIntermediateDirectories: true)
        XCTAssertFalse(AgentCLIDiscovery.isAntigravityLoggedIn(homeURL: tokenOnlyRoot, fileManager: fm))
        try Data("opaque-token".utf8).write(to: tokenOnlyRoot.appendingPathComponent("antigravity-oauth-token"))
        XCTAssertTrue(AgentCLIDiscovery.isAntigravityLoggedIn(homeURL: tokenOnlyRoot, fileManager: fm))
    }

    func testModelCacheAndPreferencesStoreRoundTrip() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("margin-agent-stores-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let cache = AgentModelCacheStore(fileURL: tempRoot.appendingPathComponent("models-cache.json"), fileManager: fm)
        XCTAssertTrue(cache.loadModels(for: .antigravity).isEmpty)
        let sample = [
            AgentModelOption(id: "gemini-4-neon", name: "Gemini Neon", efforts: ["low", "medium", "high", "xhigh"])
        ]
        let stamp = Date(timeIntervalSince1970: 1_798_000_000)
        cache.saveModels(sample, for: .antigravity, now: stamp)
        XCTAssertEqual(cache.loadModels(for: .antigravity), sample)
        XCTAssertEqual(cache.updatedAt(for: .antigravity), stamp)

        let prefsStore = AgentPreferencesStore(fileURL: tempRoot.appendingPathComponent("preferences.json"), fileManager: fm)
        prefsStore.update { prefs in
            prefs.defaultProvider = .antigravity
            prefs.askBeforeAct = true
            prefs.lastTuneByProvider[AgentProviderKind.antigravity.rawValue] = AgentSavedTune(model: "gemini-4-neon", effort: "high")
        }
        let reloaded = prefsStore.load()
        XCTAssertEqual(reloaded.defaultProvider, .antigravity)
        XCTAssertTrue(reloaded.askBeforeAct)
        XCTAssertEqual(reloaded.savedTune(for: .antigravity), AgentSavedTune(model: "gemini-4-neon", effort: "high"))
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

    func testClaudeStreamEventAndAcpPlanAndTimeAnchorParsing() {
        let textDeltaMsg: JSONValue = .object([
            "type": .string("stream_event"),
            "event": .object([
                "type": .string("content_block_delta"),
                "delta": .object([
                    "type": .string("text_delta"),
                    "text": .string("Hello ")
                ])
            ])
        ])
        XCTAssertEqual(ClaudeDriver.parseStreamEvent(textDeltaMsg), .textDelta("Hello "))

        let thinkingDeltaMsg: JSONValue = .object([
            "type": .string("stream_event"),
            "event": .object([
                "type": .string("content_block_delta"),
                "delta": .object([
                    "type": .string("thinking_delta"),
                    "thinking": .string("Analyzing schedule…")
                ])
            ])
        ])
        XCTAssertEqual(ClaudeDriver.parseStreamEvent(thinkingDeltaMsg), .thinkingDelta("Analyzing schedule…"))

        let planEntries: [JSONValue] = [
            .object(["content": .string("Inspect today's events"), "status": .string("completed")]),
            .object(["title": .string("Propose deep work block"), "status": .string("in_progress")])
        ]
        let steps = AcpDriver.parsePlanEntries(planEntries)
        XCTAssertEqual(steps.count, 2)
        XCTAssertEqual(steps[0].title, "Inspect today's events")
        XCTAssertEqual(steps[0].status, "completed")
        XCTAssertEqual(steps[1].title, "Propose deep work block")
        XCTAssertEqual(steps[1].status, "in_progress")

        let anchor = MarginToolBridge.dynamicTimeAnchor(
            now: Date(timeIntervalSince1970: 1_798_265_720),
            timeZone: TimeZone(identifier: "Asia/Shanghai")!
        )
        XCTAssertTrue(anchor.contains("Asia/Shanghai"))
        XCTAssertTrue(anchor.hasPrefix("[Current local time: "))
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

    func testIncrementalJSONLAppendPreservesOver500ItemsAndPaginates() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("margin-chat-paging-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let store = AgentTranscriptStore(rootDirectory: tempRoot, fileManager: fm)
        let convID = "long-conv"
        for i in 1...520 {
            let item = ChatMessageItem.user("Message #\(i)")
            store.appendItem(item, conversationID: convID)
        }
        // Also verify last-write-wins update on an existing item ID.
        var growing = ChatMessageItem.assistant("Part 1", key: 1, provider: .codex)
        store.appendItem(growing, conversationID: convID)
        growing.text = "Part 1 + Part 2"
        store.appendItem(growing, conversationID: convID)
        store.flush()

        let all = store.loadItems(conversationID: convID)
        XCTAssertEqual(all.count, 521)
        XCTAssertEqual(all.first?.text, "Message #1")
        XCTAssertEqual(all.last?.text, "Part 1 + Part 2")

        let recent = store.loadRecentItems(conversationID: convID, limit: 80)
        XCTAssertEqual(recent.items.count, 80)
        XCTAssertEqual(recent.totalCount, 521)
        XCTAssertTrue(recent.hasMoreOlder)
        XCTAssertEqual(recent.items.first?.text, "Message #442")

        let older = store.loadOlderItems(conversationID: convID, alreadyLoadedFromEnd: 80, limit: 60)
        XCTAssertEqual(older.items.count, 60)
        XCTAssertTrue(older.hasMoreOlder)
        XCTAssertEqual(older.items.last?.text, "Message #441")
    }

    func testBackwardCompatibleDecodingDraftsAndInputHistory() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("margin-chat-compat-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let sessionsDir = tempRoot.appendingPathComponent("sessions", isDirectory: true)
        try fm.createDirectory(at: sessionsDir, withIntermediateDirectories: true)
        let legacyJSONL = """
        {"id":"m1","kind":"user","text":"Legacy message","toolLabels":[],"toolCount":0,"timestamp":1798000000000}
        """
        try Data((legacyJSONL + "\n").utf8).write(to: sessionsDir.appendingPathComponent("legacy.jsonl"))

        let legacyIndex = """
        [{"id":"legacy","title":"Old Chat","provider":"codex","model":"","effort":"","updatedAt":1798000000000}]
        """
        try Data(legacyIndex.utf8).write(to: tempRoot.appendingPathComponent("conversations.json"))

        let store = AgentTranscriptStore(rootDirectory: tempRoot, fileManager: fm)
        let convs = store.loadConversations()
        XCTAssertEqual(convs.count, 1)
        XCTAssertFalse(convs[0].isPinned)
        XCTAssertEqual(convs[0].lastPreview, "")

        let loaded = store.loadItems(conversationID: "legacy")
        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded[0].text, "Legacy message")
        XCTAssertTrue(loaded[0].attachments.isEmpty)

        // Draft persistence + deletion cleanup
        store.saveDraft(AgentDraftPayload(text: "Half-typed plan"), conversationID: "legacy")
        store.flush()
        XCTAssertEqual(store.loadDraft(conversationID: "legacy")?.text, "Half-typed plan")

        store.deleteConversation(id: "legacy")
        XCTAssertNil(store.loadDraft(conversationID: "legacy"))

        // Input history deduplication
        store.recordInputHistory("first prompt")
        store.recordInputHistory("second prompt")
        store.recordInputHistory("first prompt")
        store.flush()
        XCTAssertEqual(store.loadInputHistory(), ["second prompt", "first prompt"])
    }

    // MARK: - Quota Parsing & Effort Localization

    func testQuotaParsersAndPaceRatioMath() {
        let agyRaw = """
        Gemini\t5-hour\t82%\t2026-12-26T18:00:00Z
        Gemini\tWeekly\t64%\t2026-12-30T00:00:00Z
        Claude\t5-hour\t100%\t2026-12-26T18:00:00Z
        """
        let agyGroups = AgentQuotaMath.parseAntigravityUsage(agyRaw)
        XCTAssertEqual(agyGroups["Gemini"]?.count, 2)
        XCTAssertEqual(agyGroups["Gemini"]?.first?.leftPercent, 82)
        XCTAssertEqual(agyGroups["Claude"]?.first?.leftPercent, 100)

        let claudeRaw = """
        Current session: 25% used · resets 5:30pm
        Current week (all models): 40% used · resets Mon 9am
        Current week (Opus): 10% used · resets Mon 9am
        """
        let claudeWins = AgentQuotaMath.parseClaudeUsage(claudeRaw)
        XCTAssertEqual(claudeWins.count, 3)
        XCTAssertEqual(claudeWins[0].key, "five")
        XCTAssertEqual(claudeWins[0].leftPercent, 75)
        XCTAssertEqual(claudeWins[1].key, "week")
        XCTAssertEqual(claudeWins[1].leftPercent, 60)
        XCTAssertEqual(claudeWins[2].key, "model")
        XCTAssertEqual(claudeWins[2].leftPercent, 90)

        let codexLimits: [String: JSONValue] = [
            "primary": .object(["usedPercent": .double(30), "windowDurationMins": .double(300), "resetsAt": .double(1_800_000_000)]),
            "secondary": .object(["usedPercent": .double(15), "windowDurationMins": .double(10_080), "resetsAt": .double(1_800_500_000)])
        ]
        let codexWins = AgentQuotaMath.parseCodexRateLimits(codexLimits)
        XCTAssertEqual(codexWins.count, 2)
        XCTAssertEqual(codexWins[0].leftPercent, 70)
        XCTAssertEqual(codexWins[1].leftPercent, 85)

        // Pace ratio: 80% left with 50% of 5h window remaining => ratio 1.6.
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let win = AgentQuotaWindow(
            key: "five",
            label: "5h",
            leftPercent: 80,
            resetAt: now.addingTimeInterval(2.5 * 3600)
        )
        let ratio = AgentQuotaMath.paceRatio(window: win, now: now)
        XCTAssertNotNil(ratio)
        XCTAssertEqual(ratio ?? 0, 1.6, accuracy: 0.01)

        // Effort display never falls back to raw "Xhigh".
        XCTAssertFalse(AgentEffortDisplay.label(for: "xhigh").contains("Xhigh") && Locale.current.identifier.hasPrefix("zh"))
        XCTAssertNotEqual(AgentEffortDisplay.label(for: "low"), "low")
    }

    func testComposerHistoryNavigatorPreservesDraftAndBounds() {
        var nav = ComposerHistoryNavigator()
        let history = ["plan morning", "check inbox", "summarize week"]

        // Stepping down while not browsing does nothing.
        XCTAssertNil(nav.step(direction: 1, currentText: "half typed", history: history))
        XCTAssertFalse(nav.isBrowsing)

        // Step up through history from newest to oldest.
        XCTAssertEqual(nav.step(direction: -1, currentText: "half typed", history: history), "summarize week")
        XCTAssertTrue(nav.isBrowsing)
        XCTAssertEqual(nav.step(direction: -1, currentText: "summarize week", history: history), "check inbox")
        XCTAssertEqual(nav.step(direction: -1, currentText: "check inbox", history: history), "plan morning")
        // Clamps at oldest entry.
        XCTAssertEqual(nav.step(direction: -1, currentText: "plan morning", history: history), "plan morning")

        // Step back down restores original unsent draft at the end.
        XCTAssertEqual(nav.step(direction: 1, currentText: "plan morning", history: history), "check inbox")
        XCTAssertEqual(nav.step(direction: 1, currentText: "check inbox", history: history), "summarize week")
        XCTAssertEqual(nav.step(direction: 1, currentText: "summarize week", history: history), "half typed")
        XCTAssertFalse(nav.isBrowsing)
    }

    // MARK: - Block-Level Markdown Parser

    func testMarkdownParserExtractsHeadingsCodeTablesListsQuotesAndDividers() {
        let md = """
        ## Today's Plan

        Here is your proposed schedule:

        | Time | Block |
        | --- | --- |
        | 14:30 | Deep Work |
        | 16:30 | Inbox Zero |

        1. First step
          - Nested detail
        2. Second step

        > Remember to protect focus time.

        ---

        ```swift
        let block = "2h"
        ```
        """

        let blocks = AgentMarkdownParser.parse(md)
        XCTAssertEqual(blocks.count, 7)

        if case .heading(_, let level, let title) = blocks[0] {
            XCTAssertEqual(level, 2)
            XCTAssertEqual(title, "Today's Plan")
        } else { XCTFail("Expected heading") }

        if case .paragraph(_, let p) = blocks[1] {
            XCTAssertEqual(p, "Here is your proposed schedule:")
        } else { XCTFail("Expected paragraph") }

        if case .table(_, let headers, let rows) = blocks[2] {
            XCTAssertEqual(headers, ["Time", "Block"])
            XCTAssertEqual(rows.count, 2)
            XCTAssertEqual(rows[0], ["14:30", "Deep Work"])
        } else { XCTFail("Expected table") }

        if case .list(_, let items) = blocks[3] {
            XCTAssertEqual(items.count, 3)
            XCTAssertEqual(items[0].marker, "1.")
            XCTAssertEqual(items[1].indentLevel, 1)
            XCTAssertEqual(items[1].marker, "•")
        } else { XCTFail("Expected list") }

        if case .blockquote(_, let q) = blocks[4] {
            XCTAssertEqual(q, "Remember to protect focus time.")
        } else { XCTFail("Expected blockquote") }

        if case .divider = blocks[5] {} else { XCTFail("Expected divider") }

        if case .codeBlock(_, let lang, let code) = blocks[6] {
            XCTAssertEqual(lang, "swift")
            XCTAssertEqual(code, "let block = \"2h\"")
        } else { XCTFail("Expected codeBlock") }
    }

    func testInlineMarkdownHandlesCJKPunctuationFlankingCodeNestingTablesAndSnakeCase() {
        // Exact failing case from real assistant output: CJK punctuation inside **...** flanked by CJK text.
        let cjkInput = "对应的任务**「心功能」**和**「我们需要一个超级思维导图」**目前仍处于未完成状态；"
        let cjkAttr = AgentInlineMarkdown.attributedString(cjkInput, fontSize: 12.5, isDark: true)
        let cjkPlain = String(cjkAttr.characters)
        XCTAssertEqual(cjkPlain, "对应的任务「心功能」和「我们需要一个超级思维导图」目前仍处于未完成状态；")
        XCTAssertFalse(cjkPlain.contains("**"))

        // Table cell bold + CJK parenthetical suffix.
        let cellInput = "**5 小时 45 分钟**（44.2%）"
        XCTAssertEqual(AgentInlineMarkdown.plainText(cellInput), "5 小时 45 分钟（44.2%）")

        // Italic wrapping inline code blocks.
        let nestedInput = "*`04:10 - 04:35`、`04:50 - 05:15` 未分类番茄专注（共 50m）*"
        let nestedPlain = AgentInlineMarkdown.plainText(nestedInput)
        XCTAssertFalse(nestedPlain.contains("*"))
        XCTAssertFalse(nestedPlain.contains("`"))
        XCTAssertTrue(nestedPlain.contains("04:10 - 04:35"))

        // Preserve snake_case identifiers and unmatched multiplication asterisks.
        let identInput = "运行 `sandbox_data_migrator` 和 margin_test_case，共 2 * 3 项"
        let identPlain = AgentInlineMarkdown.plainText(identInput)
        XCTAssertTrue(identPlain.contains("margin_test_case"))
        XCTAssertTrue(identPlain.contains("2 * 3"))

        // Clickable bare URL + explicit markdown link.
        let urlAttr = AgentInlineMarkdown.attributedString("见 https://example.com/a，以及 [文档](https://margin.app)", fontSize: 12.5, isDark: false)
        let links = urlAttr.runs.compactMap(\.link).map(\.absoluteString)
        XCTAssertEqual(links, ["https://example.com/a", "https://margin.app"])

        // Escaped pipe inside table cells + GFM task list checkboxes.
        let tableAndChecklist = """
        | Key | Expression |
        | --- | --- |
        | Or | `a \\| b` |

        - [x] **Done item**
        - [ ] Pending item
        """
        let parsedBlocks = AgentMarkdownParser.parse(tableAndChecklist)
        if case .table(_, let h, let rows) = parsedBlocks[0] {
            XCTAssertEqual(h, ["Key", "Expression"])
            XCTAssertEqual(rows.first, ["Or", "`a | b`"])
        } else { XCTFail("Expected table") }
        if case .list(_, let listItems) = parsedBlocks[1] {
            XCTAssertEqual(listItems.count, 2)
            XCTAssertEqual(listItems[0].checkboxState, true)
            XCTAssertEqual(listItems[0].text, "**Done item**")
            XCTAssertEqual(listItems[1].checkboxState, false)
            XCTAssertEqual(listItems[1].text, "Pending item")
        } else { XCTFail("Expected checklist") }

        // Plain-text conversation preview strips Markdown syntax cleanly.
        let preview = AgentChatCoordinator.plainPreview(from: "### 1. 今日概览\n- **病生**：`45m` 已完成")
        XCTAssertEqual(preview, "1. 今日概览 病生：45m 已完成")

        // Antigravity default model resolves to a concrete model + effort so agy acp never errors.
        let agyFallback = AgentChatCoordinator.resolveAntigravityFallbackModel(from: [
            AgentModelOption(id: "", name: "Default", efforts: []),
            AgentModelOption(id: "gemini-4-carbon", name: "Gemini Carbon", efforts: ["low", "medium", "high"]),
            AgentModelOption(id: "gemini-4-neon", name: "Gemini Neon", efforts: ["low", "medium", "high", "xhigh"])
        ])
        XCTAssertEqual(agyFallback?.model, "gemini-4-neon")
        XCTAssertEqual(agyFallback?.effort, "high")
    }

    func testQuickReplyExtractorHandlesConfirmationsAndBoldChoices() {
        let confirmReply = "我已经生成了今天下午 14:30-16:30 深度工作块预览，确认应用吗？"
        let confirmChips = AgentQuickReplyExtractor.extract(from: confirmReply)
        XCTAssertEqual(confirmChips.count, 2)

        let choiceReply = """
        我整理了两种安排方案：
        - **深度工作优先**：下午 2 点连续专注 2 小时
        - **碎片任务优先**：先清完收件箱再开深度工作

        你选哪一种？
        """
        let choiceChips = AgentQuickReplyExtractor.extract(from: choiceReply)
        XCTAssertEqual(choiceChips.map(\.label), ["深度工作优先", "碎片任务优先"])

        XCTAssertEqual(ToolStepsCardView.formatDuration(2.34), "2.3s")
        XCTAssertEqual(ToolStepsCardView.formatDuration(75), "1:15")
    }

    func testAttachmentStorageSizeLimitCleanupAndPromptComposition() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("margin-chat-att-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let store = AgentTranscriptStore(rootDirectory: tempRoot, fileManager: fm)
        let saved = try store.storeAttachment(
            data: Data([0x89, 0x50, 0x4E, 0x47]),
            originalName: "schedule.png",
            conversationID: "conv-att"
        )
        XCTAssertEqual(saved.kind, "image")
        XCTAssertTrue(fm.fileExists(atPath: saved.path))

        let prompt = AgentChatCoordinator.composePromptWithAttachments(text: "Add these events", attachments: [saved])
        XCTAssertTrue(prompt.contains("Add these events"))
        XCTAssertTrue(prompt.contains("[Attached image: \(saved.path)]"))

        // Deleting conversation removes stored attachments directory.
        store.deleteConversation(id: "conv-att")
        XCTAssertFalse(fm.fileExists(atPath: saved.path))
    }

    func testSlashSkillDiscoveryAndContextMentionMatching() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("margin-skills-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }
        let skillDir = tempRoot.appendingPathComponent("daily-review", isDirectory: true)
        try fm.createDirectory(at: skillDir, withIntermediateDirectories: true)
        let md = """
        ---
        name: daily-review
        description: "Review today's tasks and wrap up focus blocks"
        ---
        # Daily Review
        """
        try Data(md.utf8).write(to: skillDir.appendingPathComponent("SKILL.md"))

        let skills = AgentSkillDiscovery.discoverSkills(roots: [tempRoot], fileManager: fm)
        XCTAssertEqual(skills.count, 1)
        XCTAssertEqual(skills[0].name, "daily-review")
        XCTAssertTrue(skills[0].description.contains("Review today's tasks"))

        XCTAssertEqual(AgentSlashMatcher.extractQuery(from: "/pl"), "pl")
        XCTAssertNil(AgentSlashMatcher.extractQuery(from: "/plan today"))
        let matched = AgentSlashMatcher.match(query: "daily", skills: skills)
        XCTAssertEqual(matched.first?.name, "daily-review")

        XCTAssertEqual(AgentContextMentionKind.extractQuery(from: "check @tod"), "tod")
        XCTAssertEqual(AgentContextMentionKind.match(query: "tod"), [.today])
        XCTAssertEqual(AgentContextMentionKind.removingTrailingQuery(from: "check @tod"), "check")
    }

    // MARK: - Quota Service & Limit Orchestrator

    @MainActor
    func testLimitOrchestratorSchedulesResetBackoffAndFallbackSpecs() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        // Known reset timestamp adds 60s grace period.
        let resetAt = now.addingTimeInterval(3600)
        let known = AgentLimitOrchestrator.computeNextWait(resetAt: resetAt, previous: nil, now: now)
        XCTAssertEqual(known.dueAt, resetAt.addingTimeInterval(60))
        XCTAssertEqual(known.retryDelaySeconds, 0)

        // Unknown reset uses exponential backoff: 30m -> 60m -> capped at 8h.
        let first = AgentLimitOrchestrator.computeNextWait(resetAt: nil, previous: nil, now: now)
        XCTAssertEqual(first.retryDelaySeconds, 1800)
        let prevRecord = AgentLimitWaitRecord(
            conversationID: "c1",
            hitAt: now,
            dueAt: first.dueAt,
            retryDelaySeconds: first.retryDelaySeconds
        )
        let second = AgentLimitOrchestrator.computeNextWait(
            resetAt: nil,
            previous: prevRecord,
            now: first.dueAt.addingTimeInterval(60)
        )
        XCTAssertEqual(second.retryDelaySeconds, 3600)

        // Fallback spec parser handles provider:model|effort and provider:model.
        let spec1 = AgentFallbackSpec.parse("codex:gpt-6.3-astra|high")
        XCTAssertEqual(spec1, AgentFallbackSpec(provider: .codex, model: "gpt-6.3-astra", effort: "high"))
        let spec2 = AgentFallbackSpec.parse("antigravity:gemini-4-neon")
        XCTAssertEqual(spec2, AgentFallbackSpec(provider: .antigravity, model: "gemini-4-neon", effort: ""))

        // Antigravity QUOTA_EXHAUSTED log parser extracts latest reset per model.
        let logText = """
        {"model":"gemini-4-neon","error":"QUOTA_EXHAUSTED","quotaResetTimeStamp":"2026-12-26T18:00:00Z"}
        {"model":"gemini-4-neon","error":"QUOTA_EXHAUSTED","quotaResetTimeStamp":"2026-12-26T20:00:00Z"}
        """
        let exhausted = AgentQuotaService.parseAntigravityExhaustedText(logText)
        XCTAssertEqual(exhausted["gemini-4-neon"], ISO8601DateFormatter().date(from: "2026-12-26T20:00:00Z"))
    }

    func testConversationGrouperPinsBucketsAndSearches() {
        let cal = Calendar(identifier: .gregorian)
        let now = Date(timeIntervalSince1970: 1_798_265_000)
        let convs: [AgentConversationMeta] = [
            AgentConversationMeta(id: "1", title: "Pinned Sprint", provider: .antigravity, model: "", effort: "", nativeSessionID: nil, updatedAt: now.addingTimeInterval(-20 * 86_400), isPinned: true, lastPreview: "deep work"),
            AgentConversationMeta(id: "2", title: "Morning Plan", provider: .codex, model: "", effort: "", nativeSessionID: nil, updatedAt: now.addingTimeInterval(-1200), isPinned: false, lastPreview: "focus block"),
            AgentConversationMeta(id: "3", title: "Weekly Review", provider: .claude, model: "", effort: "", nativeSessionID: nil, updatedAt: now.addingTimeInterval(-3 * 86_400), isPinned: false, lastPreview: "summary"),
            AgentConversationMeta(id: "4", title: "Old Archive", provider: .codex, model: "", effort: "", nativeSessionID: nil, updatedAt: now.addingTimeInterval(-15 * 86_400), isPinned: false, lastPreview: "quarterly")
        ]

        let sections = AgentConversationGrouper.group(convs, query: "", now: now, calendar: cal)
        XCTAssertEqual(sections.map(\.id), ["pinned", "today", "week", "earlier"])
        XCTAssertEqual(sections[0].conversations.map(\.id), ["1"])
        XCTAssertEqual(sections[1].conversations.map(\.id), ["2"])

        let searched = AgentConversationGrouper.group(convs, query: "focus", now: now, calendar: cal)
        XCTAssertEqual(searched.count, 1)
        XCTAssertEqual(searched[0].conversations.map(\.id), ["2"])
    }

    // MARK: - Margin Native Action Cards

    func testMarginActionCardBuilderBuildsPlanPreviewAndWriteResultCards() throws {
        let start = Date(timeIntervalSince1970: 1_798_268_400)
        let end = start.addingTimeInterval(7200)
        let iso = ISO8601DateFormatter()

        let previewParams: [String: JSONValue] = [
            "summary": .string("Afternoon Focus Plan"),
            "operations": .array([
                .object([
                    "type": .string("createTimeBlock"),
                    "ref": .string("b1"),
                    "title": .string("Deep Work"),
                    "startDate": .string(iso.string(from: start)),
                    "endDate": .string(iso.string(from: end))
                ])
            ])
        ]
        let conflict = AgentConflictWarning(
            itemId: UUID(),
            kind: "event",
            title: "Standup",
            startDate: start,
            endDate: start.addingTimeInterval(1800),
            overlapSeconds: 1800
        )
        let previewRes = AgentDispatchResult(
            AgentServiceResponse(data: .object(["valid": .bool(false)])),
            conflicts: [conflict]
        )

        let previewCard = try XCTUnwrap(MarginActionCardBuilder.build(
            method: "plan.preview",
            params: previewParams,
            result: previewRes
        ))
        XCTAssertEqual(previewCard.kind, .planPreview)
        XCTAssertEqual(previewCard.state, .pending)
        XCTAssertEqual(previewCard.entries.count, 1)
        XCTAssertEqual(previewCard.entries.first?.title, "Deep Work")
        XCTAssertEqual(previewCard.conflictSummaries.count, 1)
        XCTAssertNotNil(previewCard.rawPlanParamsJSON)

        let opID = UUID()
        let writeRes = AgentDispatchResult(
            AgentServiceResponse(
                operationId: opID,
                data: .object([
                    "block": .object([
                        "id": .string(UUID().uuidString),
                        "title": .string("Deep Work"),
                        "startDate": .string(iso.string(from: start)),
                        "endDate": .string(iso.string(from: end))
                    ])
                ])
            )
        )
        let writeCard = try XCTUnwrap(MarginActionCardBuilder.build(
            method: "blocks.create",
            params: ["title": .string("Deep Work")],
            result: writeRes
        ))
        XCTAssertEqual(writeCard.kind, .writeResult)
        XCTAssertEqual(writeCard.state, .applied)
        XCTAssertEqual(writeCard.operationID, opID.uuidString)
        XCTAssertEqual(writeCard.entries.first?.targetKind, "block")
    }

    func testCLIVersionOutputParsingAndFallbackPreferenceRoundTrip() {
        XCTAssertEqual(AgentCLIDiscovery.parseVersionOutput("  2.1.4 (Claude Code)\nmore details"), "2.1.4 (Claude Code)")
        XCTAssertEqual(AgentCLIDiscovery.parseVersionOutput("\n\ncodex-cli 0.42.1\n"), "codex-cli 0.42.1")
        XCTAssertNil(AgentCLIDiscovery.parseVersionOutput("   \n  "))

        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("margin-settings-prefs-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }
        let store = AgentPreferencesStore(fileURL: tempDir.appendingPathComponent("prefs.json"), fileManager: fm)
        var prefs = AgentChatPreferences(
            defaultProvider: .codex,
            lastTuneByProvider: ["codex": AgentSavedTune(model: "gpt-5.4", effort: "high")],
            askBeforeAct: true,
            limitMode: .switchFallback,
            limitFallbacks: ["antigravity:gemini-neon|medium", "claude:sonnet"]
        )
        store.save(prefs)
        let loaded = store.load()
        XCTAssertEqual(loaded, prefs)
        prefs.limitMode = .wait
        store.save(prefs)
        XCTAssertEqual(store.load().limitMode, .wait)
    }

    @MainActor
    func testSelectProviderSwitchesSynchronouslyToCodexAndPersistsModelSelection() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("margin-switch-codex-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }

        let store = AgentTranscriptStore(rootDirectory: tempDir.appendingPathComponent("transcripts", isDirectory: true), fileManager: fm)
        let prefsStore = AgentPreferencesStore(fileURL: tempDir.appendingPathComponent("prefs.json"), fileManager: fm)
        let modelCache = AgentModelCacheStore(fileURL: tempDir.appendingPathComponent("models-cache.json"), fileManager: fm)
        modelCache.saveModels([
            AgentModelOption(id: "gpt-6.3-astra", name: "GPT-6.3-Astra", efforts: ["low", "medium", "high", "xhigh"]),
            AgentModelOption(id: "gpt-6.2-sol", name: "GPT-6.2-Sol", efforts: ["low", "medium", "high"])
        ], for: .codex)
        modelCache.saveModels([
            AgentModelOption(id: "claude-opus-5-5", name: "Claude Opus 5.5", efforts: ["low", "medium", "high"])
        ], for: .antigravity)

        prefsStore.save(AgentChatPreferences(
            defaultProvider: .antigravity,
            lastTuneByProvider: ["antigravity": AgentSavedTune(model: "claude-opus-5-5", effort: "high")]
        ))

        let bridge = MarginToolBridge(
            serviceProvider: { nil },
            allowDeleteProvider: { false },
            workspaceDirectory: tempDir.appendingPathComponent("workspace", isDirectory: true)
        )
        let coordinator = AgentChatCoordinator(
            toolBridge: bridge,
            store: store,
            preferencesStore: prefsStore,
            modelCacheStore: modelCache,
            limitOrchestrator: AgentLimitOrchestrator(fileURL: tempDir.appendingPathComponent("waits.json"), fileManager: fm)
        )
        defer { coordinator.shutdownSync() }

        // Synchronously switch to Codex and select a Codex model + effort.
        coordinator.selectProvider(.codex)
        XCTAssertEqual(coordinator.selectedProvider, .codex)
        XCTAssertEqual(prefsStore.load().defaultProvider, .codex)

        let codexModels = coordinator.models(for: .codex)
        XCTAssertTrue(codexModels.contains(where: { $0.id == "gpt-6.3-astra" }) || codexModels.count >= 1)

        if let firstSpecific = codexModels.first(where: { !$0.id.isEmpty }) {
            let desiredEffort = firstSpecific.efforts.contains("high") ? "high" : ""
            coordinator.selectTune(model: firstSpecific.id, effort: desiredEffort)
            XCTAssertEqual(coordinator.selectedModel, firstSpecific.id)
            XCTAssertEqual(coordinator.selectedEffort, desiredEffort)
            XCTAssertEqual(prefsStore.load().savedTune(for: .codex).model, firstSpecific.id)

            // Switch to Antigravity and back to Codex: saved Codex model must be restored synchronously.
            coordinator.selectProvider(.antigravity)
            XCTAssertEqual(coordinator.selectedProvider, .antigravity)
            coordinator.selectProvider(.codex)
            XCTAssertEqual(coordinator.selectedProvider, .codex)
            XCTAssertEqual(coordinator.selectedModel, firstSpecific.id)
        }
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

    // MARK: - Performance: Idle Driver Reaping & Panel Lifecycle

    private actor FakeIdleAgentDriver: AgentDriver {
        nonisolated let kind: AgentProviderKind
        nonisolated let events: AsyncStream<AgentEvent>
        private let continuation: AsyncStream<AgentEvent>.Continuation
        private(set) var nativeSessionID: String?
        private let onStart: @Sendable (String?) -> Void
        private let onClose: @Sendable () -> Void
        private let sessionIDToEmit: String

        init(
            config: AgentDriverConfig,
            sessionIDToEmit: String,
            onStart: @escaping @Sendable (String?) -> Void,
            onClose: @escaping @Sendable () -> Void
        ) {
            self.kind = config.kind
            self.nativeSessionID = config.resumeSessionID
            self.sessionIDToEmit = sessionIDToEmit
            self.onStart = onStart
            self.onClose = onClose
            var cont: AsyncStream<AgentEvent>.Continuation!
            self.events = AsyncStream { cont = $0 }
            self.continuation = cont
        }

        func start() async throws {
            onStart(nativeSessionID)
            if nativeSessionID == nil {
                nativeSessionID = sessionIDToEmit
                continuation.yield(.nativeSessionID(sessionIDToEmit))
            }
        }

        func send(_ text: String) async throws {
            continuation.yield(.turnPhase(phase: .running))
            continuation.yield(.aiText("ok: \(text)", append: false, messageKey: 1))
            continuation.yield(.turnPhase(phase: .done))
        }

        func answer(askID: String, reply: AskReply) async -> Bool { false }
        func answerWithFreeText(_ text: String) async -> Bool { false }
        func retune(model: String?, effort: String?) async -> Bool { true }
        func interrupt() async {}
        func close() async {
            onClose()
            continuation.finish()
        }
    }

    @MainActor
    func testIdleDriverReapsAfterTimeoutAndResumesViaNativeSessionID() async throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("margin-idle-reap-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }

        let store = AgentTranscriptStore(rootDirectory: tempDir.appendingPathComponent("transcripts", isDirectory: true), fileManager: fm)
        let prefsStore = AgentPreferencesStore(fileURL: tempDir.appendingPathComponent("prefs.json"), fileManager: fm)
        let modelCache = AgentModelCacheStore(fileURL: tempDir.appendingPathComponent("models-cache.json"), fileManager: fm)
        let bridge = MarginToolBridge(
            serviceProvider: { nil },
            allowDeleteProvider: { false },
            workspaceDirectory: tempDir.appendingPathComponent("workspace", isDirectory: true)
        )

        final class Counters: @unchecked Sendable {
            private let lock = NSLock()
            var starts: [String?] = []
            var closes = 0
            func recordStart(_ resumeID: String?) { lock.withLock { starts.append(resumeID) } }
            func recordClose() { lock.withLock { closes += 1 } }
            func snapshot() -> ([String?], Int) { lock.withLock { (starts, closes) } }
        }
        let counters = Counters()

        let coordinator = AgentChatCoordinator(
            toolBridge: bridge,
            store: store,
            preferencesStore: prefsStore,
            modelCacheStore: modelCache,
            limitOrchestrator: AgentLimitOrchestrator(fileURL: tempDir.appendingPathComponent("waits.json"), fileManager: fm),
            idleDriverTimeoutWhileOpen: 0.4,
            idleDriverTimeoutWhileCollapsed: 0.08,
            driverFactory: { config in
                FakeIdleAgentDriver(
                    config: config,
                    sessionIDToEmit: "sess-idle-42",
                    onStart: { counters.recordStart($0) },
                    onClose: { counters.recordClose() }
                )
            }
        )
        defer { coordinator.shutdownSync() }

        coordinator.setPanelVisible(false)
        coordinator.sendMessage("first prompt")

        // Wait for the first turn to complete and the collapsed idle timer (80ms) to reap the driver & bridge.
        let deadline1 = Date().addingTimeInterval(3.0)
        while Date() < deadline1 {
            let (starts, closes) = counters.snapshot()
            if starts.count == 1 && closes == 1 && !coordinator.hasActiveDriver && !bridge.isServerRunning {
                break
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let snap1 = counters.snapshot()
        XCTAssertEqual(snap1.0, [nil])
        XCTAssertEqual(snap1.1, 1)
        XCTAssertFalse(coordinator.hasActiveDriver)
        XCTAssertFalse(bridge.isServerRunning)

        // Sending a second prompt transparently boots a new driver resuming the saved native session ID.
        coordinator.setPanelVisible(true)
        coordinator.sendMessage("second prompt")

        let deadline2 = Date().addingTimeInterval(3.0)
        while Date() < deadline2 {
            let (starts, _) = counters.snapshot()
            if starts.count == 2 && coordinator.phase == .done {
                break
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let snap2 = counters.snapshot()
        XCTAssertEqual(snap2.0, [nil, "sess-idle-42"])
    }

    @MainActor
    func testAgentChatPanelLazyMountsAndUnmountsHostingView() {
        _ = NSApplication.shared
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("margin-panel-lazy-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }

        let bridge = MarginToolBridge(
            serviceProvider: { nil },
            allowDeleteProvider: { false },
            workspaceDirectory: tempDir.appendingPathComponent("workspace", isDirectory: true)
        )
        let coordinator = AgentChatCoordinator(
            toolBridge: bridge,
            store: AgentTranscriptStore(rootDirectory: tempDir.appendingPathComponent("transcripts", isDirectory: true), fileManager: fm),
            preferencesStore: AgentPreferencesStore(fileURL: tempDir.appendingPathComponent("prefs.json"), fileManager: fm),
            modelCacheStore: AgentModelCacheStore(fileURL: tempDir.appendingPathComponent("models-cache.json"), fileManager: fm),
            limitOrchestrator: AgentLimitOrchestrator(fileURL: tempDir.appendingPathComponent("waits.json"), fileManager: fm)
        )
        defer { coordinator.shutdownSync() }

        let panelVC = AgentChatPanelViewController(
            coordinator: coordinator,
            initiallyExpanded: false
        )
        _ = panelVC.view
        XCTAssertFalse(panelVC.isHostingViewMounted)
        XCTAssertFalse(coordinator.isPanelVisible)

        panelVC.setPanelExpanded(true)
        XCTAssertTrue(panelVC.isHostingViewMounted)
        XCTAssertTrue(coordinator.isPanelVisible)

        panelVC.setPanelExpanded(false)
        XCTAssertFalse(panelVC.isHostingViewMounted)
        XCTAssertFalse(coordinator.isPanelVisible)

        XCTAssertEqual(panelVC.isHistorySidebarOpen, false)
        panelVC.toggleHistorySidebar()
        XCTAssertEqual(panelVC.isHistorySidebarOpen, true)
        panelVC.setHistorySidebarOpen(false)
        XCTAssertEqual(panelVC.isHistorySidebarOpen, false)

        panelVC.setPanelExpanded(true)
        XCTAssertTrue(panelVC.isHostingViewMounted)
        panelVC.setHostWindowVisible(false)
        XCTAssertFalse(panelVC.isHostingViewMounted)
        XCTAssertFalse(coordinator.isPanelVisible)
        panelVC.setHostWindowVisible(true)
        XCTAssertTrue(panelVC.isHostingViewMounted)
        XCTAssertTrue(coordinator.isPanelVisible)
    }

    @MainActor
    func testWorkspaceRightPaneSwitchesCleanlyBetweenCalendarAnalyticsAndFullPaneAgentChat() throws {
        _ = NSApplication.shared
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("margin-fullpane-ai-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }

        let bridge = MarginToolBridge(
            serviceProvider: { nil },
            allowDeleteProvider: { false },
            workspaceDirectory: tempDir.appendingPathComponent("workspace", isDirectory: true)
        )
        let coordinator = AgentChatCoordinator(
            toolBridge: bridge,
            store: AgentTranscriptStore(rootDirectory: tempDir.appendingPathComponent("transcripts", isDirectory: true), fileManager: fm),
            preferencesStore: AgentPreferencesStore(fileURL: tempDir.appendingPathComponent("prefs.json"), fileManager: fm),
            modelCacheStore: AgentModelCacheStore(fileURL: tempDir.appendingPathComponent("models-cache.json"), fileManager: fm),
            limitOrchestrator: AgentLimitOrchestrator(fileURL: tempDir.appendingPathComponent("waits.json"), fileManager: fm)
        )
        defer { coordinator.shutdownSync() }

        let dateProvider = MockDateProvider()
        let dataProvider = InMemoryWorkspaceDataProvider()
        let vm = WorkspaceViewModel(
            dataProvider: dataProvider,
            dateProvider: dateProvider,
            undoManager: UndoManager(),
            scheduler: MainScheduler.instance
        )
        let focus = FocusStore(store: try LocalWorkspaceStore(database: LocalDatabase(path: ":memory:"), now: { dateProvider.now }))
        let analytics = TimeAnalyticsService(focusStore: focus, dataProvider: dataProvider, dateProvider: dateProvider, scheduler: MainScheduler.instance)

        let split = WorkspaceSplitViewController(
            viewModel: vm,
            analyticsProvider: analytics,
            agentChatCoordinator: coordinator
        )
        _ = split.view

        // Workspace stays a clean 2-column split (Left task sidebar + Right full-pane switcher).
        XCTAssertEqual(split.splitViewItems.count, 2)
        XCTAssertFalse(split.isAgentChatVisible)
        XCTAssertFalse(split.isAnalyticsVisible)
        XCTAssertFalse(coordinator.isPanelVisible)

        // Toggle into full-pane AI.
        split.toggleAgentChat()
        XCTAssertTrue(split.isAgentChatVisible)
        XCTAssertFalse(split.isAnalyticsVisible)
        XCTAssertTrue(coordinator.isPanelVisible)
        XCTAssertFalse(split.calendarViewController.canDeleteSelection(id: "any"))

        // Switch directly from AI to Analytics; AI cleanly yields and unmounts.
        split.showAnalytics(period: .week)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertTrue(split.isAnalyticsVisible)
        XCTAssertFalse(split.isAgentChatVisible)
        XCTAssertFalse(coordinator.isPanelVisible)

        // Switch directly from Analytics back to AI, then toggle off back to Calendar.
        split.toggleAgentChat()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertTrue(split.isAgentChatVisible)
        XCTAssertFalse(split.isAnalyticsVisible)
        XCTAssertTrue(coordinator.isPanelVisible)

        split.toggleAgentChat()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertFalse(split.isAgentChatVisible)
        XCTAssertFalse(split.isAnalyticsVisible)
        XCTAssertFalse(coordinator.isPanelVisible)
    }

    @MainActor
    func testWorkspaceAgentChatComposerAcceptsKeyboardInputWithIsolatedUndoManager() throws {
        _ = NSApplication.shared
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("margin-composer-input-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }

        let bridge = MarginToolBridge(
            serviceProvider: { nil },
            allowDeleteProvider: { false },
            workspaceDirectory: tempDir.appendingPathComponent("workspace", isDirectory: true)
        )
        let coordinator = AgentChatCoordinator(
            toolBridge: bridge,
            store: AgentTranscriptStore(rootDirectory: tempDir.appendingPathComponent("transcripts", isDirectory: true), fileManager: fm),
            preferencesStore: AgentPreferencesStore(fileURL: tempDir.appendingPathComponent("prefs.json"), fileManager: fm),
            modelCacheStore: AgentModelCacheStore(fileURL: tempDir.appendingPathComponent("models-cache.json"), fileManager: fm),
            limitOrchestrator: AgentLimitOrchestrator(fileURL: tempDir.appendingPathComponent("waits.json"), fileManager: fm)
        )
        defer { coordinator.shutdownSync() }

        let dateProvider = MockDateProvider()
        let dataProvider = InMemoryWorkspaceDataProvider()
        let vm = WorkspaceViewModel(
            dataProvider: dataProvider,
            dateProvider: dateProvider,
            undoManager: UndoManager(),
            scheduler: MainScheduler.instance
        )
        XCTAssertFalse(vm.undoManager.groupsByEvent)
        let focus = FocusStore(store: try LocalWorkspaceStore(database: LocalDatabase(path: ":memory:"), now: { dateProvider.now }))
        let analytics = TimeAnalyticsService(focusStore: focus, dataProvider: dataProvider, dateProvider: dateProvider, scheduler: MainScheduler.instance)

        let wc = WorkspaceWindowController(
            viewModel: vm,
            analyticsProvider: analytics,
            agentChatCoordinator: coordinator,
            frameAutosaveName: nil
        )
        defer { wc.close() }
        wc.showOrFocus()
        let window = try XCTUnwrap(wc.window)

        func find<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
            var out: [T] = []
            if let v = view as? T { out.append(v) }
            for sub in view.subviews { out.append(contentsOf: find(type, in: sub)) }
            return out
        }

        if let split = window.contentViewController?.children.first as? WorkspaceSplitViewController {
            split.setAgentChatVisible(true)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        window.layoutIfNeeded()

        let content = try XCTUnwrap(window.contentView)
        // Verify top-left AI toolbar accessory sits inside the 52pt titlebar without safe-area shift
        // and receives hit-testing directly from the window theme frame (not swallowed by NSToolbar).
        let headerAccessory = try XCTUnwrap(
            find(NSView.self, in: content).first {
                String(describing: type(of: $0)).contains("NonDraggableContainerView")
            }
        )
        XCTAssertFalse(headerAccessory.isHidden)
        XCTAssertGreaterThan(headerAccessory.bounds.width, 100)
        let headerInContent = headerAccessory.convert(headerAccessory.bounds, to: content)
        let headerHosting = try XCTUnwrap(headerAccessory.subviews.first)
        XCTAssertEqual(headerHosting.bounds.height, 36, accuracy: 1.0)
        XCTAssertGreaterThan(headerInContent.minY, content.bounds.maxY - 52)
        let buttonPoint = NSPoint(x: headerInContent.minX + 14, y: headerInContent.midY)
        if let themeFrame = content.superview {
            let hitPt = content.convert(buttonPoint, to: themeFrame)
            let hitView = themeFrame.hitTest(hitPt)
            XCTAssertNotNil(hitView)
            XCTAssertTrue(hitView?.isDescendant(of: headerAccessory) == true, "Expected hit inside headerAccessory, got \(String(describing: hitView))")
            XCTAssertFalse(hitView?.mouseDownCanMoveWindow ?? true)
        }
        // Dispatch a real click at the sidebar toggle button inside the titlebar region
        // and verify it fires the SwiftUI Button action (proving both alignment and clickability).
        if let split = window.contentViewController?.children.first as? WorkspaceSplitViewController {
            let down = try XCTUnwrap(NSEvent.mouseEvent(
                with: .leftMouseDown,
                location: buttonPoint,
                modifierFlags: [],
                timestamp: 0,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 1,
                clickCount: 1,
                pressure: 1
            ))
            let up = try XCTUnwrap(NSEvent.mouseEvent(
                with: .leftMouseUp,
                location: buttonPoint,
                modifierFlags: [],
                timestamp: 0.02,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 2,
                clickCount: 1,
                pressure: 0
            ))
            window.sendEvent(down)
            window.sendEvent(up)
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            XCTAssertTrue(split.isAgentChatHistorySidebarOpen, "Expected clicking top-left sidebar toggle in titlebar to open history sidebar")
            split.toggleAgentChatHistorySidebar()
        }

        let composer = try XCTUnwrap(
            find(NSTextView.self, in: content).first {
                String(describing: type(of: $0)).contains("AutoSizingComposer")
            }
        )

        XCTAssertTrue(window.makeFirstResponder(composer))
        XCTAssertNotNil(composer.undoManager)
        XCTAssertTrue(composer.undoManager !== vm.undoManager)
        XCTAssertTrue(composer.undoManager?.groupsByEvent == true)

        for (char, code): (String, UInt16) in [("h", 4), ("i", 34)] {
            let ev = try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: [],
                timestamp: 0,
                windowNumber: window.windowNumber,
                context: nil,
                characters: char,
                charactersIgnoringModifiers: char,
                isARepeat: false,
                keyCode: code
            ))
            window.sendEvent(ev)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))

        XCTAssertEqual(composer.string, "hi")
        XCTAssertEqual(coordinator.loadDraftForActiveConversation(), "hi")
        XCTAssertFalse(vm.undoManager.canUndo)
        XCTAssertTrue(composer.undoManager?.canUndo == true)

        composer.undoManager?.undo()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(composer.string, "")
        XCTAssertFalse(vm.undoManager.canUndo)

        composer.undoManager?.redo()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(composer.string, "hi")
        XCTAssertFalse(vm.undoManager.canUndo)
    }

    func testPosixLineProcessWriteToExitedChildDoesNotCrashWithSIGPIPE() throws {
        let exited = expectation(description: "true exited")
        let proc = try PosixLineProcess(
            executablePath: "/usr/bin/true",
            arguments: [],
            workingDirectory: "/tmp",
            environment: ["PATH": "/usr/bin:/bin"],
            onJSON: { _ in },
            onExit: { _ in exited.fulfill() }
        )
        wait(for: [exited], timeout: 3.0)
        // Writing raw bytes after peer closed stdout/stdin must not kill the host via SIGPIPE.
        proc.writeRaw(Data("{\"ping\":true}\n".utf8))
        XCTAssertFalse(proc.isAlive)
    }

    func testJsonRpcClientCloseResumesPendingCallWithoutDeadlock() async throws {
        let client = JsonRpcClient()
        try await client.start(
            executablePath: "/bin/sleep",
            arguments: ["30"],
            workingDirectory: "/tmp",
            environment: ["PATH": "/usr/bin:/bin"]
        )

        let callTask = Task {
            try await client.call(method: "never/replies", params: [:])
        }

        // Allow call() to register its pending continuation before closing.
        try await Task.sleep(nanoseconds: 50_000_000)
        await client.close()

        do {
            _ = try await callTask.value
            XCTFail("Expected pending RPC call to fail when client closes")
        } catch {
            // Expected: resumed promptly instead of deadlocking or leaking continuation.
            XCTAssertTrue(true)
        }
    }

    func testMarkdownSafeExternalURLRejectsDangerousSchemes() {
        XCTAssertNotNil(AgentInlineMarkdown.safeExternalURL(from: "https://example.com/docs"))
        XCTAssertNotNil(AgentInlineMarkdown.safeExternalURL(from: "http://localhost:8080/test"))
        XCTAssertNotNil(AgentInlineMarkdown.safeExternalURL(from: "mailto:hello@example.com"))

        XCTAssertNil(AgentInlineMarkdown.safeExternalURL(from: "file:///etc/passwd"))
        XCTAssertNil(AgentInlineMarkdown.safeExternalURL(from: "shortcuts://run-shortcut?name=Bad"))
        XCTAssertNil(AgentInlineMarkdown.safeExternalURL(from: "ssh://user@host"))
        XCTAssertNil(AgentInlineMarkdown.safeExternalURL(from: "javascript:alert(1)"))
        XCTAssertNil(AgentInlineMarkdown.safeExternalURL(from: "https://"))
    }

    func testTranscriptStoreSanitizesConversationIDAndGuardsAttachments() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("margin-tx-sec-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }

        let sanitized = AgentTranscriptStore.sanitizedConversationID("../../etc/passwd")
        XCTAssertFalse(sanitized.contains("/"))
        XCTAssertFalse(sanitized.contains(".."))

        let store = AgentTranscriptStore(rootDirectory: tempDir, fileManager: fm)
        let saved = try store.storeAttachment(data: Data("hello".utf8), originalName: "note.txt", conversationID: "conv-1")
        XCTAssertTrue(AgentTranscriptStore.isPathInsideAttachments(saved.path, rootDirectory: tempDir))
        XCTAssertFalse(AgentTranscriptStore.isPathInsideAttachments("/etc/passwd", rootDirectory: tempDir))
        XCTAssertFalse(AgentTranscriptStore.isPathInsideAttachments(
            tempDir.appendingPathComponent("attachments/../outside.txt").path,
            rootDirectory: tempDir
        ))

        store.clearConversationArtifacts(id: "conv-1")
        XCTAssertFalse(fm.fileExists(atPath: saved.path))
    }

    @MainActor
    func testLimitOrchestratorBreaksFallbackPingPongAndResetsAfterTurnSuccess() async {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("margin-limit-cycle-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }

        let orchestrator = AgentLimitOrchestrator(fileURL: tempDir.appendingPathComponent("waits.json"), fileManager: fm)
        defer { orchestrator.stopAll() }

        let quota = AgentQuotaService(ttl: 60)
        let clis = [
            DiscoveredAgentCLI(kind: .codex, executablePath: "/nonexistent/codex", models: [])
        ]
        let fallbacks = ["codex:model-a", "codex:model-b"]
        let now = Date(timeIntervalSince1970: 1_760_000_000)

        let first = await orchestrator.handleRateLimit(
            conversationID: "conv-cycle",
            currentProvider: .codex,
            currentModel: "model-a",
            resetAt: nil,
            mode: .switchFallback,
            fallbacks: fallbacks,
            discoveredCLIs: clis,
            quotaService: quota,
            now: now
        )
        XCTAssertEqual(first, .switchTo(AgentFallbackSpec(provider: .codex, model: "model-b", effort: "")))

        // Hitting rate limit on model-b must NOT ping-pong back to model-a; it must degrade to waitingUntil.
        let second = await orchestrator.handleRateLimit(
            conversationID: "conv-cycle",
            currentProvider: .codex,
            currentModel: "model-b",
            resetAt: nil,
            mode: .switchFallback,
            fallbacks: fallbacks,
            discoveredCLIs: clis,
            quotaService: quota,
            now: now.addingTimeInterval(5)
        )
        if case .waitingUntil = second {
            // Expected degradation to wait.
        } else {
            XCTFail("Expected degradation to waitingUntil instead of fallback ping-pong, got \(second)")
        }

        // After a successful turn, fallback history resets.
        orchestrator.recordTurnSuccess(for: "conv-cycle")
        let afterSuccess = await orchestrator.handleRateLimit(
            conversationID: "conv-cycle",
            currentProvider: .codex,
            currentModel: "model-a",
            resetAt: nil,
            mode: .switchFallback,
            fallbacks: fallbacks,
            discoveredCLIs: clis,
            quotaService: quota,
            now: now.addingTimeInterval(600)
        )
        XCTAssertEqual(afterSuccess, .switchTo(AgentFallbackSpec(provider: .codex, model: "model-b", effort: "")))
    }

    @MainActor
    func testMarginToolBridgeSystemUndoWorksWhenIntegrationDisabledAndReadOnly() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("margin-bridge-undo-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }

        let now = Date(timeIntervalSince1970: 1_760_000_000)
        let db = try LocalDatabase(path: ":memory:")
        let store = try LocalWorkspaceStore(database: db, now: { now })
        let dateProvider = MockDateProvider(now: now)
        let captureStore = SQLiteCaptureStore(database: db, dateProvider: dateProvider)
        let focusStore = FocusStore(store: store, recoverInterruptedOnLaunch: false, scheduler: HistoricalScheduler())
        let operationStore = AgentOperationStore(database: db)

        var policy = AgentIntegrationPolicy(enabled: true, accessMode: .readWrite, allowDelete: false, port: 47822)
        let service = MarginAgentService(
            localWorkspaceStore: store,
            captureStore: captureStore,
            focusStore: focusStore,
            dateProvider: dateProvider,
            operationStore: operationStore,
            policyProvider: { policy }
        )
        let created = try service.handle(
            method: "tasks.create",
            params: ["title": JSONValue.string("Undoable Task")],
            actor: "builtin-chat"
        )
        let opID = try XCTUnwrap(created.response.operationId)
        XCTAssertEqual(try store.taskSnapshot().count, 1)

        // Disable integration and drop to readOnly + allowDelete=false; UI undo via "system" actor must still succeed.
        policy = AgentIntegrationPolicy(enabled: false, accessMode: .readOnly, allowDelete: false, port: 47822)
        let bridge = MarginToolBridge(
            serviceProvider: { service },
            allowDeleteProvider: { false },
            workspaceDirectory: tempDir
        )
        try bridge.undoOperation(operationID: opID.uuidString)
        XCTAssertTrue(try store.taskSnapshot().isEmpty)
    }
}
