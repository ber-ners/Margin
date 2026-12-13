//
//  CalendarServiceProvider.swift
//  Calendr
//
//  Created by Paker on 31/12/20.
//

import Foundation
import RxSwift

enum CalendarEntityType {
    case event
    case reminder
}

enum EventDeletionScope: Equatable {
    case thisEvent
    case futureEvents
}

protocol CalendarServiceProviding {

    var changeObservable: Observable<Void> { get }

    func calendars() -> Single<[CalendarModel]>
    func calendars(forNew type: CalendarEntityType, includeAccountEmail: Bool) -> Single<[CalendarModel]>
    func defaultCalendar(forNew type: CalendarEntityType, includeAccountEmail: Bool) -> CalendarModel?
    func hasAccess(to entityType: CalendarEntityType) -> Bool
    func events(from start: Date, to end: Date, calendars: [String]) -> Single<[EventModel]>
    func calendarEvents(from start: Date, to end: Date, calendars: [String]) -> Single<[EventModel]>
    func dueAndOverdueReminders(on date: Date, calendars: [String]) -> Single<[EventModel]>
    func undatedIncompleteReminders(calendars: [String]) -> Single<[EventModel]>

    func createReminder(title: String, calendar: String, date: Date?, isAllDay: Bool, notes: String?) -> Completable
    func updateReminder(
        id: String, title: String, calendar: String, date: Date?, isAllDay: Bool, notes: String?, updateDueDate: Bool
    ) -> Completable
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
    ) -> Completable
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
    ) -> Completable
    func completeReminder(id: String, complete: Bool, allowLegacyRecovery: Bool) -> Completable
    func rescheduleReminder(
        id: String, to: Date, isAllDay: Bool, preserveCompletion: Bool, preserveAlarms: Bool
    ) -> Completable

    func changeEventStatus(id: String, date: Date, to: EventStatus) -> Completable
    func deleteEvent(id: String, date: Date, scope: EventDeletionScope) -> Completable

    @MainActor func requestAccess()
}

extension CalendarServiceProviding {
    func calendars(forNew type: CalendarEntityType) -> Single<[CalendarModel]> {
        calendars(forNew: type, includeAccountEmail: true)
    }

    func defaultCalendar(forNew type: CalendarEntityType) -> CalendarModel? {
        defaultCalendar(forNew: type, includeAccountEmail: true)
    }

    func completeReminder(id: String, complete: Bool) -> Completable {
        completeReminder(id: id, complete: complete, allowLegacyRecovery: true)
    }

    func rescheduleReminder(id: String, to date: Date, isAllDay: Bool) -> Completable {
        rescheduleReminder(id: id, to: date, isAllDay: isAllDay, preserveCompletion: false, preserveAlarms: false)
    }
}

enum PrivacyEntity: String {
    case calendars
    case reminders
}

extension URL {
    static func privacySettings(for entity: PrivacyEntity) -> URL {
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(entity.rawValue.ucfirst)")!
    }
}
