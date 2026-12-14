//
//  LaunchServiceProviderTests.swift
//  Calendr
//
//  Created by Paker on 16/06/2026.
//

import AppKit
import Foundation
import Testing
@testable import Calendr

class LaunchServiceProviderTests {

    @Test func testTermination() async {
        let unregisterExpectation = expectation(description: "Unregister")
        let terminateExpectation = expectation(description: "Terminate")

        let launchAgent = MockLaunchService()
        launchAgent.spyUnregisterAsync = {
            try await Task.sleep(for: .milliseconds(10))
            unregisterExpectation.fulfill()
        }

        let launchServices = LaunchServiceProvider(
            launchAgent: launchAgent,
            terminator: terminateExpectation.fulfill
        )

        launchServices.terminate()

        await fulfillment(of: [unregisterExpectation, terminateExpectation], enforceOrder: true)
    }

    @Test @MainActor func testRelaunchOpensNewApplicationInstanceBeforeTermination() async throws {
        let unregisterExpectation = expectation(description: "Unregister")
        let openExpectation = expectation(description: "Open")
        let terminateExpectation = expectation(description: "Terminate")

        let expectedURL = URL(string: "file:///Applications/Margin.app")!
        let launchAgent = MockLaunchService()
        launchAgent.spyUnregisterAsync = {
            try await Task.sleep(for: .milliseconds(10))
            unregisterExpectation.fulfill()
        }

        let workspace = MockApplicationLaunching { url, configuration, completion in
            #expect(url == expectedURL)
            #expect(configuration.createsNewApplicationInstance)
            openExpectation.fulfill()
            completion?(nil, nil)
        }

        let launchServices = LaunchServiceProvider(
            launchAgent: launchAgent,
            terminator: terminateExpectation.fulfill,
            workspace: workspace
        )

        try await launchServices.relaunch(at: expectedURL)

        await fulfillment(of: [unregisterExpectation, openExpectation, terminateExpectation], enforceOrder: true)
    }

    @Test @MainActor func testRelaunch_failedToOpenNewInstance_preservesCurrentProcess() async throws {
        let openExpectation = expectation(description: "Open")
        let terminateExpectation = expectation(description: "Terminate")
        terminateExpectation.isInverted = true

        let expectedURL = URL(string: "file:///Applications/Margin.app")!
        let workspace = MockApplicationLaunching { _, _, completion in
            completion?(nil, UnexpectedError(message: "launch failed"))
            openExpectation.fulfill()
        }

        let launchServices = LaunchServiceProvider(
            terminator: terminateExpectation.fulfill,
            workspace: workspace
        )

        await #expect(throws: (any Error).self) {
            try await launchServices.relaunch(at: expectedURL)
        }

        await fulfillment(of: [openExpectation, terminateExpectation])
        #expect(workspace.openCount == 1)
    }
}

private final class MockApplicationLaunching: ApplicationLaunching {
    private let handler: (URL, NSWorkspace.OpenConfiguration, (@Sendable (NSRunningApplication?, (any Error)?) -> Void)?) -> Void
    private(set) var openCount = 0

    init(handler: @escaping (URL, NSWorkspace.OpenConfiguration, (@Sendable (NSRunningApplication?, (any Error)?) -> Void)?) -> Void) {
        self.handler = handler
    }

    func openApplication(
        at url: URL,
        configuration: NSWorkspace.OpenConfiguration,
        completionHandler: (@Sendable (NSRunningApplication?, (any Error)?) -> Void)?
    ) {
        openCount += 1
        handler(url, configuration, completionHandler)
    }
}
