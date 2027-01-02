//
//  CalendarListViewController.swift
//  Calendr
//
//  Created by Paker on 28/01/21.
//

import Cocoa
import RxSwift

enum CalendarListSource {
    case settings
    case menu
}

class CalendarListViewController: NSViewController, SettingsUI {

    private let pickerDisposeBag = DisposeBag()
    private var itemsDisposeBag: DisposeBag!

    private let viewModel: CalendarListViewModel
    private let calendarMirror: CalendarMirrorControlling?

    private let contentStackView = NSStackView(.vertical)

    private let source: CalendarListSource

    private lazy var importEnabledCheckbox = Checkbox(title: Strings.Settings.CalendarMirror.importEnable)
    private lazy var importCalendarsStack = NSStackView(.vertical)
    private lazy var importEmptyLabel = Label(
        text: Strings.Settings.CalendarMirror.importNoCalendars,
        font: .systemFont(ofSize: 11.5),
        color: .secondaryLabelColor
    )
    private lazy var mirrorEnabledCheckbox = Checkbox(title: Strings.Settings.CalendarMirror.enable)
    private lazy var mirrorIncludeEventsCheckbox = Checkbox(title: Strings.Settings.CalendarMirror.includeEvents)
    private lazy var mirrorTargetDropdown = Dropdown()
    private lazy var mirrorCreateButton = NSButton(
        title: Strings.Settings.CalendarMirror.createDedicated,
        target: self,
        action: #selector(handleCreateMirrorCalendar)
    )
    private lazy var mirrorSyncButton = NSButton(
        title: Strings.Settings.CalendarMirror.syncNow,
        target: self,
        action: #selector(handleMirrorSyncNow)
    )
    private lazy var mirrorPrivacyButton = NSButton(
        title: Strings.Settings.CalendarMirror.openPrivacy,
        target: self,
        action: #selector(handleOpenCalendarPrivacy)
    )
    private lazy var mirrorStatusLabel = Label(text: Strings.Settings.CalendarMirror.statusDisabled)
    private var mirrorCalendarChoices: [MirrorTargetCalendar] = []
    private var importCalendarChoices: [ExternalCalendarDescriptor] = []
    private var mirrorCardView: NSView?

    init(
        viewModel: CalendarListViewModel,
        source: CalendarListSource,
        calendarMirror: CalendarMirrorControlling? = nil
    ) {

        self.viewModel = viewModel
        self.source = source
        self.calendarMirror = calendarMirror

        super.init(nibName: nil, bundle: nil)

        setUpBindings()
    }

    override func viewDidLoad() {

        super.viewDidLoad()

        if source == .settings {
            contentStackView.spacing = 12
            contentStackView.alignment = .leading
            view.addSubview(contentStackView)
            contentStackView.edges(equalTo: view)
            return
        }

        let scrollView = NSScrollView()

        view.addSubview(scrollView)

        scrollView.edges(equalTo: view, margins: .init(right: 4))

        scrollView.scrollerStyle = .overlay
        scrollView.drawsBackground = false
        scrollView.documentView = contentStackView.forAutoLayout()

        scrollView.contentView.edges(equalTo: scrollView)
        scrollView.contentView.top(equalTo: contentStackView)
        scrollView.contentView.leading(equalTo: contentStackView)
        scrollView.contentView.trailing(equalTo: contentStackView)

        scrollView.contentView.height(equalTo: contentStackView, priority: .dragThatCanResizeWindow)
        scrollView.contentView.height(lessThanOrEqualTo: 500)

        view.width(equalTo: 250)
        contentStackView.edgeInsets = .init(16)
        contentStackView.spacing = 16
    }

    override func viewWillAppear() {

        super.viewWillAppear()

        if source == .menu { contentStackView.scrollTop() }
        if source == .settings { calendarMirror?.refreshCalendarList() }
    }

    override func viewDidAppear() {

        super.viewDidAppear()

        if source == .menu { contentStackView.showVerticalScroller() }
    }

