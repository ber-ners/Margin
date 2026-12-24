//
//  LaunchServiceProvider.swift
//  Calendr
//
//  Created by Paker on 31/05/2026.
//

import AppKit
import ServiceManagement

protocol LaunchServiceProviding {
    var loginItem: LaunchService { get }
    var launchAgent: LaunchService { get }

    @MainActor
    func relaunch(at url: URL) async throws
    func terminate()
}

protocol LaunchService {

    var isEnabled: Bool { get }

    func register() throws
    func unregister() throws
    func unregister() async throws
}

protocol ApplicationLaunching {
    func openApplication(
        at url: URL,
        configuration: NSWorkspace.OpenConfiguration,
        completionHandler: (@Sendable (NSRunningApplication?, (any Error)?) -> Void)?
    )
}

class LaunchServiceProvider: LaunchServiceProviding {

    let loginItem: LaunchService
    let launchAgent: LaunchService

    private let terminator: () -> Void
    private let workspace: ApplicationLaunching

    private enum TerminationState {
        case idle, preparing, ready
    }

    @MainActor private var terminationState: TerminationState = .idle
    @MainActor private var pendingReply: ((Bool) -> Void)?
    /// Release process-owned resources before launching the replacement.
    /// The returned closure restores them if the launch fails.
    @MainActor var prepareForRelaunch: (() throws -> (() -> Void))?

    init (
        loginItem: LaunchService = SMAppService.mainApp,
        launchAgent: LaunchService = SMAppService.agent(plistName: BuildConfig.launcherPlistName),
        terminator: @escaping () -> Void = { NSApp.terminate(nil) },
        workspace: ApplicationLaunching = NSWorkspace.shared
    ) {
        self.loginItem = loginItem
        self.launchAgent = launchAgent
        self.terminator = terminator
        self.workspace = workspace
    }

    func relaunch(at url: URL) async throws {
        try await terminate(relaunchUrl: url)
    }

    func terminate() {
        Task {
            try? await terminate(relaunchUrl: nil)
        }
    }

    // AppKit can initiate termination independently of the menu and updater.
    // Wait for the same preparation, including an in-flight relaunch, and never
    // unregister again after the new instance has registered its own agent.
    @MainActor
    func terminationReply(_ reply: @escaping (Bool) -> Void) -> NSApplication.TerminateReply {
        guard terminationState != .ready else { return .terminateNow }
        if pendingReply == nil {
            pendingReply = reply
            if terminationState == .idle { terminate() }
        }
        return .terminateLater
    }

    @MainActor
    private func terminate(relaunchUrl: URL?) async throws {
        guard terminationState == .idle else {
            if relaunchUrl != nil { throw UnexpectedError(message: "Termination already in progress") }
            return
        }
        terminationState = .preparing
        let wasEnabled = launchAgent.isEnabled
        try? await launchAgent.unregister()

        if let url = relaunchUrl {
            do {
                let restore = try prepareForRelaunch?()
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.createsNewApplicationInstance = true
                let didOpen: Bool = await withCheckedContinuation { continuation in
                    workspace.openApplication(at: url, configuration: configuration) { app, error in
                        continuation.resume(returning: app != nil && error == nil)
                    }
                }
                guard didOpen else {
                    restore?()
                    throw UnexpectedError(message: "Failed to launch the updated application")
                }
            } catch {
                // Keep the running instance and its previous auto-relaunch policy.
                if wasEnabled, !launchAgent.isEnabled { try? launchAgent.register() }
                terminationState = .idle
                let reply = pendingReply
                pendingReply = nil
                reply?(false)
                throw error
            }
        }

        terminationState = .ready
        if let reply = pendingReply {
            pendingReply = nil
            reply(true)
        } else {
            terminator()
        }
    }
}

extension NSWorkspace: ApplicationLaunching { }

extension SMAppService: LaunchService {

    var isEnabled: Bool {
        status == .enabled
    }
}
