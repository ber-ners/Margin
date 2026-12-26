// swiftlint:disable all
// Generated using SwiftGen — https://github.com/SwiftGen/SwiftGen

import Foundation

// swiftlint:disable superfluous_disable_command file_length implicit_return prefer_self_in_static_references

// MARK: - Strings

// swiftlint:disable explicit_type_interface function_parameter_count identifier_name line_length
// swiftlint:disable nesting type_body_length type_name vertical_whitespace_opening_braces
internal enum Strings {
  /// Localizable.strings
  ///   Calendr
  /// 
  ///   Created by Paker on 20/02/2021.
  internal static let quit = Strings.tr("Localizable", "quit", fallback: "Quit")
  /// Search
  internal static let search = Strings.tr("Localizable", "search", fallback: "Search")
  internal enum About {
    /// Based on Calendr — © 2021 - %@ Carlos César Neves Enumo (MIT License)
    internal static func calendrCredit(_ p1: Any) -> String {
      return Strings.tr("Localizable", "about.calendr_credit", String(describing: p1), fallback: "Based on Calendr — © 2021 - %@ Carlos César Neves Enumo (MIT License)")
    }
    /// Calendr GitHub Repository
    internal static let calendrRepository = Strings.tr("Localizable", "about.calendr_repository", fallback: "Calendr GitHub Repository")
    /// Close
    internal static let close = Strings.tr("Localizable", "about.close", fallback: "Close")
    /// Open Source Licenses & Acknowledgments
    internal static let licensesAlertTitle = Strings.tr("Localizable", "about.licenses_alert_title", fallback: "Open Source Licenses & Acknowledgments")
    /// Margin is built upon the following MIT-licensed open source projects:
    internal static let licensesAlertMessage = Strings.tr("Localizable", "about.licenses_alert_message", fallback: "Margin is built upon the following MIT-licensed open source projects:")
    /// Licenses & Acknowledgments…
    internal static let licensesButton = Strings.tr("Localizable", "about.licenses_button", fallback: "Licenses & Acknowledgments…")
    /// View full MIT License attributions for Calendr and Token Monitor
    internal static let licensesHelp = Strings.tr("Localizable", "about.licenses_help", fallback: "View full MIT License attributions for Calendr and Token Monitor")
    /// Licenses and Acknowledgments
    internal static let licensesLabel = Strings.tr("Localizable", "about.licenses_label", fallback: "Licenses and Acknowledgments")
    /// Open source license texts
    internal static let licensesTextLabel = Strings.tr("Localizable", "about.licenses_text_label", fallback: "Open source license texts")
    /// Calendar, Tasks & Quick Capture
    internal static let subtitle = Strings.tr("Localizable", "about.subtitle", fallback: "Calendar, Tasks & Quick Capture")
    /// Edge Dock inspired by Token Monitor — © 2026 Javis (MIT License)
    internal static let tokenMonitorCredit = Strings.tr("Localizable", "about.token_monitor_credit", fallback: "Edge Dock inspired by Token Monitor — © 2026 Javis (MIT License)")
  }
  internal enum AccessRequired {
    /// Calendar pending 'Full access' authorization
    internal static let calendars = Strings.tr("Localizable", "access_required.calendars", fallback: "Calendar pending 'Full access' authorization")
    /// Cancel
    internal static let cancel = Strings.tr("Localizable", "access_required.cancel", fallback: "Cancel")
    /// Open Settings
    internal static let openSettings = Strings.tr("Localizable", "access_required.open_settings", fallback: "Open Settings")
    /// Reminders pending authorization
    internal static let reminders = Strings.tr("Localizable", "access_required.reminders", fallback: "Reminders pending authorization")
  }
  internal enum Attachments {
    internal enum Open {
      /// Authorize access to attachments
      internal static let authorize = Strings.tr("Localizable", "attachments.open.authorize", fallback: "Authorize access to attachments")
      /// Margin needs permission to access your attachments
      internal static let message = Strings.tr("Localizable", "attachments.open.message", fallback: "Margin needs permission to access your attachments")
    }
  }
  internal enum AutoUpdate {
    /// Cancel download
    internal static let cancelDownload = Strings.tr("Localizable", "auto_update.cancel_download", fallback: "Cancel download")
    /// Automatically check for updates
    internal static let checkAutomatically = Strings.tr("Localizable", "auto_update.check_automatically", fallback: "Automatically check for updates")
    /// Check for updates
    internal static let checkForUpdates = Strings.tr("Localizable", "auto_update.check_for_updates", fallback: "Check for updates")
    /// Contacting release channel…
    internal static let checkingChannel = Strings.tr("Localizable", "auto_update.checking_channel", fallback: "Contacting release channel…")
    /// Starting download…
    internal static let connecting = Strings.tr("Localizable", "auto_update.connecting", fallback: "Starting download…")
    /// Download in browser ↗
    internal static let downloadInBrowser = Strings.tr("Localizable", "auto_update.download_in_browser", fallback: "Download in browser ↗")
    /// Download update
    internal static let downloadUpdate = Strings.tr("Localizable", "auto_update.download_update", fallback: "Download update")
    /// Downloading version %@
    internal static func downloading(_ p1: Any) -> String {
      return Strings.tr("Localizable", "auto_update.downloading", String(describing: p1), fallback: "Downloading version %@")
    }
    /// ~%@ left
    internal static func etaRemaining(_ p1: Any) -> String {
      return Strings.tr("Localizable", "auto_update.eta_remaining", String(describing: p1), fallback: "~%@ left")
    }
    /// Fetching releases
    internal static let fetchingReleases = Strings.tr("Localizable", "auto_update.fetching_releases", fallback: "Fetching releases")
    /// Install
    internal static let install = Strings.tr("Localizable", "auto_update.install", fallback: "Install")
    /// Installing update
    internal static let installing = Strings.tr("Localizable", "auto_update.installing", fallback: "Installing update")
    /// Replacing Margin and relaunching…
    internal static let installingDetail = Strings.tr("Localizable", "auto_update.installing_detail", fallback: "Replacing Margin and relaunching…")
    /// Restart to Update (%@)…
    internal static func menuRestartToUpdate(_ p1: Any) -> String {
      return Strings.tr("Localizable", "auto_update.menu_restart_to_update", String(describing: p1), fallback: "Restart to Update (%@)…")
    }
    /// Update Available (%@)…
    internal static func menuUpdateAvailable(_ p1: Any) -> String {
      return Strings.tr("Localizable", "auto_update.menu_update_available", String(describing: p1), fallback: "Update Available (%@)…")
    }
    /// New version available: %@
    internal static func newVersion(_ p1: Any) -> String {
      return Strings.tr("Localizable", "auto_update.new_version", String(describing: p1), fallback: "New version available: %@")
    }
    /// Ready to download and verify
    internal static let readyToInstall = Strings.tr("Localizable", "auto_update.ready_to_install", fallback: "Ready to download and verify")
    /// Ready to install %@
    internal static func readyToRestart(_ p1: Any) -> String {
      return Strings.tr("Localizable", "auto_update.ready_to_restart", String(describing: p1), fallback: "Ready to install %@")
    }
    /// Downloaded and verified — restart Margin to apply
    internal static let readyToRestartDetail = Strings.tr("Localizable", "auto_update.ready_to_restart_detail", fallback: "Downloaded and verified — restart Margin to apply")
    /// Downloaded and verified — active focus session will be saved
    internal static let readyToRestartFocusSafe = Strings.tr("Localizable", "auto_update.ready_to_restart_focus_safe", fallback: "Downloaded and verified — active focus session will be saved")
    /// Restart & Update
    internal static let restartAndUpdate = Strings.tr("Localizable", "auto_update.restart_and_update", fallback: "Restart & Update")
    /// Retry download
    internal static let retryDownload = Strings.tr("Localizable", "auto_update.retry_download", fallback: "Retry download")
    /// Skip this version
    internal static let skipVersion = Strings.tr("Localizable", "auto_update.skip_version", fallback: "Skip this version")
    /// Updated to version %@
    internal static func updatedTo(_ p1: Any) -> String {
      return Strings.tr("Localizable", "auto_update.updated_to", String(describing: p1), fallback: "Updated to version %@")
    }
    /// Verifying package
    internal static let verifying = Strings.tr("Localizable", "auto_update.verifying", fallback: "Verifying package")
    /// Checking SHA-256 signature…
    internal static let verifyingDetail = Strings.tr("Localizable", "auto_update.verifying_detail", fallback: "Checking SHA-256 signature…")
    /// Release page ↗
    internal static let viewReleasePage = Strings.tr("Localizable", "auto_update.view_release_page", fallback: "Release page ↗")
    /// What's new
    internal static let whatsNew = Strings.tr("Localizable", "auto_update.whats_new", fallback: "What's new")
    internal enum Failed {
      /// Failed to check for update
      internal static let check = Strings.tr("Localizable", "auto_update.failed.check", fallback: "Failed to check for update")
      /// Failed to download update
      internal static let download = Strings.tr("Localizable", "auto_update.failed.download", fallback: "Failed to download update")
      /// The latest version is incompatible with your macOS
      internal static let incompatible = Strings.tr("Localizable", "auto_update.failed.incompatible", fallback: "The latest version is incompatible with your macOS")
      /// Failed to install update
      internal static let install = Strings.tr("Localizable", "auto_update.failed.install", fallback: "Failed to install update")
      /// Not enough free disk space to unpack and install the update.
      internal static let insufficientSpace = Strings.tr("Localizable", "auto_update.failed.insufficient_space", fallback: "Not enough free disk space to unpack and install the update.")
      /// You have the latest version
      internal static let latest = Strings.tr("Localizable", "auto_update.failed.latest", fallback: "You have the latest version")
      /// No internet connection. Check your network and try again.
      internal static let offline = Strings.tr("Localizable", "auto_update.failed.offline", fallback: "No internet connection. Check your network and try again.")
      /// GitHub API rate limit reached. Try again later.
      internal static let rateLimited = Strings.tr("Localizable", "auto_update.failed.rate_limited", fallback: "GitHub API rate limit reached. Try again later.")
      /// The connection timed out. Try again or download in your browser.
      internal static let timedOut = Strings.tr("Localizable", "auto_update.failed.timed_out", fallback: "The connection timed out. Try again or download in your browser.")
      /// Could not reach GitHub. Check your network or proxy settings.
      internal static let unreachable = Strings.tr("Localizable", "auto_update.failed.unreachable", fallback: "Could not reach GitHub. Check your network or proxy settings.")
    }
    internal enum Replace {
      /// You must not change the installation directory
      internal static let error = Strings.tr("Localizable", "auto_update.replace.error", fallback: "You must not change the installation directory")
      /// Confirm the app location so we have permission to replace it
      internal static let message = Strings.tr("Localizable", "auto_update.replace.message", fallback: "Confirm the app location so we have permission to replace it")
    }
  }
  internal enum Calendars {
    internal enum Source {
      /// Others
      internal static let others = Strings.tr("Localizable", "calendars.source.others", fallback: "Others")
    }
  }
  internal enum Editor {
    /// Save
    internal static let save = Strings.tr("Localizable", "editor.save", fallback: "Save")
    /// Title
    internal static let title = Strings.tr("Localizable", "editor.title", fallback: "Title")
    internal enum Confirm {
      /// Continue editing
      internal static let `continue` = Strings.tr("Localizable", "editor.confirm.continue", fallback: "Continue editing")
      /// Discard all changes
      internal static let discard = Strings.tr("Localizable", "editor.confirm.discard", fallback: "Discard all changes")
    }
  }
  internal enum Event {
    /// All day
    internal static let allDay = Strings.tr("Localizable", "event.all_day", fallback: "All day")
    internal enum Action {
      /// Accept
      internal static let accept = Strings.tr("Localizable", "event.action.accept", fallback: "Accept")
      /// Decline
      internal static let decline = Strings.tr("Localizable", "event.action.decline", fallback: "Decline")
      /// Delete
      internal static let delete = Strings.tr("Localizable", "event.action.delete", fallback: "Delete")
      /// Join
      internal static let join = Strings.tr("Localizable", "event.action.join", fallback: "Join")
      /// Maybe
      internal static let maybe = Strings.tr("Localizable", "event.action.maybe", fallback: "Maybe")
      /// Open
      internal static let `open` = Strings.tr("Localizable", "event.action.open", fallback: "Open")
      /// Skip
      internal static let skip = Strings.tr("Localizable", "event.action.skip", fallback: "Skip")
    }
    internal enum Delete {
      /// Cancel
      internal static let cancel = Strings.tr("Localizable", "event.delete.cancel", fallback: "Cancel")
      /// Delete All Future Events
      internal static let futureEvents = Strings.tr("Localizable", "event.delete.future_events", fallback: "Delete All Future Events")
      /// Do you want to delete this and all future occurrences of this event, or only the selected occurrence?
      internal static let message = Strings.tr("Localizable", "event.delete.message", fallback: "Do you want to delete this and all future occurrences of this event, or only the selected occurrence?")
      /// Are you sure you want to delete this event?
      internal static let singleMessage = Strings.tr("Localizable", "event.delete.single_message", fallback: "Are you sure you want to delete this event?")
      /// Delete Only This Event
      internal static let thisEvent = Strings.tr("Localizable", "event.delete.this_event", fallback: "Delete Only This Event")
      /// Delete Event
      internal static let title = Strings.tr("Localizable", "event.delete.title", fallback: "Delete Event")
    }
    internal enum Details {
      internal enum Participant {
        /// me
        internal static let me = Strings.tr("Localizable", "event.details.participant.me", fallback: "me")
        /// organizer
        internal static let organizer = Strings.tr("Localizable", "event.details.participant.organizer", fallback: "organizer")
      }
    }
    internal enum Editor {
      /// Alert
      internal static let alert = Strings.tr("Localizable", "event.editor.alert", fallback: "Alert")
      /// Edit Event
      internal static let editHeadline = Strings.tr("Localizable", "event.editor.edit_headline", fallback: "Edit Event")
      /// End
      internal static let end = Strings.tr("Localizable", "event.editor.end", fallback: "End")
      /// New Event
      internal static let headline = Strings.tr("Localizable", "event.editor.headline", fallback: "New Event")
      /// Location
      internal static let location = Strings.tr("Localizable", "event.editor.location", fallback: "Location")
      /// Notes
      internal static let notes = Strings.tr("Localizable", "event.editor.notes", fallback: "Notes")
      /// Start
      internal static let start = Strings.tr("Localizable", "event.editor.start", fallback: "Start")
      /// Time Zone
      internal static let timeZone = Strings.tr("Localizable", "event.editor.time_zone", fallback: "Time Zone")
      /// URL
      internal static let url = Strings.tr("Localizable", "event.editor.url", fallback: "URL")
      internal enum Alert {
        /// 10 minutes before
        internal static let _10MinutesBefore = Strings.tr("Localizable", "event.editor.alert.10_minutes_before", fallback: "10 minutes before")
        /// 15 minutes before
        internal static let _15MinutesBefore = Strings.tr("Localizable", "event.editor.alert.15_minutes_before", fallback: "15 minutes before")
        /// 1 day before
        internal static let _1DayBefore = Strings.tr("Localizable", "event.editor.alert.1_day_before", fallback: "1 day before")
        /// 1 hour before
        internal static let _1HourBefore = Strings.tr("Localizable", "event.editor.alert.1_hour_before", fallback: "1 hour before")
        /// 2 days before
        internal static let _2DaysBefore = Strings.tr("Localizable", "event.editor.alert.2_days_before", fallback: "2 days before")
        /// 2 hours before
        internal static let _2HoursBefore = Strings.tr("Localizable", "event.editor.alert.2_hours_before", fallback: "2 hours before")
        /// 30 minutes before
        internal static let _30MinutesBefore = Strings.tr("Localizable", "event.editor.alert.30_minutes_before", fallback: "30 minutes before")
        /// 5 minutes before
        internal static let _5MinutesBefore = Strings.tr("Localizable", "event.editor.alert.5_minutes_before", fallback: "5 minutes before")
        /// At time of event
        internal static let atTime = Strings.tr("Localizable", "event.editor.alert.at_time", fallback: "At time of event")
        /// Default
        internal static let `default` = Strings.tr("Localizable", "event.editor.alert.default", fallback: "Default")
      }
    }
    internal enum Status {
      /// Accepted
      internal static let accepted = Strings.tr("Localizable", "event.status.accepted", fallback: "Accepted")
      /// Declined
      internal static let declined = Strings.tr("Localizable", "event.status.declined", fallback: "Declined")
      /// Maybe
      internal static let maybe = Strings.tr("Localizable", "event.status.maybe", fallback: "Maybe")
      /// Pending
      internal static let pending = Strings.tr("Localizable", "event.status.pending", fallback: "Pending")
    }
  }
  internal enum EventList {
    internal enum Summary {
      /// Agenda
      internal static let agenda = Strings.tr("Localizable", "event_list.summary.agenda", fallback: "Agenda")
    }
  }
  internal enum EdgeDock {
    internal enum Date {
      /// Date
      internal static let title = Strings.tr("Localizable", "edge_dock.date.title", fallback: "Date")
      /// Open Calendar
      internal static let openCalendar = Strings.tr("Localizable", "edge_dock.date.open_calendar", fallback: "Open Calendar")
      /// Previous Day
      internal static let prevDay = Strings.tr("Localizable", "edge_dock.date.prev_day", fallback: "Previous Day")
      /// Next Day
      internal static let nextDay = Strings.tr("Localizable", "edge_dock.date.next_day", fallback: "Next Day")
    }
    internal enum Tasks {
      /// Tasks & Ideas
      internal static let title = Strings.tr("Localizable", "edge_dock.tasks.title", fallback: "Tasks & Ideas")
      /// Clear
      internal static let clear = Strings.tr("Localizable", "edge_dock.tasks.clear", fallback: "Clear")
      /// All done
      internal static let allDone = Strings.tr("Localizable", "edge_dock.tasks.all_done", fallback: "All done")
      /// %ld overdue
      internal static func overdueCount(_ p1: Int) -> String {
        return Strings.tr("Localizable", "edge_dock.tasks.overdue_count", p1, fallback: "%ld overdue")
      }
      /// %ld left
      internal static func leftCount(_ p1: Int) -> String {
        return Strings.tr("Localizable", "edge_dock.tasks.left_count", p1, fallback: "%ld left")
      }
      /// Undated
      internal static let undated = Strings.tr("Localizable", "edge_dock.tasks.undated", fallback: "Undated")
      /// No reminders for today
      internal static let noRemindersToday = Strings.tr("Localizable", "edge_dock.tasks.no_reminders_today", fallback: "No reminders for today")
      /// Add reminder for today...
      internal static let addPlaceholder = Strings.tr("Localizable", "edge_dock.tasks.add_placeholder", fallback: "Add reminder for today...")
      /// Grant Reminders Access
      internal static let grantAccess = Strings.tr("Localizable", "edge_dock.tasks.grant_access", fallback: "Grant Reminders Access")
      /// Local tasks are ready. Grant Reminders access to include system reminders.
      internal static let accessMessage = Strings.tr("Localizable", "edge_dock.tasks.access_message", fallback: "Local tasks are ready. Grant Reminders access to include system reminders.")
      /// Tomorrow
      internal static let tomorrow = Strings.tr("Localizable", "edge_dock.tasks.tomorrow", fallback: "Tomorrow")
      /// Add task or idea, press Return...
      internal static let capturePlaceholder = Strings.tr("Localizable", "edge_dock.tasks.capture_placeholder", fallback: "Add task or idea, press Return...")
      /// Add task or note
      internal static let quickAddTrigger = Strings.tr("Localizable", "edge_dock.tasks.quick_add_trigger", fallback: "Add task or note")
      /// Task or note, press Return...
      internal static let quickAddPlaceholder = Strings.tr("Localizable", "edge_dock.tasks.quick_add_placeholder", fallback: "Task or note, press Return...")
      /// Today
      internal static let todaySection = Strings.tr("Localizable", "edge_dock.tasks.today_section", fallback: "Today")
      /// Unscheduled
      internal static let unscheduledSection = Strings.tr("Localizable", "edge_dock.tasks.unscheduled_section", fallback: "Unscheduled")
      /// Move to Unscheduled
      internal static let unschedule = Strings.tr("Localizable", "edge_dock.tasks.unschedule", fallback: "Move to Unscheduled")
      /// Delete
      internal static let delete = Strings.tr("Localizable", "edge_dock.tasks.delete", fallback: "Delete")
      /// No tasks for today
      internal static let emptyToday = Strings.tr("Localizable", "edge_dock.tasks.empty_today", fallback: "No tasks for today")
      /// No unscheduled items
      internal static let emptyUnscheduled = Strings.tr("Localizable", "edge_dock.tasks.empty_unscheduled", fallback: "No unscheduled items")
    }
    internal enum Events {
      /// Local calendar is ready. Grant Calendar access to include system events.
      internal static let accessMessage = Strings.tr("Localizable", "edge_dock.events.access_message", fallback: "Local calendar is ready. Grant Calendar access to include system events.")
      /// IN PROGRESS
      internal static let inProgress = Strings.tr("Localizable", "edge_dock.events.in_progress", fallback: "IN PROGRESS")
      /// %@ left
      internal static func remainingShort(_ p1: Any) -> String {
        return Strings.tr("Localizable", "edge_dock.events.remaining_short", String(describing: p1), fallback: "%@ left")
      }
    }
    internal enum Pomodoro {
      /// Focusing
      internal static let focusing = Strings.tr("Localizable", "edge_dock.pomodoro.focusing", fallback: "Focusing")
      /// Paused
      internal static let paused = Strings.tr("Localizable", "edge_dock.pomodoro.paused", fallback: "Paused")
      /// Unsaved
      internal static let unsaved = Strings.tr("Localizable", "edge_dock.pomodoro.unsaved", fallback: "Unsaved")
      /// Retry Save
      internal static let retrySave = Strings.tr("Localizable", "edge_dock.pomodoro.retry_save", fallback: "Retry Save")
      /// 25 min Focus
      internal static let focusCycle = Strings.tr("Localizable", "edge_dock.pomodoro.focus_cycle", fallback: "25 min Focus")
      /// Today
      internal static let todayFocus = Strings.tr("Localizable", "edge_dock.pomodoro.today_focus", fallback: "Today")
      /// This Week
      internal static let weekFocus = Strings.tr("Localizable", "edge_dock.pomodoro.week_focus", fallback: "This Week")
      /// This Month
      internal static let monthFocus = Strings.tr("Localizable", "edge_dock.pomodoro.month_focus", fallback: "This Month")
      /// Pause
      internal static let pause = Strings.tr("Localizable", "edge_dock.pomodoro.pause", fallback: "Pause")
      /// Resume
      internal static let resume = Strings.tr("Localizable", "edge_dock.pomodoro.resume", fallback: "Resume")
      /// Start
      internal static let start = Strings.tr("Localizable", "edge_dock.pomodoro.start", fallback: "Start")
      /// Reset
      internal static let reset = Strings.tr("Localizable", "edge_dock.pomodoro.reset", fallback: "Reset")
      /// Mock timer & focus stats preview
      internal static let previewNote = Strings.tr("Localizable", "edge_dock.pomodoro.preview_note", fallback: "Mock timer & focus stats preview")
      /// Pomodoro
      internal static let title = Strings.tr("Localizable", "edge_dock.pomodoro.title", fallback: "Pomodoro")
    }
    internal enum QuickAdd {
      /// Quick Add
      internal static let title = Strings.tr("Localizable", "edge_dock.quick_add.title", fallback: "Quick Add")
      /// Add
      internal static let short = Strings.tr("Localizable", "edge_dock.quick_add.short", fallback: "Add")
      /// Reminder
      internal static let reminder = Strings.tr("Localizable", "edge_dock.quick_add.reminder", fallback: "Reminder")
      /// Event
      internal static let event = Strings.tr("Localizable", "edge_dock.quick_add.event", fallback: "Event")
      /// Open Full Editor…
      internal static let openFullEditor = Strings.tr("Localizable", "edge_dock.quick_add.open_full_editor", fallback: "Open Full Editor…")
      /// New reminder title…
      internal static let reminderPlaceholder = Strings.tr("Localizable", "edge_dock.quick_add.reminder_placeholder", fallback: "New reminder title…")
      /// New event title…
      internal static let eventPlaceholder = Strings.tr("Localizable", "edge_dock.quick_add.event_placeholder", fallback: "New event title…")
    }
  }
  internal enum Events {
    /// Edit
    internal static let edit = Strings.tr("Localizable", "events.edit", fallback: "Edit")
    /// Edit %@
    internal static func editItem(_ p1: Any) -> String {
      return Strings.tr("Localizable", "events.edit_item", String(describing: p1), fallback: "Edit %@")
    }
    /// Free
    internal static let free = Strings.tr("Localizable", "events.free", fallback: "Free")
    /// Grant Calendar Access
    internal static let grantCalendarAccess = Strings.tr("Localizable", "events.grant_calendar_access", fallback: "Grant Calendar Access")
    /// No events remaining today
    internal static let noEventsRemainingToday = Strings.tr("Localizable", "events.no_events_remaining_today", fallback: "No events remaining today")
    /// Opens event details
    internal static let opensEventDetails = Strings.tr("Localizable", "events.opens_event_details", fallback: "Opens event details")
    /// %ld left
    internal static func remainingCount(_ p1: Int) -> String {
      return Strings.tr("Localizable", "events.remaining_count", p1, fallback: "%ld left")
    }
    /// Remaining events
    internal static let remainingEvents = Strings.tr("Localizable", "events.remaining_events", fallback: "Remaining events")
    /// UP NEXT
    internal static let upNext = Strings.tr("Localizable", "events.up_next", fallback: "UP NEXT")
    /// Up Next: %@
    internal static func upNextLabel(_ p1: Any) -> String {
      return Strings.tr("Localizable", "events.up_next_label", String(describing: p1), fallback: "Up Next: %@")
    }
  }
  internal enum Formatter {
    internal enum Date {
      /// Today
      internal static let today = Strings.tr("Localizable", "formatter.date.today", fallback: "Today")
      internal enum Relative {
        /// %@ ago
        internal static func ago(_ p1: Any) -> String {
          return Strings.tr("Localizable", "formatter.date.relative.ago", String(describing: p1), fallback: "%@ ago")
        }
        /// in %@
        internal static func `in`(_ p1: Any) -> String {
          return Strings.tr("Localizable", "formatter.date.relative.in", String(describing: p1), fallback: "in %@")
        }
        /// %@ left
        internal static func `left`(_ p1: Any) -> String {
          return Strings.tr("Localizable", "formatter.date.relative.left", String(describing: p1), fallback: "%@ left")
        }
      }
    }
  internal enum Events {
      /// %@ events
      internal static func plural(_ p1: Any) -> String {
        return Strings.tr("Localizable", "formatter.events.plural", String(describing: p1), fallback: "%@ events")
      }
      /// 1 event
      internal static let singular = Strings.tr("Localizable", "formatter.events.singular", fallback: "1 event")
    }
    internal enum Reminders {
      /// %@ reminders
      internal static func plural(_ p1: Any) -> String {
        return Strings.tr("Localizable", "formatter.reminders.plural", String(describing: p1), fallback: "%@ reminders")
      }
      /// 1 reminder
      internal static let singular = Strings.tr("Localizable", "formatter.reminders.singular", fallback: "1 reminder")
    }
  }
  internal enum Inbox {
    /// Archive
    internal static let archive = Strings.tr("Localizable", "inbox.archive", fallback: "Archive")
    /// Archive
    internal static let archiveAction = Strings.tr("Localizable", "inbox.archive_action", fallback: "Archive")
    /// Archive capture
    internal static let archiveCapture = Strings.tr("Localizable", "inbox.archive_capture", fallback: "Archive capture")
    /// Enter to save to Inbox · Esc to close
    internal static let captureHint = Strings.tr("Localizable", "inbox.capture_hint", fallback: "Enter to save to Inbox · Esc to close")
    /// Capture a thought, URL, or #tag...
    internal static let capturePlaceholder = Strings.tr("Localizable", "inbox.capture_placeholder", fallback: "Capture a thought, URL, or #tag...")
    /// Convert to Event
    internal static let convertToEvent = Strings.tr("Localizable", "inbox.convert_to_event", fallback: "Convert to Event")
    /// Converts this capture to a calendar event
    internal static let convertToEventHelp = Strings.tr("Localizable", "inbox.convert_to_event_help", fallback: "Converts this capture to a calendar event")
    /// Convert to Task
    internal static let convertToTask = Strings.tr("Localizable", "inbox.convert_to_task", fallback: "Convert to Task")
    /// Converts this capture to a reminder
    internal static let convertToTaskHelp = Strings.tr("Localizable", "inbox.convert_to_task_help", fallback: "Converts this capture to a reminder")
    /// Delete
    internal static let delete = Strings.tr("Localizable", "inbox.delete", fallback: "Delete")
    /// Delete capture
    internal static let deleteCapture = Strings.tr("Localizable", "inbox.delete_capture", fallback: "Delete capture")
    /// Edit
    internal static let edit = Strings.tr("Localizable", "inbox.edit", fallback: "Edit")
    /// Edit capture
    internal static let editCapture = Strings.tr("Localizable", "inbox.edit_capture", fallback: "Edit capture")
    /// Empty
    internal static let empty = Strings.tr("Localizable", "inbox.empty", fallback: "Empty")
    /// %ld items
    internal static func itemCount(_ p1: Int) -> String {
      return Strings.tr("Localizable", "inbox.item_count", p1, fallback: "%ld items")
    }
    /// No archived captures yet.
    internal static let noArchived = Strings.tr("Localizable", "inbox.no_archived", fallback: "No archived captures yet.")
    /// No captures yet. Type below to add one.
    internal static let noCaptures = Strings.tr("Localizable", "inbox.no_captures", fallback: "No captures yet. Type below to add one.")
    /// No captures match your search.
    internal static let noMatches = Strings.tr("Localizable", "inbox.no_matches", fallback: "No captures match your search.")
    /// 1 item
    internal static let oneItem = Strings.tr("Localizable", "inbox.one_item", fallback: "1 item")
    /// Open link %@
    internal static func openLink(_ p1: Any) -> String {
      return Strings.tr("Localizable", "inbox.open_link", String(describing: p1), fallback: "Open link %@")
    }
    /// Pending
    internal static let pending = Strings.tr("Localizable", "inbox.pending", fallback: "Pending")
    /// Pending captures
    internal static let pendingCaptures = Strings.tr("Localizable", "inbox.pending_captures", fallback: "Pending captures")
    /// Quick capture to Inbox...
    internal static let quickAddPlaceholder = Strings.tr("Localizable", "inbox.quick_add_placeholder", fallback: "Quick capture to Inbox...")
    /// Quick capture to Inbox
    internal static let quickAddLabel = Strings.tr("Localizable", "inbox.quick_add_label", fallback: "Quick capture to Inbox")
    /// Type a note, URL, or #tag and press Return to save
    internal static let quickAddHelp = Strings.tr("Localizable", "inbox.quick_add_help", fallback: "Type a note, URL, or #tag and press Return to save")
    /// Quick Capture
    internal static let quickCapture = Strings.tr("Localizable", "inbox.quick_capture", fallback: "Quick Capture")
    /// Restore
    internal static let restore = Strings.tr("Localizable", "inbox.restore", fallback: "Restore")
    /// Save capture
    internal static let saveCapture = Strings.tr("Localizable", "inbox.save_capture", fallback: "Save capture")
    /// Saves the note to your Margin Inbox
    internal static let saveCaptureHelp = Strings.tr("Localizable", "inbox.save_capture_help", fallback: "Saves the note to your Margin Inbox")
    /// Couldn’t save to Inbox.
    internal static let saveFailed = Strings.tr("Localizable", "inbox.save_failed", fallback: "Couldn’t save to Inbox.")
    /// Filter inbox captures by keyword
    internal static let searchHelp = Strings.tr("Localizable", "inbox.search_help", fallback: "Filter inbox captures by keyword")
    /// Search Inbox
    internal static let searchLabel = Strings.tr("Localizable", "inbox.search_label", fallback: "Search Inbox")
    /// Search Inbox...
    internal static let searchPlaceholder = Strings.tr("Localizable", "inbox.search_placeholder", fallback: "Search Inbox...")
    /// Inbox
    internal static let title = Strings.tr("Localizable", "inbox.title", fallback: "Inbox")
    /// -> Event
    internal static let toEvent = Strings.tr("Localizable", "inbox.to_event", fallback: "-> Event")
    /// -> Task
    internal static let toTask = Strings.tr("Localizable", "inbox.to_task", fallback: "-> Task")
    /// Unarchive
    internal static let unarchiveAction = Strings.tr("Localizable", "inbox.unarchive_action", fallback: "Unarchive")
    /// Unarchive capture
    internal static let unarchiveCapture = Strings.tr("Localizable", "inbox.unarchive_capture", fallback: "Unarchive capture")
    internal enum Converted {
      /// Event
      internal static let event = Strings.tr("Localizable", "inbox.converted.event", fallback: "Event")
      /// Reminder
      internal static let reminder = Strings.tr("Localizable", "inbox.converted.reminder", fallback: "Reminder")
    }
  }
  internal enum InboxConversion {
    /// This capture is no longer available to convert.
    internal static let captureUnavailable = Strings.tr("Localizable", "inbox_conversion.capture_unavailable", fallback: "This capture is no longer available to convert.")
    /// This capture is already being converted.
    internal static let inProgress = Strings.tr("Localizable", "inbox_conversion.in_progress", fallback: "This capture is already being converted.")
    /// The system item was created, but the Inbox update could not be saved.
    internal static let updateFailed = Strings.tr("Localizable", "inbox_conversion.update_failed", fallback: "The system item was created, but the Inbox update could not be saved.")
  }
  internal enum MapBlackList {
    /// Hide map if location contains any of these words
    internal static let headline = Strings.tr("Localizable", "map_black_list.headline", fallback: "Hide map if location contains any of these words")
    /// New Item
    internal static let newItemText = Strings.tr("Localizable", "map_black_list.new_item_text", fallback: "New Item")
  }
  internal enum Reminder {
    internal enum Editor {
      /// Edit Reminder
      internal static let editHeadline = Strings.tr("Localizable", "reminder.editor.edit_headline", fallback: "Edit Reminder")
      /// New Reminder
      internal static let headline = Strings.tr("Localizable", "reminder.editor.headline", fallback: "New Reminder")
    }
    internal enum Options {
      /// Options
      internal static let button = Strings.tr("Localizable", "reminder.options.button", fallback: "Options")
      /// Complete
      internal static let complete = Strings.tr("Localizable", "reminder.options.complete", fallback: "Complete")
      /// Remind %@
      internal static func remind(_ p1: Any) -> String {
        return Strings.tr("Localizable", "reminder.options.remind", String(describing: p1), fallback: "Remind %@")
      }
    }
    internal enum Status {
      /// Overdue
      internal static let overdue = Strings.tr("Localizable", "reminder.status.overdue", fallback: "Overdue")
    }
  }
  internal enum Settings {
    /// Calendar
    internal static let calendar = Strings.tr("Localizable", "settings.calendar", fallback: "Calendar")
    /// Events
    internal static let events = Strings.tr("Localizable", "settings.events", fallback: "Events")
    /// Menu Bar
    internal static let menuBar = Strings.tr("Localizable", "settings.menu_bar", fallback: "Menu Bar")
    /// Next Event
    internal static let nextEvent = Strings.tr("Localizable", "settings.next_event", fallback: "Next Event")
    /// Preferences
    internal static let title = Strings.tr("Localizable", "settings.title", fallback: "Preferences")
    internal enum CalendarMirror {
      /// Choose a calendar…
      internal static let chooseCalendar = Strings.tr("Localizable", "settings.calendar_mirror.choose_calendar", fallback: "Choose a calendar…")
      /// Create "Margin" Calendar
      internal static let createDedicated = Strings.tr("Localizable", "settings.calendar_mirror.create_dedicated", fallback: "Create \"Margin\" Calendar")
      /// Mirror time blocks to Apple Calendar
      internal static let enable = Strings.tr("Localizable", "settings.calendar_mirror.enable", fallback: "Mirror time blocks to Apple Calendar")
      internal static let importEnable = Strings.tr("Localizable", "settings.calendar_mirror.import_enable", fallback: "Sync Apple Calendar events into Margin")
      internal static let importNoCalendars = Strings.tr("Localizable", "settings.calendar_mirror.import_no_calendars", fallback: "No Apple Calendars available")
      internal static let importSectionTitle = Strings.tr("Localizable", "settings.calendar_mirror.import_section_title", fallback: "Import from Apple Calendar → Margin")
      internal static let outboundSectionTitle = Strings.tr("Localizable", "settings.calendar_mirror.outbound_section_title", fallback: "Mirror from Margin → Apple Calendar")
      internal static let untitledEvent = Strings.tr("Localizable", "settings.calendar_mirror.untitled_event", fallback: "Untitled Event")
      /// Also mirror Margin native events
      internal static let includeEvents = Strings.tr("Localizable", "settings.calendar_mirror.include_events", fallback: "Also mirror Margin native events")
      /// The selected Apple Calendar is no longer available.
      internal static let missingTarget = Strings.tr("Localizable", "settings.calendar_mirror.missing_target", fallback: "The selected Apple Calendar is no longer available.")
      /// No writable calendars
      internal static let noCalendars = Strings.tr("Localizable", "settings.calendar_mirror.no_calendars", fallback: "No writable calendars")
      /// No writable iCloud or local calendar account found.
      internal static let noWritableSource = Strings.tr("Localizable", "settings.calendar_mirror.no_writable_source", fallback: "No writable iCloud or local calendar account found.")
      /// Privacy Settings
      internal static let openPrivacy = Strings.tr("Localizable", "settings.calendar_mirror.open_privacy", fallback: "Privacy Settings")
      /// Calendar access denied — enable in System Settings
      internal static let permissionDenied = Strings.tr("Localizable", "settings.calendar_mirror.permission_denied", fallback: "Calendar access denied — enable in System Settings")
      /// Apple Calendar / iCloud Mirror
      internal static let sectionTitle = Strings.tr("Localizable", "settings.calendar_mirror.section_title", fallback: "Apple Calendar / iCloud Mirror")
      /// Mirroring is off
      internal static let statusDisabled = Strings.tr("Localizable", "settings.calendar_mirror.status_disabled", fallback: "Mirroring is off")
      /// Sync failed: %@
      internal static func statusFailed(_ p1: Any) -> String {
        return Strings.tr("Localizable", "settings.calendar_mirror.status_failed", String(describing: p1), fallback: "Sync failed: %@")
      }
      /// Choose or create a target calendar
      internal static let statusNeedsCalendar = Strings.tr("Localizable", "settings.calendar_mirror.status_needs_calendar", fallback: "Choose or create a target calendar")
      /// Calendar permission required
      internal static let statusNeedsPermission = Strings.tr("Localizable", "settings.calendar_mirror.status_needs_permission", fallback: "Calendar permission required")
      /// Mirrored %1$d items · %2$@
      internal static func statusSynced(_ p1: Int, _ p2: Any) -> String {
        return Strings.tr("Localizable", "settings.calendar_mirror.status_synced", p1, String(describing: p2), fallback: "Mirrored %1$d items · %2$@")
      }
      internal static func statusImported(_ p1: Int, _ p2: Any) -> String {
        return Strings.tr("Localizable", "settings.calendar_mirror.status_imported", p1, String(describing: p2), fallback: "Imported %1$d events · %2$@")
      }
      internal static func statusSyncedBoth(_ p1: Int, _ p2: Int, _ p3: Any) -> String {
        return Strings.tr("Localizable", "settings.calendar_mirror.status_synced_both", p1, p2, String(describing: p3), fallback: "Imported %1$d · Mirrored %2$d · %3$@")
      }
      /// Syncing…
      internal static let statusSyncing = Strings.tr("Localizable", "settings.calendar_mirror.status_syncing", fallback: "Syncing…")
      /// Mirror Margin time blocks one-way to an Apple Calendar so they appear on iPhone, iPad, and Apple Watch. Margin remains the single source of truth.
      internal static let subtitle = Strings.tr("Localizable", "settings.calendar_mirror.subtitle", fallback: "Mirror Margin time blocks one-way to an Apple Calendar so they appear on iPhone, iPad, and Apple Watch. Margin remains the single source of truth.")
      /// Sync Now
      internal static let syncNow = Strings.tr("Localizable", "settings.calendar_mirror.sync_now", fallback: "Sync Now")
      /// Target calendar
      internal static let targetCalendar = Strings.tr("Localizable", "settings.calendar_mirror.target_calendar", fallback: "Target calendar")
    }
    internal enum Agent {
      /// Access mode
      internal static let accessMode = Strings.tr("Localizable", "settings.agent.access_mode", fallback: "Access mode")
      /// Read-Only
      internal static let accessReadOnly = Strings.tr("Localizable", "settings.agent.access_read_only", fallback: "Read-Only")
      /// Read & Write
      internal static let accessReadWrite = Strings.tr("Localizable", "settings.agent.access_read_write", fallback: "Read & Write")
      /// Allow delete operations
      internal static let allowDelete = Strings.tr("Localizable", "settings.agent.allow_delete", fallback: "Allow delete operations")
      /// Apply
      internal static let apply = Strings.tr("Localizable", "settings.agent.apply", fallback: "Apply")
      /// Authentication & CLI (marginctl)
      internal static let authCli = Strings.tr("Localizable", "settings.agent.auth_cli", fallback: "Authentication & CLI (marginctl)")
      /// Could not install marginctl to the selected folder.
      internal static let cliInstallFailed = Strings.tr("Localizable", "settings.agent.cli_install_failed", fallback: "Could not install marginctl to the selected folder.")
      /// CLI path
      internal static let cliPath = Strings.tr("Localizable", "settings.agent.cli_path", fallback: "CLI path")
      /// Not installed
      internal static let cliUnavailable = Strings.tr("Localizable", "settings.agent.cli_unavailable", fallback: "Not installed")
      /// Copy Auth Command
      internal static let copyAuthCommand = Strings.tr("Localizable", "settings.agent.copy_auth_command", fallback: "Copy Auth Command")
      /// Copy CLI Path
      internal static let copyCliPath = Strings.tr("Localizable", "settings.agent.copy_cli_path", fallback: "Copy CLI Path")
      /// Copy Token
      internal static let copyToken = Strings.tr("Localizable", "settings.agent.copy_token", fallback: "Copy Token")
      /// Enable local agent integration
      internal static let enable = Strings.tr("Localizable", "settings.agent.enable", fallback: "Enable local agent integration")
      /// Install CLI…
      internal static let installCli = Strings.tr("Localizable", "settings.agent.install_cli", fallback: "Install CLI…")
      /// Enter a port between 1024 and 65535.
      internal static let invalidPort = Strings.tr("Localizable", "settings.agent.invalid_port", fallback: "Enter a port between 1024 and 65535.")
      /// Local IPC Service
      internal static let localIpc = Strings.tr("Localizable", "settings.agent.local_ipc", fallback: "Local IPC Service")
      /// No recent agent operations
      internal static let noOperations = Strings.tr("Localizable", "settings.agent.no_operations", fallback: "No recent agent operations")
      /// Permissions
      internal static let permissions = Strings.tr("Localizable", "settings.agent.permissions", fallback: "Permissions")
      /// Port
      internal static let port = Strings.tr("Localizable", "settings.agent.port", fallback: "Port")
      /// Recent Operations & Undo
      internal static let recentOperations = Strings.tr("Localizable", "settings.agent.recent_operations", fallback: "Recent Operations & Undo")
      /// Regenerating the token invalidates the current marginctl authorization. Continue?
      internal static let regenerateConfirm = Strings.tr("Localizable", "settings.agent.regenerate_confirm", fallback: "Regenerating the token invalidates the current marginctl authorization. Continue?")
      /// Regenerate Token
      internal static let regenerateToken = Strings.tr("Localizable", "settings.agent.regenerate_token", fallback: "Regenerate Token")
      /// The service is reachable only from 127.0.0.1. Deletes stay blocked unless you enable read & write access and allow delete operations.
      internal static let securityHint = Strings.tr("Localizable", "settings.agent.security_hint", fallback: "The service is reachable only from 127.0.0.1. Deletes stay blocked unless you enable read & write access and allow delete operations.")
      /// Status
      internal static let status = Strings.tr("Localizable", "settings.agent.status", fallback: "Status")
      /// Error: %@
      internal static func statusError(_ p1: Any) -> String {
        return Strings.tr("Localizable", "settings.agent.status_error", String(describing: p1), fallback: "Error: %@")
      }
      /// Listening on 127.0.0.1:%ld
      internal static func statusListening(_ p1: Int) -> String {
        return Strings.tr("Localizable", "settings.agent.status_listening", p1, fallback: "Listening on 127.0.0.1:%ld")
      }
      /// Stopped
      internal static let statusStopped = Strings.tr("Localizable", "settings.agent.status_stopped", fallback: "Stopped")
      /// Token
      internal static let token = Strings.tr("Localizable", "settings.agent.token", fallback: "Token")
      /// Token configured (hidden)
      internal static let tokenMasked = Strings.tr("Localizable", "settings.agent.token_masked", fallback: "Token configured (hidden)")
      /// No token available
      internal static let tokenMissing = Strings.tr("Localizable", "settings.agent.token_missing", fallback: "No token available")
      /// Could not undo the last agent operation.
      internal static let undoFailed = Strings.tr("Localizable", "settings.agent.undo_failed", fallback: "Could not undo the last agent operation.")
      /// Undo Last Operation
      internal static let undoLast = Strings.tr("Localizable", "settings.agent.undo_last", fallback: "Undo Last Operation")
      /// Undone
      internal static let undone = Strings.tr("Localizable", "settings.agent.undone", fallback: "Undone")
    }
    internal enum Appearance {
      /// Accessibility
      internal static let accessibility = Strings.tr("Localizable", "settings.appearance.accessibility", fallback: "Accessibility")
      /// Follow System
      internal static let systemMode = Strings.tr("Localizable", "settings.appearance.system_mode", fallback: "Follow System")
      /// Light
      internal static let lightMode = Strings.tr("Localizable", "settings.appearance.light_mode", fallback: "Light")
      /// Dark
      internal static let darkMode = Strings.tr("Localizable", "settings.appearance.dark_mode", fallback: "Dark")
      /// Transparency
      internal static let transparency = Strings.tr("Localizable", "settings.appearance.transparency", fallback: "Transparency")
      /// Window Background
      internal static let windowBackground = Strings.tr("Localizable", "settings.appearance.window_background", fallback: "Window Background")
      /// Liquid Glass
      internal static let windowLiquidGlass = Strings.tr("Localizable", "settings.appearance.window_liquid_glass", fallback: "Liquid Glass")
      /// Translucent
      internal static let windowGlass = Strings.tr("Localizable", "settings.appearance.window_glass", fallback: "Translucent")
      /// Solid
      internal static let windowOpaque = Strings.tr("Localizable", "settings.appearance.window_opaque", fallback: "Solid")
      /// Background Blur
      internal static let backgroundBlur = Strings.tr("Localizable", "settings.appearance.background_blur", fallback: "Background Blur")
      /// Background Opacity
      internal static let backgroundOpacity = Strings.tr("Localizable", "settings.appearance.background_opacity", fallback: "Background Opacity")
      /// Edge Dock Style
      internal static let edgeDockStyle = Strings.tr("Localizable", "settings.appearance.edge_dock_style", fallback: "Edge Dock Style")
      /// Edge Dock Blur
      internal static let edgeDockBlur = Strings.tr("Localizable", "settings.appearance.edge_dock_blur", fallback: "Edge Dock Blur")
      /// Edge Dock Opacity
      internal static let edgeDockOpacity = Strings.tr("Localizable", "settings.appearance.edge_dock_opacity", fallback: "Edge Dock Opacity")
    }
    internal enum Calendar {
      /// Calendar app view
      internal static let calendarAppViewMode = Strings.tr("Localizable", "settings.calendar.calendar_app_view_mode", fallback: "Calendar app view")
      /// Hold ⌥ to peek at hovered dates
      internal static let dateHoverOption = Strings.tr("Localizable", "settings.calendar.date_hover_option", fallback: "Hold ⌥ to peek at hovered dates")
      /// Default calendar app
      internal static let defaultCalendarApp = Strings.tr("Localizable", "settings.calendar.default_calendar_app", fallback: "Default calendar app")
      /// Event dots
      internal static let eventDots = Strings.tr("Localizable", "settings.calendar.event_dots", fallback: "Event dots")
      /// Holiday calendar
      internal static let holidayCalendar = Strings.tr("Localizable", "settings.calendar.holiday_calendar", fallback: "Holiday calendar")
      /// Preferred browser
      internal static let preferredBrowser = Strings.tr("Localizable", "settings.calendar.preferred_browser", fallback: "Preferred browser")
      /// Preserve selected date on hide
      internal static let preserveSelectedDate = Strings.tr("Localizable", "settings.calendar.preserve_selected_date", fallback: "Preserve selected date on hide")
      /// Show declined events
      internal static let showDeclinedEvents = Strings.tr("Localizable", "settings.calendar.show_declined_events", fallback: "Show declined events")
      /// This only works if it is also enabled in the native Calendar app.
      internal static let showDeclinedEventsTooltip = Strings.tr("Localizable", "settings.calendar.show_declined_events_tooltip", fallback: "This only works if it is also enabled in the native Calendar app.")
      /// Show lunar calendar
      internal static let showLunarCalendar = Strings.tr("Localizable", "settings.calendar.show_lunar_calendar", fallback: "Show lunar calendar")
      /// Show month outline
      internal static let showMonthOutline = Strings.tr("Localizable", "settings.calendar.show_month_outline", fallback: "Show month outline")
      /// Show week numbers
      internal static let showWeekNumbers = Strings.tr("Localizable", "settings.calendar.show_week_numbers", fallback: "Show week numbers")
      /// Visible weeks
      internal static let weekCount = Strings.tr("Localizable", "settings.calendar.week_count", fallback: "Visible weeks")
      internal enum EventDots {
        /// multiple
        internal static let multiple = Strings.tr("Localizable", "settings.calendar.event_dots.multiple", fallback: "multiple")
        /// none
        internal static let `none` = Strings.tr("Localizable", "settings.calendar.event_dots.none", fallback: "none")
        /// highlighted
        internal static let singleHighlighted = Strings.tr("Localizable", "settings.calendar.event_dots.single_highlighted", fallback: "highlighted")
        /// neutral
        internal static let singleNeutral = Strings.tr("Localizable", "settings.calendar.event_dots.single_neutral", fallback: "neutral")
      }
    }
    internal enum General {
      /// Dock Icon
      internal static let dockVisibility = Strings.tr("Localizable", "settings.general.dock_visibility", fallback: "Dock Icon")
      internal enum DockVisibility {
        /// Automatic
        internal static let automatic = Strings.tr("Localizable", "settings.general.dock_visibility.automatic", fallback: "Automatic")
        /// Always Show
        internal static let alwaysShow = Strings.tr("Localizable", "settings.general.dock_visibility.always_show", fallback: "Always Show")
        /// Menu Bar Only
        internal static let menuBarOnly = Strings.tr("Localizable", "settings.general.dock_visibility.menu_bar_only", fallback: "Menu Bar Only")
      }
    }
    internal enum EdgeDock {
      /// No calendar or reminder list is available for writing.
      internal static let noWritableCalendar = Strings.tr("Localizable", "settings.edge_dock.no_writable_calendar", fallback: "No calendar or reminder list is available for writing.")
      /// Auto-Hide
      internal static let autoHide = Strings.tr("Localizable", "settings.edge_dock.auto_hide", fallback: "Auto-Hide")
      /// Always Visible
      internal static let alwaysVisible = Strings.tr("Localizable", "settings.edge_dock.always_visible", fallback: "Always Visible")
      /// Hide in Full Screen
      internal static let hideFullScreen = Strings.tr("Localizable", "settings.edge_dock.hide_full_screen", fallback: "Hide in Full Screen")
      /// Left
      internal static let left = Strings.tr("Localizable", "settings.edge_dock.left", fallback: "Left")
      /// Right
      internal static let right = Strings.tr("Localizable", "settings.edge_dock.right", fallback: "Right")
      /// Small
      internal static let small = Strings.tr("Localizable", "settings.edge_dock.small", fallback: "Small")
      /// Medium
      internal static let medium = Strings.tr("Localizable", "settings.edge_dock.medium", fallback: "Medium")
      /// Large
      internal static let large = Strings.tr("Localizable", "settings.edge_dock.large", fallback: "Large")
      /// Custom
      internal static let custom = Strings.tr("Localizable", "settings.edge_dock.custom", fallback: "Custom")
      /// Enable Edge Dock
      internal static let enable = Strings.tr("Localizable", "settings.edge_dock.enable", fallback: "Enable Edge Dock")
      /// Behavior
      internal static let behavior = Strings.tr("Localizable", "settings.edge_dock.behavior", fallback: "Behavior")
      /// Screen Edge
      internal static let screenEdge = Strings.tr("Localizable", "settings.edge_dock.screen_edge", fallback: "Screen Edge")
      /// Dock Size
      internal static let dockSize = Strings.tr("Localizable", "settings.edge_dock.dock_size", fallback: "Dock Size")
      /// Surface Style
      internal static let style = Strings.tr("Localizable", "settings.edge_dock.style", fallback: "Surface Style")
      /// Liquid Glass
      internal static let styleLiquidGlass = Strings.tr("Localizable", "settings.edge_dock.style_liquid_glass", fallback: "Liquid Glass")
      /// Classic Frosted
      internal static let styleFrosted = Strings.tr("Localizable", "settings.edge_dock.style_frosted", fallback: "Classic Frosted")
      /// Show Undated Reminders
      internal static let showUndatedReminders = Strings.tr("Localizable", "settings.edge_dock.show_undated_reminders", fallback: "Show Undated Reminders")
      /// Modules
      internal static let modules = Strings.tr("Localizable", "settings.edge_dock.modules", fallback: "Modules")
      /// Toggle Edge Dock
      internal static let toggleShortcut = Strings.tr("Localizable", "settings.edge_dock.toggle_shortcut", fallback: "Toggle Edge Dock")
      /// Edge Dock Quick Add
      internal static let quickAddShortcut = Strings.tr("Localizable", "settings.edge_dock.quick_add_shortcut", fallback: "Edge Dock Quick Add")
    }
    internal enum Events {
      /// Show all events in local time zone
      internal static let forceLocalTimeZone = Strings.tr("Localizable", "settings.events.force_local_time_zone", fallback: "Show all events in local time zone")
      /// Natural-language input
      internal static let naturalLanguageInput = Strings.tr("Localizable", "settings.events.natural_language_input", fallback: "Natural-language input")
      /// Show all-day events details
      internal static let showAllDayDetails = Strings.tr("Localizable", "settings.events.show_all_day_details", fallback: "Show all-day events details")
      /// Show all-day events
      internal static let showAllDayEvents = Strings.tr("Localizable", "settings.events.show_all_day_events", fallback: "Show all-day events")
      /// Show event list summary
      internal static let showEventListSummary = Strings.tr("Localizable", "settings.events.show_event_list_summary", fallback: "Show event list summary")
      /// Show finished events
      internal static let showFinishedEvents = Strings.tr("Localizable", "settings.events.show_finished_events", fallback: "Show finished events")
      /// Show future events
      internal static let showFutureEvents = Strings.tr("Localizable", "settings.events.show_future_events", fallback: "Show future events")
      /// Show map and weather
      internal static let showMap = Strings.tr("Localizable", "settings.events.show_map", fallback: "Show map and weather")
      /// Show overdue reminders
      internal static let showOverdueReminders = Strings.tr("Localizable", "settings.events.show_overdue_reminders", fallback: "Show overdue reminders")
      /// Show recurrence indicator
      internal static let showRecurrenceIndicator = Strings.tr("Localizable", "settings.events.show_recurrence_indicator", fallback: "Show recurrence indicator")
      internal enum NaturalLanguageInput {
        /// Universal
        internal static let universal = Strings.tr("Localizable", "settings.events.natural_language_input.universal", fallback: "Universal")
      }
    }
    internal enum Keyboard {
      internal enum GlobalShortcuts {
        /// Open next event link
        internal static let joinNextEvent = Strings.tr("Localizable", "settings.keyboard.global_shortcuts.join_next_event", fallback: "Open next event link")
        /// Open calendar
        internal static let openCalendar = Strings.tr("Localizable", "settings.keyboard.global_shortcuts.open_calendar", fallback: "Open calendar")
        /// Open next event
        internal static let openNextEvent = Strings.tr("Localizable", "settings.keyboard.global_shortcuts.open_next_event", fallback: "Open next event")
        /// Next event options
        internal static let openNextEventOptions = Strings.tr("Localizable", "settings.keyboard.global_shortcuts.open_next_event_options", fallback: "Next event options")
        /// Open next reminder
        internal static let openNextReminder = Strings.tr("Localizable", "settings.keyboard.global_shortcuts.open_next_reminder", fallback: "Open next reminder")
        /// Next reminder options
        internal static let openNextReminderOptions = Strings.tr("Localizable", "settings.keyboard.global_shortcuts.open_next_reminder_options", fallback: "Next reminder options")
        /// Global shortcuts
        internal static let title = Strings.tr("Localizable", "settings.keyboard.global_shortcuts.title", fallback: "Global shortcuts")
      }
      internal enum LocalShortcuts {
        /// Current date
        internal static let currDate = Strings.tr("Localizable", "settings.keyboard.local_shortcuts.curr_date", fallback: "Current date")
        /// Next date
        internal static let nextDate = Strings.tr("Localizable", "settings.keyboard.local_shortcuts.next_date", fallback: "Next date")
        /// Next month
        internal static let nextMonth = Strings.tr("Localizable", "settings.keyboard.local_shortcuts.next_month", fallback: "Next month")
        /// Next week
        internal static let nextWeek = Strings.tr("Localizable", "settings.keyboard.local_shortcuts.next_week", fallback: "Next week")
        /// Next year
        internal static let nextYear = Strings.tr("Localizable", "settings.keyboard.local_shortcuts.next_year", fallback: "Next year")
        /// Open selected date
        internal static let openDate = Strings.tr("Localizable", "settings.keyboard.local_shortcuts.open_date", fallback: "Open selected date")
        /// Pin calendar
        internal static let pinCalendar = Strings.tr("Localizable", "settings.keyboard.local_shortcuts.pin_calendar", fallback: "Pin calendar")
        /// Previous date
        internal static let prevDate = Strings.tr("Localizable", "settings.keyboard.local_shortcuts.prev_date", fallback: "Previous date")
        /// Previous month
        internal static let prevMonth = Strings.tr("Localizable", "settings.keyboard.local_shortcuts.prev_month", fallback: "Previous month")
        /// Previous week
        internal static let prevWeek = Strings.tr("Localizable", "settings.keyboard.local_shortcuts.prev_week", fallback: "Previous week")
        /// Previous year
        internal static let prevYear = Strings.tr("Localizable", "settings.keyboard.local_shortcuts.prev_year", fallback: "Previous year")
        /// Local shortcuts
        internal static let title = Strings.tr("Localizable", "settings.keyboard.local_shortcuts.title", fallback: "Local shortcuts")
      }
    }
    internal enum MenuBar {
      /// Launch at login
      internal static let autoLaunch = Strings.tr("Localizable", "settings.menu_bar.auto_launch", fallback: "Launch at login")
      /// Background
      internal static let background = Strings.tr("Localizable", "settings.menu_bar.background", fallback: "Background")
      /// Custom
      internal static let dateFormatCustom = Strings.tr("Localizable", "settings.menu_bar.date_format_custom", fallback: "Custom")
      /// Relaunch automatically
      internal static let launchAgent = Strings.tr("Localizable", "settings.menu_bar.launch_agent", fallback: "Relaunch automatically")
      /// Relaunch the app in case macOS decides to kill it due to low memory or disk space.
      internal static let launchAgentTooltip = Strings.tr("Localizable", "settings.menu_bar.launch_agent_tooltip", fallback: "Relaunch the app in case macOS decides to kill it due to low memory or disk space.")
      /// Open on mouse hover
      internal static let openOnHover = Strings.tr("Localizable", "settings.menu_bar.open_on_hover", fallback: "Open on mouse hover")
      /// Show date
      internal static let showDate = Strings.tr("Localizable", "settings.menu_bar.show_date", fallback: "Show date")
      /// Show icon
      internal static let showIcon = Strings.tr("Localizable", "settings.menu_bar.show_icon", fallback: "Show icon")
      /// Show lunar date
      internal static let showLunarDate = Strings.tr("Localizable", "settings.menu_bar.show_lunar_date", fallback: "Show lunar date")
      internal enum Background {
        /// opaque
        internal static let opaque = Strings.tr("Localizable", "settings.menu_bar.background.opaque", fallback: "opaque")
        /// outline
        internal static let outline = Strings.tr("Localizable", "settings.menu_bar.background.outline", fallback: "outline")
        /// transparent
        internal static let transparent = Strings.tr("Localizable", "settings.menu_bar.background.transparent", fallback: "transparent")
      }
    }
    internal enum NextEvent {
      /// Shorten if 'notch' is present
      internal static let detectNotch = Strings.tr("Localizable", "settings.next_event.detect_notch", fallback: "Shorten if 'notch' is present")
      /// Grab attention when event is close
      internal static let grabAttention = Strings.tr("Localizable", "settings.next_event.grab_attention", fallback: "Grab attention when event is close")
      /// Ignore "maybe" status
      internal static let ignoreMaybe = Strings.tr("Localizable", "settings.next_event.ignore_maybe", fallback: "Ignore \"maybe\" status")
      /// Show full screen alert
      internal static let showFullScreenAlert = Strings.tr("Localizable", "settings.next_event.show_full_screen_alert", fallback: "Show full screen alert")
      /// Show next event
      internal static let showNextEvent = Strings.tr("Localizable", "settings.next_event.show_next_event", fallback: "Show next event")
      /// Show next event title
      internal static let showNextEventTitle = Strings.tr("Localizable", "settings.next_event.show_next_event_title", fallback: "Show next event title")
      internal enum GrabAttention {
        /// Flashing
        internal static let flashing = Strings.tr("Localizable", "settings.next_event.grab_attention.flashing", fallback: "Flashing")
        /// Play sound
        internal static let sound = Strings.tr("Localizable", "settings.next_event.grab_attention.sound", fallback: "Play sound")
        /// Start at 5 min
        internal static let startAt5min = Strings.tr("Localizable", "settings.next_event.grab_attention.start_at_5min", fallback: "Start at 5 min")
      }
    }
    internal enum Tab {
      /// About
      internal static let about = Strings.tr("Localizable", "settings.tab.about", fallback: "About")
      /// Agent Integration
      internal static let agentIntegration = Strings.tr("Localizable", "settings.tab.agent_integration", fallback: "Agent Integration")
      /// Appearance
      internal static let appearance = Strings.tr("Localizable", "settings.tab.appearance", fallback: "Appearance")
      /// Calendars
      internal static let calendars = Strings.tr("Localizable", "settings.tab.calendars", fallback: "Calendars")
      /// Edge Dock
      internal static let edgeDock = Strings.tr("Localizable", "settings.tab.edge_dock", fallback: "Edge Dock")
      /// General
      internal static let general = Strings.tr("Localizable", "settings.tab.general", fallback: "General")
      /// Shortcuts
      internal static let keyboard = Strings.tr("Localizable", "settings.tab.keyboard", fallback: "Shortcuts")
    }
  }
  internal enum Tooltips {
    internal enum Navigation {
      /// Next month
      internal static let nextMonth = Strings.tr("Localizable", "tooltips.navigation.next_month", fallback: "Next month")
      /// Previous month
      internal static let prevMonth = Strings.tr("Localizable", "tooltips.navigation.prev_month", fallback: "Previous month")
      /// Today
      internal static let today = Strings.tr("Localizable", "tooltips.navigation.today", fallback: "Today")
    }
    internal enum Toolbar {
      /// Create
      internal static let create = Strings.tr("Localizable", "tooltips.toolbar.create", fallback: "Create")
      /// Invites
      internal static let invites = Strings.tr("Localizable", "tooltips.toolbar.invites", fallback: "Invites")
      /// Open Calendar
      internal static let openCalendar = Strings.tr("Localizable", "tooltips.toolbar.open_calendar", fallback: "Open Calendar")
      /// Open menu
      internal static let openMenu = Strings.tr("Localizable", "tooltips.toolbar.open_menu", fallback: "Open menu")
      /// Open Reminders
      internal static let openReminders = Strings.tr("Localizable", "tooltips.toolbar.open_reminders", fallback: "Open Reminders")
      /// Stay open
      internal static let stayOpen = Strings.tr("Localizable", "tooltips.toolbar.stay_open", fallback: "Stay open")
    }
  }
  internal enum Workspace {
    /// Show or hide scheduled sessions
    internal static let toggleSessions = Strings.tr("Localizable", "workspace.toggle_sessions", fallback: "Show or hide scheduled sessions")
    /// Add another day
    internal static let anotherDay = Strings.tr("Localizable", "workspace.another_day", fallback: "Add another day")
    /// Option-drag to add another session for this task
    internal static let dayCopy = Strings.tr("Localizable", "workspace.day_copy", fallback: "Option-drag to add another session for this task")
    /// Use 5–1440 minutes per session and remove duplicate entries.
    internal static let dayError = Strings.tr("Localizable", "workspace.day_error", fallback: "Use 5–1440 minutes per session and remove duplicate entries.")
    /// Could not save the schedule. Please try again.
    internal static let dayFailed = Strings.tr("Localizable", "workspace.day_failed", fallback: "Could not save the schedule. Please try again.")
    /// Choose a start date, time and duration in minutes for each session. Completing the task applies to all sessions.
    internal static let dayHint = Strings.tr("Localizable", "workspace.day_hint", fallback: "Choose a start date, time and duration in minutes for each session. Completing the task applies to all sessions.")
    /// Schedule across days…
    internal static let multipleDays = Strings.tr("Localizable", "workspace.multiple_days", fallback: "Schedule across days…")
    /// Remove this session
    internal static let removeSlot = Strings.tr("Localizable", "workspace.remove_slot", fallback: "Remove this session")
    /// Custom duration (5–1440 min)…
    internal static let customDuration = Strings.tr("Localizable", "workspace.custom_duration", fallback: "Custom duration (5–1440 min)…")
    /// Duration per task
    internal static let dropDuration = Strings.tr("Localizable", "workspace.drop_duration", fallback: "Duration per task")
    /// Task scheduling
    internal static let dropMode = Strings.tr("Localizable", "workspace.drop_mode", fallback: "Task scheduling")
    /// Hold ⌥ while dragging to switch modes
    internal static let optionHint = Strings.tr("Localizable", "workspace.option_hint", fallback: "Hold ⌥ while dragging to switch modes")
    /// Same start time
    internal static let parallel = Strings.tr("Localizable", "workspace.parallel", fallback: "Same start time")
    /// Back to back
    internal static let sequential = Strings.tr("Localizable", "workspace.sequential", fallback: "Back to back")
    /// + Capture thought or task...
    internal static let capturePlaceholder = Strings.tr("Localizable", "workspace.capture_placeholder", fallback: "+ Capture thought or task...")
    /// Inbox
    internal static let inbox = Strings.tr("Localizable", "workspace.inbox", fallback: "Inbox")
    /// Today
    internal static let today = Strings.tr("Localizable", "workspace.today", fallback: "Today")
    /// Completed
    internal static let completed = Strings.tr("Localizable", "workspace.completed", fallback: "Completed")
    /// No completed tasks
    internal static let completedEmpty = Strings.tr("Localizable", "workspace.completed_empty", fallback: "No completed tasks")
    /// Scheduled
    internal static let scheduled = Strings.tr("Localizable", "workspace.scheduled", fallback: "Scheduled")
    /// Unscheduled
    internal static let unscheduled = Strings.tr("Localizable", "workspace.unscheduled", fallback: "Unscheduled")
    /// Lists
    internal static let lists = Strings.tr("Localizable", "workspace.lists", fallback: "Lists")
    /// New List
    internal static let newList = Strings.tr("Localizable", "workspace.new_list", fallback: "New List")
    /// Scheduled hours
    internal static let scheduledHours = Strings.tr("Localizable", "workspace.scheduled_hours", fallback: "Scheduled hours")
    /// No reminder
    internal static let alertNone = Strings.tr("Localizable", "workspace.alert_none", fallback: "No reminder")
    /// At start
    internal static let alertAtStart = Strings.tr("Localizable", "workspace.alert_at_start", fallback: "At start")
    /// %d minutes before
    internal static func alertMinutesBefore(_ p1: Int) -> String {
      return Strings.tr("Localizable", "workspace.alert_minutes_before", p1, fallback: "%d minutes before")
    }
    /// 1 hour before
    internal static let alertHourBefore = Strings.tr("Localizable", "workspace.alert_hour_before", fallback: "1 hour before")
    /// Time block (linked task)
    internal static let kindTimeBlock = Strings.tr("Localizable", "workspace.kind_time_block", fallback: "Time block (linked task)")
    /// Standalone event
    internal static let kindEvent = Strings.tr("Localizable", "workspace.kind_event", fallback: "Standalone event")
    /// Attachments must total 20 MB or less.
    internal static let notesLimit = Strings.tr("Localizable", "workspace.notes_limit", fallback: "Attachments must total 20 MB or less.")
    /// Notes · Paste images, files or links
    internal static let notesPlaceholder = Strings.tr("Localizable", "workspace.notes_placeholder", fallback: "Notes · Paste images, files or links")
    /// Unschedule
    internal static let unschedule = Strings.tr("Localizable", "workspace.unschedule", fallback: "Unschedule")
    /// Delete event
    internal static let deleteEvent = Strings.tr("Localizable", "workspace.delete_event", fallback: "Delete event")
    /// Save
    internal static let save = Strings.tr("Localizable", "workspace.save", fallback: "Save")
    /// Cancel
    internal static let cancel = Strings.tr("Localizable", "workspace.cancel", fallback: "Cancel")
    /// Create
    internal static let create = Strings.tr("Localizable", "workspace.create", fallback: "Create")
    /// Event or task title...
    internal static let eventTitlePlaceholder = Strings.tr("Localizable", "workspace.event_title_placeholder", fallback: "Event or task title...")
    /// Also save as task (time block)
    internal static let saveAsTask = Strings.tr("Localizable", "workspace.save_as_task", fallback: "Also save as task (time block)")
    /// Switch between 5-day and 7-day week view
    internal static let weekendToggleTooltip = Strings.tr("Localizable", "workspace.weekend_toggle_tooltip", fallback: "Switch between 5-day and 7-day week view")
    /// New event
    internal static let newEvent = Strings.tr("Localizable", "workspace.new_event", fallback: "New event")
    /// Type a thought or task, press Return to save, then drag it onto the calendar
    internal static let emptyHint = Strings.tr("Localizable", "workspace.empty_hint", fallback: "Type a thought or task, press Return to save, then drag it onto the calendar")
    /// Mark as incomplete
    internal static let markIncomplete = Strings.tr("Localizable", "workspace.mark_incomplete", fallback: "Mark as incomplete")
    /// Mark as complete
    internal static let markComplete = Strings.tr("Localizable", "workspace.mark_complete", fallback: "Mark as complete")
    /// Move to list
    internal static let moveToList = Strings.tr("Localizable", "workspace.move_to_list", fallback: "Move to list")
    /// Delete task
    internal static let deleteTask = Strings.tr("Localizable", "workspace.delete_task", fallback: "Delete task")
    /// Pin List
    internal static let pinList = Strings.tr("Localizable", "workspace.pin_list", fallback: "Pin List")
    /// Unpin List
    internal static let unpinList = Strings.tr("Localizable", "workspace.unpin_list", fallback: "Unpin List")
    /// Rename list
    internal static let renameList = Strings.tr("Localizable", "workspace.rename_list", fallback: "Rename list")
    /// Change color
    internal static let changeColor = Strings.tr("Localizable", "workspace.change_color", fallback: "Change color")
    /// Delete list
    internal static let deleteList = Strings.tr("Localizable", "workspace.delete_list", fallback: "Delete list")
    /// List name (e.g. Research)
    internal static let listNamePlaceholder = Strings.tr("Localizable", "workspace.list_name_placeholder", fallback: "List name (e.g. Research)")
    /// Create list
    internal static let createList = Strings.tr("Localizable", "workspace.create_list", fallback: "Create list")
    /// Snap interval
    internal static let snapTitle = Strings.tr("Localizable", "workspace.snap_title", fallback: "Snap interval")
    /// No snapping
    internal static let snapOff = Strings.tr("Localizable", "workspace.snap_off", fallback: "No snapping")
    /// %d minutes
    internal static func snapMinutes(_ p1: Int) -> String {
      return Strings.tr("Localizable", "workspace.snap_minutes", p1, fallback: "%d minutes")
    }
    /// Hide completed
    internal static let hideCompleted = Strings.tr("Localizable", "workspace.hide_completed", fallback: "Hide completed")
    /// Show completed
    internal static let showCompleted = Strings.tr("Localizable", "workspace.show_completed", fallback: "Show completed")
    /// List: %@
    internal static func commandList(_ p1: String) -> String {
      return Strings.tr("Localizable", "workspace.command_list", p1, fallback: "List: %@")
    }
    /// Unscheduled task
    internal static let commandTaskUnscheduled = Strings.tr("Localizable", "workspace.command_task_unscheduled", fallback: "Unscheduled task")
    /// Scheduled %@
    internal static func commandTaskScheduled(_ p1: String) -> String {
      return Strings.tr("Localizable", "workspace.command_task_scheduled", p1, fallback: "Scheduled %@")
    }
    /// Time block
    internal static let commandTimeBlock = Strings.tr("Localizable", "workspace.command_time_block", fallback: "Time block")
    /// Event
    internal static let commandEvent = Strings.tr("Localizable", "workspace.command_event", fallback: "Event")
    /// Filter by list
    internal static let commandFilterList = Strings.tr("Localizable", "workspace.command_filter_list", fallback: "Filter by list")
    /// Study
    internal static let defaultListStudy = Strings.tr("Localizable", "workspace.default_list_study", fallback: "Study")
    /// Personal
    internal static let defaultListPersonal = Strings.tr("Localizable", "workspace.default_list_personal", fallback: "Personal")
    /// Software
    internal static let defaultListDev = Strings.tr("Localizable", "workspace.default_list_dev", fallback: "Software")
    /// Calendar
    internal static let defaultListCalendar = Strings.tr("Localizable", "workspace.default_list_calendar", fallback: "Calendar")
    internal enum Analytics {
      /// Completed plan
      internal static let completedPlan = Strings.tr("Localizable", "workspace.analytics.completed_plan", fallback: "Completed plan")
      /// Focus
      internal static let focus = Strings.tr("Localizable", "workspace.analytics.focus", fallback: "Focus")
      /// Daily focus
      internal static let focusAverage = Strings.tr("Localizable", "workspace.analytics.focus_average", fallback: "Daily focus")
      /// Focus by list
      internal static let focusDistribution = Strings.tr("Localizable", "workspace.analytics.focus_distribution", fallback: "Focus by list")
      /// Focus · Last 7 days
      internal static let focusHeat = Strings.tr("Localizable", "workspace.analytics.focus_heat", fallback: "Focus · Last 7 days")
      /// Recorded focus
      internal static let focusTime = Strings.tr("Localizable", "workspace.analytics.focus_time", fallback: "Recorded focus")
      /// No focus records
      internal static let noFocus = Strings.tr("Localizable", "workspace.analytics.no_focus", fallback: "No focus records")
      /// No scheduled tasks
      internal static let noPlan = Strings.tr("Localizable", "workspace.analytics.no_plan", fallback: "No scheduled tasks")
      /// Plan
      internal static let plan = Strings.tr("Localizable", "workspace.analytics.plan", fallback: "Plan")
      /// Daily plan
      internal static let planAverage = Strings.tr("Localizable", "workspace.analytics.plan_average", fallback: "Daily plan")
      /// Plan by list
      internal static let planDistribution = Strings.tr("Localizable", "workspace.analytics.plan_distribution", fallback: "Plan by list")
      /// Schedule · Last 7 days
      internal static let planHeat = Strings.tr("Localizable", "workspace.analytics.plan_heat", fallback: "Schedule · Last 7 days")
      /// Planned tasks
      internal static let taskCount = Strings.tr("Localizable", "workspace.analytics.task_count", fallback: "Planned tasks")
      /// Time trend
      internal static let trend = Strings.tr("Localizable", "workspace.analytics.trend", fallback: "Time trend")
    }
    internal enum View {
      /// Day
      internal static let day = Strings.tr("Localizable", "workspace.view.day", fallback: "Day")
      /// Week
      internal static let week = Strings.tr("Localizable", "workspace.view.week", fallback: "Week")
      /// Month
      internal static let month = Strings.tr("Localizable", "workspace.view.month", fallback: "Month")
    }
  }
}
// swiftlint:enable explicit_type_interface function_parameter_count identifier_name line_length
// swiftlint:enable nesting type_body_length type_name vertical_whitespace_opening_braces

