//
//  WhatsNewViewController.swift
//  Calendr
//
//  Native AppKit What's New view showing curated bilingual highlights,
//  one-click feature deep links, version switcher pills, and native Markdown
//  release notes via `UpdateReleaseNotesFormatter` (zero WebView).
//  Public macOS APIs only.
//

import AppKit
import QuartzCore

final class WhatsNewViewController: NSViewController {

    static let preferredSize = NSSize(width: 540, height: 610)

    var onAction: ((WhatsNewAction) -> Void)?
    var onContinue: (() -> Void)?

    private var releases: [WhatsNewRelease]
    private(set) var selectedVersion: String
    private var showTechnicalNotes = false

    // Chrome & Layout
    private let rootView = AppearanceObservingView()
    private let headerContainer = NSView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: Strings.WhatsNew.windowTitle)
    private let versionPill = WhatsNewBadgeView()
    private let headlineLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(wrappingLabelWithString: "")
    private let versionSwitcherStack = NSStackView(.horizontal)
    private var versionButtons: [String: WhatsNewVersionButton] = [:]

    private let topDivider = NSView()
    private let scrollView = NSScrollView()
    private let documentView = WhatsNewFlippedView()
    private let contentStack = NSStackView(.vertical)

    private let bottomDivider = NSView()
    private let footerContainer = NSView()
    private let githubButton = CursorButton(cursor: .pointingHand)
    private let continueButton = CursorButton(cursor: .pointingHand)

    private var featureCardViews: [WhatsNewFeatureCardView] = []
    private var notesToggleButton: CursorButton?
    private var markdownCardView: WhatsNewMarkdownCardView?

    init(releases: [WhatsNewRelease], initialVersion: String) {
        self.releases = releases
        self.selectedVersion = releases.contains(where: { $0.version == initialVersion })
            ? initialVersion
            : (releases.first?.version ?? initialVersion)
        super.init(nibName: nil, bundle: nil)
        title = Strings.WhatsNew.windowTitle
        preferredContentSize = Self.preferredSize
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var currentRelease: WhatsNewRelease? {
        releases.first(where: { $0.version == selectedVersion }) ?? releases.first
    }

    override func loadView() {
        rootView.frame = NSRect(origin: .zero, size: Self.preferredSize)
        rootView.onAppearanceChanged = { [weak self] in
            self?.applyTheme()
        }
        view = rootView
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupHeader()
        setupScrollBody()
        setupFooter()
        layoutRoot()
        rebuildVersionSwitcher()
        renderSelectedRelease()
        applyTheme()
    }

    func update(releases: [WhatsNewRelease], selectVersion: String?) {
        self.releases = releases
        if let selectVersion, releases.contains(where: { $0.version == selectVersion }) {
            selectedVersion = selectVersion
        } else if !releases.contains(where: { $0.version == selectedVersion }) {
            selectedVersion = releases.first?.version ?? selectedVersion
        }
        showTechnicalNotes = false
        guard isViewLoaded else { return }
        rebuildVersionSwitcher()
        renderSelectedRelease()
        applyTheme()
    }

    func selectRelease(version: String) {
        guard releases.contains(where: { $0.version == version }), version != selectedVersion else { return }
        selectedVersion = version
        showTechnicalNotes = false
        guard isViewLoaded else { return }
        renderSelectedRelease()
        applyTheme()
        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    // MARK: - Setup

    private func setupHeader() {
        headerContainer.translatesAutoresizingMaskIntoConstraints = false

        iconView.image = NSApp.applicationIconImage
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.wantsLayer = true
        iconView.layer?.shadowColor = NSColor.black.withAlphaComponent(0.24).cgColor
        iconView.layer?.shadowOpacity = 1
        iconView.layer?.shadowRadius = 8
        iconView.layer?.shadowOffset = CGSize(width: 0, height: -2)
        iconView.size(equalTo: CGSize(width: 52, height: 52))

        titleLabel.font = .systemFont(ofSize: 19, weight: .bold)
        titleLabel.setAccessibilityIdentifier("whatsNew.title")

        versionPill.setAccessibilityIdentifier("whatsNew.versionBadge")

        headlineLabel.font = .systemFont(ofSize: 13.5, weight: .semibold)
        headlineLabel.lineBreakMode = .byWordWrapping
        headlineLabel.maximumNumberOfLines = 2
        headlineLabel.setAccessibilityIdentifier("whatsNew.headline")

        subtitleLabel.font = .systemFont(ofSize: 12, weight: .regular)
        subtitleLabel.maximumNumberOfLines = 3
        subtitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        subtitleLabel.setAccessibilityIdentifier("whatsNew.subtitle")

        let titleRow = NSStackView(views: [titleLabel, versionPill, .spacer])
            .with(alignment: .centerY)
            .with(spacing: 8)

        let textColumn = NSStackView(views: [titleRow, headlineLabel, subtitleLabel])
            .with(orientation: .vertical)
            .with(alignment: .leading)
            .with(spacing: 4)
        titleRow.width(equalTo: textColumn)
        headlineLabel.width(equalTo: textColumn)
        subtitleLabel.width(equalTo: textColumn)

        let heroRow = NSStackView(views: [iconView, textColumn])
            .with(alignment: .top)
            .with(spacing: 14)

        versionSwitcherStack.alignment = .centerY
        versionSwitcherStack.spacing = 6

        let headerStack = NSStackView(views: [heroRow, versionSwitcherStack])
            .with(orientation: .vertical)
            .with(alignment: .leading)
            .with(spacing: 12)
        heroRow.width(equalTo: headerStack)

        headerContainer.addSubview(headerStack)
        headerStack.edges(equalTo: headerContainer, margins: NSEdgeInsets(top: 30, left: 24, bottom: 16, right: 24))
    }

    private func setupScrollBody() {
        topDivider.wantsLayer = true
        topDivider.height(equalTo: 1)

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        documentView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = documentView

        contentStack.alignment = .leading
        contentStack.distribution = .fill
        contentStack.spacing = 10
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(contentStack)

        NSLayoutConstraint.activate([
            documentView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            documentView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            documentView.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            documentView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),

            contentStack.topAnchor.constraint(equalTo: documentView.topAnchor, constant: 16),
            contentStack.leadingAnchor.constraint(equalTo: documentView.leadingAnchor, constant: 24),
            contentStack.trailingAnchor.constraint(equalTo: documentView.trailingAnchor, constant: -24),
            contentStack.bottomAnchor.constraint(equalTo: documentView.bottomAnchor, constant: -18)
        ])
    }

    private func setupFooter() {
        bottomDivider.wantsLayer = true
        bottomDivider.height(equalTo: 1)

        footerContainer.translatesAutoresizingMaskIntoConstraints = false

        githubButton.isBordered = false
        githubButton.title = Strings.WhatsNew.viewOnGitHub
        githubButton.font = .systemFont(ofSize: 12, weight: .medium)
        githubButton.target = self
        githubButton.action = #selector(handleOpenGitHub)
        githubButton.setAccessibilityIdentifier("whatsNew.githubButton")

        continueButton.isBordered = false
        continueButton.wantsLayer = true
        continueButton.layer?.cornerRadius = 9
        continueButton.layer?.cornerCurve = .continuous
        continueButton.title = Strings.WhatsNew.continueButton
        continueButton.font = .systemFont(ofSize: 13, weight: .semibold)
        continueButton.keyEquivalent = "\r"
        continueButton.target = self
        continueButton.action = #selector(handleContinue)
        continueButton.size(equalTo: CGSize(width: 112, height: 32))
        continueButton.setAccessibilityIdentifier("whatsNew.continueButton")

        let row = NSStackView(views: [githubButton, .spacer, continueButton])
            .with(alignment: .centerY)
            .with(spacing: 12)
        footerContainer.addSubview(row)
        row.edges(equalTo: footerContainer, margins: NSEdgeInsets(top: 14, left: 24, bottom: 16, right: 24))
    }

    private func layoutRoot() {
        for subview in [headerContainer, topDivider, scrollView, bottomDivider, footerContainer] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            rootView.addSubview(subview)
        }

        NSLayoutConstraint.activate([
            headerContainer.topAnchor.constraint(equalTo: rootView.topAnchor),
            headerContainer.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            headerContainer.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),

            topDivider.topAnchor.constraint(equalTo: headerContainer.bottomAnchor),
            topDivider.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            topDivider.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: topDivider.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomDivider.topAnchor),

            bottomDivider.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            bottomDivider.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            bottomDivider.bottomAnchor.constraint(equalTo: footerContainer.topAnchor),

            footerContainer.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            footerContainer.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            footerContainer.bottomAnchor.constraint(equalTo: rootView.bottomAnchor)
        ])
    }

    // MARK: - Rendering

    private func rebuildVersionSwitcher() {
        versionSwitcherStack.arrangedSubviews.forEach {
            versionSwitcherStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        versionButtons.removeAll()

        guard releases.count > 1 else {
            versionSwitcherStack.isHidden = true
            return
        }

        versionSwitcherStack.isHidden = false
        let prefixLabel = NSTextField(labelWithString: Strings.WhatsNew.versionHistoryLabel)
        prefixLabel.font = .systemFont(ofSize: 11, weight: .medium)
        prefixLabel.textColor = .secondaryLabelColor
        versionSwitcherStack.addArrangedSubview(prefixLabel)

        for release in releases {
            let btn = WhatsNewVersionButton(title: release.displayVersion)
            btn.setAccessibilityIdentifier("whatsNew.version.\(release.version)")
            btn.onTap = { [weak self] in
                self?.selectRelease(version: release.version)
            }
            versionSwitcherStack.addArrangedSubview(btn)
            versionButtons[release.version] = btn
        }
    }

    private func renderSelectedRelease() {
        guard let release = currentRelease else { return }

        versionPill.text = release.displayVersion
        headlineLabel.stringValue = release.headline
        subtitleLabel.stringValue = release.subtitle

        contentStack.arrangedSubviews.forEach {
            contentStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        featureCardViews.removeAll()
        notesToggleButton = nil
        markdownCardView = nil

        for feature in release.features {
            let card = WhatsNewFeatureCardView(feature: feature)
            card.onAction = { [weak self] action in
                self?.onAction?(action)
            }
            contentStack.addArrangedSubview(card)
            card.width(equalTo: contentStack)
            featureCardViews.append(card)
        }

        if let markdown = release.releaseNotesMarkdown, !markdown.isEmpty {
            if release.features.isEmpty {
                let notesCard = WhatsNewMarkdownCardView(markdown: markdown)
                contentStack.addArrangedSubview(notesCard)
                notesCard.width(equalTo: contentStack)
                markdownCardView = notesCard
            } else {
                let toggle = CursorButton(cursor: .pointingHand)
                toggle.isBordered = false
                toggle.font = .systemFont(ofSize: 11.5, weight: .medium)
                toggle.target = self
                toggle.action = #selector(handleToggleTechnicalNotes)
                toggle.setAccessibilityIdentifier("whatsNew.toggleTechnicalNotes")
                contentStack.addArrangedSubview(toggle)
                notesToggleButton = toggle

                let notesCard = WhatsNewMarkdownCardView(markdown: markdown)
                notesCard.isHidden = !showTechnicalNotes
                contentStack.addArrangedSubview(notesCard)
                notesCard.width(equalTo: contentStack)
                markdownCardView = notesCard
                updateTechnicalNotesToggleTitle()
            }
        } else if release.features.isEmpty {
            let fallbackCard = WhatsNewFeatureCardView(
                feature: WhatsNewFeature(
                    id: "\(release.version).fallback",
                    symbolName: "doc.text.magnifyingglass",
                    accentHex: "#3eb8a0",
                    title: Strings.WhatsNew.fallbackCardTitle(release.displayVersion),
                    summary: Strings.WhatsNew.fallbackCardSummary,
                    action: .openReleaseURL(release.releaseURL),
                    actionTitle: Strings.WhatsNew.viewOnGitHub
                )
            )
            fallbackCard.onAction = { [weak self] action in
                self?.onAction?(action)
            }
            contentStack.addArrangedSubview(fallbackCard)
            fallbackCard.width(equalTo: contentStack)
            featureCardViews.append(fallbackCard)
        }
    }

    private func updateTechnicalNotesToggleTitle() {
        guard let toggle = notesToggleButton else { return }
        let chevron = showTechnicalNotes ? "▾" : "▸"
        let base = showTechnicalNotes
            ? Strings.WhatsNew.hideFullNotes
            : Strings.WhatsNew.showFullNotes
        toggle.title = "\(chevron) \(base)"
    }

    func applyTheme() {
        let isDark = MarginTheme.isDark(view.effectiveAppearance)

        titleLabel.textColor = MarginTheme.primaryText(isDark: isDark)
        headlineLabel.textColor = MarginTheme.primaryText(isDark: isDark)
        subtitleLabel.textColor = MarginTheme.secondaryText(isDark: isDark)
        versionPill.applyTheme(isDark: isDark)

        topDivider.layer?.backgroundColor = MarginTheme.hairlineColor(isDark: isDark).cgColor
        bottomDivider.layer?.backgroundColor = MarginTheme.hairlineColor(isDark: isDark).cgColor

        for (version, button) in versionButtons {
            button.applyTheme(isDark: isDark, isSelected: version == selectedVersion)
        }

        featureCardViews.forEach { $0.applyTheme(isDark: isDark) }
        markdownCardView?.applyTheme(isDark: isDark)

        if let toggle = notesToggleButton {
            toggle.attributedTitle = NSAttributedString(
                string: toggle.title,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 11.5, weight: .medium),
                    .foregroundColor: MarginTheme.secondaryText(isDark: isDark)
                ]
            )
        }

        githubButton.attributedTitle = NSAttributedString(
            string: Strings.WhatsNew.viewOnGitHub,
            attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                .foregroundColor: MarginTheme.secondaryText(isDark: isDark)
            ]
        )

        continueButton.layer?.backgroundColor = MarginTheme.pomodoroGreen.cgColor
        continueButton.attributedTitle = NSAttributedString(
            string: Strings.WhatsNew.continueButton,
            attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
                .foregroundColor: NSColor(white: 0.08, alpha: 0.92)
            ]
        )
    }

    // MARK: - Actions

    @objc private func handleToggleTechnicalNotes() {
        showTechnicalNotes.toggle()
        markdownCardView?.isHidden = !showTechnicalNotes
        updateTechnicalNotesToggleTitle()
        applyTheme()
    }

    @objc private func handleOpenGitHub() {
        guard let url = currentRelease?.releaseURL else { return }
        onAction?(.openReleaseURL(url))
    }

    @objc private func handleContinue() {
        onContinue?()
    }
}

