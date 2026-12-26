//
//  LocalStoragePrefs.swift
//  Calendr
//
//  Created by Paker on 30/09/22.
//

import Foundation

enum Prefs {
    // Menu Bar
    static let launchAgentEnabled = "launch_agent_enabled"
    static let disabledCalendars = "disabled_calendars"
    static let silencedCalendars = "silenced_calendars"
    static let holidayCalendars = "holiday_calendars"
    static let statusItemIconEnabled = "status_item_icon_enabled"
    static let statusItemIconStyle = "status_item_icon_style"
    static let statusItemDateEnabled = "status_item_date_enabled"
    static let statusItemDateStyle = "status_item_date_style"
    static let statusItemDateFormat = "status_item_date_format"
    static let statusItemLunarDateEnabled = "status_item_lunar_date_enabled"
    static let statusItemBackgroundStyle = "status_item_background_style"
    static let legacyStatusItemBackgroundEnabled = "status_item_background_enabled"
    static let statusItemTextScaling = "status_item_text_scaling"
    static let statusItemOpenOnHover = "status_item_open_on_hover"
    static let dockVisibilityMode = "dock_visibility_mode"

    // Next Event
    static let showEventStatusItem = "show_event_status_item"
    static let showEventStatusItemTitle = "show_event_status_item_title"
    static let hiddenEventStatusItemTitleCalendars = "hidden_event_status_item_title_calendars"
    static let eventStatusItemIgnoreMaybe = "event_status_item_ignore_pending"
    static let eventStatusItemCheckRange = "event_status_item_check_range"
    static let eventStatusItemFlashing = "event_status_item_flashing"
    static let eventStatusItemSound = "event_status_item_sound"
    static let eventStatusItemAttentionStartAt5min = "event_status_item_attention_start_at_5min"
    static let eventStatusItemLength = "event_status_item_length"
    static let eventStatusItemDetectNotch = "event_status_item_detect_notch"
    static let eventStatusItemNotchLength = "event_status_item_notch_length"
    static let eventStatusItemTextScaling = "event_status_item_text_scaling"

    static let showFullScreenEvent = "event_status_item_full_screen"
    static let fullScreenEventAlertRange = "event_status_item_full_screen_range"
    static let fullScreenEventTransparencyLevel = "full_screen_event_transparency_level"

    // Calendar
    static let calendarScaling = "calendar_scaling"
    static let firstWeekday = "first_weekday"
    static let highlightedWeekdays = "highlighted_weekdays"
    static let weekCount = "week_count"
    static let showMonthOutline = "show_month_outline"
    static let showWeekNumbers = "show_week_numbers"
    static let showDeclinedEvents = "show_declined_events"
    static let preserveSelectedDate = "preserve_selected_date"
    static let dateHoverOption = "date_hover_option"
    static let calendarTextScaling = "calendar_text_scaling"
    static let eventDotsStyle = "event_dots_style"
    static let showChineseLunarCalendar = "show_chinese_lunar_calendar"

    // Edge Dock
    static let edgeDockEnabled = "edge_dock_enabled"
    static let edgeDockMode = "edge_dock_mode"
    static let edgeDockSide = "edge_dock_side"
    static let edgeDockSize = "edge_dock_size"
    static let edgeDockShowLunar = "edge_dock_show_lunar"
    static let edgeDockShowUndatedReminders = "edge_dock_show_undated_reminders"
    static let edgeDockEnabledModules = "edge_dock_enabled_modules"
    static let edgeDockStyle = "edge_dock_style"
    static let edgeDockGlassBlur = "edge_dock_glass_blur"
    static let edgeDockGlassOpacity = "edge_dock_glass_opacity"

    // Event Details
    static let showMap = "show_map"
    static let showMapBlacklistRegex = "show_map_blacklist_regex"
    static let showMapBlacklistItems = "show_map_blacklist_items"

    // Events
    static let showPastEvents = "show_past_events"
    static let showOverdueReminders = "show_overdue_reminders"
    static let showAllDayEvents = "show_all_day_events"
    static let showAllDayDetails = "show_all_day_details"
    static let showRecurrenceIndicator = "show_recurrence_indicator"
    static let forceLocalTimeZone = "force_local_time_zone"
    static let showEventListSummary = "show_event_list_summary"
    static let futureEventsDays = "future_events_days"
    static let naturalLanguageEventInputEnabled = "natural_language_event_input_enabled"
    static let naturalLanguageEventInputLanguage = "natural_language_event_input_language"

    // Appearance
    static let appearanceMode = "appearance_mode"
    static let workspaceAppearance = "workspace_appearance"
    static let workspaceGlassBlur = "workspace_glass_blur"
    static let workspaceGlassOpacity = "workspace_glass_opacity"
    static let transparencyLevel = "transparency_level"
    static let textScaling = "text_scaling"

