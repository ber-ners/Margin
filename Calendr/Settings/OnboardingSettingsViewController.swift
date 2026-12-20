//
//  OnboardingSettingsViewController.swift
//  Calendr
//
//  Unified Guide reference inside Settings. Always readable independently of
//  guide progress, matching Margin's restrained charcoal + system accent theme.
//

import Cocoa
import RxSwift

final class OnboardingSettingsViewController: NSViewController, SettingsUI {

    private let onOpenWorkspaceGuide: () -> Void
    private let isWorkspaceStarterRunning: Observable<Bool>
    private let textScaling: Observable<Double>
    private let localize: (String) -> String
    private let stateScheduler: ImmediateSchedulerType
    private let disposeBag = DisposeBag()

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

        installSections([
            firstCard,
            makeStepsCard(),
            makeEntriesCard()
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

    // MARK: - Section Builders

    private func makeStepsCard() -> NSView {
        let heading = makeLabel("onboarding.guide.steps.title", size: 13.5, weight: .semibold)
        let topics = OnboardingWorkspaceStarter.guideTopics
        var content: [NSView] = [heading]

        for (index, topic) in topics.enumerated() {
            content.append(makeStepRow(number: index + 1, prefix: "onboarding.guide.\(topic)"))
            if index < topics.count - 1 {
                content.append(makeHairlineDivider())
            }
        }
        return makeCard(makeFullWidthStack(content, spacing: 9))
    }

    private func makeStepRow(number: Int, prefix: String) -> NSView {
        let badge = StepNumberBadge(number: number)
        badge.setContentHuggingPriority(.required, for: .horizontal)
        badge.setContentCompressionResistancePriority(.required, for: .horizontal)
        let rawTitle = localize(prefix + ".title")
        let cleanTitle = Self.stripLeadingNumber(from: rawTitle)
        let heading = makeRawLabel(cleanTitle, size: 12.5, weight: .semibold)
        heading.setAccessibilityIdentifier(prefix + ".title")
        let body = makeLabel(prefix + ".detail", size: 11.5, secondary: true)
        body.setAccessibilityIdentifier(prefix + ".detail")
        let textColumn = makeFullWidthStack([heading, body], spacing: 2)

        let row = NSStackView(views: [badge, textColumn])
            .with(orientation: .horizontal)
            .with(alignment: .top)
            .with(spacing: 10)
        textColumn.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textColumn.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return row
    }

    private func makeEntriesCard() -> NSView {
        let heading = makeLabel("onboarding.guide.entries.title", size: 13.5, weight: .semibold)
        let entries = OnboardingWorkspaceStarter.captureEntries
        let tiles = entries.map { entry in
            makeEntryTile(entry: entry, symbolName: Self.symbolName(forEntry: entry))
        }

        let gridRows: [[NSView]] = stride(from: 0, to: tiles.count, by: 2).map { start in
            Array(tiles[start..<min(start + 2, tiles.count)])
        }
        let grid = NSGridView(views: gridRows)
        grid.translatesAutoresizingMaskIntoConstraints = false
        grid.rowSpacing = 8
        grid.columnSpacing = 8
        grid.xPlacement = .fill
        grid.yPlacement = .fill
        if grid.numberOfColumns == 2, tiles.count >= 2 {
            tiles[0].widthAnchor.constraint(equalTo: tiles[1].widthAnchor).isActive = true
        }
        return makeCard(makeFullWidthStack([heading, grid], spacing: 10))
    }

    private func makeEntryTile(entry: String, symbolName: String) -> NSView {
        let prefix = "onboarding.guide.entry.\(entry)"
        let tile = EntryTileView()

        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11.5, weight: .semibold))
        icon.contentTintColor = .controlAccentColor
        icon.size(equalTo: 14)

        let heading = makeLabel(prefix + ".title", size: 12, weight: .semibold)
        heading.setAccessibilityIdentifier(prefix + ".title")

        let headerRow = NSStackView(views: [icon, heading])
            .with(orientation: .horizontal)
            .with(alignment: .centerY)
            .with(spacing: 6)

        let body = makeLabel(prefix + ".detail", size: 11, secondary: true)
        body.setAccessibilityIdentifier(prefix + ".detail")

        let stack = makeFullWidthStack([headerRow, body], spacing: 4)
        tile.addSubview(stack)
        stack.edges(equalTo: tile, margins: .init(horizontal: 11, vertical: 9))
        return tile
    }

