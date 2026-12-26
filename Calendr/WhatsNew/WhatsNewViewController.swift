//
//  WhatsNewViewController.swift
//  Calendr
//
//  Native AppKit What's New view following Apple's macOS HIG editorial style:
//  borderless feature rows with crisp bare SF Symbols, full-width typography,
//  subtle inline action links on the title baseline, version history switcher,
//  and native Markdown release notes via `UpdateReleaseNotesFormatter` (zero WebView).
//  Public macOS APIs only.
//

import AppKit

final class WhatsNewViewController: NSViewController {

    static let preferredSize = NSSize(width: 520, height: 590)

    var onAction: ((WhatsNewAction) -> Void)?
    var onContinue: (() -> Void)?

    private var releases: [WhatsNewRelease]
    private(set) var selectedVersion: String
    private var showTechnicalNotes = false

    // Header
    private let rootView = AppearanceObservingView()
    private let headerContainer = NSView()
    private let iconView = NSImageView()
    private let versionLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(wrappingLabelWithString: "")
    private let versionSwitcherStack = NSStackView(.horizontal)
    private var versionButtons: [String: WhatsNewVersionTabButton] = [:]

    // Scrollable editorial body
    private let scrollView = NSScrollView()
    private let documentView = WhatsNewFlippedView()
    private let contentStack = NSStackView(.vertical)

    // Footer
    private let bottomDivider = NSView()
    private let footerContainer = NSView()
    private let githubButton = CursorButton(cursor: .pointingHand)
    private let continueButton = CursorButton(cursor: .pointingHand)

    private var featureRowViews: [WhatsNewFeatureRowView] = []
    private var rowDividers: [NSView] = []
    private var notesToggleButton: CursorButton?
    private var markdownNotesView: WhatsNewMarkdownNotesView?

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
        iconView.size(equalTo: CGSize(width: 56, height: 56))

        versionLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        versionLabel.alignment = .center
        versionLabel.lineBreakMode = .byWordWrapping
        versionLabel.maximumNumberOfLines = 2
        versionLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        versionLabel.setAccessibilityIdentifier("whatsNew.versionBadge")

        subtitleLabel.font = .systemFont(ofSize: 12.5, weight: .regular)
        subtitleLabel.alignment = .center
        subtitleLabel.maximumNumberOfLines = 2
        subtitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        subtitleLabel.setAccessibilityIdentifier("whatsNew.subtitle")

        versionSwitcherStack.alignment = .centerY
        versionSwitcherStack.spacing = 12

        let headerStack = NSStackView(views: [iconView, versionLabel, subtitleLabel, versionSwitcherStack])
            .with(orientation: .vertical)
            .with(alignment: .centerX)
            .with(spacing: 6)
        headerStack.setCustomSpacing(12, after: iconView)
        headerStack.setCustomSpacing(6, after: versionLabel)
        headerStack.setCustomSpacing(12, after: subtitleLabel)

        versionLabel.width(equalTo: headerStack, constant: -12)
        subtitleLabel.width(equalTo: headerStack, constant: -24)