    // Misc
    static let lastCheckedVersion = "last_checked_version"
    static let skippedUpdateVersion = "skipped_update_version"
    static let releaseETag = "update_release_etag"
    static let cachedReleaseData = "update_cached_release_data"
    static let updatedVersion = "updated_version"
    static let lastSeenWhatsNewVersion = "last_seen_whats_new_version"
    static let defaultBrowserPerCalendar = "default_browser_per_calendar"
    static let autoCheckForUpdates = "auto_check_for_updates"

    // Agent Integration
    static let agentIntegrationEnabled = "agent_integration_enabled"
    static let agentIntegrationAccessMode = "agent_integration_access_mode"
    static let agentIntegrationAllowDelete = "agent_integration_allow_delete"
    static let agentIntegrationPort = "agent_integration_port"

    // Calendar Mirror & Import (Apple Calendar / iCloud)
    static let calendarMirrorEnabled = "calendar_mirror_enabled"
    static let calendarMirrorTargetId = "calendar_mirror_target_id"
    static let calendarMirrorIncludeEvents = "calendar_mirror_include_events"
    static let calendarMirrorEventMap = "calendar_mirror_event_map"
    static let calendarImportEnabled = "calendar_import_enabled"
    static let calendarImportSourceIds = "calendar_import_source_ids"

    // Focus Engine
    static let pomodoroShortBreakMinutes = "pomodoro_short_break_minutes"
    static let pomodoroLongBreakMinutes = "pomodoro_long_break_minutes"
    static let pomodoroLongBreakInterval = "pomodoro_long_break_interval"
    static let pomodoroAutoStartBreak = "pomodoro_auto_start_break"
    static let pomodoroOverflowEnabled = "pomodoro_overflow_enabled"
    static let pomodoroShowMenuBarCapsule = "pomodoro_show_menu_bar_capsule"
    static let pomodoroStartShortcut = "pomodoro_start_shortcut"
    static let pomodoroEndShortcut = "pomodoro_end_shortcut"

    // Desktop Sticky Widget
    static let desktopStickyEnabled = "desktop_sticky_enabled"
    static let desktopStickyStyle = "desktop_sticky_style"
    static let desktopStickyLayerMode = "desktop_sticky_layer_mode"
    static let desktopStickySize = "desktop_sticky_size"
    static let desktopStickyLocked = "desktop_sticky_locked"
    static let desktopStickyOpacity = "desktop_sticky_opacity"
    static let desktopStickyDailyGoalMinutes = "desktop_sticky_daily_goal_minutes"
    static let desktopStickyOriginX = "desktop_sticky_origin_x"
    static let desktopStickyOriginY = "desktop_sticky_origin_y"

    // Security Scope Bookmarks
    static let installationBookmark = "installation_bookmark"

    // System
    static let statusItemPreferredPosition = "NSStatusItem Preferred Position"
}

