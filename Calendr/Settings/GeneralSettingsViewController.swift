//
//  GeneralSettingsViewController.swift
//  Calendr
//
//  Created by Paker on 28/01/21.
//

import Cocoa
import RxSwift

class GeneralSettingsViewController: NSViewController, SettingsUI {

    private let disposeBag = DisposeBag()

    private let viewModel: SettingsViewModel
    private weak var mapBlackListViewController: MapBlackListViewController?

    // Menu Bar
    private let autoLaunchCheckbox = Checkbox(title: Strings.Settings.MenuBar.autoLaunch)
    private let launchAgentCheckbox = Checkbox(title: Strings.Settings.MenuBar.launchAgent)
    private let showMenuBarIconCheckbox = Checkbox(title: Strings.Settings.MenuBar.showIcon)
    private let showMenuBarDateCheckbox = Checkbox(title: Strings.Settings.MenuBar.showDate)
    private let showMenuBarLunarDateCheckbox = Checkbox(title: Strings.Settings.MenuBar.showLunarDate)
    private let statusItemBackgroundLabel = Label(text: Strings.Settings.MenuBar.background)
    private let statusItemBackgroundDropdown = Dropdown()
    private let openOnHoverCheckbox = Checkbox(title: Strings.Settings.MenuBar.openOnHover)
    private let dockVisibilityLabel = Label(text: Strings.Settings.General.dockVisibility)
    private let dockVisibilityDropdown = Dropdown()
    private let iconStyleDropdown = Dropdown()
    private let dateFormatDropdown = Dropdown()
    private let dateFormatTextField = NSTextField()
    private lazy var dateFormatInputRow = NSStackView(views: [.spacer(width: 20), dateFormatTextField])
        .with(alignment: .centerY)

    // Next Event
    private let showNextEventCheckbox = Checkbox(title: Strings.Settings.NextEvent.showNextEvent)
    private let showNextEventTitleCheckbox = Checkbox(title: Strings.Settings.NextEvent.showNextEventTitle)
    private let nextEventRangeStepperLabel = Label()
    private let nextEventRangeStepper = NSStepper()
    private let nextEventGrabAttentionLabel = Label(text: Strings.Settings.NextEvent.grabAttention)
    private let nextEventFlashingCheckbox = Checkbox(title: Strings.Settings.NextEvent.GrabAttention.flashing)
    private let nextEventSoundCheckbox = Checkbox(title: Strings.Settings.NextEvent.GrabAttention.sound)
    private let nextEventAttentionStartAt5minCheckbox = Checkbox(title: Strings.Settings.NextEvent.GrabAttention.startAt5min)
    private let nextEventFullScreenCheckbox = Checkbox(title: Strings.Settings.NextEvent.showFullScreenAlert)
    private let nextEventFullScreenAlertRangeStepperLabel = Label()
    private let nextEventFullScreenAlertRangeStepper = NSStepper()

    // Calendar
    private let firstWeekdayPrev = ImageButton(image: Icons.Settings.prev)
    private let firstWeekdayNext = ImageButton(image: Icons.Settings.next)
    private let highlightedWeekdaysButtons = NSStackView()
    private let weekCountLabel = Label(text: Strings.Settings.Calendar.weekCount)
    private let weekCountStepperLabel = Label()
    private let weekCountStepper = NSStepper()
    private let showMonthOutlineCheckbox = Checkbox(title: Strings.Settings.Calendar.showMonthOutline)
    private let showWeekNumbersCheckbox = Checkbox(title: Strings.Settings.Calendar.showWeekNumbers)
    private let showLunarCalendarCheckbox = Checkbox(title: Strings.Settings.Calendar.showLunarCalendar)
    private let preserveSelectedDateCheckbox = Checkbox(title: Strings.Settings.Calendar.preserveSelectedDate)
    private let dateHoverOptionCheckbox = Checkbox(title: Strings.Settings.Calendar.dateHoverOption)
    private let eventDotsLabel = Label(text: Strings.Settings.Calendar.eventDots)
    private let eventDotsDropdown = Dropdown()

