//
//  main.swift
//  CalendrLauncher
//
//  Created by Paker on 27/05/2026.
//

import AppKit
import OSLog

let logger = Logger(subsystem: BuildConfig.loggerSubsystem, category: "main")

func isTargetApp(at url: URL) -> Bool {
    if BuildConfig.isDebug {
        !url.pathComponents.contains("Applications")
    } else {
        url.pathComponents.contains("Applications")
    }
}

func getRunningApp() -> NSRunningApplication? {
    if let app = NSRunningApplication.runningApplications(withBundleIdentifier: BuildConfig.appBundleIdentifier).first {
        logger.log("Margin is already running.")
        return app
    }
    return nil
}

func hostApplicationURL() -> URL? {
    // The launcher lives in <app>/Contents/MacOS. Prefer its own host when
    // multiple copies are registered or the app is outside /Applications.
    let host = Bundle.main.bundleURL
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    if host.pathExtension == "app", Bundle(url: host)?.bundleIdentifier == BuildConfig.appBundleIdentifier {
        return host
    }
    return NSWorkspace.shared.urlsForApplications(withBundleIdentifier: BuildConfig.appBundleIdentifier)
        .first(where: isTargetApp(at:))
}

func launchApp() async throws -> NSRunningApplication {
    guard let appURL = hostApplicationURL() else {
        logger.error("Invalid URL: Margin app could not be found.")
        throw URLError(.resourceUnavailable)
    }
    logger.log("Relaunching Margin from: \(appURL.path, privacy: .private)")

    return try await NSWorkspace.shared.openApplication(at: appURL, configuration: .init())
}

func main() async throws {

    let app = if let app = getRunningApp() { app } else { try await launchApp() }

    logger.log("Waiting for termination...")

    let (termination, signal) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    let observation = app.observe(\.isTerminated, options: [.initial, .new]) { _, change in
        if change.newValue == true { signal.yield(()) }
    }
    defer { observation.invalidate() }

    var iterator = termination.makeAsyncIterator()
    _ = await iterator.next()
    logger.log("Margin has terminated.")
}

try await main()