func registerDefaultPrefs(
    in localStorage: LocalStorageProvider,
    calendar: Calendar = .current,
    preferredLocalizations: [String] = Localizations.preferredLocalizations
) {
    let eventTitleParserLanguage = EventTitleParserLanguage(preferredLocalizations: preferredLocalizations)

    migrateStatusItemBackgroundStyle(in: localStorage)
    migrateEdgeDockPrefs(in: localStorage)

    localStorage.register(defaults: [
        // Menu Bar
        Prefs.launchAgentEnabled: false,
        Prefs.statusItemIconEnabled: true,
        Prefs.statusItemIconStyle: StatusItemIconStyle.calendar.rawValue,
        Prefs.statusItemDateEnabled: true,
        Prefs.statusItemDateStyle: StatusItemDateStyle.short.rawValue,
        Prefs.statusItemDateFormat: AppConstants.defaultCustomDateFormat,
        Prefs.statusItemLunarDateEnabled: ChineseCalendarSupport.isSupported(preferredLocalizations),
        Prefs.statusItemBackgroundStyle: StatusItemBackgroundStyle.transparent.rawValue,
        Prefs.statusItemTextScaling: 1.2,
        Prefs.statusItemOpenOnHover: false,
        Prefs.dockVisibilityMode: DockVisibilityMode.automatic.rawValue,

        // Next Event
        Prefs.showEventStatusItem: false,
        Prefs.showEventStatusItemTitle: true,
        Prefs.hiddenEventStatusItemTitleCalendars: [],
        Prefs.eventStatusItemIgnoreMaybe: false,
        Prefs.eventStatusItemCheckRange: 6,
        Prefs.eventStatusItemFlashing: false,
        Prefs.eventStatusItemSound: false,
        Prefs.eventStatusItemAttentionStartAt5min: true,
        Prefs.showFullScreenEvent: false,
        Prefs.fullScreenEventAlertRange: 0,
        Prefs.fullScreenEventTransparencyLevel: 2,
        Prefs.eventStatusItemTextScaling: 1.2,
        Prefs.eventStatusItemLength: 18,
        Prefs.eventStatusItemDetectNotch: false,
        Prefs.eventStatusItemNotchLength: 6,

        // Calendar
        Prefs.calendarScaling: 1,
        Prefs.firstWeekday: calendar.firstWeekday,
        Prefs.highlightedWeekdays: [0, 6],
        Prefs.weekCount: 6,
        Prefs.showMonthOutline: true,
        Prefs.showWeekNumbers: false,
        Prefs.showDeclinedEvents: false,
        Prefs.preserveSelectedDate: false,
        Prefs.dateHoverOption: false,
        Prefs.eventDotsStyle: EventDotsStyle.multiple.rawValue,
        Prefs.calendarTextScaling: 1,
        Prefs.showChineseLunarCalendar: ChineseCalendarSupport.isSupported(preferredLocalizations),
        Prefs.holidayCalendars: [],

        // Edge Dock
        Prefs.edgeDockEnabled: true,
        Prefs.edgeDockMode: EdgeDockMode.autoHide.rawValue,
        Prefs.edgeDockSide: EdgeDockSide.right.rawValue,
        Prefs.edgeDockSize: EdgeDockSize.medium.rawValue,
        Prefs.edgeDockShowLunar: ChineseCalendarSupport.isSupported(preferredLocalizations),
        Prefs.edgeDockShowUndatedReminders: false,
        Prefs.edgeDockEnabledModules: EdgeDockModuleKind.activeDockCases.map(\.rawValue),
        Prefs.edgeDockStyle: EdgeDockStyle.liquidGlass.rawValue,
        Prefs.edgeDockGlassBlur: 100,
        Prefs.edgeDockGlassOpacity: 78,

        // Event Details
        Prefs.showMap: true,
        Prefs.showMapBlacklistItems: [
            "Microsoft Teams",
            "Google Meet",
            "Discord",
            "Slack",
            "Zoom",
        ],

        // Events
        Prefs.showPastEvents: true,
        Prefs.showOverdueReminders: true,
        Prefs.showAllDayEvents: true,
        Prefs.showAllDayDetails: true,
        Prefs.showRecurrenceIndicator: true,
        Prefs.forceLocalTimeZone: false,
        Prefs.showEventListSummary: true,
        Prefs.futureEventsDays: 0,
        Prefs.naturalLanguageEventInputEnabled: eventTitleParserLanguage != .universal,
        Prefs.naturalLanguageEventInputLanguage: eventTitleParserLanguage.rawValue,

        // Appearance
        Prefs.appearanceMode: 0,
        Prefs.workspaceAppearance: WorkspaceAppearance.glass.rawValue,
        Prefs.workspaceGlassBlur: 80,
        Prefs.workspaceGlassOpacity: 35,
        Prefs.transparencyLevel: 2,
        Prefs.textScaling: 1,

        // Agent Integration (default OFF, read-only, delete disallowed)
        Prefs.agentIntegrationEnabled: false,
        Prefs.agentIntegrationAccessMode: "readOnly",
        Prefs.agentIntegrationAllowDelete: false,
        Prefs.agentIntegrationPort: AgentIntegrationPolicy.defaultPortForBuild,

        // Calendar Import (default OFF)
        Prefs.calendarImportEnabled: false,
        Prefs.calendarImportSourceIds: [],

        // Focus Engine
        Prefs.pomodoroShortBreakMinutes: 5,
        Prefs.pomodoroLongBreakMinutes: 15,
        Prefs.pomodoroLongBreakInterval: 4,
        Prefs.pomodoroAutoStartBreak: false,
        Prefs.pomodoroOverflowEnabled: false,
        Prefs.pomodoroShowMenuBarCapsule: true,
        Prefs.pomodoroStartShortcut: "",
        Prefs.pomodoroEndShortcut: "",

        // Desktop Sticky Widget
        Prefs.desktopStickyEnabled: false,
        Prefs.desktopStickyStyle: DesktopStickyStyle.liquidGlass.rawValue,
        Prefs.desktopStickyLayerMode: DesktopStickyLayerMode.desktop.rawValue,
        Prefs.desktopStickySize: DesktopStickySize.medium.rawValue,
        Prefs.desktopStickyLocked: false,
        Prefs.desktopStickyOpacity: 84,
        Prefs.desktopStickyDailyGoalMinutes: 120,

        // Misc
        Prefs.defaultBrowserPerCalendar: [:],
        Prefs.autoCheckForUpdates: false
    ])
}

private func migrateEdgeDockPrefs(in localStorage: LocalStorageProvider) {
    if let modules = localStorage.stringArray(forKey: Prefs.edgeDockEnabledModules) {
        let legacyModules: Set<String> = ["inbox", "quickAdd"]
        if modules.contains(where: legacyModules.contains) {
            var seen: Set<String> = []
            var migrated = modules.map { legacyModules.contains($0) ? "tasks" : $0 }
                .filter { seen.insert($0).inserted }
            if modules == ["date", "tasks", "events", "inbox", "quickAdd"] {
                migrated.append("pomodoro")
            }
            localStorage.set(migrated, forKey: Prefs.edgeDockEnabledModules)
        }
    }

    let key = EdgeDockPlacementStore.storageKey
    guard var placement = localStorage.dictionary(forKey: key) else { return }
    let migratedKeys = ["mode": Prefs.edgeDockMode, "side": Prefs.edgeDockSide, "size": Prefs.edgeDockSize]

    var didMigrate = false
    for (legacyKey, currentKey) in migratedKeys {
        guard let value = placement.removeValue(forKey: legacyKey) else { continue }
        if localStorage.object(forKey: currentKey) == nil, let rawValue = value as? String {
            localStorage.set(rawValue, forKey: currentKey)
        }
        didMigrate = true
    }
    if didMigrate {
        localStorage.set(placement, forKey: key)
    }
}

