//
//  AppDelegate.swift
//  Calendr
//
//  Created by Paker on 24/12/20.
//

import Cocoa
import RxSwift

class AppDelegate: NSObject, NSApplicationDelegate {

    var viewController: MainViewController?
    private var edgeDockController: EdgeDockController?
    private var agentIntegrationRuntime: AgentIntegrationRuntime?
    private var localNotificationScheduler: LocalNotificationScheduler?
    private var isShowingPersistenceAlert = false

    private let deeplink = BehaviorSubject<URL?>(value: nil)

    private let disposeBag = DisposeBag()

    private let skipReopen = BehaviorSubject(value: false)

    func applicationDidFinishLaunching(_ notification: Notification) {

        guard !BuildConfig.isTesting, !BuildConfig.isPreview else { return }

        #if DEBUG
        guard !BuildConfig.isUITesting else {
            viewController = MockMainViewController()
            return
        }
        #endif

        let appLaunch = startSentry()
        defer { appLaunch?.finish() }

        let localStorage = LocalStorageProvider.shared
        let notificationCenter = NotificationCenter.default
        let distributedNotificationCenter = DistributedNotificationCenter.default()
        let fileProvider = FileProvider()

        // ensure prefs are loaded after an update
        localStorage.synchronize()

        registerDefaultPrefs(in: localStorage)

        setInitialStatusItemPositions(in: localStorage)

        let launchServices: LaunchServiceProviding = LaunchServiceProvider()
        let autoLauncher = AutoLauncher(launchServices: launchServices, localStorage: localStorage)
        let dateProvider = DateProvider(notificationCenter: notificationCenter, localStorage: localStorage)
        let workspace = Workspace(localStorage: localStorage, dateProvider: dateProvider)
        let notificationProvider = LocalNotificationProvider()
        let sharedNetworkProvider = NetworkServiceProvider(session: .shared)
        let ephemeralNetworkProvider = NetworkServiceProvider(session: .init(configuration: .ephemeral))

        let database: LocalDatabase
        let localWorkspaceStore: LocalWorkspaceStore
        let captureStore: SQLiteCaptureStore
        #if DEBUG
        let debugDBPath = ProcessInfo.processInfo.environment["MARGIN_DEBUG_DB_PATH"].flatMap { $0.isEmpty ? nil : $0 }
        let legacyInboxURL: URL? = debugDBPath == nil ? CaptureStore.defaultStorageURL : nil
        #else
        let debugDBPath: String? = nil
        let legacyInboxURL: URL? = CaptureStore.defaultStorageURL
        #endif
        do {
            if let debugDBPath {
                database = try LocalDatabase(url: URL(fileURLWithPath: debugDBPath))
            } else {
                database = try LocalDatabase()
            }
            localWorkspaceStore = try LocalWorkspaceStore(database: database, now: { dateProvider.now })
            // Quick Capture shares the workspace database so conversions commit
            // atomically and the legacy JSON inbox is migrated on first launch.
            captureStore = SQLiteCaptureStore(
                database: database,
                legacyInboxURL: legacyInboxURL,
                dateProvider: dateProvider
            )
        } catch {
            presentCriticalDatabaseError(error)
            return
        }

        let calendarService = LocalCalendarServiceProvider(store: localWorkspaceStore, dateProvider: dateProvider)
        let workspaceDataProvider = LocalWorkspaceDataAdapter(store: localWorkspaceStore)
        let focusStore = FocusStore(store: localWorkspaceStore)
        let timeAnalyticsService = TimeAnalyticsService(
            focusStore: focusStore,
            dataProvider: workspaceDataProvider,
            dateProvider: dateProvider
        )
        let pomodoroTimer = PomodoroTimer(recorder: focusStore)

        let tokenStore: AgentTokenStoring
        #if DEBUG
        if let debugDBPath {
            let debugTokenURL = URL(fileURLWithPath: debugDBPath)
                .deletingLastPathComponent()
                .appendingPathComponent(".agent-token")
            tokenStore = (try? FileAgentTokenStore(tokenURL: debugTokenURL)) ?? fallbackTokenStore()
        } else {
            tokenStore = (try? FileAgentTokenStore()) ?? fallbackTokenStore()
        }
        #else
        tokenStore = (try? FileAgentTokenStore()) ?? fallbackTokenStore()
        #endif
        let captureConverter = CaptureConverter(
            calendarService: calendarService,
            sqliteCaptureStore: captureStore,
            localWorkspaceStore: localWorkspaceStore,
            dateProvider: dateProvider
        )
        setUpPersistenceErrorAlerts(
            pomodoroTimer: pomodoroTimer,
            focusStore: focusStore,
            captureStore: captureStore
        )

        let notificationScheduler = LocalNotificationScheduler(
            notifications: notificationProvider,
            store: localWorkspaceStore,
            dateProvider: dateProvider
        )
        localNotificationScheduler = notificationScheduler
        Task {
            await notificationScheduler.start()
        }

        let operationStore = AgentOperationStore(database: database)
        let agentService = MarginAgentService(
            localWorkspaceStore: localWorkspaceStore,
            captureStore: captureStore,
            focusStore: focusStore,
            dateProvider: dateProvider,
            operationStore: operationStore,
            policyProvider: { [weak self] in self?.agentIntegrationRuntime?.currentPolicy() ?? AgentIntegrationPolicy() }
        )
        let runtime = AgentIntegrationRuntime(
            localStorage: localStorage,
            tokenStore: tokenStore,
            operationStore: operationStore,
            serviceFactory: { agentService }
        )
        agentIntegrationRuntime = runtime

        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        func debugBool(_ key: String) -> Bool? {
            guard let value = env[key] else { return nil }
            switch value.lowercased() {
            case "1", "true": return true
            case "0", "false": return false
            default: return nil
            }
        }
        let enabledOverride = debugBool("MARGIN_DEBUG_AGENT_ENABLED")
        let portOverride = env["MARGIN_DEBUG_AGENT_PORT"].flatMap(Int.init)
        let tokenOverride = env["MARGIN_DEBUG_AGENT_TOKEN"].flatMap { $0.isEmpty ? nil : $0 }
        let modeOverride = env["MARGIN_DEBUG_AGENT_ACCESS_MODE"].flatMap(AgentAccessMode.init(rawValue:))
        let deleteOverride = debugBool("MARGIN_DEBUG_AGENT_ALLOW_DELETE")
        if enabledOverride != nil || portOverride != nil || tokenOverride != nil ||
           modeOverride != nil || deleteOverride != nil {
            runtime.applyDebugOverrides(
                enabled: enabledOverride, port: portOverride, token: tokenOverride,
                accessMode: modeOverride, allowDelete: deleteOverride
            )
        }
        #endif
        runtime.startObservingPreferences()
        runtime.startIfEnabled()

        let autoUpdater = AutoUpdater(
            launchServices: launchServices,
            localStorage: localStorage,
            notificationProvider: notificationProvider,
            networkProvider: ephemeralNetworkProvider,
            fileProvider: fileProvider,
            bundleInfo: .main
        )

        viewController = MainViewController(
            deeplink: deeplink.skipNil(),
            launchServices: launchServices,
            autoLauncher: autoLauncher,
            autoUpdater: autoUpdater,
            workspace: workspace,
            calendarService: calendarService,
            workspaceDataProvider: workspaceDataProvider,
            focusStore: focusStore,
            timeAnalyticsService: timeAnalyticsService,
            pomodoroTimer: pomodoroTimer,
            geocoder: GeocodeServiceProvider(),
            weatherService: WeatherServiceProvider(dateProvider: dateProvider),
            dateProvider: dateProvider,
            screenProvider: ScreenProvider(
                notificationCenter: notificationCenter,
                distributedNotificationCenter: distributedNotificationCenter,
                scheduler: MainScheduler.instance
            ),
            notificationProvider: notificationProvider,
            networkProvider: sharedNetworkProvider,
            localStorage: localStorage,
            notificationCenter: notificationCenter,
            fileProvider: fileProvider,
            agentIntegration: runtime
        )

        setUpEditShortcuts()
        setUpResignFocus()

        edgeDockController = viewController?.makeEdgeDockController(
            scheduler: MainScheduler.instance,
            refreshScheduler: MainScheduler.instance,
            captureStore: captureStore,
            captureConverter: captureConverter
        )

        notificationProvider.notificationTap
            .map(true)
            .bind(to: skipReopen)
            .disposed(by: disposeBag)

        #if DEBUG
        print(Bundle.main.bundlePath)
        if ProcessInfo.processInfo.environment["MARGIN_DEBUG_SHOW_WORKSPACE"] == "1" {
            viewController?.openWorkspaceWindow()
        }
        #endif
    }