    // Events
    private let showMapCheckbox = Checkbox(title: Strings.Settings.Events.showMap)
    private let mapBlacklistButton = ImageButton(image: Icons.Settings.blacklist)
    private let showFinishedEventsCheckbox = Checkbox(title: Strings.Settings.Events.showFinishedEvents)
    private let showOverdueCheckbox = Checkbox(title: Strings.Settings.Events.showOverdueReminders)
    private let showAllDayEventsCheckbox = Checkbox(title: Strings.Settings.Events.showAllDayEvents)
    private let showAllDayDetailsCheckbox = Checkbox(title: Strings.Settings.Events.showAllDayDetails)
    private let forceLocalTimeZoneCheckbox = Checkbox(title: Strings.Settings.Events.forceLocalTimeZone)
    private let showEventListSummaryCheckbox = Checkbox(title: Strings.Settings.Events.showEventListSummary)
    private let naturalLanguageEventInputCheckbox = Checkbox(title: Strings.Settings.Events.naturalLanguageInput)
    private let naturalLanguageEventInputDropdown = Dropdown()
    private let futureEventsLabel = Label(text: Strings.Settings.Events.showFutureEvents)
    private let futureEventsStepperLabel = Label()
    private let futureEventsStepper = NSStepper()

    init(viewModel: SettingsViewModel) {

        self.viewModel = viewModel

        super.init(nibName: nil, bundle: nil)

        setUpBindings()
    }

    override func viewDidLoad() {

        super.viewDidLoad()

        installSections([
            makeSection(title: Strings.Settings.menuBar, content: menuBarContent),
            makeSection(title: Strings.Settings.calendar, content: calendarContent),
            makeSection(title: Strings.Settings.nextEvent, content: nextEventContent),
            makeSection(title: Strings.Settings.events, content: eventsContent)
        ])

        iconStyleDropdown.height(equalTo: showMenuBarIconCheckbox)
    }

    private lazy var menuBarContent: NSView = {

        dateFormatDropdown.isBordered = false
        dateFormatDropdown.setContentHuggingPriority(.required, for: .horizontal)

        dateFormatTextField.placeholderString = viewModel.dateFormatPlaceholder
        dateFormatTextField.bezelStyle = .roundedBezel
        dateFormatTextField.refusesFirstResponder = true
        dateFormatTextField.focusRingType = .none
        dateFormatTextField.cell?.isScrollable = true

        iconStyleDropdown.isBordered = false
        iconStyleDropdown.setContentHuggingPriority(.required, for: .horizontal)

        statusItemBackgroundDropdown.isBordered = false
        statusItemBackgroundDropdown.setContentHuggingPriority(.required, for: .horizontal)

        dockVisibilityDropdown.isBordered = false
        dockVisibilityDropdown.setContentHuggingPriority(.required, for: .horizontal)

        let launchAgentTooltip = makeToolTip(
            Strings.Settings.MenuBar.launchAgentTooltip
        ).disposed(by: disposeBag)

        let launchAgentRow = NSStackView(views: [launchAgentCheckbox, launchAgentTooltip])
            .with(alignment: .centerY)
            .with(spacing: 6)
        let iconRow = makeSettingRow([showMenuBarIconCheckbox, .spacer, iconStyleDropdown])
        let dateRow = makeSettingRow([showMenuBarDateCheckbox, .spacer, dateFormatDropdown])
        let lunarDateRow = NSStackView(views: [.spacer(width: 20), showMenuBarLunarDateCheckbox])
            .with(alignment: .centerY)
        let backgroundRow = makeSettingRow([statusItemBackgroundLabel, .spacer, statusItemBackgroundDropdown])
        let dockRow = makeSettingRow([dockVisibilityLabel, .spacer, dockVisibilityDropdown])

        let stack = NSStackView(views: [
            autoLaunchCheckbox,
            launchAgentRow,
            openOnHoverCheckbox,
            iconRow,
            dateRow,
            dateFormatInputRow,
            lunarDateRow,
            backgroundRow,
            dockRow,
        ])
        .with(orientation: .vertical)
        .with(alignment: .leading)
        .with(spacing: 10)

        stretchArrangedSubviews(in: stack, matching: [iconRow, dateRow, dateFormatInputRow, backgroundRow, dockRow])
        return stack
    }()