private func migrateStatusItemBackgroundStyle(in localStorage: LocalStorageProvider) {

    guard localStorage.bool(forKey: Prefs.legacyStatusItemBackgroundEnabled) else { return }

    localStorage.statusItemBackgroundStyle = StatusItemBackgroundStyle.opaque.rawValue
    localStorage.removeObject(forKey: Prefs.legacyStatusItemBackgroundEnabled)
}

extension LocalStorageProvider {

    // Menu Bar

    @objc dynamic var launchAgentEnabled: Bool {
        get { bool(forKey: Prefs.launchAgentEnabled) }
        set { set(newValue, forKey: Prefs.launchAgentEnabled) }
    }

    @objc dynamic var disabledCalendars: [String] {
        get { stringArray(forKey: Prefs.disabledCalendars) ?? [] }
        set { set(newValue, forKey: Prefs.disabledCalendars) }
    }

    @objc dynamic var silencedCalendars: [String] {
        get { stringArray(forKey: Prefs.silencedCalendars) ?? [] }
        set { set(newValue, forKey: Prefs.silencedCalendars) }
    }

    @objc dynamic var holidayCalendars: [String] {
        get { stringArray(forKey: Prefs.holidayCalendars) ?? [] }
        set { set(newValue, forKey: Prefs.holidayCalendars) }
    }

    @objc dynamic var statusItemIconEnabled: Bool {
        get { bool(forKey: Prefs.statusItemIconEnabled) }
        set { set(newValue, forKey: Prefs.statusItemIconEnabled) }
    }

    @objc dynamic var statusItemIconStyle: String {
        get { string(forKey: Prefs.statusItemIconStyle) ?? "" }
        set { set(newValue, forKey: Prefs.statusItemIconStyle) }
    }

    @objc dynamic var statusItemDateEnabled: Bool {
        get { bool(forKey: Prefs.statusItemDateEnabled) }
        set { set(newValue, forKey: Prefs.statusItemDateEnabled) }
    }

    @objc dynamic var statusItemDateStyle: UInt {
        get { UInt(integer(forKey: Prefs.statusItemDateStyle)) }
        set { set(newValue, forKey: Prefs.statusItemDateStyle) }
    }

    @objc dynamic var statusItemDateFormat: String {
        get { string(forKey: Prefs.statusItemDateFormat) ?? "" }
        set { set(newValue, forKey: Prefs.statusItemDateFormat) }
    }

    @objc dynamic var statusItemLunarDateEnabled: Bool {
        get { bool(forKey: Prefs.statusItemLunarDateEnabled) }
        set { set(newValue, forKey: Prefs.statusItemLunarDateEnabled) }
    }

    @objc dynamic var statusItemBackgroundStyle: String {
        get { string(forKey: Prefs.statusItemBackgroundStyle) ?? "" }
        set { set(newValue, forKey: Prefs.statusItemBackgroundStyle) }
    }

    @objc dynamic var statusItemTextScaling: Double {
        get { double(forKey: Prefs.statusItemTextScaling) }
        set { set(newValue, forKey: Prefs.statusItemTextScaling) }
    }

    @objc dynamic var statusItemOpenOnHover: Bool {
        get { bool(forKey: Prefs.statusItemOpenOnHover) }
        set { set(newValue, forKey: Prefs.statusItemOpenOnHover) }
    }

    @objc dynamic var dockVisibilityMode: String {
        get { string(forKey: Prefs.dockVisibilityMode) ?? "" }
        set { set(newValue, forKey: Prefs.dockVisibilityMode) }
    }

    // Next Event

    @objc dynamic var showEventStatusItem: Bool {
        get { bool(forKey: Prefs.showEventStatusItem) }
        set { set(newValue, forKey: Prefs.showEventStatusItem) }
    }

    @objc dynamic var showEventStatusItemTitle: Bool {
        get { bool(forKey: Prefs.showEventStatusItemTitle) }
        set { set(newValue, forKey: Prefs.showEventStatusItemTitle) }
    }

    @objc dynamic var hiddenEventStatusItemTitleCalendars: [String] {
        get { stringArray(forKey: Prefs.hiddenEventStatusItemTitleCalendars) ?? [] }
        set { set(newValue, forKey: Prefs.hiddenEventStatusItemTitleCalendars) }
    }

    @objc dynamic var eventStatusItemIgnoreMaybe: Bool {
        get { bool(forKey: Prefs.eventStatusItemIgnoreMaybe) }
        set { set(newValue, forKey: Prefs.eventStatusItemIgnoreMaybe) }
    }

