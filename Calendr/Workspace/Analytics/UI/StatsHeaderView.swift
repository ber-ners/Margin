//
//  StatsHeaderView.swift
//  Calendr
//
//  Layer 1 — headline focus numbers directly on the workspace background.
//  The date title uses the real 3D digit flip; the headline number uses a
//  numeric transition. No metric cards.
//

import AppKit

final class StatsHeaderView: NSView {

    var onMetric: ((AnalyticsMetric) -> Void)?
    var onPeriod: ((AnalyticsPeriod) -> Void)?
    var onStep: ((Int) -> Void)?
    var onToday: (() -> Void)?

    private let periodSelector: AnalyticsSelector<AnalyticsPeriod>
    private let metricSelector: AnalyticsSelector<AnalyticsMetric>
    private var metric: AnalyticsMetric = .plan
    private let dateFlip = DigitFlipView()
    private let navContainer = NSView()
    private let prevButton: AnalyticsTextButton
    private let todayButton: AnalyticsTextButton
    private let nextButton: AnalyticsTextButton
    private let numberView: StatNumberView

    private var palette: AnalyticsPalette
    private var subtitleText = ""
    private var comparisonValue = "0m"
    private var summaryTitle = ""
    private var summaryValue = ""
    private var isToday = false

    init(palette: AnalyticsPalette) {
        self.palette = palette
        metricSelector = AnalyticsSelector(selected: .plan, palette: palette)
        periodSelector = AnalyticsSelector(selected: .day, palette: palette)
        prevButton = AnalyticsTextButton(title: "‹", palette: palette)
        todayButton = AnalyticsTextButton(title: Strings.Workspace.today, palette: palette)
        nextButton = AnalyticsTextButton(title: "›", palette: palette)
        numberView = StatNumberView(palette: palette)
        super.init(frame: .zero)
        wantsLayer = true

        dateFlip.font = .monospacedDigitSystemFont(ofSize: 30, weight: .bold)
        dateFlip.textColor = palette.primaryText

        navContainer.wantsLayer = true
        navContainer.layer?.cornerRadius = 14
        navContainer.layer?.borderWidth = 1
        navContainer.layer?.backgroundColor = palette.segmentedBackground.cgColor
        navContainer.layer?.borderColor = palette.hairline.cgColor

        [prevButton, todayButton, nextButton].forEach {
            $0.cornerRadius = 11
            $0.font = .systemFont(ofSize: 12, weight: .medium)
            navContainer.addSubview($0)
        }
        todayButton.font = .systemFont(ofSize: 11.5, weight: .medium)

        addSubview(dateFlip)
        addSubview(metricSelector)
        addSubview(periodSelector)
        addSubview(navContainer)
        addSubview(numberView)

        metricSelector.onSelect = { [weak self] in self?.onMetric?($0) }
        periodSelector.onSelect = { [weak self] in self?.onPeriod?($0) }
        prevButton.onTap = { [weak self] in self?.onStep?(-1) }
        nextButton.onTap = { [weak self] in self?.onStep?(1) }
        todayButton.onTap = { [weak self] in self?.onToday?() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    func updatePalette(_ palette: AnalyticsPalette) {
        self.palette = palette
        metricSelector.palette = palette
        periodSelector.palette = palette
        prevButton.palette = palette
        todayButton.palette = palette
        nextButton.palette = palette
        numberView.palette = palette
        dateFlip.textColor = palette.primaryText
        navContainer.layer?.backgroundColor = palette.segmentedBackground.cgColor
        navContainer.layer?.borderColor = palette.hairline.cgColor
        needsDisplay = true
    }

    func configure(
        snapshot: AnalyticsSnapshot, metric: AnalyticsMetric,
        calendar: Calendar,
        isToday: Bool,
        canStepForward: Bool,
        forward: Bool,
        animated: Bool
    ) {
        self.metric = metric
        metricSelector.select(metric, animated: animated)
        self.isToday = isToday
        periodSelector.select(snapshot.period, animated: animated)
        dateFlip.display(dateTitle(snapshot: snapshot, calendar: calendar),
                         forward: forward, animated: animated)
        subtitleText = dateSubtitle(snapshot: snapshot, calendar: calendar, isToday: isToday)
        needsLayout = true
        numberView.setSeconds(metric == .plan ? snapshot.plannedSeconds : snapshot.effectiveSeconds, animated: animated)
        comparisonValue = AnalyticsFormat.compactDuration(metric == .plan ? snapshot.completedPlannedSeconds : snapshot.plannedSeconds)
        if metric == .plan && snapshot.period == .day {
            summaryTitle = Strings.Workspace.Analytics.taskCount
            summaryValue = String(snapshot.plannedTaskCount)
        } else {
            summaryTitle = metric == .plan ? Strings.Workspace.Analytics.planAverage : Strings.Workspace.Analytics.focusAverage
            summaryValue = AnalyticsFormat.compactDuration(metric == .plan ? snapshot.plannedAverageSeconds : snapshot.dailyAverageSeconds)
        }
        nextButton.isEnabled = canStepForward
        todayButton.isEnabled = !isToday
        needsDisplay = true
    }

    private func dateTitle(snapshot: AnalyticsSnapshot, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month], from: snapshot.selectedDate)
        return String(format: "%04d.%02d", c.year ?? 0, c.month ?? 0)
    }

