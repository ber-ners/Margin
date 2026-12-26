//
//  AnalyticsWorkspaceViewController.swift
//  Calendr
//
//  Time Analytics workspace — the single integration entry point. Consumes
//  TimeAnalyticsProviding only; every interaction calls a provider method and
//  every pixel is rendered from provider.snapshot. No local data source.
//

import AppKit
import RxSwift

final class AnalyticsWorkspaceViewController: NSViewController {

    private let provider: TimeAnalyticsProviding
    private let dateProvider: DateProviding
    private let appearance: Observable<WorkspaceAppearance>

    private let root = AppearanceObservingView()
    private let statsHeader: StatsHeaderView
    private let divider1 = NSView()
    private let middle = NSView()
    private let trend: TrendChartView
    private let midDivider = NSView()
    private let distribution: DistributionView
    private let divider2 = NSView()
    private let bottom: BottomSwitcherView

    private let disposeBag = DisposeBag()
    private let paneVisible = BehaviorSubject<Bool>(value: false)
    private var timer: Timer?

    private var currentAppearance: WorkspaceAppearance = .glass
    private var snapshot: AnalyticsSnapshot?
    private var renderedSnapshot: AnalyticsSnapshot?
    private var renderedMetric: AnalyticsMetric?
    private var renderedIsDark: Bool?
    private var renderedAppearance: WorkspaceAppearance?
    private var currentPeriod: AnalyticsPeriod = .day
    private var currentSelectedDate: Date = Date()
    private var currentFilter: UUID?
    private var metric: AnalyticsMetric = .plan
    private var currentMode: AnalyticsBottomMode = .heatmap
    private var highlightHour: Int? {
        get { bottom.dailyLineView.highlightHour }
        set { bottom.dailyLineView.highlightHour = newValue }
    }
    private var lastDateForDirection: Date?
    private var forward = true

    init(
        provider: TimeAnalyticsProviding,
        dateProvider: DateProviding,
        appearance: Observable<WorkspaceAppearance>
    ) {
        self.provider = provider
        self.dateProvider = dateProvider
        self.appearance = appearance

        let palette = AnalyticsPalette(isDark: MarginTheme.isDark())
        statsHeader = StatsHeaderView(palette: palette)
        trend = TrendChartView(palette: palette)
        distribution = DistributionView(palette: palette)
        bottom = BottomSwitcherView(palette: palette)

        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        buildLayout()
        bind()
        root.onAppearanceChanged = { [weak self] in self?.render(animated: false) }
    }

    private var windowVisibilityObservers: [NSObjectProtocol] = []
    private var isPaneCurrentlyVisible = false

    deinit {
        stopTimer()
        removeWindowVisibilityObservers()
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        if let window = view.window {
            installWindowVisibilityObservers(for: window)
        }
        syncTimer()
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        stopTimer()
        removeWindowVisibilityObservers()
    }

    // MARK: - Layout

