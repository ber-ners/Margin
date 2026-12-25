//
//  SettingsViewModel.swift
//  Calendr
//
//  Created by Paker on 16/01/21.
//

import Cocoa
import RxSwift

protocol StatusItemSettings {
    var showStatusItemIcon: Observable<Bool> { get }
    var showStatusItemDate: Observable<Bool> { get }
    var showStatusItemLunarDate: Observable<Bool> { get }
    var statusItemBackgroundStyle: Observable<StatusItemBackgroundStyle> { get }
    var openOnHover: Observable<Bool> { get }
    var statusItemIconStyle: Observable<StatusItemIconStyle> { get }
    var statusItemDateStyle: Observable<StatusItemDateStyle> { get }
    var statusItemDateFormat: Observable<String> { get }
    var showEventStatusItem: Observable<Bool> { get }
    var statusItemTextScaling: Observable<Double> { get }
}

protocol MainViewSettings {
    var isPresented: Observable<Bool> { get }
    var toggleIsPresented: AnyObserver<Bool> { get }

    var preserveSelectedDate: Observable<Bool> { get }

    var showWeekNumbers: Observable<Bool> { get }
    var toggleWeekNumbers: AnyObserver<Bool> { get }

    var showDeclinedEvents: Observable<Bool> { get }
    var toggleDeclinedEvents: AnyObserver<Bool> { get }
}

protocol CalendarSettings {
    var calendarScaling: Observable<Double> { get }
    var textScaling: Observable<Double> { get }
    var calendarTextScaling: Observable<Double> { get }
    var firstWeekday: Observable<Int> { get }
    var weekCount: Observable<Int> { get }
    var highlightedWeekdays: Observable<[Int]> { get }
    var showMonthOutline: Observable<Bool> { get }
    var showWeekNumbers: Observable<Bool> { get }
    var showLunarCalendar: Observable<Bool> { get }
    var holidayCalendars: Observable<[String]> { get }
    var showDeclinedEvents: Observable<Bool> { get }
    var dateHoverOption: Observable<Bool> { get }
    var eventDotsStyle: Observable<EventDotsStyle> { get }
    var futureEventsDays: Observable<Int> { get }
    var showAllDayEvents: Observable<Bool> { get }
}

protocol AppearanceSettings {
    var appearanceMode: Observable<AppearanceMode> { get }
    var workspaceAppearance: Observable<WorkspaceAppearance> { get }
    var workspaceGlassBlur: Observable<Int> { get }
    var workspaceGlassOpacity: Observable<Int> { get }
    var popoverMaterial: Observable<PopoverMaterial> { get }
    var textScaling: Observable<Double> { get }
}

protocol EdgeDockSettings {
    var edgeDockEnabled: Observable<Bool> { get }
    var edgeDockShowLunar: Observable<Bool> { get }
    var edgeDockShowUndatedReminders: Observable<Bool> { get }
    var edgeDockStyle: Observable<EdgeDockStyle> { get }
    var edgeDockGlassBlur: Observable<Int> { get }
    var edgeDockGlassOpacity: Observable<Int> { get }
}

/// General app settings for the dynamic Dock icon policy.
protocol DockSettings {
    var dockVisibilityMode: Observable<DockVisibilityMode> { get }
}

protocol EventEditorSettings {
    var naturalLanguageEventInputEnabled: Observable<Bool> { get }
    var naturalLanguageEventInputLanguage: Observable<EventTitleParserLanguage> { get }
}

protocol EventSettings: AppearanceSettings {
    var showRecurrenceIndicator: Observable<Bool> { get }
    var forceLocalTimeZone: Observable<Bool> { get }
    var showMap: Observable<Bool> { get }
    var showAllDayEvents: Observable<Bool> { get }
    var showAllDayDetails: Observable<Bool> { get }
}

protocol EventListSettings: EventSettings {
    var showPastEvents: Observable<Bool> { get }
    var showOverdueReminders: Observable<Bool> { get }
    var showEventListSummary: Observable<Bool> { get }
}

protocol NextEventSettings: EventListSettings {
    var isPresented: Observable<Bool> { get }
    var showEventStatusItem: Observable<Bool> { get }
    var showEventStatusItemTitle: Observable<Bool> { get }
    var hiddenEventStatusItemTitleCalendars: Observable<[String]> { get }
    var eventStatusItemCheckRange: Observable<Int> { get }
    var eventStatusItemIgnoreMaybe: Observable<Bool> { get }
    var eventStatusItemFlashing: Observable<Bool> { get }
    var eventStatusItemSound: Observable<Bool> { get }
    var eventStatusItemAttentionStartAt5min: Observable<Bool> { get }
    var eventStatusItemTextScaling: Observable<Double> { get }
    var eventStatusItemLength: Observable<Int> { get }
    var eventStatusItemDetectNotch: Observable<Bool> { get }
    var eventStatusItemNotchLength: Observable<Int> { get }
    var showFullScreenEvent: Observable<Bool> { get }
    var fullScreenEventAlertRange: Observable<Int> { get }
}