    @objc dynamic var eventStatusItemCheckRange: Int {
        get { integer(forKey: Prefs.eventStatusItemCheckRange) }
        set { set(newValue, forKey: Prefs.eventStatusItemCheckRange) }
    }

    @objc dynamic var eventStatusItemFlashing: Bool {
        get { bool(forKey: Prefs.eventStatusItemFlashing) }
        set { set(newValue, forKey: Prefs.eventStatusItemFlashing) }
    }

    @objc dynamic var eventStatusItemSound: Bool {
        get { bool(forKey: Prefs.eventStatusItemSound) }
        set { set(newValue, forKey: Prefs.eventStatusItemSound) }
    }

    @objc dynamic var eventStatusItemAttentionStartAt5min: Bool {
        get { bool(forKey: Prefs.eventStatusItemAttentionStartAt5min) }
        set { set(newValue, forKey: Prefs.eventStatusItemAttentionStartAt5min) }
    }

    @objc dynamic var showFullScreenEvent: Bool {
        get { bool(forKey: Prefs.showFullScreenEvent) }
        set { set(newValue, forKey: Prefs.showFullScreenEvent) }
    }

    @objc dynamic var fullScreenEventAlertRange: Int {
        get { integer(forKey: Prefs.fullScreenEventAlertRange) }
        set { set(newValue, forKey: Prefs.fullScreenEventAlertRange) }
    }

    @objc dynamic var fullScreenEventTransparencyLevel: Int {
        get { integer(forKey: Prefs.fullScreenEventTransparencyLevel) }
        set { set(newValue, forKey: Prefs.fullScreenEventTransparencyLevel) }
    }

    @objc dynamic var eventStatusItemTextScaling: Double {
        get { double(forKey: Prefs.eventStatusItemTextScaling) }
        set { set(newValue, forKey: Prefs.eventStatusItemTextScaling) }
    }

    @objc dynamic var eventStatusItemLength: Int {
        get { integer(forKey: Prefs.eventStatusItemLength) }
        set { set(newValue, forKey: Prefs.eventStatusItemLength) }
    }

    @objc dynamic var eventStatusItemDetectNotch: Bool {
        get { bool(forKey: Prefs.eventStatusItemDetectNotch) }
        set { set(newValue, forKey: Prefs.eventStatusItemDetectNotch) }
    }

    @objc dynamic var eventStatusItemNotchLength: Int {
        get { integer(forKey: Prefs.eventStatusItemNotchLength) }
        set { set(newValue, forKey: Prefs.eventStatusItemNotchLength) }
    }

    // Calendar

    @objc dynamic var calendarScaling: Double {
        get { double(forKey: Prefs.calendarScaling) }
        set { set(newValue, forKey: Prefs.calendarScaling) }
    }

    @objc dynamic var firstWeekday: Int {
        get { integer(forKey: Prefs.firstWeekday) }
        set { set(newValue, forKey: Prefs.firstWeekday) }
    }

    @objc dynamic var highlightedWeekdays: [Int] {
        get { array(forKey: Prefs.highlightedWeekdays) as? [Int] ?? []  }
        set { set(newValue, forKey: Prefs.highlightedWeekdays) }
    }

    @objc dynamic var weekCount: Int {
        get { integer(forKey: Prefs.weekCount) }
        set { set(newValue, forKey: Prefs.weekCount) }
    }

    @objc dynamic var showMonthOutline: Bool {
        get { bool(forKey: Prefs.showMonthOutline) }
        set { set(newValue, forKey: Prefs.showMonthOutline) }
    }

    @objc dynamic var showWeekNumbers: Bool {
        get { bool(forKey: Prefs.showWeekNumbers) }
        set { set(newValue, forKey: Prefs.showWeekNumbers) }
    }

    @objc dynamic var showDeclinedEvents: Bool {
        get { bool(forKey: Prefs.showDeclinedEvents) }
        set { set(newValue, forKey: Prefs.showDeclinedEvents) }
    }

    @objc dynamic var preserveSelectedDate: Bool {
        get { bool(forKey: Prefs.preserveSelectedDate) }
        set { set(newValue, forKey: Prefs.preserveSelectedDate) }
    }

    @objc dynamic var dateHoverOption: Bool {
        get { bool(forKey: Prefs.dateHoverOption) }
        set { set(newValue, forKey: Prefs.dateHoverOption) }
    }

    @objc dynamic var eventDotsStyle: String {
        get { string(forKey: Prefs.eventDotsStyle) ?? "" }
        set { set(newValue, forKey: Prefs.eventDotsStyle) }
    }

    @objc dynamic var calendarTextScaling: Double {
        get { double(forKey: Prefs.calendarTextScaling) }
        set { set(newValue, forKey: Prefs.calendarTextScaling) }
    }

    @objc dynamic var showLunarCalendar: Bool {
        get { bool(forKey: Prefs.showChineseLunarCalendar) }
        set { set(newValue, forKey: Prefs.showChineseLunarCalendar) }
    }

