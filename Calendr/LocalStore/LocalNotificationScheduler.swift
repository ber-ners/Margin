import AppKit
import Foundation
import RxSwift
import UserNotifications

struct LocalWorkspaceAlert: Equatable {
    static let prefix = "margin.local.alert."
    let id: String
    let title: String
    let date: Date
}

extension LocalWorkspaceStore {
    func upcomingAlerts(after start: Date, through end: Date) throws -> [LocalWorkspaceAlert] {
        // Filter on the alarm instant. An event outside the window can have an alarm inside it.
        let eventClause = """
            WHERE start + json_extract(payload,'$.alertOffset') > ?
            AND start + json_extract(payload,'$.alertOffset') <= ?
            ORDER BY start + json_extract(payload,'$.alertOffset'), id LIMIT 50
            """
        let args: [LocalSQLValue] = [.date(start), .date(end)]
        return try database.readTransaction { _ in
            var alerts: [LocalWorkspaceAlert] = []
            for event in try all(LocalEvent.self, eventClause, args) {
                guard let offset = event.alertOffset else { continue }
                alerts.append(.init(id: LocalWorkspaceAlert.prefix + "event." + event.id.uuidString, title: event.title,
                                    date: event.startDate.addingTimeInterval(offset)))
            }
            // Completed tasks and completed blocks are filtered in SQL before
            // LIMIT, so they cannot crowd out active alerts. Query the joined
            // rows directly because `all(_:)` cannot express a JOIN.
            let blockPayloads = try database.rows("""
                SELECT b.payload FROM blocks b
                JOIN tasks t ON t.id = b.task_id
                WHERE COALESCE(json_extract(t.payload,'$.isCompleted'), 0) = 0
                AND COALESCE(json_extract(b.payload,'$.isCompleted'), 0) = 0
                AND b.start + json_extract(b.payload,'$.alertOffset') > ?
                AND b.start + json_extract(b.payload,'$.alertOffset') <= ?
                ORDER BY b.start + json_extract(b.payload,'$.alertOffset'), b.id LIMIT 50
                """, args)
            let decoder = JSONDecoder()
            let blocks = try blockPayloads.map { try decoder.decode(LocalTimeBlock.self, from: Data($0.utf8)) }
            let tasks = try tasks(with: Set(blocks.map(\.taskId)))
            for block in blocks {
                guard let offset = block.alertOffset, let task = tasks[block.taskId] else { continue }
                alerts.append(.init(id: LocalWorkspaceAlert.prefix + "block." + block.id.uuidString, title: task.title,
                                    date: block.startDate.addingTimeInterval(offset)))
            }
            return Array(alerts.sorted { ($0.date, $0.id) < ($1.date, $1.id) }.prefix(50))
        }
    }
}

protocol PendingLocalNotificationScheduling {
    func pendingNotificationRequests() async -> [UNNotificationRequest]
    func removePendingNotificationRequests(withIdentifiers identifiers: [String])
    func add(_ request: UNNotificationRequest) async throws
}

extension UNUserNotificationCenter: PendingLocalNotificationScheduling {}

@MainActor
final class LocalNotificationScheduler {
    private let notifications: LocalNotificationProviding
    private let store: LocalWorkspaceStoring
    private let dates: DateProviding
    private let center: PendingLocalNotificationScheduling
    private let bag = DisposeBag()
    private let notificationCenter: NotificationCenter
    private let appNotificationCenter: NotificationCenter
    private var started = false
    private var retryingAuth = false
    private var authRetryDisposable: Disposable?
    private var refreshing = false
    private var dirty = false

    init(notifications: LocalNotificationProviding, store: LocalWorkspaceStoring, dateProvider: DateProviding,
         center: PendingLocalNotificationScheduling = UNUserNotificationCenter.current(),
         notificationCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
         appNotificationCenter: NotificationCenter = .default) {
        self.notifications = notifications
        self.store = store
        dates = dateProvider
        self.center = center
        self.notificationCenter = notificationCenter
        self.appNotificationCenter = appNotificationCenter
    }

    func start() async {
        guard !started else { return }
        started = true
        guard await notifications.requestAuthorization() else {
            started = false
            installAuthRetryObserverIfNeeded()
            return
        }
        authRetryDisposable?.dispose()
        authRetryDisposable = nil
        let wake = notificationCenter.rx.notification(NSWorkspace.didWakeNotification)
            .map { _ in () }
        let timeZoneChange = appNotificationCenter.rx.notification(.NSSystemTimeZoneDidChange)
            .map { _ in () }
        let alertChanges = store.typedChanges
            .filter { !$0.isDisjoint(with: [.tasks, .timeBlocks, .events]) }
            .void()
        Observable.merge(alertChanges,
                         wake,
                         timeZoneChange,
                         Observable<Int>.interval(.seconds(3600), scheduler: MainScheduler.instance).map { _ in () })
            .subscribe(onNext: { [weak self] in Task { await self?.refresh() } })
            .disposed(by: bag)
        await refresh()
    }

    private func installAuthRetryObserverIfNeeded() {
        guard authRetryDisposable == nil else { return }
        authRetryDisposable = appNotificationCenter.rx.notification(NSApplication.didBecomeActiveNotification)
            .subscribe(onNext: { [weak self] _ in
                guard let self, !self.started, !self.retryingAuth else { return }
                self.retryingAuth = true
                Task { @MainActor [weak self] in
                    defer { self?.retryingAuth = false }
                    await self?.start()
                }
            })
    }

    func refresh() async {
        dirty = true
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        while dirty {
            dirty = false
            do { try await reconcile() }
            catch { NSLog("Margin alert scheduling failed: %@", error.localizedDescription) }
        }
    }

    private func reconcile() async throws {
        let now = dates.now
        let through = now.addingTimeInterval(48 * 3600)
        let store = self.store
        let alerts = try await Task.detached(priority: .utility) {
            try store.upcomingAlerts(after: now, through: through)
        }.value
        let pending = await center.pendingNotificationRequests()
        let wanted = Set(alerts.map(\.id))
        let stale = pending.map(\.identifier).filter { $0.hasPrefix(LocalWorkspaceAlert.prefix) && !wanted.contains($0) }
        if !stale.isEmpty { center.removePendingNotificationRequests(withIdentifiers: stale) }
        let existing = Dictionary(uniqueKeysWithValues: pending.map { ($0.identifier, $0) })
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        // Calendar triggers truncate sub-second components; round up so an
        // alert less than a second away is never scheduled in the past.
        for alert in alerts where triggerDate(for: alert) > now {
            let content = UNMutableNotificationContent()
            content.title = alert.title
            content.sound = .default
            // Repeated firing must still follow the real due time, so schedule
            // the rounded timestamp rather than a drifting "now + 1".
            let triggerDate = triggerDate(for: alert)
            let components = calendar.dateComponents([.calendar, .timeZone, .year, .month, .day, .hour, .minute, .second], from: triggerDate)
            if let request = existing[alert.id], request.content.title == alert.title,
               let trigger = request.trigger as? UNCalendarNotificationTrigger, trigger.dateComponents == components {
                continue
            }
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            do {
                try await center.add(.init(identifier: alert.id, content: content, trigger: trigger))
            } catch {
                // A failed request should not prevent later alerts from being scheduled.
                NSLog("Margin could not schedule a local alert: %@", error.localizedDescription)
            }
        }
    }

    private func triggerDate(for alert: LocalWorkspaceAlert) -> Date {
        Date(timeIntervalSinceReferenceDate: ceil(alert.date.timeIntervalSinceReferenceDate))
    }
}