        headerContainer.addSubview(headerStack)
        headerStack.edges(equalTo: headerContainer, margins: NSEdgeInsets(top: 28, left: 32, bottom: 14, right: 32))
    }

    private func setupScrollBody() {
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        documentView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = documentView

        contentStack.alignment = .leading
        contentStack.distribution = .fill
        contentStack.spacing = 0
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(contentStack)

        NSLayoutConstraint.activate([
            documentView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            documentView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            documentView.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            documentView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),

            contentStack.topAnchor.constraint(equalTo: documentView.topAnchor, constant: 6),
            contentStack.leadingAnchor.constraint(equalTo: documentView.leadingAnchor, constant: 34),
            contentStack.trailingAnchor.constraint(equalTo: documentView.trailingAnchor, constant: -34),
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
        continueButton.layer?.cornerRadius = 8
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
        row.edges(equalTo: footerContainer, margins: NSEdgeInsets(top: 14, left: 32, bottom: 16, right: 32))
    }

    private func layoutRoot() {
        for subview in [headerContainer, scrollView, bottomDivider, footerContainer] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            rootView.addSubview(subview)
        }

        NSLayoutConstraint.activate([
            headerContainer.topAnchor.constraint(equalTo: rootView.topAnchor),
            headerContainer.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            headerContainer.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: headerContainer.bottomAnchor),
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
        for release in releases {
            let btn = WhatsNewVersionTabButton(title: release.displayVersion)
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

        versionLabel.stringValue = "\(release.displayVersion) · \(release.headline)"
        subtitleLabel.stringValue = release.subtitle

        contentStack.arrangedSubviews.forEach {
            contentStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        featureRowViews.removeAll()
        rowDividers.removeAll()
        notesToggleButton = nil
        markdownNotesView = nil

        for (index, feature) in release.features.enumerated() {
            let row = WhatsNewFeatureRowView(feature: feature)
            row.onAction = { [weak self] action in
                self?.onAction?(action)
            }
            contentStack.addArrangedSubview(row)
            row.width(equalTo: contentStack)
            featureRowViews.append(row)

            if index < release.features.count - 1 {
                let dividerHolder = NSView()
                let line = NSView()
                line.wantsLayer = true
                line.translatesAutoresizingMaskIntoConstraints = false
                dividerHolder.addSubview(line)
                NSLayoutConstraint.activate([
                    line.leadingAnchor.constraint(equalTo: dividerHolder.leadingAnchor, constant: 44),
                    line.trailingAnchor.constraint(equalTo: dividerHolder.trailingAnchor),
                    line.topAnchor.constraint(equalTo: dividerHolder.topAnchor),
                    line.bottomAnchor.constraint(equalTo: dividerHolder.bottomAnchor),
                    line.heightAnchor.constraint(equalToConstant: 1)
                ])
                contentStack.addArrangedSubview(dividerHolder)
                dividerHolder.width(equalTo: contentStack)
                rowDividers.append(line)
            }
        }

        if let markdown = release.releaseNotesMarkdown, !markdown.isEmpty {
            if release.features.isEmpty {
                let notesView = WhatsNewMarkdownNotesView(markdown: markdown)
                contentStack.addArrangedSubview(notesView)
                notesView.width(equalTo: contentStack)
                markdownNotesView = notesView
            } else {
                let spacer = NSView()
                spacer.height(equalTo: 12)
                contentStack.addArrangedSubview(spacer)

                let toggle = CursorButton(cursor: .pointingHand)
                toggle.isBordered = false
                toggle.font = .systemFont(ofSize: 11.5, weight: .medium)
                toggle.target = self
                toggle.action = #selector(handleToggleTechnicalNotes)
                toggle.setAccessibilityIdentifier("whatsNew.toggleTechnicalNotes")
                contentStack.addArrangedSubview(toggle)
                notesToggleButton = toggle

                let notesView = WhatsNewMarkdownNotesView(markdown: markdown)
                notesView.isHidden = !showTechnicalNotes
                contentStack.addArrangedSubview(notesView)
                notesView.width(equalTo: contentStack)
                markdownNotesView = notesView
                updateTechnicalNotesToggleTitle()
            }
        } else if release.features.isEmpty {
            let fallbackRow = WhatsNewFeatureRowView(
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
            fallbackRow.onAction = { [weak self] action in
                self?.onAction?(action)
            }
            contentStack.addArrangedSubview(fallbackRow)
            fallbackRow.width(equalTo: contentStack)
            featureRowViews.append(fallbackRow)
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

        if let release = currentRelease {
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            let headline = NSMutableAttributedString(
                string: release.displayVersion,
                attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 15, weight: .semibold),
                    .foregroundColor: MarginTheme.readableAccent(MarginTheme.pomodoroGreen, isDark: isDark),
                    .paragraphStyle: paragraph
                ]
            )
            headline.append(NSAttributedString(
                string: " · ",
                attributes: [
                    .font: NSFont.systemFont(ofSize: 15, weight: .medium),
                    .foregroundColor: MarginTheme.secondaryText(isDark: isDark),
                    .paragraphStyle: paragraph
                ]
            ))
            headline.append(NSAttributedString(
                string: release.headline,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 15, weight: .semibold),
                    .foregroundColor: MarginTheme.primaryText(isDark: isDark),
                    .paragraphStyle: paragraph
                ]
            ))
            versionLabel.attributedStringValue = headline
        } else {
            versionLabel.textColor = MarginTheme.primaryText(isDark: isDark)
        }
        subtitleLabel.textColor = MarginTheme.secondaryText(isDark: isDark)

        bottomDivider.layer?.backgroundColor = MarginTheme.hairlineColor(isDark: isDark).cgColor
        let rowDividerColor = MarginTheme.hairlineColor(isDark: isDark).withAlphaComponent(isDark ? 0.08 : 0.07).cgColor
        rowDividers.forEach { $0.layer?.backgroundColor = rowDividerColor }

        for (version, button) in versionButtons {
            button.applyTheme(isDark: isDark, isSelected: version == selectedVersion)
        }

        featureRowViews.forEach { $0.applyTheme(isDark: isDark) }
        markdownNotesView?.applyTheme(isDark: isDark)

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
        markdownNotesView?.isHidden = !showTechnicalNotes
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

/// Clean underline-style version selector (no boxed pill chrome).
private final class WhatsNewVersionTabButton: CursorButton {
    var onTap: (() -> Void)?
    private let underline = NSView()

    init(title: String) {
        super.init(cursor: .pointingHand)
        isBordered = false
        self.title = title
        font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        target = self
        action = #selector(handleTap)

        underline.wantsLayer = true
        underline.layer?.cornerRadius = 1
        underline.translatesAutoresizingMaskIntoConstraints = false
        addSubview(underline)
        NSLayoutConstraint.activate([
            underline.leadingAnchor.constraint(equalTo: leadingAnchor),
            underline.trailingAnchor.constraint(equalTo: trailingAnchor),
            underline.bottomAnchor.constraint(equalTo: bottomAnchor),
            underline.heightAnchor.constraint(equalToConstant: 2)
        ])
        height(equalTo: 22)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func applyTheme(isDark: Bool, isSelected: Bool) {
        underline.isHidden = !isSelected
        underline.layer?.backgroundColor = MarginTheme.pomodoroGreen.cgColor
        attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: isSelected ? .semibold : .regular),
                .foregroundColor: isSelected
                    ? MarginTheme.primaryText(isDark: isDark)
                    : MarginTheme.secondaryText(isDark: isDark)
            ]
        )
    }

    @objc private func handleTap() { onTap?() }
}