    private func buildLayout() {
        let initialDivider = AnalyticsPalette(isDark: MarginTheme.isDark()).hairline.cgColor
        [divider1, midDivider, divider2].forEach {
            $0.wantsLayer = true
            $0.layer?.backgroundColor = initialDivider
        }
        root.addSubview(statsHeader)
        root.addSubview(divider1)
        root.addSubview(middle)
        root.addSubview(divider2)
        root.addSubview(bottom)
        middle.addSubview(trend)
        middle.addSubview(midDivider)
        middle.addSubview(distribution)

        statsHeader.onMetric = { [weak self] metric in
            guard let self, self.metric != metric else { return }
            self.metric = metric
            highlightHour = nil
            if metric == .focus && currentSelectedDate > dateProvider.now {
                provider.goToday()
            } else {
                render(animated: true)
            }
        }
        statsHeader.onPeriod = { [weak self] in
            self?.highlightHour = nil
            self?.provider.setPeriod($0)
        }
        statsHeader.onStep = { [weak self] delta in
            guard let self else { return }
            self.highlightHour = nil
            self.stepByPeriod(delta)
        }
        statsHeader.onToday = { [weak self] in
            guard let self else { return }
            self.highlightHour = nil
            self.provider.goToday()
            if self.currentMode == .dailyLine {
                self.bottom.dailyLineView.flashCurrentTime()
            }
        }

        trend.onSelectDate = { [weak self] in
            guard let self, metric == .plan || $0 <= dateProvider.now else { return }
            if currentPeriod == .day {
                highlightHour = dateProvider.calendar.component(.hour, from: $0)
                provider.setBottomMode(.dailyLine)
            } else {
                highlightHour = nil
                provider.selectDate($0)
            }
        }
        distribution.onSelectCategory = { [weak self] in self?.provider.selectCategory($0) }

        bottom.onModeChange = { [weak self] mode in
            if mode == .heatmap { self?.highlightHour = nil }
            self?.provider.setBottomMode(mode)
        }
        bottom.dailyLineHeaderView.onStep = { [weak self] in
            self?.highlightHour = nil
            self?.provider.stepDay($0)
        }
        bottom.dailyLineHeaderView.onToday = { [weak self] in
            guard let self else { return }
            self.highlightHour = nil
            self.provider.goToday()
            if self.currentMode == .dailyLine {
                self.bottom.dailyLineView.flashCurrentTime()
            }
        }
        bottom.heatmapView.onSelect = { [weak self] date, hour in
            guard let self else { return }
            self.highlightHour = hour
            self.provider.setBottomMode(.dailyLine)
            self.provider.selectDate(date)
        }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let w = root.bounds.width
        let h = root.bounds.height
        let inset: CGFloat = 18
        let contentW = max(0, w - inset * 2)

        let statsH: CGFloat = 122
        let midH = min(210, max(148, h * 0.34))
        let statsY = max(0, h - statsH)
        let div1Y = max(0, statsY - 12)
        let midY = max(0, div1Y - 12 - midH)
        let div2Y = max(0, midY - 12)
        let bottomY: CGFloat = 12
        let bottomH = max(0, div2Y - 12 - bottomY)

        statsHeader.frame = NSRect(x: inset, y: statsY, width: contentW, height: statsH)
        divider1.frame = NSRect(x: inset, y: div1Y, width: contentW, height: 1)
        middle.frame = NSRect(x: inset, y: midY, width: contentW, height: midH)
        divider2.frame = NSRect(x: inset, y: div2Y, width: contentW, height: 1)
        bottom.frame = NSRect(x: inset, y: bottomY, width: contentW, height: bottomH)

        let gap: CGFloat = 24
        let split = max(0, (contentW - gap) * 0.62).rounded()
        trend.frame = NSRect(x: 0, y: 0, width: split, height: midH)
        midDivider.frame = NSRect(x: split + gap / 2, y: 4, width: 1, height: max(0, midH - 8))
        distribution.frame = NSRect(x: split + gap, y: 0, width: max(0, contentW - split - gap), height: midH)
    }

    // MARK: - Bindings

    private func bind() {
        // Gate snapshot aggregation on pane visibility so hidden Calendar edits never
        // recompute the 168-hour heatmap and sweep-line metrics in the background.
        paneVisible
            .distinctUntilChanged()
            .flatMapLatest { [provider] visible -> Observable<AnalyticsSnapshot> in
                visible ? provider.snapshot : .empty()
            }
            .subscribe(onNext: { [weak self] s in
                guard let self else { return }
                let wasFirst = self.snapshot == nil
                if wasFirst && s.plannedSeconds == 0 && s.effectiveSeconds > 0 {
                    self.metric = .focus
                }
                self.snapshot = s
                self.currentPeriod = s.period
                self.updateDirection(for: s.selectedDate)
                self.currentSelectedDate = s.selectedDate
                self.currentFilter = s.filterCategoryId
                guard self.isViewLoaded, !self.view.isHiddenOrHasHiddenAncestor else { return }
                self.render(animated: !wasFirst && self.renderedSnapshot != nil)
            })
            .disposed(by: disposeBag)

        provider.bottomMode
            .distinctUntilChanged()
            .subscribe(onNext: { [weak self] mode in
                guard let self else { return }
                self.currentMode = mode
                if let snapshot = self.snapshot, !self.view.isHiddenOrHasHiddenAncestor {
                    let palette = AnalyticsPalette(isDark: MarginTheme.isDark(self.view.effectiveAppearance))
                    if mode == .heatmap {
                        self.configureHeatmap(snapshot, palette: palette, animated: false)
                    } else {
                        self.configureDailyLine(snapshot, palette: palette, animated: false)
                    }
                }
                self.bottom.dailyLineView.updateNow(self.dateProvider.now)
                self.bottom.setMode(mode, animated: true)
            })
            .disposed(by: disposeBag)

        appearance
            .subscribe(onNext: { [weak self] appearance in
                guard let self else { return }
                self.currentAppearance = appearance
                guard !self.view.isHiddenOrHasHiddenAncestor else { return }
                MarginTheme.workspaceAppearance = appearance
                self.render(animated: false)
            })
            .disposed(by: disposeBag)

        dateProvider.calendarUpdated
            .subscribe(onNext: { [weak self] _ in
                guard let self, !self.view.isHiddenOrHasHiddenAncestor else { return }
                self.render(animated: false)
            })
            .disposed(by: disposeBag)

        if !view.isHiddenOrHasHiddenAncestor {
            isPaneCurrentlyVisible = true
            paneVisible.onNext(true)
            syncTimer()
        }
    }

