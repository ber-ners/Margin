import AppKit
import RxSwift

final class LocalCalendarServiceProvider: CalendarServiceProviding {
    private let store: LocalWorkspaceStore
    private let dateProvider: DateProviding
    private let scheduler: SchedulerType
    private let queryScheduler: SchedulerType
    private let cacheLock = NSLock()
    private var cachedCollections: [LocalCollection]?
    private var cacheGeneration: UInt64 = 0
    private let disposeBag = DisposeBag()
    let changeObservable: Observable<Void>

    init(store: LocalWorkspaceStore, dateProvider: DateProviding, scheduler: SchedulerType = MainScheduler.instance,
         queryScheduler: SchedulerType = SerialDispatchQueueScheduler(qos: .userInitiated,
                                                                     internalSerialQueueName: "io.github.ber-ners.Margin.localdb")) {
        self.store = store
        self.dateProvider = dateProvider
        self.scheduler = scheduler
        self.queryScheduler = queryScheduler
        self.changeObservable = store.typedChanges
            .filter { !$0.isDisjoint(with: [.collections, .tasks, .timeBlocks, .events]) }
            .observe(on: MainScheduler.asyncInstance)
            .void()
            .share()

        // Invalidate the collection cache synchronously when collection mutations commit.
        store.typedChanges
            .filter { $0.contains(.collections) }
            .subscribe(onNext: { [weak self] _ in
                guard let self else { return }
                self.cacheLock.withLock {
                    self.cacheGeneration &+= 1
                    self.cachedCollections = nil
                }
            })
            .disposed(by: disposeBag)
    }

    private func collectionsSnapshot() throws -> [LocalCollection] {
        let (cached, generation): ([LocalCollection]?, UInt64) = cacheLock.withLock {
            (cachedCollections, cacheGeneration)
        }
        if let cached {
            return cached
        }
        let fresh = try store.collectionSnapshot()
        cacheLock.withLock {
            if cacheGeneration == generation {
                cachedCollections = fresh
            }
        }
        return fresh
    }

    func hasAccess(to entityType: CalendarEntityType) -> Bool { true }
    @MainActor func requestAccess() {}

    private func read<T>(_ query: @escaping () throws -> T) -> Single<T> {
        Single.deferred { .just(try self.store.database.readTransaction { _ in try query() }) }
            .subscribe(on: queryScheduler)
            .observe(on: scheduler)
    }

    private func write(_ action: @escaping () throws -> Void) -> Completable {
        Completable.deferred { try action(); return .empty() }
            .subscribe(on: queryScheduler)
            .observe(on: scheduler)
    }

    private func kind(_ type: CalendarEntityType) -> LocalCollectionKind { type == .event ? .calendar : .taskList }

    func calendars() -> Single<[CalendarModel]> {
        read { try self.collectionsSnapshot().map(calendarModel) }
    }

    func calendars(forNew type: CalendarEntityType, includeAccountEmail: Bool) -> Single<[CalendarModel]> {
        read { try self.collectionsSnapshot().filter { $0.kind == self.kind(type) }.map(calendarModel) }
    }

    func defaultCalendar(forNew type: CalendarEntityType, includeAccountEmail: Bool) -> CalendarModel? {
        let cached = cacheLock.withLock { cachedCollections }
        let snapshot = cached ?? (try? store.database.readTransaction { _ in
            try self.collectionsSnapshot()
        })
        return snapshot?.first { $0.kind == kind(type) && $0.isDefault }.map(calendarModel)
    }

    private func selected(_ ids: [String]) throws -> [UUID: CalendarModel] {
        let ids = Set(ids.compactMap(UUID.init(uuidString:)))
        return Dictionary(uniqueKeysWithValues: try collectionsSnapshot().filter { ids.contains($0.id) }.map { ($0.id, calendarModel($0)) })
    }

    func calendarEvents(from start: Date, to end: Date, calendars: [String]) -> Single<[EventModel]> {
        read {
            let selected = try self.selected(calendars)
            guard !selected.isEmpty, start < end else { return [] }
            let blocks = try self.store.intersecting(LocalTimeBlock.self, start, end)
            return try self.scheduled(start, end, selected, blocks: blocks).sorted(by: chronological)
        }
    }

    func events(from start: Date, to end: Date, calendars: [String]) -> Single<[EventModel]> {
        read {
            let selected = try self.selected(calendars)
            guard !selected.isEmpty, start < end else { return [] }
            let blocks = try self.store.intersecting(LocalTimeBlock.self, start, end)
            let reminders = try self.reminders(selected, scheduledBlocks: self.firstBlocks(blocks)) { task in
                guard let anchor = task.isCompleted ? task.completedAt : task.dueDate else { return false }
                return start <= anchor && anchor < end
            }
            return try (self.scheduled(start, end, selected, blocks: blocks) + reminders).sorted(by: chronological)
        }
    }

