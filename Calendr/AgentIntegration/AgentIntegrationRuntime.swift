//
//  AgentIntegrationRuntime.swift
//  Calendr
//
//  App-level coordinator for the local agent integration. Owns the policy,
//  bearer token, undo journal and loopback IPC server lifecycle.
//  Public macOS APIs only.
//

import Foundation
import RxSwift

final class AgentIntegrationRuntime {
    private enum PrefKey {
        static let enabled = "agent_integration_enabled"
        static let accessMode = "agent_integration_access_mode"
        static let allowDelete = "agent_integration_allow_delete"
        static let port = "agent_integration_port"
    }

    private struct DebugOverrides {
        var enabled: Bool?
        var port: Int?
        var token: String?
        var accessMode: AgentAccessMode?
        var allowDelete: Bool?
    }

    private let localStorage: LocalStorageProvider
    private let tokenStore: AgentTokenStoring
    private let operationStore: AgentOperationStore
    private let serviceFactory: () -> MarginAgentService?
    private let serverQueue: DispatchQueue
    private let disposeBag = DisposeBag()
    private let statusSubject = BehaviorSubject<AgentRuntimeServerStatus>(value: .stopped)
    private var server: AgentIPCServer?
    private var preparingRelaunch = false
    // Network callbacks read credentials and policy while Settings can rotate them.
    private let overridesLock = NSLock()
    private var overrides = DebugOverrides()

    init(localStorage: LocalStorageProvider,
         tokenStore: AgentTokenStoring,
         operationStore: AgentOperationStore,
         serviceFactory: @escaping () -> MarginAgentService?,
         serverQueue: DispatchQueue = .main) {
        self.localStorage = localStorage
        self.tokenStore = tokenStore
        self.operationStore = operationStore
        self.serviceFactory = serviceFactory
        self.serverQueue = serverQueue
    }

    var serverStatusStream: Observable<AgentRuntimeServerStatus> {
        statusSubject.observe(on: MainScheduler.asyncInstance)
    }

    var recentOperationsStream: Observable<[AgentOperationSummary]> { operationStore.recentOperations }

    // MARK: - Lifecycle

    func startObservingPreferences() {
        Observable.merge(
            localStorage.rx.observe(Bool.self, PrefKey.enabled, options: [.new]).distinctUntilChanged().void(),
            localStorage.rx.observe(Int.self, PrefKey.port, options: [.new]).distinctUntilChanged().void()
        )
        .observe(on: MainScheduler.asyncInstance)
        .subscribe(onNext: { [weak self] in self?.startIfEnabled() })
        .disposed(by: disposeBag)
    }

    func startIfEnabled() {
        guard !preparingRelaunch else { return }
        let policy = currentPolicy()
        guard policy.enabled else {
            stop()
            return
        }
        if let server, server.isConfigured(forPort: policy.port) {
            if let boundPort = server.boundPort {
                statusSubject.onNext(.listening(port: boundPort))
            }
            return
        }
        server?.stop()
        server = nil
        do {
            if overridesLock.withLock({ overrides.token == nil }) { _ = try tokenStore.loadOrCreateToken() }
            let server = try AgentIPCServer(
                tokenProvider: { [weak self] in
                    self?.currentToken()
                },
                policyProvider: { [weak self] in self?.currentPolicy() ?? AgentIntegrationPolicy() },
                port: policy.port,
                handlerQueue: serverQueue,
                statusHandler: { [weak self] status in
                    self?.statusSubject.onNext(status)
                }
            )
            server.configure { [weak self] method, params, actor in
                guard let self, let service = serviceFactory() else {
                    throw AgentServiceError(code: .invalidState, message: "Agent service is unavailable")
                }
                return try service.handle(method: method, params: params, actor: actor)
            }
            try server.start()
            self.server = server
        } catch {
            statusSubject.onNext(.failed(error.localizedDescription))
        }
    }