    private lazy var nextEventContent: NSView = {

        // Next event range

        nextEventRangeStepper.minValue = 0
        nextEventRangeStepper.maxValue = 24 * 7
        nextEventRangeStepper.valueWraps = false
        nextEventRangeStepper.refusesFirstResponder = true
        nextEventRangeStepper.focusRingType = .none

        nextEventRangeStepperLabel.font = .systemFont(ofSize: 13)

        // Next event full screen alert range

        nextEventFullScreenAlertRangeStepper.minValue = 0
        nextEventFullScreenAlertRangeStepper.maxValue = 60
        nextEventFullScreenAlertRangeStepper.valueWraps = false
        nextEventFullScreenAlertRangeStepper.refusesFirstResponder = true
        nextEventFullScreenAlertRangeStepper.focusRingType = .none

        nextEventFullScreenAlertRangeStepperLabel.font = .systemFont(ofSize: 13)

        let showNextEventStack = makeSettingRow([showNextEventCheckbox, .spacer, nextEventRangeStepperLabel, nextEventRangeStepper])

        let nextEventFullScreenStack = makeSettingRow(
            [nextEventFullScreenCheckbox, .spacer, nextEventFullScreenAlertRangeStepperLabel, nextEventFullScreenAlertRangeStepper]
        )

        let grabAttentionStack = NSStackView(views: [nextEventFlashingCheckbox, nextEventSoundCheckbox, nextEventAttentionStartAt5minCheckbox])
            .with(alignment: .centerY)
            .with(spacing: 16)
            .with(insets: .init(left: 20))

        let stack = NSStackView(views: [
            showNextEventStack,
            showNextEventTitleCheckbox,
            nextEventFullScreenStack,
            nextEventGrabAttentionLabel,
            grabAttentionStack
        ])
        .with(orientation: .vertical)
        .with(alignment: .leading)
        .with(spacing: 10)

        stretchArrangedSubviews(in: stack, matching: [showNextEventStack, nextEventFullScreenStack])
        return stack
    }()

    private lazy var calendarContent: NSView = {

        firstWeekdayPrev.setContentHuggingPriority(.required, for: .horizontal)
        firstWeekdayNext.setContentHuggingPriority(.required, for: .horizontal)

        highlightedWeekdaysButtons.distribution = .fillEqually
        highlightedWeekdaysButtons.spacing = 6

        eventDotsDropdown.isBordered = false
        eventDotsDropdown.setContentHuggingPriority(.required, for: .horizontal)

        weekCountStepper.minValue = 6
        weekCountStepper.maxValue = 10
        weekCountStepper.valueWraps = false
        weekCountStepper.refusesFirstResponder = true
        weekCountStepper.focusRingType = .none

        let weekdayRow = NSStackView(views: [firstWeekdayPrev, highlightedWeekdaysButtons, firstWeekdayNext])
            .with(alignment: .centerY)
            .with(spacing: 8)
        let weekCountRow = makeSettingRow([weekCountLabel, .spacer, weekCountStepperLabel, weekCountStepper])
        let eventDotsRow = makeSettingRow([eventDotsLabel, .spacer, eventDotsDropdown])

        let stack = NSStackView(views: [
            weekdayRow,
            showMonthOutlineCheckbox,
            showWeekNumbersCheckbox,
            showLunarCalendarCheckbox,
            preserveSelectedDateCheckbox,
            dateHoverOptionCheckbox,
            weekCountRow,
            eventDotsRow
        ])
        .with(orientation: .vertical)
        .with(alignment: .leading)
        .with(spacing: 10)
        .with(spacing: 16, after: weekdayRow)
        .with(spacing: 16, after: dateHoverOptionCheckbox)

        stretchArrangedSubviews(in: stack, matching: [weekdayRow, weekCountRow, eventDotsRow])
        return stack
    }()

    private lazy var eventsContent: NSView = {

        naturalLanguageEventInputDropdown.isBordered = false
        naturalLanguageEventInputDropdown.setContentHuggingPriority(.required, for: .horizontal)

        // Future events range

        futureEventsStepper.minValue = 0
        futureEventsStepper.maxValue = 31
        futureEventsStepper.valueWraps = false
        futureEventsStepper.refusesFirstResponder = true
        futureEventsStepper.focusRingType = .none

        futureEventsStepperLabel.font = .systemFont(ofSize: 13)

        let naturalLanguageRow = makeSettingRow([naturalLanguageEventInputCheckbox, .spacer, naturalLanguageEventInputDropdown])
        let showMapRow = NSStackView(views: [showMapCheckbox, mapBlacklistButton])
            .with(alignment: .centerY)
            .with(spacing: 6)
        let futureEventsStack = makeSettingRow([futureEventsLabel, .spacer, futureEventsStepperLabel, futureEventsStepper])

        let stack = NSStackView(views: [
            naturalLanguageRow,
            showMapRow,
            showFinishedEventsCheckbox,
            showOverdueCheckbox,
            showAllDayEventsCheckbox,
            showAllDayDetailsCheckbox,
            forceLocalTimeZoneCheckbox,
            showEventListSummaryCheckbox,
            futureEventsStack
        ])
        .with(orientation: .vertical)
        .with(alignment: .leading)
        .with(spacing: 10)

        stretchArrangedSubviews(in: stack, matching: [naturalLanguageRow, futureEventsStack])
        return stack
    }()