    // Range queries are ordered by start and then ID.
    private func firstBlocks(_ blocks: [LocalTimeBlock]) -> [UUID: LocalTimeBlock] {
        var result: [UUID: LocalTimeBlock] = [:]
        for block in blocks {
            if result[block.taskId] == nil { result[block.taskId] = block }
        }
        return result
    }

    private func scheduledTaskIDs() throws -> Set<String> {
        Set(try store.database.rows("SELECT DISTINCT task_id FROM blocks"))
    }

    private func scheduled(_ start: Date, _ end: Date, _ calendars: [UUID: CalendarModel],
                           blocks: [LocalTimeBlock]) throws -> [EventModel] {
        var models: [EventModel] = []
        for event in try store.intersecting(LocalEvent.self, start, end) {
            guard let list = calendars[event.collectionId] else { continue }
            models.append(project(id: event.id.uuidString, title: event.title, start: event.startDate, end: event.endDate,
                                  allDay: event.isAllDay, calendar: list, location: event.location, notes: event.notes,
                                  url: event.url, zone: event.timeZoneIdentifier.flatMap(TimeZone.init(identifier:)), alert: event.alertOffset))
        }
        let tasks = try store.tasks(with: Set(blocks.map(\.taskId)))
        for block in blocks {
            guard let task = tasks[block.taskId], let list = calendars[task.collectionId] else { continue }
            models.append(project(id: "timeblock:\(block.id.uuidString)", external: task.id.uuidString, title: task.title,
                                  start: block.startDate, end: block.endDate, allDay: false, calendar: list,
                                  notes: task.notes, alert: block.alertOffset))
        }
        return models
    }

    private func reminders(
        _ calendars: [UUID: CalendarModel],
        scheduledBlocks: [UUID: LocalTimeBlock] = [:],
        matching: (LocalTask) -> Bool
    ) throws -> [EventModel] {
        let reference = dateProvider.calendar.startOfDay(for: dateProvider.now)
        return try store.taskSnapshot().compactMap { task in
            guard let list = calendars[task.collectionId] else { return nil }
            if let block = scheduledBlocks[task.id] {
                return project(id: task.id.uuidString, title: task.title, start: block.startDate, end: block.endDate,
                               allDay: false, calendar: list, type: .reminder(completed: task.isCompleted), notes: task.notes)
            }
            guard matching(task) else { return nil }
            let date = task.isCompleted ? (task.completedAt ?? task.dueDate ?? reference) : (task.dueDate ?? reference)
            return project(id: task.id.uuidString, title: task.title, start: date, end: dateProvider.calendar.endOfDay(for: date),
                           allDay: task.isAllDayDue || task.dueDate == nil,
                           calendar: list, type: .reminder(completed: task.isCompleted), notes: task.notes, undated: task.dueDate == nil)
        }.sorted(by: chronological)
    }

    func dueAndOverdueReminders(on date: Date, calendars: [String]) -> Single<[EventModel]> {
        read {
            guard let day = self.dateProvider.calendar.dateInterval(of: .day, for: date) else { return [] }
            let selected = try self.selected(calendars)
            guard !selected.isEmpty else { return [] }
            let blocks = try self.store.intersecting(LocalTimeBlock.self, day.start, day.end)
            let firstBlockByTask = self.firstBlocks(blocks)
            let scheduledIDs = try self.scheduledTaskIDs()
            return try self.reminders(selected, scheduledBlocks: firstBlockByTask) { task in
                guard let due = task.dueDate else { return false }
                guard !scheduledIDs.contains(task.id.uuidString) else { return false }
                return due < day.end && (!task.isCompleted || due >= day.start)
            }
        }
    }

    func undatedIncompleteReminders(calendars: [String]) -> Single<[EventModel]> {
        read {
            let selected = try self.selected(calendars)
            guard !selected.isEmpty else { return [] }
            let scheduledIDs = try self.scheduledTaskIDs()
            return try self.reminders(selected) {
                $0.dueDate == nil && !$0.isCompleted && !scheduledIDs.contains($0.id.uuidString)
            }
        }
    }

    private func dueDate(_ date: Date, allDay: Bool) -> Date {
        allDay ? dateProvider.calendar.startOfDay(for: date) : date
    }

    func createReminder(title: String, calendar: String, date: Date?, isAllDay: Bool, notes: String?) -> Completable {
        write {
            let dueDate = date.map { self.dueDate($0, allDay: isAllDay) }
            _ = try self.store.createTask(
                title: title,
                collectionId: uuid(calendar),
                notes: notes,
                dueDate: dueDate,
                isAllDayDue: dueDate != nil && isAllDay
            )
        }
    }