// MARK: - Subviews

private final class WhatsNewFlippedView: NSView {
    override var isFlipped: Bool { true }
}

private final class WhatsNewBadgeView: NSView {
    private let label = NSTextField(labelWithString: "")

    var text: String {
        get { label.stringValue }
        set { label.stringValue = newValue }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1

        label.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        label.alignment = .center
        label.setContentHuggingPriority(.required, for: .horizontal)
        addSubview(label)
        label.edges(equalTo: self, margins: NSEdgeInsets(top: 2.5, left: 8, bottom: 2.5, right: 8))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func applyTheme(isDark: Bool) {
        let accent = MarginTheme.pomodoroGreen
        label.textColor = MarginTheme.readableAccent(accent, isDark: isDark)
        layer?.backgroundColor = accent.withAlphaComponent(isDark ? 0.18 : 0.14).cgColor
        layer?.borderColor = accent.withAlphaComponent(isDark ? 0.36 : 0.28).cgColor
    }
}

private final class WhatsNewVersionButton: CursorButton {
    var onTap: (() -> Void)?

    init(title: String) {
        super.init(cursor: .pointingHand)
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1
        self.title = title
        font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        target = self
        action = #selector(handleTap)
        height(equalTo: 22)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        return NSSize(width: base.width + 14, height: 22)
    }

