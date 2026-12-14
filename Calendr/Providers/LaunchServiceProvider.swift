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
    func unregisterLaunchAgentBeforeTermination() async
}

protocol LaunchService {

    var isEnabled: Bool { get }

    func register() throws
    func unregister() throws
    func unregister() async throws
}

protocol AppKiller {
    func terminate()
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

    init (
        loginItem: LaunchService = SMAppService.mainApp,
        launchAgent: LaunchService = SMAppService.agent(plistName: "io.github.ber-ners.Margin.launcher.plist"),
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

    func unregisterLaunchAgentBeforeTermination() async {
        await unregisterLaunchAgent()
    }

    @MainActor
    private func terminate(relaunchUrl: URL?) async throws {
        await unregisterLaunchAgent()

        if let url = relaunchUrl {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.createsNewApplicationInstance = true
            let didOpen: Bool = await withCheckedContinuation { continuation in
                workspace.openApplication(at: url, configuration: configuration) { _, error in
                    continuation.resume(returning: error == nil)
                }
            }
            guard didOpen else {
                // Keep the running instance alive so the user can relaunch manually.
                throw UnexpectedError(message: "Failed to launch the updated application")
            }
        }

        terminator()
    }

    private func unregisterLaunchAgent() async {
        try? await launchAgent.unregister()
    }
}

extension NSWorkspace: ApplicationLaunching { }

extension SMAppService: LaunchService {

    var isEnabled: Bool {
        status == .enabled
    }
}
