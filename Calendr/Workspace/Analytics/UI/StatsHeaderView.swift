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

    var onPeriod: ((AnalyticsPeriod) -> Void)?
    var onStep: ((Int) -> Void)?
    var onToday: (() -> Void)?

    private let periodSelector: AnalyticsPeriodSelector
    private let dateFlip = DigitFlipView()
    private let prevButton: AnalyticsTextButton
    private let todayButton: AnalyticsTextButton
    private let nextButton: AnalyticsTextButton
    private let numberView: StatNumberView

    private var palette: AnalyticsPalette
    private var plannedText = "计划 0m"
    private var averageText = "日均 0m"
    private var isToday = false

    init(palette: AnalyticsPalette) {
        self.palette = palette
        periodSelector = AnalyticsPeriodSelector(selected: .day, palette: palette)
        prevButton = AnalyticsTextButton(title: "‹", palette: palette)
        todayButton = AnalyticsTextButton(title: "今天", palette: palette)
        nextButton = AnalyticsTextButton(title: "›", palette: palette)
        numberView = StatNumberView(palette: palette)
        super.init(frame: .zero)
        wantsLayer = true

        dateFlip.font = .systemFont(ofSize: 22, weight: .semibold)
        dateFlip.textColor = palette.primaryText
        addSubview(dateFlip)
        addSubview(periodSelector)
        addSubview(prevButton)
        addSubview(todayButton)
        addSubview(nextButton)
        addSubview(numberView)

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
        periodSelector.palette = palette
        prevButton.palette = palette
        todayButton.palette = palette
        nextButton.palette = palette
        numberView.palette = palette
        dateFlip.textColor = palette.primaryText
        needsDisplay = true
    }

    func configure(
        snapshot: AnalyticsSnapshot,
        calendar: Calendar,
        isToday: Bool,
        forward: Bool,
        animated: Bool
    ) {
        self.isToday = isToday
        periodSelector.select(snapshot.period, animated: animated)
        dateFlip.display(dateTitle(snapshot: snapshot, calendar: calendar, isToday: isToday),
                         forward: forward, animated: animated)
        needsLayout = true
        numberView.setSeconds(snapshot.effectiveSeconds, animated: animated)
        plannedText = "计划 \(AnalyticsFormat.compactDuration(snapshot.plannedSeconds))"
        averageText = "日均 \(AnalyticsFormat.compactDuration(snapshot.dailyAverageSeconds))"
        nextButton.isEnabled = !isToday
        todayButton.isEnabled = !isToday
        needsDisplay = true
    }

    private func dateTitle(snapshot: AnalyticsSnapshot, calendar: Calendar, isToday: Bool) -> String {
        switch snapshot.period {
        case .day:
            let c = calendar.dateComponents([.month, .day], from: snapshot.selectedDate)
            let base = "\(c.month ?? 0)月\(c.day ?? 0)日"
            let wd = calendar.shortWeekdaySymbols[(calendar.component(.weekday, from: snapshot.selectedDate) - 1) % 7]
            return isToday ? "\(base) \(wd) · 今天" : "\(base) \(wd)"
        case .week:
            let start = calendar.date(byAdding: .day,
                value: -((calendar.component(.weekday, from: snapshot.range.start) - calendar.firstWeekday + 7) % 7),
                to: snapshot.range.start) ?? snapshot.range.start
            let end = calendar.date(byAdding: .day, value: 6, to: start) ?? start
            let a = calendar.dateComponents([.month, .day], from: start)
            let b = calendar.dateComponents([.month, .day], from: end)
            return "\(a.month ?? 0)月\(a.day ?? 0)日 – \(b.month ?? 0)月\(b.day ?? 0)日"
        case .month:
            let c = calendar.dateComponents([.year, .month], from: snapshot.selectedDate)
            return "\(c.year ?? 0)年\(c.month ?? 0)月"
        }
    }

    override func layout() {
        super.layout()
        let navW: CGFloat = 30
        periodSelector.frame = CGRect(x: 0, y: 0, width: min(220, bounds.width * 0.42), height: 28)

        let right = bounds.maxX
        nextButton.frame = CGRect(x: right - navW, y: 0, width: navW, height: 28)
        todayButton.frame = CGRect(x: right - navW - 52, y: 0, width: 50, height: 28)
        prevButton.frame = CGRect(x: right - navW - 52 - navW - 4, y: 0, width: navW, height: 28)

        let dw = dateFlip.intrinsicContentSize.width
        let dh = dateFlip.intrinsicContentSize.height
        dateFlip.frame = CGRect(x: (bounds.width - dw) / 2, y: 38, width: dw, height: dh)

        numberView.frame = CGRect(x: 0, y: 70, width: bounds.width, height: 60)
    }

    override func draw(_ dirtyRect: NSRect) {
        let y = bounds.height - 10
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .regular),
            .foregroundColor: palette.secondaryText
        ]
        let combined = "\(plannedText)   ·   \(averageText)"
        AnalyticsDrawing.drawText(combined, at: NSPoint(x: bounds.midX, y: y),
                                  attributes: attrs, align: .center)
    }
}
