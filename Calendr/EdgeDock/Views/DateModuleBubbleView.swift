//
//  DateModuleBubbleView.swift
//  Calendr
//
//  Created for Margin Edge Dock (Phase 3).
//  Public macOS APIs only.
//

import AppKit

/// Bubble view for `.date` displaying today's date, optional Chinese lunar/solar term info,
/// quick day navigation (`-1d`, `Today`, `+1d`), and an interactive 7-column month grid.
final class DateModuleBubbleView: EdgeDockFlippedView {

    var onSelectDate: ((Date) -> Void)?
    var onOpenCalendarApp: (() -> Void)?

    private var state: EdgeDockDateState?
    private var calendar: Calendar = .current
    private var dayCells: [(button: NSButton, date: Date, dayNumber: Int, isCurrentMonth: Bool, isToday: Bool, isSelected: Bool)] = []
    private var weekdayHeaderLabels: [NSTextField] = []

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
        self.state = state
        self.calendar = calendar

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

        let monthYearFormatter = DateFormatter(template: "MMMMy", calendar: calendar)
        navMonthLabel.stringValue = monthYearFormatter.string(from: state.selectedDate)

        rebuildMonthGrid(for: state)
        applyAppearance()
        invalidateIntrinsicContentSize()
    }

    // MARK: - Setup

    private func setupView() {
        wantsLayer = true
        clipsToBounds = true
        setAccessibilityRole(.group)
        setAccessibilityLabel("Date")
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
        openCalendarButton.setAccessibilityLabel("Open Calendar App")
        openCalendarButton.setAccessibilityHelp("Opens the Calendar app at the selected date")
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
        prevDayButton.setAccessibilityLabel("Previous Day")
        prevDayButton.setAccessibilityIdentifier("edgeDock.date.previousDay")

        todayButton.target = self
        todayButton.action = #selector(handleToday)
        todayButton.setAccessibilityLabel("Go to Today")
        todayButton.setAccessibilityIdentifier("edgeDock.date.today")

        nextDayButton.target = self
        nextDayButton.action = #selector(handleNextDay)
        nextDayButton.setAccessibilityLabel("Next Day")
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
    }

    private func rebuildMonthGrid(for state: EdgeDockDateState) {
        gridContainer.arrangedSubviews.forEach {
            gridContainer.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        dayCells.removeAll()
        weekdayHeaderLabels.removeAll()

        // Weekday headers aligned to calendar.firstWeekday
        let headerRow = NSStackView(.horizontal)
            .with(distribution: .fillEqually)
            .with(spacing: 2)
        let symbols = calendar.veryShortWeekdaySymbols
        for offset in 0..<7 {
            let index = (calendar.firstWeekday - 1 + offset) % 7
            let label = NSTextField(labelWithString: symbols[index])
            label.font = .systemFont(ofSize: 9.5, weight: .medium)
            label.alignment = .center
            weekdayHeaderLabels.append(label)
            headerRow.addArrangedSubview(label)
        }
        gridContainer.addArrangedSubview(headerRow)
        headerRow.width(equalTo: gridContainer.widthAnchor)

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
        let rowCount = Int(ceil(Double(totalCells) / 7.0))

        for week in 0..<rowCount {
            let weekRow = NSStackView(.horizontal)
                .with(distribution: .fillEqually)
                .with(spacing: 2)

            for dayOffset in 0..<7 {
                let offset = week * 7 + dayOffset
                guard let cellDate = calendar.date(byAdding: .day, value: offset, to: gridStart) else { continue }
                let isCurrentMonth = calendar.isDate(cellDate, equalTo: firstDayOfMonth, toGranularity: .month)
                let isToday = calendar.isDate(cellDate, inSameDayAs: state.today)
                let isSelected = calendar.isDate(cellDate, inSameDayAs: state.selectedDate)
                let dayNumber = calendar.component(.day, from: cellDate)

                let button = CursorButton(cursor: .pointingHand)
                button.title = "\(dayNumber)"
                button.isBordered = false
                button.bezelStyle = .regularSquare
                button.refusesFirstResponder = false
                button.focusRingType = .default
                button.wantsLayer = true
                button.layer?.cornerRadius = 6
                button.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: isToday || isSelected ? .bold : .regular)
                button.tag = dayCells.count
                button.target = self
                button.action = #selector(handleDayCellTap(_:))
                button.translatesAutoresizingMaskIntoConstraints = false
                button.heightAnchor.constraint(equalToConstant: 22).isActive = true

                let dateFormatter = DateFormatter()
                dateFormatter.calendar = calendar
                dateFormatter.dateStyle = .full
                dateFormatter.timeStyle = .none
                var accessibilityParts = [dateFormatter.string(from: cellDate)]
                if isToday { accessibilityParts.append("Today") }
                if isSelected { accessibilityParts.append("Selected") }
                button.setAccessibilityLabel(accessibilityParts.joined(separator: ", "))
                button.setAccessibilitySelected(isSelected)
                button.setAccessibilityIdentifier("edgeDock.date.day.\(dayNumber)")

                if isSelected {
                    button.layer?.backgroundColor = MarginTheme.currentTimeRed.cgColor
                    button.contentTintColor = .white
                    button.attributedTitle = NSAttributedString(
                        string: "\(dayNumber)",
                        attributes: [
                            .foregroundColor: NSColor.white,
                            .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .bold)
                        ]
                    )
                } else if isToday {
                    button.layer?.backgroundColor = MarginTheme.currentTimeRed.withAlphaComponent(0.18).cgColor
                    button.attributedTitle = NSAttributedString(
                        string: "\(dayNumber)",
                        attributes: [
                            .foregroundColor: MarginTheme.currentTimeRed,
                            .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .bold)
                        ]
                    )
                } else {
                    let textColor: NSColor = isCurrentMonth ? .labelColor : .quaternaryLabelColor
                    button.attributedTitle = NSAttributedString(
                        string: "\(dayNumber)",
                        attributes: [
                            .foregroundColor: textColor,
                            .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
                        ]
                    )
                }

                dayCells.append((
                    button: button,
                    date: cellDate,
                    dayNumber: dayNumber,
                    isCurrentMonth: isCurrentMonth,
                    isToday: isToday,
                    isSelected: isSelected
                ))
                weekRow.addArrangedSubview(button)
            }

            gridContainer.addArrangedSubview(weekRow)
            weekRow.width(equalTo: gridContainer.widthAnchor)
        }

        if let firstDayButton = dayCells.first?.button {
            nextDayButton.nextKeyView = firstDayButton
            for index in 0..<(dayCells.count - 1) {
                dayCells[index].button.nextKeyView = dayCells[index + 1].button
            }
            dayCells.last?.button.nextKeyView = openCalendarButton
        } else {
            nextDayButton.nextKeyView = openCalendarButton
        }
    }

    private func applyAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = EdgeDockTheme.isDark(effectiveAppearance)
            let primary = EdgeDockTheme.primaryTextColor(isDark: isDark)
            let muted = EdgeDockTheme.mutedTextColor(isDark: isDark)
            let subtle = EdgeDockTheme.subtleTextColor(isDark: isDark)
            weekdayLabel.textColor = primary
            monthLabel.textColor = muted
            lunarLabel.textColor = muted
            navMonthLabel.textColor = primary
            prevDayButton.contentTintColor = muted
            nextDayButton.contentTintColor = muted
            for label in weekdayHeaderLabels {
                label.textColor = muted
            }
            for cell in dayCells where !cell.isSelected && !cell.isToday {
                cell.button.attributedTitle = NSAttributedString(
                    string: "\(cell.dayNumber)",
                    attributes: [
                        .foregroundColor: cell.isCurrentMonth ? primary : subtle,
                        .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
                    ]
                )
            }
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
        guard dayCells.indices.contains(index) else { return }
        onSelectDate?(dayCells[index].date)
    }
}