    private func setUpBindings() {

        Observable
            .combineLatest(
                viewModel.calendars,
                viewModel.showNextEvent
            )
            .observe(on: MainScheduler.instance)
            .compactMap { [weak self] calendars, showNextEvent -> [NSView]? in
                guard let self else { return nil }

                itemsDisposeBag = DisposeBag()

                return calendars.groupedByAccount()
                    .map { section in
                        self.makeCalendarSection(
                            title: section.account.title,
                            calendars: section.calendars,
                            showNextEvent: showNextEvent
                        )
                    }
            }
            .bind { [weak self] sections in
                guard let self else { return }
                contentStackView.arrangedSubviews.forEach { $0.removeFromSuperview() }
                if source == .settings, calendarMirror != nil {
                    let mirrorCard = mirrorCardView ?? makeCalendarMirrorCard()
                    mirrorCardView = mirrorCard
                    contentStackView.addArrangedSubview(mirrorCard)
                }
                sections.forEach(contentStackView.addArrangedSubview)
                if source == .settings {
                    stretchArrangedSubviews(in: contentStackView)
                }
            }
            .disposed(by: pickerDisposeBag)

        if source == .settings, let calendarMirror {
            bindCalendarMirror(calendarMirror)
        }
    }

    private func makeCalendarMirrorCard() -> NSView {
        let heading = Label(text: Strings.Settings.CalendarMirror.sectionTitle, font: .systemFont(ofSize: 13, weight: .semibold))
        let subtitle = Label(text: Strings.Settings.CalendarMirror.subtitle, font: .systemFont(ofSize: 11.5), color: .secondaryLabelColor)
        subtitle.lineBreakMode = .byWordWrapping
        subtitle.maximumNumberOfLines = 0
        subtitle.preferredMaxLayoutWidth = 0
        subtitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        // Inbound section (Apple Calendar -> Margin)
        let inboundHeading = Label(
            text: Strings.Settings.CalendarMirror.importSectionTitle,
            font: .systemFont(ofSize: 11.5, weight: .semibold),
            color: .secondaryLabelColor
        )
        importEnabledCheckbox.target = self
        importEnabledCheckbox.action = #selector(handleImportEnabledToggle)
        importEnabledCheckbox.setAccessibilityIdentifier("settings.calendarMirror.importEnabled")

        importCalendarsStack.alignment = .leading
        importCalendarsStack.spacing = 6
        importCalendarsStack.edgeInsets = NSEdgeInsets(top: 2, left: 18, bottom: 2, right: 0)

        let divider = NSBox()
        divider.boxType = .separator

        // Outbound section (Margin -> Apple Calendar)
        let outboundHeading = Label(
            text: Strings.Settings.CalendarMirror.outboundSectionTitle,
            font: .systemFont(ofSize: 11.5, weight: .semibold),
            color: .secondaryLabelColor
        )

        mirrorEnabledCheckbox.target = self
        mirrorEnabledCheckbox.action = #selector(handleMirrorEnabledToggle)
        mirrorEnabledCheckbox.setAccessibilityIdentifier("settings.calendarMirror.enabled")

        mirrorIncludeEventsCheckbox.target = self
        mirrorIncludeEventsCheckbox.action = #selector(handleMirrorIncludeEventsToggle)
        mirrorIncludeEventsCheckbox.setAccessibilityIdentifier("settings.calendarMirror.includeEvents")

        mirrorTargetDropdown.target = self
        mirrorTargetDropdown.action = #selector(handleMirrorTargetSelected)
        mirrorTargetDropdown.setAccessibilityIdentifier("settings.calendarMirror.target")

        for button in [mirrorCreateButton, mirrorSyncButton, mirrorPrivacyButton] {
            button.bezelStyle = .rounded
            button.controlSize = .small
        }
        mirrorCreateButton.setAccessibilityIdentifier("settings.calendarMirror.create")
        mirrorSyncButton.setAccessibilityIdentifier("settings.calendarMirror.syncNow")
        mirrorPrivacyButton.setAccessibilityIdentifier("settings.calendarMirror.openPrivacy")
        mirrorPrivacyButton.isHidden = true

        mirrorStatusLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        mirrorStatusLabel.textColor = .secondaryLabelColor
        mirrorStatusLabel.setAccessibilityIdentifier("settings.calendarMirror.status")

        let targetLabel = Label(text: Strings.Settings.CalendarMirror.targetCalendar)
        let targetRow = makeSettingRow([targetLabel, .spacer, mirrorTargetDropdown, mirrorCreateButton])
        let statusRow = makeSettingRow([mirrorStatusLabel, .spacer, mirrorPrivacyButton, mirrorSyncButton])

        let content = makeFullWidthStack(
            [
                heading,
                subtitle,
                inboundHeading,
                importEnabledCheckbox,
                importCalendarsStack,
                divider,
                outboundHeading,
                mirrorEnabledCheckbox,
                targetRow,
                mirrorIncludeEventsCheckbox,
                statusRow
            ],
            spacing: 9
        )
        return makeCard(content)
    }

