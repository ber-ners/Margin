//
//  BuildConfig.swift
//  Calendr
//
//  Created by Paker on 18/02/2021.
//

import Foundation

enum BuildConfig {

    static let date = String(cString: BUILD_DATE)
    static let time = String(cString: BUILD_TIME)
    static let shortVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    static let buildNumber = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    static let appVersion = "v\(shortVersion)"
    static let bundleIdentifier = Bundle.main.bundleIdentifier ?? "io.github.ber-ners.Margin"
    static let isSandboxed = ProcessInfo.processInfo.environment.keys.contains("APP_SANDBOX_CONTAINER_ID")
    static let isPreview = ProcessInfo.processInfo.environment.keys.contains("XCODE_RUNNING_FOR_PREVIEWS")
    static let isTesting = ProcessInfo.processInfo.isTesting

    #if DEBUG
    static let isDebug = true
    static let isUITesting = CommandLine.arguments.contains("-uitest")
    #else
    static let isDebug = false
    static let isUITesting = false
    #endif

    // Environment values come from the active build configuration via Info.plist.
    // Release keeps the original identifiers, data root and update channel;
    // Debug uses its own identity so both builds can coexist without sharing data.
    static let appName: String = info("MARGINAppName") as? String ?? "Margin"
    static let dataDirectory: String = info("MARGINDataDirectory") as? String ?? "Margin"
    static let urlScheme: String = info("MARGINURLScheme") as? String ?? "margin"
    static let launcherPlistName: String =
        (info("MARGINLauncherPlistName") as? String) ?? "io.github.ber-ners.Margin.launcher.plist"
    static let autoUpdatesEnabled: Bool = (info("MARGINAutoUpdatesEnabled") as? Bool) ?? !isDebug
    static let updateSigningPublicKey: String? = {
        guard let value = info("MARGINUpdateEd25519PublicKey") as? String else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }()

    /// The single data root for every local store. Debug and Release resolve to
    /// different directories so neither build reads, migrates or deletes the
    /// other build's database, inbox, caches or backups.
    static var dataRootURL: URL = {
        let support = (try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )) ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support", isDirectory: true)
        return support.appendingPathComponent(dataDirectory, isDirectory: true)
    }()

    private static func info(_ key: String) -> Any? {
        Bundle.main.object(forInfoDictionaryKey: key)
    }
}

/// source: xctest-dynamic-overlay
extension ProcessInfo {
  fileprivate var isTesting: Bool {
    if environment.keys.contains("XCTestBundlePath") { return true }
    if environment.keys.contains("XCTestBundleInjectPath") { return true }
    if environment.keys.contains("XCTestConfigurationFilePath") { return true }
    if environment.keys.contains("XCTestSessionIdentifier") { return true }

    return arguments.contains { argument in
      let path = URL(fileURLWithPath: argument)
      return path.lastPathComponent == "swiftpm-testing-helper"
        || argument == "--testing-library"
        || path.lastPathComponent == "xctest"
        || path.pathExtension == "xctest"
    }
  }
}
