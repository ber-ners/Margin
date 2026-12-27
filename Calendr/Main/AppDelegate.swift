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
    private var launchServices: LaunchServiceProvider?
    private var edgeDockController: EdgeDockController?
    private var agentIntegrationRuntime: AgentIntegrationRuntime?
    private var agentChatCoordinator: AgentChatCoordinator?
    private var localNotificationScheduler: LocalNotificationScheduler?
    private var calendarMirrorService: CalendarMirrorService?
    private var focusAutomationBridge: FocusAutomationBridge?
    private var isShowingPersistenceAlert = false
    private var onboardingWiring: OnboardingWiring?

    private let deeplink = BehaviorSubject<URL?>(value: nil)

    private let disposeBag = DisposeBag()

    private let skipReopen = BehaviorSubject(value: false)

    func applicationDidFinishLaunching(_ notification: Notification) {

        guard !BuildConfig.isTesting, !BuildConfig.isPreview else { return }

        // Prevent SIGPIPE from terminating Margin when writing to a closed CLI/helper pipe.
        signal(SIGPIPE, SIG_IGN)

        #if DEBUG
        guard !BuildConfig.isUITesting else {
            viewController = MockMainViewController()
            return
        }
        #endif

        #if DEBUG
        let debugDBPath = ProcessInfo.processInfo.environment["MARGIN_DEBUG_DB_PATH"].flatMap { $0.isEmpty ? nil : $0 }
        #else
        let debugDBPath: String? = nil
        #endif

        if debugDBPath == nil {
            SandboxDataMigrator.migrateCurrentAppIfNeeded()
        }

        let localStorage = LocalStorageProvider.shared
        let notificationCenter = NotificationCenter.default
        let distributedNotificationCenter = DistributedNotificationCenter.default()
        let fileProvider = FileProvider()

        registerDefaultPrefs(in: localStorage)

        setInitialStatusItemPositions(in: localStorage)

        let launchServices = LaunchServiceProvider()
        self.launchServices = launchServices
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
        let legacyInboxURL: URL? = debugDBPath == nil ? CaptureStore.defaultStorageURL : nil
        #else
        let legacyInboxURL: URL? = CaptureStore.defaultStorageURL
        #endif
        let databaseURL = debugDBPath.map { URL(fileURLWithPath: $0) }
            ?? BuildConfig.dataRootURL.appendingPathComponent("margin.sqlite")
        // Check before opening: initialization itself creates the store and
        // seeds its standard lists. A legacy inbox can also contain user data
        // to import, even if the SQLite file is absent.
        let isFreshWorkspace = !FileManager.default.fileExists(atPath: databaseURL.path)
            && !(legacyInboxURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false)
        do {
            database = try LocalDatabase(url: databaseURL)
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
        focusAutomationBridge = FocusAutomationBridge(
            pomodoroTimer: pomodoroTimer,
            localStorage: localStorage
        )

        let tokenStore = FileAgentTokenStore(databaseURL: databaseURL)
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

        DispatchQueue.global(qos: .utility).async {
            _ = AgentPidRegistry.shared.reapStaleProcesses()
        }
        let builtInAgentService = MarginAgentService(
            localWorkspaceStore: localWorkspaceStore,
            captureStore: captureStore,
            focusStore: focusStore,
            dateProvider: dateProvider,
            operationStore: operationStore,
            policyProvider: { [weak runtime] in
                AgentIntegrationPolicy(
                    enabled: true,
                    accessMode: .readWrite,
                    allowDelete: runtime?.currentPolicy().allowDelete ?? false,
                    port: AgentIntegrationPolicy.defaultPortForBuild
                )
            }
        )
        let toolBridge = MarginToolBridge(
            serviceProvider: { builtInAgentService },
            allowDeleteProvider: { [weak runtime] in runtime?.currentPolicy().allowDelete ?? false }
        )
        let chatCoordinator = AgentChatCoordinator(toolBridge: toolBridge)
        agentChatCoordinator = chatCoordinator

        launchServices.prepareForRelaunch = { [weak chatCoordinator] in
            chatCoordinator?.shutdownSync()
            let restoreTimer = try pomodoroTimer.prepareForRelaunch()
            let restoreAgent = runtime.prepareForRelaunch()
            return {
                restoreTimer()
                restoreAgent()
                Task { @MainActor in
                    chatCoordinator?.resumeAfterAbortedRelaunch()
                }
            }
        }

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

        let calendarMirror = CalendarMirrorService(
            store: localWorkspaceStore,
            localStorage: localStorage,
            dateProvider: dateProvider
        )
        calendarMirrorService = calendarMirror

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
            agentIntegration: runtime,
            agentChatCoordinator: chatCoordinator,
            calendarMirror: calendarMirror
        )

        setUpEditShortcuts()
        setUpResignFocus()

        edgeDockController = viewController?.makeEdgeDockController(
            scheduler: MainScheduler.instance,
            refreshScheduler: MainScheduler.instance,
            captureStore: captureStore,
            captureConverter: captureConverter
        )

        setUpOnboardingIfNeeded(isFreshWorkspace: isFreshWorkspace)
        viewController?.presentWhatsNewIfNeeded(isFreshWorkspace: isFreshWorkspace)

        notificationProvider.notificationTap
            .map(true)
            .bind(to: skipReopen)
            .disposed(by: disposeBag)

        #if DEBUG
        print(Bundle.main.bundlePath)
        if ProcessInfo.processInfo.environment["MARGIN_DEBUG_SHOW_WORKSPACE"] == "1" {
            viewController?.openWorkspaceWindow()
        }
        if ProcessInfo.processInfo.environment["MARGIN_DEBUG_SHOW_WHATS_NEW"] == "1" {
            DispatchQueue.main.async { [weak self] in
                self?.viewController?.openWhatsNew()
            }
        }
        #endif
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        launchServices?.terminationReply { allow in
            sender.reply(toApplicationShouldTerminate: allow)
        } ?? .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        agentChatCoordinator?.shutdownSync()
        focusAutomationBridge?.stop()
        viewController?.stopDesktopSticky()
        edgeDockController?.stop()
        agentIntegrationRuntime?.stop()
        NoteFile.removeTemporaryPreviews()
    }

    /// Builds the interactive onboarding and connects it to the real app UI.
    /// Never creates, deletes or changes user data and never asks for permissions.
    @MainActor
    private func setUpOnboardingIfNeeded(isFreshWorkspace: Bool) {
        guard let viewController else { return }

        let onboardingStore: OnboardingStore
        #if DEBUG
        // Manual verification with MARGIN_DEBUG_ONBOARDING writes to an isolated
        // suite so a smoke test never touches the real user defaults.
        if !(ProcessInfo.processInfo.environment["MARGIN_DEBUG_ONBOARDING"] ?? "").isEmpty {
            onboardingStore = UserDefaultsOnboardingStore(
                defaults: UserDefaults(suiteName: "margin.onboarding.debug") ?? .standard
            )
        } else {
            onboardingStore = UserDefaultsOnboardingStore()
        }
        #else
        onboardingStore = UserDefaultsOnboardingStore()
        #endif

        let wiring = OnboardingWiring(store: onboardingStore)
        onboardingWiring = wiring
        viewController.onboardingWiring = wiring

        // Real Edge Dock Pomodoro hooks.
        if let edgeDock = edgeDockController {
            edgeDock.onOnboardingPomodoroStarted = { [weak wiring] in
                wiring?.pomodoroDidStart()
            }
            wiring.openPomodoroGuideTarget = { [weak edgeDock] onStarted in
                edgeDock?.openPomodoroForGuide(onStarted: onStarted) ?? false
            }
            wiring.closePomodoroGuideTarget = { [weak edgeDock] in edgeDock?.closePomodoroForGuide() }
            wiring.pomodoroGuideHasSession = { [weak edgeDock] in edgeDock?.onboardingHasPomodoroSession ?? false }
        }

        // First launch: offer the interactive guide once.
        wiring.inviteIfFirstLaunch(
            isUITesting: BuildConfig.isUITesting,
            isTesting: BuildConfig.isTesting,
            isPreview: BuildConfig.isPreview,
            isFreshWorkspace: isFreshWorkspace
        )

        #if DEBUG
        // Manual verification hook: MARGIN_DEBUG_ONBOARDING=full
        if let requested = ProcessInfo.processInfo.environment["MARGIN_DEBUG_ONBOARDING"],
           requested == "full" {
            wiring.start()
        }
        #endif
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
