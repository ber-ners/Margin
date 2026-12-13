//
//  LaunchServiceProviderTests.swift
//  Calendr
//
//  Created by Paker on 16/06/2026.
//

import Foundation
import Testing
@testable import Calendr

class LaunchServiceProviderTests {

    @Test func testTermination() async {
        let (unregisterGate, continueUnregister) = makeGate()
        let terminateExpectation = expectation(description: "Terminate")

        let launchAgent = MockLaunchService()
        launchAgent.spyUnregisterAsync = {
            await unregisterGate.wait()
        }

        let launchServices = LaunchServiceProvider(
            launchAgent: launchAgent,
            terminator: terminateExpectation.fulfill
        )

        launchServices.terminate()

        await continueUnregister()
        await fulfillment(of: [terminateExpectation])
    }

    @Test func testRelaunchOpensNewApplicationInstanceBeforeTermination() async throws {
        let (unregisterGate, continueUnregister) = makeGate()
        let (openGate, continueOpen) = makeGate()
        let terminateExpectation = expectation(description: "Terminate")

        let expectedURL = URL(string: "file:///Applications/Margin.app")!
        let launchAgent = MockLaunchService()
        launchAgent.spyUnregisterAsync = {
            await unregisterGate.wait()
        }

        let workspace = MockApplicationLaunching { url, configuration in
            #expect(url == expectedURL)
            #expect(configuration.createsNewApplicationInstance)
            await openGate.wait()
            return nil
        }

        let launchServices = LaunchServiceProvider(
            launchAgent: launchAgent,
            terminator: terminateExpectation.fulfill,
            workspace: workspace
        )

        terminateExpectation.isInverted = true

        let relaunch = Task {
            try await launchServices.relaunch(at: expectedURL)
        }

        await continueUnregister()
        try await Task.yield()
        #expect(workspace.openCount == 1)
        await continueOpen()

        try await relaunch.value
        terminateExpectation.isInverted = false
        await fulfillment(of: [terminateExpectation])
    }
}

private func makeGate() -> (wait: () async -> Void, `continue`: () async -> Void) {
    let gate = Gate()
    return ({ await gate.wait() }, { await gate.continue() })
}

private actor Gate {
    private var continuation: CheckedContinuation<Void, Never>?

    func wait() async {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
        }
    }

    func `continue`() {
        continuation?.resume()
        continuation = nil
    }
}

private final class MockApplicationLaunching: ApplicationLaunching {
    private let handler: (URL, NSWorkspace.OpenConfiguration) async throws -> NSRunningApplication?
    private(set) var openCount = 0

    init(handler: @escaping (URL, NSWorkspace.OpenConfiguration) async throws -> NSRunningApplication?) {
        self.handler = handler
    }

    func openApplication(at url: URL, configuration: NSWorkspace.OpenConfiguration) async throws -> NSRunningApplication? {
        openCount += 1
        return try await handler(url, configuration)
    }
}