    private var shouldRunTimer: Bool {
        guard isPaneCurrentlyVisible,
              !view.isHiddenOrHasHiddenAncestor,
              let window = view.window,
              window.isVisible,
              !window.isMiniaturized,
              window.occlusionState.contains(.visible) else {
            return false
        }
        return true
    }

    private func installWindowVisibilityObservers(for window: NSWindow) {
        removeWindowVisibilityObservers()
        let nc = NotificationCenter.default
        let names: [Notification.Name] = [
            NSWindow.didChangeOcclusionStateNotification,
            NSWindow.willCloseNotification,
            NSWindow.didMiniaturizeNotification,
            NSWindow.didDeminiaturizeNotification,
            NSWindow.didBecomeKeyNotification
        ]
        windowVisibilityObservers = names.map { name in
            nc.addObserver(forName: name, object: window, queue: .main) { [weak self] note in
                guard let self else { return }
                if note.name == NSWindow.willCloseNotification || note.name == NSWindow.didMiniaturizeNotification {
                    self.stopTimer()
                } else {
                    self.syncTimer(refreshIfStarting: true)
                }
            }
        }
    }

    private func removeWindowVisibilityObservers() {
        guard !windowVisibilityObservers.isEmpty else { return }
        let nc = NotificationCenter.default
        for observer in windowVisibilityObservers {
            nc.removeObserver(observer)
        }
        windowVisibilityObservers.removeAll()
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func syncTimer(refreshIfStarting: Bool = false) {
        guard shouldRunTimer else {
            stopTimer()
            return
        }
        let wasStopped = timer == nil
        if wasStopped {
            startTimer()
            if refreshIfStarting {
                refreshTime()
            }
        }
    }

    private func startTimer() {
        guard timer == nil else { return }
        let created = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            guard let self else { return }
            guard self.shouldRunTimer else {
                self.stopTimer()
                return
            }
            self.provider.refreshTime()
            if self.currentMode == .dailyLine {
                self.bottom.dailyLineView.updateNow(self.dateProvider.now)
            }
        }
        created.tolerance = 3.0
        RunLoop.main.add(created, forMode: .common)
        timer = created
    }

    func openFocus(period: AnalyticsPeriod) {
        metric = .focus
        highlightHour = nil
        provider.openFocus(period: period)
        if !view.isHiddenOrHasHiddenAncestor {
            render(animated: false)
        }
    }

    func setPaneVisible(_ visible: Bool) {
        isPaneCurrentlyVisible = visible
        if visible {
            paneVisible.onNext(true)
            if let window = view.window, windowVisibilityObservers.isEmpty {
                installWindowVisibilityObservers(for: window)
            }
            syncTimer()
            refreshTime()
        } else {
            paneVisible.onNext(false)
            stopTimer()
        }
    }

    func refreshTime() {
        provider.refreshTime()
        // Only perform a fallback render if the refresh did not already emit & render the latest snapshot.
        let isDark = MarginTheme.isDark(view.effectiveAppearance)
        if renderedSnapshot != snapshot || renderedMetric != metric || renderedIsDark != isDark || renderedAppearance != currentAppearance {
            render(animated: false)
        }
    }

    // MARK: - Rendering