    private func setUpBindings() {
        setUpMenuBar()
        setUpNextEvent()
        setUpCalendar()
        setUpEvents()
    }

    private func setUpMenuBar() {

        bind(
            control: autoLaunchCheckbox,
            observable: viewModel.autoLaunch,
            observer: viewModel.toggleAutoLaunch
        )
        .disposed(by: disposeBag)

        bind(
            control: launchAgentCheckbox,
            observable: viewModel.launchAgent,
            observer: viewModel.toggleLaunchAgent
        )
        .disposed(by: disposeBag)

        bind(
            control: showMenuBarIconCheckbox,
            observable: viewModel.showStatusItemIcon,
            observer: viewModel.toggleStatusItemIcon
        )
        .disposed(by: disposeBag)

        setUpIconStyle()

        bind(
            control: showMenuBarDateCheckbox,
            observable: viewModel.showStatusItemDate,
            observer: viewModel.toggleStatusItemDate
        )
        .disposed(by: disposeBag)

        bind(
            control: showMenuBarLunarDateCheckbox,
            observable: viewModel.showStatusItemLunarDate,
            observer: viewModel.toggleStatusItemLunarDate
        )
        .disposed(by: disposeBag)

        viewModel.showStatusItemDate
            .bind(to: showMenuBarLunarDateCheckbox.rx.isEnabled)
            .disposed(by: disposeBag)

        setUpDateFormat()

        setUpStatusItemBackgroundStyle()
        setUpDockVisibility()

        bind(
            control: openOnHoverCheckbox,
            observable: viewModel.openOnHover,
            observer: viewModel.toggleOpenOnHover
        )
        .disposed(by: disposeBag)
    }

    private func setUpNextEvent() {

        bind(
            control: showNextEventCheckbox,
            observable: viewModel.showEventStatusItem,
            observer: viewModel.toggleEventStatusItem
        )
        .disposed(by: disposeBag)

        bind(
            control: showNextEventTitleCheckbox,
            observable: viewModel.showEventStatusItemTitle,
            observer: viewModel.toggleEventStatusItemTitle
        )
        .disposed(by: disposeBag)

        setUpNextEventRangeStepper()

        bind(
            control: nextEventFlashingCheckbox,
            observable: viewModel.eventStatusItemFlashing,
            observer: viewModel.toggleEventStatusItemFlashing
        )
        .disposed(by: disposeBag)

        bind(
            control: nextEventSoundCheckbox,
            observable: viewModel.eventStatusItemSound,
            observer: viewModel.toggleEventStatusItemSound
        )
        .disposed(by: disposeBag)

        bind(
            control: nextEventAttentionStartAt5minCheckbox,
            observable: viewModel.eventStatusItemAttentionStartAt5min,
            observer: viewModel.toggleEventStatusItemAttentionStartAt5min
        )
        .disposed(by: disposeBag)

        bind(
            control: nextEventFullScreenCheckbox,
            observable: viewModel.showFullScreenEvent,
            observer: viewModel.toggleFullScreenEvent
        )
        .disposed(by: disposeBag)

        setUpFullScreenEventAlertRangeStepper()
    }

    private func setUpNextEventRangeStepper() {

        let rangeStepperProperty = nextEventRangeStepper.rx.controlProperty(
            getter: \.integerValue,
            setter: { $0.integerValue = $1 }
        )

        viewModel.eventStatusItemCheckRange
            .bind(to: rangeStepperProperty)
            .disposed(by: disposeBag)

        rangeStepperProperty
            .bind(to: viewModel.eventStatusItemCheckRangeObserver)
            .disposed(by: disposeBag)

        viewModel.eventStatusItemCheckRangeLabel
            .bind(to: nextEventRangeStepperLabel.rx.text)
            .disposed(by: disposeBag)
    }

