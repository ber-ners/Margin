//
//  OnboardingStoreTests.swift
//  CalendrTests
//
//  Owner A — deterministic persistence tests for the onboarding store.
//  Uses an injected UserDefaults suite; never touches the real user store.
//

import Foundation
import Testing
@testable import Calendr

// MARK: - Fixtures

/// An isolated `UserDefaults` suite that is removed when the fixture goes away.
private struct DefaultsFixture {
    let suiteName: String
    let defaults: UserDefaults

    init() {
        suiteName = "OnboardingStoreTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
    }

    func cleanUp() {
        defaults.removePersistentDomain(forName: suiteName)
    }

    func makeStore() -> UserDefaultsOnboardingStore {
        UserDefaultsOnboardingStore(defaults: defaults)
    }
}

// MARK: - UserDefaults store

@Suite("UserDefaultsOnboardingStore")
struct UserDefaultsOnboardingStoreTests {

    @Test("Keys match the contract")
    func keysMatchContract() {
        #expect(OnboardingDefaultsKey.completed == "margin.onboarding.completed")
        #expect(OnboardingDefaultsKey.lastFlowId == "margin.onboarding.lastFlowId")
        #expect(OnboardingDefaultsKey.postponed == "margin.onboarding.postponed")
    }

    @Test("A fresh store starts not completed, not postponed, with no last flow")
    func freshDefaults() {
        let fixture = DefaultsFixture()
        defer { fixture.cleanUp() }
        let store = fixture.makeStore()

        #expect(store.completed == false)
        #expect(store.postponed == false)
        #expect(store.lastFlowId == nil)
    }

    @Test("Completion is written under the dedicated key and is not confused with postponed")
    func completionPersists() {
        let fixture = DefaultsFixture()
        defer { fixture.cleanUp() }
        let store = fixture.makeStore()

        #expect(store.completed == false)
        store.completed = true

        #expect(store.completed == true)
        #expect(fixture.defaults.bool(forKey: "margin.onboarding.completed") == true)
        #expect(fixture.defaults.bool(forKey: "margin.onboarding.postponed") == false)
        #expect(store.postponed == false)
    }

    @Test("markCompleted sets completed without touching postponed or lastFlowId")
    func markCompleted() {
        let fixture = DefaultsFixture()
        defer { fixture.cleanUp() }
        let store = fixture.makeStore()
        store.lastFlowId = "full"
        store.postponed = true

        store.markCompleted()

        #expect(store.completed == true)
        #expect(store.postponed == true)
        #expect(store.lastFlowId == "full")
        #expect(fixture.defaults.bool(forKey: "margin.onboarding.completed") == true)
    }

    @Test("lastFlowId round-trips and can be cleared")
    func lastFlowIdRoundTrips() {
        let fixture = DefaultsFixture()
        defer { fixture.cleanUp() }
        let store = fixture.makeStore()

        #expect(store.lastFlowId == nil)

        for flowId in ["full", "status-item", "pomodoro", "time-analytics"] {
            store.lastFlowId = flowId
            #expect(store.lastFlowId == flowId)
            #expect(fixture.defaults.string(forKey: "margin.onboarding.lastFlowId") == flowId)
        }

        store.lastFlowId = nil
        #expect(store.lastFlowId == nil)
        #expect(fixture.defaults.object(forKey: "margin.onboarding.lastFlowId") == nil)
    }

    @Test("postponed round-trips independently of completion")
    func postponedRoundTrips() {
        let fixture = DefaultsFixture()
        defer { fixture.cleanUp() }
        let store = fixture.makeStore()

        store.postponed = true

        #expect(store.postponed == true)
        #expect(store.completed == false)
        #expect(fixture.defaults.bool(forKey: "margin.onboarding.postponed") == true)

        store.postponed = false
        #expect(store.postponed == false)
        #expect(store.completed == false)
    }