    func stop() {
        server?.stop()
        server = nil
        statusSubject.onNext(.stopped)
    }

    func prepareForRelaunch() -> () -> Void {
        preparingRelaunch = true
        stop()
        return { [weak self] in
            self?.preparingRelaunch = false
            self?.startIfEnabled()
        }
    }

    func currentToken() -> String? { overridesLock.withLock { overrides.token } ?? tokenStore.loadToken() }

    @discardableResult
    func regenerateToken() -> String? {
        do {
            let token = try tokenStore.rotateToken()
            overridesLock.withLock { overrides.token = nil }
            return token
        } catch {
            statusSubject.onNext(.failed(error.localizedDescription))
            return nil
        }
    }

    func cliExecutablePath() -> String {
        Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/marginctl").path
    }

    /// Links the bundled `marginctl` into a user-selected directory so it is
    /// reachable from the shell PATH. Refuses to replace a regular file.
    func installCLISymlink(to directoryURL: URL) throws -> URL {
        let destination = directoryURL.appendingPathComponent("marginctl")
        let fileManager = FileManager.default
        let target = cliExecutablePath()
        guard fileManager.isExecutableFile(atPath: target) else {
            throw AgentServiceError(
                code: .invalidState,
                message: "Bundled marginctl executable was not found at \(target)"
            )
        }
        try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        // fileExists follows links, so it misses the old link after Margin moves.
        if let current = try? fileManager.destinationOfSymbolicLink(atPath: destination.path) {
            if current == target { return destination }
            let temporary = directoryURL.appendingPathComponent(".marginctl-\(UUID().uuidString)")
            try fileManager.createSymbolicLink(atPath: temporary.path, withDestinationPath: target)
            guard rename(temporary.path, destination.path) == 0 else {
                let error = POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                _ = unlink(temporary.path)
                throw error
            }
        } else {
            guard !fileManager.fileExists(atPath: destination.path) else {
                throw AgentServiceError(
                    code: .invalidState,
                    message: "\(destination.path) already exists and is not a symbolic link"
                )
            }
            try fileManager.createSymbolicLink(atPath: destination.path, withDestinationPath: target)
        }
        return destination
    }

    func undoLastOperation(expectedID: UUID) throws {
        guard let service = serviceFactory() else {
            throw AgentServiceError(code: .invalidState, message: "Agent service is unavailable")
        }
        _ = try service.handle(method: "undo.apply", params: ["operationId": .string(expectedID.uuidString)], actor: "system")
    }

    /// Debug-only bootstrap for end-to-end tests. Values are in-memory for the
    /// lifetime of the process and take precedence over persisted prefs.
    func applyDebugOverrides(enabled: Bool?, port: Int?, token: String?,
                             accessMode: AgentAccessMode?, allowDelete: Bool?) {
        overridesLock.withLock {
            if let enabled { overrides.enabled = enabled }
            if let port { overrides.port = port }
            if let token { overrides.token = token }
            if let accessMode { overrides.accessMode = accessMode }
            if let allowDelete { overrides.allowDelete = allowDelete }
        }
        startIfEnabled()
    }

    // MARK: - Policy

    func currentPolicy() -> AgentIntegrationPolicy {
        let overrides = overridesLock.withLock { self.overrides }
        let storedPort = localStorage.integer(forKey: PrefKey.port)
        let storedMode = localStorage.string(forKey: PrefKey.accessMode)
            .flatMap(AgentAccessMode.init(rawValue:)) ?? .readOnly
        return AgentIntegrationPolicy(
            enabled: overrides.enabled ?? localStorage.bool(forKey: PrefKey.enabled),
            accessMode: overrides.accessMode ?? storedMode,
            allowDelete: overrides.allowDelete ?? localStorage.bool(forKey: PrefKey.allowDelete),
            port: overrides.port ?? (storedPort == 0 ? AgentIntegrationPolicy.defaultPortForBuild : storedPort)
        )
    }
}
