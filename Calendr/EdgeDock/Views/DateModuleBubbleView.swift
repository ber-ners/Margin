//
//  DateModuleBubbleView.swift
//  Calendr
//
//  Created for Margin Edge Dock (Phase 3).
//  Public macOS APIs only.
//

import AppKit
import QuartzCore

/// Bubble view for `.date` displaying today's date, optional Chinese lunar/solar term info,
/// quick day navigation (`-1d`, `Today`, `+1d`), and an interactive 7-column month grid.
final class DateModuleBubbleView: EdgeDockFlippedView {

    var onSelectDate: ((Date) -> Void)?
    var onOpenCalendarApp: (() -> Void)?

    private struct DaySlot {
        let button: CursorButton
        let dots: [NSView]
        var date = Date.distantPast
        var dayNumber = 0
        var isCurrentMonth = false
        var isToday = false
        var isSelected = false
        var markerHexes: [String] = []
    }

    private var state: EdgeDockDateState?
    private var calendar: Calendar = .current
    private var formatterCalendar: Calendar?
    private var monthYearFormatter: DateFormatter?
    private var accessibilityDateFormatter: DateFormatter?
    private var hexColorCache: [String: NSColor] = [:]
    private var weekRows: [NSStackView] = []
    private var daySlots: [DaySlot] = []
    private var activeCellCount = 0
    private var weekdayHeaderLabels: [NSTextField] = []
    private let selectionLayer = CALayer()
    private var selectedMonth = Date()
    private var lastGridMonthStart: Date?
    private var lastGridCalendar: Calendar?
    private var hasConfiguredDate = false
    private var isPositioningSelectionLayer = false

    private let rootStack = NSStackView(.vertical)
    private let dayNumberLabel = NSTextField(labelWithString: "")
    private let weekdayLabel = NSTextField(labelWithString: "")
    private let monthLabel = NSTextField(labelWithString: "")
    private let openCalendarButton = EdgeDockBubbleUI.makeSymbolButton(
        symbolName: "calendar",
        accessibilityDescription: Strings.EdgeDock.Date.openCalendar,
        pointSize: 13,
        weight: .medium,
        tintColor: MarginTheme.currentTimeRed
    )
    private let lunarContainer = EdgeDockFlippedView()
    private let lunarLabel = NSTextField(labelWithString: "")
    private let separator = EdgeDockBubbleUI.makeSeparator()

    private let navMonthLabel = NSTextField(labelWithString: "")
    private let prevDayButton = EdgeDockBubbleUI.makeSymbolButton(
        symbolName: "chevron.left",
        accessibilityDescription: Strings.EdgeDock.Date.prevDay,
        pointSize: 11
    )
    private let todayButton = EdgeDockBubbleUI.makePillButton(title: Strings.Formatter.Date.today, fontSize: 10.5)
    private let nextDayButton = EdgeDockBubbleUI.makeSymbolButton(
        symbolName: "chevron.right",
        accessibilityDescription: Strings.EdgeDock.Date.nextDay,
        pointSize: 11
    )

    private let gridContainer = NSStackView(.vertical)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupView()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        // The selected day's frame can change when the bubble is resized (chips,
        // font metrics, screen change), so keep the sliding layer attached to it.
        guard !isPositioningSelectionLayer, activeCellCount > 0 else { return }
        isPositioningSelectionLayer = true
        defer { isPositioningSelectionLayer = false }
        moveSelectionToSelectedDay(animated: false)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func refreshAppearance() {
        applyAppearance()
    }

    func preferredContentHeight(maxHeight: CGFloat) -> CGFloat {
        EdgeDockBubbleUI.preferredContentHeight(for: self, maxHeight: maxHeight)
    }

    func configure(with state: EdgeDockDateState, calendar: Calendar = .current) {
        if self.state == state && self.calendar == calendar {
            applyAppearance()
            return
        }
        let nextMonth = calendar.dateInterval(of: .month, for: state.selectedDate)?.start ?? state.selectedDate
        let monthChanged = hasConfiguredDate && !calendar.isDate(nextMonth, equalTo: selectedMonth, toGranularity: .month)
        let direction: CGFloat = nextMonth > selectedMonth ? 1 : -1
        let moveSelection = hasConfiguredDate && !monthChanged
        self.state = state
        self.calendar = calendar
        selectedMonth = nextMonth

        let dayNumber = calendar.component(.day, from: state.today)
        dayNumberLabel.stringValue = "\(dayNumber)"
        weekdayLabel.stringValue = state.weekdayText
        monthLabel.stringValue = state.monthText

        let lunarParts = [state.lunarDate?.fullText, state.solarTerm?.text].compactMap { $0 }
        if lunarParts.isEmpty {
            lunarContainer.isHidden = true
            lunarLabel.stringValue = ""
        } else {
            lunarContainer.isHidden = false
            lunarLabel.stringValue = lunarParts.joined(separator: " · ")
        }

        navMonthLabel.stringValue = resolvedMonthYearFormatter().string(from: state.selectedDate)

        updateMonthGrid(for: state, moveSelection: moveSelection)
        if monthChanged { animateMonthSlide(direction) }
        hasConfiguredDate = true
        applyAppearance()
        invalidateIntrinsicContentSize()
    }

