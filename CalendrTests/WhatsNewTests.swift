//
//  WhatsNewTests.swift
//  CalendrTests
//

import AppKit
import Foundation
import Testing
@testable import Calendr

@Suite("What's New", .serialized)
struct WhatsNewTests {

    @Test func semVerParsingAndOrdering_handlesPrefixesAndMultiDigitComponents() throws {
        let v050 = try #require(WhatsNewSemVer(raw: "0.5.0"))
        let v060 = try #require(WhatsNewSemVer(raw: "v0.6.0"))
        let v010 = try #require(WhatsNewSemVer(raw: "margin-v0.10.0"))
        let v060rc = try #require(WhatsNewSemVer(raw: "margin-v0.6.0-rc.1"))
        let v12 = try #require(WhatsNewSemVer(raw: "1.2"))

        #expect(v050 < v060)
        #expect(v060 < v010)
        #expect(v060 == v060rc)
        #expect(v010.normalizedString == "0.10.0")
        #expect(v010.displayTag == "v0.10.0")
        #expect(v12.normalizedString == "1.2.0")
        #expect(WhatsNewSemVer(raw: "not-a-version") == nil)
    }

    @Test func launchPolicy_seedsFreshInstallSilentlyAndPresentsOnlyOnUpgrades() {
        // Brand-new installation: seed silently so First-Run Onboarding owns the welcome experience.
        #expect(
            WhatsNewPolicy.evaluateLaunch(
                currentVersion: "0.6.0",
                lastSeenVersion: nil,
                justUpdatedVersion: nil,
                isFreshWorkspace: true,
                isTesting: false,
                isUITesting: false,
                isPreview: false
            ) == .seedCurrentVersionWithoutPresenting("0.6.0")
        )