    private func dateSubtitle(snapshot: AnalyticsSnapshot, calendar: Calendar, isToday: Bool) -> String {
        switch snapshot.period {
        case .day:
            let c = calendar.dateComponents([.month, .day], from: snapshot.selectedDate)
            let base = Strings.analyticsDateSuffix(c.month ?? 0, c.day ?? 0)
            let wd = calendar.shortWeekdaySymbols[(calendar.component(.weekday, from: snapshot.selectedDate) - 1) % 7]
            return isToday ? "\(base) \(wd)\(Strings.analyticsTodaySuffix)" : "\(base) \(wd)"
        case .week:
            let start = snapshot.range.start
            let end = calendar.date(byAdding: .day, value: -1, to: snapshot.range.end) ?? start
            let a = calendar.dateComponents([.month, .day], from: start)
            let b = calendar.dateComponents([.month, .day], from: end)
            return String(format: "%02d.%02d – %02d.%02d", a.month ?? 0, a.day ?? 0, b.month ?? 0, b.day ?? 0)
        case .month:
            let start = snapshot.range.start
            let end = calendar.date(byAdding: .day, value: -1, to: snapshot.range.end) ?? start
            let a = calendar.dateComponents([.month, .day], from: start)
            let b = calendar.dateComponents([.month, .day], from: end)
            return String(format: "%02d.%02d – %02d.%02d", a.month ?? 0, a.day ?? 0, b.month ?? 0, b.day ?? 0)
        }
    }

    override func layout() {
        super.layout()
        let navW: CGFloat = 108
        let right = bounds.maxX
        navContainer.frame = CGRect(x: right - navW, y: 4, width: navW, height: 28)
        prevButton.frame = CGRect(x: 4, y: 3, width: 26, height: 22)
        todayButton.frame = CGRect(x: 32, y: 3, width: 44, height: 22)
        nextButton.frame = CGRect(x: 78, y: 3, width: 26, height: 22)

        let selW: CGFloat = 156
        periodSelector.frame = CGRect(x: navContainer.frame.minX - selW - 10, y: 4, width: selW, height: 28)

        metricSelector.frame = CGRect(x: periodSelector.frame.minX - 134, y: 4, width: 124, height: 28)

        let dw = dateFlip.intrinsicContentSize.width
        let dh = dateFlip.intrinsicContentSize.height
        dateFlip.frame = CGRect(x: 0, y: 0, width: dw, height: dh)

        numberView.frame = CGRect(x: 0, y: bounds.height - 38, width: min(260, bounds.width * 0.52), height: 38)
    }

    override func draw(_ dirtyRect: NSRect) {
        let subAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: palette.secondaryText
        ]
        AnalyticsDrawing.drawText(subtitleText, at: NSPoint(x: 0, y: dateFlip.frame.maxY + 8), attributes: subAttrs)

        let labelAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .regular),
            .foregroundColor: palette.subtleText
        ]
        let valueAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 18, weight: .semibold),
            .foregroundColor: palette.primaryText
        ]

        let primaryTitle = metric == .plan ? Strings.Workspace.scheduledHours : Strings.Workspace.Analytics.focusTime
        AnalyticsDrawing.drawText(primaryTitle, at: NSPoint(x: 0, y: bounds.height - 46), attributes: labelAttrs)

        let planTitle = metric == .plan ? Strings.Workspace.Analytics.completedPlan : Strings.Workspace.scheduledHours
        let avgLabelW = (summaryTitle as NSString).size(withAttributes: labelAttrs).width
        let avgValW = (summaryValue as NSString).size(withAttributes: valueAttrs).width
        let avgColW = max(avgLabelW, avgValW, 82)

        let planLabelW = (planTitle as NSString).size(withAttributes: labelAttrs).width
        let planValW = (comparisonValue as NSString).size(withAttributes: valueAttrs).width
        let planColW = max(planLabelW, planValW, 82)

        let avgX = bounds.width - avgColW
        let planX = avgX - 28 - planColW
        let labelY = bounds.height - 40
        let valY = bounds.height - 15
        palette.hairline.setFill()
        NSRect(x: avgX - 14, y: labelY - 4, width: 1, height: 38).fill()
        AnalyticsDrawing.drawText(planTitle, at: NSPoint(x: planX, y: labelY), attributes: labelAttrs)
        AnalyticsDrawing.drawText(comparisonValue, at: NSPoint(x: planX, y: valY), attributes: valueAttrs)

        AnalyticsDrawing.drawText(summaryTitle, at: NSPoint(x: avgX, y: labelY), attributes: labelAttrs)
        AnalyticsDrawing.drawText(summaryValue, at: NSPoint(x: avgX, y: valY), attributes: valueAttrs)
    }
}
