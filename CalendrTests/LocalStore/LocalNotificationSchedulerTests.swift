//
//  LocalNotificationSchedulerTests.swift
//  CalendrTests
//
//  Deterministic scheduler coverage: sub-second ceilings, SQL completion
//  filtering before LIMIT, and system notification observation.
//

import AppKit
import Foundation
import Testing
import UserNotifications
@testable import Calendr

@Suite("Local Notification Scheduler")
@MainActor
struct LocalNotificationSchedulerTests {

    // Calendar notification triggers only return `nextTriggerDate` when the
    // requested calendar date is in the future relative to the host clock.
    private let date = Date()

    private func makeStore() throws -> LocalWorkspaceStore {
        try LocalWorkspaceStore(database: LocalDatabase(path: ":memory:"), now: { self.date })
    }

    private func makeScheduler(
        store: LocalWorkspaceStoring,
        center: PendingLocalNotificationScheduling,
        dateProvider: DateProviding,
        notificationCenter: NotificationCenter? = nil,
        appNotificationCenter: NotificationCenter? = nil
    ) -> LocalNotificationScheduler {
        LocalNotificationScheduler(
            notifications: MockLocalNotificationProvider(),
            store: store,
            dateProvider: dateProvider,
            center: center,
            notificationCenter: notificationCenter ?? NSWorkspace.shared.notificationCenter,
            appNotificationCenter: appNotificationCenter ?? .default
        )
    }

    @Test func subSecondAlertRoundsUpToFutureSecond() async throws {
        let now = date.addingTimeInterval(100.75)
        let store = try makeStore()
        let task = try store.createTask(title: "Soon")
        let alertDate = now.addingTimeInterval(0.25)
        _ = try store.createTimeBlock(taskId: task.id, startDate: alertDate, endDate: alertDate + 60, alertOffset: 0)
        let center = TestNotificationCenter()
        let scheduler = makeScheduler(
            store: store,
            center: center,
            dateProvider: MockDateProvider(now: now)
        )

        await scheduler.refresh()

        let request = try #require(center.requests.first?.value)
        let trigger = try #require(request.trigger as? UNCalendarNotificationTrigger)
        let expected = Date(timeIntervalSinceReferenceDate: ceil(alertDate.timeIntervalSinceReferenceDate))
        #expect(expected > now)
        #expect(trigger.nextTriggerDate() == expected)
    }

    @Test func oneRejectedAlertDoesNotBlockLaterRequests() async throws {
        let store = try makeStore()
        let task = try store.createTask(title: "Reminder")
        let first = try store.createTimeBlock(taskId: task.id, startDate: date + 60, endDate: date + 90, alertOffset: 0)
        let next = try store.createTimeBlock(taskId: task.id, startDate: date + 120, endDate: date + 150, alertOffset: 0)
        let center = TestNotificationCenter()
        center.rejectedID = LocalWorkspaceAlert.prefix + "block." + first.id.uuidString
        let scheduler = makeScheduler(store: store, center: center, dateProvider: MockDateProvider(now: date))
        await scheduler.refresh()
        #expect(Array(center.requests.keys) == [LocalWorkspaceAlert.prefix + "block." + next.id.uuidString])
        center.rejectedID = nil
        await scheduler.refresh()
        #expect(center.requests.count == 2)
    }

    @Test func completedBlocksDoNotCrowdOutActiveAlerts() async throws {
        let store = try makeStore()
        let task = try store.createTask(title: "Active")
        let completedTask = try store.createTask(title: "Done")
        var completedBlocks: [LocalTimeBlock] = []
        for i in 0..<60 {
            let instant = date.addingTimeInterval(Double(i + 1))
            let block = try store.createTimeBlock(taskId: completedTask.id, startDate: instant, endDate: instant + 30, alertOffset: 0)
            completedBlocks.append(block)
        }
        try store.setTaskCompleted(id: completedTask.id, completed: true, at: date)
        _ = try completedBlocks.last.map { block in
            var value = block
            value.isCompleted = true
            try store.save(value)
        }
        var activeBlocks: [LocalTimeBlock] = []
        for i in 0..<10 {
            let instant = date.addingTimeInterval(Double(i + 100))
            activeBlocks.append(try store.createTimeBlock(taskId: task.id, startDate: instant, endDate: instant + 30, alertOffset: 0))
        }

        let alerts = try store.upcomingAlerts(after: date, through: date + 48 * 3600)
        #expect(alerts.count == 10)
        #expect(alerts.allSatisfy { $0.title == "Active" })

        let center = TestNotificationCenter()
        let scheduler = makeScheduler(store: store, center: center, dateProvider: MockDateProvider(now: date))
        await scheduler.refresh()
        #expect(Set(center.requests.keys) == Set(activeBlocks.map { LocalWorkspaceAlert.prefix + "block." + $0.id.uuidString }))
    }

