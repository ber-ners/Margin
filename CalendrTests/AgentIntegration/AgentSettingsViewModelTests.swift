//
//  AgentSettingsViewModelTests.swift
//  CalendrTests
//
//  Defaults and persistence coverage for the agent preference observers.
//  Uses only MockLocalStorageProvider, never the real user defaults store.
//

import Foundation
import RxSwift
import Testing
@testable import Calendr

@Suite("Agent Settings ViewModel")
struct AgentSettingsViewModelTests {

    private final class Harness {
        let storage: MockLocalStorageProvider
        let dateProvider: MockDateProvider
        let scheduler = HistoricalScheduler()
        let viewModel: SettingsViewModel

        init(registerDefaults: Bool = true) {
            storage = MockLocalStorageProvider()
            let calendar = Calendar.gregorian.with(locale: Locale(identifier: "en_US"))
            dateProvider = MockDateProvider(calendar: calendar, now: .make(year: 2026, month: 1, day: 1))
            if registerDefaults {
                registerDefaultPrefs(in: storage, calendar: calendar, preferredLocalizations: ["en"])
            }
            viewModel = SettingsViewModel(
                autoLauncher: MockAutoLauncher(),
                autoUpdater: MockAutoUpdater(),
                dateProvider: dateProvider,
                workspace: MockWorkspaceServiceProvider(localStorage: storage, dateProvider: dateProvider),
                localStorage: storage,
                notificationCenter: NotificationCenter(),
                scheduler: scheduler
            )
        }
    }