// MARK: - Implementation Details

extension Strings {
  fileprivate static func tr(_ table: String, _ key: String, _ args: CVarArg..., fallback value: String) -> String {
    let format = BundleToken.bundle.localizedString(forKey: key, value: value, table: table)
    return String(format: format, locale: Locale.current, arguments: args)
  }
}

// swiftlint:disable convenience_type
private final class BundleToken {
  static let bundle: Bundle = {
    #if SWIFT_PACKAGE
    return Bundle.module
    #else
    return Bundle(for: BundleToken.self)
    #endif
  }()
}
// swiftlint:enable convenience_type

// MARK: - Wave 2 localized accessors
extension Strings {
  /// Date
  internal static let edgeDockDateLabel = Strings.tr("Localizable", "edge_dock.date.label", fallback: "Date")
  /// Margin
  internal static let appMenuMargin = Strings.tr("Localizable", "app.menu.margin", fallback: "Margin")
  /// Hide Margin
  internal static let appMenuHide = Strings.tr("Localizable", "app.menu.hide", fallback: "Hide Margin")
  /// Hide Others
  internal static let appMenuHideOthers = Strings.tr("Localizable", "app.menu.hide_others", fallback: "Hide Others")
  /// Show All
  internal static let appMenuShowAll = Strings.tr("Localizable", "app.menu.show_all", fallback: "Show All")
  /// Quit Margin
  internal static let appMenuQuit = Strings.tr("Localizable", "app.menu.quit", fallback: "Quit Margin")
  /// Edit
  internal static let appMenuEdit = Strings.tr("Localizable", "app.menu.edit", fallback: "Edit")
  /// Undo
  internal static let appMenuUndo = Strings.tr("Localizable", "app.menu.undo", fallback: "Undo")
  /// Redo
  internal static let appMenuRedo = Strings.tr("Localizable", "app.menu.redo", fallback: "Redo")
  /// Cut
  internal static let appMenuCut = Strings.tr("Localizable", "app.menu.cut", fallback: "Cut")
  /// Copy
  internal static let appMenuCopy = Strings.tr("Localizable", "app.menu.copy", fallback: "Copy")
  /// Paste
  internal static let appMenuPaste = Strings.tr("Localizable", "app.menu.paste", fallback: "Paste")
  /// Select All
  internal static let appMenuSelectAll = Strings.tr("Localizable", "app.menu.select_all", fallback: "Select All")
  /// Window
  internal static let appMenuWindow = Strings.tr("Localizable", "app.menu.window", fallback: "Window")
  /// Close
  internal static let appMenuClose = Strings.tr("Localizable", "app.menu.close", fallback: "Close")
  /// Minimize
  internal static let appMenuMinimize = Strings.tr("Localizable", "app.menu.minimize", fallback: "Minimize")
  /// OK
  internal static let commonOk = Strings.tr("Localizable", "common.ok", fallback: "OK")
  /// Make sure Margin has the right permissions.
  internal static let contextMenuPermissionsMessage = Strings.tr("Localizable", "context_menu.permissions_message", fallback: "Make sure Margin has the right permissions.")
  /// Heatmap
  internal static let analyticsHeatmap = Strings.tr("Localizable", "analytics.heatmap", fallback: "Heatmap")
  /// Daily Line
  internal static let analyticsDailyLine = Strings.tr("Localizable", "analytics.daily_line", fallback: "Daily Line")
  /// Today
  internal static let analyticsToday = Strings.tr("Localizable", "analytics.today", fallback: "Today")
  /// %1$ld月%2$ld日
  internal static func analyticsDateSuffix(_ p1: Int, _ p2: Int) -> String {
    return Strings.tr("Localizable", "analytics.date_suffix", p1, p2, fallback: "%1$ld月%2$ld日")
  }
  ///  · Today
  internal static let analyticsTodaySuffix = Strings.tr("Localizable", "analytics.today_suffix", fallback: " · Today")
  ///  · Peak %@
  internal static func analyticsPeak(_ p1: Any) -> String {
    return Strings.tr("Localizable", "analytics.peak", String(describing: p1), fallback: " · Peak %@")
  }
  /// Now
  internal static let analyticsNow = Strings.tr("Localizable", "analytics.now", fallback: "Now")
  /// No focus data yet
  internal static let analyticsNoFocusData = Strings.tr("Localizable", "analytics.no_focus_data", fallback: "No focus data yet")
  /// Clear filter
  internal static let analyticsClearFilter = Strings.tr("Localizable", "analytics.clear_filter", fallback: "Clear filter")
  /// Blue
  internal static let paletteBlue = Strings.tr("Localizable", "palette.blue", fallback: "Blue")
  /// Teal
  internal static let paletteTeal = Strings.tr("Localizable", "palette.teal", fallback: "Teal")
  /// Purple
  internal static let palettePurple = Strings.tr("Localizable", "palette.purple", fallback: "Purple")
  /// Amber
  internal static let paletteAmber = Strings.tr("Localizable", "palette.amber", fallback: "Amber")
  /// Sage
  internal static let paletteSage = Strings.tr("Localizable", "palette.sage", fallback: "Sage")
  /// Coral
  internal static let paletteCoral = Strings.tr("Localizable", "palette.coral", fallback: "Coral")
  /// Red
  internal static let paletteRed = Strings.tr("Localizable", "palette.red", fallback: "Red")
  /// Orange
  internal static let paletteOrange = Strings.tr("Localizable", "palette.orange", fallback: "Orange")
  /// Olive
  internal static let paletteOlive = Strings.tr("Localizable", "palette.olive", fallback: "Olive")
  /// Sky
  internal static let paletteSky = Strings.tr("Localizable", "palette.sky", fallback: "Sky")
  /// Pink
  internal static let palettePink = Strings.tr("Localizable", "palette.pink", fallback: "Pink")
  /// Slate
  internal static let paletteSlate = Strings.tr("Localizable", "palette.slate", fallback: "Slate")
  /// Pomodoro
  internal static let focusSourcePomodoro = Strings.tr("Localizable", "focus.source.pomodoro", fallback: "Pomodoro")
  /// Manual
  internal static let focusSourceManual = Strings.tr("Localizable", "focus.source.manual", fallback: "Manual")
  /// Calendar
  internal static let focusSourceCalendar = Strings.tr("Localizable", "focus.source.calendar", fallback: "Calendar")
  /// Uncategorized
  internal static let focusUncategorized = Strings.tr("Localizable", "focus.uncategorized", fallback: "Uncategorized")
  /// %ld min Focus
  internal static func focusPhaseMinutes(_ p1: Int) -> String {
    return Strings.tr("Localizable", "focus.phase_minutes", p1, fallback: "%ld min Focus")
  }
  /// Pomodoro
  internal static let focusDefaultTitle = Strings.tr("Localizable", "focus.default_title", fallback: "Pomodoro")
  /// Focusing
  internal static let focusNote = Strings.tr("Localizable", "focus.note", fallback: "Focusing")
  /// More focus cards
  internal static let focusOverflow = Strings.tr("Localizable", "focus.overflow", fallback: "More focus cards")
  /// Focus Session
  internal static let focusCommandSubtitle = Strings.tr("Localizable", "focus.command_subtitle", fallback: "Focus Session")
  /// Delete
  internal static let focusDelete = Strings.tr("Localizable", "focus.delete", fallback: "Delete")
  /// The last focus segment has not been saved. Retry saving before continuing.
  internal static let focusSaveFailed = Strings.tr("Localizable", "focus.save_failed", fallback: "The last focus segment has not been saved. Retry saving before continuing.")
  /// End the current focus timer before editing its records.
  internal static let focusFinishBeforeEditing = Strings.tr("Localizable", "focus.finish_before_editing", fallback: "End the current focus timer before editing its records.")
  /// Focus must end after it starts and cannot extend into the future.
  internal static let focusEndedTimeRequired = Strings.tr("Localizable", "focus.ended_time_required", fallback: "Focus must end after it starts and cannot extend into the future.")
  /// Edit Focus Record
  internal static let undoEditFocus = Strings.tr("Localizable", "undo.edit_focus", fallback: "Edit Focus Record")
  /// Schedule Task
  internal static let undoScheduleTask = Strings.tr("Localizable", "undo.schedule_task", fallback: "Schedule Task")
  /// Adjust Time Block
  internal static let undoAdjustTimeBlock = Strings.tr("Localizable", "undo.adjust_time_block", fallback: "Adjust Time Block")
  /// Adjust Event
  internal static let undoAdjustEvent = Strings.tr("Localizable", "undo.adjust_event", fallback: "Adjust Event")
  /// Unschedule Task
  internal static let undoUnscheduleTask = Strings.tr("Localizable", "undo.unschedule_task", fallback: "Unschedule Task")
  /// Create Event
  internal static let undoCreateEvent = Strings.tr("Localizable", "undo.create_event", fallback: "Create Event")
  /// Delete Event
  internal static let undoDeleteEvent = Strings.tr("Localizable", "undo.delete_event", fallback: "Delete Event")
  /// Search tasks, events or lists; press Return to jump...
  internal static let workspaceQuickCommandPlaceholder = Strings.tr("Localizable", "workspace.quick_command_placeholder", fallback: "Search tasks, events or lists; press Return to jump...")
  /// Time Analytics
  internal static let workspaceTimeAnalytics = Strings.tr("Localizable", "workspace.time_analytics", fallback: "Time Analytics")
  /// Add
  internal static let workspaceAddAccessibility = Strings.tr("Localizable", "workspace.add_accessibility", fallback: "Add")
  /// Options
  internal static let workspaceOptionsAccessibility = Strings.tr("Localizable", "workspace.options_accessibility", fallback: "Options")
  /// New List
  internal static let workspaceNewListAccessibility = Strings.tr("Localizable", "workspace.new_list_accessibility", fallback: "New List")
  /// Complete
  internal static let workspaceCompleteAccessibility = Strings.tr("Localizable", "workspace.complete_accessibility", fallback: "Complete")
  /// 0h
  internal static let workspaceDurationLow = Strings.tr("Localizable", "workspace.duration_low", fallback: "0h")
  /// 1h
  internal static let workspaceDurationHigh = Strings.tr("Localizable", "workspace.duration_high", fallback: "1h")
  /// Scroll to adjust duration (5–60 minutes)
  internal static let edgeDockPomodoroFlipTooltip = Strings.tr("Localizable", "edge_dock.pomodoro.flip_tooltip", fallback: "Scroll to adjust duration (5–60 minutes)")
  /// Decrease by 5 minutes
  internal static let edgeDockPomodoroDecrease = Strings.tr("Localizable", "edge_dock.pomodoro.decrease", fallback: "Decrease by 5 minutes")
  /// Increase by 5 minutes
  internal static let edgeDockPomodoroIncrease = Strings.tr("Localizable", "edge_dock.pomodoro.increase", fallback: "Increase by 5 minutes")
  /// Ready
  internal static let edgeDockPomodoroReady = Strings.tr("Localizable", "edge_dock.pomodoro.ready", fallback: "Ready")
  /// Free focus
  internal static let edgeDockPomodoroFreeFocus = Strings.tr("Localizable", "edge_dock.pomodoro.free_focus", fallback: "Free focus")
  /// Select focus target
  internal static let edgeDockPomodoroSelectTarget = Strings.tr("Localizable", "edge_dock.pomodoro.select_target", fallback: "Select focus target")
  /// Today's progress
  internal static let edgeDockTasksProgress = Strings.tr("Localizable", "edge_dock.tasks.progress", fallback: "Today's progress")
  /// %ld of %ld completed
  internal static func edgeDockTasksProgressValue(_ p1: Int, _ p2: Int) -> String {
    return Strings.tr("Localizable", "edge_dock.tasks.progress_value", p1, p2, fallback: "%ld of %ld completed")
  }
  /// Tasks
  internal static let edgeDockTasksLabel = Strings.tr("Localizable", "edge_dock.tasks.label", fallback: "Tasks")
  /// Mark Incomplete
  internal static let edgeDockTasksMarkIncomplete = Strings.tr("Localizable", "edge_dock.tasks.mark_incomplete", fallback: "Mark Incomplete")
  /// Mark %@ incomplete
  internal static func edgeDockTasksMarkTitleIncomplete(_ p1: Any) -> String {
    return Strings.tr("Localizable", "edge_dock.tasks.mark_title_incomplete", String(describing: p1), fallback: "Mark %@ incomplete")
  }
  /// Complete %@
  internal static func edgeDockTasksMarkTitleComplete(_ p1: Any) -> String {
    return Strings.tr("Localizable", "edge_dock.tasks.mark_title_complete", String(describing: p1), fallback: "Complete %@")
  }
  /// Completed
  internal static let edgeDockTasksCompleted = Strings.tr("Localizable", "edge_dock.tasks.completed", fallback: "Completed")
  /// Incomplete
  internal static let edgeDockTasksIncomplete = Strings.tr("Localizable", "edge_dock.tasks.incomplete", fallback: "Incomplete")
  /// Edit task title
  internal static let edgeDockTasksEditTitle = Strings.tr("Localizable", "edge_dock.tasks.edit_title", fallback: "Edit task title")
  /// Open Calendar App
  internal static let edgeDockDateOpenApp = Strings.tr("Localizable", "edge_dock.date.open_app", fallback: "Open Calendar App")
  /// Opens the Calendar app at the selected date
  internal static let edgeDockDateOpenAppHelp = Strings.tr("Localizable", "edge_dock.date.open_app_help", fallback: "Opens the Calendar app at the selected date")
  /// Go to Today
  internal static let edgeDockDateGoToday = Strings.tr("Localizable", "edge_dock.date.go_today", fallback: "Go to Today")
  /// Selected
  internal static let edgeDockDateSelected = Strings.tr("Localizable", "edge_dock.date.selected", fallback: "Selected")
  /// Opens the main window and highlights this card
  internal static let edgeDockEventsRevealHelp = Strings.tr("Localizable", "edge_dock.events.reveal_help", fallback: "Opens the main window and highlights this card")
  /// %1$@, %2$ld pending
  internal static func edgeDockCellPendingCount(_ p1: Any, _ p2: Int) -> String {
    return Strings.tr("Localizable", "edge_dock.cell.pending_count", String(describing: p1), p2, fallback: "%1$@, %2$ld pending")
  }
  /// Selected
  internal static let edgeDockCellSelected = Strings.tr("Localizable", "edge_dock.cell.selected", fallback: "Selected")
  /// Margin Edge Dock
  internal static let edgeDockRailLabel = Strings.tr("Localizable", "edge_dock.rail.label", fallback: "Margin Edge Dock")
  /// Edge Dock Handle
  internal static let edgeDockRailHandle = Strings.tr("Localizable", "edge_dock.rail.handle", fallback: "Edge Dock Handle")
  /// Drag to dock on the left or right screen edge, or adjust vertical position
  internal static let edgeDockRailDragHelp = Strings.tr("Localizable", "edge_dock.rail.drag_help", fallback: "Drag to dock on the left or right screen edge, or adjust vertical position")
  /// %@ left
  internal static func edgeDockEventsRemainingLeft(_ p1: Any) -> String {
    return Strings.tr("Localizable", "edge_dock.events.remaining_left", String(describing: p1), fallback: "%@ left")
  }
  /// 剩 %@
  internal static func edgeDockEventsRemainingZh(_ p1: Any) -> String {
    return Strings.tr("Localizable", "edge_dock.events.remaining_zh", String(describing: p1), fallback: "剩 %@")
  }
  internal enum Recurrence {
    /// Every Day
    internal static let daily = Strings.tr("Localizable", "recurrence.daily", fallback: "Every Day")
    /// Remove only this occurrence or this and all future occurrences in the series?
    internal static let deleteRoutineMessage = Strings.tr("Localizable", "recurrence.delete_routine_message", fallback: "Remove only this occurrence or this and all future occurrences in the series?")
    /// Remove routine time block
    internal static let deleteRoutineTitle = Strings.tr("Localizable", "recurrence.delete_routine_title", fallback: "Remove routine time block")
    /// Every Month
    internal static let monthly = Strings.tr("Localizable", "recurrence.monthly", fallback: "Every Month")
    /// Never
    internal static let never = Strings.tr("Localizable", "recurrence.never", fallback: "Never")
    /// Only This Occurrence
    internal static let onlyThis = Strings.tr("Localizable", "recurrence.only_this", fallback: "Only This Occurrence")
    /// Repeat
    internal static let repeatTitle = Strings.tr("Localizable", "recurrence.repeat_title", fallback: "Repeat")
    /// This & Future Occurrences
    internal static let thisAndFuture = Strings.tr("Localizable", "recurrence.this_and_future", fallback: "This & Future Occurrences")
    /// Weekdays
    internal static let weekdays = Strings.tr("Localizable", "recurrence.weekdays", fallback: "Weekdays")
    /// Every Week
    internal static let weekly = Strings.tr("Localizable", "recurrence.weekly", fallback: "Every Week")
  }
  internal enum FocusEngine {
    internal static let sectionTitle = Strings.tr("Localizable", "focus_engine.section_title", fallback: "Flow Focus Engine")
    internal static let shortBreak = Strings.tr("Localizable", "focus_engine.short_break", fallback: "Short Break")
    internal static let longBreak = Strings.tr("Localizable", "focus_engine.long_break", fallback: "Long Break")
    internal static func shortBreakPhase(_ p1: Int) -> String {
      return Strings.tr("Localizable", "focus_engine.short_break_phase", p1, fallback: "%ld min Short Break")
    }
    internal static func longBreakPhase(_ p1: Int) -> String {
      return Strings.tr("Localizable", "focus_engine.long_break_phase", p1, fallback: "%ld min Long Break")
    }
    internal static let startBreak = Strings.tr("Localizable", "focus_engine.start_break", fallback: "Start Break")
    internal static let skipBreak = Strings.tr("Localizable", "focus_engine.skip_break", fallback: "Skip Break")
    internal static let finishSession = Strings.tr("Localizable", "focus_engine.finish_session", fallback: "Finish Focus")
    internal static let overflowMode = Strings.tr("Localizable", "focus_engine.overflow_mode", fallback: "Overflow Flow Mode")
    internal static let overflowModeTooltip = Strings.tr("Localizable", "focus_engine.overflow_mode_tooltip", fallback: "Keep counting up past 00:00 without interrupting deep flow")
    internal static let overflowPhase = Strings.tr("Localizable", "focus_engine.overflow_phase", fallback: "Flow Overflow")
    internal static let overflowing = Strings.tr("Localizable", "focus_engine.overflowing", fallback: "Overflow")
    internal static let settingsMenuBarCapsule = Strings.tr("Localizable", "focus_engine.settings.menu_bar_capsule", fallback: "Show live countdown capsule in menu bar")
    internal static let settingsOverflow = Strings.tr("Localizable", "focus_engine.settings.overflow", fallback: "Overflow mode (continue recording past 00:00)")
    internal static let settingsAutoBreak = Strings.tr("Localizable", "focus_engine.settings.auto_break", fallback: "Auto-start breaks after completing focus")
    internal static let settingsShortBreak = Strings.tr("Localizable", "focus_engine.settings.short_break", fallback: "Short break")
    internal static let settingsLongBreak = Strings.tr("Localizable", "focus_engine.settings.long_break", fallback: "Long break")
    internal static let settingsLongBreakInterval = Strings.tr("Localizable", "focus_engine.settings.long_break_interval", fallback: "Rounds before long break")
    internal static let settingsStartShortcut = Strings.tr("Localizable", "focus_engine.settings.start_shortcut", fallback: "Shortcut on focus start")
    internal static let settingsEndShortcut = Strings.tr("Localizable", "focus_engine.settings.end_shortcut", fallback: "Shortcut on focus end")
    internal static let settingsStartShortcutPlaceholder = Strings.tr("Localizable", "focus_engine.settings.start_shortcut_placeholder", fallback: "Optional Shortcut name")
    internal static let settingsEndShortcutPlaceholder = Strings.tr("Localizable", "focus_engine.settings.end_shortcut_placeholder", fallback: "Optional Shortcut name")
    internal static let retroactiveLogTitle = Strings.tr("Localizable", "focus_engine.retroactive.title", fallback: "Log Past Focus…")
    internal static let retroactiveLogSubtitle = Strings.tr("Localizable", "focus_engine.retroactive.subtitle", fallback: "Forgot to start the timer? Record a completed focus stretch so your timeline and analytics stay accurate.")
    internal static let retroactiveTask = Strings.tr("Localizable", "focus_engine.retroactive.task", fallback: "Task")
    internal static let retroactiveTitle = Strings.tr("Localizable", "focus_engine.retroactive.label_title", fallback: "Title")
    internal static let retroactiveTitlePlaceholder = Strings.tr("Localizable", "focus_engine.retroactive.title_placeholder", fallback: "Optional focus label")
    internal static let retroactiveList = Strings.tr("Localizable", "focus_engine.retroactive.list", fallback: "List")
    internal static let retroactiveNoList = Strings.tr("Localizable", "focus_engine.retroactive.no_list", fallback: "Uncategorized")
    internal static let retroactiveQuickPreset = Strings.tr("Localizable", "focus_engine.retroactive.quick_preset", fallback: "Quick fill")
    internal static let retroactiveStart = Strings.tr("Localizable", "focus_engine.retroactive.start", fallback: "Start")
    internal static let retroactiveEnd = Strings.tr("Localizable", "focus_engine.retroactive.end", fallback: "End")
    internal static let retroactiveSave = Strings.tr("Localizable", "focus_engine.retroactive.save", fallback: "Save Focus")
    internal static let retroactiveErrorOrder = Strings.tr("Localizable", "focus_engine.retroactive.error_order", fallback: "End time must be after start time.")
    internal static let retroactiveErrorFuture = Strings.tr("Localizable", "focus_engine.retroactive.error_future", fallback: "End time cannot be in the future.")
    internal static let retroactiveErrorTooShort = Strings.tr("Localizable", "focus_engine.retroactive.error_too_short", fallback: "Focus stretch must be at least 1 minute.")
    internal static let retroactiveErrorTooLong = Strings.tr("Localizable", "focus_engine.retroactive.error_too_long", fallback: "Focus stretch cannot exceed 12 hours.")
  }
  internal enum DesktopSticky {
    internal static let title = Strings.tr("Localizable", "desktop_sticky.title", fallback: "Desktop Sticky")
    internal static let sectionTitle = Strings.tr("Localizable", "desktop_sticky.section_title", fallback: "Desktop Sticky Card")
    internal static let settingsSubtitle = Strings.tr("Localizable", "desktop_sticky.settings_subtitle", fallback: "A native glass card pinned directly on your desktop wallpaper showing today's timeline, tasks, and live focus ring.")
    internal static let settingsEnable = Strings.tr("Localizable", "desktop_sticky.settings_enable", fallback: "Show Desktop Sticky card")
    internal static let settingsStyle = Strings.tr("Localizable", "desktop_sticky.settings_style", fallback: "Visual style")
    internal static let styleLiquidGlass = Strings.tr("Localizable", "desktop_sticky.style_liquid_glass", fallback: "Clear Liquid Glass")
    internal static let styleFrosted = Strings.tr("Localizable", "desktop_sticky.style_frosted", fallback: "Classic Frosted")
    internal static let switchToLiquidGlass = Strings.tr("Localizable", "desktop_sticky.switch_to_liquid_glass", fallback: "Switch to Clear Liquid Glass")
    internal static let switchToFrosted = Strings.tr("Localizable", "desktop_sticky.switch_to_frosted", fallback: "Switch to Classic Frosted")
    internal static let settingsLayer = Strings.tr("Localizable", "desktop_sticky.settings_layer", fallback: "Window layer")
    internal static let settingsSize = Strings.tr("Localizable", "desktop_sticky.settings_size", fallback: "Card layout")
    internal static let settingsDailyGoal = Strings.tr("Localizable", "desktop_sticky.settings_daily_goal", fallback: "Daily focus ring goal")
    internal static let layerDesktop = Strings.tr("Localizable", "desktop_sticky.layer_desktop", fallback: "Pinned to Wallpaper")
    internal static let layerFloating = Strings.tr("Localizable", "desktop_sticky.layer_floating", fallback: "Floating Above Windows")
    internal static let sizeRings = Strings.tr("Localizable", "desktop_sticky.size_rings", fallback: "Horizontal Rings")
    internal static let sizeCompact = Strings.tr("Localizable", "desktop_sticky.size_compact", fallback: "Compact (Focus Ring)")
    internal static let sizeMedium = Strings.tr("Localizable", "desktop_sticky.size_medium", fallback: "Medium (Focus + Timeline)")
    internal static let switchToCompact = Strings.tr("Localizable", "desktop_sticky.switch_to_compact", fallback: "Switch to Compact")
    internal static let switchToMedium = Strings.tr("Localizable", "desktop_sticky.switch_to_medium", fallback: "Switch to Medium")
    internal static let switchToFloating = Strings.tr("Localizable", "desktop_sticky.switch_to_floating", fallback: "Float Above Windows")
    internal static let switchToDesktop = Strings.tr("Localizable", "desktop_sticky.switch_to_desktop", fallback: "Pin to Wallpaper")
    internal static let lockPosition = Strings.tr("Localizable", "desktop_sticky.lock_position", fallback: "Lock card position")
    internal static let todayTimeline = Strings.tr("Localizable", "desktop_sticky.today_timeline", fallback: "Today")
    internal static let emptyTimeline = Strings.tr("Localizable", "desktop_sticky.empty_timeline", fallback: "No plans scheduled for today")
    internal static func goalProgress(_ p1: Any, _ p2: Any) -> String {
      return Strings.tr("Localizable", "desktop_sticky.goal_progress", String(describing: p1), String(describing: p2), fallback: "%1$@ / %2$@ goal")
    }
    internal static let openWorkspace = Strings.tr("Localizable", "desktop_sticky.open_workspace", fallback: "Open Workspace")
    internal static let hide = Strings.tr("Localizable", "desktop_sticky.hide", fallback: "Hide Desktop Sticky")
  }
  internal enum WhatsNew {
    internal static let windowTitle = Strings.tr("Localizable", "whats_new.window_title", fallback: "What's New in Margin")
    internal static let menuTitle = Strings.tr("Localizable", "whats_new.menu_title", fallback: "What's New…")
    internal static let aboutButton = Strings.tr("Localizable", "whats_new.about_button", fallback: "What's New")
    internal static let versionHistoryLabel = Strings.tr("Localizable", "whats_new.version_history", fallback: "Releases")
    internal static let viewOnGitHub = Strings.tr("Localizable", "whats_new.view_on_github", fallback: "View on GitHub ↗")
    internal static let continueButton = Strings.tr("Localizable", "whats_new.continue", fallback: "Continue")
    internal static let showFullNotes = Strings.tr("Localizable", "whats_new.show_full_notes", fallback: "Show technical release notes")
    internal static let hideFullNotes = Strings.tr("Localizable", "whats_new.hide_full_notes", fallback: "Hide technical release notes")
    internal static func updatedHeadline(_ p1: Any) -> String {
      return Strings.tr("Localizable", "whats_new.updated_headline", String(describing: p1), fallback: "Margin has been updated to %@")
    }
    internal static let autoReleaseNotesSubtitle = Strings.tr("Localizable", "whats_new.auto_notes_subtitle", fallback: "Here are the latest changes included in this update.")
    internal static let githubNotesFallbackSubtitle = Strings.tr("Localizable", "whats_new.github_fallback_subtitle", fallback: "Browse recent highlights below or open the full release notes on GitHub.")
    internal static func fallbackCardTitle(_ p1: Any) -> String {
      return Strings.tr("Localizable", "whats_new.fallback_card_title", String(describing: p1), fallback: "Release Notes for %@")
    }
    internal static let fallbackCardSummary = Strings.tr("Localizable", "whats_new.fallback_card_summary", fallback: "Open the GitHub release page to review the complete list of changes in this version.")
    internal static let actionOpenAppearance = Strings.tr("Localizable", "whats_new.action.appearance", fallback: "Appearance")
    internal static let actionConfigure = Strings.tr("Localizable", "whats_new.action.configure", fallback: "Configure")
    internal static let actionOpenWorkspace = Strings.tr("Localizable", "whats_new.action.workspace", fallback: "Open")
    internal static let actionOpenAbout = Strings.tr("Localizable", "whats_new.action.about", fallback: "About")
    internal enum V071 {
      internal static let headline = Strings.tr("Localizable", "whats_new.v0_7_1.headline", fallback: "Built-in Local AI Assistant & Native Schedule Cards")
      internal static let subtitle = Strings.tr("Localizable", "whats_new.v0_7_1.subtitle", fallback: "Chat directly with your logged-in Claude Code, Codex, and Antigravity CLIs inside Margin's Liquid Glass workspace — zero WebView, zero extra login.")
      internal static let aiAssistantTitle = Strings.tr("Localizable", "whats_new.v0_7_1.ai_assistant.title", fallback: "Built-in Local CLI AI Sidebar (⌘⇧A)")
      internal static let aiAssistantSummary = Strings.tr("Localizable", "whats_new.v0_7_1.ai_assistant.summary", fallback: "Open a native AI sidebar right inside Workspace with real-time streaming, collapsible thinking & tool cards, CJK-safe Markdown tables, screenshot paste, /slash commands, and @today/@inbox live context.")
      internal static let cockpitQuotaTitle = Strings.tr("Localizable", "whats_new.v0_7_1.cockpit_quota.title", fallback: "3-Column Model, Effort & Live Quota Cockpit")
      internal static let cockpitQuotaSummary = Strings.tr("Localizable", "whats_new.v0_7_1.cockpit_quota.summary", fallback: "Switch Agents, models, and reasoning effort synchronously with live 5-hour and weekly quota rings, automatic rate-limit wait or fallback switching, and CLI health management in Settings -> Agent.")
      internal static let marginCardsTitle = Strings.tr("Localizable", "whats_new.v0_7_1.margin_cards.title", fallback: "Native Schedule Preview & One-Click Undo Cards")
      internal static let marginCardsSummary = Strings.tr("Localizable", "whats_new.v0_7_1.margin_cards.summary", fallback: "Review AI-proposed time blocks with conflict warnings before applying, undo any write in one click, and jump straight to created tasks or blocks in your calendar.")
      internal static let migrationTitle = Strings.tr("Localizable", "whats_new.v0_7_1.migration.title", fallback: "Safe Non-Sandbox Data Recovery")
      internal static let migrationSummary = Strings.tr("Localizable", "whats_new.v0_7_1.migration.summary", fallback: "Automatically migrates and recovers your legacy sandboxed schedules, focus records, and preferences without overwriting active data or touching originals.")
    }
    internal enum V060 {
      internal static let headline = Strings.tr("Localizable", "whats_new.v0_6_0.headline", fallback: "Liquid Glass Suite, Desktop Sticky & Flow Focus")
      internal static let subtitle = Strings.tr("Localizable", "whats_new.v0_6_0.subtitle", fallback: "A major native visual refresh paired with bidirectional Apple Calendar sync, recurring routines, and desktop rings.")
      internal static let liquidGlassTitle = Strings.tr("Localizable", "whats_new.v0_6_0.liquid_glass.title", fallback: "Native macOS Liquid Glass Suite")
      internal static let liquidGlassSummary = Strings.tr("Localizable", "whats_new.v0_6_0.liquid_glass.summary", fallback: "Switch the Workspace window, Edge Dock Floating Island, and Quick Capture to crystal-clear Liquid Glass with adjustable opacity glaze.")
      internal static let desktopStickyTitle = Strings.tr("Localizable", "whats_new.v0_6_0.desktop_sticky.title", fallback: "Desktop Sticky & 4-Ring Strip")
      internal static let desktopStickySummary = Strings.tr("Localizable", "whats_new.v0_6_0.desktop_sticky.summary", fallback: "Pin a native glass card or Apple-sized 4-ring focus strip directly on your wallpaper to glance at timers, goals, and today's plan.")
      internal static let calendarSyncTitle = Strings.tr("Localizable", "whats_new.v0_6_0.calendar_sync.title", fallback: "Bidirectional Apple Calendar Sync")
      internal static let calendarSyncSummary = Strings.tr("Localizable", "whats_new.v0_6_0.calendar_sync.summary", fallback: "Import events from iCloud and subscribed calendars into Margin, and optionally mirror scheduled time blocks back to Apple Calendar.")
      internal static let flowFocusTitle = Strings.tr("Localizable", "whats_new.v0_6_0.flow_focus.title", fallback: "Flow Focus Engine")
      internal static let flowFocusSummary = Strings.tr("Localizable", "whats_new.v0_6_0.flow_focus.summary", fallback: "Short/long breaks, Overflow flow mode past 00:00, retroactive focus logging, menu bar countdown capsule, and Shortcuts hooks.")
      internal static let recurrenceNlpTitle = Strings.tr("Localizable", "whats_new.v0_6_0.recurrence_nlp.title", fallback: "Recurring Routines & Chinese NLP")
      internal static let recurrenceNlpSummary = Strings.tr("Localizable", "whats_new.v0_6_0.recurrence_nlp.summary", fallback: "Repeat tasks and time blocks daily, weekdays, weekly, or monthly, and capture schedules naturally with Simplified/Traditional Chinese dates.")
    }
    internal enum V050 {
      internal static let headline = Strings.tr("Localizable", "whats_new.v0_5_0.headline", fallback: "Two-Stage Updater, Workspace Guide & Agent CLI")
      internal static let subtitle = Strings.tr("Localizable", "whats_new.v0_5_0.subtitle", fallback: "Smooth in-app updates, a guided first-run flow inside your real workspace, and local automation via marginctl.")
      internal static let updaterTitle = Strings.tr("Localizable", "whats_new.v0_5_0.updater.title", fallback: "Native Update Download Animation")
      internal static let updaterSummary = Strings.tr("Localizable", "whats_new.v0_5_0.updater.summary", fallback: "Track real-time download progress, ETA, and release notes in Settings -> About, with focus-safe restart when ready.")
      internal static let guideTitle = Strings.tr("Localizable", "whats_new.v0_5_0.guide.title", fallback: "Interactive Workspace Guide")
      internal static let guideSummary = Strings.tr("Localizable", "whats_new.v0_5_0.guide.summary", fallback: "Learn capture, time-blocking, Pomodoro focus, and analytics directly inside your live Workspace with zero sample clutter.")
      internal static let agentTitle = Strings.tr("Localizable", "whats_new.v0_5_0.agent.title", fallback: "Local Agent Integration & marginctl")
      internal static let agentSummary = Strings.tr("Localizable", "whats_new.v0_5_0.agent.summary", fallback: "Opt-in loopback JSON-RPC endpoint and bundled marginctl CLI with full undo journal and granular write/delete controls.")
    }
  }
  internal enum AgentChat {
    internal static let panelTitle = Strings.tr("Localizable", "agent_chat.panel_title", fallback: "AI Assistant")
    internal static let newConversation = Strings.tr("Localizable", "agent_chat.new_conversation", fallback: "New Chat")
    internal static let deleteConversation = Strings.tr("Localizable", "agent_chat.delete_conversation", fallback: "Delete Chat")
    internal static let rescanCLIs = Strings.tr("Localizable", "agent_chat.rescan_clis", fallback: "Rescan Local CLIs")
    internal static let closePanel = Strings.tr("Localizable", "agent_chat.close_panel", fallback: "Close AI Assistant")
    internal static let noCLITitle = Strings.tr("Localizable", "agent_chat.no_cli_title", fallback: "No Local AI CLI Detected")
    internal static let noCLISubtitle = Strings.tr("Localizable", "agent_chat.no_cli_subtitle", fallback: "Install and sign in to Claude Code (claude), Codex (codex), or Antigravity (agy) on your Mac to chat directly with your existing subscription.")
    internal static let emptyTitle = Strings.tr("Localizable", "agent_chat.empty_title", fallback: "Margin AI Assistant")
    internal static let emptySubtitle = Strings.tr("Localizable", "agent_chat.empty_subtitle", fallback: "Uses your local logged-in CLI directly. Ask to plan your day, organize tasks, or review focus time.")
    internal static let starterPlanDay = Strings.tr("Localizable", "agent_chat.starter_plan_day", fallback: "Plan my remaining day with a 2-hour deep work block and preview before applying.")
    internal static let starterOrganizeInbox = Strings.tr("Localizable", "agent_chat.starter_organize_inbox", fallback: "Review my inbox tasks and suggest how to prioritize them today.")
    internal static let starterWeeklyFocus = Strings.tr("Localizable", "agent_chat.starter_weekly_focus", fallback: "Summarize my focus time and schedule trends this week.")
    internal static let inputPlaceholder = Strings.tr("Localizable", "agent_chat.input_placeholder", fallback: "Ask AI to plan, organize, or inspect your schedule…")
    internal static let modelDefault = Strings.tr("Localizable", "agent_chat.model_default", fallback: "Default")
    internal static let effortAuto = Strings.tr("Localizable", "agent_chat.effort_auto", fallback: "Auto")
    internal static let effortMinimal = Strings.tr("Localizable", "agent_chat.effort_minimal", fallback: "Minimal")
    internal static let effortLow = Strings.tr("Localizable", "agent_chat.effort_low", fallback: "Low")
    internal static let effortMedium = Strings.tr("Localizable", "agent_chat.effort_medium", fallback: "Medium")
    internal static let effortHigh = Strings.tr("Localizable", "agent_chat.effort_high", fallback: "High")
    internal static let effortXHigh = Strings.tr("Localizable", "agent_chat.effort_xhigh", fallback: "XHigh")
    internal static let effortMax = Strings.tr("Localizable", "agent_chat.effort_max", fallback: "Max")
    internal static let effortUltra = Strings.tr("Localizable", "agent_chat.effort_ultra", fallback: "Ultra")
    internal static let effortPersistent = Strings.tr("Localizable", "agent_chat.effort_persistent", fallback: "Persistent")
    internal static let pickerAgent = Strings.tr("Localizable", "agent_chat.picker_agent", fallback: "Agent")
    internal static let pickerModel = Strings.tr("Localizable", "agent_chat.picker_model", fallback: "Model")
    internal static let pickerEffort = Strings.tr("Localizable", "agent_chat.picker_effort", fallback: "Reasoning")
    internal static let pickerLoadingModels = Strings.tr("Localizable", "agent_chat.picker_loading_models", fallback: "Refreshing models…")
    internal static let pickerNotSignedIn = Strings.tr("Localizable", "agent_chat.picker_not_signed_in", fallback: "Not signed in")
    internal static let pickerQuotaLoading = Strings.tr("Localizable", "agent_chat.picker_quota_loading", fallback: "Checking usage…")
    internal static let pickerQuotaUnavailable = Strings.tr("Localizable", "agent_chat.picker_quota_unavailable", fallback: "Usage unavailable")
    internal static let quotaFiveHour = Strings.tr("Localizable", "agent_chat.quota_five_hour", fallback: "5h")
    internal static let quotaWeekly = Strings.tr("Localizable", "agent_chat.quota_weekly", fallback: "Weekly")
    internal static func quotaRemaining(_ p1: Int) -> String {
      return Strings.tr("Localizable", "agent_chat.quota_remaining", p1, fallback: "%d%% left")
    }
    internal static func quotaResetsAt(_ p1: Any) -> String {
      return Strings.tr("Localizable", "agent_chat.quota_resets_at", String(describing: p1), fallback: "resets %@")
    }
    internal static let quotaRefresh = Strings.tr("Localizable", "agent_chat.quota_refresh", fallback: "Refresh usage")
    internal static let permissionAsk = Strings.tr("Localizable", "agent_chat.permission_ask", fallback: "Ask before act")
    internal static let permissionAuto = Strings.tr("Localizable", "agent_chat.permission_auto", fallback: "Auto-approve")
    internal static let permissionAskHelp = Strings.tr("Localizable", "agent_chat.permission_ask_help", fallback: "Ask for your approval before running commands or modifying data")
    internal static let permissionAutoHelp = Strings.tr("Localizable", "agent_chat.permission_auto_help", fallback: "Run Margin actions automatically without confirmation prompts")
    internal static func queuedCount(_ p1: Int) -> String {
      return Strings.tr("Localizable", "agent_chat.queued_count", p1, fallback: "%d queued")
    }
    internal static let queueCancel = Strings.tr("Localizable", "agent_chat.queue_cancel", fallback: "Remove queued message")
    internal static let queueSendAction = Strings.tr("Localizable", "agent_chat.queue_send_action", fallback: "Queue message")
    internal static let composerHint = Strings.tr("Localizable", "agent_chat.composer_hint", fallback: "Enter to send · Shift+Enter newline · Esc to stop")
    internal static let thinkingHeader = Strings.tr("Localizable", "agent_chat.thinking_header", fallback: "Thought process")
    internal static let planHeader = Strings.tr("Localizable", "agent_chat.plan_header", fallback: "Plan")
    internal static let loadOlderMessages = Strings.tr("Localizable", "agent_chat.load_older_messages", fallback: "Load earlier messages")
    internal static let sendAction = Strings.tr("Localizable", "agent_chat.send_action", fallback: "Send")
    internal static let stopAction = Strings.tr("Localizable", "agent_chat.stop_action", fallback: "Stop")
    internal static let thinking = Strings.tr("Localizable", "agent_chat.thinking", fallback: "Thinking…")
    internal static func startingAgent(_ p1: Any) -> String {
      return Strings.tr("Localizable", "agent_chat.starting_agent", String(describing: p1), fallback: "Starting %@…")
    }
    internal static let retryingNote = Strings.tr("Localizable", "agent_chat.retrying_note", fallback: "Temporary error, retrying…")
    internal static func toolsSummary(_ p1: Int) -> String {
      return Strings.tr("Localizable", "agent_chat.tools_summary", p1, fallback: "Ran %d step(s)")
    }
    internal static let permissionTitle = Strings.tr("Localizable", "agent_chat.permission_title", fallback: "Permission Required")
    internal static let runCommandTitle = Strings.tr("Localizable", "agent_chat.run_command_title", fallback: "Run Command")
    internal static let editFilesTitle = Strings.tr("Localizable", "agent_chat.edit_files_title", fallback: "Edit Files")
    internal static let questionTitle = Strings.tr("Localizable", "agent_chat.question_title", fallback: "Question")
    internal static let planApprovalTitle = Strings.tr("Localizable", "agent_chat.plan_approval_title", fallback: "Approve Plan")
    internal static let allow = Strings.tr("Localizable", "agent_chat.allow", fallback: "Allow")
    internal static let allowAlways = Strings.tr("Localizable", "agent_chat.allow_always", fallback: "Always Allow")
    internal static let approve = Strings.tr("Localizable", "agent_chat.approve", fallback: "Approve")
    internal static let deny = Strings.tr("Localizable", "agent_chat.deny", fallback: "Decline")
    internal static let submitAnswers = Strings.tr("Localizable", "agent_chat.submit_answers", fallback: "Submit")
    internal static let resolvedBadge = Strings.tr("Localizable", "agent_chat.resolved_badge", fallback: "Answered")
    internal static let signInAction = Strings.tr("Localizable", "agent_chat.sign_in_action", fallback: "Sign In")
    internal static func switchAndContinue(_ p1: Any) -> String {
      return Strings.tr("Localizable", "agent_chat.switch_and_continue", String(describing: p1), fallback: "Switch to %@ & Continue")
    }
    internal static let stuckNotice = Strings.tr("Localizable", "agent_chat.stuck_notice", fallback: "No response for 5 minutes.")
    internal static let resetSession = Strings.tr("Localizable", "agent_chat.reset_session", fallback: "Reset Session")
    internal static let stoppedAndReset = Strings.tr("Localizable", "agent_chat.stopped_and_reset", fallback: "Session stopped and reset.")
    internal static func loginBrowserOpened(_ p1: Any) -> String {
      return Strings.tr("Localizable", "agent_chat.login_browser_opened", String(describing: p1), fallback: "Opened %@ login in your browser. Once signed in, send your message again.")
    }
    internal static func loginCommandHint(_ p1: Any) -> String {
      return Strings.tr("Localizable", "agent_chat.login_command_hint", String(describing: p1), fallback: "Please run the official login command for %@ in Terminal, then try again.")
    }
    internal static func pendingSwitchNote(_ p1: Any) -> String {
      return Strings.tr("Localizable", "agent_chat.pending_switch_note", String(describing: p1), fallback: "Will switch to %@ after this turn finishes.")
    }
    internal static let pendingRetuneNote = Strings.tr("Localizable", "agent_chat.pending_retune_note", fallback: "Model change will apply after this turn finishes.")
    internal static func switchedProviderNote(_ p1: Any) -> String {
      return Strings.tr("Localizable", "agent_chat.switched_provider_note", String(describing: p1), fallback: "Switched to %@. Recent context will carry over on your next message.")
    }
    internal static func switchedModelNote(_ p1: Any) -> String {
      return Strings.tr("Localizable", "agent_chat.switched_model_note", String(describing: p1), fallback: "Switched model to %@.")
    }
    internal static func continueAfterSwitchPrompt(_ p1: Any) -> String {
      return Strings.tr("Localizable", "agent_chat.continue_after_switch_prompt", String(describing: p1), fallback: "Switched to %@. Please continue the previous task.")
    }
    internal static let sessionRecoveredNote = Strings.tr("Localizable", "agent_chat.session_recovered_note", fallback: "Previous CLI session expired; continuing in a fresh session with recent context.")
    internal static func cliNotInstalled(_ p1: Any) -> String {
      return Strings.tr("Localizable", "agent_chat.cli_not_installed", String(describing: p1), fallback: "%@ CLI was not found on this Mac.")
    }
    internal static let errorGeneric = Strings.tr("Localizable", "agent_chat.error_generic", fallback: "Something went wrong.")
    internal static let errorRateLimit = Strings.tr("Localizable", "agent_chat.error_rate_limit", fallback: "Usage limit reached.")
    internal static func errorRateLimitReset(_ p1: Any) -> String {
      return Strings.tr("Localizable", "agent_chat.error_rate_limit_reset", String(describing: p1), fallback: "Usage limit reached (resets at %@).")
    }
    internal static let errorAuthRequired = Strings.tr("Localizable", "agent_chat.error_auth_required", fallback: "Sign-in required or session expired.")
    internal static let errorModelUnavailable = Strings.tr("Localizable", "agent_chat.error_model_unavailable", fallback: "Selected model is unavailable.")
    internal static let errorSessionLost = Strings.tr("Localizable", "agent_chat.error_session_lost", fallback: "Previous session could not be resumed.")
    internal static let errorBusy = Strings.tr("Localizable", "agent_chat.error_busy", fallback: "Service is busy, please try again shortly.")
    internal static let errorNetwork = Strings.tr("Localizable", "agent_chat.error_network", fallback: "Network connection failed.")
    internal static let copyAction = Strings.tr("Localizable", "agent_chat.copy_action", fallback: "Copy")
    internal static let copiedAction = Strings.tr("Localizable", "agent_chat.copied_action", fallback: "Copied")
    internal static let copyCode = Strings.tr("Localizable", "agent_chat.copy_code", fallback: "Copy code")
    internal static let regenerateAction = Strings.tr("Localizable", "agent_chat.regenerate_action", fallback: "Regenerate")
    internal static let editResendAction = Strings.tr("Localizable", "agent_chat.edit_resend_action", fallback: "Edit & Resend")
    internal static let scrollToBottom = Strings.tr("Localizable", "agent_chat.scroll_to_bottom", fallback: "Scroll to bottom")
    internal static func thoughtForSeconds(_ p1: Int) -> String {
      return Strings.tr("Localizable", "agent_chat.thought_for_seconds", p1, fallback: "Thought for %ds")
    }
    internal static func runningStepPrefix(_ p1: Any) -> String {
      return Strings.tr("Localizable", "agent_chat.running_step_prefix", String(describing: p1), fallback: "Running %@")
    }
    internal static let gracefulStop = Strings.tr("Localizable", "agent_chat.graceful_stop", fallback: "Stop")
    internal static let otherOptionPlaceholder = Strings.tr("Localizable", "agent_chat.other_option_placeholder", fallback: "Other…")
    internal static let quickReplyYes = Strings.tr("Localizable", "agent_chat.quick_reply_yes", fallback: "Yes, go ahead")
    internal static let quickReplyWait = Strings.tr("Localizable", "agent_chat.quick_reply_wait", fallback: "Hold on")
    internal static let attachFiles = Strings.tr("Localizable", "agent_chat.attach_files", fallback: "Attach image or file")
    internal static let removeAttachment = Strings.tr("Localizable", "agent_chat.remove_attachment", fallback: "Remove attachment")
    internal static let dropFilesHint = Strings.tr("Localizable", "agent_chat.drop_files_hint", fallback: "Drop images or files to attach")
    internal static let attachmentTooLarge = Strings.tr("Localizable", "agent_chat.attachment_too_large", fallback: "Attachment skipped: exceeds 25 MB limit.")
    internal static let slashClearDesc = Strings.tr("Localizable", "agent_chat.slash_clear_desc", fallback: "Clear chat and start a fresh session")
    internal static let slashTodayDesc = Strings.tr("Localizable", "agent_chat.slash_today_desc", fallback: "Review today's schedule and unfinished tasks")
    internal static let slashPlanDesc = Strings.tr("Localizable", "agent_chat.slash_plan_desc", fallback: "Plan remaining hours with preview first")
    internal static let slashInboxDesc = Strings.tr("Localizable", "agent_chat.slash_inbox_desc", fallback: "Organize inbox captures and suggest priorities")
    internal static let slashUndoDesc = Strings.tr("Localizable", "agent_chat.slash_undo_desc", fallback: "Undo the latest Margin AI write operation")
    internal static let contextTriggerHelp = Strings.tr("Localizable", "agent_chat.context_trigger_help", fallback: "Add Margin live context (@)")
    internal static let contextToday = Strings.tr("Localizable", "agent_chat.context_today", fallback: "Today's Schedule")
    internal static let contextInbox = Strings.tr("Localizable", "agent_chat.context_inbox", fallback: "Inbox Tasks")
    internal static let contextFocus = Strings.tr("Localizable", "agent_chat.context_focus", fallback: "Weekly Focus")
    internal static let contextLists = Strings.tr("Localizable", "agent_chat.context_lists", fallback: "Task Lists")
    internal static let skillBadgeRemove = Strings.tr("Localizable", "agent_chat.skill_badge_remove", fallback: "Remove skill")
    internal static let limitModeStop = Strings.tr("Localizable", "agent_chat.limit_mode_stop", fallback: "Stop and wait for me")
    internal static let limitModeWait = Strings.tr("Localizable", "agent_chat.limit_mode_wait", fallback: "Auto-resume after reset")
    internal static let limitModeSwitch = Strings.tr("Localizable", "agent_chat.limit_mode_switch", fallback: "Auto-switch to fallback model")
    internal static func limitWaitingBanner(_ p1: Any) -> String {
      return Strings.tr("Localizable", "agent_chat.limit_waiting_banner", String(describing: p1), fallback: "Rate limit hit — auto-resuming in %@")
    }
    internal static let limitCancelWait = Strings.tr("Localizable", "agent_chat.limit_cancel_wait", fallback: "Cancel wait")
    internal static func limitAutoSwitched(_ p1: Any) -> String {
      return Strings.tr("Localizable", "agent_chat.limit_auto_switched", String(describing: p1), fallback: "Rate limit hit — switched to %@ to continue.")
    }
    internal static let limitAutoResumed = Strings.tr("Localizable", "agent_chat.limit_auto_resumed", fallback: "Quota window reset — resuming previous task.")
    internal static let searchConversations = Strings.tr("Localizable", "agent_chat.search_conversations", fallback: "Search chats…")
    internal static let sectionPinned = Strings.tr("Localizable", "agent_chat.section_pinned", fallback: "Pinned")
    internal static let sectionToday = Strings.tr("Localizable", "agent_chat.section_today", fallback: "Today")
    internal static let sectionThisWeek = Strings.tr("Localizable", "agent_chat.section_this_week", fallback: "This Week")
    internal static let sectionEarlier = Strings.tr("Localizable", "agent_chat.section_earlier", fallback: "Earlier")
    internal static let pinConversation = Strings.tr("Localizable", "agent_chat.pin_conversation", fallback: "Pin")
    internal static let unpinConversation = Strings.tr("Localizable", "agent_chat.unpin_conversation", fallback: "Unpin")
    internal static let renameConversation = Strings.tr("Localizable", "agent_chat.rename_conversation", fallback: "Rename")
    internal static let clearConversation = Strings.tr("Localizable", "agent_chat.clear_conversation", fallback: "Clear Messages")
    internal static let confirmDeleteTitle = Strings.tr("Localizable", "agent_chat.confirm_delete_title", fallback: "Delete this chat?")
    internal static let noMatchingConversations = Strings.tr("Localizable", "agent_chat.no_matching_conversations", fallback: "No matching chats")
    internal static let cardPlanPreview = Strings.tr("Localizable", "agent_chat.card_plan_preview", fallback: "Schedule Plan Preview")
    internal static let cardPlanApplied = Strings.tr("Localizable", "agent_chat.card_plan_applied", fallback: "Applied to Margin")
    internal static let cardWriteApplied = Strings.tr("Localizable", "agent_chat.card_write_applied", fallback: "Margin Updated")
    internal static let cardUndone = Strings.tr("Localizable", "agent_chat.card_undone", fallback: "Undone")
    internal static let cardConfirmApply = Strings.tr("Localizable", "agent_chat.card_confirm_apply", fallback: "Apply Plan")
    internal static let cardCancelPlan = Strings.tr("Localizable", "agent_chat.card_cancel_plan", fallback: "Dismiss")
    internal static let cardUndoOperation = Strings.tr("Localizable", "agent_chat.card_undo_operation", fallback: "Undo")
    internal static func cardConflictsWarning(_ p1: Int) -> String {
      return Strings.tr("Localizable", "agent_chat.card_conflicts_warning", p1, fallback: "%d conflict(s) detected")
    }
    internal static let cardRevealInWorkspace = Strings.tr("Localizable", "agent_chat.card_reveal_in_workspace", fallback: "Show in Margin")
    internal static let settingsBuiltinSection = Strings.tr("Localizable", "agent_chat.settings_builtin_section", fallback: "Built-in AI Assistant")
    internal static let settingsCLIStatus = Strings.tr("Localizable", "agent_chat.settings_cli_status", fallback: "Local CLI Agents")
    internal static let settingsCLIReady = Strings.tr("Localizable", "agent_chat.settings_cli_ready", fallback: "Ready")
    internal static let settingsCLINotInstalled = Strings.tr("Localizable", "agent_chat.settings_cli_not_installed", fallback: "Not installed")
    internal static let settingsPermissionPolicy = Strings.tr("Localizable", "agent_chat.settings_permission_policy", fallback: "Default permission")
    internal static let settingsLimitPolicy = Strings.tr("Localizable", "agent_chat.settings_limit_policy", fallback: "When usage limit hits")
    internal static let settingsFallbacksLabel = Strings.tr("Localizable", "agent_chat.settings_fallbacks_label", fallback: "Fallback order")
  }
}
