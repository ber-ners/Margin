//
//  MockCalendarServiceProvider.swift
//  Calendr
//
//  Created by Paker on 05/07/2021.
//

#if DEBUG

import Foundation
import RxSwift

typealias RescheduleReminderArgs = (date: Date, isAllDay: Bool, preserveCompletion: Bool, preserveAlarms: Bool)
typealias CreateReminderArgs = (title: String, calendar: String, date: Date?, isAllDay: Bool, notes: String?)
typealias CreateEventArgs = (
    title: String,
    calendar: String,
    start: Date,
    end: Date,
    isAllDay: Bool,
    location: String?,
    url: URL?,
    notes: String?,
    alertOffset: TimeInterval?,
    timeZone: TimeZone
)
typealias UpdateReminderArgs = (
    id: String, title: String, calendar: String, date: Date?, isAllDay: Bool, notes: String?, updateDueDate: Bool
)
typealias UpdateEventArgs = (
    id: String,
    eventIdentifier: String?,
    occurrenceDate: Date,
    originalStart: Date,
    title: String,
    calendar: String,
    start: Date,
    end: Date,
    isAllDay: Bool,
    location: String?,
    url: URL?,
    notes: String?,
    alertOffset: TimeInterval?,
    timeZone: TimeZone?,
    fields: Set<EventEditField>
)
typealias EventsArgs = (start: Date, end: Date, calendars: [String])
typealias DeleteEventArgs = (id: String, date: Date, scope: EventDeletionScope)

class MockCalendarServiceProvider: CalendarServiceProviding {

    let (changeObservable, changeObserver) = PublishSubject<Void>.pipe()

    let (spyEventsObservable, spyEventsObserver) = PublishSubject<EventsArgs>.pipe()
    let (spyCreateReminderObservable, spyCreateReminderObserver) = PublishSubject<CreateReminderArgs>.pipe()
    let (spyCreateEventObservable, spyCreateEventObserver) = PublishSubject<CreateEventArgs>.pipe()
    let (spyUpdateReminderObservable, spyUpdateReminderObserver) = PublishSubject<UpdateReminderArgs>.pipe()
    let (spyUpdateEventObservable, spyUpdateEventObserver) = PublishSubject<UpdateEventArgs>.pipe()
    let (spyCompleteReminderObservable, spyCompleteReminderObserver) = PublishSubject<Bool>.pipe()
    let (spyRescheduleReminderObservable, spyRescheduleReminderObserver) = PublishSubject<RescheduleReminderArgs>.pipe()
    let (spyChangeEventStatusObservable, spyChangeEventStatusObserver) = PublishSubject<EventStatus>.pipe()
    let (spyDeleteEventObservable, spyDeleteEventObserver) = PublishSubject<DeleteEventArgs>.pipe()

    var didRequestAccess: (() -> Void)?

    var m_events: [EventModel]
    var m_calendars: [CalendarModel]
    var m_defaultCalendarId: String?
    var m_undatedReminders: [EventModel] = []
    var m_hasCalendarAccess = true
    var m_hasReminderAccess = true
    let dateProvider: DateProviding?

    init(
        events: [EventModel] = [],
        calendars: [CalendarModel] = [],
        dateProvider: DateProviding? = nil
    ) {
        self.m_events = events
        self.m_calendars = calendars
        self.dateProvider = dateProvider
    }

    func requestAccess() {
        didRequestAccess?()
        changeObserver.onNext(())
    }

    func calendars() -> Single<[CalendarModel]> { .just(m_calendars) }

    func calendars(forNew type: CalendarEntityType, includeAccountEmail: Bool) -> Single<[CalendarModel]> { .just(m_calendars) }

    func defaultCalendar(forNew type: CalendarEntityType, includeAccountEmail: Bool) -> CalendarModel? {
        m_calendars.first { $0.id == m_defaultCalendarId }
    }

    func hasAccess(to entityType: CalendarEntityType) -> Bool {
        entityType == .event ? m_hasCalendarAccess : m_hasReminderAccess
    }

    func dueAndOverdueReminders(on date: Date, calendars: [String]) -> Single<[EventModel]> {
        guard m_hasReminderAccess, !calendars.isEmpty else { return .just([]) }
        let calendar = dateProvider?.calendar ?? .gregorian
        let day = calendar.dateInterval(of: .day, for: date)!

        return .just(m_events.filter {
            guard case .reminder(let completed) = $0.type else { return false }
            return !$0.isUndated && ($0.calendar.id.isEmpty || calendars.contains($0.calendar.id))
                && $0.start < day.end && (!completed || $0.start >= day.start)
        })
    }

