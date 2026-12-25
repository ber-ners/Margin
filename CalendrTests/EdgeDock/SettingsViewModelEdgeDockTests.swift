//
//  SettingsViewModelEdgeDockTests.swift
//  CalendrTests
//

import Foundation
import RxSwift
import Testing
@testable import Calendr

struct SettingsViewModelEdgeDockTests {

    @Test func edgeDockDefaultsForEnglishLocalization() {
        let harness = Harness()

        #expect(harness.viewModel.edgeDockEnabled.lastValue() == true)
        #expect(harness.viewModel.edgeDockShowLunar.lastValue() == false)
        #expect(harness.viewModel.edgeDockShowUndatedReminders.lastValue() == false)
        #expect(harness.viewModel.edgeDockEnabledModules.lastValue() == ["date", "tasks", "events", "pomodoro"])
        #expect(harness.viewModel.edgeDockMode.lastValue() == EdgeDockMode.autoHide.rawValue)
        #expect(harness.viewModel.edgeDockSide.lastValue() == EdgeDockSide.right.rawValue)
        #expect(harness.viewModel.edgeDockSize.lastValue() == EdgeDockSize.medium.rawValue)

        #expect(harness.storage.edgeDockEnabled == true)
        #expect(harness.storage.edgeDockShowLunar == false)
        #expect(harness.storage.edgeDockShowUndatedReminders == false)
        #expect(harness.storage.edgeDockEnabledModules == ["date", "tasks", "events", "pomodoro"])
    }

    @Test func moduleSelectionUsesActiveDockOrderWhenTogglingPomodoro() {
        let harness = Harness()
        #expect(EdgeDockModuleKind.activeDockCases == [.date, .tasks, .events, .pomodoro])

        harness.viewModel.edgeDockEnabledModulesObserver.onNext(["pomodoro", "events", "tasks", "date", "other"])
        let disabled = EdgeDockSettingsViewController.enabledModules(
            harness.storage.edgeDockEnabledModules, updating: .pomodoro, isEnabled: false
        )
        harness.viewModel.edgeDockEnabledModulesObserver.onNext(disabled)
        #expect(harness.storage.edgeDockEnabledModules == ["date", "tasks", "events", "other"])

        let enabled = EdgeDockSettingsViewController.enabledModules(
            harness.storage.edgeDockEnabledModules, updating: .pomodoro, isEnabled: true
        )
        harness.viewModel.edgeDockEnabledModulesObserver.onNext(enabled)
        #expect(harness.storage.edgeDockEnabledModules == ["date", "tasks", "events", "pomodoro", "other"])
    }

    @Test(arguments: [
        (["date", "tasks", "events", "inbox", "quickAdd"], ["date", "tasks", "events", "pomodoro"]),
        (["events", "inbox", "date", "tasks", "quickAdd"], ["events", "tasks", "date"]),
        (["pomodoro", "quickAdd", "events"], ["pomodoro", "tasks", "events"]),
        (["events", "date"], ["events", "date"]),
        ([], [])
    ])
    func edgeDockModuleMigrationPreservesCustomOrderAndSelections(legacy: [String], expected: [String]) {
        let storage = MockLocalStorageProvider()
        storage.edgeDockEnabledModules = legacy

        registerDefaultPrefs(in: storage, preferredLocalizations: ["en"])
        #expect(storage.edgeDockEnabledModules == expected)
        registerDefaultPrefs(in: storage, preferredLocalizations: ["en"])
        #expect(storage.edgeDockEnabledModules == expected)
    }

    @Test func edgeDockShowLunarDefaultFollowsLocalizationAndKeepsExplicitPreference() {
        let chinese = Harness(preferredLocalizations: ["zh"])
        #expect(chinese.viewModel.edgeDockShowLunar.lastValue() == true)
        #expect(chinese.storage.edgeDockShowLunar == true)
        #expect(chinese.viewModel.edgeDockEnabled.lastValue() == true)
        #expect(chinese.viewModel.edgeDockShowUndatedReminders.lastValue() == false)

        let storage = MockLocalStorageProvider()
        storage.edgeDockShowLunar = false
        registerDefaultPrefs(in: storage, preferredLocalizations: ["zh"])

        let overridden = Harness(preferredLocalizations: ["zh"], storage: storage, registerDefaults: false)
        #expect(overridden.viewModel.edgeDockShowLunar.lastValue() == false)
        #expect(overridden.storage.edgeDockShowLunar == false)
    }