    private func makeHairlineDivider() -> NSView {
        let line = AppearanceObservingView()
        line.wantsLayer = true
        line.height(equalTo: 1)
        line.onAppearanceChanged = { [weak line] in
            guard let line else { return }
            let isDark = MarginTheme.isDark(line.effectiveAppearance)
            line.layer?.backgroundColor = MarginTheme.hairlineColor(isDark: isDark).withAlphaComponent(isDark ? 0.10 : 0.08).cgColor
        }
        line.onAppearanceChanged?()
        return line
    }

    private func makeLabel(
        _ key: String, size: CGFloat, weight: NSFont.Weight = .regular, secondary: Bool = false
    ) -> NSTextField {
        makeRawLabel(localize(key), size: size, weight: weight, secondary: secondary)
    }

    private func makeRawLabel(
        _ text: String, size: CGFloat, weight: NSFont.Weight = .regular, secondary: Bool = false
    ) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: size, weight: weight)
        label.textColor = secondary ? .secondaryLabelColor : .labelColor
        label.usesSingleLineMode = false
        label.lineBreakMode = .byWordWrapping
        // Let AppKit's layout engine wrap automatically at the resolved width
        // instead of mutating preferredMaxLayoutWidth inside viewDidLayout().
        label.preferredMaxLayoutWidth = 0
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .vertical)
        textScaling
            .map { NSFont.systemFont(ofSize: size * CGFloat($0), weight: weight) }
            .bind { [weak label] in label?.font = $0 }
            .disposed(by: disposeBag)
        return label
    }

    private static func stripLeadingNumber(from text: String) -> String {
        guard let range = text.range(of: #"^\d+\.\s*"#, options: .regularExpression) else { return text }
        return String(text[range.upperBound...])
    }

    private static func symbolName(forEntry entry: String) -> String {
        switch entry {
        case "workspace": return "macwindow"
        case "edge": return "dock.rectangle"
        case "quick": return "bolt.fill"
        case "menubar": return "menubar.rectangle"
        default: return "square.and.pencil"
        }
    }

    @objc private func startWorkspaceGuide(_ sender: NSButton) {
        onOpenWorkspaceGuide()
    }
}

// MARK: - Local Guide Visual Primitives

private final class StepNumberBadge: AppearanceObservingView {

    private let label = NSTextField(labelWithString: "")

    init(number: Int) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 11
        layer?.borderWidth = 1
        size(equalTo: 22)

        label.stringValue = String(number)
        label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        label.alignment = .center
        addSubview(label)
        label.center(in: self)

        onAppearanceChanged = { [weak self] in self?.applyTheme() }
        applyTheme()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func applyTheme() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = MarginTheme.isDark(effectiveAppearance)
            let accent = NSColor.controlAccentColor
            let resolved = accent.usingColorSpace(.sRGB) ?? accent
            layer?.backgroundColor = resolved.withAlphaComponent(isDark ? 0.16 : 0.12).cgColor
            layer?.borderColor = resolved.withAlphaComponent(isDark ? 0.42 : 0.34).cgColor
            label.textColor = isDark ? resolved.blended(withFraction: 0.25, of: .white) ?? resolved : resolved
        }
    }
}

private final class EntryTileView: AppearanceObservingView {

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.borderWidth = 1
        onAppearanceChanged = { [weak self] in self?.applyTheme() }
        applyTheme()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func applyTheme() {
        let isDark = MarginTheme.isDark(effectiveAppearance)
        layer?.backgroundColor = MarginTheme.nestedOverlay(isDark: isDark, alpha: isDark ? 0.045 : 0.03).cgColor
        layer?.borderColor = MarginTheme.hairlineColor(isDark: isDark).cgColor
    }
}