    private func ensureFormatters() {
        guard formatterCalendar != calendar else { return }
        formatterCalendar = calendar
        monthYearFormatter = DateFormatter(template: "MMMMy", calendar: calendar)
        let accessibility = DateFormatter()
        accessibility.calendar = calendar
        accessibility.dateStyle = .full
        accessibility.timeStyle = .none
        accessibilityDateFormatter = accessibility
    }

    private func resolvedMonthYearFormatter() -> DateFormatter {
        ensureFormatters()
        return monthYearFormatter ?? DateFormatter(template: "MMMMy", calendar: calendar)
    }

    private func resolvedAccessibilityDateFormatter() -> DateFormatter {
        ensureFormatters()
        return accessibilityDateFormatter ?? DateFormatter()
    }

    // MARK: - Setup

    private func setupView() {
        wantsLayer = true
        clipsToBounds = true
        setAccessibilityRole(.group)
        setAccessibilityLabel(Strings.edgeDockDateLabel)
        setAccessibilityIdentifier("edgeDock.bubble.date")

        _ = rootStack
            .with(alignment: .leading)
            .with(distribution: .fill)
            .with(spacing: 10)
            .with(insets: NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16))

        addSubview(rootStack)
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        let bottomConstraint = rootStack.bottomAnchor.constraint(equalTo: bottomAnchor)
        bottomConstraint.priority = .defaultHigh
        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: topAnchor),
            rootStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            rootStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            bottomConstraint
        ])

        // Header
        dayNumberLabel.font = .monospacedDigitSystemFont(ofSize: 28, weight: .bold)
        dayNumberLabel.textColor = MarginTheme.currentTimeRed
        dayNumberLabel.setContentHuggingPriority(.required, for: .horizontal)

        weekdayLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        weekdayLabel.textColor = .labelColor

        monthLabel.font = .systemFont(ofSize: 11, weight: .regular)
        monthLabel.textColor = .secondaryLabelColor

        let titleColumn = NSStackView(views: [weekdayLabel, monthLabel])
            .with(orientation: .vertical)
            .with(alignment: .leading)
            .with(spacing: 1)

        openCalendarButton.target = self
        openCalendarButton.action = #selector(handleOpenCalendarApp)
        openCalendarButton.setAccessibilityLabel(Strings.edgeDockDateOpenApp)
        openCalendarButton.setAccessibilityHelp(Strings.edgeDockDateOpenAppHelp)
        openCalendarButton.setAccessibilityIdentifier("edgeDock.date.openCalendar")

        let headerRow = NSStackView(views: [dayNumberLabel, titleColumn, NSView(), openCalendarButton])
            .with(alignment: .centerY)
            .with(spacing: 10)

        // Lunar badge
        lunarContainer.wantsLayer = true
        lunarContainer.layer?.cornerRadius = 6
        lunarLabel.font = .systemFont(ofSize: 11, weight: .medium)
        lunarLabel.textColor = .secondaryLabelColor
        lunarContainer.addSubview(lunarLabel)
        lunarLabel.top(equalTo: lunarContainer.topAnchor, constant: 4)
        lunarLabel.bottom(equalTo: lunarContainer.bottomAnchor, constant: -4)
        lunarLabel.leading(equalTo: lunarContainer.leadingAnchor, constant: 8)
        lunarLabel.trailing(equalTo: lunarContainer.trailingAnchor, constant: -8)
        lunarContainer.isHidden = true

        // Navigation row
        navMonthLabel.font = .systemFont(ofSize: 11.5, weight: .semibold)
        navMonthLabel.textColor = .labelColor

        prevDayButton.target = self
        prevDayButton.action = #selector(handlePreviousDay)
        prevDayButton.setAccessibilityLabel(Strings.EdgeDock.Date.prevDay)
        prevDayButton.setAccessibilityIdentifier("edgeDock.date.previousDay")

        todayButton.target = self
        todayButton.action = #selector(handleToday)
        todayButton.setAccessibilityLabel(Strings.edgeDockDateGoToday)
        todayButton.setAccessibilityIdentifier("edgeDock.date.today")

        nextDayButton.target = self
        nextDayButton.action = #selector(handleNextDay)
        nextDayButton.setAccessibilityLabel(Strings.EdgeDock.Date.nextDay)
        nextDayButton.setAccessibilityIdentifier("edgeDock.date.nextDay")

        openCalendarButton.nextKeyView = prevDayButton
        prevDayButton.nextKeyView = todayButton
        todayButton.nextKeyView = nextDayButton

        let navRow = NSStackView(views: [navMonthLabel, NSView(), prevDayButton, todayButton, nextDayButton])
            .with(alignment: .centerY)
            .with(spacing: 4)

        _ = gridContainer
            .with(alignment: .leading)
            .with(distribution: .fill)
            .with(spacing: 2)
        gridContainer.wantsLayer = true
        gridContainer.layer?.insertSublayer(selectionLayer, at: 0)

        rootStack.addArrangedSubview(headerRow)
        rootStack.addArrangedSubview(lunarContainer)
        rootStack.addArrangedSubview(separator)
        rootStack.addArrangedSubview(navRow)
        rootStack.addArrangedSubview(gridContainer)

        headerRow.width(equalTo: rootStack.widthAnchor, constant: -32)
        lunarContainer.width(equalTo: rootStack.widthAnchor, constant: -32)
        separator.width(equalTo: rootStack.widthAnchor, constant: -32)
        navRow.width(equalTo: rootStack.widthAnchor, constant: -32)
        gridContainer.width(equalTo: rootStack.widthAnchor, constant: -32)
        buildReusableMonthGrid()
    }

    /// Builds the 7 weekday labels and 6×7 (42) reusable day cells once so day taps,
    /// month navigation, and marker refreshes never destroy/recreate ~200 subviews.
    private func buildReusableMonthGrid() {
        let headerRow = NSStackView(.horizontal)
            .with(distribution: .fillEqually)
            .with(spacing: 2)
        for _ in 0..<7 {
            let label = NSTextField(labelWithString: "")
            label.font = .systemFont(ofSize: 11, weight: .medium)
            label.alignment = .center
            weekdayHeaderLabels.append(label)
            headerRow.addArrangedSubview(label)
        }
        gridContainer.addArrangedSubview(headerRow)
        headerRow.width(equalTo: gridContainer.widthAnchor)

        daySlots.reserveCapacity(42)
        weekRows.reserveCapacity(6)
        for week in 0..<6 {
            let weekRow = NSStackView(.horizontal)
                .with(distribution: .fillEqually)
                .with(spacing: 2)
            for dayOffset in 0..<7 {
                let slotIndex = week * 7 + dayOffset
                let cell = NSView()
                cell.heightAnchor.constraint(equalToConstant: 28).isActive = true

                let button = CursorButton(cursor: .pointingHand)
                button.isBordered = false
                button.bezelStyle = .regularSquare
                button.refusesFirstResponder = false
                button.focusRingType = .default
                button.wantsLayer = true
                button.layer?.cornerRadius = 11
                button.layer?.backgroundColor = NSColor.clear.cgColor
                button.tag = slotIndex
                button.target = self
                button.action = #selector(handleDayCellTap(_:))
                cell.addSubview(button)
                // Circle is shrunk so up to three list-color dots fit right below it.
                button.height(equalTo: cell.heightAnchor, constant: -7)
                button.width(equalTo: button.heightAnchor)
                button.topAnchor.constraint(equalTo: cell.topAnchor, constant: 0.5).isActive = true
                button.centerXAnchor.constraint(equalTo: cell.centerXAnchor).isActive = true

                var dots: [NSView] = []
                dots.reserveCapacity(3)
                for _ in 0..<3 {
                    let dot = NSView()
                    dot.wantsLayer = true
                    dot.layer?.cornerRadius = 2
                    dot.size(equalTo: 4)
                    dot.isHidden = true
                    dots.append(dot)
                }
                let dotStack = NSStackView(views: dots).with(spacing: 2).with(alignment: .centerY)
                dotStack.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(dotStack)
                dotStack.topAnchor.constraint(equalTo: button.bottomAnchor, constant: 1).isActive = true
                dotStack.centerXAnchor.constraint(equalTo: cell.centerXAnchor).isActive = true

                daySlots.append(DaySlot(button: button, dots: dots))
                weekRow.addArrangedSubview(cell)
            }
            gridContainer.addArrangedSubview(weekRow)
            weekRow.width(equalTo: gridContainer.widthAnchor)
            weekRows.append(weekRow)
        }
    }

    private func updateMonthGrid(for state: EdgeDockDateState, moveSelection: Bool) {
        let symbols = calendar.veryShortWeekdaySymbols
        for offset in 0..<7 where offset < weekdayHeaderLabels.count {
            let index = (calendar.firstWeekday - 1 + offset) % 7
            let text = symbols[index]
            if weekdayHeaderLabels[offset].stringValue != text {
                weekdayHeaderLabels[offset].stringValue = text
            }
        }

        guard let monthInterval = calendar.dateInterval(of: .month, for: state.selectedDate) else {
            return
        }

        let firstDayOfMonth = monthInterval.start
        let firstWeekdayOfMonth = calendar.component(.weekday, from: firstDayOfMonth)
        let leadingEmptyDays = (firstWeekdayOfMonth - calendar.firstWeekday + 7) % 7
        guard let gridStart = calendar.date(byAdding: .day, value: -leadingEmptyDays, to: firstDayOfMonth) else {
            return
        }

        let totalDaysInMonth = calendar.range(of: .day, in: .month, for: firstDayOfMonth)?.count ?? 30
        let totalCells = leadingEmptyDays + totalDaysInMonth
        let rowCount = min(6, Int(ceil(Double(totalCells) / 7.0)))
        let cellCount = rowCount * 7
        let rowCountChanged = cellCount != activeCellCount
        let monthOrCalendarChanged = lastGridMonthStart != firstDayOfMonth || lastGridCalendar != calendar
        lastGridMonthStart = firstDayOfMonth
        lastGridCalendar = calendar
        activeCellCount = cellCount

        for week in 0..<weekRows.count {
            let shouldHide = week >= rowCount
            if weekRows[week].isHidden != shouldHide {
                weekRows[week].isHidden = shouldHide
            }
        }

        let accessibilityFormatter = resolvedAccessibilityDateFormatter()

        for offset in 0..<cellCount {
            guard let cellDate = calendar.date(byAdding: .day, value: offset, to: gridStart) else { continue }
            let isCurrentMonth = calendar.isDate(cellDate, equalTo: firstDayOfMonth, toGranularity: .month)
            let isToday = calendar.isDate(cellDate, inSameDayAs: state.today)
            let isSelected = calendar.isDate(cellDate, inSameDayAs: state.selectedDate)
            let dayNumber = calendar.component(.day, from: cellDate)
            let markerHexes = Array((state.markers[calendar.startOfDay(for: cellDate)] ?? []).prefix(3))

            let previous = daySlots[offset]
            let dateChanged = monthOrCalendarChanged || previous.date != cellDate || previous.dayNumber != dayNumber
            let selectionOrTodayChanged = previous.isToday != isToday || previous.isSelected != isSelected

            daySlots[offset].date = cellDate
            daySlots[offset].dayNumber = dayNumber
            daySlots[offset].isCurrentMonth = isCurrentMonth
            daySlots[offset].isToday = isToday
            daySlots[offset].isSelected = isSelected
            daySlots[offset].markerHexes = markerHexes

            let button = daySlots[offset].button
            if dateChanged {
                button.title = "\(dayNumber)"
                button.setAccessibilityIdentifier("edgeDock.date.day.\(dayNumber)")
            }
            if dateChanged || selectionOrTodayChanged {
                var accessibilityParts = [accessibilityFormatter.string(from: cellDate)]
                if isToday { accessibilityParts.append(Strings.Workspace.today) }
                if isSelected { accessibilityParts.append(Strings.edgeDockDateSelected) }
                button.setAccessibilityLabel(accessibilityParts.joined(separator: ", "))
                button.setAccessibilitySelected(isSelected)
            }
        }

        if rowCountChanged || !hasConfiguredDate {
            if cellCount > 0 {
                nextDayButton.nextKeyView = daySlots[0].button
                for index in 0..<(cellCount - 1) {
                    daySlots[index].button.nextKeyView = daySlots[index + 1].button
                }
                daySlots[cellCount - 1].button.nextKeyView = openCalendarButton
            } else {
                nextDayButton.nextKeyView = openCalendarButton
            }
            layoutSubtreeIfNeeded()
        }
        moveSelectionToSelectedDay(animated: moveSelection)
    }

    /// Mirrors the Workspace sidebar mini calendar: one sliding circular selection
    /// layer instead of rebuilding a filled button for the selected day.
    private func moveSelectionToSelectedDay(animated: Bool) {
        guard let selected = daySlots.prefix(activeCellCount).first(where: \.isSelected)?.button else {
            MarginMotion.move(selectionLayer, to: .zero, animated: false)
            return
        }
        let rect = selected.convert(selected.bounds, to: gridContainer)
        selectionLayer.cornerRadius = rect.height / 2
        MarginMotion.move(selectionLayer, to: rect, animated: animated)
    }

    private func animateMonthSlide(_ direction: CGFloat) {
        guard !MarginMotion.reduceMotionEnabled, let layer = gridContainer.layer else { return }
        let slide = CABasicAnimation(keyPath: "transform.translation.x")
        slide.fromValue = (layer.presentation()?.transform.m41 ?? 0) + 32 * direction
        slide.toValue = 0
        slide.duration = MarginMotion.navigation.duration
        slide.timingFunction = MarginMotion.navigation.mediaTiming
        layer.add(slide, forKey: "monthSlide")
    }

    private func resolvedHexColor(_ hex: String, isDark: Bool) -> NSColor? {
        let key = "\(isDark ? "D" : "L"):\(hex)"
        if let cached = hexColorCache[key] {
            return cached
        }
        guard let base = MarginTheme.color(fromHex: hex) else { return nil }
        let readable = MarginTheme.readableAccent(base, isDark: isDark)
        if hexColorCache.count >= 64 {
            hexColorCache.removeAll(keepingCapacity: true)
        }
        hexColorCache[key] = readable
        return readable
    }

    private func applyDayCellStyles(isDark: Bool) {
        let primary = MarginTheme.primaryText(isDark: isDark)
        let secondary = MarginTheme.secondaryText(isDark: isDark)
        let subtle = MarginTheme.subtleText(isDark: isDark)
        let selectedText = MarginTheme.canvasBackground(isDark: isDark)
        let regular = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        let emphasized = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        for cell in daySlots.prefix(activeCellCount) {
            let color: NSColor
            let font: NSFont
            if cell.isSelected {
                color = selectedText
                font = emphasized
            } else if cell.isToday {
                color = MarginTheme.currentTimeRed
                font = emphasized
            } else {
                color = cell.isCurrentMonth ? primary : subtle
                font = regular
            }
            cell.button.attributedTitle = NSAttributedString(
                string: "\(cell.dayNumber)",
                attributes: [.foregroundColor: color, .font: font]
            )
            cell.button.layer?.backgroundColor = NSColor.clear.cgColor
            for (slot, dot) in cell.dots.enumerated() {
                guard slot < cell.markerHexes.count,
                      let hex = cell.markerHexes[safe: slot],
                      let resolved = resolvedHexColor(hex, isDark: isDark) else {
                    if !dot.isHidden { dot.isHidden = true }
                    continue
                }
                if dot.isHidden { dot.isHidden = false }
                dot.layer?.backgroundColor = resolved.cgColor
            }
        }
        MarginMotion.fill(selectionLayer, with: primary, timing: MarginMotion.hover)
        for label in weekdayHeaderLabels { label.textColor = secondary }
        navMonthLabel.textColor = primary
    }

    private func applyAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = EdgeDockTheme.isDark(effectiveAppearance)
            let primary = EdgeDockTheme.primaryTextColor(isDark: isDark)
            let muted = EdgeDockTheme.mutedTextColor(isDark: isDark)
            weekdayLabel.textColor = primary
            monthLabel.textColor = muted
            lunarLabel.textColor = muted
            prevDayButton.contentTintColor = muted
            nextDayButton.contentTintColor = muted
            applyDayCellStyles(isDark: MarginTheme.isDark(effectiveAppearance))
            EdgeDockBubbleUI.applySeparatorColor(separator, isDark: isDark)
            lunarContainer.layer?.backgroundColor = EdgeDockTheme.elevatedOverlayColor(
                isDark: isDark,
                alpha: isDark ? 0.08 : 0.05
            ).cgColor
        }
    }

    // MARK: - Actions

    @objc private func handleOpenCalendarApp() {
        onOpenCalendarApp?()
    }

    @objc private func handlePreviousDay() {
        guard let state,
              let previous = calendar.date(byAdding: .day, value: -1, to: state.selectedDate) else { return }
        onSelectDate?(previous)
    }

    @objc private func handleToday() {
        guard let state else { return }
        onSelectDate?(state.today)
    }

    @objc private func handleNextDay() {
        guard let state,
              let next = calendar.date(byAdding: .day, value: 1, to: state.selectedDate) else { return }
        onSelectDate?(next)
    }

    @objc private func handleDayCellTap(_ sender: NSButton) {
        let index = sender.tag
        guard index >= 0, index < activeCellCount, index < daySlots.count else { return }
        onSelectDate?(daySlots[index].date)
    }
}
