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
        let clause = """
            WHERE start + json_extract(payload,'$.alertOffset') > CAST(? AS REAL)
            AND start + json_extract(payload,'$.alertOffset') <= CAST(? AS REAL)
            ORDER BY start + json_extract(payload,'$.alertOffset'), id LIMIT 50
            """
        let args = [String(start.timeIntervalSinceReferenceDate), String(end.timeIntervalSinceReferenceDate)]
        return try database.inTransaction { _ in
            var alerts: [LocalWorkspaceAlert] = []
            for event in try all(LocalEvent.self, clause, args) {
                guard let offset = event.alertOffset else { continue }
                alerts.append(.init(id: LocalWorkspaceAlert.prefix + "event." + event.id.uuidString, title: event.title,
                                    date: event.startDate.addingTimeInterval(offset)))
            }
            for block in try all(LocalTimeBlock.self, clause, args) {
                guard let offset = block.alertOffset else { continue }
                let task = try record(LocalTask.self, block.taskId)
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
    private var started = false
    private var refreshing = false
    private var dirty = false

    init(notifications: LocalNotificationProviding, store: LocalWorkspaceStoring, dateProvider: DateProviding,
         center: PendingLocalNotificationScheduling = UNUserNotificationCenter.current()) {
        self.notifications = notifications
        self.store = store
        dates = dateProvider
        self.center = center
    }

    func start() async {
        guard !started else { return }
        started = true
        guard await notifications.requestAuthorization() else {
            started = false
            return
        }
        Observable.merge(store.changeObservable,
                         Observable<Int>.interval(.seconds(3600), scheduler: MainScheduler.instance).map { _ in () })
            .subscribe(onNext: { [weak self] in Task { await self?.refresh() } })
            .disposed(by: bag)
        await refresh()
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
        let alerts = try store.upcomingAlerts(after: now, through: now.addingTimeInterval(48 * 3600))
        let pending = await center.pendingNotificationRequests()
        let wanted = Set(alerts.map(\.id))
        let stale = pending.map(\.identifier).filter { $0.hasPrefix(LocalWorkspaceAlert.prefix) && !wanted.contains($0) }
        if !stale.isEmpty { center.removePendingNotificationRequests(withIdentifiers: stale) }
        let existing = Dictionary(uniqueKeysWithValues: pending.map { ($0.identifier, $0) })
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        for alert in alerts where alert.date > dates.now {
            let content = UNMutableNotificationContent()
            content.title = alert.title
            content.sound = .default
            let components = calendar.dateComponents([.calendar, .timeZone, .year, .month, .day, .hour, .minute, .second], from: alert.date)
            if let request = existing[alert.id], request.content.title == alert.title,
               let trigger = request.trigger as? UNCalendarNotificationTrigger, trigger.dateComponents == components {
                continue
            }
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            try await center.add(.init(identifier: alert.id, content: content, trigger: trigger))
        }
    }
}