    // Edge Dock

    @objc dynamic var edgeDockEnabled: Bool {
        get { bool(forKey: Prefs.edgeDockEnabled) }
        set { set(newValue, forKey: Prefs.edgeDockEnabled) }
    }

    @objc dynamic var edgeDockMode: String {
        get { string(forKey: Prefs.edgeDockMode) ?? EdgeDockMode.autoHide.rawValue }
        set { set(newValue, forKey: Prefs.edgeDockMode) }
    }

    @objc dynamic var edgeDockSide: String {
        get { string(forKey: Prefs.edgeDockSide) ?? EdgeDockSide.right.rawValue }
        set { set(newValue, forKey: Prefs.edgeDockSide) }
    }

    @objc dynamic var edgeDockSize: String {
        get { string(forKey: Prefs.edgeDockSize) ?? EdgeDockSize.medium.rawValue }
        set { set(newValue, forKey: Prefs.edgeDockSize) }
    }

    @objc dynamic var edgeDockShowLunar: Bool {
        get { bool(forKey: Prefs.edgeDockShowLunar) }
        set { set(newValue, forKey: Prefs.edgeDockShowLunar) }
    }

    @objc dynamic var edgeDockShowUndatedReminders: Bool {
        get { bool(forKey: Prefs.edgeDockShowUndatedReminders) }
        set { set(newValue, forKey: Prefs.edgeDockShowUndatedReminders) }
    }

    @objc dynamic var edgeDockEnabledModules: [String] {
        get { stringArray(forKey: Prefs.edgeDockEnabledModules) ?? [] }
        set { set(newValue, forKey: Prefs.edgeDockEnabledModules) }
    }

    @objc dynamic var edgeDockStyle: String {
        get { string(forKey: Prefs.edgeDockStyle) ?? EdgeDockStyle.liquidGlass.rawValue }
        set { set(newValue, forKey: Prefs.edgeDockStyle) }
    }

    @objc dynamic var edgeDockGlassBlur: Int {
        get { integer(forKey: Prefs.edgeDockGlassBlur) }
        set { set(newValue, forKey: Prefs.edgeDockGlassBlur) }
    }

    @objc dynamic var edgeDockGlassOpacity: Int {
        get { integer(forKey: Prefs.edgeDockGlassOpacity) }
        set { set(newValue, forKey: Prefs.edgeDockGlassOpacity) }
    }

    // Event Details

    @objc dynamic var showMap: Bool {
        get { bool(forKey: Prefs.showMap) }
        set { set(newValue, forKey: Prefs.showMap) }
    }

    @objc dynamic var showMapBlacklistRegex: String? {
        get { string(forKey: Prefs.showMapBlacklistRegex) }
        set { set(newValue, forKey: Prefs.showMapBlacklistRegex) }
    }

    @objc dynamic var showMapBlacklistItems: [String] {
        get { stringArray(forKey: Prefs.showMapBlacklistItems) ?? [] }
        set { set(newValue, forKey: Prefs.showMapBlacklistItems) }
    }

    // Events

    @objc dynamic var showPastEvents: Bool {
        get { bool(forKey: Prefs.showPastEvents) }
        set { set(newValue, forKey: Prefs.showPastEvents) }
    }

    @objc dynamic var showOverdueReminders: Bool {
        get { bool(forKey: Prefs.showOverdueReminders) }
        set { set(newValue, forKey: Prefs.showOverdueReminders) }
    }

    @objc dynamic var showAllDayEvents: Bool {
        get { bool(forKey: Prefs.showAllDayEvents) }
        set { set(newValue, forKey: Prefs.showAllDayEvents) }
    }

    @objc dynamic var showAllDayDetails: Bool {
        get { bool(forKey: Prefs.showAllDayDetails) }
        set { set(newValue, forKey: Prefs.showAllDayDetails) }
    }

    @objc dynamic var showRecurrenceIndicator: Bool {
        get { bool(forKey: Prefs.showRecurrenceIndicator) }
        set { set(newValue, forKey: Prefs.showRecurrenceIndicator) }
    }

    @objc dynamic var forceLocalTimeZone: Bool {
        get { bool(forKey: Prefs.forceLocalTimeZone) }
        set { set(newValue, forKey: Prefs.forceLocalTimeZone) }
    }

    @objc dynamic var showEventListSummary: Bool {
        get { bool(forKey: Prefs.showEventListSummary) }
        set { set(newValue, forKey: Prefs.showEventListSummary) }
    }

    @objc dynamic var futureEventsDays: Int {
        get { integer(forKey: Prefs.futureEventsDays) }
        set { set(newValue, forKey: Prefs.futureEventsDays) }
    }

    @objc dynamic var naturalLanguageEventInputEnabled: Bool {
        get { bool(forKey: Prefs.naturalLanguageEventInputEnabled) }
        set { set(newValue, forKey: Prefs.naturalLanguageEventInputEnabled) }
    }

