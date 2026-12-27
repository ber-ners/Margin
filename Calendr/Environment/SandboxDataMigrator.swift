//
//  SandboxDataMigrator.swift
//  Calendr
//
//  One-time non-destructive migration from the legacy App Sandbox container
//  (~/Library/Containers/<bundleID>/Data/Library/...) to the unsandboxed
//  Application Support directory and UserDefaults when Margin runs unsandboxed.
//  Safely recovers when a stale empty seed database already exists at the
//  destination (backing it up first) and always keeps container originals intact.
//

import Foundation
import SQLite3

enum SandboxDataMigrator {

    struct MigrationResult: Equatable, Sendable {
        let copiedFiles: [String]
        let importedPreferenceKeys: Int
        let skippedReason: String?

        var didMigrate: Bool { !copiedFiles.isEmpty || importedPreferenceKeys > 0 }
    }

    static let markerFileName = ".sandbox-migrated"
    static let markerVersion = "v2"

    private static let sqliteFileNames = ["margin.sqlite", "margin.sqlite-wal", "margin.sqlite-shm"]
    private static let userContentTables = [
        "tasks",
        "blocks",
        "events",
        "focus_sessions",
        "note_files",
        "captures",
        "imported_captures",
        "agent_operations"
    ]
    private static let defaultSeedCollectionLimit = 4

    /// Runs once on normal unsandboxed launch before preferences or the SQLite
    /// store are opened. Safe to call repeatedly: becomes a no-op once migrated
    /// or when the destination already holds active user data.
    @discardableResult
    static func migrateCurrentAppIfNeeded(
        fileManager: FileManager = .default,
        userDefaults: UserDefaults = .standard
    ) -> MigrationResult {
        guard !BuildConfig.isSandboxed, !BuildConfig.isTesting, !BuildConfig.isPreview else {
            return MigrationResult(copiedFiles: [], importedPreferenceKeys: 0, skippedReason: "sandboxed-or-testing")
        }

        let homeURL = fileManager.homeDirectoryForCurrentUser
        let containerDataLibrary = homeURL
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Containers", isDirectory: true)
            .appendingPathComponent(BuildConfig.bundleIdentifier, isDirectory: true)
            .appendingPathComponent("Data", isDirectory: true)
            .appendingPathComponent("Library", isDirectory: true)

        let sourceDataDir = containerDataLibrary
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent(BuildConfig.dataDirectory, isDirectory: true)
        let sourcePrefsPlist = containerDataLibrary
            .appendingPathComponent("Preferences", isDirectory: true)
            .appendingPathComponent("\(BuildConfig.bundleIdentifier).plist", isDirectory: false)

        return migrateIfNeeded(
            fromDataDirectory: sourceDataDir,
            toDataDirectory: BuildConfig.dataRootURL,
            fromPreferencesPlist: sourcePrefsPlist,
            into: userDefaults,
            fileManager: fileManager
        )
    }