    func applyTheme(isDark: Bool, isSelected: Bool) {
        layer?.backgroundColor = isSelected
            ? MarginTheme.activeSegmentBackground(isDark: isDark).cgColor
            : MarginTheme.nestedOverlay(isDark: isDark, alpha: 0.04).cgColor
        layer?.borderColor = MarginTheme.hairlineColor(isDark: isDark, elevated: isSelected).cgColor
        attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: isSelected ? .semibold : .medium),
                .foregroundColor: isSelected
                    ? MarginTheme.primaryText(isDark: isDark)
                    : MarginTheme.secondaryText(isDark: isDark)
            ]
        )
    }

    @objc private func handleTap() { onTap?() }
}

private final class WhatsNewFeatureCardView: NSView {
    var onAction: ((WhatsNewAction) -> Void)?

    private let feature: WhatsNewFeature
    private let iconBadge = NSView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let summaryLabel = NSTextField(wrappingLabelWithString: "")
    private let actionButton: CursorButton?
    private var isHovered = false
    private var hoverTrackingArea: NSTrackingArea?

    init(feature: WhatsNewFeature) {
        self.feature = feature
        if let actionTitle = feature.actionTitle, feature.action != nil {
            let btn = CursorButton(cursor: .pointingHand)
            btn.isBordered = false
            btn.wantsLayer = true
            btn.layer?.cornerRadius = 7
            btn.layer?.cornerCurve = .continuous
            btn.layer?.borderWidth = 1
            btn.title = actionTitle
            btn.setContentHuggingPriority(.required, for: .horizontal)
            btn.setContentCompressionResistancePriority(.required, for: .horizontal)
            btn.setAccessibilityIdentifier("whatsNew.action.\(feature.id)")
            self.actionButton = btn
        } else {
            self.actionButton = nil
        }

        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 13
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1

        iconBadge.wantsLayer = true
        iconBadge.layer?.cornerRadius = 10
        iconBadge.layer?.cornerCurve = .continuous
        iconBadge.layer?.borderWidth = 1
        iconBadge.size(equalTo: CGSize(width: 40, height: 40))

        iconView.image = NSImage(systemSymbolName: feature.symbolName, accessibilityDescription: feature.title)?
            .withSymbolConfiguration(.init(pointSize: 17, weight: .medium))
        iconView.imageScaling = .scaleProportionallyDown
        iconBadge.addSubview(iconView)
        iconView.center(in: iconBadge)
        iconView.size(equalTo: CGSize(width: 22, height: 22))

        titleLabel.stringValue = feature.title
        titleLabel.font = .systemFont(ofSize: 13.5, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail

        summaryLabel.stringValue = feature.summary
        summaryLabel.font = .systemFont(ofSize: 12, weight: .regular)
        summaryLabel.maximumNumberOfLines = 0
        summaryLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let textColumn = NSStackView(views: [titleLabel, summaryLabel])
            .with(orientation: .vertical)
            .with(alignment: .leading)
            .with(spacing: 3)
        titleLabel.width(equalTo: textColumn)
        summaryLabel.width(equalTo: textColumn)

        var rowViews: [NSView] = [iconBadge, textColumn]
        if let actionButton {
            actionButton.target = self
            actionButton.action = #selector(handleAction)
            actionButton.height(equalTo: 26)
            rowViews.append(actionButton)
        }

        let row = NSStackView(views: rowViews)
            .with(alignment: .centerY)
            .with(spacing: 12)
        addSubview(row)
        row.edges(equalTo: self, margins: NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14))
        setAccessibilityIdentifier("whatsNew.card.\(feature.id)")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = hoverTrackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        applyTheme(isDark: MarginTheme.isDark(effectiveAppearance))
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        applyTheme(isDark: MarginTheme.isDark(effectiveAppearance))
    }