    @Test func defaultSchedulerObservesSharedWorkspaceCenterAndCustomCenter() async throws {
        let store = try makeStore()
        let task = try store.createTask(title: "Wake")
        let instant = date.addingTimeInterval(60)
        let block = try store.createTimeBlock(taskId: task.id, startDate: instant, endDate: instant + 60, alertOffset: 0)
        let expectedId = LocalWorkspaceAlert.prefix + "block." + block.id.uuidString
        let center = TestNotificationCenter()
        let scheduler = makeScheduler(store: store, center: center, dateProvider: MockDateProvider(now: date))
        await scheduler.start()
        #expect(center.requests[expectedId] != nil)

        let refreshed = expectation(description: "wake refreshes shared center")
        center.onAdd = { if $0.identifier == expectedId { refreshed.fulfill() } }
        center.requests.removeAll()
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: NSWorkspace.shared)
        await fulfillment(of: [refreshed])
        #expect(center.requests[expectedId] != nil)

        let customStore = try makeStore()
        let customTask = try customStore.createTask(title: "Custom")
        let customBlock = try customStore.createTimeBlock(taskId: customTask.id, startDate: instant, endDate: instant + 60, alertOffset: 0)
        let customExpectedId = LocalWorkspaceAlert.prefix + "block." + customBlock.id.uuidString
        let customCenter = TestNotificationCenter()
        let workspaceCenter = NotificationCenter()
        let customScheduler = makeScheduler(
            store: customStore,
            center: customCenter,
            dateProvider: MockDateProvider(now: date),
            notificationCenter: workspaceCenter
        )
        await customScheduler.start()
        let customRefreshed = expectation(description: "wake refreshes custom center")
        customCenter.onAdd = { if $0.identifier == customExpectedId { customRefreshed.fulfill() } }
        customCenter.requests.removeAll()
        workspaceCenter.post(name: NSWorkspace.didWakeNotification, object: NSWorkspace.shared)
        await fulfillment(of: [customRefreshed])
        #expect(customCenter.requests[customExpectedId] != nil)

        let unexpectedRefresh = expectation(description: "default center ignored")
        unexpectedRefresh.isInverted = true
        customCenter.onAdd = { _ in unexpectedRefresh.fulfill() }
        NotificationCenter.default.post(name: NSWorkspace.didWakeNotification, object: NSWorkspace.shared)
        await fulfillment(of: [unexpectedRefresh])
        #expect(customCenter.requests.count == 1)
    }

    @Test func timeZoneChangeTriggersReconciliation() async throws {
        let store = try makeStore()
        let task = try store.createTask(title: "Time Zone")
        let instant = date.addingTimeInterval(60)
        let block = try store.createTimeBlock(taskId: task.id, startDate: instant, endDate: instant + 60, alertOffset: 0)
        let expectedId = LocalWorkspaceAlert.prefix + "block." + block.id.uuidString
        let center = TestNotificationCenter()
        let appCenter = NotificationCenter()
        let scheduler = makeScheduler(
            store: store,
            center: center,
            dateProvider: MockDateProvider(now: date),
            notificationCenter: NotificationCenter(),
            appNotificationCenter: appCenter
        )
        await scheduler.start()
        let tzRefreshed = expectation(description: "time zone change triggers reconciliation")
        center.onAdd = { if $0.identifier == expectedId { tzRefreshed.fulfill() } }
        center.requests.removeAll()

        appCenter.post(name: .NSSystemTimeZoneDidChange, object: nil)
        await fulfillment(of: [tzRefreshed])
        #expect(center.requests[expectedId] != nil)
    }
}

private final class TestNotificationCenter: PendingLocalNotificationScheduling {
    var requests: [String: UNNotificationRequest] = [:]
    var onAdd: ((UNNotificationRequest) -> Void)?
    var rejectedID: String?

    func pendingNotificationRequests() async -> [UNNotificationRequest] { Array(requests.values) }
    func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {
        for id in identifiers { requests.removeValue(forKey: id) }
    }
    func add(_ request: UNNotificationRequest) async throws {
        if request.identifier == rejectedID { throw LocalStoreError.unsupportedEdit }
        requests[request.identifier] = request
        onAdd?(request)
    }
}