        // Existing user upgrading from a version prior to What's New support.
        #expect(
            WhatsNewPolicy.evaluateLaunch(
                currentVersion: "0.6.0",
                lastSeenVersion: nil,
                justUpdatedVersion: nil,
                isFreshWorkspace: false,
                isTesting: false,
                isUITesting: false,
                isPreview: false
            ) == .present(version: "0.6.0")
        )

        // Explicit AutoUpdater relaunch always presents even if lastSeen matched somehow.
        #expect(
            WhatsNewPolicy.evaluateLaunch(
                currentVersion: "0.6.0",
                lastSeenVersion: "0.6.0",
                justUpdatedVersion: "v0.6.0",
                isFreshWorkspace: true,
                isTesting: false,
                isUITesting: false,
                isPreview: false
            ) == .present(version: "0.6.0")
        )

        // Manual DMG upgrade from 0.6.0 -> 0.7.0 presents once.
        #expect(
            WhatsNewPolicy.evaluateLaunch(
                currentVersion: "0.7.0",
                lastSeenVersion: "0.6.0",
                justUpdatedVersion: nil,
                isFreshWorkspace: false,
                isTesting: false,
                isUITesting: false,
                isPreview: false
            ) == .present(version: "0.7.0")
        )

        // Repeated launches on the same version skip.
        #expect(
            WhatsNewPolicy.evaluateLaunch(
                currentVersion: "0.7.0",
                lastSeenVersion: "0.7.0",
                justUpdatedVersion: nil,
                isFreshWorkspace: false,
                isTesting: false,
                isUITesting: false,
                isPreview: false
            ) == .skip
        )

        // Downgrade skips cleanly.
        #expect(
            WhatsNewPolicy.evaluateLaunch(
                currentVersion: "0.5.0",
                lastSeenVersion: "0.6.0",
                justUpdatedVersion: nil,
                isFreshWorkspace: false,
                isTesting: false,
                isUITesting: false,
                isPreview: false
            ) == .skip
        )

        // Testing / UI testing / Previews always skip.
        #expect(
            WhatsNewPolicy.evaluateLaunch(
                currentVersion: "0.7.0",
                lastSeenVersion: "0.6.0",
                justUpdatedVersion: "v0.7.0",
                isFreshWorkspace: false,
                isTesting: true,
                isUITesting: false,
                isPreview: false
            ) == .skip
        )
    }

    @Test func releaseResolver_attachesCachedNotesToCuratedAndSynthesizesFutureRelease() throws {
        // 1. Matching cached payload attaches Markdown notes onto curated 0.6.0 release.
        let cached060 = Data(
            """
            {"tag_name":"margin-v0.6.0","body":"## Added\\n- Native Liquid Glass","html_url":"https://github.com/ber-ners/Margin/releases/tag/margin-v0.6.0"}
            """.utf8
        )
        let resolved060 = WhatsNewReleaseResolver.resolve(currentVersion: "0.6.0", cachedReleaseData: cached060)
        #expect(resolved060.selectedVersion == "0.6.0")
        let entry060 = try #require(resolved060.releases.first(where: { $0.version == "0.6.0" }))
        #expect(!entry060.features.isEmpty)
        #expect(entry060.releaseNotesMarkdown?.contains("Native Liquid Glass") == true)

        // 2. Future uncurated version (0.8.0) synthesizes top release backed by cached GitHub Markdown.
        let cached080 = Data(
            """
            {"tag_name":"margin-v0.8.0","body":"### Added\\n- Native What's New screen","html_url":"https://github.com/ber-ners/Margin/releases/tag/margin-v0.8.0"}
            """.utf8
        )
        let resolved080 = WhatsNewReleaseResolver.resolve(currentVersion: "0.8.0", cachedReleaseData: cached080)
        #expect(resolved080.selectedVersion == "0.8.0")
        #expect(resolved080.releases.first?.version == "0.8.0")
        #expect(resolved080.releases.first?.features.isEmpty == true)
        #expect(resolved080.releases.first?.releaseNotesMarkdown?.contains("Native What's New screen") == true)
        // Earlier curated highlights (0.7.1 & 0.6.0) remain browsable in the switcher.
        #expect(resolved080.releases.contains(where: { $0.version == "0.7.1" }))
        #expect(resolved080.releases.contains(where: { $0.version == "0.6.0" }))

        // 3. Debug build (0.1.0) older than curated entries falls back to the latest curated entry (0.7.1).
        let resolvedDebug = WhatsNewReleaseResolver.resolve(currentVersion: "0.1.0", cachedReleaseData: Data("corrupt".utf8))
        #expect(resolvedDebug.selectedVersion == "0.7.1")
    }

    @Test @MainActor func windowAndViewController_renderCuratedAndMarkdownReleasesAndDispatchActions() throws {
        _ = NSApplication.shared

        let cached080 = Data(
            """
            {"tag_name":"margin-v0.8.0","body":"### Added\\n- Native What's New window","html_url":"https://github.com/ber-ners/Margin/releases/tag/margin-v0.8.0"}
            """.utf8
        )
        let resolved = WhatsNewReleaseResolver.resolve(currentVersion: "0.8.0", cachedReleaseData: cached080)

        let appearance = MockAppearanceSettings(workspaceAppearance: .just(.liquidGlass))
        let controller = WhatsNewWindowController(
            releases: resolved.releases,
            initialVersion: resolved.selectedVersion,
            appearanceSettings: appearance
        )

        var receivedActions: [WhatsNewAction] = []
        controller.onAction = { receivedActions.append($0) }

        controller.window?.layoutIfNeeded()
        #expect(controller.contentVC.selectedVersion == "0.8.0")

        // Switch to curated 0.6.0 and verify borderless feature rows span full width + deep-link button works.
        controller.contentVC.selectRelease(version: "0.6.0")
        controller.window?.layoutIfNeeded()
        #expect(controller.contentVC.selectedVersion == "0.6.0")

        func findView(in view: NSView, identifier: String) -> NSView? {
            if view.accessibilityIdentifier() == identifier { return view }
            for sub in view.subviews {
                if let hit = findView(in: sub, identifier: identifier) { return hit }
            }
            return nil
        }

        let row = try #require(
            findView(in: controller.contentVC.view, identifier: "whatsNew.row.0.6.0.liquidGlass")
        )
        // Borderless editorial row: no boxed border, and summary spans full reading width (> 360pt).
        #expect((row.layer?.borderWidth ?? 0) == 0)
        let widestSummary = row.subviews.compactMap { $0 as? NSTextField }.map(\.frame.width).max() ?? 0
        #expect(widestSummary > 360)

        let actionButton = try #require(
            findView(in: controller.contentVC.view, identifier: "whatsNew.action.0.6.0.liquidGlass") as? NSControl
        )
        actionButton.performClick(nil)
        #expect(receivedActions == [.openAppearanceSettings])

        let githubButton = try #require(
            findView(in: controller.contentVC.view, identifier: "whatsNew.githubButton") as? NSControl
        )
        githubButton.performClick(nil)
        #expect(receivedActions.last == .openReleaseURL(WhatsNewCatalog.releaseURL(for: "0.6.0")))

        // Exercise both Dark and Light appearance theme passes cleanly.
        controller.window?.appearance = NSAppearance(named: .darkAqua)
        controller.contentVC.applyTheme()
        controller.window?.appearance = NSAppearance(named: .aqua)
        controller.contentVC.applyTheme()
        #expect(controller.window?.collectionBehavior.contains(.fullScreenAuxiliary) == true)
    }

    @Test func postUpdateRelaunchChain_triggersWhatsNewFromAutoUpdaterFlag() throws {
        let storage = MockLocalStorageProvider()
        storage.updatedVersion = BuildConfig.appVersion
        storage.lastSeenWhatsNewVersion = BuildConfig.shortVersion

        let updater = AutoUpdater(
            launchServices: MockLaunchServiceProvider(),
            localStorage: storage,
            notificationProvider: MockLocalNotificationProvider(),
            networkProvider: MockNetworkServiceProvider(),
            fileProvider: MockFileProvider(),
            bundleInfo: .main,
            updatesEnabled: true
        )

        #expect(storage.updatedVersion == nil)
        #expect(updater.justUpdatedVersion == BuildConfig.appVersion)

        let decision = WhatsNewPolicy.evaluateLaunch(
            currentVersion: BuildConfig.shortVersion,
            lastSeenVersion: storage.lastSeenWhatsNewVersion,
            justUpdatedVersion: updater.justUpdatedVersion,
            isFreshWorkspace: false,
            isTesting: false,
            isUITesting: false,
            isPreview: false
        )
        #expect(decision == .present(version: WhatsNewSemVer.normalized(BuildConfig.shortVersion)))
    }

    @Test @MainActor func windowController_invokesOnCloseWhenDismissedOrClosed() {
        _ = NSApplication.shared
        let resolved = WhatsNewReleaseResolver.resolve(currentVersion: "0.7.1", cachedReleaseData: nil)
        let controller = WhatsNewWindowController(
            releases: resolved.releases,
            initialVersion: resolved.selectedVersion,
            appearanceSettings: MockAppearanceSettings(workspaceAppearance: .just(.opaque))
        )
        var closeCount = 0
        controller.onClose = { closeCount += 1 }
        controller.dismiss()
        #expect(closeCount == 1)
        controller.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: controller.window))
        #expect(closeCount == 2)
    }
}