    func applyTheme(isDark: Bool) {
        let accent = MarginTheme.color(fromHex: feature.accentHex) ?? MarginTheme.pomodoroGreen
        let bgAlpha: CGFloat = isHovered ? (isDark ? 0.085 : 0.065) : (isDark ? 0.05 : 0.04)

        layer?.backgroundColor = MarginTheme.nestedOverlay(isDark: isDark, alpha: bgAlpha).cgColor
        layer?.borderColor = MarginTheme.hairlineColor(isDark: isDark, elevated: isHovered).cgColor

        iconBadge.layer?.backgroundColor = accent.withAlphaComponent(isDark ? 0.16 : 0.13).cgColor
        iconBadge.layer?.borderColor = accent.withAlphaComponent(isDark ? 0.30 : 0.24).cgColor
        iconView.contentTintColor = MarginTheme.readableAccent(accent, isDark: isDark)

        titleLabel.textColor = MarginTheme.primaryText(isDark: isDark)
        summaryLabel.textColor = MarginTheme.secondaryText(isDark: isDark)

        if let actionButton {
            actionButton.layer?.backgroundColor = MarginTheme.nestedOverlay(isDark: isDark, alpha: isHovered ? 0.11 : 0.07).cgColor
            actionButton.layer?.borderColor = MarginTheme.hairlineColor(isDark: isDark, elevated: isHovered).cgColor
            let paddedTitle = "  \(feature.actionTitle ?? "")  "
            actionButton.attributedTitle = NSAttributedString(
                string: paddedTitle,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 11.5, weight: .medium),
                    .foregroundColor: MarginTheme.primaryText(isDark: isDark)
                ]
            )
        }
    }

    @objc private func handleAction() {
        guard let action = feature.action else { return }
        onAction?(action)
    }
}

private final class WhatsNewMarkdownCardView: NSView {
    private let markdown: String
    private let textLabel = NSTextField(wrappingLabelWithString: "")

    init(markdown: String) {
        self.markdown = markdown
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1

        textLabel.isSelectable = true
        textLabel.maximumNumberOfLines = 0
        textLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textLabel.setAccessibilityIdentifier("whatsNew.markdownNotes")

        addSubview(textLabel)
        textLabel.edges(equalTo: self, margins: NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func applyTheme(isDark: Bool) {
        layer?.backgroundColor = MarginTheme.nestedOverlay(isDark: isDark, alpha: isDark ? 0.045 : 0.035).cgColor
        layer?.borderColor = MarginTheme.hairlineColor(isDark: isDark).cgColor
        textLabel.attributedStringValue = UpdateReleaseNotesFormatter.attributedString(from: markdown, isDark: isDark)
    }
}
