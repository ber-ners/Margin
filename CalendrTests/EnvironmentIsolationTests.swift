//
//  EnvironmentIsolationTests.swift
//  CalendrTests
//
//  Debug and Release must not share identity, data, preferences or update
//  channels. These tests run against the Debug test host.
//

import Foundation
import RxSwift
import Testing
@testable import Calendr

struct EnvironmentIsolationTests {

    @Test func debugConfigurationUsesItsOwnIdentity() {
        #expect(BuildConfig.isDebug)
        #expect(BuildConfig.bundleIdentifier == "io.github.ber-ners.Margin.debug")
        #expect(BuildConfig.appName == "Margin Dev")
        #expect(BuildConfig.dataDirectory == "MarginDev")
        #expect(BuildConfig.urlScheme == "margin-dev")
        #expect(BuildConfig.launcherPlistName == "io.github.ber-ners.Margin.debug.launcher.plist")
    }

    @Test func debugConfigurationUsesItsOwnAgentIPCPort() {
        #expect(AgentIntegrationPolicy.defaultPortForBuild == 47822)
        #expect(AgentIntegrationPolicy.defaultPort == 47821)
    }

    @Test func debugConfigurationDisablesOfficialUpdates() {
        #expect(!BuildConfig.autoUpdatesEnabled)
    }

    @Test func localStoresResolveToTheEnvironmentDataRoot() {
        let inbox = CaptureStore.defaultStorageURL
        #expect(inbox.lastPathComponent == "inbox.json")
        #expect(inbox.deletingLastPathComponent().lastPathComponent == BuildConfig.dataDirectory)
        #expect(inbox.deletingLastPathComponent().lastPathComponent != "Margin")
        #expect(BuildConfig.dataRootURL.lastPathComponent == BuildConfig.dataDirectory)
    }

    @Test func debugHostRegistersOnlyItsOwnURLScheme() throws {
        let schemes = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes")
            as? [[String: Any]]
        let registered = schemes?.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] } ?? []
        #expect(registered.contains("margin-dev"))
        #expect(!registered.contains("margin"))
        #expect(!registered.contains("calendr"))
    }

    @Test @MainActor func debugUpdaterNeverContactsTheReleaseChannel() async {
        let network = MockNetworkServiceProvider()
        var requests: [URL] = []
        network.m_dataHandler = { url in
            requests.append(url)
            return Data()
        }
        let updater = AutoUpdater(
            launchServices: MockLaunchServiceProvider(),
            localStorage: MockLocalStorageProvider(),
            notificationProvider: MockLocalNotificationProvider(),
            networkProvider: network,
            fileProvider: MockFileProvider(),
            bundleInfo: .main,
            updatesEnabled: false,
            saveModalFactory: MockSaveModalFactory()
        )
        updater.start()
        await updater.checkRelease(userInitiated: true)
        await Task.yield()
        #expect(requests.isEmpty)
        updater.stop()
    }
}