    @Test func edgeDockToggleObservablesPersistToStorage() {
        let harness = Harness()
        let bag = DisposeBag()

        var enabled: Bool?
        var showLunar: Bool?
        var showUndated: Bool?
        harness.viewModel.edgeDockEnabled.bind { enabled = $0 }.disposed(by: bag)
        harness.viewModel.edgeDockShowLunar.bind { showLunar = $0 }.disposed(by: bag)
        harness.viewModel.edgeDockShowUndatedReminders.bind { showUndated = $0 }.disposed(by: bag)

        #expect(enabled == true)
        #expect(showLunar == false)
        #expect(showUndated == false)

        harness.viewModel.toggleEdgeDockEnabled.onNext(false)
        harness.viewModel.toggleEdgeDockShowLunar.onNext(true)
        harness.viewModel.toggleEdgeDockShowUndatedReminders.onNext(true)

        #expect(enabled == false)
        #expect(showLunar == true)
        #expect(showUndated == true)
        #expect(harness.storage.edgeDockEnabled == false)
        #expect(harness.storage.edgeDockShowLunar == true)
        #expect(harness.storage.edgeDockShowUndatedReminders == true)
        #expect(harness.storage.object(forKey: Prefs.edgeDockEnabled) as? Bool == false)
        #expect(harness.storage.object(forKey: Prefs.edgeDockShowLunar) as? Bool == true)
        #expect(harness.storage.object(forKey: Prefs.edgeDockShowUndatedReminders) as? Bool == true)

        harness.viewModel.toggleEdgeDockEnabled.onNext(true)
        harness.viewModel.toggleEdgeDockShowUndatedReminders.onNext(false)

        #expect(enabled == true)
        #expect(showUndated == false)
        #expect(harness.storage.edgeDockEnabled == true)
        #expect(harness.storage.edgeDockShowUndatedReminders == false)
    }

    @Test func edgeDockEnabledModulesUpdatesAndPersists() {
        let harness = Harness()
        let bag = DisposeBag()

        var modules: [String]?
        harness.viewModel.edgeDockEnabledModules.bind { modules = $0 }.disposed(by: bag)
        #expect(modules == ["date", "tasks", "events", "pomodoro"])

        harness.viewModel.edgeDockEnabledModulesObserver.onNext(["date", "pomodoro"])
        #expect(modules == ["date", "pomodoro"])
        #expect(harness.storage.edgeDockEnabledModules == ["date", "pomodoro"])
        #expect(harness.storage.stringArray(forKey: Prefs.edgeDockEnabledModules) == ["date", "pomodoro"])

        harness.viewModel.edgeDockEnabledModulesObserver.onNext([])
        #expect(modules == [])
        #expect(harness.storage.edgeDockEnabledModules == [])
    }

    @Test func edgeDockModeSideAndSizeObservablesUpdateFromToggles() {
        let harness = Harness()
        let bag = DisposeBag()

        var mode: String?
        var side: String?
        var size: String?
        harness.viewModel.edgeDockMode.bind { mode = $0 }.disposed(by: bag)
        harness.viewModel.edgeDockSide.bind { side = $0 }.disposed(by: bag)
        harness.viewModel.edgeDockSize.bind { size = $0 }.disposed(by: bag)

        harness.viewModel.edgeDockModeObserver.onNext(EdgeDockMode.always.rawValue)
        harness.viewModel.edgeDockSideObserver.onNext(EdgeDockSide.left.rawValue)
        harness.viewModel.edgeDockSizeObserver.onNext(EdgeDockSize.large.rawValue)

        #expect(mode == EdgeDockMode.always.rawValue)
        #expect(side == EdgeDockSide.left.rawValue)
        #expect(size == EdgeDockSize.large.rawValue)
        #expect(harness.storage.edgeDockMode == EdgeDockMode.always.rawValue)
        #expect(harness.storage.edgeDockSide == EdgeDockSide.left.rawValue)
        #expect(harness.storage.edgeDockSize == EdgeDockSize.large.rawValue)
    }

