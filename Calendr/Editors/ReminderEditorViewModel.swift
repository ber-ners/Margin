//
//  ReminderEditorViewModel.swift
//  Calendr
//
//  Created by Paker on 23/10/2025.
//

import AppKit
import Observation
import RxSwift

@Observation.Observable
class ReminderEditorViewModel: HostingWindowControllerDelegate {

    var title = ""
    var dueDate: Date {
        didSet {
            if dueDate != oldValue { hasDueDate = true }
        }
    }
    var hasDueDate: Bool
    var isAllDay = false
    var notes = ""
    var isCloseConfirmationVisible = false
    var isErrorVisible = false

    private(set) var calendarSections: [CalendarSection] = []
    var selectedCalendarId: String?

    var selectedCalendarColor: NSColor {
        calendarSections
            .flatMap(\.calendars)
            .first { $0.id == selectedCalendarId }?
            .color ?? .clear
    }

    private(set) var error: UnexpectedError? {
        didSet {
            if error != nil {
                isErrorVisible = true
            }
        }
    }

    private let calendarService: CalendarServiceProviding
    private let editingEvent: EventModel?
    private let initialDueDate: Date
    private let scheduler: ImmediateSchedulerType

    private let disposeBag = DisposeBag()
    private var isSaving = false

    init(
        dueDate: Date,
        calendarService: CalendarServiceProviding,
        scheduler: ImmediateSchedulerType,
        editingEvent: EventModel? = nil
    ) {
        let initialDueDate = editingEvent.flatMap { $0.isUndated ? nil : $0.start } ?? dueDate
        self.dueDate = initialDueDate
        self.hasDueDate = editingEvent != nil && editingEvent?.isUndated != true
        self.initialDueDate = initialDueDate
        self.editingEvent = editingEvent
        self.calendarService = calendarService
        self.scheduler = scheduler

        if let editingEvent {
            title = editingEvent.title
            isAllDay = editingEvent.isAllDay
            notes = editingEvent.notes ?? ""
        }

        loadCalendars()
    }

    var isEditing: Bool { editingEvent != nil }

    var onCloseConfirmed: (() -> Void)?

    func confirmClose() {
        isCloseConfirmationVisible = false
        onCloseConfirmed?()
    }

    func dismissError() {
        isErrorVisible = false
        error = nil
    }

    var hasValidInput: Bool {
        title.trimmed.isNotBlank && selectedCalendarId != nil
    }

    func saveReminder() {
        guard !isSaving, hasValidInput, let selectedCalendarId else { return }
        isSaving = true

        let save: Completable
        if let editingEvent {
            save = calendarService.updateReminder(
                id: editingEvent.id,
                title: title.trimmed,
                calendar: selectedCalendarId,
                date: hasDueDate ? dueDate : nil,
                isAllDay: isAllDay,
                notes: notes == (editingEvent.notes ?? "") ? editingEvent.notes : notes.trimmed.notEmpty,
                updateDueDate: dueDateChanged(from: editingEvent)
            )
        } else {
            save = calendarService.createReminder(
                title: title.trimmed,
                calendar: selectedCalendarId,
                date: nil,
                isAllDay: false,
                notes: notes.trimmed.notEmpty
            )
        }
        save.observe(on: scheduler)
            .subscribe(onCompleted: { [weak self] in
                self?.isSaving = false
                self?.confirmClose()
            }, onError: { [weak self] error in
                self?.isSaving = false
                self?.error = error.unexpected
            })
            .disposed(by: disposeBag)
    }

    func requestWindowClose() -> Bool {
        if hasUnsavedChanges {
            isCloseConfirmationVisible = true
        }
        return !isCloseConfirmationVisible
    }

    // MARK: - Private

    private var hasUnsavedChanges: Bool {
        guard let editingEvent else {
            return [title, notes].contains(where: \.isNotBlank)
        }
        return title != editingEvent.title || notes != (editingEvent.notes ?? "")
            || dueDateChanged(from: editingEvent)
            || selectedCalendarId.map { $0 != editingEvent.calendar.id } == true
    }

    private func dueDateChanged(from editingEvent: EventModel) -> Bool {
        false
    }

    private func loadCalendars() {

        calendarService.calendars(forNew: .reminder)
            .observe(on: scheduler)
            .subscribe(onSuccess: { [weak self] calendars in
                self?.setupCalendars(calendars)
            }, onFailure: { [weak self] error in
                self?.error = error.unexpected
            })
            .disposed(by: disposeBag)
    }

    private func setupCalendars(_ calendars: [CalendarModel]) {

        calendarSections = calendars.groupedByAccount()

        if let editingEvent {
            selectedCalendarId = calendars.first { $0.id == editingEvent.calendar.id }?.id
            return
        }

        let defaultId = calendarService.defaultCalendar(forNew: .reminder)?.id

        if let defaultId, calendars.contains(where: { $0.id == defaultId }) {
            selectedCalendarId = defaultId
        } else if let first = calendarSections.first?.calendars.first {
            selectedCalendarId = first.id
        }
    }
}
