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

    var serverStatusStream: Observable<AgentRuntimeServerStatus> { statusSubject.asObservable() }

    var recentOperationsStream: Observable<[AgentOperationSummary]> { operationStore.recentOperations }

    // MARK: - Lifecycle

    func startObservingPreferences() {
        func restart() {
            DispatchQueue.main.async { [weak self] in self?.reconcileServer() }
        }
        localStorage.rx.observe(Bool.self, "agent_integration_enabled", options: [.new])
            .distinctUntilChanged()
            .observe(on: MainScheduler.instance)
            .subscribe(onNext: { _ in restart() })
            .disposed(by: disposeBag)
        localStorage.rx.observe(Int.self, "agent_integration_port", options: [.new])
            .distinctUntilChanged()
            .observe(on: MainScheduler.instance)
            .subscribe(onNext: { _ in restart() })
            .disposed(by: disposeBag)
    }

    private func reconcileServer() {
        let policy = currentPolicy()
        if policy.enabled {
            if let server, server.isConfigured(forPort: policy.port) {
                if let boundPort = server.boundPort {
                    statusSubject.onNext(.listening(port: boundPort))
                }
            } else {
                startIfEnabled()
            }
        } else {
            stop()
        }
    }

    func startIfEnabled() {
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
            if overrides.token == nil { _ = try tokenStore.loadOrCreateToken() }
            let server = try AgentIPCServer(
                tokenProvider: { [weak self] in
                    self?.overrides.token ?? self?.tokenStore.loadToken()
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

    func currentToken() -> String? { overrides.token ?? tokenStore.loadToken() }

    @discardableResult
    func regenerateToken() -> String? {
        do {
            let token = try tokenStore.rotateToken()
            overrides.token = nil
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
        try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        if fileManager.fileExists(atPath: destination.path) {
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: destination.path, isDirectory: &isDirectory),
                  let attributes = try? fileManager.attributesOfItem(atPath: destination.path),
                  let type = attributes[.type] as? FileAttributeType, type == .typeSymbolicLink else {
                throw AgentServiceError(
                    code: .invalidState,
                    message: "\(destination.path) already exists and is not a symbolic link"
                )
            }
            try fileManager.removeItem(at: destination)
        }
        try fileManager.createSymbolicLink(at: destination, withDestinationURL: URL(fileURLWithPath: cliExecutablePath()))
        return destination
    }

    func undoLastOperation() throws {
        guard let service = serviceFactory() else {
            throw AgentServiceError(code: .invalidState, message: "Agent service is unavailable")
        }
        _ = try service.handle(method: "undo.apply", params: nil, actor: "system")
    }

    /// Debug-only bootstrap for end-to-end tests. Values are in-memory for the
    /// lifetime of the process and take precedence over persisted prefs.
    func applyDebugOverrides(enabled: Bool?, port: Int?, token: String?,
                             accessMode: AgentAccessMode?, allowDelete: Bool?) {
        if let enabled { overrides.enabled = enabled }
        if let port { overrides.port = port }
        if let token { overrides.token = token }
        if let accessMode { overrides.accessMode = accessMode }
        if let allowDelete { overrides.allowDelete = allowDelete }
        if let server, !currentPolicy().enabled || !server.isConfigured(forPort: currentPolicy().port) {
            server.stop()
            self.server = nil
        }
        if currentPolicy().enabled { startIfEnabled() } else { stop() }
    }

    // MARK: - Policy

    func currentPolicy() -> AgentIntegrationPolicy {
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
