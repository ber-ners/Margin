//
//  BuildConfig.swift
//  Calendr
//
//  Created by Paker on 27/05/2026.
//

import Foundation

enum BuildConfig {
    static var isDebug: Bool {
        #if DEBUG
            true
        #else
            false
        #endif
    }

    /// The launcher bundle ID is `<app bundle ID>.launcher` in both configurations.
    /// Deriving it from the running launcher keeps Debug and Release from ever
    /// relaunching each other's app.
    static let appBundleIdentifier: String = {
        let identifier = Bundle.main.bundleIdentifier
            ?? (isDebug ? "io.github.ber-ners.Margin.debug.launcher" : "io.github.ber-ners.Margin.launcher")
        return identifier.hasSuffix(".launcher")
            ? String(identifier.dropLast(".launcher".count))
            : identifier
    }()

    static let loggerSubsystem = appBundleIdentifier + ".launcher"
}