    func createUnscheduledTask(title: String, calendar: String) -> Completable {
        write { _ = try self.store.createTask(title: title, collectionId: uuid(calendar)) }
    }

    private func editTask(_ id: String, changes: WorkspaceChange = .tasks, _ edit: @escaping (inout LocalTask) throws -> Void) -> Completable {
        write {
            try self.store.mutate(changes: changes) {
                var task = try self.store.record(LocalTask.self, uuid(id))
                try edit(&task)
                try self.store.validate(task.collectionId, kind: .taskList)
                task.updatedAt = self.dateProvider.now
                try self.store.save(task)
            }
        }
    }

    func updateReminder(id: String, title: String, calendar: String, date: Date?, isAllDay: Bool, notes: String?, updateDueDate: Bool) -> Completable {
        editTask(id) { task in
            task.title = title
            task.collectionId = try uuid(calendar)
            task.notes = notes
            if updateDueDate {
                task.dueDate = date.map { self.dueDate($0, allDay: isAllDay) }
                task.isAllDayDue = task.dueDate != nil && isAllDay
            }
        }
    }

    func completeReminder(id: String, complete: Bool, allowLegacyRecovery: Bool) -> Completable {
        write {
            try self.store.setTaskCompleted(id: uuid(id), completed: complete, at: self.dateProvider.now)
        }
    }

    func rescheduleReminder(id: String, to: Date, isAllDay: Bool, preserveCompletion: Bool, preserveAlarms: Bool) -> Completable {
        editTask(id) { task in
            task.dueDate = self.dueDate(to, allDay: isAllDay)
            task.isAllDayDue = task.dueDate != nil && isAllDay
            if !preserveCompletion, task.isCompleted {
                try self.store.setTaskCompleted(id: task.id, completed: false, at: self.dateProvider.now)
                task.isCompleted = false
                task.completedAt = nil
            }
        }
    }

    func unscheduleTask(id: String) -> Completable {
        editTask(id, changes: [.tasks, .timeBlocks]) { task in
            task.dueDate = nil
            task.isAllDayDue = false
            try self.store.database.execute("DELETE FROM blocks WHERE task_id=?", [.text(task.id.uuidString)])
        }
    }

    func deleteTask(id: String) -> Completable {
        write { try self.store.deleteTask(id: uuid(id)) }
    }

    private func eventDates(_ start: Date, _ end: Date, allDay: Bool, zone: TimeZone?) throws -> (Date, Date) {
        guard allDay else { return (start, end) }
        var calendar = dateProvider.calendar
        if let zone { calendar.timeZone = zone }
        // A multi-day midnight is already exclusive. A local day can be 23 or 25 hours.
        let first = calendar.startOfDay(for: start)
        if end > start, end == calendar.startOfDay(for: end) { return (first, end) }
        guard let last = calendar.dateInterval(of: .day, for: end) else { throw LocalStoreError.invalidDateRange }
        return (first, last.end)
    }

    func createEvent(title: String, calendar: String, start: Date, end: Date, isAllDay: Bool, location: String?,
                     url: URL?, notes: String?, alertOffset: TimeInterval?, timeZone: TimeZone) -> Completable {
        write {
            let (start, end) = try self.eventDates(start, end, allDay: isAllDay, zone: timeZone)
            let date = self.dateProvider.now
            _ = try self.store.createEvent(LocalEvent(collectionId: uuid(calendar), title: title, startDate: start,
                endDate: end, isAllDay: isAllDay, location: location, url: url, notes: notes, alertOffset: alertOffset,
                timeZoneIdentifier: timeZone.identifier, createdAt: date, updatedAt: date))
        }
    }