    func applicationWillTerminate(_ notification: Notification) {
        edgeDockController?.stop()
        agentIntegrationRuntime?.stop()
        unregisterLaunchAgentOnTermination()
    }

    private func fallbackTokenStore() -> AgentTokenStoring {
        final class UnavailableTokenStore: AgentTokenStoring {
            func loadToken() -> String? { nil }
            func loadOrCreateToken() throws -> String {
                throw AgentServiceError(code: .internalError, message: "Agent token storage is unavailable", retryable: true)
            }
            func rotateToken() throws -> String { try loadOrCreateToken() }
            func saveToken(_ token: String) throws {
                throw AgentServiceError(code: .internalError, message: "Agent token storage is unavailable", retryable: true)
            }
        }
        NSLog("Margin agent token store could not be initialized; agent integration will remain unavailable.")
        return UnavailableTokenStore()
    }

    private func unregisterLaunchAgentOnTermination() {
        Task { [weak self] in
            guard let self, let viewController else { return }
            await viewController.unregisterLaunchAgentBeforeTermination()
        }
    }

    /// Persistence failures are non-fatal, so surface them without interrupting
    /// tests or stacking modal alerts when several streams fail together.
    private func setUpPersistenceErrorAlerts(
        pomodoroTimer: PomodoroTimer,
        focusStore: FocusStore,
        captureStore: SQLiteCaptureStore
    ) {
        guard !BuildConfig.isTesting, !BuildConfig.isUITesting else { return }
        Observable.merge(
            pomodoroTimer.recordingErrors,
            focusStore.writeErrors,
            captureStore.persistenceErrors
        )
        .observe(on: MainScheduler.instance)
        .subscribe(onNext: { [weak self] error in
            guard let self, !self.isShowingPersistenceAlert else { return }
            self.isShowingPersistenceAlert = true
            defer { self.isShowingPersistenceAlert = false }
            NSAlert(error: error).runModal()
        })
        .disposed(by: disposeBag)
    }

    private func presentCriticalDatabaseError(_ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "Margin cannot start"
        alert.informativeText = "Failed to initialize the local Margin workspace database: \(error.localizedDescription)"
        alert.addButton(withTitle: "Quit")
        alert.runModal()
        NSApp.terminate(nil)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        deeplink.onNext(url)
    }


    /// The app is an `LSUIElement` (accessory) process: Dock clicks activate
    /// the running instance and AppKit sends `reopen` even when the app shows
    /// no regular Dock icon. Always show and focus the workspace window on a
    /// real reopen so both Dock clicks and `open -a Margin` behave the same.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if let viewController, !skipReopen.current {
            viewController.reopenWorkspaceWindow()
        }
        skipReopen.onNext(false)
        return false
    }
}