/// Borderless Apple HIG What's New row:
/// bare tinted SF Symbol on the left + full-width title/description on the right +
/// sleek inline action link aligned with the title baseline.
private final class WhatsNewFeatureRowView: NSView {
    var onAction: ((WhatsNewAction) -> Void)?

    private let feature: WhatsNewFeature
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let summaryLabel = NSTextField(wrappingLabelWithString: "")
    private let actionButton: CursorButton?
    private var isActionHovered = false
    private var actionTrackingArea: NSTrackingArea?

    init(feature: WhatsNewFeature) {
        self.feature = feature
        if let actionTitle = feature.actionTitle, feature.action != nil {
            let btn = CursorButton(cursor: .pointingHand)
            btn.isBordered = false
            btn.title = "\(actionTitle) ›"
            btn.setContentHuggingPriority(.required, for: .horizontal)
            btn.setContentCompressionResistancePriority(.required, for: .horizontal)
            btn.setAccessibilityIdentifier("whatsNew.action.\(feature.id)")
            self.actionButton = btn
        } else {
            self.actionButton = nil
        }

        super.init(frame: .zero)

        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 24, weight: .regular)
        iconView.image = NSImage(systemSymbolName: feature.symbolName, accessibilityDescription: feature.title)?
            .withSymbolConfiguration(symbolConfig)
        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.stringValue = feature.title
        titleLabel.font = .systemFont(ofSize: 13.5, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        summaryLabel.maximumNumberOfLines = 0
        summaryLabel.translatesAutoresizingMaskIntoConstraints = false
        summaryLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        addSubview(iconView)
        addSubview(titleLabel)
        addSubview(summaryLabel)

        var constraints: [NSLayoutConstraint] = [
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor),
            iconView.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            iconView.widthAnchor.constraint(equalToConstant: 30),
            iconView.heightAnchor.constraint(equalToConstant: 30),

            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 14),
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 13),

            summaryLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            summaryLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            summaryLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4),
            summaryLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14)
        ]

        if let actionButton {
            actionButton.target = self
            actionButton.action = #selector(handleAction)
            actionButton.translatesAutoresizingMaskIntoConstraints = false
            addSubview(actionButton)
            constraints += [
                actionButton.trailingAnchor.constraint(equalTo: trailingAnchor),
                actionButton.firstBaselineAnchor.constraint(equalTo: titleLabel.firstBaselineAnchor),
                titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: actionButton.leadingAnchor, constant: -10)
            ]
        } else {
            constraints.append(titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor))
        }

        NSLayoutConstraint.activate(constraints)
        setAccessibilityIdentifier("whatsNew.row.\(feature.id)")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = actionTrackingArea {
            removeTrackingArea(existing)
            actionTrackingArea = nil
        }
        guard let actionButton else { return }
        let rect = convert(actionButton.bounds, from: actionButton).insetBy(dx: -4, dy: -4)
        let area = NSTrackingArea(
            rect: rect,
            options: [.mouseEnteredAndExited, .activeInKeyWindow],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        actionTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isActionHovered = true
        applyTheme(isDark: MarginTheme.isDark(effectiveAppearance))
    }

    override func mouseExited(with event: NSEvent) {
        isActionHovered = false
        applyTheme(isDark: MarginTheme.isDark(effectiveAppearance))
    }

    func applyTheme(isDark: Bool) {
        let accent = MarginTheme.color(fromHex: feature.accentHex) ?? MarginTheme.pomodoroGreen
        let readableAccent = MarginTheme.readableAccent(accent, isDark: isDark)

        iconView.contentTintColor = readableAccent
        titleLabel.textColor = MarginTheme.primaryText(isDark: isDark)

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 2.5
        summaryLabel.attributedStringValue = NSAttributedString(
            string: feature.summary,
            attributes: [
                .font: NSFont.systemFont(ofSize: 12.2, weight: .regular),
                .foregroundColor: MarginTheme.secondaryText(isDark: isDark),
                .paragraphStyle: paragraph
            ]
        )

        if let actionButton, let actionTitle = feature.actionTitle {
            let linkColor = isActionHovered ? MarginTheme.primaryText(isDark: isDark) : readableAccent
            actionButton.attributedTitle = NSAttributedString(
                string: "\(actionTitle) ›",
                attributes: [
                    .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                    .foregroundColor: linkColor
                ]
            )
        }
    }

    @objc private func handleAction() {
        guard let action = feature.action else { return }
        onAction?(action)
    }
}

private final class WhatsNewMarkdownNotesView: NSView {
    private let markdown: String
    private let textLabel = NSTextField(wrappingLabelWithString: "")

    init(markdown: String) {
        self.markdown = markdown
        super.init(frame: .zero)

        textLabel.isSelectable = true
        textLabel.maximumNumberOfLines = 0
        textLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textLabel.setAccessibilityIdentifier("whatsNew.markdownNotes")

        addSubview(textLabel)
        textLabel.edges(equalTo: self, margins: NSEdgeInsets(top: 10, left: 0, bottom: 6, right: 0))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func applyTheme(isDark: Bool) {
        textLabel.attributedStringValue = UpdateReleaseNotesFormatter.attributedString(from: markdown, isDark: isDark)
    }
}
