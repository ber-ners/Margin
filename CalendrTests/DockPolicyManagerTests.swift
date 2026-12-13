//
//  DockPolicyManagerTests.swift
//  CalendrTests
//
//  Unit tests for the dynamic Dock icon policy.
//

import AppKit
import Testing
@testable import Calendr

struct DockPolicyManagerTests {

    @Test func automaticModeFollowsMainWindowVisibility() {
        let app = MockApplicationActivationManager(initialPolicy: .regular, isActive: true)
        let manager = DockPolicyManager(application: app)

        manager.update(mode: .automatic, isMainWindowVisible: false)

        #expect(manager.desiredActivationPolicy == .accessory)
        #expect(app.activationPolicy == .accessory)
        #expect(app.policyChanges == [.accessory])
        #expect(app.activationRequests == 0)

        manager.setMainWindowVisible(true)

        #expect(manager.desiredActivationPolicy == .regular)
        #expect(app.activationPolicy == .regular)
        #expect(app.policyChanges == [.accessory, .regular])
        #expect(app.activationRequests == 1)
    }

    @Test func alwaysShowUsesRegularPolicyRegardlessOfMainWindow() {
        let app = MockApplicationActivationManager(initialPolicy: .accessory, isActive: true)
        let manager = DockPolicyManager(application: app)

        manager.update(mode: .alwaysShow, isMainWindowVisible: false)

        #expect(manager.desiredActivationPolicy == .regular)
        #expect(app.activationPolicy == .regular)
        #expect(app.activationRequests == 1)

        manager.setMainWindowVisible(true)

        #expect(app.policyChanges == [.regular], "Window visibility is irrelevant in alwaysShow mode")
        #expect(app.activationRequests == 1)
    }

    @Test func menuBarOnlyUsesAccessoryPolicyRegardlessOfMainWindow() {
        let app = MockApplicationActivationManager(initialPolicy: .regular)
        let manager = DockPolicyManager(application: app)

        manager.update(mode: .menuBarOnly, isMainWindowVisible: true)

        #expect(manager.desiredActivationPolicy == .accessory)
        #expect(app.activationPolicy == .accessory)
        #expect(app.activationRequests == 0)

        manager.setMainWindowVisible(false)

        #expect(app.policyChanges == [.accessory], "Window visibility is irrelevant in menuBarOnly mode")
    }

    @Test func appliesTransitionsOnlyWhenDesiredPolicyChanges() {
        let app = MockApplicationActivationManager(initialPolicy: .accessory, isActive: true)
        let manager = DockPolicyManager(application: app)

        // Already accessory: menuBarOnly, automatic with no window.
        manager.update(mode: .menuBarOnly, isMainWindowVisible: false)
        manager.update(mode: .automatic, isMainWindowVisible: false)
        #expect(app.policyChanges.isEmpty)

        // Accessory -> regular happens once; further regular states are no-ops.
        manager.update(mode: .automatic, isMainWindowVisible: true)
        manager.update(mode: .alwaysShow, isMainWindowVisible: true)
        manager.update(mode: .alwaysShow, isMainWindowVisible: false)
        #expect(app.policyChanges == [.regular])
        #expect(app.activationRequests == 1)

        // Regular -> accessory happens once.
        manager.setMode(.menuBarOnly)
        manager.update(mode: .automatic, isMainWindowVisible: false)
        #expect(app.policyChanges == [.regular, .accessory])
        #expect(app.activationRequests == 1)
    }

    @Test func backgroundPolicyChangeDoesNotActivateApp() {
        let app = MockApplicationActivationManager(initialPolicy: .accessory, isActive: false)
        let manager = DockPolicyManager(application: app)

        manager.setMode(.alwaysShow)

        #expect(app.activationPolicy == .regular)
        #expect(app.activationRequests == 0)
    }

    @Test func retryAfterFailedPolicyChange() {
        let app = MockApplicationActivationManager(initialPolicy: .accessory, isActive: true)
        app.shouldSucceed = false
        let manager = DockPolicyManager(application: app)

        manager.setMode(.alwaysShow)
        #expect(app.policyChanges == [.regular])
        #expect(app.activationPolicy == .accessory)

        app.shouldSucceed = true
        manager.update(mode: .alwaysShow, isMainWindowVisible: false)
        #expect(app.policyChanges == [.regular, .regular])
        #expect(app.activationPolicy == .regular)
        #expect(app.activationRequests == 1)
    }

    @Test func modeAndWindowStateAreTracked() {
        let manager = DockPolicyManager(application: MockApplicationActivationManager())

        #expect(manager.mode == .automatic)
        #expect(manager.isMainWindowVisible == false)

        manager.setMode(.menuBarOnly)
        manager.setMainWindowVisible(true)

        #expect(manager.mode == .menuBarOnly)
        #expect(manager.isMainWindowVisible == true)
    }
}

private final class MockApplicationActivationManager: ApplicationActivationManaging {
    var activationPolicy: NSApplication.ActivationPolicy
    var shouldSucceed = true
    private(set) var policyChanges: [NSApplication.ActivationPolicy] = []
    var isActive = false
    private(set) var activationRequests = 0

    init(initialPolicy: NSApplication.ActivationPolicy = .accessory, isActive: Bool = false) {
        activationPolicy = initialPolicy
        self.isActive = isActive
    }

    func setActivationPolicy(_ policy: NSApplication.ActivationPolicy) -> Bool {
        policyChanges.append(policy)
        guard shouldSucceed else { return false }
        activationPolicy = policy
        return true
    }

    func activate() {
        activationRequests += 1
    }
}