    private func setUpFullScreenEventAlertRangeStepper() {

        let rangeStepperProperty = nextEventFullScreenAlertRangeStepper.rx.controlProperty(
            getter: \.integerValue,
            setter: { $0.integerValue = $1 }
        )

        viewModel.fullScreenEventAlertRange
            .bind(to: rangeStepperProperty)
            .disposed(by: disposeBag)

        rangeStepperProperty
            .bind(to: viewModel.fullScreenEventAlertRangeObserver)
            .disposed(by: disposeBag)

        viewModel.fullScreenEventAlertRangeLabel
            .bind(to: nextEventFullScreenAlertRangeStepperLabel.rx.text)
            .disposed(by: disposeBag)
    }

    private func setUpIconStyle() {

        let iconStyleControl = iconStyleDropdown.rx.controlProperty(
            getter: \.indexOfSelectedItem,
            setter: { $0.selectItem(at: $1) }
        )

        Observable.combineLatest(
            viewModel.iconStyleOptions, iconStyleControl.skip(1)
        )
        .map { $0[$1].style }
        .bind(to: viewModel.statusItemIconStyleObserver)
        .disposed(by: disposeBag)

        Observable.combineLatest(
            viewModel.iconStyleOptions, viewModel.statusItemIconStyle
        )
        .bind { [dropdown = iconStyleDropdown] options, iconStyle in
            let menu = NSMenu()
            let width = options.map(\.image.size.width).reduce(0, max)
            for option in options {
                let item = NSMenuItem()
                item.title = " "
                item.image = option.image.with(padding: .init(x: (width - option.image.size.width) / 2, y: 0))
                menu.addItem(item)
            }
            dropdown.menu = menu
            dropdown.selectItem(at: options.firstIndex(where: { $0.style == iconStyle }) ?? 0)
        }
        .disposed(by: disposeBag)

        viewModel.showStatusItemIcon
            .map(!)
            .bind(to: iconStyleDropdown.rx.isHidden)
            .disposed(by: disposeBag)
    }

    private func setUpStatusItemBackgroundStyle() {

        let options = StatusItemBackgroundStyle.allCases
        statusItemBackgroundDropdown.addItems(withTitles: options.map { "\($0.title) " })

        let backgroundStyleControl = statusItemBackgroundDropdown.rx.controlProperty(
            getter: \.indexOfSelectedItem,
            setter: { $0.selectItem(at: $1) }
        )

        backgroundStyleControl
            .skip(1)
            .map { options[$0] }
            .bind(to: viewModel.statusItemBackgroundStyleObserver)
            .disposed(by: disposeBag)

        viewModel.statusItemBackgroundStyle
            .compactMap(options.firstIndex(of:))
            .bind(to: backgroundStyleControl)
            .disposed(by: disposeBag)
    }

    private func setUpDockVisibility() {

        let options = DockVisibilityMode.allCases
        dockVisibilityDropdown.addItems(withTitles: options.map { "\($0.title) " })

        let dockVisibilityControl = dockVisibilityDropdown.rx.controlProperty(
            getter: \.indexOfSelectedItem,
            setter: { $0.selectItem(at: $1) }
        )

        dockVisibilityControl
            .skip(1)
            .map { options[$0] }
            .bind(to: viewModel.dockVisibilityModeObserver)
            .disposed(by: disposeBag)

        viewModel.dockVisibilityMode
            .compactMap(options.firstIndex(of:))
            .bind(to: dockVisibilityControl)
            .disposed(by: disposeBag)
    }