    private func bindCalendarMirror(_ mirror: CalendarMirrorControlling) {
        // Refresh EventKit calendar lists asynchronously off the main thread when
        // binding or when authorization transitions to an authorized state.
        let authTransition = mirror.status
            .map { status -> Bool in
                switch status {
                case .disabled, .needsPermission, .permissionDenied:
                    return false
                case .needsCalendar, .syncing, .synced, .failed:
                    return true
                }
            }
            .distinctUntilChanged()

        authTransition
            .filter { $0 }
            .observe(on: MainScheduler.instance)
            .bind { _ in
                mirror.refreshCalendarList()
            }
            .disposed(by: pickerDisposeBag)

        mirror.refreshCalendarList()

        Observable
            .combineLatest(
                mirror.isImportEnabled,
                mirror.importSourceIds,
                mirror.readableCalendarsStream
            )
            .observe(on: MainScheduler.instance)
            .bind { [weak self] importEnabled, importIds, readableCalendars in
                guard let self else { return }
                refreshImportCalendarChoices(
                    enabled: importEnabled,
                    selectedIds: Set(importIds),
                    calendars: readableCalendars
                )
            }
            .disposed(by: pickerDisposeBag)

        Observable
            .combineLatest(
                mirror.targetCalendarId,
                mirror.writableCalendars
            )
            .observe(on: MainScheduler.instance)
            .bind { [weak self] targetId, writableCalendars in
                guard let self else { return }
                refreshMirrorCalendarChoices(selectedId: targetId, calendars: writableCalendars)
            }
            .disposed(by: pickerDisposeBag)

        Observable
            .combineLatest(
                mirror.isEnabled,
                mirror.targetCalendarId,
                mirror.includeLocalEvents,
                mirror.isImportEnabled,
                mirror.status
            )
            .observe(on: MainScheduler.instance)
            .bind { [weak self] enabled, targetId, includeEvents, importEnabled, status in
                guard let self else { return }
                importEnabledCheckbox.state = importEnabled ? .on : .off
                mirrorEnabledCheckbox.state = enabled ? .on : .off
                mirrorIncludeEventsCheckbox.state = includeEvents ? .on : .off
                mirrorIncludeEventsCheckbox.isEnabled = enabled
                mirrorTargetDropdown.isEnabled = enabled
                mirrorCreateButton.isEnabled = enabled
                let canSync = (importEnabled || (enabled && targetId != nil)) && status != .syncing
                mirrorSyncButton.isEnabled = canSync
                mirrorPrivacyButton.isHidden = status != .permissionDenied
                mirrorStatusLabel.stringValue = Self.statusText(for: status)
            }
            .disposed(by: pickerDisposeBag)
    }