    private func stepByPeriod(_ delta: Int) {
        let calendar = dateProvider.calendar
        let target: Date?
        switch currentPeriod {
        case .day:
            target = calendar.date(byAdding: .day, value: delta, to: currentSelectedDate)
        case .week:
            target = calendar.date(byAdding: .day, value: delta * 7, to: currentSelectedDate)
        case .month:
            target = calendar.date(byAdding: .month, value: delta, to: currentSelectedDate)
        }
        guard let next = target else { return }
        let todayStart = calendar.startOfDay(for: dateProvider.now)
        let clamped = metric == .focus && delta > 0 && next > todayStart ? todayStart : next
        provider.selectDate(clamped)
    }

    private func updateDirection(for date: Date) {
        if let last = lastDateForDirection {
            forward = date >= last
        }
        lastDateForDirection = date
    }

    private func render(animated: Bool) {
        guard let s = snapshot, isViewLoaded, !view.isHiddenOrHasHiddenAncestor else { return }
        render(snapshot: s, animated: animated)
    }

    private func render(snapshot s: AnalyticsSnapshot, animated: Bool) {
        MarginTheme.workspaceAppearance = currentAppearance
        let isDark = MarginTheme.isDark(view.effectiveAppearance)
        renderedSnapshot = s
        renderedMetric = metric
        renderedIsDark = isDark
        renderedAppearance = currentAppearance

        let palette = AnalyticsPalette(isDark: isDark)
        let dividerColor = palette.hairline.cgColor
        divider1.layer?.backgroundColor = dividerColor
        midDivider.layer?.backgroundColor = dividerColor
        divider2.layer?.backgroundColor = dividerColor
        var calendar = dateProvider.calendar
        if calendar.locale == nil { calendar.locale = .current }
        let isToday = dateProvider.isDateInToday(currentSelectedDate)
        let todayStart = calendar.startOfDay(for: dateProvider.now)
        let canStepForward: Bool = {
            if metric == .plan { return true }
            switch s.period {
            case .day: return !isToday
            case .week, .month: return s.range.end <= todayStart
            }
        }()

        statsHeader.updatePalette(palette)
        statsHeader.configure(snapshot: s, metric: metric, calendar: calendar, isToday: isToday,
                              canStepForward: canStepForward, forward: forward, animated: animated)
        trend.configure(points: s.trend, period: currentPeriod, selectedDate: currentSelectedDate,
                        palette: palette, calendar: calendar, animated: animated)
        let showPlan = metric == .plan
        distribution.configure(distribution: showPlan ? s.plannedDistribution : s.distribution,
                               showingPlan: showPlan, filterCategoryId: currentFilter,
                               palette: palette, animated: animated)
        bottom.metric = metric
        bottom.updatePalette(palette)

        if currentMode == .heatmap {
            configureHeatmap(s, palette: palette, animated: animated)
        }
        configureDailyLine(s, palette: palette, animated: currentMode == .dailyLine && animated)
    }

    private func configureHeatmap(_ snapshot: AnalyticsSnapshot, palette: AnalyticsPalette, animated: Bool) {
        var calendar = dateProvider.calendar
        if calendar.locale == nil { calendar.locale = .current }
        bottom.heatmapView.configure(
            cells: metric == .plan ? snapshot.plannedHeatmap : snapshot.heatmap,
            metric: metric, selectedDate: snapshot.selectedDate, filterCategoryId: currentFilter,
            palette: palette,
            calendar: calendar, animated: animated
        )
    }

    private func configureDailyLine(_ snapshot: AnalyticsSnapshot, palette: AnalyticsPalette, animated: Bool) {
        var calendar = dateProvider.calendar
        if calendar.locale == nil { calendar.locale = .current }
        let isToday = dateProvider.isDateInToday(currentSelectedDate)
        let daily = metric == .plan ? snapshot.plannedDaily : snapshot.daily
        bottom.dailyLineView.configure(detail: daily, metric: metric, selectedDate: currentSelectedDate,
                                       calendar: calendar, now: dateProvider.now,
                                       palette: palette,
                                       animated: animated)
        bottom.dailyLineHeaderView.configure(detail: daily, metric: metric, calendar: calendar,
                                             isToday: isToday, palette: palette)
    }
}