    @Test("A second store on the same suite sees the persisted values")
    func persistenceAcrossInstances() {
        let fixture = DefaultsFixture()
        defer { fixture.cleanUp() }

        let writer = fixture.makeStore()
        writer.markCompleted()
        writer.lastFlowId = "full"
        writer.postponed = false

        let reader = fixture.makeStore()
        #expect(reader.completed == true)
        #expect(reader.lastFlowId == "full")
        #expect(reader.postponed == false)
    }

    @Test("Clearing completed does not clear postponed or lastFlowId")
    func clearingCompletedIsScoped() {
        let fixture = DefaultsFixture()
        defer { fixture.cleanUp() }
        let store = fixture.makeStore()
        store.markCompleted()
        store.lastFlowId = "workspace"
        store.postponed = true

        store.completed = false

        #expect(store.completed == false)
        #expect(store.postponed == true)
        #expect(store.lastFlowId == "workspace")
    }

    @Test("The store only writes the three onboarding keys")
    func onlyOnboardingKeysAreTouched() {
        let fixture = DefaultsFixture()
        defer { fixture.cleanUp() }
        let store = fixture.makeStore()

        store.completed = true
        store.lastFlowId = "full"
        store.postponed = true

        let keys = Set(fixture.defaults.dictionaryRepresentation().keys)
        let onboardingKeys = keys.filter { $0.hasPrefix("margin.onboarding.") }
        #expect(onboardingKeys == [
            "margin.onboarding.completed",
            "margin.onboarding.lastFlowId",
            "margin.onboarding.postponed"
        ])
        #expect(fixture.defaults.bool(forKey: "margin.onboarding.completed") == true)
        #expect(fixture.defaults.string(forKey: "margin.onboarding.lastFlowId") == "full")
        #expect(fixture.defaults.bool(forKey: "margin.onboarding.postponed") == true)
    }
}

// MARK: - In-memory store

@Suite("InMemoryOnboardingStore")
struct InMemoryOnboardingStoreTests {

    @Test("Defaults are empty")
    func defaults() {
        let store = InMemoryOnboardingStore()

        #expect(store.completed == false)
        #expect(store.postponed == false)
        #expect(store.lastFlowId == nil)
        #expect(store.markCompletedCount == 0)
    }

    @Test("Seeded values are preserved")
    func seededValues() {
        let store = InMemoryOnboardingStore(completed: true, lastFlowId: "full", postponed: true)

        #expect(store.completed == true)
        #expect(store.lastFlowId == "full")
        #expect(store.postponed == true)
    }

    @Test("markCompleted sets completed and counts calls")
    func markCompleted() {
        let store = InMemoryOnboardingStore()
        store.postponed = true
        store.lastFlowId = "full"

        store.markCompleted()

        #expect(store.completed == true)
        #expect(store.markCompletedCount == 1)
        #expect(store.postponed == true)
        #expect(store.lastFlowId == "full")
    }

    @Test("All properties are mutable and independent")
    func mutableIndependently() {
        let store = InMemoryOnboardingStore()

        store.completed = true
        store.lastFlowId = "pomodoro"
        store.postponed = true

        #expect(store.completed == true)
        #expect(store.lastFlowId == "pomodoro")
        #expect(store.postponed == true)

        store.completed = false
        store.postponed = false
        store.lastFlowId = nil

        #expect(store.completed == false)
        #expect(store.postponed == false)
        #expect(store.lastFlowId == nil)
    }

    @Test("The store satisfies the OnboardingStore protocol through a protocol reference")
    func worksThroughProtocol() {
        let concrete = InMemoryOnboardingStore()
        let store: OnboardingStore = concrete

        store.completed = true
        store.lastFlowId = "full"
        store.postponed = true
        store.markCompleted()

        #expect(store.completed == true)
        #expect(store.lastFlowId == "full")
        #expect(store.postponed == true)
        #expect(concrete.markCompletedCount == 1)
    }
}
