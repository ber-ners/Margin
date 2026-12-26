//
//  SandboxDataMigrator.swift
//  Calendr
//
//  One-time non-destructive migration from the legacy App Sandbox container
//  (~/Library/Containers/<bundleID>/Data/Library/...) to the unsandboxed
//  Application Support directory and UserDefaults when Margin runs unsandboxed.
//  Originals in the container are always kept intact as a backup.
//

import Foundation

enum SandboxDataMigrator {

    struct MigrationResult: Equatable, Sendable {
        let copiedFiles: [String]
        let importedPreferenceKeys: Int
        let skippedReason: String?

        var didMigrate: Bool { !copiedFiles.isEmpty || importedPreferenceKeys > 0 }
    }

    static let markerFileName = ".sandbox-migrated"

    /// Runs once on normal unsandboxed launch before preferences or the SQLite
    /// store are opened. Safe to call repeatedly: becomes a no-op once migrated
    /// or when the destination already holds user data.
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
        if fileManager.fileExists(atPath: markerURL.path) {
            return MigrationResult(copiedFiles: [], importedPreferenceKeys: 0, skippedReason: "already-migrated")
        }

        let sourcePath = sourceDir.standardizedFileURL.path
        let destPath = destDir.standardizedFileURL.path
        if sourcePath == destPath {
            return MigrationResult(copiedFiles: [], importedPreferenceKeys: 0, skippedReason: "same-directory")
        }

        let existingDB = destDir.appendingPathComponent("margin.sqlite")
        let existingInbox = destDir.appendingPathComponent("inbox.json")
        if fileManager.fileExists(atPath: existingDB.path) || fileManager.fileExists(atPath: existingInbox.path) {
            // Destination already has active user data; never overwrite it.
            try? writeMarker(at: markerURL, fileManager: fileManager)
            return MigrationResult(copiedFiles: [], importedPreferenceKeys: 0, skippedReason: "destination-has-data")
        }

        var copiedFiles: [String] = []
        if fileManager.fileExists(atPath: sourceDir.path) {
            let entries = (try? fileManager.contentsOfDirectory(
                at: sourceDir,
                includingPropertiesForKeys: nil,
                options: []
            )) ?? []

            let hasPayload = entries.contains { url in
                let name = url.lastPathComponent
                return name == "margin.sqlite" || name == "inbox.json" || name == ".agent-token"
            }

            if hasPayload {
                try? fileManager.createDirectory(at: destDir, withIntermediateDirectories: true)
                for item in entries {
                    let name = item.lastPathComponent
                    if name == markerFileName { continue }
                    let target = destDir.appendingPathComponent(name)
                    if fileManager.fileExists(atPath: target.path) { continue }
                    do {
                        try fileManager.copyItem(at: item, to: target)
                        copiedFiles.append(name)
                    } catch {
                        NSLog("Margin sandbox migration failed to copy %@: %@", name, error.localizedDescription)
                    }
                }
            }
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

    private static func writeMarker(at url: URL, fileManager: FileManager) throws {
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date())
        try Data("\(stamp)\n".utf8).write(to: url, options: .atomic)
    }
}