    private func setUpDateFormat() {

        let dateFormatControl = dateFormatDropdown.rx.controlProperty(
            getter: \.indexOfSelectedItem,
            setter: { $0.selectItem(at: $1) }
        )

        Observable.combineLatest(
            viewModel.dateFormatOptions, dateFormatControl.skip(1)
        )
        .compactMap { $0[safe: $1]?.style }
        .bind(to: viewModel.statusItemDateStyleObserver)
        .disposed(by: disposeBag)

        Observable.combineLatest(
            viewModel.dateFormatOptions, viewModel.statusItemDateStyle
        )
        .bind { [dropdown = dateFormatDropdown] options, dateStyle in
            dropdown.removeAllItems()
            dropdown.addItems(withTitles: options.map { "\($0.title) " })
            dropdown.selectItem(at: dateStyle.isCustom ? dropdown.numberOfItems - 1: options.firstIndex(where: { $0.style == dateStyle }) ?? 0)
        }
        .disposed(by: disposeBag)

        viewModel.showStatusItemDate
            .bind(to: dateFormatDropdown.rx.isEnabled)
            .disposed(by: disposeBag)

        viewModel.showStatusItemDate
            .bind(to: dateFormatTextField.rx.isEnabled)
            .disposed(by: disposeBag)

        viewModel.isDateFormatInputVisible
            .map(!)
            .bind(to: dateFormatInputRow.rx.isHidden)
            .disposed(by: disposeBag)

        viewModel.isDateFormatInputVisible
            .map(true)
            .bind(to: view.rx.needsLayout)
            .disposed(by: disposeBag)

        viewModel.isDateFormatInputVisible
            .skip(1)
            .matching(true)
            .bind(to: dateFormatTextField.rx.hasFocus)
            .disposed(by: disposeBag)

        dateFormatTextField.rx.text
            .skip(1)
            .skipNil()
            .bind(to: viewModel.statusItemDateFormatObserver)
            .disposed(by: disposeBag)

        viewModel.statusItemDateFormat
            .bind(to: dateFormatTextField.rx.text)
            .disposed(by: disposeBag)
    }

    private func setUpEventDots() {

        let eventDotsControl = eventDotsDropdown.rx.controlProperty(
            getter: \.indexOfSelectedItem,
            setter: { $0.selectItem(at: $1) }
        )

        let options = EventDotsStyle.allCases
        eventDotsDropdown.addItems(withTitles: options.map { "\($0.title) " })

        eventDotsControl
            .skip(1)
            .map { options[$0] }
            .bind(to: viewModel.eventDotsStyleObserver)
            .disposed(by: disposeBag)

        viewModel.eventDotsStyle
            .compactMap(options.firstIndex(of:))
            .bind(to: eventDotsControl)
            .disposed(by: disposeBag)
    }

    private func setUpCalendar() {

        setUpfirstWeekday()
        setUpHighlightedWeekdays()
        setUpWeekCountStepper()

        bind(
            control: showMonthOutlineCheckbox,
            observable: viewModel.showMonthOutline,
            observer: viewModel.toggleMonthOutline
        )
        .disposed(by: disposeBag)

        bind(
            control: showWeekNumbersCheckbox,
            observable: viewModel.showWeekNumbers,
            observer: viewModel.toggleWeekNumbers
        )
        .disposed(by: disposeBag)

        bind(
            control: showLunarCalendarCheckbox,
            observable: viewModel.showLunarCalendar,
            observer: viewModel.toggleLunarCalendar
        )
        .disposed(by: disposeBag)

        bind(
            control: preserveSelectedDateCheckbox,
            observable: viewModel.preserveSelectedDate,
            observer: viewModel.togglePreserveSelectedDate
        )
        .disposed(by: disposeBag)

        bind(
            control: dateHoverOptionCheckbox,
            observable: viewModel.dateHoverOption,
            observer: viewModel.toggleDateHoverOption
        )
        .disposed(by: disposeBag)

        setUpEventDots()
    }

    private func setUpWeekCountStepper() {

        let rangeStepperProperty = weekCountStepper.rx.controlProperty(
            getter: \.integerValue,
            setter: { $0.integerValue = $1 }
        )

        viewModel.weekCount
            .bind(to: rangeStepperProperty)
            .disposed(by: disposeBag)

        rangeStepperProperty
            .bind(to: viewModel.weekCountObserver)
            .disposed(by: disposeBag)

        viewModel.weekCount.map(\.description)
            .bind(to: weekCountStepperLabel.rx.text)
            .disposed(by: disposeBag)
    }

    private func setUpfirstWeekday() {

        firstWeekdayPrev.rx.tap
            .bind(to: viewModel.firstWeekdayPrevObserver)
            .disposed(by: disposeBag)

        firstWeekdayNext.rx.tap
            .bind(to: viewModel.firstWeekdayNextObserver)
            .disposed(by: disposeBag)
    }

    private func makeWeekDayButton(weekDay: WeekDay) -> DisposableWrapper<NSButton> {

        let button = CursorButton(cursor: .pointingHand)
        button.title = weekDay.title
        button.font = .monospacedSystemFont(ofSize: 11, weight: .semibold)
        button.refusesFirstResponder = true
        button.bezelStyle = .accessoryBar
        button.setButtonType(.pushOnPushOff)

        let disposable = bind(
            control: button,
            observable: viewModel.highlightedWeekdays.map { $0.contains(weekDay.index) },
            observer: viewModel.toggleHighlightedWeekday.mapObserver { _ in weekDay.index }
        )

        return .init(value: button, disposable: disposable)
    }