    @discardableResult
    static func migrateIfNeeded(
        fromDataDirectory sourceDir: URL,
        toDataDirectory destDir: URL,
        fromPreferencesPlist sourcePrefsPlist: URL? = nil,
        into userDefaults: UserDefaults? = nil,
        fileManager: FileManager = .default
    ) -> MigrationResult {
        let markerURL = destDir.appendingPathComponent(markerFileName)
        let hasLegacyV1Marker: Bool
        if fileManager.fileExists(atPath: markerURL.path) {
            let markerText = (try? String(contentsOf: markerURL, encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if markerText.hasPrefix(markerVersion) {
                return MigrationResult(copiedFiles: [], importedPreferenceKeys: 0, skippedReason: "already-migrated")
            }
            hasLegacyV1Marker = true
        } else {
            hasLegacyV1Marker = false
        }

        let sourcePath = sourceDir.standardizedFileURL.resolvingSymlinksInPath().path
        let destPath = destDir.standardizedFileURL.resolvingSymlinksInPath().path
        if sourcePath == destPath {
            return MigrationResult(copiedFiles: [], importedPreferenceKeys: 0, skippedReason: "same-directory")
        }

        let existingDB = destDir.appendingPathComponent("margin.sqlite")
        let existingInbox = destDir.appendingPathComponent("inbox.json")
        let sourceDB = sourceDir.appendingPathComponent("margin.sqlite")
        let sourceInbox = sourceDir.appendingPathComponent("inbox.json")

        let destHasDB = fileManager.fileExists(atPath: existingDB.path)
        let destHasNonEmptyInbox = hasNonEmptyInboxJSON(at: existingInbox, fileManager: fileManager)
        var shouldReplaceEmptyDestDB = false

        if destHasNonEmptyInbox {
            try? writeMarker(at: markerURL, fileManager: fileManager)
            return MigrationResult(copiedFiles: [], importedPreferenceKeys: 0, skippedReason: "destination-has-data")
        }

        if destHasDB {
            let destEmpty = isConfirmedEmptyMarginDatabase(at: existingDB, fileManager: fileManager)
            let sourceHasDBData = fileManager.fileExists(atPath: sourceDB.path)
                && hasConfirmedMarginUserContent(at: sourceDB, fileManager: fileManager)
            let sourceHasInboxData = hasNonEmptyInboxJSON(at: sourceInbox, fileManager: fileManager)

            if destEmpty && (sourceHasDBData || sourceHasInboxData) {
                shouldReplaceEmptyDestDB = true
            } else {
                // Destination already has active (or unrecognized) user data; never overwrite it.
                try? writeMarker(at: markerURL, fileManager: fileManager)
                return MigrationResult(
                    copiedFiles: [],
                    importedPreferenceKeys: 0,
                    skippedReason: hasLegacyV1Marker ? "already-migrated" : "destination-has-data"
                )
            }
        } else if hasLegacyV1Marker {
            try? writeMarker(at: markerURL, fileManager: fileManager)
            return MigrationResult(copiedFiles: [], importedPreferenceKeys: 0, skippedReason: "already-migrated")
        }

        var copiedFiles: [String] = []
        var fileMigrationFailed = false
        if fileManager.fileExists(atPath: sourceDir.path) {
            let entries = (try? fileManager.contentsOfDirectory(
                at: sourceDir,
                includingPropertiesForKeys: [.isSymbolicLinkKey],
                options: []
            )) ?? []

            let hasPayload = entries.contains { url in
                let name = url.lastPathComponent
                return name == "margin.sqlite" || name == "inbox.json" || name == ".agent-token"
            }

            if hasPayload {
                do {
                    try fileManager.createDirectory(at: destDir, withIntermediateDirectories: true)

                    // Stage into a private sibling directory first so partial copies never tear the live WAL DB.
                    let stageDir = destDir.appendingPathComponent(".sandbox-migration-stage-\(UUID().uuidString)", isDirectory: true)
                    try fileManager.createDirectory(at: stageDir, withIntermediateDirectories: true)
                    defer { try? fileManager.removeItem(at: stageDir) }

                    var stagedNames: [String] = []
                    for item in entries {
                        let name = item.lastPathComponent
                        // Never copy migration markers, transient -shm files (rebuilt cleanly by SQLite), or symlinks.
                        if name == markerFileName || name == "margin.sqlite-shm" { continue }
                        if (try? item.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true { continue }

                        let destTarget = destDir.appendingPathComponent(name)
                        let willReplace = shouldReplaceEmptyDestDB
                            && (sqliteFileNames.contains(name) || (name == "inbox.json" && !destHasNonEmptyInbox))
                        if !willReplace && fileManager.fileExists(atPath: destTarget.path) { continue }

                        let stagedTarget = stageDir.appendingPathComponent(name)
                        try fileManager.copyItem(at: item, to: stagedTarget)
                        stagedNames.append(name)
                    }

                    if shouldReplaceEmptyDestDB {
                        let backupNames = sqliteFileNames + (!destHasNonEmptyInbox && stagedNames.contains("inbox.json") ? ["inbox.json"] : [])
                        guard backupExistingFiles(backupNames, in: destDir, fileManager: fileManager) else {
                            return MigrationResult(copiedFiles: [], importedPreferenceKeys: 0, skippedReason: "backup-failed")
                        }
                    }

                    var movedIntoDest: [String] = []
                    do {
                        for name in stagedNames {
                            let stagedTarget = stageDir.appendingPathComponent(name)
                            let destTarget = destDir.appendingPathComponent(name)
                            try fileManager.moveItem(at: stagedTarget, to: destTarget)
                            movedIntoDest.append(name)
                        }
                        copiedFiles = movedIntoDest
                    } catch {
                        // Roll back any partial destination moves so we never leave a torn DB/WAL pair.
                        for name in movedIntoDest {
                            try? fileManager.removeItem(at: destDir.appendingPathComponent(name))
                        }
                        throw error
                    }
                } catch {
                    fileMigrationFailed = true
                    NSLog("Margin sandbox migration failed during atomic file staging: %@", error.localizedDescription)
                }
            }
        }

        if fileMigrationFailed {
            return MigrationResult(copiedFiles: [], importedPreferenceKeys: 0, skippedReason: "copy-failed")
        }

        var importedPrefs = 0
        if let sourcePrefsPlist, let userDefaults,
           fileManager.fileExists(atPath: sourcePrefsPlist.path),
           let dict = NSDictionary(contentsOf: sourcePrefsPlist) as? [String: Any] {
            for (key, value) in dict {
                if key.hasPrefix("NS") || key.hasPrefix("Apple") || key.hasPrefix("com.apple.") {
                    continue
                }
                if userDefaults.object(forKey: key) == nil {
                    userDefaults.set(value, forKey: key)
                    importedPrefs += 1
                }
            }
            if importedPrefs > 0 {
                userDefaults.synchronize()
            }
        }

        if !copiedFiles.isEmpty || importedPrefs > 0 {
            try? writeMarker(at: markerURL, fileManager: fileManager)
            NSLog(
                "Margin migrated legacy sandbox data: %d file(s), %d preference key(s)",
                copiedFiles.count,
                importedPrefs
            )
        }

        return MigrationResult(
            copiedFiles: copiedFiles.sorted(),
            importedPreferenceKeys: importedPrefs,
            skippedReason: nil
        )
    }

    // MARK: - SQLite Content Inspection (Fail-Safe & Read-Only)

    private struct DatabaseSummary {
        let recognizedMarginSchema: Bool
        let userContentRows: Int
        let collectionRows: Int
    }

    /// Returns true ONLY when the file is a valid Margin SQLite database whose
    /// user-content tables are all empty and collections contain at most the 4 default seed lists.
    /// Any unreadable or unrecognized file returns `false` (fail-safe: never overwrite).
    static func isConfirmedEmptyMarginDatabase(at dbURL: URL, fileManager: FileManager = .default) -> Bool {
        guard let summary = inspectMarginDatabase(at: dbURL, fileManager: fileManager),
              summary.recognizedMarginSchema else {
            return false
        }
        return summary.userContentRows == 0 && summary.collectionRows <= defaultSeedCollectionLimit
    }

    /// Returns true when the legacy sandbox database contains real Margin user data
    /// (any task, block, event, focus session, note file, capture, agent operation, or custom list).
    static func hasConfirmedMarginUserContent(at dbURL: URL, fileManager: FileManager = .default) -> Bool {
        guard let summary = inspectMarginDatabase(at: dbURL, fileManager: fileManager),
              summary.recognizedMarginSchema else {
            return false
        }
        return summary.userContentRows > 0 || summary.collectionRows > defaultSeedCollectionLimit
    }

    private static func inspectMarginDatabase(at dbURL: URL, fileManager: FileManager) -> DatabaseSummary? {
        guard fileManager.fileExists(atPath: dbURL.path) else { return nil }

        // Whenever a non-empty WAL exists (even if -shm is present/stale), inspect a temporary copy
        // omitting -shm and open READWRITE so SQLite recovers WAL frames reliably without touching source files.
        let walURL = URL(fileURLWithPath: dbURL.path + "-wal")
        let walSize = (try? fileManager.attributesOfItem(atPath: walURL.path)[.size] as? NSNumber)?.intValue ?? 0
        let needsTempCopy = walSize > 0

        var tempDir: URL?
        let inspectURL: URL
        if needsTempCopy {
            let dir = fileManager.temporaryDirectory
                .appendingPathComponent("margin-mig-probe-\(UUID().uuidString)", isDirectory: true)
            do {
                try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
                let copyDB = dir.appendingPathComponent("margin.sqlite")
                try fileManager.copyItem(at: dbURL, to: copyDB)
                if fileManager.fileExists(atPath: walURL.path) {
                    try fileManager.copyItem(at: walURL, to: URL(fileURLWithPath: copyDB.path + "-wal"))
                }
                tempDir = dir
                inspectURL = copyDB
            } catch {
                try? fileManager.removeItem(at: dir)
                return nil
            }
        } else {
            inspectURL = dbURL
        }
        defer {
            if let tempDir { try? fileManager.removeItem(at: tempDir) }
        }

        var db: OpaquePointer?
        let flags = needsTempCopy ? SQLITE_OPEN_READWRITE : SQLITE_OPEN_READONLY
        guard sqlite3_open_v2(inspectURL.path, &db, flags, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return nil
        }
        defer { sqlite3_close(db) }

        let existingTables = fetchTableNames(db: db)
        let recognized = existingTables.contains("tasks")
            || existingTables.contains("blocks")
            || existingTables.contains("focus_sessions")
            || existingTables.contains("collections")
        guard recognized else {
            return DatabaseSummary(recognizedMarginSchema: false, userContentRows: 0, collectionRows: 0)
        }

        var totalUserRows = 0
        for table in userContentTables where existingTables.contains(table) {
            guard let count = countRows(in: table, db: db) else { return nil }
            totalUserRows += count
        }
        let collectionCount: Int
        if existingTables.contains("collections") {
            guard let count = countRows(in: "collections", db: db) else { return nil }
            collectionCount = count
        } else {
            collectionCount = 0
        }

        return DatabaseSummary(
            recognizedMarginSchema: true,
            userContentRows: totalUserRows,
            collectionRows: collectionCount
        )
    }

    private static func fetchTableNames(db: OpaquePointer) -> Set<String> {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT name FROM sqlite_master WHERE type='table'", -1, &stmt, nil) == SQLITE_OK else {
            return []
        }
        defer { sqlite3_finalize(stmt) }
        var names = Set<String>()
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let cStr = sqlite3_column_text(stmt, 0) {
                names.insert(String(cString: cStr))
            }
        }
        return names
    }

    private static func countRows(in table: String, db: OpaquePointer) -> Int? {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM \"\(table)\"", -1, &stmt, nil) == SQLITE_OK else {
            return nil
        }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return Int(sqlite3_column_int64(stmt, 0))
    }

