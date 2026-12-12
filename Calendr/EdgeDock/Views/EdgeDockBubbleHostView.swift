//
//  EdgeDockBubbleHostView.swift
//  Calendr
//
//  Created for Margin Edge Dock (Phase 3).
//  Public macOS APIs only.
//

import AppKit

/// Unified container view for `BubblePanel` that switches between the module views
/// and forwards user intents without maintaining duplicate state caches.
final class EdgeDockBubbleHostView: EdgeDockFlippedView {

    var onFocusRequest: ((NSResponder) -> Void)?
    var onEscape: (() -> Void)?
    var onSelectDate: ((Date) -> Void)?
    var onOpenCalendarApp: (() -> Void)?
    var onToggleReminder: ((String, Bool) -> Void)?
    var onRescheduleReminder: ((String, Date, Bool) -> Void)?
    var onQuickCreateReminder: ((String, Date) -> Void)?
    var onQuickCreateEvent: ((String, Date) -> Void)?
    var onEditItem: ((EventModel) -> Void)?
    var onOpenEvent: ((EventModel) -> Void)?
    /// Forwarded only when the user taps an optional permission card. It never gates
    /// module switching or local-first quick capture.
    var onOpenPrivacySettings: ((CalendarEntityType) -> Void)?
    var onOpenFullEditor: ((CalendarEntityType, Date, String) -> Void)?
    var onInboxSearchQueryChange: ((String) -> Void)?
    var onAddCapture: ((String) -> Bool)?
    var onUpdateCapture: ((UUID, String) -> Void)?
    var onAttemptUpdateCapture: ((UUID, String) -> Bool)?
    var onConvertCaptureToReminder: ((UUID) -> Void)?
    var onConvertCaptureToEvent: ((UUID) -> Void)?
    var onArchiveCapture: ((UUID) -> Void)?
    var onRestoreCapture: ((UUID) -> Void)?
    var onDeleteCapture: ((UUID) -> Void)?
    var onOpenQuickCapture: (() -> Void)?
    var onInboxLayoutChange: (() -> Void)?

    private(set) var currentKind: EdgeDockModuleKind = .date
    private var latestSnapshot: EdgeDockDashboardSnapshot?

    private let dateView = DateModuleBubbleView()
    private let tasksView = TasksModuleBubbleView()
    private let eventsView = EventsModuleBubbleView()
    private let quickAddView = QuickAddModuleBubbleView()
    private let inboxView = InboxBubbleView()
    private var childBottomConstraints: [EdgeDockModuleKind: NSLayoutConstraint] = [:]

