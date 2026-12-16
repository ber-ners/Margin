//
//  OnboardingSettingsViewController.swift
//  Calendr
//

import Cocoa
import RxSwift

/// The whole reference stays visible in Settings, independent of guide progress.
final class OnboardingSettingsViewController: NSViewController, SettingsUI {

    private let onOpenWorkspaceGuide: () -> Void
    private let isWorkspaceStarterRunning: Observable<Bool>
    private let textScaling: Observable<Double>
    private let localize: (String) -> String
    private let stateScheduler: ImmediateSchedulerType
    private let disposeBag = DisposeBag()
    private var wrappingLabels: [(label: NSTextField, minimumHeight: NSLayoutConstraint)] = []

    private lazy var startButton = NSButton(
        title: localize("onboarding.starter.open"), target: self, action: #selector(startWorkspaceGuide(_:))
    )

    init(
        onOpenWorkspaceGuide: @escaping () -> Void,
        isWorkspaceStarterRunning: Observable<Bool> = .just(false),
        textScaling: Observable<Double> = Scaling.observable,
        localize: @escaping (String) -> String = OnboardingL10n.string,
        stateScheduler: ImmediateSchedulerType = MainScheduler.instance
    ) {
        self.onOpenWorkspaceGuide = onOpenWorkspaceGuide
        self.isWorkspaceStarterRunning = isWorkspaceStarterRunning
        self.textScaling = textScaling
        self.localize = localize
        self.stateScheduler = stateScheduler
        super.init(nibName: nil, bundle: nil)
        title = localize("onboarding.settings.title")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        startButton.bezelStyle = .rounded
        startButton.controlSize = .large
        startButton.bezelColor = .controlAccentColor
        startButton.keyEquivalent = "\r"
        startButton.setContentHuggingPriority(.required, for: .horizontal)
        startButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        startButton.setAccessibilityIdentifier("settings.onboarding.workspaceStarter")

        let title = makeLabel("onboarding.starter.card_title", size: 15, weight: .semibold)
        title.setAccessibilityIdentifier("settings.onboarding.title")
        let copy = makeLabel("onboarding.settings.subtitle", size: 12, secondary: true)
        copy.setAccessibilityIdentifier("settings.onboarding.subtitle")
        let intro = makeFullWidthStack([title, copy], spacing: 5)
        let action = NSStackView(views: [startButton, .spacer]).with(alignment: .centerY)
        let firstCard = makeCard(makeFullWidthStack([intro, action], spacing: 12))

        let steps = OnboardingWorkspaceStarter.guideTopics.map { topic in
            makeGuideRow("onboarding.guide.\(topic)")
        }
        let entries = OnboardingWorkspaceStarter.captureEntries.map { entry in
            makeGuideRow("onboarding.guide.entry.\(entry)")
        }
        installSections([
            firstCard,
            makeGuideCard("onboarding.guide.steps.title", rows: steps),
            makeGuideCard("onboarding.guide.entries.title", rows: entries)
        ])

        isWorkspaceStarterRunning
            .observe(on: stateScheduler)
            .distinctUntilChanged()
            .bind { [weak self] running in
                guard let self else { return }
                startButton.title = localize(running ? "onboarding.starter.continue" : "onboarding.starter.open")
            }
            .disposed(by: disposeBag)
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        for (label, minimumHeight) in wrappingLabels {
            let width = label.bounds.width.rounded(.down)
            guard width > 0, let cell = label.cell else { continue }
            if abs(label.preferredMaxLayoutWidth - width) >= 0.5 {
                label.preferredMaxLayoutWidth = width
            }
            // Nested stack views may keep a one-line intrinsic height after a
            // width change. Use the native cell's actual height at that width.
            let height = ceil(cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 1_000)).height)
            if abs(minimumHeight.constant - height) >= 0.5 { minimumHeight.constant = height }
        }
    }

    private func makeGuideCard(_ titleKey: String, rows: [NSView]) -> NSView {
        let heading = makeLabel(titleKey, size: 14, weight: .semibold)
        return makeCard(makeFullWidthStack([heading] + rows, spacing: 12))
    }

    private func makeGuideRow(_ prefix: String) -> NSView {
        let heading = makeLabel(prefix + ".title", size: 13, weight: .semibold)
        heading.setAccessibilityIdentifier(prefix + ".title")
        let body = makeLabel(prefix + ".detail", size: 12, secondary: true)
        body.setAccessibilityIdentifier(prefix + ".detail")
        return makeFullWidthStack([heading, body], spacing: 3)
    }

    private func makeLabel(
        _ key: String, size: CGFloat, weight: NSFont.Weight = .regular, secondary: Bool = false
    ) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: localize(key))
        label.font = .systemFont(ofSize: size, weight: weight)
        label.textColor = secondary ? .secondaryLabelColor : .labelColor
        label.preferredMaxLayoutWidth = 360
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .vertical)
        textScaling
            .map { NSFont.systemFont(ofSize: size * CGFloat($0), weight: weight) }
            .bind { [weak label] in label?.font = $0 }
            .disposed(by: disposeBag)
        let minimumHeight = label.heightAnchor.constraint(greaterThanOrEqualToConstant: 0)
        minimumHeight.isActive = true
        wrappingLabels.append((label, minimumHeight))
        return label
    }

    @objc private func startWorkspaceGuide(_ sender: NSButton) {
        onOpenWorkspaceGuide()
    }
}

extension OnboardingTarget {
    var settingsKey: String { rawValue }
}
