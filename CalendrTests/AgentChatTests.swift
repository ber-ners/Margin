//
//  AgentChatTests.swift
//  CalendrTests
//
//  Focused unit tests for Margin's built-in local CLI AI assistant:
//  sandbox migration, environment sanitization, CLI discovery parsing,
//  POSIX process-group NDJSON & JSON-RPC transport, transcript & handoff.
//

import Darwin
import RxSwift
import SwiftUI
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

    func testMarkdownParserHandlesStreamingAndClosedGenUIBlocksGracefully() {
        // 1. Unclosed ```margin-ui fence while streaming renders a skeleton placeholder (no raw JSON leak).
        let streaming = """
        这是总结说明：

        ```margin-ui
        {"type":"metrics","items":[{"label":"实际专注"
        """
        let streamingBlocks = AgentMarkdownParser.parse(streaming)
        XCTAssertEqual(streamingBlocks.count, 2)
        if case .genUILoading = streamingBlocks[1] {
            // Expected streaming skeleton.
        } else {
            XCTFail("Expected .genUILoading for unclosed margin-ui fence, got \(streamingBlocks[1])")
        }

        // 2. Closed multi-widget block parses metrics, bars, tasks, options, and actions cleanly.
        let closed = """
        今日建议如下：

        ```margin-ui
        {
          "widgets": [
            {"type":"metrics","items":[{"label":"实际专注","value":"14.5h","ringProgress":0.81,"tone":"green"}]},
            {"type":"bars","title":"本周时间分布","period":"week","items":[{"label":"软件开发","valueText":"8.5h (59%)","ratio":0.59,"colorHex":"#9B7EDE"}]},
            {"type":"tasks","title":"待办分工","items":[{"title":"核对新版报价","owner":"本人做","duration":"45m","action":"排入今天"}]},
            {"type":"options","options":[
              {"title":"方案 A · 稳妥推进","recommended":true,"badge":"推荐","bullets":[{"icon":"clock","text":"今晚 20:00 专注 45m"}],"buttonTitle":"选择方案 A"},
              {"title":"方案 B · 今晚清零","badge":"负荷偏高","bullets":["连续 1.5h 收尾"],"buttonTitle":"选择方案 B"}
            ]},
            {"type":"actions","items":[{"title":"整理收件箱","prompt":"帮我整理收件箱"}]}
          ]
        }
        ```
        """
        let parsed = AgentMarkdownParser.parse(closed)
        XCTAssertEqual(parsed.count, 2)
        guard case .genUI(_, let widgets) = parsed[1] else {
            return XCTFail("Expected .genUI block, got \(parsed[1])")
        }
        XCTAssertEqual(widgets.count, 5)
        if case .metrics(let m) = widgets[0] {
            XCTAssertEqual(m.items.first?.value, "14.5h")
            XCTAssertEqual(m.items.first?.ringLabel, "81%")
        } else { XCTFail("Expected metrics widget") }
        if case .bars(let b) = widgets[1] {
            XCTAssertEqual(b.items.first?.colorHex, "#9B7EDE")
        } else { XCTFail("Expected bars widget") }
        if case .tasks(let t) = widgets[2] {
            XCTAssertEqual(t.items.first?.badge, "本人做")
        } else { XCTFail("Expected tasks widget") }
        if case .options(let o) = widgets[3] {
            XCTAssertEqual(o.options.count, 2)
            XCTAssertTrue(o.options[0].isRecommended)
        } else { XCTFail("Expected options widget") }
        if case .actions(let a) = widgets[4] {
            XCTAssertEqual(a.items.first?.title, "整理收件箱")
        } else { XCTFail("Expected actions widget") }

        // 3. Malformed JSON degrades silently without emitting raw JSON block.
        let malformed = """
        保留正文。

        ```margin-ui
        {not valid json}
        ```
        """
        let fallback = AgentMarkdownParser.parse(malformed)
        XCTAssertEqual(fallback.count, 1)
        if case .paragraph(_, let text) = fallback[0] {
            XCTAssertEqual(text, "保留正文。")
        } else {
            XCTFail("Expected only the prose paragraph after malformed margin-ui block")
        }
    }

    @MainActor
    func testGenUIBentoBuilderAndSelectiveTimelineApplyAndTaskToggle() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("margin-genui-bridge-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }

        let now = Date(timeIntervalSince1970: 1_767_171_600) // 2025-12-31 17:00 UTC
        let db = try LocalDatabase(path: ":memory:")
        let store = try LocalWorkspaceStore(database: db, now: { now })
        let dateProvider = MockDateProvider(now: now)
        let captureStore = SQLiteCaptureStore(database: db, dateProvider: dateProvider)
        let focusStore = FocusStore(store: store, recoverInterruptedOnLaunch: false, scheduler: HistoricalScheduler())
        let operationStore = AgentOperationStore(database: db)

        let service = MarginAgentService(
            localWorkspaceStore: store,
            captureStore: captureStore,
            focusStore: focusStore,
            dateProvider: dateProvider,
            operationStore: operationStore,
            policyProvider: { AgentIntegrationPolicy(enabled: true, accessMode: .readWrite, allowDelete: false, port: 47822) }
        )

        // Create two tasks via selective preview apply (check only index 0, skip index 1).
        let bridge = MarginToolBridge(
            serviceProvider: { service },
            allowDeleteProvider: { false },
            workspaceDirectory: tempDir
        )
        let planJSON = """
        {
          "summary": "今日排程",
          "operations": [
            {"type": "createTask", "title": "保留的任务"},
            {"type": "createTask", "title": "取消勾选的任务"}
          ]
        }
        """
        let applied = try bridge.applyPreviewPlan(rawParamsJSON: planJSON, selectedOpIndices: [0])
        XCTAssertNotNil(applied.operationID)
        let tasksAfterApply = try store.taskSnapshot()
        XCTAssertEqual(tasksAfterApply.map(\.title), ["保留的任务"])

        // Toggle completion directly from Concept 3's task triage checkbox.
        let taskID = try XCTUnwrap(tasksAfterApply.first?.id)
        try bridge.setTaskCompleted(taskID: taskID, completed: true)
        XCTAssertEqual(try store.taskSnapshot().first?.isCompleted, true)

        // Verify Concept 1 Bento builder produces valid metrics + bars from real analytics.report output.
        let reportRes = try service.handle(method: "analytics.report", params: ["period": .string("week")], actor: "builtin-chat")
        let bento = try XCTUnwrap(MarginGenUIBentoBuilder.buildAnalyticsBlocks(data: reportRes.response.data, trendData: reportRes.response.data))
        XCTAssertGreaterThanOrEqual(bento.count, 1)
        if case .metrics(let m) = bento[0] {
            XCTAssertEqual(m.items.count, 3)
        } else {
            XCTFail("Expected metrics block first")
        }

        // Verify .genUI item round-trips cleanly through AgentTranscriptStore JSONL persistence.
        let txStore = AgentTranscriptStore(rootDirectory: tempDir.appendingPathComponent("tx", isDirectory: true), fileManager: fm)
        let genItem = ChatMessageItem.genUI(bento, provider: .claude, at: now)
        txStore.appendItem(genItem, conversationID: "conv-genui")
        txStore.flush()
        let loaded = txStore.loadItems(conversationID: "conv-genui")
        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded.first?.kind, .genUI)
        XCTAssertEqual(loaded.first?.genUIBlocks, bento)
    }

    @MainActor
    func testWorkspaceGenUIStreamLaysOutWithoutInfiniteLoopInLiveWindow() throws {
        _ = NSApplication.shared
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("margin-genui-live-layout-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }

        let txStore = AgentTranscriptStore(rootDirectory: tempDir.appendingPathComponent("tx", isDirectory: true), fileManager: fm)
        let convID = "conv-layout-stress"
        txStore.saveConversations([
            AgentConversationMeta(
                id: convID,
                title: "GenUI Layout Test",
                provider: .antigravity,
                model: "",
                effort: "",
                nativeSessionID: nil,
                updatedAt: Date()
            )
        ])
        let now = Date()
        let richMarkdown = """
        任务 **「dasda」** 排期建议如下：

        ```margin-ui
        {
          "widgets": [
            {
              "type": "options",
              "options": [
                {
                  "title": "方案 A · 保留历史并新建块",
                  "recommended": true,
                  "badge": "推荐",
                  "bullets": [
                    {"icon": "check", "text": "保留历史已完成记录"},
                    {"icon": "clock", "text": "明天 14:00–15:30 新建 90m 专注块"}
                  ],
                  "buttonTitle": "确认应用方案 A"
                },
                {
                  "title": "方案 B · 整体移动原 5h 块",
                  "badge": "负荷偏高",
                  "bullets": [
                    {"icon": "warning", "text": "会覆盖历史时间位置"}
                  ],
                  "buttonTitle": "预览方案 B"
                }
              ]
            },
            {
              "type": "tasks",
              "title": "待办优先级与分工",
              "hint": "可直接勾选执行",
              "items": [
                {"title": "核对新版客户报价差异", "owner": "本人做", "duration": "45m", "action": "排入今天"},
                {"title": "汇总三版通知清单", "owner": "Agent 已整理", "duration": "15m", "checked": true}
              ]
            },
            {
              "type": "actions",
              "items": [
                {"title": "改到明天上午 09:30–11:00"},
                {"title": "保持已完成，无需调整"}
              ]
            }
          ]
        }
        ```
        """
        let bento: [AgentGenUIBlock] = [
            .metrics(AgentGenUIMetricsData(items: [
                AgentGenUIMetricItem(label: "实际专注", value: "14.5h", ringProgress: 0.81, ringLabel: "81%", tone: .green),
                AgentGenUIMetricItem(label: "计划投入", value: "18.0h", subtitle: "共 12 个时间块", tone: .accent),
                AgentGenUIMetricItem(label: "专注达成率", value: "81%", badge: "+12%", badgeTone: .green, tone: .green)
            ])),
            .bars(AgentGenUIBarsData(
                title: "本周时间分布",
                actionTitle: "打开完整统计",
                analyticsPeriod: "week",
                items: [
                    AgentGenUIBarItem(label: "软件开发", valueText: "8.5h (59%)", ratio: 0.59, colorHex: "#9B7EDE"),
                    AgentGenUIBarItem(label: "学习", valueText: "4.0h (28%)", ratio: 0.28, colorHex: "#4285F4")
                ],
                sparkline: [
                    AgentGenUISparkBar(label: "周一", primaryValue: 2, secondaryValue: 3),
                    AgentGenUISparkBar(label: "周二", primaryValue: 4, secondaryValue: 4),
                    AgentGenUISparkBar(label: "周三", primaryValue: 1, secondaryValue: 2)
                ]
            ))
        ]
        txStore.appendItem(.user("查看本周时间统计并给出排期方案", at: now), conversationID: convID)
        txStore.appendItem(.genUI(bento, provider: .antigravity, at: now), conversationID: convID)
        txStore.appendItem(.assistant(richMarkdown, key: 1, provider: .antigravity, at: now), conversationID: convID)
        txStore.appendItem(.assistant("正在生成中：\n```margin-ui\n{\"type\":\"metrics\"", key: 2, provider: .antigravity, at: now), conversationID: convID)
        txStore.flush()

        let bridge = MarginToolBridge(
            serviceProvider: { nil },
            allowDeleteProvider: { false },
            workspaceDirectory: tempDir.appendingPathComponent("workspace", isDirectory: true)
        )
        let coordinator = AgentChatCoordinator(
            toolBridge: bridge,
            store: txStore,
            preferencesStore: AgentPreferencesStore(fileURL: tempDir.appendingPathComponent("prefs.json"), fileManager: fm),
            modelCacheStore: AgentModelCacheStore(fileURL: tempDir.appendingPathComponent("models.json"), fileManager: fm),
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

        let wc = WorkspaceWindowController(
            viewModel: vm,
            analyticsProvider: analytics,
            agentChatCoordinator: coordinator,
            frameAutosaveName: nil
        )
        defer { wc.close() }
        wc.showOrFocus()
        let window = try XCTUnwrap(wc.window)
        if let split = window.contentViewController?.children.first as? WorkspaceSplitViewController {
            split.setAgentChatVisible(true)
        }

        // Pump the main RunLoop across multiple frames and resize the window slightly;
        // if an AttributeGraph layout cycle existed, layoutIfNeeded / RunLoop would wedge.
        let started = Date()
        for step in 0..<5 {
            window.setContentSize(NSSize(width: 1120 + CGFloat(step * 10), height: 720))
            window.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        }
        let elapsed = Date().timeIntervalSince(started)
        XCTAssertLessThan(elapsed, 3.0, "Expected GenUI chat stream layout to settle quickly without hanging")
    }

    // MARK: - CodeBuddy CLI Integration

    func testCodeBuddyProviderMetadataEnvSanitizationAndExecutableLookup() throws {
        XCTAssertEqual(AgentProviderKind.codebuddy.displayName, "CodeBuddy")
        XCTAssertEqual(AgentProviderKind.codebuddy.executableName, "codebuddy")
        XCTAssertEqual(AgentProviderKind.codebuddy.alternateExecutableNames, ["cbc"])
        XCTAssertNil(AgentProviderKind.codebuddy.loginCommand)
        XCTAssertEqual(AgentProviderKind.codebuddy.defaultModels.first?.id, "")
        XCTAssertTrue(AgentProviderKind.codebuddy.defaultModels.first?.efforts.contains("high") == true)

        let spec = AgentFallbackSpec.parse("codebuddy:minimax-m4|high")
        XCTAssertEqual(spec, AgentFallbackSpec(provider: .codebuddy, model: "minimax-m4", effort: "high"))
        XCTAssertEqual(spec?.serialized, "codebuddy:minimax-m4|high")

        // Sanitize nested CodeBuddy IPC env vars while preserving user overrides.
        let built = AgentEnvironmentBuilder.build(
            base: [
                "CODEBUDDY_JOB_ID": "job-123",
                "CODEBUDDY_IS_SANDBOX": "1",
                "CODEBUDDY_SIDECAR_READY_TOKEN": "secret-ipc",
                "CODEBUDDY_INTERNET_ENVIRONMENT": "external",
                "USER": "tester"
            ],
            resolvedPATH: "/usr/bin"
        )
        XCTAssertNil(built["CODEBUDDY_JOB_ID"])
        XCTAssertNil(built["CODEBUDDY_IS_SANDBOX"])
        XCTAssertNil(built["CODEBUDDY_SIDECAR_READY_TOKEN"])
        XCTAssertEqual(built["CODEBUDDY_INTERNET_ENVIRONMENT"], "external")
        XCTAssertEqual(built["USER"], "tester")

        // Verify executable fallback from `codebuddy` to `cbc`.
        let fm = FileManager.default
        let tempBin = fm.temporaryDirectory.appendingPathComponent("margin-cb-bin-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempBin) }
        try fm.createDirectory(at: tempBin, withIntermediateDirectories: true)

        let cbcURL = tempBin.appendingPathComponent("cbc")
        try Data("#!/bin/sh\necho 2.192.0\n".utf8).write(to: cbcURL)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cbcURL.path)
        XCTAssertEqual(AgentEnvironmentBuilder.findExecutable(for: .codebuddy, in: tempBin.path), cbcURL.path)

        let cbURL = tempBin.appendingPathComponent("codebuddy")
        try Data("#!/bin/sh\necho 2.192.0\n".utf8).write(to: cbURL)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cbURL.path)
        XCTAssertEqual(AgentEnvironmentBuilder.findExecutable(for: .codebuddy, in: tempBin.path), cbURL.path)

        // Verify ~/.codebuddy/skills is included in default skill roots.
        let fakeHome = URL(fileURLWithPath: "/Users/tester", isDirectory: true)
        let roots = AgentSkillDiscovery.defaultRoots(homeURL: fakeHome)
        XCTAssertTrue(roots.contains(fakeHome.appendingPathComponent(".codebuddy/skills", isDirectory: true)))

        // Verify CodeBuddy auth & credit error classification.
        XCTAssertEqual(AgentErrorTranslator.classify("Authentication required {\"category\":\"auth\"}"), .authRequired)
        XCTAssertEqual(AgentErrorTranslator.classify("Insufficient credits for this request"), .rateLimit)
        XCTAssertEqual(AgentErrorTranslator.classify("当前账号额度不足，请充值"), .rateLimit)
    }

    func testCodeBuddyACPModelParsingDisambiguatesPaidAndFiltersEfforts() {
        let configOptions: [[String: JSONValue]] = [
            [
                "id": .string("thought_level"),
                "category": .string("thought_level"),
                "options": .array([
                    .object(["value": .string("disabled")]),
                    .object(["value": .string("minimal")]),
                    .object(["value": .string("low")]),
                    .object(["value": .string("high")]),
                    .object(["value": .string("enabled")])
                ])
            ],
            [
                "id": .string("model"),
                "category": .string("model"),
                "options": .array([
                    .object([
                        "value": .string("hy4std"),
                        "name": .string("Hy4"),
                        "_meta": .object([
                            "effortOptions": .array([.object(["value": .string("high")])])
                        ])
                    ]),
                    .object([
                        "value": .string("hy4.1-flash"),
                        "name": .string("Hy4.1 flash"),
                        "_meta": .object([
                            "effortOptions": .array([.object(["value": .string("high")])])
                        ])
                    ]),
                    .object([
                        "value": .string("hy4.1-flash-paid"),
                        "name": .string("Hy4.1 flash"),
                        "_meta": .object([
                            "effortOptions": .array([.object(["value": .string("high")])])
                        ])
                    ]),
                    .object([
                        "value": .string("minimax-m4"),
                        "name": .string("MiniMax-M4"),
                        "_meta": .object([
                            "effortOptions": .array([
                                .object(["value": .string("xhigh")]),
                                .object(["value": .string("low")]),
                                .object(["value": .string("max")]),
                                .object(["value": .string("medium")]),
                                .object(["value": .string("high")])
                            ])
                        ])
                    ]),
                    // Duplicate ID should be ignored; model without _meta falls back to filtered thought_level.
                    .object(["value": .string("minimax-m4"), "name": .string("Duplicate")]),
                    .object(["value": .string("custom-model"), "name": .string("Custom Model")])
                ])
            ]
        ]

        let parsed = AgentCLIDiscovery.parseCodeBuddyModels(configOptions: configOptions)
        XCTAssertEqual(parsed.map(\.id), ["hy4std", "hy4.1-flash", "hy4.1-flash-paid", "minimax-m4", "custom-model"])
        XCTAssertEqual(parsed[0].name, "Hy4")
        XCTAssertEqual(parsed[0].efforts, ["high"])
        XCTAssertEqual(parsed[1].name, "Hy4.1 flash")
        XCTAssertEqual(parsed[2].name, "Hy4.1 flash (Paid)")
        XCTAssertEqual(parsed[3].efforts, ["low", "medium", "high", "xhigh", "max"])
        XCTAssertEqual(parsed[4].efforts, ["minimal", "low", "high"])

        // Fallback to `models.availableModels` when `configOptions` has no model option.
        let fallback = AgentCLIDiscovery.parseCodeBuddyModels(
            configOptions: [],
            availableModels: [
                .object([
                    "modelId": .string("glm-5.4"),
                    "name": .string("GLM-5.4"),
                    "_meta": .object(["effortOptions": .array([.object(["value": .string("low")]), .object(["value": .string("max")])])])
                ])
            ]
        )
        XCTAssertEqual(fallback.count, 1)
        XCTAssertEqual(fallback[0].id, "glm-5.4")
        XCTAssertEqual(fallback[0].efforts, ["low", "max"])
    }

    func testAcpDriverCodeBuddyToolAndPermissionHelpers() {
        let codeBuddyToolCall: [String: JSONValue] = [
            "toolCallId": .string("tc-1"),
            "rawInput": .object([
                "command": .string("echo perm_test"),
                "description": .string("Echo perm_test")
            ]),
            "_meta": .object([
                "codebuddy.ai/toolName": .string("Bash")
            ])
        ]
        XCTAssertEqual(AcpDriver.permissionCardTitle(from: codeBuddyToolCall), "Run Echo perm_test")
        XCTAssertEqual(AcpDriver.extractPermissionDetail(from: codeBuddyToolCall), "echo perm_test")

        let objectRawOutput: [String: JSONValue] = [
            "status": .string("completed"),
            "rawOutput": .object([
                "type": .string("text"),
                "text": .string("Stdout: hi\nExit Code: 0")
            ])
        ]
        XCTAssertEqual(AcpDriver.extractToolOutputSummary(from: objectRawOutput), "Stdout: hi\nExit Code: 0")
    }

    func testAcpDriverCodeBuddyEndToEndProtocolFlow() async throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("margin-cb-acp-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let scriptURL = tempDir.appendingPathComponent("mock-codebuddy-acp.py")
        let logURL = tempDir.appendingPathComponent("rpc-log.jsonl")
        let script = """
        import json, sys

        log_path = \(String(reflecting: logURL.path))
        def log(obj):
            with open(log_path, "a") as f:
                f.write(json.dumps(obj) + "\\n")

        def send(obj):
            sys.stdout.write(json.dumps(obj) + "\\n")
            sys.stdout.flush()

        config_opts = [
            {"id": "model", "category": "model", "currentValue": "hy4std", "options": [
                {"value": "hy4std", "name": "Hy4"},
                {"value": "glm-5.4", "name": "GLM-5.4"}
            ]},
            {"id": "thought_level", "category": "thought_level", "currentValue": "high", "options": [
                {"value": "low"}, {"value": "medium"}, {"value": "high"}
            ]}
        ]

        pending_prompt_id = None
        for raw in sys.stdin:
            raw = raw.strip()
            if not raw:
                continue
            msg = json.loads(raw)
            log(msg)
            method = msg.get("method")
            req_id = msg.get("id")

            if method == "initialize":
                send({"jsonrpc": "2.0", "id": req_id, "result": {
                    "protocolVersion": 1,
                    "agentCapabilities": {"loadSession": True}
                }})
            elif method == "session/new":
                send({"jsonrpc": "2.0", "id": req_id, "result": {
                    "sessionId": "cb-sess-1",
                    "configOptions": config_opts
                }})
            elif method == "session/set_config_option":
                cid = msg["params"]["configId"]
                val = msg["params"]["value"]
                for opt in config_opts:
                    if opt["id"] == cid:
                        opt["currentValue"] = val
                send({"jsonrpc": "2.0", "id": req_id, "result": {"configOptions": config_opts}})
            elif method == "session/prompt":
                pending_prompt_id = req_id
                sid = msg["params"]["sessionId"]
                send({"jsonrpc": "2.0", "method": "session/update", "params": {
                    "sessionId": sid,
                    "update": {"sessionUpdate": "agent_thought_chunk", "content": {"type": "text", "text": "Checking..."}}
                }})
                send({"jsonrpc": "2.0", "method": "session/update", "params": {
                    "sessionId": sid,
                    "update": {
                        "sessionUpdate": "tool_call",
                        "toolCallId": "tc-1",
                        "status": "in_progress",
                        "rawInput": {},
                        "_meta": {"codebuddy.ai/toolName": "Bash"}
                    }
                }})
                # Streaming partial JSON args without completed status must not pollute outputSummary
                send({"jsonrpc": "2.0", "method": "session/update", "params": {
                    "sessionId": sid,
                    "update": {
                        "sessionUpdate": "tool_call_update",
                        "toolCallId": "tc-1",
                        "rawInput": {"command": "echo hi", "description": "Run hi"},
                        "content": [{"type": "content", "content": {"type": "text", "text": "{\\"command\\": \\"echo hi\\"}"}}]
                    }
                }})
                # Permission request in CodeBuddy format (no toolCall.title)
                send({"jsonrpc": "2.0", "id": 77, "method": "session/request_permission", "params": {
                    "sessionId": sid,
                    "options": [
                        {"kind": "allow_once", "name": "Allow", "optionId": "allow"},
                        {"kind": "reject_once", "name": "Reject", "optionId": "reject"}
                    ],
                    "toolCall": {
                        "toolCallId": "tc-1",
                        "rawInput": {"command": "echo hi", "description": "Run hi"},
                        "_meta": {"codebuddy.ai/toolName": "Bash"}
                    }
                }})
            elif req_id == 77 and "result" in msg:
                send({"jsonrpc": "2.0", "method": "session/update", "params": {
                    "sessionId": "cb-sess-1",
                    "update": {
                        "sessionUpdate": "tool_call_update",
                        "toolCallId": "tc-1",
                        "status": "completed",
                        "rawOutput": {"type": "text", "text": "Stdout: hi"}
                    }
                }})
                send({"jsonrpc": "2.0", "method": "session/update", "params": {
                    "sessionId": "cb-sess-1",
                    "update": {"sessionUpdate": "agent_message_chunk", "content": {"type": "text", "text": "All done"}}
                }})
                send({"jsonrpc": "2.0", "id": pending_prompt_id, "result": {"stopReason": "end_turn"}})
        """
        try Data(script.utf8).write(to: scriptURL)

        let config = AgentDriverConfig(
            kind: .codebuddy,
            executablePath: "/usr/bin/python3",
            workingDirectory: tempDir.path,
            environment: ProcessInfo.processInfo.environment,
            resumeSessionID: nil,
            model: "hy4std",
            effort: "medium",
            askBeforeAct: true,
            systemNotes: ""
        )
        let driver = AcpDriver(config: config, extraArguments: ["-u", scriptURL.path], tuneMode: .configOption)

        var receivedSessionID: String?
        var receivedThought = ""
        var receivedText = ""
        var toolSteps: [ToolStepUpdate] = []
        var receivedAsk: AskCard?
        var turnFinished = false

        let collector = Task {
            for await event in driver.events {
                switch event {
                case .nativeSessionID(let sid):
                    receivedSessionID = sid
                case .thinking(let t, _, _):
                    receivedThought += t
                case .aiText(let t, _, _):
                    receivedText += t
                case .toolStep(let step):
                    toolSteps.append(step)
                case .ask(let card):
                    receivedAsk = card
                    _ = await driver.answer(askID: card.id, reply: AskReply(optionID: "allow"))
                case .turnPhase(let phase, _, _):
                    if phase == .done {
                        turnFinished = true
                        return
                    }
                default:
                    break
                }
            }
        }

        try await driver.start()
        try await driver.send("Run echo hi")

        let deadline = Date().addingTimeInterval(10)
        while !turnFinished && Date() < deadline {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertTrue(turnFinished)

        // Verify live retune updates model and thought_level via session/set_config_option.
        let retuned = await driver.retune(model: "glm-5.4", effort: "low")
        XCTAssertTrue(retuned)

        await driver.close()
        collector.cancel()

        XCTAssertEqual(receivedSessionID, "cb-sess-1")
        XCTAssertEqual(receivedThought, "Checking...")
        XCTAssertEqual(receivedText, "All done")
        XCTAssertEqual(receivedAsk?.title, "Run Run hi")
        XCTAssertEqual(receivedAsk?.detail, "echo hi")

        // Streaming partial JSON update must not produce an outputSummary; completed update must parse object rawOutput.
        let runningSteps = toolSteps.filter { $0.status == .running }
        XCTAssertTrue(runningSteps.allSatisfy { $0.outputSummary == nil })
        let completedStep = toolSteps.last(where: { $0.status == .completed })
        XCTAssertEqual(completedStep?.outputSummary, "Stdout: hi")

        let loggedLines = try String(contentsOf: logURL, encoding: .utf8)
            .split(whereSeparator: \.isNewline)
            .compactMap { try? JSONDecoder().decode(JSONValue.self, from: Data($0.utf8)) }
        let setConfigCalls = loggedLines.filter { $0["method"]?.stringValue == "session/set_config_option" }
        XCTAssertTrue(setConfigCalls.contains { $0["params"]?["configId"]?.stringValue == "model" && $0["params"]?["value"]?.stringValue == "hy4std" })
        XCTAssertTrue(setConfigCalls.contains { $0["params"]?["configId"]?.stringValue == "thought_level" && $0["params"]?["value"]?.stringValue == "medium" })
        XCTAssertTrue(setConfigCalls.contains { $0["params"]?["configId"]?.stringValue == "model" && $0["params"]?["value"]?.stringValue == "glm-5.4" })
        XCTAssertTrue(setConfigCalls.contains { $0["params"]?["configId"]?.stringValue == "thought_level" && $0["params"]?["value"]?.stringValue == "low" })
    }

    @MainActor
    func testSelectProviderSwitchesSynchronouslyToCodeBuddyAndPersistsModelSelection() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("margin-switch-cb-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }

        let store = AgentTranscriptStore(rootDirectory: tempDir.appendingPathComponent("transcripts", isDirectory: true), fileManager: fm)
        let prefsStore = AgentPreferencesStore(fileURL: tempDir.appendingPathComponent("prefs.json"), fileManager: fm)
        let modelCache = AgentModelCacheStore(fileURL: tempDir.appendingPathComponent("models-cache.json"), fileManager: fm)
        modelCache.saveModels([
            AgentModelOption(id: "minimax-m4", name: "MiniMax-M4", efforts: ["low", "medium", "high", "xhigh", "max"]),
            AgentModelOption(id: "glm-5.4", name: "GLM-5.4", efforts: ["low", "high", "max"])
        ], for: .codebuddy)
        modelCache.saveModels([
            AgentModelOption(id: "gpt-6.3-astra", name: "GPT-6.3-Astra", efforts: ["low", "medium", "high"])
        ], for: .codex)

        prefsStore.save(AgentChatPreferences(
            defaultProvider: .codex,
            lastTuneByProvider: ["codex": AgentSavedTune(model: "gpt-6.3-astra", effort: "high")]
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

        coordinator.selectProvider(.codebuddy)
        XCTAssertEqual(coordinator.selectedProvider, .codebuddy)
        XCTAssertEqual(prefsStore.load().defaultProvider, .codebuddy)

        let cbModels = coordinator.models(for: .codebuddy)
        if let firstSpecific = cbModels.first(where: { !$0.id.isEmpty }) {
            let effort = firstSpecific.efforts.contains("high") ? "high" : ""
            coordinator.selectTune(model: firstSpecific.id, effort: effort)
            XCTAssertEqual(coordinator.selectedModel, firstSpecific.id)
            XCTAssertEqual(coordinator.selectedEffort, effort)
            XCTAssertEqual(prefsStore.load().savedTune(for: .codebuddy).model, firstSpecific.id)

            coordinator.selectProvider(.codex)
            XCTAssertEqual(coordinator.selectedProvider, .codex)
            coordinator.selectProvider(.codebuddy)
            XCTAssertEqual(coordinator.selectedProvider, .codebuddy)
            XCTAssertEqual(coordinator.selectedModel, firstSpecific.id)
        }
    }

    private actor FakeBlockingCodeBuddyDriver: AgentDriver {
        nonisolated let kind: AgentProviderKind = .codebuddy
        nonisolated let events: AsyncStream<AgentEvent>
        private let continuation: AsyncStream<AgentEvent>.Continuation
        private(set) var nativeSessionID: String? = "cb-queue-sess"
        private(set) var sentPayloads: [String] = []

        init() {
            var cont: AsyncStream<AgentEvent>.Continuation!
            self.events = AsyncStream { cont = $0 }
            self.continuation = cont
        }

        func start() async throws {
            continuation.yield(.nativeSessionID("cb-queue-sess"))
        }

        func send(_ text: String) async throws {
            sentPayloads.append(text)
            continuation.yield(.turnPhase(phase: .running))
        }

        func finishCurrentTurn() {
            continuation.yield(.aiText("done", append: false, messageKey: sentPayloads.count))
            continuation.yield(.turnPhase(phase: .done))
        }

        func answer(askID: String, reply: AskReply) async -> Bool { false }
        func answerWithFreeText(_ text: String) async -> Bool { false }
        func retune(model: String?, effort: String?) async -> Bool { true }
        func interrupt() async {}
        func close() async { continuation.finish() }
    }

    @MainActor
    func testCodeBuddyQueuesSecondMessageWhileRunning() async throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("margin-cb-queue-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }

        let store = AgentTranscriptStore(rootDirectory: tempDir.appendingPathComponent("transcripts", isDirectory: true), fileManager: fm)
        let prefsStore = AgentPreferencesStore(fileURL: tempDir.appendingPathComponent("prefs.json"), fileManager: fm)
        let modelCache = AgentModelCacheStore(fileURL: tempDir.appendingPathComponent("models-cache.json"), fileManager: fm)
        prefsStore.save(AgentChatPreferences(defaultProvider: .codebuddy))

        let fakeDriver = FakeBlockingCodeBuddyDriver()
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
            limitOrchestrator: AgentLimitOrchestrator(fileURL: tempDir.appendingPathComponent("waits.json"), fileManager: fm),
            driverFactory: { _ in fakeDriver }
        )
        defer { coordinator.shutdownSync() }

        coordinator.selectProvider(.codebuddy)
        coordinator.sendMessage("First turn")

        let runningDeadline = Date().addingTimeInterval(5)
        while coordinator.phase != .running && Date() < runningDeadline {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertEqual(coordinator.phase, .running)

        coordinator.sendMessage("Second queued turn")
        let queueDeadline = Date().addingTimeInterval(5)
        while coordinator.queuedMessages.isEmpty && Date() < queueDeadline {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertEqual(coordinator.queuedMessages, ["Second queued turn"])

        let sentBeforeDone = await fakeDriver.sentPayloads.count
        XCTAssertEqual(sentBeforeDone, 1)

        await fakeDriver.finishCurrentTurn()
        let dispatchDeadline = Date().addingTimeInterval(5)
        while await fakeDriver.sentPayloads.count < 2 && Date() < dispatchDeadline {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        let allSent = await fakeDriver.sentPayloads
        XCTAssertEqual(allSent.count, 2)
        XCTAssertTrue(allSent[1].contains("Second queued turn"))
        XCTAssertTrue(coordinator.queuedMessages.isEmpty)
    }

    // MARK: - GenUI Optimization Pass (Hydration, Trace Grouping, Diff, Persistence, Bento Filtering)

    func testGenUIOpsHydrationMergesTaskAndBlockAndResolvesTitlesAndColors() throws {
        let listID = UUID().uuidString
        let existingTaskID = UUID().uuidString
        let existingBlockID = UUID().uuidString
        let context = MarginPlanContext(
            taskTitlesByID: [existingTaskID: "复盘本周工作"],
            taskColorHexByID: [existingTaskID: "#34C759"],
            blockTaskTitleByID: [existingBlockID: "重构渲染引擎"],
            blockColorHexByID: [existingBlockID: "#AF52DE"],
            listColorHexByID: [listID: "#007AFF"]
        )

        let params: [String: JSONValue] = [
            "summary": .string("今日深度工作规划"),
            "operations": .array([
                .object([
                    "type": .string("createTask"),
                    "ref": .string("t1"),
                    "title": .string("实现 GenUI 优化"),
                    "listId": .string(listID)
                ]),
                .object([
                    "type": .string("createTimeBlock"),
                    "taskRef": .string("t1"),
                    "startDate": .string("2026-12-31T06:00:00Z"),
                    "endDate": .string("2026-12-31T08:00:00Z")
                ]),
                .object([
                    "type": .string("moveTimeBlock"),
                    "id": .string(existingBlockID),
                    "startDate": .string("2026-12-31T09:00:00Z"),
                    "endDate": .string("2026-12-31T10:30:00Z")
                ]),
                .object([
                    "type": .string("setTaskCompleted"),
                    "id": .string(existingTaskID),
                    "isCompleted": .bool(true)
                ])
            ])
        ]
        let card = try XCTUnwrap(MarginActionCardBuilder.build(
            method: "plan.preview",
            params: params,
            result: AgentDispatchResult(AgentServiceResponse()),
            context: context
        ))

        // Paired createTask(ref: "t1") + createTimeBlock(taskRef: "t1") collapses into 1 row.
        XCTAssertEqual(card.entries.count, 3)

        XCTAssertEqual(card.entries[0].title, "实现 GenUI 优化")
        XCTAssertEqual(card.entries[0].colorHex, "#007AFF")
        XCTAssertEqual(card.entries[0].effectiveOpIndices, [0, 1])
        XCTAssertEqual(card.entries[0].durationText, "2h")

        XCTAssertEqual(card.entries[1].title, "重构渲染引擎")
        XCTAssertEqual(card.entries[1].colorHex, "#AF52DE")
        XCTAssertEqual(card.entries[1].effectiveOpIndices, [2])

        XCTAssertTrue(card.entries[2].title.contains("复盘本周工作"))
        XCTAssertFalse(card.entries[2].title.contains("setTaskCompleted"))
        XCTAssertEqual(card.entries[2].colorHex, "#34C759")
        XCTAssertEqual(card.entries[2].effectiveOpIndices, [3])
    }

    @MainActor
    func testGenUICreateInboxTaskAndBentoFutureProbeAndLocalization() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("margin-genui-opt-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }

        let now = Date(timeIntervalSince1970: 1_767_171_600) // 2025-12-31 17:00 UTC
        let db = try LocalDatabase(path: ":memory:")
        let store = try LocalWorkspaceStore(database: db, now: { now })
        let dateProvider = MockDateProvider(now: now)
        let captureStore = SQLiteCaptureStore(database: db, dateProvider: dateProvider)
        let focusStore = FocusStore(store: store, recoverInterruptedOnLaunch: false, scheduler: HistoricalScheduler())
        let operationStore = AgentOperationStore(database: db)
        let service = MarginAgentService(
            localWorkspaceStore: store,
            captureStore: captureStore,
            focusStore: focusStore,
            dateProvider: dateProvider,
            operationStore: operationStore,
            policyProvider: { AgentIntegrationPolicy(enabled: true, accessMode: .readWrite, allowDelete: false, port: 47822) }
        )
        let bridge = MarginToolBridge(
            serviceProvider: { service },
            allowDeleteProvider: { false },
            workspaceDirectory: tempDir
        )

        // One-click "+ Inbox" creation via MarginToolBridge creates a real SQLite task and returns its UUID.
        let createdID = try bridge.createInboxTask(title: "确认三版报价差异")
        let tasks = try store.taskSnapshot()
        XCTAssertEqual(tasks.count, 1)
        XCTAssertEqual(tasks.first?.id, createdID)
        XCTAssertEqual(tasks.first?.title, "确认三版报价差异")

        // All-zero future/day analytics probe is suppressed; empty week renders callout instead of empty bars.
        let emptyDayProbe: JSONValue = .object([
            "period": .string("day"),
            "effectiveSeconds": .double(0),
            "actualFocusSeconds": .double(0),
            "plannedSeconds": .double(0),
            "plannedTaskCount": .int(0),
            "range": .object(["start": .string("2026-01-01T00:00:00Z")])
        ])
        XCTAssertTrue(MarginGenUIBentoBuilder.isAllZeroFutureProbe(data: emptyDayProbe, now: now))

        let nonZeroDay: JSONValue = .object([
            "period": .string("day"),
            "effectiveSeconds": .double(1800),
            "actualFocusSeconds": .double(1800),
            "plannedSeconds": .double(3600),
            "plannedTaskCount": .int(2)
        ])
        XCTAssertFalse(MarginGenUIBentoBuilder.isAllZeroFutureProbe(data: nonZeroDay, now: now))

        let emptyWeek: JSONValue = .object([
            "period": .string("week"),
            "effectiveSeconds": .double(0),
            "actualFocusSeconds": .double(0),
            "plannedSeconds": .double(0),
            "plannedTaskCount": .int(0),
            "trend": .array([
                .object(["label": .string("Mon"), "effectiveSeconds": .double(0), "plannedSeconds": .double(0)])
            ])
        ])
        XCTAssertFalse(MarginGenUIBentoBuilder.isAllZeroFutureProbe(data: emptyWeek, now: now))
        let weekBlocks = try XCTUnwrap(MarginGenUIBentoBuilder.buildAnalyticsBlocks(data: emptyWeek, locale: Locale(identifier: "zh_CN")))
        XCTAssertEqual(weekBlocks.count, 2)
        if case .callout(let emptyCallout) = weekBlocks[1] {
            XCTAssertEqual(emptyCallout.title, Strings.AgentChat.genUIEmptyAnalyticsTitle)
        } else {
            XCTFail("Expected empty analytics callout instead of empty bars, got \(weekBlocks[1])")
        }

        // Weekday localization for Chinese vs English locales.
        XCTAssertEqual(
            MarginGenUIBentoBuilder.localizedTrendLabel("Mon", dateString: nil, period: "week", locale: Locale(identifier: "zh_CN")),
            "周一"
        )
        XCTAssertEqual(
            MarginGenUIBentoBuilder.localizedTrendLabel("Sun", dateString: nil, period: "week", locale: Locale(identifier: "zh-Hans")),
            "周日"
        )
        XCTAssertEqual(
            MarginGenUIBentoBuilder.localizedTrendLabel("Mon", dateString: nil, period: "week", locale: Locale(identifier: "en_US")),
            "Mon"
        )
    }

    @MainActor
    func testGenUIDiffParsingTraceGroupingPlanDedupeAndStatePersistence() throws {
        // 1. Parse native `diff` GenUI widget.
        let md = """
        资料版本差异如下：

        ```margin-ui
        {
          "type": "diff",
          "title": "三版通知变更对照",
          "source": "v1 → v3",
          "items": [
            {"field": "截止时间", "before": "周五 17:00", "after": "周四 12:00", "status": "changed", "source": "5/14 邮件"},
            {"field": "提交格式", "after": "PDF + Excel", "status": "kept"},
            {"field": "盖章要求", "after": "需补充确认是否需要骑缝章", "status": "pending"}
          ]
        }
        ```
        """
        let parsed = AgentMarkdownParser.parse(md)
        XCTAssertEqual(parsed.count, 2)
        guard case .genUI(_, let blocks) = parsed[1],
              case .diff(let diff) = blocks.first else {
            return XCTFail("Expected parsed .diff block")
        }
        XCTAssertEqual(diff.title, "三版通知变更对照")
        XCTAssertEqual(diff.sourceBadge, "v1 → v3")
        XCTAssertEqual(diff.items.count, 3)
        XCTAssertEqual(diff.items[0].status, .changed)
        XCTAssertEqual(diff.items[0].before, "周五 17:00")
        XCTAssertEqual(diff.items[0].after, "周四 12:00")
        XCTAssertEqual(diff.items[0].source, "5/14 邮件")
        XCTAssertEqual(diff.items[1].status, .kept)
        XCTAssertEqual(diff.items[2].status, .pending)

        // 2. Display stream projection collapses interleaved thinking & tools per turn into ONE traceGroup.
        let now = Date()
        let rawItems: [ChatMessageItem] = [
            .user("帮我排一下明天日程", at: now),
            .thinking("先看空闲时段", key: 1, provider: .claude, at: now),
            .tools(firstLabel: "analytics.report", provider: .claude, at: now),
            .thinking("准备预览计划", key: 2, provider: .claude, at: now),
            .tools(firstLabel: "plan.preview", provider: .claude, at: now),
            .assistant("已经帮你排好啦", key: 3, provider: .claude, at: now)
        ]
        let projected = AgentDisplayStreamBuilder.project(rawItems, isTurnBusy: false)
        XCTAssertEqual(projected.count, 3)
        if case .single(let u) = projected[0] {
            XCTAssertEqual(u.kind, .user)
        } else { XCTFail("Expected user header first") }
        if case .traceGroup(_, let trace, let isLive) = projected[1] {
            XCTAssertEqual(trace.count, 4)
            XCTAssertFalse(isLive)
        } else { XCTFail("Expected single consolidated traceGroup") }
        if case .single(let a) = projected[2] {
            XCTAssertEqual(a.kind, .assistant)
        } else { XCTFail("Expected assistant message last") }

        let liveProjected = AgentDisplayStreamBuilder.project(Array(rawItems.prefix(5)), isTurnBusy: true)
        if case .traceGroup(_, let trace, let isLive) = liveProjected[1] {
            XCTAssertEqual(trace.count, 4)
            XCTAssertTrue(isLive)
        } else { XCTFail("Expected live traceGroup while busy") }

        // 3. Coordinator planPreview deduplication, auto-dismiss on plan.apply, and genUIState persistence.
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("margin-genui-coord-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }

        let txStore = AgentTranscriptStore(rootDirectory: tempDir.appendingPathComponent("tx", isDirectory: true), fileManager: fm)
        let bridge = MarginToolBridge(
            serviceProvider: { nil },
            allowDeleteProvider: { false },
            workspaceDirectory: tempDir.appendingPathComponent("ws", isDirectory: true)
        )
        let coordinator = AgentChatCoordinator(
            toolBridge: bridge,
            store: txStore,
            preferencesStore: AgentPreferencesStore(fileURL: tempDir.appendingPathComponent("prefs.json"), fileManager: fm),
            modelCacheStore: AgentModelCacheStore(fileURL: tempDir.appendingPathComponent("models.json"), fileManager: fm),
            limitOrchestrator: AgentLimitOrchestrator(fileURL: tempDir.appendingPathComponent("waits.json"), fileManager: fm)
        )
        defer { coordinator.shutdownSync() }

        let probePreview = MarginActionCardData(
            kind: .planPreview,
            state: .pending,
            title: "test",
            method: "plan.preview",
            entries: [MarginActionEntry(badge: "Task", title: "probe", opIndex: 0)],
            rawPlanParamsJSON: "{}"
        )
        let realPreview = MarginActionCardData(
            kind: .planPreview,
            state: .pending,
            title: "明日深度工作排程",
            method: "plan.preview",
            entries: [MarginActionEntry(badge: "Block", title: "深度工作", opIndex: 0, opIndices: [0, 1])],
            rawPlanParamsJSON: "{}"
        )
        bridge.onActionIntercepted?(probePreview)
        bridge.onActionIntercepted?(realPreview)

        // Second plan.preview in the same turn replaces the probe card in place.
        let previewItems = coordinator.items.filter { $0.marginActionCard?.kind == .planPreview }
        XCTAssertEqual(previewItems.count, 1)
        XCTAssertEqual(previewItems.first?.marginActionCard?.title, "明日深度工作排程")

        // Applying a plan auto-dismisses the earlier pending preview card.
        let appliedCard = MarginActionCardData(
            kind: .writeResult,
            state: .applied,
            title: "明日深度工作排程",
            method: "plan.apply",
            entries: [MarginActionEntry(badge: "Block", title: "深度工作")],
            operationID: UUID().uuidString
        )
        bridge.onActionIntercepted?(appliedCard)
        XCTAssertEqual(
            coordinator.items.first(where: { $0.marginActionCard?.kind == .planPreview })?.marginActionCard?.state,
            .dismissed
        )

        // Persisted GenUI interaction state round-trips through AgentTranscriptStore.
        let targetID = try XCTUnwrap(coordinator.items.first?.id)
        let state = AgentGenUIInteractionState(
            chosenOptionByBlockID: ["options-0": "opt-0-0"],
            checkedTaskIDsByBlockID: ["tasks-0": ["tk-0-0"]],
            createdTaskIDsByRowID: ["tk-0-1": UUID().uuidString],
            appliedTimelineBlockIDs: ["timeline-0"]
        )
        coordinator.updateGenUIState(itemID: targetID, state: state)
        txStore.flush()
        let reloaded = txStore.loadItems(conversationID: coordinator.activeConversationID)
        XCTAssertEqual(reloaded.first(where: { $0.id == targetID })?.genUIState, state)
    }

    // MARK: - /summary Built-in Slash Command

    func testSummarySlashCommandMatchingAndLeadingParser() {
        let summaryItem = AgentSlashCommandItem.builtins.first { $0.name == "summary" }
        XCTAssertNotNil(summaryItem)
        XCTAssertEqual(summaryItem?.isBuiltin, true)
        XCTAssertEqual(summaryItem?.acceptsArguments, true)

        XCTAssertEqual(AgentSlashMatcher.match(query: "sum", skills: []).first?.name, "summary")
        XCTAssertEqual(AgentSlashMatcher.match(query: "qa", skills: []).first?.name, "summary")
        XCTAssertEqual(AgentSlashMatcher.match(query: "note", skills: []).first?.name, "summary")

        let directNoArgs = AgentSlashMatcher.parseLeadingBuiltin(from: "/summary")
        XCTAssertEqual(directNoArgs?.command.name, "summary")
        XCTAssertEqual(directNoArgs?.arguments, "")

        let directWithArgs = AgentSlashMatcher.parseLeadingBuiltin(from: "/summary 存到「物理复习」任务")
        XCTAssertEqual(directWithArgs?.command.name, "summary")
        XCTAssertEqual(directWithArgs?.arguments, "存到「物理复习」任务")

        let multilineArgs = AgentSlashMatcher.parseLeadingBuiltin(from: "/SUMMARY\n只总结后半段")
        XCTAssertEqual(multilineArgs?.command.name, "summary")
        XCTAssertEqual(multilineArgs?.arguments, "只总结后半段")

        let aliasParsed = AgentSlashMatcher.parseLeadingBuiltin(from: "/qa 精简结论")
        XCTAssertEqual(aliasParsed?.command.name, "summary")
        XCTAssertEqual(aliasParsed?.arguments, "精简结论")

        // A discovered local skill named `qa` takes precedence over the `/summary` alias,
        // while `/summary` itself always resolves to the built-in command.
        let customQASkill = [AgentSlashCommandItem(name: "qa", description: "Custom QA skill", isBuiltin: false)]
        XCTAssertNil(AgentSlashMatcher.parseLeadingBuiltin(from: "/qa run checks", skills: customQASkill))
        XCTAssertEqual(AgentSlashMatcher.parseLeadingBuiltin(from: "/summary 任务A", skills: customQASkill)?.command.name, "summary")

        // Non-parameterized built-ins only match when no extra arguments are attached.
        XCTAssertEqual(AgentSlashMatcher.parseLeadingBuiltin(from: "/clear")?.command.name, "clear")
        XCTAssertNil(AgentSlashMatcher.parseLeadingBuiltin(from: "/clear my desk"))
        XCTAssertEqual(AgentSlashMatcher.parseLeadingBuiltin(from: "/undo")?.command.name, "undo")
        XCTAssertNil(AgentSlashMatcher.parseLeadingBuiltin(from: "/undo something"))
        XCTAssertNil(AgentSlashMatcher.parseLeadingBuiltin(from: "hello /summary"))
    }

    func testSummaryQAPromptRulesAndExtraInstruction() {
        let basePrompt = AgentChatCoordinator.buildSummaryQAPrompt(userInstruction: "")
        XCTAssertTrue(basePrompt.contains("Q:"))
        XCTAssertTrue(basePrompt.contains("A:"))
        XCTAssertTrue(basePrompt.contains("NEVER copy-paste"))
        XCTAssertTrue(basePrompt.contains("PREVIEW ONLY — DO NOT WRITE YET"))
        XCTAssertTrue(basePrompt.contains("note_preview"))
        XCTAssertTrue(basePrompt.contains("existing notes are preserved"))
        XCTAssertFalse(basePrompt.contains("User extra instruction"))

        let entity = AgentMentionEntity(kind: .task, id: UUID(), title: "周报任务", hasNotes: true)
        let targetedPrompt = AgentChatCoordinator.buildSummaryQAPrompt(
            userInstruction: "存到周报任务，重点记录决策",
            attachedEntities: [entity]
        )
        XCTAssertTrue(targetedPrompt.contains(entity.id.uuidString))
        XCTAssertTrue(targetedPrompt.contains("User extra instruction / target preference: 存到周报任务，重点记录决策"))
    }

    @MainActor
    func testSummaryCommandEmptyGuardChipAndDirectDispatch() async throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("margin-summary-cmd-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }

        let store = AgentTranscriptStore(rootDirectory: tempDir.appendingPathComponent("transcripts", isDirectory: true), fileManager: fm)
        let prefsStore = AgentPreferencesStore(fileURL: tempDir.appendingPathComponent("prefs.json"), fileManager: fm)
        let modelCache = AgentModelCacheStore(fileURL: tempDir.appendingPathComponent("models-cache.json"), fileManager: fm)
        prefsStore.save(AgentChatPreferences(defaultProvider: .codebuddy))

        let fakeDriver = FakeBlockingCodeBuddyDriver()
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
            limitOrchestrator: AgentLimitOrchestrator(fileURL: tempDir.appendingPathComponent("waits.json"), fileManager: fm),
            driverFactory: { _ in fakeDriver }
        )
        defer { coordinator.shutdownSync() }

        coordinator.selectProvider(.codebuddy)

        // 1. Empty conversation shows a helpful note without starting a turn.
        coordinator.sendMessage("", slashSelection: .builtin("summary"))
        XCTAssertEqual(coordinator.items.last?.kind, .note)
        XCTAssertEqual(coordinator.items.last?.text, Strings.AgentChat.slashSummaryEmpty)
        let sentWhileEmpty = await fakeDriver.sentPayloads.count
        XCTAssertEqual(sentWhileEmpty, 0)

        // 2. Start a normal conversation turn, then queue `/summary` via chip while running.
        coordinator.sendMessage("请帮我梳理一下分布式锁的关键坑点")
        let runningDeadline = Date().addingTimeInterval(5)
        while coordinator.phase != .running && Date() < runningDeadline {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertEqual(coordinator.phase, .running)

        coordinator.sendMessage("保存到「系统设计」任务", slashSelection: .builtin("summary"))
        let queueDeadline = Date().addingTimeInterval(5)
        while coordinator.queuedMessages.isEmpty && Date() < queueDeadline {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertEqual(coordinator.queuedDisplayLabel(at: 0), "/summary 保存到「系统设计」任务")
        XCTAssertEqual(coordinator.items.last(where: { $0.kind == .user })?.text, "/summary 保存到「系统设计」任务")
        XCTAssertEqual(coordinator.inputHistory.last, "/summary 保存到「系统设计」任务")

        await fakeDriver.finishCurrentTurn()
        let secondTurnDeadline = Date().addingTimeInterval(5)
        while await fakeDriver.sentPayloads.count < 2 && Date() < secondTurnDeadline {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        let sentAfterChip = await fakeDriver.sentPayloads
        XCTAssertEqual(sentAfterChip.count, 2)
        XCTAssertTrue(sentAfterChip[1].contains("PREVIEW ONLY — DO NOT WRITE YET"))
        XCTAssertTrue(sentAfterChip[1].contains("保存到「系统设计」任务"))
        XCTAssertFalse(sentAfterChip[1].contains("$summary"))

        await fakeDriver.finishCurrentTurn()
        let doneDeadline = Date().addingTimeInterval(5)
        while coordinator.phase != .done && Date() < doneDeadline {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertEqual(coordinator.phase, .done)

        // 3. Typing `/summary ...` directly dispatches the exact same preview workflow.
        coordinator.sendMessage("/summary 只保留最核心的3条")
        let thirdTurnDeadline = Date().addingTimeInterval(5)
        while await fakeDriver.sentPayloads.count < 3 && Date() < thirdTurnDeadline {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        let allSent = await fakeDriver.sentPayloads
        XCTAssertEqual(allSent.count, 3)
        XCTAssertTrue(allSent[2].contains("PREVIEW ONLY — DO NOT WRITE YET"))
        XCTAssertTrue(allSent[2].contains("只保留最核心的3条"))
        XCTAssertEqual(coordinator.items.last(where: { $0.kind == .user })?.text, "/summary 只保留最核心的3条")
    }

    // MARK: - SwiftUI Layout Loop & Sizing Regression

    @MainActor
    func testAgentChatPanelHostingSizingOptionsAndMultiTurnLayoutSettlesWithoutCPUSpin() throws {
        _ = NSApplication.shared
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("margin-layout-settle-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }

        let store = AgentTranscriptStore(rootDirectory: tempDir.appendingPathComponent("transcripts", isDirectory: true), fileManager: fm)
        let prefsStore = AgentPreferencesStore(fileURL: tempDir.appendingPathComponent("prefs.json"), fileManager: fm)
        let modelCache = AgentModelCacheStore(fileURL: tempDir.appendingPathComponent("models-cache.json"), fileManager: fm)
        let bridge = MarginToolBridge(
            serviceProvider: { nil },
            allowDeleteProvider: { false },
            workspaceDirectory: tempDir.appendingPathComponent("workspace", isDirectory: true)
        )

        let convID = UUID().uuidString
        let now = Date(timeIntervalSince1970: 1_798_823_500)
        store.saveConversations([
            AgentConversationMeta(
                id: convID,
                title: "Layout Settle Stress",
                provider: .codebuddy,
                model: "",
                effort: "",
                nativeSessionID: nil,
                updatedAt: now,
                isPinned: false,
                lastPreview: "Stress conversation"
            )
        ])

        var seeded: [ChatMessageItem] = []
        for turn in 0..<10 {
            let t = now.addingTimeInterval(Double(turn * 30))
            seeded.append(.user("第 \(turn + 1) 轮：请帮我梳理任务优先级并给出详细列表。", at: t))
            seeded.append(.thinking("分析第 \(turn + 1) 轮上下文与日程安排...", key: turn * 10 + 1, provider: .codebuddy, at: t.addingTimeInterval(1)))
            seeded.append(.tools(firstLabel: "tasks.list", provider: .codebuddy, at: t.addingTimeInterval(2)))
            seeded.append(.tools(firstLabel: "analytics.report", provider: .codebuddy, at: t.addingTimeInterval(3)))
            if turn == 0 {
                let metricsBlocks = AgentGenUIParser.parseBlocks(from: """
                {"type":"metrics","items":[
                  {"label":"实际专注","value":"2h","ringProgress":0.7,"ringLabel":"70%","tone":"green"},
                  {"label":"计划投入","value":"3h","tone":"accent"},
                  {"label":"达成率","value":"70%","badge":"周","tone":"amber"}
                ]}
                """)
                seeded.append(.genUI(metricsBlocks, provider: .codebuddy, at: t.addingTimeInterval(4)))
            }
            let md = """
            ### 第 \(turn + 1) 轮结论

            - **优先级 A**：先推进核心架构与回归验证，确保主线程不阻塞。
            - **优先级 B**：复查列表与表格排版，验证长文本自动换行。
            - [x] 已验证子进程状态正常
            - [ ] 待完成最终回归检查

            1. **接入层**：管理本地 CLI 进程与流式事件。
            2. **渲染层**：避免 `LazyVStack` 与 `SelectionOverlay` 互相触发重排。

            | 模块 | 状态 | 备注 |
            | --- | --- | --- |
            | Panel | 稳定 | `sizingOptions = []` |
            | Markdown | 可选中 | 列表使用 top 对齐 |

            ```swift
            let settled = true
            print("turn \\(turn)")
            ```

            ```margin-ui
            {
              "type": "options",
              "title": "排期方案对比",
              "options": [
                {"id": "a", "title": "方案 A", "badge": "推荐", "recommended": true, "bullets": [{"icon": "clock", "text": "上午集中推进核心事项"}], "button": "采用 A", "prompt": "采用 A"},
                {"id": "b", "title": "方案 B", "bullets": [{"icon": "moon", "text": "下午再处理"}], "button": "采用 B", "prompt": "采用 B"}
              ]
            }
            ```
            """
            seeded.append(.assistant(md, key: turn * 10 + 5, provider: .codebuddy, at: t.addingTimeInterval(5)))
        }
        store.saveItems(seeded, conversationID: convID)
        store.saveDraft(AgentDraftPayload(text: "/", attachments: []), conversationID: convID)
        store.flush()

        let coordinator = AgentChatCoordinator(
            toolBridge: bridge,
            store: store,
            preferencesStore: prefsStore,
            modelCacheStore: modelCache,
            limitOrchestrator: AgentLimitOrchestrator(fileURL: tempDir.appendingPathComponent("waits.json"), fileManager: fm)
        )
        defer { coordinator.shutdownSync() }

        let panelVC = AgentChatPanelViewController(
            coordinator: coordinator,
            initiallyExpanded: true
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 920, height: 680),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = panelVC
        defer {
            window.contentViewController = nil
            window.orderOut(nil)
        }

        XCTAssertTrue(panelVC.isHostingViewMounted)
        XCTAssertEqual(panelVC.hostingSizingOptions, [])

        // Trigger initial layout, narrow/wide resizes, and history sidebar toggle.
        window.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        window.setContentSize(NSSize(width: 680, height: 520))
        window.layoutIfNeeded()
        panelVC.toggleHistorySidebar()
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        panelVC.setHistorySidebarOpen(false)
        window.setContentSize(NSSize(width: 960, height: 720))
        window.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))

        // Post-settle idle window: main thread must not spin in a SwiftUI layout loop.
        let cpuBeforeNs = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        let cpuElapsedMs = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - cpuBeforeNs) / 1_000_000.0
        XCTAssertLessThan(
            cpuElapsedMs,
            100.0,
            "AgentChat main thread should settle cleanly after layout instead of spinning (used \(cpuElapsedMs)ms CPU in 250ms wall time)"
        )

        // Verify Equatable short-circuiting for Markdown & Trace rows ignores closure identity
        // while invalidating on theme version, text, busy state, or GenUI interaction state changes.
        let theme = AgentChatThemeState(isDark: true, appearance: .liquidGlass, glassOpacity: 35)
        let v1 = theme.version
        let v2 = AgentChatThemeVersion(isDark: false, appearance: .liquidGlass, glassOpacity: 35)
        let handlerA = AgentGenUIActionHandler(isBusy: false, persistedState: .init(), onStateChange: { _ in }, onSendPrompt: { _ in }, onOpenAnalytics: { _ in }, onRevealTask: { _ in })
        let handlerB = AgentGenUIActionHandler(isBusy: false, persistedState: .init(), onStateChange: { _ in }, onSendPrompt: { _ in }, onOpenAnalytics: { _ in }, onRevealTask: { _ in })
        let handlerBusy = AgentGenUIActionHandler(isBusy: true, persistedState: .init(), onStateChange: { _ in }, onSendPrompt: { _ in }, onOpenAnalytics: { _ in }, onRevealTask: { _ in })

        XCTAssertEqual(
            AgentMarkdownView(text: "hello", theme: theme, themeVersion: v1, genUIHandler: handlerA),
            AgentMarkdownView(text: "hello", theme: theme, themeVersion: v1, genUIHandler: handlerB)
        )
        XCTAssertNotEqual(
            AgentMarkdownView(text: "hello", theme: theme, themeVersion: v1, genUIHandler: handlerA),
            AgentMarkdownView(text: "hello", theme: theme, themeVersion: v2, genUIHandler: handlerA)
        )
        XCTAssertNotEqual(
            AgentMarkdownView(text: "hello", theme: theme, themeVersion: v1, genUIHandler: handlerA),
            AgentMarkdownView(text: "hello", theme: theme, themeVersion: v1, genUIHandler: handlerBusy)
        )
        XCTAssertNotEqual(
            AgentMarkdownView(text: "hello", theme: theme, genUIHandler: handlerA),
            AgentMarkdownView(text: "hello", theme: theme, genUIHandler: handlerB)
        )

        let traceItems = Array(seeded.prefix(3))
        XCTAssertEqual(
            AgentTurnTraceCardView(items: traceItems, isLive: false, theme: theme, themeVersion: v1),
            AgentTurnTraceCardView(items: traceItems, isLive: false, theme: theme, themeVersion: v1)
        )
        XCTAssertNotEqual(
            AgentTurnTraceCardView(items: traceItems, isLive: false, theme: theme, themeVersion: v1),
            AgentTurnTraceCardView(items: traceItems, isLive: true, theme: theme, themeVersion: v1)
        )
        XCTAssertNotEqual(
            AgentTurnTraceCardView(items: traceItems, isLive: false, theme: theme, themeVersion: v1),
            AgentTurnTraceCardView(items: traceItems, isLive: false, theme: theme, themeVersion: v2)
        )
    }

    // MARK: - Runtime Reliability Regressions (Process Group, Scanning, Ask IDs, Limits, Boot, Bridge)

    func testPosixLineProcessReleasedAfterTerminateStillClosesStdinAndSigkillsIgnoredSigterm() async throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("margin-proc-term-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let readyURL = tempDir.appendingPathComponent("ready")
        let eofURL = tempDir.appendingPathComponent("stdin-eof")
        let script = """
        import os, signal, sys, time
        signal.signal(signal.SIGTERM, signal.SIG_IGN)
        with open(\(String(reflecting: readyURL.path)), "w") as f:
            f.write(str(os.getpid()))
        sys.stdin.read()
        with open(\(String(reflecting: eofURL.path)), "w") as f:
            f.write("eof")
        time.sleep(60)
        """

        let childPid: Int32
        do {
            var proc: PosixLineProcess? = try PosixLineProcess(
                executablePath: "/usr/bin/python3",
                arguments: ["-u", "-c", script],
                workingDirectory: tempDir.path,
                environment: ["PATH": "/usr/bin:/bin"],
                onJSON: { _ in }
            )
            childPid = proc!.pid

            let readyDeadline = Date().addingTimeInterval(3.0)
            while !fm.fileExists(atPath: readyURL.path) && Date() < readyDeadline {
                try await Task.sleep(nanoseconds: 20_000_000)
            }
            XCTAssertTrue(fm.fileExists(atPath: readyURL.path), "Child should have installed SIGTERM ignore handler")

            // Terminate and IMMEDIATELY drop the last strong reference to PosixLineProcess.
            proc?.terminate(graceSeconds: 0.25)
            proc = nil
        }

        // 1. Stdin must still have been closed after release so child sees EOF.
        let eofDeadline = Date().addingTimeInterval(2.0)
        while !fm.fileExists(atPath: eofURL.path) && Date() < eofDeadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertTrue(fm.fileExists(atPath: eofURL.path), "closeStdin() must run even when PosixLineProcess is released immediately")

        // 2. Process ignoring SIGTERM must still be SIGKILLed and reaped after grace period.
        let killDeadline = Date().addingTimeInterval(3.0)
        var gone = false
        while Date() < killDeadline {
            if Darwin.kill(childPid, 0) != 0 && errno == ESRCH {
                gone = true
                break
            }
            try await Task.sleep(nanoseconds: 30_000_000)
        }
        XCTAssertTrue(gone, "Process ignoring SIGTERM should be SIGKILLed and reaped even after PosixLineProcess deinit")
    }

    func testPosixLineProcessLargeAndOversizedStdoutLinesRecoverCleanly() async throws {
        // 1. Pure O(N) LineBufferSplitter test with a 2 MB single line and oversized recovery.
        var splitter = LineBufferSplitter(maxLineBytes: 4096)
        var lines: [Data] = []
        var droppedCounts: [Int] = []
        let payload = Data("{\"a\":1}\n".utf8)
            + Data(repeating: UInt8(ascii: "x"), count: 12_000) + Data([0x0A])
            + Data("{\"b\":2}\n".utf8)
        payload.withUnsafeBytes { raw in
            let buf = raw.bindMemory(to: UInt8.self)
            var offset = 0
            while offset < buf.count {
                let end = min(buf.count, offset + 1024)
                let slice = UnsafeBufferPointer(start: buf.baseAddress!.advanced(by: offset), count: end - offset)
                splitter.feed(slice, onLine: { lines.append($0) }, onOversizedDropped: { droppedCounts.append($0) })
                offset = end
            }
        }
        splitter.finish(onLine: { lines.append($0) }, onOversizedDropped: { droppedCounts.append($0) })
        XCTAssertEqual(lines.map { String(decoding: $0, as: UTF8.self) }, ["{\"a\":1}", "{\"b\":2}"])
        XCTAssertEqual(droppedCounts, [12_000])

        // 2. End-to-end PosixLineProcess test with oversized line + recovery at next newline.
        let script = """
        import json, sys
        sys.stdout.write(json.dumps({"seq": 1}) + "\\n")
        sys.stdout.write("A" * 40000 + "\\n")
        sys.stdout.write(json.dumps({"seq": 2}) + "\\n")
        sys.stdout.flush()
        """
        final class Collector: @unchecked Sendable {
            private let lock = NSLock()
            var jsons: [JSONValue] = []
            var nonJSONs: [String] = []
            var exited = false
            func addJSON(_ v: JSONValue) { lock.withLock { jsons.append(v) } }
            func addNonJSON(_ s: String) { lock.withLock { nonJSONs.append(s) } }
            func markExited() { lock.withLock { exited = true } }
            func snapshot() -> ([JSONValue], [String], Bool) { lock.withLock { (jsons, nonJSONs, exited) } }
        }
        let collector = Collector()
        let started = Date()
        let proc = try PosixLineProcess(
            executablePath: "/usr/bin/python3",
            arguments: ["-u", "-c", script],
            workingDirectory: "/tmp",
            environment: ["PATH": "/usr/bin:/bin"],
            maxLineBytes: 8192,
            onJSON: { collector.addJSON($0) },
            onNonJSON: { collector.addNonJSON($0) },
            onExit: { _ in collector.markExited() }
        )
        _ = proc

        let deadline = Date().addingTimeInterval(5.0)
        while !collector.snapshot().2 && Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let elapsed = Date().timeIntervalSince(started)
        let (jsons, nonJSONs, exited) = collector.snapshot()
        XCTAssertTrue(exited)
        XCTAssertLessThan(elapsed, 3.0)
        XCTAssertEqual(jsons.compactMap { $0["seq"]?.intValue }, [1, 2])
        XCTAssertEqual(nonJSONs.count, 1)
        XCTAssertTrue(nonJSONs.first?.contains("dropped oversized stdout line: 40000 bytes") == true)
    }

    func testAskIDsAreUniqueAcrossRestartsCollisionsDoNotLeakContinuationsAndOptionsDeduplicate() async throws {
        // 1. Verify option/question ID deduplication across all three driver parsers.
        let claudeQuestions = ClaudeDriver.parseAskUserQuestions([
            .object([
                "id": .string("same"),
                "question": .string("Q1"),
                "options": .array([
                    .object(["label": .string("Yes")]),
                    .object(["label": .string("Yes")]),
                    .object(["label": .string("")])
                ])
            ]),
            .object([
                "id": .string("same"),
                "question": .string("Q2"),
                "options": .array([.object(["label": .string("")])])
            ])
        ])
        XCTAssertEqual(Set(claudeQuestions.map(\.id)).count, 2)
        XCTAssertEqual(Set(claudeQuestions[0].options.map(\.id)).count, 3)

        let codexParsed = CodexDriver.parseUserInputQuestions([
            .object(["id": .string("dup"), "question": .string("A"), "options": .array([.object(["label": .string("X")]), .object(["label": .string("X")])])]),
            .object(["id": .string("dup"), "question": .string("B"), "options": .array([])])
        ])
        XCTAssertEqual(Set(codexParsed.questions.map(\.id)).count, 2)
        XCTAssertEqual(Set(codexParsed.questions[0].options.map(\.id)).count, 2)

        let acpParsed = AcpDriver.parsePermissionOptions([
            .object(["optionId": .string("allow"), "name": .string("Allow")]),
            .object(["optionId": .string("allow"), "name": .string("Allow 2")]),
            .object(["optionId": .string(""), "name": .string("Blank")])
        ])
        XCTAssertEqual(Set(acpParsed.options.map(\.id)).count, 3)
        XCTAssertEqual(acpParsed.optionIDToWireID[acpParsed.options[1].id], "allow")

        // 2. Verify two AcpDriver restarts produce distinct AskCard IDs for identical request ID 1,
        // and colliding request IDs within one session resume the prior continuation cleanly.
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("margin-acp-ask-uniq-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let scriptURL = tempDir.appendingPathComponent("mock-acp-asks.py")
        let script = """
        import json, sys
        def send(obj):
            sys.stdout.write(json.dumps(obj) + "\\n")
            sys.stdout.flush()

        prompt_id = None
        responses_seen = 0
        for raw in sys.stdin:
            raw = raw.strip()
            if not raw: continue
            msg = json.loads(raw)
            method = msg.get("method")
            req_id = msg.get("id")
            if method == "initialize":
                send({"jsonrpc": "2.0", "id": req_id, "result": {"protocolVersion": 1, "agentCapabilities": {}}})
            elif method == "session/new":
                send({"jsonrpc": "2.0", "id": req_id, "result": {"sessionId": "s1"}})
            elif method == "session/prompt":
                prompt_id = req_id
                # Emit two colliding requests with identical id=1 to prove no CheckedContinuation leak.
                for idx in (1, 2):
                    send({"jsonrpc": "2.0", "id": 1, "method": "session/request_permission", "params": {
                        "sessionId": "s1",
                        "options": [{"optionId": "allow", "name": "Allow", "kind": "allow_once"}],
                        "toolCall": {"title": f"Step {idx}"}
                    }})
            elif req_id == 1 and ("result" in msg or "error" in msg):
                responses_seen += 1
                if responses_seen >= 2 and prompt_id is not None:
                    send({"jsonrpc": "2.0", "id": prompt_id, "result": {"stopReason": "end_turn"}})
        """
        try Data(script.utf8).write(to: scriptURL)

        func runSessionAndCollectAskIDs() async throws -> [String] {
            let config = AgentDriverConfig(
                kind: .codebuddy,
                executablePath: "/usr/bin/python3",
                workingDirectory: tempDir.path,
                environment: ProcessInfo.processInfo.environment,
                resumeSessionID: nil,
                model: nil,
                effort: nil,
                askBeforeAct: true,
                systemNotes: ""
            )
            let driver = AcpDriver(config: config, extraArguments: ["-u", scriptURL.path], tuneMode: .configOption)
            var askIDs: [String] = []
            var done = false
            let reader = Task {
                for await ev in driver.events {
                    switch ev {
                    case .ask(let card):
                        askIDs.append(card.id)
                        if askIDs.count == 2 {
                            _ = await driver.answer(askID: card.id, reply: AskReply(optionID: "allow"))
                        }
                    case .turnPhase(let p, _, _):
                        if p == .done { done = true; return }
                    default:
                        break
                    }
                }
            }
            try await driver.start()
            try await driver.send("go")
            let deadline = Date().addingTimeInterval(5.0)
            while !done && Date() < deadline {
                try await Task.sleep(nanoseconds: 25_000_000)
            }
            XCTAssertTrue(done, "Colliding ask continuations should both resolve so prompt finishes cleanly")
            await driver.close()
            reader.cancel()
            return askIDs
        }

        let firstRunIDs = try await runSessionAndCollectAskIDs()
        let secondRunIDs = try await runSessionAndCollectAskIDs()
        XCTAssertEqual(firstRunIDs.count, 2)
        XCTAssertEqual(secondRunIDs.count, 2)
        XCTAssertNotEqual(firstRunIDs.first, secondRunIDs.first, "Driver restarts must produce distinct ask card IDs")
    }

    private actor FakeRuntimeEdgeDriver: AgentDriver {
        nonisolated let kind: AgentProviderKind
        nonisolated let events: AsyncStream<AgentEvent>
        private let buffer = CoalescingAgentEventBuffer()
        private(set) var nativeSessionID: String? = "edge-sess"
        private(set) var sentPayloads: [String] = []
        private(set) var closeCount = 0
        private(set) var didBeginStart = false
        private let startDelayNanos: UInt64

        init(kind: AgentProviderKind = .codebuddy, startDelayNanos: UInt64 = 0) {
            self.kind = kind
            self.startDelayNanos = startDelayNanos
            self.events = buffer.stream
        }

        func start() async throws {
            didBeginStart = true
            if startDelayNanos > 0 {
                try await Task.sleep(nanoseconds: startDelayNanos)
            }
            buffer.yield(.nativeSessionID("edge-sess"))
        }

        func send(_ text: String) async throws {
            sentPayloads.append(text)
            buffer.yield(.turnPhase(phase: .running))
        }

        func emit(_ event: AgentEvent) {
            buffer.yield(event)
        }

        func answer(askID: String, reply: AskReply) async -> Bool {
            buffer.yield(.askResolved(id: askID))
            return true
        }
        func answerWithFreeText(_ text: String) async -> Bool { false }
        func retune(model: String?, effort: String?) async -> Bool { true }
        func interrupt() async {}
        func close() async {
            closeCount += 1
            buffer.finish()
        }
    }

    @MainActor
    func testStaleRunningToolStepsFinalizeOnTurnEndAndTranscriptReloadAndTurnStartedAtPersistsDuringAsking() async throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("margin-tools-finalize-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }

        let store = AgentTranscriptStore(rootDirectory: tempDir.appendingPathComponent("tx", isDirectory: true), fileManager: fm)
        let convID = "conv-stale-tools"
        let runningStep = ChatToolStep(id: "s-disk", title: "Run tests", status: .running, finishedAt: nil)
        store.saveItems([.tools(firstStep: runningStep, provider: .codex)], conversationID: convID)
        let reloaded = store.loadItems(conversationID: convID)
        XCTAssertEqual(reloaded.count, 1)
        XCTAssertEqual(reloaded[0].toolSteps.first?.status, .completed)
        XCTAssertNotNil(reloaded[0].toolSteps.first?.finishedAt)

        // Live coordinator: running tool steps finalize on .done and .error, duplicate ask IDs stay unique,
        // and turnStartedAt stays non-nil while phase == .asking.
        let fakeDriver = FakeRuntimeEdgeDriver(kind: .codex)
        let bridge = MarginToolBridge(
            serviceProvider: { nil },
            allowDeleteProvider: { false },
            workspaceDirectory: tempDir.appendingPathComponent("ws", isDirectory: true)
        )
        let prefsStore = AgentPreferencesStore(fileURL: tempDir.appendingPathComponent("prefs.json"), fileManager: fm)
        prefsStore.save(AgentChatPreferences(defaultProvider: .codex))
        let coordinator = AgentChatCoordinator(
            toolBridge: bridge,
            store: store,
            preferencesStore: prefsStore,
            modelCacheStore: AgentModelCacheStore(fileURL: tempDir.appendingPathComponent("models.json"), fileManager: fm),
            limitOrchestrator: AgentLimitOrchestrator(fileURL: tempDir.appendingPathComponent("waits.json"), fileManager: fm),
            driverFactory: { _ in fakeDriver }
        )
        defer { coordinator.shutdownSync() }

        coordinator.selectProvider(.codex)
        coordinator.sendMessage("check schedule")
        let runDeadline = Date().addingTimeInterval(3.0)
        while coordinator.phase != .running && Date() < runDeadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        await fakeDriver.emit(.toolStep(ToolStepUpdate(id: "t-live", title: "List tasks", status: .running)))
        await fakeDriver.emit(.ask(AskCard(id: "dup-ask", kind: .permission, title: "Allow 1")))
        await fakeDriver.emit(.ask(AskCard(id: "dup-ask", kind: .permission, title: "Allow 2")))
        let askDeadline = Date().addingTimeInterval(3.0)
        while (coordinator.phase != .asking || coordinator.items.filter({ $0.kind == .ask }).count < 2) && Date() < askDeadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertEqual(coordinator.phase, .asking)
        XCTAssertNotNil(coordinator.turnStartedAt, "turnStartedAt must remain non-nil while awaiting user ask reply")
        let askItems = coordinator.items.filter { $0.kind == .ask }
        XCTAssertEqual(askItems.count, 2)
        XCTAssertEqual(Set(askItems.map(\.id)).count, 2, "Coordinator must never append duplicate ChatMessageItem.id")

        await fakeDriver.emit(.turnPhase(phase: .done))
        let doneDeadline = Date().addingTimeInterval(3.0)
        while coordinator.phase != .done && Date() < doneDeadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertNil(coordinator.turnStartedAt)
        let toolStep = coordinator.items.first(where: { $0.kind == .tools })?.toolSteps.first(where: { $0.id == "t-live" })
        XCTAssertEqual(toolStep?.status, .completed)
        XCTAssertNotNil(toolStep?.finishedAt)
    }

    @MainActor
    func testLimitOrchestratorCapsRetriesNormalizesFallbackKeysAndStopsPermanentBilling() async {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("margin-limit-cap-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }

        let orchestrator = AgentLimitOrchestrator(fileURL: tempDir.appendingPathComponent("waits.json"), fileManager: fm)
        defer { orchestrator.stopAll() }

        let quota = AgentQuotaService(ttl: 60, probeHandler: { _, _, _ in nil })
        let clis = [
            DiscoveredAgentCLI(kind: .claude, executablePath: "/nonexistent/claude", models: []),
            DiscoveredAgentCLI(kind: .codex, executablePath: "/nonexistent/codex", models: [])
        ]
        let now = Date(timeIntervalSince1970: 1_760_000_000)

        // 1. Normalized key avoids "claude:opus" -> "claude:" ping-pong and preserves visited across wait.
        let d1 = await orchestrator.handleRateLimit(
            conversationID: "conv-norm",
            currentProvider: .claude,
            currentModel: "opus",
            resetAt: nil,
            mode: .switchFallback,
            fallbacks: ["claude:", "Claude:Opus", "codex:gpt-5"],
            discoveredCLIs: clis,
            quotaService: quota,
            now: now
        )
        XCTAssertEqual(d1, .switchTo(AgentFallbackSpec(provider: .codex, model: "gpt-5", effort: "")))

        let d2 = await orchestrator.handleRateLimit(
            conversationID: "conv-norm",
            currentProvider: .codex,
            currentModel: "gpt-5",
            resetAt: nil,
            mode: .switchFallback,
            fallbacks: ["claude:", "Claude:Opus", "codex:gpt-5"],
            discoveredCLIs: clis,
            quotaService: quota,
            now: now.addingTimeInterval(10)
        )
        if case .waitingUntil = d2 {} else {
            XCTFail("Expected degradation to wait after exhausting fallbacks, got \(d2)")
        }

        // Subsequent rate limit after wait must NOT wipe triedFallbacks and ping-pong back to claude.
        let d3 = await orchestrator.handleRateLimit(
            conversationID: "conv-norm",
            currentProvider: .codex,
            currentModel: "gpt-5",
            resetAt: nil,
            mode: .switchFallback,
            fallbacks: ["claude:", "Claude:Opus", "codex:gpt-5"],
            discoveredCLIs: clis,
            quotaService: quota,
            now: now.addingTimeInterval(20)
        )
        if case .waitingUntil = d3 {} else {
            XCTFail("Expected continued wait instead of ping-ponging back to claude, got \(d3)")
        }

        // 2. Max consecutive auto-retries caps infinite loop in .wait mode.
        for attempt in 1...AgentLimitOrchestrator.maxConsecutiveAutoRetries {
            let dec = await orchestrator.handleRateLimit(
                conversationID: "conv-cap",
                currentProvider: .claude,
                currentModel: "opus",
                resetAt: nil,
                mode: .wait,
                fallbacks: [],
                discoveredCLIs: clis,
                quotaService: quota,
                now: now.addingTimeInterval(Double(attempt * 10))
            )
            if case .waitingUntil = dec {} else {
                XCTFail("Attempt \(attempt) should schedule wait, got \(dec)")
            }
        }
        let capped = await orchestrator.handleRateLimit(
            conversationID: "conv-cap",
            currentProvider: .claude,
            currentModel: "opus",
            resetAt: nil,
            mode: .wait,
            fallbacks: [],
            discoveredCLIs: clis,
            quotaService: quota,
            now: now.addingTimeInterval(100)
        )
        XCTAssertEqual(capped, .stopped, "Consecutive rate-limit retries must cap at maxConsecutiveAutoRetries")

        // 3. Permanent credit/billing exhaustion must not enter infinite auto-wait.
        let billingWait = await orchestrator.handleRateLimit(
            conversationID: "conv-billing",
            currentProvider: .claude,
            currentModel: "opus",
            resetAt: nil,
            mode: .wait,
            fallbacks: [],
            discoveredCLIs: clis,
            quotaService: quota,
            rawError: "Error: You are out of credits. Please top up your credit balance.",
            now: now
        )
        XCTAssertEqual(billingWait, .stopped)

        // Permanent credit exhaustion in .switchFallback can still switch to a different provider.
        let billingSwitch = await orchestrator.handleRateLimit(
            conversationID: "conv-billing-switch",
            currentProvider: .claude,
            currentModel: "opus",
            resetAt: nil,
            mode: .switchFallback,
            fallbacks: ["claude:sonnet", "codex:gpt-5"],
            discoveredCLIs: clis,
            quotaService: quota,
            rawError: "Insufficient credits",
            now: now
        )
        XCTAssertEqual(billingSwitch, .switchTo(AgentFallbackSpec(provider: .codex, model: "gpt-5", effort: "")))
    }

    @MainActor
    func testBootDriverCancelOnStopAndConversationSwitchDoesNotStrandQueuedMessages() async throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("margin-boot-cancel-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }

        let store = AgentTranscriptStore(rootDirectory: tempDir.appendingPathComponent("tx", isDirectory: true), fileManager: fm)
        let prefsStore = AgentPreferencesStore(fileURL: tempDir.appendingPathComponent("prefs.json"), fileManager: fm)
        prefsStore.save(AgentChatPreferences(defaultProvider: .codebuddy))

        final class DriverSequence: @unchecked Sendable {
            private let lock = NSLock()
            var drivers: [FakeRuntimeEdgeDriver] = []
            var slowBoot = true
            func setSlowBoot(_ enabled: Bool) { lock.withLock { slowBoot = enabled } }
            func make() -> FakeRuntimeEdgeDriver {
                lock.withLock {
                    let delay: UInt64 = slowBoot ? 10_000_000_000 : 0
                    let d = FakeRuntimeEdgeDriver(kind: .codebuddy, startDelayNanos: delay)
                    drivers.append(d)
                    return d
                }
            }
            func latestDriver() -> FakeRuntimeEdgeDriver? {
                lock.withLock { drivers.last }
            }
            func count() -> Int {
                lock.withLock { drivers.count }
            }
            func allDrivers() -> [FakeRuntimeEdgeDriver] {
                lock.withLock { drivers }
            }
        }
        let seq = DriverSequence()
        let bridge = MarginToolBridge(
            serviceProvider: { nil },
            allowDeleteProvider: { false },
            workspaceDirectory: tempDir.appendingPathComponent("ws", isDirectory: true)
        )
        let coordinator = AgentChatCoordinator(
            toolBridge: bridge,
            store: store,
            preferencesStore: prefsStore,
            modelCacheStore: AgentModelCacheStore(fileURL: tempDir.appendingPathComponent("models.json"), fileManager: fm),
            limitOrchestrator: AgentLimitOrchestrator(fileURL: tempDir.appendingPathComponent("waits.json"), fileManager: fm),
            driverFactory: { _ in seq.make() }
        )
        defer { coordinator.shutdownSync() }

        coordinator.selectProvider(.codebuddy)

        // 1. Stop during active slow driver.start() cancels boot immediately and never sends the cancelled prompt.
        seq.setSlowBoot(true)
        coordinator.sendMessage("cancelled during warm")
        let start1Deadline = Date().addingTimeInterval(5.0)
        while Date() < start1Deadline {
            if let d = seq.latestDriver(), await d.didBeginStart { break }
            try await Task.sleep(nanoseconds: 15_000_000)
        }
        XCTAssertEqual(coordinator.phase, .warming)
        let cancelledDriver = try XCTUnwrap(seq.latestDriver())

        coordinator.stopCurrentTurn()
        XCTAssertEqual(coordinator.phase, .idle)
        XCTAssertNil(coordinator.turnStartedAt)
        XCTAssertTrue(coordinator.queuedMessages.isEmpty)

        // 2. Start another slow boot in Conv A, then switch to a new Conv B and send a message immediately.
        let countBeforeA = seq.count()
        coordinator.sendMessage("conv A slow boot")
        let start2Deadline = Date().addingTimeInterval(5.0)
        while Date() < start2Deadline {
            if seq.count() > countBeforeA, let d = seq.latestDriver(), await d.didBeginStart { break }
            try await Task.sleep(nanoseconds: 15_000_000)
        }
        let convAID = coordinator.activeConversationID
        seq.setSlowBoot(false)
        coordinator.createNewConversation()
        let switchDeadline = Date().addingTimeInterval(5.0)
        while coordinator.activeConversationID == convAID && Date() < switchDeadline {
            try await Task.sleep(nanoseconds: 15_000_000)
        }
        XCTAssertNotEqual(coordinator.activeConversationID, convAID)

        coordinator.sendMessage("conv B prompt")
        let runBDeadline = Date().addingTimeInterval(5.0)
        while coordinator.phase != .running && Date() < runBDeadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertEqual(coordinator.phase, .running)
        XCTAssertTrue(coordinator.queuedMessages.isEmpty)
        let activeDriver = try XCTUnwrap(seq.latestDriver())
        let sentToB = await activeDriver.sentPayloads
        XCTAssertEqual(sentToB.count, 1)
        XCTAssertTrue(sentToB[0].contains("conv B prompt"))

        // Cancelled driver from step 1 must never have received its prompt.
        let sentToCancelled = await cancelledDriver.sentPayloads
        XCTAssertTrue(sentToCancelled.isEmpty)
    }

    func testMarginToolBridgeEnsureServerPortClearsFailedServerAndRecovers() async throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("margin-bridge-fail-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }

        // Bind a real POSIX TCP socket on 127.0.0.1:0 so its port is occupied (EADDRINUSE).
        let sock = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(sock, 0)
        var sockOpen = true
        defer { if sockOpen { Darwin.close(sock) } }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bindRes = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        XCTAssertEqual(bindRes, 0)
        XCTAssertEqual(Darwin.listen(sock, 4), 0)

        var boundAddr = sockaddr_in()
        var addrLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameRes = withUnsafeMutablePointer(to: &boundAddr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.getsockname(sock, $0, &addrLen)
            }
        }
        XCTAssertEqual(nameRes, 0)
        let occupiedPort = Int(UInt16(bigEndian: boundAddr.sin_port))
        XCTAssertGreaterThan(occupiedPort, 1024)

        let bridge = MarginToolBridge(
            serviceProvider: { nil },
            allowDeleteProvider: { false },
            workspaceDirectory: tempDir,
            ipcPort: occupiedPort
        )
        defer { bridge.stop() }

        let startedFail = Date()
        let failedPort = await bridge.ensureServerPort(timeoutSeconds: 1.5)
        let failElapsed = Date().timeIntervalSince(startedFail)
        XCTAssertNil(failedPort)
        XCTAssertFalse(bridge.isServerRunning, "Failed server must be cleared instead of retained")
        XCTAssertLessThan(failElapsed, 1.0, "Failure notification should wake continuation promptly instead of spinning")

        // Release the occupied port; a subsequent ensureServerPort() must cleanly boot a fresh server.
        Darwin.close(sock)
        sockOpen = false

        let recoveredPort = await bridge.ensureServerPort(timeoutSeconds: 2.0)
        XCTAssertEqual(recoveredPort, occupiedPort)
        XCTAssertTrue(bridge.isServerRunning)
    }

    func testQuotaServiceNegativeCachingPreventsProbeStorms() async {
        final class ProbeCounter: @unchecked Sendable {
            private let lock = NSLock()
            var count = 0
            func increment() { lock.withLock { count += 1 } }
            var value: Int { lock.withLock { count } }
        }
        let counter = ProbeCounter()
        let service = AgentQuotaService(ttl: 180) { _, _, _ in
            counter.increment()
            return nil
        }

        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let q1 = await service.quota(for: .claude, executablePath: "/nonexistent/claude", force: false, now: t0)
        let q2 = await service.quota(for: .claude, executablePath: "/nonexistent/claude", force: false, now: t0.addingTimeInterval(10))
        XCTAssertNil(q1)
        XCTAssertNil(q2)
        XCTAssertEqual(counter.value, 1, "Failed probe should be negative-cached during backoff window")

        // Explicit force bypasses negative cache.
        _ = await service.quota(for: .claude, executablePath: "/nonexistent/claude", force: true, now: t0.addingTimeInterval(15))
        XCTAssertEqual(counter.value, 2)
    }

    // MARK: - Phase A: Note Preview Card, @Entity Mentions, Workspace Handoff & /resume

    func testNotePreviewGenUIParserAndLegacyInteractionStateDecoding() throws {
        let taskID = UUID()
        let altID = UUID()
        let json = """
        {
          "type": "note_preview",
          "title": "Q&A 备注预览",
          "targetKind": "task",
          "targetId": "\(taskID.uuidString)",
          "targetTitle": "分布式系统复习",
          "mode": "append",
          "content": "Q: Raft 为什么需要任期号？\\nA: 用于识别过期 Leader，避免脑裂写入。",
          "candidates": [
            {"kind": "event", "id": "\(altID.uuidString)", "title": "组会讨论"}
          ]
        }
        """
        let blocks = AgentGenUIParser.parseBlocks(from: json)
        XCTAssertEqual(blocks.count, 1)
        guard case .notePreview(let preview) = blocks[0] else {
            return XCTFail("Expected .notePreview block")
        }
        XCTAssertEqual(preview.targetKind, .task)
        XCTAssertEqual(preview.targetID, taskID.uuidString)
        XCTAssertEqual(preview.targetTitle, "分布式系统复习")
        XCTAssertEqual(preview.suggestedMode, .append)
        XCTAssertTrue(preview.content.contains("Q: Raft"))
        XCTAssertEqual(preview.candidates.count, 1)
        XCTAssertEqual(preview.candidates[0].kind, .event)
        XCTAssertEqual(preview.candidates[0].id, altID.uuidString)

        // Lenient fallback: structured `qa` array also formats into clean Q:/A: notes.
        let qaArrayJSON = """
        {
          "type": "note_preview",
          "targetTitle": "新任务标题",
          "qa": [
            {"q": "核心结论？", "a": "优先做本地直写预览卡。"},
            {"q": "如何防误覆写？", "a": "默认追加，覆盖放次级菜单并支持 Undo。"}
          ]
        }
        """
        let qaBlocks = AgentGenUIParser.parseBlocks(from: qaArrayJSON)
        guard case .notePreview(let qaPreview) = qaBlocks.first else {
            return XCTFail("Expected .notePreview from qa array")
        }
        XCTAssertNil(qaPreview.targetID)
        XCTAssertTrue(qaPreview.content.contains("Q: 核心结论？\nA: 优先做本地直写预览卡。"))

        // Backward compatibility: older persisted AgentGenUIInteractionState JSON without
        // `noteOutcomeByBlockID` must still decode cleanly.
        let legacyJSON = #"{"chosenOptionByBlockID":{"o1":"a"},"checkedTaskIDsByBlockID":{},"createdTaskIDsByRowID":{},"appliedTimelineBlockIDs":[]}"#
        let decodedLegacy = try JSONDecoder().decode(AgentGenUIInteractionState.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decodedLegacy.chosenOptionByBlockID["o1"], "a")
        XCTAssertTrue(decodedLegacy.noteOutcomeByBlockID.isEmpty)

        // Round-trip noteOutcomeByBlockID.
        var nextState = decodedLegacy
        nextState.noteOutcomeByBlockID["note-preview-0"] = AgentGenUINoteOutcome(
            status: .applied,
            mode: .append,
            targetKind: .task,
            targetID: taskID.uuidString,
            targetTitle: "分布式系统复习",
            operationID: "op-123",
            savedContent: preview.content
        )
        let encoded = try JSONEncoder().encode(nextState)
        let decoded = try JSONDecoder().decode(AgentGenUIInteractionState.self, from: encoded)
        XCTAssertEqual(decoded.noteOutcomeByBlockID["note-preview-0"]?.operationID, "op-123")
        XCTAssertEqual(decoded.noteOutcomeByBlockID["note-preview-0"]?.status, .applied)
    }

    @MainActor
    func testMarginToolBridgeEntityMentionsDirectNoteApplyAndUndo() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("margin-phase-a-bridge-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }

        let now = Date(timeIntervalSince1970: 1_760_000_000)
        let db = try LocalDatabase(path: ":memory:")
        let store = try LocalWorkspaceStore(database: db, now: { now })
        let dateProvider = MockDateProvider(now: now)
        let captureStore = SQLiteCaptureStore(database: db, dateProvider: dateProvider)
        let focusStore = FocusStore(store: store, recoverInterruptedOnLaunch: false, scheduler: HistoricalScheduler())
        let operationStore = AgentOperationStore(database: db)

        let policy = AgentIntegrationPolicy(enabled: true, accessMode: .readWrite, allowDelete: false, port: 47822)
        let service = MarginAgentService(
            localWorkspaceStore: store,
            captureStore: captureStore,
            focusStore: focusStore,
            dateProvider: dateProvider,
            operationStore: operationStore,
            policyProvider: { policy }
        )
        let bridge = MarginToolBridge(
            serviceProvider: { service },
            allowDeleteProvider: { false },
            workspaceDirectory: tempDir
        )

        // Seed a task with existing notes and a calendar event.
        let taskRes = try service.handle(
            method: "tasks.create",
            params: [
                "title": .string("物理复习"),
                "notes": .string("已有要点：牛顿定律")
            ],
            actor: "builtin-chat"
        )
        let taskID = try XCTUnwrap(UUID(uuidString: taskRes.response.data["task"]?["id"]?.stringValue ?? ""))

        let iso = ISO8601DateFormatter()
        let evRes = try service.handle(
            method: "events.create",
            params: [
                "title": .string("周五组会"),
                "startDate": .string(iso.string(from: now.addingTimeInterval(3600))),
                "endDate": .string(iso.string(from: now.addingTimeInterval(7200))),
                "notes": .string("议程 v1")
            ],
            actor: "builtin-chat"
        )
        let eventID = try XCTUnwrap(UUID(uuidString: evRes.response.data["event"]?["id"]?.stringValue ?? ""))

        // 1. Live mentionable entities discovery & fuzzy matching.
        let entities = bridge.listMentionableEntities(now: now)
        XCTAssertTrue(entities.contains(where: { $0.kind == .task && $0.id == taskID && $0.hasNotes }))
        XCTAssertTrue(entities.contains(where: { $0.kind == .event && $0.id == eventID && $0.hasNotes }))

        let matchedPhysics = AgentContextMentionMatcher.match(query: "物理", entities: entities)
        XCTAssertEqual(matchedPhysics.first?.entityValue?.id, taskID)

        let matchedDefault = AgentContextMentionMatcher.match(query: "", entities: entities)
        XCTAssertEqual(matchedDefault.prefix(4).compactMap(\.bucketValue), AgentContextMentionKind.allCases)
        XCTAssertTrue(matchedDefault.contains(where: { $0.entityValue?.id == taskID }))

        // 2. Full entity live context snapshot includes exact ID and existing notes.
        let entitySnap = bridge.snapshotLiveContext(
            for: [
                .entity(AgentMentionEntity(kind: .task, id: taskID, title: "物理复习", hasNotes: true)),
                .entity(AgentMentionEntity(kind: .event, id: eventID, title: "周五组会", hasNotes: true))
            ],
            now: now
        )
        XCTAssertTrue(entitySnap.contains(taskID.uuidString))
        XCTAssertTrue(entitySnap.contains("已有要点：牛顿定律"))
        XCTAssertTrue(entitySnap.contains(eventID.uuidString))
        XCTAssertTrue(entitySnap.contains("议程 v1"))

        // 3. Direct append preserves old notes and returns undoable operationId.
        let appendResult = try bridge.applyNoteUpdate(
            targetKind: .task,
            targetID: taskID,
            newTaskTitle: nil,
            content: "Q: 动量守恒条件？\nA: 合外力为零。",
            mode: .append
        )
        XCTAssertEqual(appendResult.targetID, taskID)
        XCTAssertNotNil(appendResult.operationID)
        let inspectedAfterAppend = try XCTUnwrap(bridge.inspectNoteTarget(kind: .task, id: taskID))
        XCTAssertEqual(inspectedAfterAppend.existingNotes, "已有要点：牛顿定律\n\nQ: 动量守恒条件？\nA: 合外力为零。")

        // 4. Undo restores exact previous notes.
        try bridge.undoOperation(operationID: try XCTUnwrap(appendResult.operationID))
        let inspectedAfterUndo = try XCTUnwrap(bridge.inspectNoteTarget(kind: .task, id: taskID))
        XCTAssertEqual(inspectedAfterUndo.existingNotes, "已有要点：牛顿定律")

        // 5. Replace mode overwrites event notes cleanly and inspect exposes event startDate.
        let replaceResult = try bridge.applyNoteUpdate(
            targetKind: .event,
            targetID: eventID,
            newTaskTitle: nil,
            content: "Q: 汇报重点？\nA: 仅展示回归结果。",
            mode: .replace
        )
        XCTAssertNotNil(replaceResult.operationID)
        let inspectedEvent = try XCTUnwrap(bridge.inspectNoteTarget(kind: .event, id: eventID))
        XCTAssertEqual(inspectedEvent.existingNotes, "Q: 汇报重点？\nA: 仅展示回归结果。")
        XCTAssertNotNil(inspectedEvent.startDate)

        // 6. Creating a brand-new task with notes when targetID is nil.
        let createdResult = try bridge.applyNoteUpdate(
            targetKind: .task,
            targetID: nil,
            newTaskTitle: "新建总结任务",
            content: "Q: 下一步？\nA: 明天完成验证。",
            mode: .replace
        )
        XCTAssertEqual(createdResult.targetKind, .task)
        XCTAssertEqual(createdResult.targetTitle, "新建总结任务")
        let inspectedNew = try XCTUnwrap(bridge.inspectNoteTarget(kind: .task, id: createdResult.targetID))
        XCTAssertEqual(inspectedNew.existingNotes, "Q: 下一步？\nA: 明天完成验证。")
    }

    @MainActor
    func testResumeSlashCommandWorkspaceHandoffAndNotePreviewCardLayout() async throws {
        // 1. `/resume` slash command matching & parser.
        let resumeItem = AgentSlashCommandItem.builtins.first { $0.name == "resume" }
        XCTAssertNotNil(resumeItem)
        XCTAssertEqual(resumeItem?.acceptsArguments, true)
        XCTAssertEqual(AgentSlashMatcher.match(query: "res", skills: []).first?.name, "resume")
        XCTAssertEqual(AgentSlashMatcher.parseLeadingBuiltin(from: "/resume 物理复习")?.command.name, "resume")
        XCTAssertEqual(AgentSlashMatcher.parseLeadingBuiltin(from: "/continue 周报")?.arguments, "周报")

        // 2. Coordinator Workspace handoff (`stageWorkspaceEntityInComposer` & `triggerResumeForWorkspaceEntity`).
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("margin-phase-a-coord-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }

        let now = Date(timeIntervalSince1970: 1_760_000_000)
        let db = try LocalDatabase(path: ":memory:")
        let localStore = try LocalWorkspaceStore(database: db, now: { now })
        let dateProvider = MockDateProvider(now: now)
        let captureStore = SQLiteCaptureStore(database: db, dateProvider: dateProvider)
        let focusStore = FocusStore(store: localStore, recoverInterruptedOnLaunch: false, scheduler: HistoricalScheduler())
        let operationStore = AgentOperationStore(database: db)
        let policy = AgentIntegrationPolicy(enabled: true, accessMode: .readWrite, allowDelete: false, port: 47822)
        let service = MarginAgentService(
            localWorkspaceStore: localStore,
            captureStore: captureStore,
            focusStore: focusStore,
            dateProvider: dateProvider,
            operationStore: operationStore,
            policyProvider: { policy }
        )
        let created = try service.handle(
            method: "tasks.create",
            params: ["title": .string("跨天项目"), "notes": .string("上次停在接口联调，待确认错误码")],
            actor: "builtin-chat"
        )
        let taskID = try XCTUnwrap(UUID(uuidString: created.response.data["task"]?["id"]?.stringValue ?? ""))
        let entity = AgentMentionEntity(kind: .task, id: taskID, title: "跨天项目", hasNotes: true)

        let txStore = AgentTranscriptStore(rootDirectory: tempDir.appendingPathComponent("tx", isDirectory: true), fileManager: fm)
        let prefsStore = AgentPreferencesStore(fileURL: tempDir.appendingPathComponent("prefs.json"), fileManager: fm)
        let modelCache = AgentModelCacheStore(fileURL: tempDir.appendingPathComponent("models.json"), fileManager: fm)
        prefsStore.save(AgentChatPreferences(defaultProvider: .codebuddy))

        let fakeDriver = FakeBlockingCodeBuddyDriver()
        let bridge = MarginToolBridge(
            serviceProvider: { service },
            allowDeleteProvider: { false },
            workspaceDirectory: tempDir.appendingPathComponent("ws", isDirectory: true)
        )
        let coordinator = AgentChatCoordinator(
            toolBridge: bridge,
            store: txStore,
            preferencesStore: prefsStore,
            modelCacheStore: modelCache,
            limitOrchestrator: AgentLimitOrchestrator(fileURL: tempDir.appendingPathComponent("waits.json"), fileManager: fm),
            driverFactory: { _ in fakeDriver }
        )
        defer { coordinator.shutdownSync() }
        coordinator.selectProvider(.codebuddy)

        // Stage entity for composer handoff (non-resume).
        coordinator.stageWorkspaceEntityInComposer(entity)
        XCTAssertEqual(coordinator.composerSelectedContexts, [.entity(entity)])
        XCTAssertEqual(coordinator.composerContextHandoff?.entity, entity)

        // Trigger instant `/resume` from Workspace.
        coordinator.triggerResumeForWorkspaceEntity(entity)
        let sentDeadline = Date().addingTimeInterval(5)
        while await fakeDriver.sentPayloads.count < 1 && Date() < sentDeadline {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        let sent = await fakeDriver.sentPayloads
        XCTAssertEqual(sent.count, 1)
        XCTAssertTrue(sent[0].contains("Cross-Day Progress & Context Recovery"))
        XCTAssertTrue(sent[0].contains("上次停在接口联调，待确认错误码"))
        XCTAssertTrue(sent[0].contains(taskID.uuidString))
        XCTAssertEqual(coordinator.items.last(where: { $0.kind == .user })?.text, "/resume @跨天项目")

        // Apply note preview directly through coordinator and undo it.
        let outcome = try XCTUnwrap(coordinator.applyNotePreviewFromGenUI(AgentNoteApplyRequest(
            targetKind: .task,
            targetID: taskID,
            newTaskTitle: nil,
            content: "Q: 下次先测什么？\nA: 先验证 429 重试逻辑。",
            mode: .append
        )))
        XCTAssertEqual(outcome.status, .applied)
        XCTAssertNotNil(outcome.operationID)
        XCTAssertTrue(bridge.inspectNoteTarget(kind: .task, id: taskID)?.existingNotes?.contains("先验证 429 重试逻辑") == true)
        XCTAssertTrue(coordinator.undoNoteOperationFromGenUI(operationID: try XCTUnwrap(outcome.operationID)))
        XCTAssertEqual(bridge.inspectNoteTarget(kind: .task, id: taskID)?.existingNotes, "上次停在接口联调，待确认错误码")

        // 3. Render `AgentGenUINotePreviewCard` in a live NSHostingView (pending + applied) to ensure clean layout.
        let theme = AgentChatThemeState(isDark: true, appearance: .liquidGlass, glassOpacity: 35)
        let previewData = AgentGenUINotePreviewData(
            id: "note-preview-0",
            title: "Q&A 备注预览",
            targetKind: .task,
            targetID: taskID.uuidString,
            targetTitle: "跨天项目",
            content: "Q: 关键点？\nA: 保留旧备注并支持一键撤销。",
            suggestedMode: .append
        )
        let handler = AgentGenUIActionHandler(
            isBusy: false,
            persistedState: .init(),
            onStateChange: { _ in },
            onSendPrompt: { _ in },
            onOpenAnalytics: { _ in },
            onRevealTask: { _ in },
            onListNoteTargets: { coordinator.listNoteTargetsForGenUI() },
            onInspectNoteTarget: { k, id in coordinator.inspectNoteTargetForGenUI(kind: k, id: id) }
        )
        let host = NSHostingView(rootView: AgentGenUINotePreviewCard(data: previewData, theme: theme, handler: handler))
        host.frame = NSRect(x: 0, y: 0, width: 520, height: 340)
        host.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(host.fittingSize.height, 100)
    }
}