    @objc dynamic var naturalLanguageEventInputLanguage: String {
        get { string(forKey: Prefs.naturalLanguageEventInputLanguage) ?? "" }
        set { set(newValue, forKey: Prefs.naturalLanguageEventInputLanguage) }
    }

    // Appearance

    @objc dynamic var appearanceMode: Int {
        get { integer(forKey: Prefs.appearanceMode) }
        set { set(newValue, forKey: Prefs.appearanceMode) }
    }

    @objc dynamic var workspaceAppearance: Int {
        get { integer(forKey: Prefs.workspaceAppearance) }
        set { set(newValue, forKey: Prefs.workspaceAppearance) }
    }

    @objc dynamic var workspaceGlassBlur: Int {
        get { integer(forKey: Prefs.workspaceGlassBlur) }
        set { set(newValue, forKey: Prefs.workspaceGlassBlur) }
    }

    @objc dynamic var workspaceGlassOpacity: Int {
        get { integer(forKey: Prefs.workspaceGlassOpacity) }
        set { set(newValue, forKey: Prefs.workspaceGlassOpacity) }
    }

    @objc dynamic var transparencyLevel: Int {
        get { integer(forKey: Prefs.transparencyLevel) }
        set { set(newValue, forKey: Prefs.transparencyLevel) }
    }

    @objc dynamic var textScaling: Double {
        get { double(forKey: Prefs.textScaling) }
        set { set(newValue, forKey: Prefs.textScaling) }
    }

    // Misc

    @objc dynamic var lastCheckedVersion: String? {
        get { string(forKey: Prefs.lastCheckedVersion) }
        set { set(newValue, forKey: Prefs.lastCheckedVersion) }
    }

    @objc dynamic var skippedUpdateVersion: String? {
        get { string(forKey: Prefs.skippedUpdateVersion) }
        set { set(newValue, forKey: Prefs.skippedUpdateVersion) }
    }

    @objc dynamic var releaseETag: String? {
        get { string(forKey: Prefs.releaseETag) }
        set { set(newValue, forKey: Prefs.releaseETag) }
    }

    @objc dynamic var cachedReleaseData: Data? {
        get { data(forKey: Prefs.cachedReleaseData) }
        set { set(newValue, forKey: Prefs.cachedReleaseData) }
    }

    @objc dynamic var updatedVersion: String? {
        get { string(forKey: Prefs.updatedVersion) }
        set { set(newValue, forKey: Prefs.updatedVersion) }
    }

    @objc dynamic var lastSeenWhatsNewVersion: String? {
        get { string(forKey: Prefs.lastSeenWhatsNewVersion) }
        set { set(newValue, forKey: Prefs.lastSeenWhatsNewVersion) }
    }

    @objc dynamic var defaultBrowserPerCalendar: [String: String] {
        get { dictionary(forKey: Prefs.defaultBrowserPerCalendar) as? [String: String] ?? [:] }
        set { set(newValue, forKey: Prefs.defaultBrowserPerCalendar) }
    }

    @objc dynamic var autoCheckForUpdates: Bool {
        get { bool(forKey: Prefs.autoCheckForUpdates) }
        set { set(newValue, forKey: Prefs.autoCheckForUpdates) }
    }

    // Agent Integration

    @objc dynamic var agentIntegrationEnabled: Bool {
        get { bool(forKey: Prefs.agentIntegrationEnabled) }
        set { set(newValue, forKey: Prefs.agentIntegrationEnabled) }
    }

    @objc dynamic var agentIntegrationAccessMode: String {
        get { string(forKey: Prefs.agentIntegrationAccessMode) ?? "readOnly" }
        set { set(newValue, forKey: Prefs.agentIntegrationAccessMode) }
    }

    @objc dynamic var agentIntegrationAllowDelete: Bool {
        get { bool(forKey: Prefs.agentIntegrationAllowDelete) }
        set { set(newValue, forKey: Prefs.agentIntegrationAllowDelete) }
    }

    @objc dynamic var agentIntegrationPort: Int {
        get {
            let port = integer(forKey: Prefs.agentIntegrationPort)
            return (1024...65535).contains(port) ? port : AgentIntegrationPolicy.defaultPortForBuild
        }
        set { set(newValue, forKey: Prefs.agentIntegrationPort) }
    }

    // Calendar Mirror (Apple Calendar / iCloud)

    @objc dynamic var calendarMirrorEnabled: Bool {
        get { bool(forKey: Prefs.calendarMirrorEnabled) }
        set { set(newValue, forKey: Prefs.calendarMirrorEnabled) }
    }

    @objc dynamic var calendarMirrorTargetId: String? {
        get { string(forKey: Prefs.calendarMirrorTargetId) }
        set { set(newValue, forKey: Prefs.calendarMirrorTargetId) }
    }

    @objc dynamic var calendarMirrorIncludeEvents: Bool {
        get { bool(forKey: Prefs.calendarMirrorIncludeEvents) }
        set { set(newValue, forKey: Prefs.calendarMirrorIncludeEvents) }
    }