    private func refreshImportCalendarChoices(
        enabled: Bool,
        selectedIds: Set<String>,
        calendars: [ExternalCalendarDescriptor]
    ) {
        importCalendarsStack.arrangedSubviews.forEach {
            importCalendarsStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        importCalendarsStack.isHidden = !enabled
        guard enabled else { return }

        importCalendarChoices = calendars
        if importCalendarChoices.isEmpty {
            importCalendarsStack.addArrangedSubview(importEmptyLabel)
            return
        }

        for (idx, cal) in importCalendarChoices.enumerated() {
            let dot = NSView()
            dot.wantsLayer = true
            dot.layer?.cornerRadius = 4
            dot.layer?.backgroundColor = (MarginTheme.color(fromHex: cal.colorHex) ?? .systemBlue).cgColor
            dot.size(equalTo: CGSize(width: 8, height: 8))

            let label = cal.sourceTitle.isEmpty ? cal.title : "\(cal.title) (\(cal.sourceTitle))"
            let checkbox = Checkbox(title: label)
            checkbox.state = selectedIds.contains(cal.id) ? .on : .off
            checkbox.tag = idx
            checkbox.target = self
            checkbox.action = #selector(handleImportSourceToggle(_:))

            let row = NSStackView(views: [dot, checkbox])
                .with(alignment: .centerY)
                .with(spacing: 6)
            importCalendarsStack.addArrangedSubview(row)
        }
    }

    private func refreshMirrorCalendarChoices(selectedId: String?, calendars: [MirrorTargetCalendar]) {
        mirrorCalendarChoices = calendars
        mirrorTargetDropdown.removeAllItems()

        if mirrorCalendarChoices.isEmpty {
            let emptyItem = NSMenuItem(title: Strings.Settings.CalendarMirror.noCalendars, action: nil, keyEquivalent: "")
            mirrorTargetDropdown.menu?.addItem(emptyItem)
            mirrorTargetDropdown.selectItem(at: 0)
            return
        }

        let chooseItem = NSMenuItem(title: Strings.Settings.CalendarMirror.chooseCalendar, action: nil, keyEquivalent: "")
        mirrorTargetDropdown.menu?.addItem(chooseItem)
        var selectedItem: NSMenuItem?
        for calendar in mirrorCalendarChoices {
            let label = calendar.sourceTitle.isEmpty
                ? calendar.title
                : "\(calendar.title) (\(calendar.sourceTitle))"
            let item = NSMenuItem(title: label, action: nil, keyEquivalent: "")
            item.representedObject = calendar.id
            mirrorTargetDropdown.menu?.addItem(item)
            if calendar.id == selectedId {
                selectedItem = item
            }
        }

        if let selectedItem {
            mirrorTargetDropdown.select(selectedItem)
        } else {
            mirrorTargetDropdown.selectItem(at: 0)
        }
    }

    private static func statusText(for status: CalendarMirrorStatus) -> String {
        switch status {
        case .disabled:
            return Strings.Settings.CalendarMirror.statusDisabled
        case .needsPermission:
            return Strings.Settings.CalendarMirror.statusNeedsPermission
        case .permissionDenied:
            return Strings.Settings.CalendarMirror.permissionDenied
        case .needsCalendar:
            return Strings.Settings.CalendarMirror.statusNeedsCalendar
        case .syncing:
            return Strings.Settings.CalendarMirror.statusSyncing
        case .synced(let imported, let mirrored, let date):
            let formatter = DateFormatter()
            formatter.timeStyle = .short
            formatter.dateStyle = .none
            let time = formatter.string(from: date)
            if imported > 0 && mirrored > 0 {
                return Strings.Settings.CalendarMirror.statusSyncedBoth(imported, mirrored, time)
            } else if imported > 0 {
                return Strings.Settings.CalendarMirror.statusImported(imported, time)
            } else {
                return Strings.Settings.CalendarMirror.statusSynced(mirrored, time)
            }
        case .failed(let message):
            return Strings.Settings.CalendarMirror.statusFailed(message)
        }
    }

    @objc private func handleImportEnabledToggle() {
        let enabled = importEnabledCheckbox.state == .on
        Task { [weak self] in
            await self?.calendarMirror?.setImportEnabled(enabled)
        }
    }

    @objc private func handleImportSourceToggle(_ sender: NSButton) {
        let idx = sender.tag
        guard importCalendarChoices.indices.contains(idx) else { return }
        calendarMirror?.toggleImportSourceCalendar(importCalendarChoices[idx].id)
    }

    @objc private func handleMirrorEnabledToggle() {
        let enabled = mirrorEnabledCheckbox.state == .on
        Task { [weak self] in
            await self?.calendarMirror?.setEnabled(enabled)
        }
    }

    @objc private func handleMirrorIncludeEventsToggle() {
        calendarMirror?.setIncludeLocalEvents(mirrorIncludeEventsCheckbox.state == .on)
    }

    @objc private func handleMirrorTargetSelected() {
        let selectedId = mirrorTargetDropdown.selectedItem?.representedObject as? String
        calendarMirror?.selectTargetCalendar(selectedId)
    }

    @objc private func handleCreateMirrorCalendar() {
        guard let calendarMirror else { return }
        mirrorCreateButton.isEnabled = false
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.mirrorCreateButton.isEnabled = self.mirrorEnabledCheckbox.state == .on
            }
            do {
                _ = try await calendarMirror.createDedicatedMarginCalendar()
            } catch {
                NSAlert(error: error).runModal()
            }
        }
    }

    @objc private func handleMirrorSyncNow() {
        calendarMirror?.syncNow()
    }

    @objc private func handleOpenCalendarPrivacy() {
        NSWorkspace.shared.open(URL.privacySettings(for: .calendars))
    }

    private func makeCalendarSection(title: String, calendars: [CalendarModel], showNextEvent: Bool) -> NSView {

        let label = Label(text: title, font: .systemFont(ofSize: 11, weight: .semibold))
        label.textColor = .secondaryLabelColor

        let stackView = NSStackView(
            views: [
                [label],
                calendars.compactMap {
                    let calendarItem = makeCalendarItem($0)
                    return NSStackView(
                        views: [
                            .dummy,
                            calendarItem,
                            $0.isSubscribed ? makeCalendarItemSubscribedIcon() : nil,
                            .spacer,
                            source == .menu && showNextEvent ? makeCalendarItemNextEvent($0) : nil,
                            makeCalendarItemSettingsButton($0)
                        ]
                        .compact()
                    )
                    .with(alignment: .centerY)
                    .with(spacing: 4, after: calendarItem)
                }
            ].flatten()
        ).with(orientation: .vertical)

        if source == .settings {
            stackView.alignment = .leading
            stackView.spacing = 10
            label.font = .systemFont(ofSize: 13, weight: .semibold)
            label.textColor = .labelColor
            stretchArrangedSubviews(in: stackView)
            return makeCard(stackView)
        }
        return stackView
    }

    private func bindCalendarItem(
        button: NSButton,
        identifier: String,
        selected: Observable<[String]>,
        toggle: AnyObserver<String>
    ) {
        selected
            .map { $0.contains(identifier) ? .on : .off }
            .bind(to: button.rx.state)
            .disposed(by: itemsDisposeBag)

        button.rx.click
            .bind { toggle.onNext(identifier) }
            .disposed(by: itemsDisposeBag)
    }

    private func makeCalendarItem(_ calendar: CalendarModel) -> NSView {

        let checkbox = Checkbox(title: calendar.title)
        checkbox.setContentHuggingPriority(.required, for: .horizontal)
        checkbox.setContentCompressionResistancePriority(.required, for: .horizontal)

        Scaling.observable.bind {
            checkbox.setTitleColor(color: calendar.color, font: .systemFont(ofSize: 13 * $0))
        }
        .disposed(by: itemsDisposeBag)

        bindCalendarItem(
            button: checkbox,
            identifier: calendar.id,
            selected: viewModel.enabledCalendars,
            toggle: viewModel.toggleCalendar
        )

        return checkbox
    }

    private func makeCalendarItemSubscribedIcon() -> NSView {
        let imageView = NSImageView(image: Icons.CalendarList.subscribed.with(scale: .small))
        imageView.contentTintColor = .secondaryLabelColor
        return imageView
    }

    private func makeCalendarItemNextEvent(_ calendar: CalendarModel) -> NSView {

        let selectedIcon = Icons.CalendarList.nextEventEnabled.with(pointSize: 11)
        let unselectedIcon = Icons.CalendarList.nextEventSilenced.with(pointSize: 11)
        let button = ImageButton()
        button.setButtonType(.toggle)

        view.rx.updateLayer
            .startWith(())
            .map { unselectedIcon.with(color: .secondaryLabelColor) }
            .bind(to: button.rx.image)
            .disposed(by: itemsDisposeBag)

        view.rx.updateLayer
            .startWith(())
            .map { selectedIcon.with(color: .textColor) }
            .bind(to: button.rx.alternateImage)
            .disposed(by: itemsDisposeBag)

        bindCalendarItem(
            button: button,
            identifier: calendar.id,
            selected: viewModel.nextEventCalendars,
            toggle: viewModel.toggleNextEvent
        )

        return button
    }

    private func makeCalendarItemSettingsButton(_ calendar: CalendarModel) -> NSView? {
        // FIXME: For some reason, dropdowns don't work when presented from a popover
        //        so we have to restrict this feature to the settings window only
        guard source == .settings else { return nil }

        let button = ImageButton(image: Icons.CalendarList.settings.with(pointSize: 12))
        button.contentTintColor = .secondaryLabelColor
        button.setAccessibilityLabel(calendar.title + " · " + Strings.Settings.title)
        button.toolTip = Strings.Settings.title

        button.rx.tap
            .bind { [weak self] in
                guard let self else { return }

                presentAsSheet(
                    CalendarSettingsViewController(
                        viewModel: viewModel.calendarSettingsViewModel(for: calendar)
                    )
                )
            }
            .disposed(by: itemsDisposeBag)

        return button
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