    func updateEvent(id: String, eventIdentifier: String?, occurrenceDate: Date, originalStart: Date, title: String,
                     calendar: String, start: Date, end: Date, isAllDay: Bool, location: String?, url: URL?, notes: String?,
                     alertOffset: TimeInterval?, timeZone: TimeZone?, fields: Set<EventEditField>) -> Completable {
        write {
            let blockId = try timeBlockId(id)
            var changes: WorkspaceChange = blockId == nil ? .events : .timeBlocks
            if blockId != nil, !fields.isDisjoint(with: [.title, .notes]) { changes.insert(.tasks) }
            try self.store.mutate(changes: changes) {
                if let blockId {
                    guard fields.isSubset(of: [.start, .end, .alert, .title, .notes]) else { throw LocalStoreError.unsupportedEdit }
                    var block = try self.store.record(LocalTimeBlock.self, blockId)
                    if fields.contains(.start) { block.startDate = start }
                    if fields.contains(.end) { block.endDate = end }
                    if fields.contains(.alert) { block.alertOffset = alertOffset }
                    block.updatedAt = self.dateProvider.now
                    try self.store.save(block)
                    if fields.contains(.title) || fields.contains(.notes) {
                        var task = try self.store.record(LocalTask.self, block.taskId)
                        if fields.contains(.title) { task.title = title }
                        if fields.contains(.notes) { task.notes = notes }
                        task.updatedAt = self.dateProvider.now
                        try self.store.save(task)
                    }
                    return
                }
                var event = try self.store.record(LocalEvent.self, uuid(id))
                if fields.contains(.title) { event.title = title }
                if fields.contains(.calendar) {
                    event.collectionId = try uuid(calendar)
                    try self.store.validate(event.collectionId, kind: .calendar)
                }
                let zone = fields.contains(.timeZone) ? timeZone : event.timeZoneIdentifier.flatMap(TimeZone.init(identifier:))
                let wasAllDay = event.isAllDay
                let wantsAllDay = fields.contains(.isAllDay) ? isAllDay : wasAllDay
                var effectiveStart = start
                var effectiveEnd = end
                if wasAllDay, !fields.contains(.start) { effectiveStart = event.startDate }
                if wasAllDay, !fields.contains(.end) { effectiveEnd = event.endDate }
                let (normalizedStart, normalizedEnd) = try self.eventDates(effectiveStart, effectiveEnd, allDay: wantsAllDay, zone: zone)
                if fields.contains(.start) || wasAllDay != wantsAllDay { event.startDate = normalizedStart }
                if fields.contains(.end) || wasAllDay != wantsAllDay { event.endDate = normalizedEnd }
                if fields.contains(.isAllDay) { event.isAllDay = isAllDay }
                if fields.contains(.location) { event.location = location }
                if fields.contains(.url) { event.url = url }
                if fields.contains(.notes) { event.notes = notes }
                if fields.contains(.alert) { event.alertOffset = alertOffset }
                if fields.contains(.timeZone) { event.timeZoneIdentifier = timeZone?.identifier }
                event.updatedAt = self.dateProvider.now
                try self.store.save(event)
            }
        }
    }

    func deleteEvent(id: String, date: Date, scope: EventDeletionScope) -> Completable {
        write {
            if let block = try timeBlockId(id) { try self.store.deleteTimeBlock(id: block) }
            else {
                let key = try uuid(id)
                if try self.store.all(LocalTask.self, "WHERE id=?", [.text(key.uuidString)]).isEmpty {
                    try self.store.deleteEvent(id: key)
                } else { try self.store.deleteTask(id: key) }
            }
        }
    }

    func changeEventStatus(id: String, date: Date, to: EventStatus) -> Completable {
        // Local events have no invitation or attendee state.
        write {
            guard to == .accepted else { throw LocalStoreError.unsupportedEdit }
            if let key = try timeBlockId(id) { _ = try self.store.record(LocalTimeBlock.self, key) }
            else { _ = try self.store.record(LocalEvent.self, uuid(id)) }
        }
    }
}

private func uuid(_ text: String) throws -> UUID {
    guard let id = UUID(uuidString: text) else { throw LocalStoreError.missingRecord }
    return id
}

private func timeBlockId(_ text: String) throws -> UUID? {
    let prefix = "timeblock:"
    return text.hasPrefix(prefix) ? try uuid(String(text.dropFirst(prefix.count))) : nil
}

private func calendarModel(_ value: LocalCollection) -> CalendarModel {
    let rgb = UInt32(value.colorHex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0x4285F4
    let color = NSColor(srgbRed: CGFloat(rgb >> 16 & 255) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                        blue: CGFloat(rgb & 255) / 255, alpha: 1)
    return CalendarModel(id: value.id.uuidString, account: .init(title: "Margin", email: nil), title: value.title,
                         color: color, isSubscribed: false, allowsContentModifications: true)
}

private func chronological(_ a: EventModel, _ b: EventModel) -> Bool { (a.start, a.id) < (b.start, b.id) }

private func project(id: String, external: String? = nil, title: String, start: Date, end: Date, allDay: Bool,
                     calendar: CalendarModel, type: EventType = .event(.accepted), location: String? = nil,
                     notes: String? = nil, url: URL? = nil, zone: TimeZone? = nil, alert: TimeInterval? = nil,
                     undated: Bool = false) -> EventModel {
    EventModel(id: id, externalId: external ?? id, start: start, end: end, title: title, location: location,
               coordinates: nil, notes: notes, url: url, isAllDay: allDay, type: type, calendar: calendar,
               participants: [], timeZone: zone, hasRecurrenceRules: false, priority: nil, attachments: [],
               flagged: false, tags: [], alertOffset: alert, isUndated: undated, rawIsAllDay: allDay,
               rawTimeZone: zone, eventIdentifier: id, occurrenceDate: start)
}