    @Test func cliInstallerRepairsBrokenLinksAndPreservesRegularFiles() throws {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: folder) }
        let link = folder.appendingPathComponent("marginctl")
        try manager.createSymbolicLink(atPath: link.path, withDestinationPath: "moved-app")
        let runtime = AgentIntegrationRuntime(
            localStorage: MockLocalStorageProvider(),
            tokenStore: try FileAgentTokenStore(tokenURL: folder.appendingPathComponent(".token")),
            operationStore: AgentOperationStore(database: try LocalDatabase(path: ":memory:")),
            serviceFactory: { nil }
        )
        _ = try runtime.installCLISymlink(to: folder)
        #expect(try manager.destinationOfSymbolicLink(atPath: link.path) == runtime.cliExecutablePath())
        try manager.removeItem(at: link)
        let contents = Data("existing command".utf8)
        try contents.write(to: link)
        #expect(throws: AgentServiceError.self) { _ = try runtime.installCLISymlink(to: folder) }
        #expect(try Data(contentsOf: link) == contents)
    }

    @Test func registeredDefaultsAndViewModelExposeSafeAgentConfiguration() {
        let harness = Harness()

        #expect(harness.viewModel.agentIntegrationEnabled.lastValue() == false)
        #expect(harness.viewModel.agentIntegrationAccessMode.lastValue() == "readOnly")
        #expect(harness.viewModel.agentIntegrationAllowDelete.lastValue() == false)
        #expect(harness.viewModel.agentIntegrationPort.lastValue() == AgentIntegrationPolicy.defaultPortForBuild)

        #expect(harness.storage.agentIntegrationEnabled == false)
        #expect(harness.storage.agentIntegrationAccessMode == "readOnly")
        #expect(harness.storage.agentIntegrationAllowDelete == false)
        #expect(harness.storage.agentIntegrationPort == AgentIntegrationPolicy.defaultPortForBuild)
        #expect(harness.viewModel.currentAgentIntegrationPort == AgentIntegrationPolicy.defaultPortForBuild)

        #expect(harness.storage.object(forKey: Prefs.agentIntegrationEnabled) as? Bool == false)
        #expect(harness.storage.object(forKey: Prefs.agentIntegrationAccessMode) as? String == "readOnly")
        #expect(harness.storage.object(forKey: Prefs.agentIntegrationAllowDelete) as? Bool == false)
        #expect(harness.storage.object(forKey: Prefs.agentIntegrationPort) as? Int == AgentIntegrationPolicy.defaultPortForBuild)
    }

    @Test func agentObserversPersistChangesToStorageAndPublish() {
        let harness = Harness()
        let bag = DisposeBag()

        var enabled: Bool?
        var mode: String?
        var allowDelete: Bool?
        var port: Int?
        harness.viewModel.agentIntegrationEnabled.bind { enabled = $0 }.disposed(by: bag)
        harness.viewModel.agentIntegrationAccessMode.bind { mode = $0 }.disposed(by: bag)
        harness.viewModel.agentIntegrationAllowDelete.bind { allowDelete = $0 }.disposed(by: bag)
        harness.viewModel.agentIntegrationPort.bind { port = $0 }.disposed(by: bag)

        #expect(enabled == false)
        #expect(mode == "readOnly")
        #expect(allowDelete == false)
        #expect(port == AgentIntegrationPolicy.defaultPortForBuild)

        harness.viewModel.toggleAgentIntegrationEnabled.onNext(true)
        harness.viewModel.agentIntegrationAccessModeObserver.onNext("readWrite")
        harness.viewModel.toggleAgentIntegrationAllowDelete.onNext(true)
        harness.viewModel.agentIntegrationPortObserver.onNext(51234)

        #expect(enabled == true)
        #expect(mode == "readWrite")
        #expect(allowDelete == true)
        #expect(port == 51234)
        #expect(harness.storage.agentIntegrationEnabled == true)
        #expect(harness.storage.agentIntegrationAccessMode == "readWrite")
        #expect(harness.storage.agentIntegrationAllowDelete == true)
        #expect(harness.storage.agentIntegrationPort == 51234)
        #expect(harness.viewModel.currentAgentIntegrationPort == 51234)
        #expect(harness.storage.object(forKey: Prefs.agentIntegrationPort) as? Int == 51234)

        harness.viewModel.toggleAgentIntegrationEnabled.onNext(false)
        harness.viewModel.agentIntegrationAccessModeObserver.onNext("readOnly")
        harness.viewModel.toggleAgentIntegrationAllowDelete.onNext(false)
        harness.viewModel.agentIntegrationPortObserver.onNext(AgentIntegrationPolicy.defaultPortForBuild)

        #expect(enabled == false)
        #expect(mode == "readOnly")
        #expect(allowDelete == false)
        #expect(port == AgentIntegrationPolicy.defaultPortForBuild)
        #expect(harness.storage.agentIntegrationEnabled == false)
    }

    @Test(arguments: [
        (0, 1024),
        (1, 1024),
        (1023, 1024),
        (1024, 1024),
        (65535, 65535),
        (65536, 65535),
        (Int.max, 65535),
        (-1, 1024)
    ])
    func portObserverClampsInvalidValues(input: Int, expected: Int) {
        let harness = Harness()
        harness.viewModel.agentIntegrationPortObserver.onNext(input)
        #expect(harness.viewModel.agentIntegrationPort.lastValue() == expected)
        #expect(harness.viewModel.currentAgentIntegrationPort == expected)
        #expect(harness.storage.agentIntegrationPort == expected)
        #expect(harness.storage.object(forKey: Prefs.agentIntegrationPort) as? Int == expected)
    }

    @Test(arguments: [
        (80, AgentIntegrationPolicy.defaultPortForBuild),
        (70000, AgentIntegrationPolicy.defaultPortForBuild),
        (-10, AgentIntegrationPolicy.defaultPortForBuild)
    ])
    func storedPortFallsBackToDefaultWhenOutOfRange(stored: Int, expected: Int) {
        let storage = MockLocalStorageProvider()
        registerDefaultPrefs(in: storage, preferredLocalizations: ["en"])
        storage.set(stored, forKey: Prefs.agentIntegrationPort)
        #expect(storage.agentIntegrationPort == expected)
    }

    @Test func agentPreferencesAreReadBackFromExistingStorage() {
        let storage = MockLocalStorageProvider()
        registerDefaultPrefs(in: storage, preferredLocalizations: ["en"])
        storage.agentIntegrationEnabled = true
        storage.agentIntegrationAccessMode = "readWrite"
        storage.agentIntegrationAllowDelete = true
        storage.agentIntegrationPort = 50123

        let harness = Harness(registerDefaults: false)
        let existing = SettingsViewModel(
            autoLauncher: MockAutoLauncher(),
            autoUpdater: MockAutoUpdater(),
            dateProvider: harness.dateProvider,
            workspace: MockWorkspaceServiceProvider(localStorage: storage, dateProvider: harness.dateProvider),
            localStorage: storage,
            notificationCenter: NotificationCenter(),
            scheduler: harness.scheduler
        )

        #expect(existing.agentIntegrationEnabled.lastValue() == true)
        #expect(existing.agentIntegrationAccessMode.lastValue() == "readWrite")
        #expect(existing.agentIntegrationAllowDelete.lastValue() == true)
        #expect(existing.agentIntegrationPort.lastValue() == 50123)
    }
}