class SettingsViewModel:
    MainViewSettings, EventEditorSettings, EdgeDockSettings, DockSettings,
    StatusItemSettings, NextEventSettings, CalendarSettings,
    EventListSettings, EventSettings, AppearanceSettings {

    struct IconStyleOption: Equatable {
        let style: StatusItemIconStyle
        let image: NSImage
        let title: String
    }

    struct DateFormatOption: Equatable {
        let style: StatusItemDateStyle
        let title: String
    }

    struct EventTitleParserLanguageOption: Equatable {
        let language: EventTitleParserLanguage
        let title: String
    }

    // Observers
    let toggleAutoLaunch: AnyObserver<Bool>
    let toggleLaunchAgent: AnyObserver<Bool>
    let toggleStatusItemIcon: AnyObserver<Bool>
    let toggleStatusItemDate: AnyObserver<Bool>
    let toggleStatusItemLunarDate: AnyObserver<Bool>
    let statusItemBackgroundStyleObserver: AnyObserver<StatusItemBackgroundStyle>
    let toggleOpenOnHover: AnyObserver<Bool>
    let statusItemTextScalingObserver: AnyObserver<Double>
    let statusItemIconStyleObserver: AnyObserver<StatusItemIconStyle>
    let statusItemDateStyleObserver: AnyObserver<StatusItemDateStyle>
    let statusItemDateFormatObserver: AnyObserver<String>
    let toggleEventStatusItem: AnyObserver<Bool>
    let toggleEventStatusItemTitle: AnyObserver<Bool>
    let toggleEventStatusItemIgnoreMaybe: AnyObserver<Bool>
    let eventStatusItemCheckRangeObserver: AnyObserver<Int>
    let toggleEventStatusItemFlashing: AnyObserver<Bool>
    let toggleEventStatusItemSound: AnyObserver<Bool>
    let toggleEventStatusItemAttentionStartAt5min: AnyObserver<Bool>
    let toggleFullScreenEvent: AnyObserver<Bool>
    let fullScreenEventAlertRangeObserver: AnyObserver<Int>
    let eventStatusItemTextScalingObserver: AnyObserver<Double>
    let eventStatusItemLengthObserver: AnyObserver<Int>
    let toggleEventStatusItemDetectNotch: AnyObserver<Bool>
    let eventStatusItemNotchLengthObserver: AnyObserver<Int>
    let calendarScalingObserver: AnyObserver<Double>
    let firstWeekdayPrevObserver: AnyObserver<Void>
    let firstWeekdayNextObserver: AnyObserver<Void>
    let weekCountObserver: AnyObserver<Int>
    let toggleHighlightedWeekday: AnyObserver<Int>
    let toggleMonthOutline: AnyObserver<Bool>
    let toggleWeekNumbers: AnyObserver<Bool>
    let toggleLunarCalendar: AnyObserver<Bool>
    let toggleDeclinedEvents: AnyObserver<Bool>
    let togglePreserveSelectedDate: AnyObserver<Bool>
    let toggleDateHoverOption: AnyObserver<Bool>
    let toggleMap: AnyObserver<Bool>
    let togglePastEvents: AnyObserver<Bool>
    let toggleOverdueReminders: AnyObserver<Bool>
    let futureEventsDaysObserver: AnyObserver<Int>
    let toggleAllDayEvents: AnyObserver<Bool>
    let toggleAllDayDetails: AnyObserver<Bool>
    let toggleRecurrenceIndicator: AnyObserver<Bool>
    let toggleForceLocalTimeZone: AnyObserver<Bool>
    let toggleEventListSummary: AnyObserver<Bool>
    let toggleNaturalLanguageEventInput: AnyObserver<Bool>
    let naturalLanguageEventInputLanguageObserver: AnyObserver<EventTitleParserLanguage>
    let transparencyObserver: AnyObserver<Int>
    let textScalingObserver: AnyObserver<Double>
    let calendarTextScalingObserver: AnyObserver<Double>
    let eventDotsStyleObserver: AnyObserver<EventDotsStyle>
    let appearanceModeObserver: AnyObserver<AppearanceMode>
    let workspaceAppearanceObserver: AnyObserver<WorkspaceAppearance>
    let workspaceGlassBlurObserver: AnyObserver<Int>
    let workspaceGlassOpacityObserver: AnyObserver<Int>
    let toggleAutoCheckForUpdates: AnyObserver<Bool>
    let toggleIsPresented: AnyObserver<Bool>
    let toggleEdgeDockEnabled: AnyObserver<Bool>
    let dockVisibilityModeObserver: AnyObserver<DockVisibilityMode>
    let edgeDockModeObserver: AnyObserver<String>
    let edgeDockSideObserver: AnyObserver<String>
    let edgeDockSizeObserver: AnyObserver<String>
    let toggleEdgeDockShowLunar: AnyObserver<Bool>
    let toggleEdgeDockShowUndatedReminders: AnyObserver<Bool>
    let edgeDockEnabledModulesObserver: AnyObserver<[String]>
    let edgeDockStyleObserver: AnyObserver<EdgeDockStyle>
    let edgeDockGlassBlurObserver: AnyObserver<Int>
    let edgeDockGlassOpacityObserver: AnyObserver<Int>
    let toggleAgentIntegrationEnabled: AnyObserver<Bool>
    let agentIntegrationAccessModeObserver: AnyObserver<String>
    let toggleAgentIntegrationAllowDelete: AnyObserver<Bool>
    let agentIntegrationPortObserver: AnyObserver<Int>
    let togglePomodoroShowMenuBarCapsule: AnyObserver<Bool>
    let togglePomodoroOverflowEnabled: AnyObserver<Bool>
    let togglePomodoroAutoStartBreak: AnyObserver<Bool>
    let pomodoroShortBreakMinutesObserver: AnyObserver<Int>
    let pomodoroLongBreakMinutesObserver: AnyObserver<Int>
    let pomodoroLongBreakIntervalObserver: AnyObserver<Int>
    let pomodoroStartShortcutObserver: AnyObserver<String>
    let pomodoroEndShortcutObserver: AnyObserver<String>
    let toggleDesktopStickyEnabled: AnyObserver<Bool>
    let desktopStickyStyleObserver: AnyObserver<DesktopStickyStyle>
    let desktopStickyLayerModeObserver: AnyObserver<DesktopStickyLayerMode>
    let desktopStickySizeObserver: AnyObserver<DesktopStickySize>
    let toggleDesktopStickyLocked: AnyObserver<Bool>
    let desktopStickyOpacityObserver: AnyObserver<Int>
    let desktopStickyDailyGoalMinutesObserver: AnyObserver<Int>

    var currentAgentIntegrationPort: Int {
        let port = localStorage.agentIntegrationPort
        return (1024...65535).contains(port) ? port : AgentIntegrationPolicy.defaultPortForBuild
    }

    // Observables
    let autoLaunch: Observable<Bool>
    let launchAgent: Observable<Bool>
    let showStatusItemIcon: Observable<Bool>
    let showStatusItemDate: Observable<Bool>
    let showStatusItemLunarDate: Observable<Bool>
    let statusItemBackgroundStyle: Observable<StatusItemBackgroundStyle>
    let openOnHover: Observable<Bool>
    let statusItemIconStyle: Observable<StatusItemIconStyle>
    let statusItemDateStyle: Observable<StatusItemDateStyle>
    let iconStyleOptions: Observable<[IconStyleOption]>
    let dateFormatOptions: Observable<[DateFormatOption]>
    let statusItemDateFormat: Observable<String>
    let isDateFormatInputVisible: Observable<Bool>
    let showEventStatusItem: Observable<Bool>
    let showEventStatusItemTitle: Observable<Bool>
    let hiddenEventStatusItemTitleCalendars: Observable<[String]>
    let statusItemTextScaling: Observable<Double>
    let eventStatusItemIgnoreMaybe: Observable<Bool>
    let eventStatusItemCheckRange: Observable<Int>
    let eventStatusItemCheckRangeLabel: Observable<String>
    let eventStatusItemFlashing: Observable<Bool>
    let eventStatusItemSound: Observable<Bool>
    let eventStatusItemAttentionStartAt5min: Observable<Bool>
    let showFullScreenEvent: Observable<Bool>
    let fullScreenEventAlertRange: Observable<Int>
    let fullScreenEventAlertRangeLabel: Observable<String>
    let eventStatusItemTextScaling: Observable<Double>
    let eventStatusItemLength: Observable<Int>
    let eventStatusItemDetectNotch: Observable<Bool>
    let eventStatusItemNotchLength: Observable<Int>
    let calendarScaling: Observable<Double>
    let firstWeekday: Observable<Int>
    let weekCount: Observable<Int>
    let highlightedWeekdays: Observable<[Int]>
    let highlightedWeekdaysOptions: Observable<[WeekDay]>
    let showMonthOutline: Observable<Bool>
    let showWeekNumbers: Observable<Bool>
    let showLunarCalendar: Observable<Bool>
    let edgeDockEnabled: Observable<Bool>
    let dockVisibilityMode: Observable<DockVisibilityMode>
    let edgeDockMode: Observable<String>
    let edgeDockSide: Observable<String>
    let edgeDockSize: Observable<String>
    let edgeDockShowLunar: Observable<Bool>
    let edgeDockShowUndatedReminders: Observable<Bool>
    let edgeDockEnabledModules: Observable<[String]>
    let edgeDockStyle: Observable<EdgeDockStyle>
    let edgeDockGlassBlur: Observable<Int>
    let edgeDockGlassOpacity: Observable<Int>
    let agentIntegrationEnabled: Observable<Bool>
    let agentIntegrationAccessMode: Observable<String>
    let agentIntegrationAllowDelete: Observable<Bool>
    let agentIntegrationPort: Observable<Int>
    let pomodoroShowMenuBarCapsule: Observable<Bool>
    let pomodoroOverflowEnabled: Observable<Bool>
    let pomodoroAutoStartBreak: Observable<Bool>
    let pomodoroShortBreakMinutes: Observable<Int>
    let pomodoroLongBreakMinutes: Observable<Int>
    let pomodoroLongBreakInterval: Observable<Int>
    let pomodoroStartShortcut: Observable<String>
    let pomodoroEndShortcut: Observable<String>
    let desktopStickyEnabled: Observable<Bool>
    let desktopStickyStyle: Observable<DesktopStickyStyle>
    let desktopStickyLayerMode: Observable<DesktopStickyLayerMode>
    let desktopStickySize: Observable<DesktopStickySize>
    let desktopStickyLocked: Observable<Bool>
    let desktopStickyOpacity: Observable<Int>
    let desktopStickyDailyGoalMinutes: Observable<Int>
    let holidayCalendars: Observable<[String]>
    let showDeclinedEvents: Observable<Bool>
    let preserveSelectedDate: Observable<Bool>
    let dateHoverOption: Observable<Bool>
    let showMap: Observable<Bool>
    let showPastEvents: Observable<Bool>
    let showOverdueReminders: Observable<Bool>
    let futureEventsDays: Observable<Int>
    let futureEventsStepperLabel: Observable<String>
    let showAllDayEvents: Observable<Bool>
    let showAllDayDetails: Observable<Bool>
    let showRecurrenceIndicator: Observable<Bool>
    let forceLocalTimeZone: Observable<Bool>
    let showEventListSummary: Observable<Bool>
    let naturalLanguageEventInputEnabled: Observable<Bool>
    let naturalLanguageEventInputLanguage: Observable<EventTitleParserLanguage>
    let popoverTransparency: Observable<Int>
    let popoverMaterial: Observable<PopoverMaterial>
    let textScaling: Observable<Double>
    let calendarTextScaling: Observable<Double>
    let eventDotsStyle: Observable<EventDotsStyle>
    let appearanceMode: Observable<AppearanceMode>
    let workspaceAppearance: Observable<WorkspaceAppearance>
    let workspaceGlassBlur: Observable<Int>
    let workspaceGlassOpacity: Observable<Int>
    let autoCheckForUpdates: Observable<Bool>
    let isPresented: Observable<Bool>

    private let disposeBag = DisposeBag()

    let eventTitleParserLanguageOptions: [EventTitleParserLanguageOption]

    let dateFormatPlaceholder = AppConstants.defaultCustomDateFormat

    private let autoLauncher: AutoLaunching
    private let dateProvider: DateProviding
    private let localStorage: LocalStorageProvider
    private let scheduler: SchedulerType

    init(
        autoLauncher: some AutoLaunching,
        autoUpdater: AutoUpdating,
        dateProvider: DateProviding,
        workspace: WorkspaceServiceProviding,
        localStorage: LocalStorageProvider,
        notificationCenter: NotificationCenter,
        scheduler: SchedulerType
    ) {
        self.autoLauncher = autoLauncher
        self.dateProvider = dateProvider
        self.localStorage = localStorage
        self.scheduler = scheduler

        (isPresented, toggleIsPresented) = BehaviorSubject.pipe(value: false)

        // MARK: - Observers

        toggleAutoLaunch = autoLauncher.rx.observer(for: \.isLoginItemEnabled)
        toggleLaunchAgent = autoLauncher.rx.observer(for: \.isLaunchAgentEnabled)
        toggleStatusItemIcon = localStorage.rx.observer(for: \.statusItemIconEnabled)
        toggleStatusItemDate = localStorage.rx.observer(for: \.statusItemDateEnabled)
        toggleStatusItemLunarDate = localStorage.rx.observer(for: \.statusItemLunarDateEnabled)
        statusItemBackgroundStyleObserver = localStorage.rx.observer(for: \.statusItemBackgroundStyle).mapObserver(\.rawValue)
        toggleOpenOnHover = localStorage.rx.observer(for: \.statusItemOpenOnHover)
        statusItemIconStyleObserver = localStorage.rx.observer(for: \.statusItemIconStyle).mapObserver(\.rawValue)
        statusItemDateStyleObserver = localStorage.rx.observer(for: \.statusItemDateStyle).mapObserver(\.rawValue)
        statusItemDateFormatObserver = localStorage.rx.observer(for: \.statusItemDateFormat)
        toggleEventStatusItem = localStorage.rx.observer(for: \.showEventStatusItem)
        toggleEventStatusItemTitle = localStorage.rx.observer(for: \.showEventStatusItemTitle)
        statusItemTextScalingObserver = localStorage.rx.observer(for: \.statusItemTextScaling)
        toggleEventStatusItemIgnoreMaybe = localStorage.rx.observer(for: \.eventStatusItemIgnoreMaybe)
        eventStatusItemCheckRangeObserver = localStorage.rx.observer(for: \.eventStatusItemCheckRange)
        toggleEventStatusItemFlashing = localStorage.rx.observer(for: \.eventStatusItemFlashing)
        toggleEventStatusItemSound = localStorage.rx.observer(for: \.eventStatusItemSound)
        toggleEventStatusItemAttentionStartAt5min = localStorage.rx.observer(for: \.eventStatusItemAttentionStartAt5min)
        toggleFullScreenEvent = localStorage.rx.observer(for: \.showFullScreenEvent)
        fullScreenEventAlertRangeObserver = localStorage.rx.observer(for: \.fullScreenEventAlertRange)
        eventStatusItemTextScalingObserver = localStorage.rx.observer(for: \.eventStatusItemTextScaling)
        eventStatusItemLengthObserver = localStorage.rx.observer(for: \.eventStatusItemLength)
        toggleEventStatusItemDetectNotch = localStorage.rx.observer(for: \.eventStatusItemDetectNotch)
        eventStatusItemNotchLengthObserver = localStorage.rx.observer(for: \.eventStatusItemNotchLength)
        calendarScalingObserver = localStorage.rx.observer(for: \.calendarScaling)
        firstWeekdayPrevObserver = localStorage.rx.observer(for: \.firstWeekday).mapObserver { (1...7).circular(before: localStorage.firstWeekday) }
        firstWeekdayNextObserver = localStorage.rx.observer(for: \.firstWeekday).mapObserver { (1...7).circular(after: localStorage.firstWeekday) }
        toggleHighlightedWeekday = localStorage.rx.toggleObserver(for: \.highlightedWeekdays)
        weekCountObserver = localStorage.rx.observer(for: \.weekCount)
        toggleMonthOutline = localStorage.rx.observer(for: \.showMonthOutline)
        toggleWeekNumbers = localStorage.rx.observer(for: \.showWeekNumbers)
        toggleLunarCalendar = localStorage.rx.observer(for: \.showLunarCalendar)
        toggleDeclinedEvents = localStorage.rx.observer(for: \.showDeclinedEvents)
        togglePreserveSelectedDate = localStorage.rx.observer(for: \.preserveSelectedDate)
        toggleDateHoverOption = localStorage.rx.observer(for: \.dateHoverOption)
        toggleMap = localStorage.rx.observer(for: \.showMap)
        togglePastEvents = localStorage.rx.observer(for: \.showPastEvents)
        toggleOverdueReminders = localStorage.rx.observer(for: \.showOverdueReminders)
        futureEventsDaysObserver = localStorage.rx.observer(for: \.futureEventsDays)
        toggleAllDayEvents = localStorage.rx.observer(for: \.showAllDayEvents)
        toggleAllDayDetails = localStorage.rx.observer(for: \.showAllDayDetails)
        toggleRecurrenceIndicator = localStorage.rx.observer(for: \.showRecurrenceIndicator)
        toggleForceLocalTimeZone = localStorage.rx.observer(for: \.forceLocalTimeZone)
        toggleEventListSummary = localStorage.rx.observer(for: \.showEventListSummary)
        toggleNaturalLanguageEventInput = localStorage.rx.observer(for: \.naturalLanguageEventInputEnabled)
        naturalLanguageEventInputLanguageObserver = localStorage.rx.observer(for: \.naturalLanguageEventInputLanguage).mapObserver(\.rawValue)
        transparencyObserver = localStorage.rx.observer(for: \.transparencyLevel)
        textScalingObserver = localStorage.rx.observer(for: \.textScaling)
        calendarTextScalingObserver = localStorage.rx.observer(for: \.calendarTextScaling)
        eventDotsStyleObserver = localStorage.rx.observer(for: \.eventDotsStyle).mapObserver(\.rawValue)
        appearanceModeObserver = localStorage.rx.observer(for: \.appearanceMode).mapObserver(\.rawValue)
        workspaceAppearanceObserver = localStorage.rx.observer(for: \.workspaceAppearance).mapObserver(\.rawValue)
        workspaceGlassBlurObserver = localStorage.rx.observer(for: \.workspaceGlassBlur)
        workspaceGlassOpacityObserver = localStorage.rx.observer(for: \.workspaceGlassOpacity)
        toggleAutoCheckForUpdates = localStorage.rx.observer(for: \.autoCheckForUpdates)
        toggleEdgeDockEnabled = localStorage.rx.observer(for: \.edgeDockEnabled)
        dockVisibilityModeObserver = localStorage.rx.observer(for: \.dockVisibilityMode).mapObserver(\.rawValue)
        edgeDockModeObserver = localStorage.rx.observer(for: \.edgeDockMode)
        edgeDockSideObserver = localStorage.rx.observer(for: \.edgeDockSide)
        edgeDockSizeObserver = localStorage.rx.observer(for: \.edgeDockSize)
        toggleEdgeDockShowLunar = localStorage.rx.observer(for: \.edgeDockShowLunar)
        toggleEdgeDockShowUndatedReminders = localStorage.rx.observer(for: \.edgeDockShowUndatedReminders)
        edgeDockEnabledModulesObserver = localStorage.rx.observer(for: \.edgeDockEnabledModules)
        edgeDockStyleObserver = localStorage.rx.observer(for: \.edgeDockStyle).mapObserver(\.rawValue)
        edgeDockGlassBlurObserver = localStorage.rx.observer(for: \.edgeDockGlassBlur)
        edgeDockGlassOpacityObserver = localStorage.rx.observer(for: \.edgeDockGlassOpacity)
        toggleAgentIntegrationEnabled = localStorage.rx.observer(for: \.agentIntegrationEnabled)
        agentIntegrationAccessModeObserver = localStorage.rx.observer(for: \.agentIntegrationAccessMode)
        toggleAgentIntegrationAllowDelete = localStorage.rx.observer(for: \.agentIntegrationAllowDelete)
        agentIntegrationPortObserver = localStorage.rx.observer(for: \.agentIntegrationPort).mapObserver { max(1024, min(65535, $0)) }
        togglePomodoroShowMenuBarCapsule = localStorage.rx.observer(for: \.pomodoroShowMenuBarCapsule)
        togglePomodoroOverflowEnabled = localStorage.rx.observer(for: \.pomodoroOverflowEnabled)
        togglePomodoroAutoStartBreak = localStorage.rx.observer(for: \.pomodoroAutoStartBreak)
        pomodoroShortBreakMinutesObserver = localStorage.rx.observer(for: \.pomodoroShortBreakMinutes).mapObserver { max(1, min(30, $0)) }
        pomodoroLongBreakMinutesObserver = localStorage.rx.observer(for: \.pomodoroLongBreakMinutes).mapObserver { max(5, min(60, $0)) }
        pomodoroLongBreakIntervalObserver = localStorage.rx.observer(for: \.pomodoroLongBreakInterval).mapObserver { max(2, min(8, $0)) }
        pomodoroStartShortcutObserver = localStorage.rx.observer(for: \.pomodoroStartShortcut)
        pomodoroEndShortcutObserver = localStorage.rx.observer(for: \.pomodoroEndShortcut)
        toggleDesktopStickyEnabled = localStorage.rx.observer(for: \.desktopStickyEnabled)
        desktopStickyStyleObserver = localStorage.rx.observer(for: \.desktopStickyStyle).mapObserver(\.rawValue)
        desktopStickyLayerModeObserver = localStorage.rx.observer(for: \.desktopStickyLayerMode).mapObserver(\.rawValue)
        desktopStickySizeObserver = localStorage.rx.observer(for: \.desktopStickySize).mapObserver(\.rawValue)
        toggleDesktopStickyLocked = localStorage.rx.observer(for: \.desktopStickyLocked)
        desktopStickyOpacityObserver = localStorage.rx.observer(for: \.desktopStickyOpacity).mapObserver { max(30, min(100, $0)) }
        desktopStickyDailyGoalMinutesObserver = localStorage.rx.observer(for: \.desktopStickyDailyGoalMinutes).mapObserver { max(15, min(720, $0)) }

        // MARK: - Observables

        autoLaunch = autoLauncher.rx.observe(\.isLoginItemEnabled)
        launchAgent = autoLauncher.rx.observe(\.isLaunchAgentEnabled)
        openOnHover = localStorage.rx.observe(\.statusItemOpenOnHover)
        showStatusItemIcon = localStorage.rx.observe(\.statusItemIconEnabled)
        showStatusItemDate = localStorage.rx.observe(\.statusItemDateEnabled)
        showStatusItemLunarDate = localStorage.rx.observe(\.statusItemLunarDateEnabled)
        statusItemBackgroundStyle = localStorage.rx.observe(\.statusItemBackgroundStyle).map { .init(rawValue: $0) ?? .transparent }
        statusItemIconStyle = localStorage.rx.observe(\.statusItemIconStyle).map { .init(rawValue: $0) ?? .calendar }
        statusItemDateStyle = localStorage.rx.observe(\.statusItemDateStyle).map { .init(rawValue: $0) ?? .none }
        statusItemDateFormat = localStorage.rx.observe(\.statusItemDateFormat)
        showEventStatusItem = localStorage.rx.observe(\.showEventStatusItem)
        showEventStatusItemTitle = localStorage.rx.observe(\.showEventStatusItemTitle)
        hiddenEventStatusItemTitleCalendars = localStorage.rx.observe(\.hiddenEventStatusItemTitleCalendars)
        statusItemTextScaling = localStorage.rx.observe(\.statusItemTextScaling)
        eventStatusItemIgnoreMaybe = localStorage.rx.observe(\.eventStatusItemIgnoreMaybe)
        eventStatusItemCheckRange = localStorage.rx.observe(\.eventStatusItemCheckRange)
        eventStatusItemFlashing = localStorage.rx.observe(\.eventStatusItemFlashing)
        eventStatusItemSound = localStorage.rx.observe(\.eventStatusItemSound)
        eventStatusItemAttentionStartAt5min = localStorage.rx.observe(\.eventStatusItemAttentionStartAt5min)
        showFullScreenEvent = localStorage.rx.observe(\.showFullScreenEvent)
        fullScreenEventAlertRange = localStorage.rx.observe(\.fullScreenEventAlertRange)
        eventStatusItemTextScaling = localStorage.rx.observe(\.eventStatusItemTextScaling)
        eventStatusItemLength = localStorage.rx.observe(\.eventStatusItemLength)
        eventStatusItemDetectNotch = localStorage.rx.observe(\.eventStatusItemDetectNotch)
        eventStatusItemNotchLength = localStorage.rx.observe(\.eventStatusItemNotchLength)
        calendarScaling = localStorage.rx.observe(\.calendarScaling)
        firstWeekday = localStorage.rx.observe(\.firstWeekday)
        highlightedWeekdays = localStorage.rx.observe(\.highlightedWeekdays)
        weekCount = localStorage.rx.observe(\.weekCount)
        showMonthOutline = localStorage.rx.observe(\.showMonthOutline)
        showWeekNumbers = localStorage.rx.observe(\.showWeekNumbers)
        showLunarCalendar = localStorage.rx.observe(\.showLunarCalendar)
        edgeDockEnabled = localStorage.rx.observe(\.edgeDockEnabled)
        dockVisibilityMode = localStorage.rx.observe(\.dockVisibilityMode).map { .init(rawValue: $0) ?? .automatic }
        edgeDockMode = localStorage.rx.observe(\.edgeDockMode)
        edgeDockSide = localStorage.rx.observe(\.edgeDockSide)
        edgeDockSize = localStorage.rx.observe(\.edgeDockSize)
        edgeDockShowLunar = localStorage.rx.observe(\.edgeDockShowLunar)
        edgeDockShowUndatedReminders = localStorage.rx.observe(\.edgeDockShowUndatedReminders)
        edgeDockEnabledModules = localStorage.rx.observe(\.edgeDockEnabledModules)
        edgeDockStyle = localStorage.rx.observe(\.edgeDockStyle).map { EdgeDockStyle(rawValue: $0) ?? .liquidGlass }
        edgeDockGlassBlur = localStorage.rx.observe(\.edgeDockGlassBlur).map { max(0, min(100, $0)) }
        edgeDockGlassOpacity = localStorage.rx.observe(\.edgeDockGlassOpacity).map { max(0, min(100, $0)) }
        agentIntegrationEnabled = localStorage.rx.observe(\.agentIntegrationEnabled)
        agentIntegrationAccessMode = localStorage.rx.observe(\.agentIntegrationAccessMode)
        agentIntegrationAllowDelete = localStorage.rx.observe(\.agentIntegrationAllowDelete)
        agentIntegrationPort = localStorage.rx.observe(\.agentIntegrationPort).map { (1024...65535).contains($0) ? $0 : AgentIntegrationPolicy.defaultPortForBuild }
        pomodoroShowMenuBarCapsule = localStorage.rx.observe(\.pomodoroShowMenuBarCapsule)
        pomodoroOverflowEnabled = localStorage.rx.observe(\.pomodoroOverflowEnabled)
        pomodoroAutoStartBreak = localStorage.rx.observe(\.pomodoroAutoStartBreak)
        pomodoroShortBreakMinutes = localStorage.rx.observe(\.pomodoroShortBreakMinutes).map { max(1, min(30, $0)) }
        pomodoroLongBreakMinutes = localStorage.rx.observe(\.pomodoroLongBreakMinutes).map { max(5, min(60, $0)) }
        pomodoroLongBreakInterval = localStorage.rx.observe(\.pomodoroLongBreakInterval).map { max(2, min(8, $0)) }
        pomodoroStartShortcut = localStorage.rx.observe(\.pomodoroStartShortcut)
        pomodoroEndShortcut = localStorage.rx.observe(\.pomodoroEndShortcut)
        desktopStickyEnabled = localStorage.rx.observe(\.desktopStickyEnabled)
        desktopStickyStyle = localStorage.rx.observe(\.desktopStickyStyle).map { DesktopStickyStyle(rawValue: $0) ?? .liquidGlass }
        desktopStickyLayerMode = localStorage.rx.observe(\.desktopStickyLayerMode).map { DesktopStickyLayerMode(rawValue: $0) ?? .desktop }
        desktopStickySize = localStorage.rx.observe(\.desktopStickySize).map { DesktopStickySize(rawValue: $0) ?? .medium }
        desktopStickyLocked = localStorage.rx.observe(\.desktopStickyLocked)
        desktopStickyOpacity = localStorage.rx.observe(\.desktopStickyOpacity).map { max(30, min(100, $0)) }
        desktopStickyDailyGoalMinutes = localStorage.rx.observe(\.desktopStickyDailyGoalMinutes).map { max(15, min(720, $0)) }
        holidayCalendars = localStorage.rx.observe(\.holidayCalendars)
        showDeclinedEvents = localStorage.rx.observe(\.showDeclinedEvents)
        preserveSelectedDate = localStorage.rx.observe(\.preserveSelectedDate)
        dateHoverOption = localStorage.rx.observe(\.dateHoverOption)
        showMap = localStorage.rx.observe(\.showMap)
        showPastEvents = localStorage.rx.observe(\.showPastEvents)
        showOverdueReminders = localStorage.rx.observe(\.showOverdueReminders)
        futureEventsDays = localStorage.rx.observe(\.futureEventsDays)
        showAllDayEvents = localStorage.rx.observe(\.showAllDayEvents)
        showAllDayDetails = localStorage.rx.observe(\.showAllDayDetails)
        showRecurrenceIndicator = localStorage.rx.observe(\.showRecurrenceIndicator)
        forceLocalTimeZone = localStorage.rx.observe(\.forceLocalTimeZone)
        showEventListSummary = localStorage.rx.observe(\.showEventListSummary)
        naturalLanguageEventInputEnabled = localStorage.rx.observe(\.naturalLanguageEventInputEnabled)
        naturalLanguageEventInputLanguage = localStorage.rx.observe(\.naturalLanguageEventInputLanguage).map { .init(rawValue: $0) ?? .universal }
        popoverTransparency = localStorage.rx.observe(\.transparencyLevel)
        textScaling = localStorage.rx.observe(\.textScaling)
        calendarTextScaling = localStorage.rx.observe(\.calendarTextScaling)
        eventDotsStyle = localStorage.rx.observe(\.eventDotsStyle).map { .init(rawValue: $0) ?? .none }
        appearanceMode = localStorage.rx.observe(\.appearanceMode).map { .init(rawValue: $0) ?? .automatic }
        workspaceAppearance = localStorage.rx.observe(\.workspaceAppearance).map { .init(rawValue: $0) ?? .glass }
        workspaceGlassBlur = localStorage.rx.observe(\.workspaceGlassBlur).map { max(0, min(100, $0)) }
        workspaceGlassOpacity = localStorage.rx.observe(\.workspaceGlassOpacity).map { max(0, min(100, $0)) }
        autoCheckForUpdates = localStorage.rx.observe(\.autoCheckForUpdates)

        let localeChangeObservable = notificationCenter.rx
            .notification(NSLocale.currentLocaleDidChangeNotification)
            .void()
            .startWith(())
            .share(replay: 1)

        let calendarChangeObservable = dateProvider
            .calendarUpdated.void()
            .startWith(())
            .share(replay: 1)

        iconStyleOptions = calendarChangeObservable
            .map {
                StatusItemIconStyle.allCases.map {
                    let icon = StatusItemIconFactory.icon(
                        size: 15,
                        style: $0,
                        textScaling: 1.2,
                        dateProvider: dateProvider
                    )
                    return IconStyleOption(style: $0, image: icon, title: $0.rawValue)
                }
            }
            .share(replay: 1)

        dateFormatOptions = calendarChangeObservable
            .map {
                let dateFormatter = DateFormatter(calendar: dateProvider.calendar)
                var options: [DateFormatOption] = []

                for option in StatusItemDateStyle.allCases {
                    dateFormatter.dateStyle = option
                    let title = dateFormatter.string(from: dateProvider.now)
                    guard !options.contains(where: { $0.title == title }) else { continue }
                    options.append(.init(style: option, title: title))
                }

                options.append(.init(style: .none, title: Strings.Settings.MenuBar.dateFormatCustom))

                return options
            }
            .share(replay: 1)

        isDateFormatInputVisible = statusItemDateStyle.map(\.isCustom).share(replay: 1)

        eventStatusItemCheckRangeLabel = eventStatusItemCheckRange
            .repeat(when: calendarChangeObservable)
            .map { hours in
                let dateFormatter = DateComponentsFormatter()
                dateFormatter.calendar = dateProvider.calendar
                dateFormatter.unitsStyle = .full

                return Strings.Formatter.Date.Relative.in(
                    dateFormatter.string(
                        from: hours > 0 ? DateComponents(hour: hours) : DateComponents(minute: 30)
                    ) ?? ""
                )
            }
            .share(replay: 1)

        fullScreenEventAlertRangeLabel = fullScreenEventAlertRange
            .repeat(when: calendarChangeObservable)
            .map { minutes in
                let dateFormatter = DateComponentsFormatter()
                dateFormatter.calendar = dateProvider.calendar
                dateFormatter.unitsStyle = .full

                return Strings.Formatter.Date.Relative.in(
                    dateFormatter.string(
                        from: DateComponents(minute: minutes)
                    ) ?? ""
                )
            }
            .share(replay: 1)

        highlightedWeekdaysOptions = Observable
            .combineLatest(highlightedWeekdays, firstWeekday)
            .repeat(when: localeChangeObservable)
            .map { highlightedWeekdays, firstWeekday in
                let calendar = dateProvider.calendar
                return (firstWeekday ..< firstWeekday + 7)
                    .map {
                        let weekDay = ($0 - 1) % 7
                        return WeekDay(
                            title: calendar.veryShortWeekdaySymbols[weekDay],
                            isHighlighted: highlightedWeekdays.contains(weekDay),
                            index: weekDay
                        )
                    }
            }
            .share(replay: 1)

        futureEventsStepperLabel = futureEventsDays
            .repeat(when: calendarChangeObservable)
            .map { days in
                let dateFormatter = DateComponentsFormatter()
                dateFormatter.calendar = dateProvider.calendar
                dateFormatter.unitsStyle = .full

                return Strings.Formatter.Date.Relative.in(
                    dateFormatter.string(
                        from: DateComponents(day: days)
                    ) ?? ""
                )
            }
            .share(replay: 1)

        popoverMaterial = popoverTransparency.map(PopoverMaterial.init(transparency:))

        autoCheckForUpdates
            .debounce(.seconds(5), scheduler: scheduler)
            .bind { enabled in
                Task { @MainActor in
                    if enabled {
                        autoUpdater.start()
                    } else {
                        autoUpdater.stop()
                    }
                }
            }
            .disposed(by: disposeBag)

        eventTitleParserLanguageOptions = EventTitleParserLanguage.allCases.compactMap {
            let title = switch $0 {
                case .universal:
                    Strings.Settings.Events.NaturalLanguageInput.universal
                default:
                    dateProvider.calendar.locale?.localizedString(forLanguageCode: $0.rawValue)
            }
            guard let title else {
                return nil
            }
            return .init(language: $0, title: title)
        }
    }

    func windowDidBecomeKey() {
        autoLauncher.syncStatus()
    }

    func mapBlackListViewModel() -> MapBlackListViewModel {
        MapBlackListViewModel(localStorage: localStorage, scheduler: scheduler)
    }
}