    var textInputResponder: NSResponder? {
        switch currentKind {
        case .tasks:
            return tasksView.textInputResponder
        case .quickAdd:
            return quickAddView.textInputResponder
        case .inbox:
            return inboxView.textInputResponder
        case .date, .events:
            return nil
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupView()
        wireCallbacks()
        updateActiveSubview()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func preferredContentHeight(maxHeight: CGFloat) -> CGFloat {
        switch currentKind {
        case .date:
            return dateView.preferredContentHeight(maxHeight: maxHeight)
        case .tasks:
            return tasksView.preferredContentHeight(maxHeight: maxHeight)
        case .events:
            return eventsView.preferredContentHeight(maxHeight: maxHeight)
        case .quickAdd:
            return quickAddView.preferredContentHeight(maxHeight: maxHeight)
        case .inbox:
            return inboxView.preferredContentHeight(maxHeight: maxHeight)
        }
    }

    func configure(kind: EdgeDockModuleKind, snapshot: EdgeDockDashboardSnapshot?, calendar: Calendar = .current) {
        currentKind = kind
        latestSnapshot = snapshot

        updateActiveSubview()

        let referenceDate = snapshot?.date.today ?? Date()

        switch kind {
        case .date:
            if let snapshot {
                dateView.configure(with: snapshot.date, calendar: calendar)
            }
        case .tasks:
            if let snapshot {
                tasksView.configure(
                    with: snapshot.tasks,
                    hasReminderAccess: snapshot.authorization.hasReminderAccess,
                    referenceDate: referenceDate,
                    calendar: calendar
                )
            }
        case .events:
            if let snapshot {
                eventsView.configure(
                    with: snapshot.events,
                    hasCalendarAccess: snapshot.authorization.hasCalendarAccess,
                    calendar: calendar
                )
            }
        case .quickAdd:
            quickAddView.configure(referenceDate: referenceDate, calendar: calendar)
        case .inbox:
            let inbox = snapshot?.inbox ?? .empty
            let pendingRows = inbox.visibleItems.map { item in
                InboxRowModel(
                    id: item.id,
                    text: item.text,
                    detectedURLs: item.detectedURLs,
                    tags: item.tags,
                    createdAt: item.createdAt,
                    isArchived: false,
                    convertedKind: item.convertedKind
                )
            }
            let filteredArchived = inbox.searchQuery.isEmpty
                ? inbox.archivedItems
                : inbox.archivedItems.filter { $0.matches(query: inbox.searchQuery) }
            let archivedRows = filteredArchived.map { item in
                InboxRowModel(
                    id: item.id,
                    text: item.text,
                    detectedURLs: item.detectedURLs,
                    tags: item.tags,
                    createdAt: item.createdAt,
                    isArchived: item.status != .pending,
                    convertedKind: item.convertedKind
                )
            }
            inboxView.configure(
                items: pendingRows,
                archivedItems: archivedRows,
                totalPendingCount: inbox.pendingCount
            )
        }

        invalidateIntrinsicContentSize()
    }

    func endInboxEditing() {
        inboxView.endEditing()
    }

    func refreshAppearance() {
        dateView.refreshAppearance()
        tasksView.refreshAppearance()
        eventsView.refreshAppearance()
        quickAddView.refreshAppearance()
        inboxView.refreshAppearance()
    }

    // MARK: - Setup

    private func setupView() {
        wantsLayer = true
        clipsToBounds = true

        let children: [(EdgeDockModuleKind, NSView)] = [
            (.date, dateView),
            (.tasks, tasksView),
            (.events, eventsView),
            (.quickAdd, quickAddView),
            (.inbox, inboxView)
        ]

        for (kind, child) in children {
            addSubview(child)
            child.translatesAutoresizingMaskIntoConstraints = false
            let bottomConstraint = child.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor)
            childBottomConstraints[kind] = bottomConstraint
            NSLayoutConstraint.activate([
                child.topAnchor.constraint(equalTo: topAnchor),
                child.leadingAnchor.constraint(equalTo: leadingAnchor),
                child.trailingAnchor.constraint(equalTo: trailingAnchor)
            ])
        }
    }

    private func wireCallbacks() {
        dateView.onSelectDate = { [weak self] date in
            self?.onSelectDate?(date)
        }
        dateView.onOpenCalendarApp = { [weak self] in
            self?.onOpenCalendarApp?()
        }

        tasksView.onFocusRequest = { [weak self] responder in
            self?.onFocusRequest?(responder)
        }
        tasksView.onEscape = { [weak self] in
            self?.onEscape?()
        }
        tasksView.onToggleReminder = { [weak self] id, complete in
            self?.onToggleReminder?(id, complete)
        }
        tasksView.onRescheduleReminder = { [weak self] id, date, isAllDay in
            self?.onRescheduleReminder?(id, date, isAllDay)
        }
        tasksView.onQuickCreateReminder = { [weak self] title in
            guard let self else { return }
            let targetDate = self.latestSnapshot?.date.today ?? Date()
            self.onQuickCreateReminder?(title, targetDate)
        }
        tasksView.onEditItem = { [weak self] event in
            self?.onEditItem?(event)
        }
        tasksView.onOpenPrivacySettings = { [weak self] entity in
            self?.onOpenPrivacySettings?(entity)
        }

        eventsView.onOpenEvent = { [weak self] event in
            self?.onOpenEvent?(event)
        }
        eventsView.onEditItem = { [weak self] event in
            self?.onEditItem?(event)
        }
        eventsView.onOpenPrivacySettings = { [weak self] entity in
            self?.onOpenPrivacySettings?(entity)
        }

        quickAddView.onFocusRequest = { [weak self] responder in
            self?.onFocusRequest?(responder)
        }
        quickAddView.onEscape = { [weak self] in
            self?.onEscape?()
        }
        quickAddView.onQuickCreateReminder = { [weak self] title, date in
            self?.onQuickCreateReminder?(title, date)
        }
        quickAddView.onQuickCreateEvent = { [weak self] title, date in
            self?.onQuickCreateEvent?(title, date)
        }
        quickAddView.onOpenFullEditor = { [weak self] entity, date, title in
            self?.onOpenFullEditor?(entity, date, title)
        }
        quickAddView.onOpenQuickCapture = { [weak self] in self?.onOpenQuickCapture?() }

        inboxView.onFocusRequest = { [weak self] in self?.onFocusRequest?($0) }
        inboxView.onEscape = { [weak self] in self?.onEscape?() }
        inboxView.onSearchQueryChange = { [weak self] in self?.onInboxSearchQueryChange?($0) }
        inboxView.onAddItem = { [weak self] in self?.onAddCapture?($0) ?? false }
        inboxView.onUpdateItem = { [weak self] in self?.onUpdateCapture?($0, $1) }
        inboxView.onAttemptUpdateItem = { [weak self] id, text in
            if let handler = self?.onAttemptUpdateCapture {
                return handler(id, text)
            }
            self?.onUpdateCapture?(id, text)
            return true
        }
        inboxView.onConvertToReminder = { [weak self] in self?.onConvertCaptureToReminder?($0) }
        inboxView.onConvertToEvent = { [weak self] in self?.onConvertCaptureToEvent?($0) }
        inboxView.onArchiveItem = { [weak self] in self?.onArchiveCapture?($0) }
        inboxView.onRestoreItem = { [weak self] in self?.onRestoreCapture?($0) }
        inboxView.onDeleteItem = { [weak self] in self?.onDeleteCapture?($0) }
        inboxView.onPreferredHeightChange = { [weak self] in self?.onInboxLayoutChange?() }
    }

    private func updateActiveSubview() {
        dateView.isHidden = currentKind != .date
        tasksView.isHidden = currentKind != .tasks
        eventsView.isHidden = currentKind != .events
        quickAddView.isHidden = currentKind != .quickAdd
        inboxView.isHidden = currentKind != .inbox
        for (kind, constraint) in childBottomConstraints {
            constraint.isActive = (kind == currentKind)
        }
    }
}