    @objc dynamic var calendarMirrorEventMap: [String: String] {
        get { dictionary(forKey: Prefs.calendarMirrorEventMap) as? [String: String] ?? [:] }
        set { set(newValue, forKey: Prefs.calendarMirrorEventMap) }
    }

    @objc dynamic var calendarImportEnabled: Bool {
        get { bool(forKey: Prefs.calendarImportEnabled) }
        set { set(newValue, forKey: Prefs.calendarImportEnabled) }
    }

    @objc dynamic var calendarImportSourceIds: [String] {
        get { stringArray(forKey: Prefs.calendarImportSourceIds) ?? [] }
        set { set(newValue, forKey: Prefs.calendarImportSourceIds) }
    }

    // Focus Engine

    @objc dynamic var pomodoroShortBreakMinutes: Int {
        get {
            let v = integer(forKey: Prefs.pomodoroShortBreakMinutes)
            return v > 0 ? v : 5
        }
        set { set(newValue, forKey: Prefs.pomodoroShortBreakMinutes) }
    }

    @objc dynamic var pomodoroLongBreakMinutes: Int {
        get {
            let v = integer(forKey: Prefs.pomodoroLongBreakMinutes)
            return v > 0 ? v : 15
        }
        set { set(newValue, forKey: Prefs.pomodoroLongBreakMinutes) }
    }

    @objc dynamic var pomodoroLongBreakInterval: Int {
        get {
            let v = integer(forKey: Prefs.pomodoroLongBreakInterval)
            return v > 0 ? v : 4
        }
        set { set(newValue, forKey: Prefs.pomodoroLongBreakInterval) }
    }

    @objc dynamic var pomodoroAutoStartBreak: Bool {
        get { bool(forKey: Prefs.pomodoroAutoStartBreak) }
        set { set(newValue, forKey: Prefs.pomodoroAutoStartBreak) }
    }

    @objc dynamic var pomodoroOverflowEnabled: Bool {
        get { bool(forKey: Prefs.pomodoroOverflowEnabled) }
        set { set(newValue, forKey: Prefs.pomodoroOverflowEnabled) }
    }

    @objc dynamic var pomodoroShowMenuBarCapsule: Bool {
        get { object(forKey: Prefs.pomodoroShowMenuBarCapsule) == nil ? true : bool(forKey: Prefs.pomodoroShowMenuBarCapsule) }
        set { set(newValue, forKey: Prefs.pomodoroShowMenuBarCapsule) }
    }

    @objc dynamic var pomodoroStartShortcut: String {
        get { string(forKey: Prefs.pomodoroStartShortcut) ?? "" }
        set { set(newValue, forKey: Prefs.pomodoroStartShortcut) }
    }

    @objc dynamic var pomodoroEndShortcut: String {
        get { string(forKey: Prefs.pomodoroEndShortcut) ?? "" }
        set { set(newValue, forKey: Prefs.pomodoroEndShortcut) }
    }

    // Desktop Sticky Widget

    @objc dynamic var desktopStickyEnabled: Bool {
        get { bool(forKey: Prefs.desktopStickyEnabled) }
        set { set(newValue, forKey: Prefs.desktopStickyEnabled) }
    }

    @objc dynamic var desktopStickyStyle: String {
        get { string(forKey: Prefs.desktopStickyStyle) ?? DesktopStickyStyle.liquidGlass.rawValue }
        set { set(newValue, forKey: Prefs.desktopStickyStyle) }
    }

    @objc dynamic var desktopStickyLayerMode: String {
        get { string(forKey: Prefs.desktopStickyLayerMode) ?? DesktopStickyLayerMode.desktop.rawValue }
        set { set(newValue, forKey: Prefs.desktopStickyLayerMode) }
    }

    @objc dynamic var desktopStickySize: String {
        get { string(forKey: Prefs.desktopStickySize) ?? DesktopStickySize.medium.rawValue }
        set { set(newValue, forKey: Prefs.desktopStickySize) }
    }

    @objc dynamic var desktopStickyLocked: Bool {
        get { bool(forKey: Prefs.desktopStickyLocked) }
        set { set(newValue, forKey: Prefs.desktopStickyLocked) }
    }

    @objc dynamic var desktopStickyOpacity: Int {
        get { object(forKey: Prefs.desktopStickyOpacity) == nil ? 84 : integer(forKey: Prefs.desktopStickyOpacity) }
        set { set(newValue, forKey: Prefs.desktopStickyOpacity) }
    }

    @objc dynamic var desktopStickyDailyGoalMinutes: Int {
        get {
            let v = integer(forKey: Prefs.desktopStickyDailyGoalMinutes)
            return v > 0 ? v : 120
        }
        set { set(newValue, forKey: Prefs.desktopStickyDailyGoalMinutes) }
    }

    // Security Scope Bookmarks
    @objc dynamic var installationBookmark: Data? {
        get { data(forKey: Prefs.installationBookmark) }
        set { set(newValue, forKey: Prefs.installationBookmark) }
    }
}
