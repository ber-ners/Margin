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

    private enum TerminationEvent {
        case unregisterStarted, unregisterCompleted, replied, terminated
    }

    @Test(.timeLimit(.minutes(1))) func testTermination() async {
        let (events, recordEvent) = AsyncStream<TerminationEvent>.makeStream()
        let (unregisterGate, finishUnregister) = AsyncStream<Void>.makeStream()
        defer {
            finishUnregister.finish()
            recordEvent.finish()
        }

        let launchAgent = MockLaunchService()
        launchAgent.spyUnregisterAsync = {
            recordEvent.yield(.unregisterStarted)
            var gate = unregisterGate.makeAsyncIterator()
            _ = await gate.next()
            recordEvent.yield(.unregisterCompleted)
        }

        let launchServices = LaunchServiceProvider(launchAgent: launchAgent) {
            recordEvent.yield(.terminated)
            recordEvent.finish()
        }

        launchServices.terminate()

        // Keep unregistration suspended until the test sees it begin, without using a timer.
        var iterator = events.makeAsyncIterator()
        var recorded = [TerminationEvent]()
        if let event = await iterator.next() {
            recorded.append(event)
        }
        finishUnregister.finish()
        while let event = await iterator.next() {
            recorded.append(event)
        }

        #expect(recorded == [.unregisterStarted, .unregisterCompleted, .terminated])
    }

    @Test(.timeLimit(.minutes(1))) @MainActor func appKitTerminationWaitsForCleanupAndRepliesOnlyOnce() async {
        let (events, record) = AsyncStream<TerminationEvent>.makeStream()
        defer { record.finish() }
        let launchAgent = MockLaunchService()
        launchAgent.spyUnregisterAsync = { record.yield(.unregisterCompleted) }
        let services = LaunchServiceProvider(launchAgent: launchAgent) {
            Issue.record("AppKit already requested termination")
            record.finish()
        }

        let result = services.terminationReply { allow in
            #expect(allow)
            if case .terminated = record.yield(.replied) { Issue.record("Replied more than once") }
            record.finish()
        }
        #expect(result == .terminateLater)
        services.terminate()
        var recorded: [TerminationEvent] = []
        for await event in events { recorded.append(event) }
        #expect(recorded == [.unregisterCompleted, .replied])

        let repeated = services.terminationReply { _ in Issue.record("Already prepared") }
        #expect(repeated == .terminateNow)
    }

    @Test @MainActor func testRelaunchOpensNewApplicationInstanceBeforeTermination() async throws {
        let unregisterExpectation = expectation(description: "Unregister")
        let openExpectation = expectation(description: "Open")
        let terminateExpectation = expectation(description: "Terminate")

        let expectedURL = URL(string: "file:///Applications/Margin.app")!
        let launchAgent = MockLaunchService()
        launchAgent.spyUnregisterAsync = {
            unregisterExpectation.fulfill()
        }

        let workspace = MockApplicationLaunching { url, configuration, completion in
            #expect(url == expectedURL)
            #expect(configuration.createsNewApplicationInstance)
            openExpectation.fulfill()
            completion?(NSRunningApplication.current, nil)
        }

        let launchServices = LaunchServiceProvider(
            launchAgent: launchAgent,
            terminator: terminateExpectation.fulfill,
            workspace: workspace
        )

        try await launchServices.relaunch(at: expectedURL)

        await fulfillment(of: [unregisterExpectation, openExpectation, terminateExpectation], enforceOrder: true)
        let result = launchServices.terminationReply { _ in Issue.record("Must not unregister the new agent") }
        #expect(result == .terminateNow)
    }

    @Test @MainActor func testRelaunch_failedToOpenNewInstance_preservesCurrentProcess() async throws {
        let launchAgent = MockLaunchService()
        launchAgent.isEnabled = true
        launchAgent.spyUnregisterAsync = { [weak launchAgent] in launchAgent?.isEnabled = false }
        launchAgent.spyRegister = { [weak launchAgent] in launchAgent?.isEnabled = true }

        let expectedURL = URL(string: "file:///Applications/Margin.app")!
        var resourcesReleased = false
        let workspace = MockApplicationLaunching { _, _, completion in
            #expect(resourcesReleased)
            #expect(!launchAgent.isEnabled)
            completion?(nil, UnexpectedError(message: "launch failed"))
        }

        let launchServices = LaunchServiceProvider(
            launchAgent: launchAgent,
            terminator: { Issue.record("Failed relaunch terminated the current process") },
            workspace: workspace
        )

        launchServices.prepareForRelaunch = {
            resourcesReleased = true
            return { resourcesReleased = false }
        }
        await #expect(throws: (any Error).self) {
            try await launchServices.relaunch(at: expectedURL)
        }

        #expect(!resourcesReleased)
        #expect(workspace.openCount == 1)
        #expect(launchAgent.isEnabled)

        launchServices.prepareForRelaunch = { throw FocusRecordingError.unsavedSegment }
        await #expect(throws: FocusRecordingError.unsavedSegment) {
            try await launchServices.relaunch(at: expectedURL)
        }
        #expect(workspace.openCount == 1)
        #expect(launchAgent.isEnabled)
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