    private static func hasNonEmptyInboxJSON(at url: URL, fileManager: FileManager) -> Bool {
        guard fileManager.fileExists(atPath: url.path) else { return false }
        guard let data = try? Data(contentsOf: url) else { return true }
        if let arr = try? JSONSerialization.jsonObject(with: data) as? [Any] {
            return !arr.isEmpty
        }
        return !data.isEmpty
    }

    private static func backupExistingFiles(_ fileNames: [String], in destDir: URL, fileManager: FileManager) -> Bool {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let shortID = String(UUID().uuidString.prefix(8)).lowercased()
        let backupDir = destDir.appendingPathComponent(
            "pre-sandbox-migration-backup-\(formatter.string(from: Date()))-\(shortID)",
            isDirectory: true
        )
        var moved: [(src: URL, dst: URL)] = []
        do {
            try fileManager.createDirectory(at: backupDir, withIntermediateDirectories: true)
            for name in fileNames {
                let src = destDir.appendingPathComponent(name)
                guard fileManager.fileExists(atPath: src.path) else { continue }
                let dst = backupDir.appendingPathComponent(name)
                try fileManager.moveItem(at: src, to: dst)
                moved.append((src, dst))
            }
            return true
        } catch {
            // Roll back any already-moved files on failure so the destination stays consistent.
            for entry in moved.reversed() {
                try? fileManager.moveItem(at: entry.dst, to: entry.src)
            }
            try? fileManager.removeItem(at: backupDir)
            NSLog("Margin sandbox migration failed to back up empty destination DB: %@", error.localizedDescription)
            return false
        }
    }

    private static func writeMarker(at url: URL, fileManager: FileManager) throws {
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date())
        try Data("\(markerVersion) \(stamp)\n".utf8).write(to: url, options: .atomic)
    }
}