    private func setUpHighlightedWeekdays() {

        var weekDaysDisposeBag: DisposeBag!

        viewModel.highlightedWeekdaysOptions
            .distinctUntilChanged { $0.map(\.title) }
            .map { [weak self] in
                weekDaysDisposeBag = DisposeBag()
                return $0.compactMap {
                    self?.makeWeekDayButton(weekDay: $0).disposed(by: weekDaysDisposeBag)
                }
            }
            .bind(to: highlightedWeekdaysButtons.rx.arrangedSubviews)
            .disposed(by: disposeBag)
    }

    private func setUpEvents() {

        setUpNaturalLanguageInput()

        setUpFutureEventsStepper()

        mapBlacklistButton.rx.tap.bind { [weak self] in
            guard let self else { return }

            if let existing = mapBlackListViewController {
                existing.presentWindow()
                return
            }

            let controller = MapBlackListViewController(
                viewModel: viewModel.mapBlackListViewModel()
            )
            mapBlackListViewController = controller
            controller.presentWindow()
        }
        .disposed(by: disposeBag)

        bind(
            control: showMapCheckbox,
            observable: viewModel.showMap,
            observer: viewModel.toggleMap
        )
        .disposed(by: disposeBag)

        bind(
            control: showFinishedEventsCheckbox,
            observable: viewModel.showPastEvents,
            observer: viewModel.togglePastEvents
        )
        .disposed(by: disposeBag)

        bind(
            control: showOverdueCheckbox,
            observable: viewModel.showOverdueReminders,
            observer: viewModel.toggleOverdueReminders
        )
        .disposed(by: disposeBag)

        bind(
            control: showAllDayEventsCheckbox,
            observable: viewModel.showAllDayEvents,
            observer: viewModel.toggleAllDayEvents
        )
        .disposed(by: disposeBag)

        viewModel.showAllDayEvents
            .bind(to: showAllDayDetailsCheckbox.rx.isEnabled)
            .disposed(by: disposeBag)

        bind(
            control: showAllDayDetailsCheckbox,
            observable: viewModel.showAllDayDetails,
            observer: viewModel.toggleAllDayDetails
        )
        .disposed(by: disposeBag)

        bind(
            control: forceLocalTimeZoneCheckbox,
            observable: viewModel.forceLocalTimeZone,
            observer: viewModel.toggleForceLocalTimeZone
        )
        .disposed(by: disposeBag)

        bind(
            control: showEventListSummaryCheckbox,
            observable: viewModel.showEventListSummary,
            observer: viewModel.toggleEventListSummary
        )
        .disposed(by: disposeBag)
    }

    private func setUpNaturalLanguageInput() {

        bind(
            control: naturalLanguageEventInputCheckbox,
            observable: viewModel.naturalLanguageEventInputEnabled,
            observer: viewModel.toggleNaturalLanguageEventInput
        )
        .disposed(by: disposeBag)

        let languageControl = naturalLanguageEventInputDropdown.rx.controlProperty(
            getter: \.indexOfSelectedItem,
            setter: { $0.selectItem(at: $1) }
        )

        let options = viewModel.eventTitleParserLanguageOptions
        naturalLanguageEventInputDropdown.addItems(withTitles: options.map { "\($0.title) " })

        languageControl
            .skip(1)
            .compactMap { options[$0].language }
            .bind(to: viewModel.naturalLanguageEventInputLanguageObserver)
            .disposed(by: disposeBag)

        viewModel.naturalLanguageEventInputLanguage
            .compactMap(options.map(\.language).firstIndex(of:))
            .bind(to: languageControl)
            .disposed(by: disposeBag)
    }

    private func setUpFutureEventsStepper() {

        let rangeStepperProperty = futureEventsStepper.rx.controlProperty(
            getter: \.integerValue,
            setter: { $0.integerValue = $1 }
        )

        viewModel.futureEventsDays
            .bind(to: rangeStepperProperty)
            .disposed(by: disposeBag)

        rangeStepperProperty
            .bind(to: viewModel.futureEventsDaysObserver)
            .disposed(by: disposeBag)

        viewModel.futureEventsStepperLabel
            .bind(to: futureEventsStepperLabel.rx.text)
            .disposed(by: disposeBag)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