    func undatedIncompleteReminders(calendars: [String]) -> Single<[EventModel]> {
        guard m_hasReminderAccess, !calendars.isEmpty else { return .just([]) }
        return .just(m_undatedReminders.filter {
            $0.type == .reminder(completed: false) && ($0.calendar.id.isEmpty || calendars.contains($0.calendar.id))
        })
    }

    func events(from start: Date, to end: Date, calendars: [String]) -> Single<[EventModel]> {
        spyEventsObserver.onNext((start, end, calendars))

        var events = m_events

        if !calendars.isEmpty {
            events = events.filter { $0.calendar.id.isEmpty || calendars.contains($0.calendar.id) }
        }

        if let dateProvider {
            let calendar = dateProvider.calendar
            events = events.filter {
                calendar.isDay($0.start, inDays: (start, end))
                ||
                calendar.isDay($0.end, inDays: (start, end))
            }
        }

        return .just(events)
    }

    func calendarEvents(from start: Date, to end: Date, calendars: [String]) -> Single<[EventModel]> {
        guard m_hasCalendarAccess, !calendars.isEmpty else { return .just([]) }
        spyEventsObserver.onNext((start, end, calendars))
        return .just(m_events.filter {
            !$0.type.isReminder && ($0.calendar.id.isEmpty || calendars.contains($0.calendar.id))
                && $0.start < end && ($0.end > start || $0.start >= start)
        })
    }

    func completeReminder(id: String, complete: Bool, allowLegacyRecovery: Bool) -> Completable {
        spyCompleteReminderObserver.onNext(complete)
        return .empty()
    }

    func rescheduleReminder(
        id: String, to date: Date, isAllDay: Bool, preserveCompletion: Bool, preserveAlarms: Bool
    ) -> Completable {
        spyRescheduleReminderObserver.onNext((date, isAllDay, preserveCompletion, preserveAlarms))
        return .empty()
    }

    func changeEventStatus(id: String, date: Date, to status: EventStatus) -> Completable {
        spyChangeEventStatusObserver.onNext(status)
        return .empty()
    }

    func deleteEvent(id: String, date: Date, scope: EventDeletionScope) -> Completable {
        spyDeleteEventObserver.onNext((id, date, scope))
        return .empty()
    }

    func createReminder(title: String, calendar: String, date: Date?, isAllDay: Bool, notes: String?) -> Completable {
        spyCreateReminderObserver.onNext((title, calendar, date, isAllDay, notes))
        return .empty()
    }

    func createEvent(
        title: String,
        calendar: String,
        start: Date,
        end: Date,
        isAllDay: Bool,
        location: String?,
        url: URL?,
        notes: String?,
        alertOffset: TimeInterval?,
        timeZone: TimeZone
    ) -> Completable {
        spyCreateEventObserver.onNext((title, calendar, start, end, isAllDay, location, url, notes, alertOffset, timeZone))
        return .empty()
    }

    func updateReminder(
        id: String, title: String, calendar: String, date: Date?, isAllDay: Bool, notes: String?, updateDueDate: Bool
    ) -> Completable {
        spyUpdateReminderObserver.onNext((id, title, calendar, date, isAllDay, notes, updateDueDate))
        return .empty()
    }

    func updateEvent(
        id: String,
        eventIdentifier: String?,
        occurrenceDate: Date,
        originalStart: Date,
        title: String,
        calendar: String,
        start: Date,
        end: Date,
        isAllDay: Bool,
        location: String?,
        url: URL?,
        notes: String?,
        alertOffset: TimeInterval?,
        timeZone: TimeZone?,
        fields: Set<EventEditField>
    ) -> Completable {
        spyUpdateEventObserver.onNext((
            id, eventIdentifier, occurrenceDate, originalStart, title, calendar, start, end,
            isAllDay, location, url, notes, alertOffset, timeZone, fields
        ))
        return .empty()
    }
}

// MARK: - Helpers

extension MockCalendarServiceProvider {

    func changeEvents(_ events: [EventModel]) {
        m_events = events
        changeObserver.onNext(())
    }
}

#endif
