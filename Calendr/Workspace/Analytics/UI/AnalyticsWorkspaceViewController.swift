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
    private let middle = NSView()
    private let trend: TrendChartView
    private let distribution: DistributionView
    private let bottom: BottomSwitcherView

    private let disposeBag = DisposeBag()
    private var timer: Timer?

    private var currentAppearance: WorkspaceAppearance = .glass
    private var snapshot: AnalyticsSnapshot?
    private var currentPeriod: AnalyticsPeriod = .day
    private var currentSelectedDate: Date = Date()
    private var currentFilter: UUID?
    private var currentMode: AnalyticsBottomMode = .heatmap
    private var highlightHour: Int?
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

    deinit {
        timer?.invalidate()
    }

    // MARK: - Layout

    private func buildLayout() {
        root.addSubview(statsHeader)
        root.addSubview(middle)
        root.addSubview(bottom)
        middle.addSubview(trend)
        middle.addSubview(distribution)

        statsHeader.onPeriod = { [weak self] in self?.provider.setPeriod($0) }
        statsHeader.onStep = { [weak self] in self?.provider.stepDay($0) }
        statsHeader.onToday = { [weak self] in self?.provider.goToday() }

        trend.onSelectDate = { [weak self] in self?.provider.selectDate($0) }
        distribution.onSelectCategory = { [weak self] in self?.provider.selectCategory($0) }

        bottom.onModeChange = { [weak self] in self?.provider.setBottomMode($0) }
        bottom.dailyLineHeaderView.onStep = { [weak self] in self?.provider.stepDay($0) }
        bottom.dailyLineHeaderView.onToday = { [weak self] in self?.provider.goToday() }
        bottom.heatmapView.onSelect = { [weak self] date, hour in
            guard let self else { return }
            self.highlightHour = hour
            self.provider.selectDate(date)
            self.provider.setBottomMode(.dailyLine)
        }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let w = root.bounds.width
        let h = root.bounds.height
        let inset: CGFloat = 12
        let contentW = max(0, w - inset * 2)

        let statsH: CGFloat = 150
        let midH = min(178, max(118, h * 0.32))
        let bottomY = statsH + midH + 10
        let bottomH = max(0, h - bottomY - 6)

        statsHeader.frame = NSRect(x: inset, y: 2, width: contentW, height: statsH)
        middle.frame = NSRect(x: inset, y: statsH + 4, width: contentW, height: midH)
        bottom.frame = NSRect(x: inset, y: bottomY, width: contentW, height: bottomH)

        let gap: CGFloat = 16
        let split = (contentW - gap) * 0.65
        trend.frame = NSRect(x: 0, y: 0, width: split, height: midH)
        distribution.frame = NSRect(x: split + gap, y: 0, width: max(0, contentW - split - gap), height: midH)
    }

    // MARK: - Bindings

    private func bind() {
        provider.snapshot
            .subscribe(onNext: { [weak self] s in
                guard let self else { return }
                self.snapshot = s
                self.currentPeriod = s.period
                self.updateDirection(for: s.selectedDate)
                self.currentSelectedDate = s.selectedDate
                self.currentFilter = s.filterCategoryId
                self.render(animated: true)
            })
            .disposed(by: disposeBag)

        provider.period
            .subscribe(onNext: { [weak self] in
                guard let self else { return }
                self.currentPeriod = $0
                self.render(animated: false)
            })
            .disposed(by: disposeBag)

        provider.selectedDate
            .subscribe(onNext: { [weak self] in
                guard let self else { return }
                self.updateDirection(for: $0)
                self.currentSelectedDate = $0
                self.render(animated: false)
            })
            .disposed(by: disposeBag)

        provider.filterCategoryId
            .subscribe(onNext: { [weak self] in
                guard let self else { return }
                self.currentFilter = $0
                self.render(animated: false)
            })
            .disposed(by: disposeBag)

        provider.bottomMode
            .subscribe(onNext: { [weak self] mode in
                guard let self else { return }
                self.currentMode = mode
                self.bottom.setMode(mode, animated: true)
                self.render(animated: false)
            })
            .disposed(by: disposeBag)

        appearance
            .subscribe(onNext: { [weak self] appearance in
                guard let self else { return }
                self.currentAppearance = appearance
                MarginTheme.workspaceAppearance = appearance
                self.render(animated: false)
            })
            .disposed(by: disposeBag)

        dateProvider.calendarUpdated
            .subscribe(onNext: { [weak self] _ in self?.render(animated: false) })
            .disposed(by: disposeBag)

        // Keep the current-time marker fresh without replaying any data animation.
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            guard let self, self.currentMode == .dailyLine else { return }
            self.bottom.dailyLineView.setNeedsDisplay(self.bottom.dailyLineView.bounds)
        }
        RunLoop.main.add(timer!, forMode: .common)
    }

    // MARK: - Rendering

    private func updateDirection(for date: Date) {
        if let last = lastDateForDirection {
            forward = date >= last
        }
        lastDateForDirection = date
    }

    private func render(animated: Bool) {
        guard let s = snapshot, isViewLoaded else { return }
        MarginTheme.workspaceAppearance = currentAppearance
        let palette = AnalyticsPalette(isDark: MarginTheme.isDark())
        let isToday = dateProvider.isDateInToday(currentSelectedDate)
        let calendar = dateProvider.calendar

        statsHeader.updatePalette(palette)
        statsHeader.configure(snapshot: s, calendar: calendar, isToday: isToday,
                              forward: forward, animated: animated)
        trend.configure(points: s.trend, period: currentPeriod, selectedDate: currentSelectedDate,
                        palette: palette, calendar: calendar, animated: animated)
        distribution.configure(distribution: s.distribution, filterCategoryId: currentFilter,
                               palette: palette, animated: animated)
        bottom.updatePalette(palette)

        bottom.heatmapView.configure(cells: s.heatmap, selectedDate: currentSelectedDate,
                                     filterCategoryId: currentFilter, palette: palette,
                                     calendar: calendar, animated: animated)
        bottom.dailyLineView.configure(detail: s.daily, selectedDate: currentSelectedDate,
                                       calendar: calendar, now: dateProvider.now,
                                       highlightHour: highlightHour, palette: palette,
                                       animated: animated)
        bottom.dailyLineHeaderView.configure(detail: s.daily, calendar: calendar,
                                             isToday: isToday, palette: palette)
    }
}