    @Test func edgeDockSettingsAreReadBackFromExistingStorage() {
        let storage = MockLocalStorageProvider()
        registerDefaultPrefs(in: storage, preferredLocalizations: ["en"])
        storage.edgeDockEnabled = false
        storage.edgeDockShowUndatedReminders = true
        storage.edgeDockEnabledModules = ["tasks", "events"]

        let harness = Harness(storage: storage, registerDefaults: false)

        #expect(harness.viewModel.edgeDockEnabled.lastValue() == false)
        #expect(harness.viewModel.edgeDockShowUndatedReminders.lastValue() == true)
        #expect(harness.viewModel.edgeDockEnabledModules.lastValue() == ["tasks", "events"])
    }

    @Test func edgeDockSettingsPersistThroughIsolatedUserDefaults() throws {
        let suiteName = "CalendrTests.EdgeDockSettings.\(UUID().uuidString)"
        let suite = try #require(UserDefaults(suiteName: suiteName))
        defer { suite.removePersistentDomain(forName: suiteName) }

        // Do not call registerDefaultPrefs here: UserDefaults' registration domain is
        // process-wide and would race with other suites' migration tests.
        let provider = LocalStorageProvider(storage: suite)
        provider.edgeDockEnabled = true
        provider.edgeDockShowLunar = false
        provider.edgeDockShowUndatedReminders = true
        provider.edgeDockEnabledModules = ["date", "events"]

        let second = LocalStorageProvider(storage: suite)
        #expect(second.edgeDockEnabled == true)
        #expect(second.edgeDockShowLunar == false)
        #expect(second.edgeDockShowUndatedReminders == true)
        #expect(second.edgeDockEnabledModules == ["date", "events"])

        let dateProvider = MockDateProvider(calendar: .gregorian.with(locale: Locale(identifier: "en_US")))
        let viewModel = SettingsViewModel(
            autoLauncher: MockAutoLauncher(),
            autoUpdater: MockAutoUpdater(),
            dateProvider: dateProvider,
            workspace: MockWorkspaceServiceProvider(localStorage: second),
            localStorage: second,
            notificationCenter: NotificationCenter(),
            scheduler: HistoricalScheduler()
        )

        #expect(viewModel.edgeDockEnabled.lastValue() == true)
        #expect(viewModel.edgeDockShowUndatedReminders.lastValue() == true)
        #expect(viewModel.edgeDockEnabledModules.lastValue() == ["date", "events"])

        viewModel.toggleEdgeDockEnabled.onNext(false)
        #expect(LocalStorageProvider(storage: suite).edgeDockEnabled == false)
    }

    @Test func edgeDockStyleDefaultsToLiquidGlassAndPersistsAcrossSwitches() {
        let harness = Harness()
        let bag = DisposeBag()

        var observed: EdgeDockStyle?
        harness.viewModel.edgeDockStyle.bind { observed = $0 }.disposed(by: bag)

        #expect(observed == .liquidGlass)
        #expect(harness.storage.edgeDockStyle == EdgeDockStyle.liquidGlass.rawValue)

        harness.viewModel.edgeDockStyleObserver.onNext(.frosted)
        #expect(observed == .frosted)
        #expect(harness.storage.edgeDockStyle == EdgeDockStyle.frosted.rawValue)

        harness.viewModel.edgeDockStyleObserver.onNext(.liquidGlass)
        #expect(observed == .liquidGlass)
        #expect(harness.storage.edgeDockStyle == EdgeDockStyle.liquidGlass.rawValue)
    }
}

private final class Harness {
    let storage: MockLocalStorageProvider
    let dateProvider: MockDateProvider
    let scheduler = HistoricalScheduler()
    let viewModel: SettingsViewModel

    init(
        preferredLocalizations: [String] = ["en"],
        storage: MockLocalStorageProvider? = nil,
        registerDefaults: Bool = true
    ) {
        self.storage = storage ?? MockLocalStorageProvider()
        let calendar = Calendar.gregorian.with(locale: Locale(identifier: "en_US"))
        dateProvider = MockDateProvider(calendar: calendar, now: .make(year: 2026, month: 1, day: 1))
        if registerDefaults {
            registerDefaultPrefs(in: self.storage, calendar: calendar, preferredLocalizations: preferredLocalizations)
        }

        viewModel = SettingsViewModel(
            autoLauncher: MockAutoLauncher(),
            autoUpdater: MockAutoUpdater(),
            dateProvider: dateProvider,
            workspace: MockWorkspaceServiceProvider(localStorage: self.storage, dateProvider: dateProvider),
            localStorage: self.storage,
            notificationCenter: NotificationCenter(),
            scheduler: scheduler
        )
    }
}
