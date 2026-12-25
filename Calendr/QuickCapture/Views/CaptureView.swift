//
//  CaptureView.swift
//  Calendr
//
//  Created for Margin Quick Capture (Phase 4).
//  Public macOS APIs only.
//

import AppKit

/// Self-contained parsed preview metadata for `CaptureView` live chips.
struct CapturePreviewMetadata: Equatable {
    let scheduleLabel: String?
    let listQuery: String?
    let urls: [URL]
    let tags: [String]

    init(scheduleLabel: String? = nil, listQuery: String? = nil, urls: [URL], tags: [String]) {
        self.scheduleLabel = scheduleLabel
        self.listQuery = listQuery
        self.urls = urls
        self.tags = tags
    }

    var isEmpty: Bool {
        scheduleLabel == nil && listQuery == nil && urls.isEmpty && tags.isEmpty
    }

    static let empty = CapturePreviewMetadata(scheduleLabel: nil, listQuery: nil, urls: [], tags: [])
}

/// Compact AppKit Quick Capture input view (`width ~ 420pt`) with dark/light adaptive
/// glass styling, live URL & `#tag` preview chips, and non-activating keyboard focus support.
final class CaptureView: EdgeDockFlippedView, NSTextFieldDelegate {

    static let defaultWidth: CGFloat = 420

    var onSubmit: ((String) -> Void)?
    var onEscape: (() -> Void)?
    var onFocusRequest: ((NSResponder) -> Void)?
    var onPreferredHeightChange: ((CGFloat) -> Void)?

    var textInputResponder: NSResponder? { inputField }

    private let rootStack = NSStackView(.vertical)
    private let headerRow = NSStackView(.horizontal)
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: Strings.Inbox.quickCapture)
    private let inputField = EdgeDockBubbleTextField()
    private let chipsScrollView = NSScrollView()
    private let chipsStack = NSStackView(.horizontal)
    private let separator = EdgeDockBubbleUI.makeSeparator()
    private let hintsLabel = NSTextField(labelWithString: Strings.Inbox.captureHint)
    private let saveButton = EdgeDockBubbleUI.makePillButton(title: Strings.Editor.save, fontSize: 11.5, weight: .semibold)

    private static let scheduleChipIcon: NSImage? = NSImage(
        systemSymbolName: "calendar.badge.clock",
        accessibilityDescription: nil
    )?.withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))

    private static let listChipIcon: NSImage? = NSImage(
        systemSymbolName: "folder",
        accessibilityDescription: nil
    )?.withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))

    private static let linkChipIcon: NSImage? = NSImage(
        systemSymbolName: "link",
        accessibilityDescription: nil
    )?.withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))

    private static let tagChipIcon: NSImage? = NSImage(
        systemSymbolName: "number",
        accessibilityDescription: nil
    )?.withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))

    private var currentMetadata: CapturePreviewMetadata = .empty
    private var lastReportedHeight: CGFloat = 0
    private var isSaveErrorVisible = false
    private var pendingChipWorkItem: DispatchWorkItem?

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

    func preferredContentHeight(maxHeight: CGFloat = 320) -> CGFloat {
        EdgeDockBubbleUI.preferredContentHeight(for: self, maxHeight: maxHeight)
    }

    func resetInput() {
        pendingChipWorkItem?.cancel()
        pendingChipWorkItem = nil
        inputField.stringValue = ""
        setSaveErrorVisible(false)
        updatePreviewChips(for: "")
        updateSaveButtonState()
    }

    func showSaveError() {
        setSaveErrorVisible(true)
    }

    // MARK: - NSTextFieldDelegate

    func controlTextDidChange(_ obj: Notification) {
        if isSaveErrorVisible {
            setSaveErrorVisible(false)
        }
        updateSaveButtonState()

        // Skip expensive link/tag parsing while an IME composition session is active.
        if let editor = inputField.currentEditor() as? NSTextView, editor.hasMarkedText() {
            return
        }
        schedulePreviewChipUpdate(for: inputField.stringValue)
    }

    private func schedulePreviewChipUpdate(for text: String) {
        pendingChipWorkItem?.cancel()
        pendingChipWorkItem = nil
        if text.isEmpty {
            updatePreviewChips(for: "")
            return
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingChipWorkItem = nil
            self.updatePreviewChips(for: self.inputField.stringValue)
        }
        pendingChipWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(75), execute: work)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        // Committing an IME candidate must be handled by the input source first.
        guard !textView.hasMarkedText() else { return false }

        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            submitCurrentInput()
            return true
        }

        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            onEscape?()
            return true
        }

        return false
    }

    // MARK: - Setup

    private func setupView() {
        wantsLayer = true
        clipsToBounds = true
        setAccessibilityRole(.group)
        setAccessibilityLabel(Strings.Inbox.quickCapture)
        setAccessibilityIdentifier("quickCapture.view")

        _ = rootStack
            .with(alignment: .leading)
            .with(distribution: .fill)
            .with(spacing: 10)
            .with(insets: NSEdgeInsets(top: 14, left: 16, bottom: 12, right: 16))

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

        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        iconView.image = NSImage(systemSymbolName: "tray.and.arrow.down.fill", accessibilityDescription: Strings.Inbox.quickCapture)?
            .withSymbolConfiguration(symbolConfig)
        iconView.contentTintColor = .controlAccentColor
        iconView.setContentHuggingPriority(.required, for: .horizontal)

        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .labelColor

        _ = headerRow
            .with(alignment: .centerY)
            .with(spacing: 6)
        headerRow.addArrangedSubview(iconView)
        headerRow.addArrangedSubview(titleLabel)
        headerRow.addArrangedSubview(NSView())

        inputField.delegate = self
        inputField.bezelStyle = .roundedBezel
        inputField.font = .systemFont(ofSize: 13.5)
        inputField.focusRingType = .default
        inputField.drawsBackground = true
        inputField.placeholderString = Strings.Inbox.capturePlaceholder
        inputField.setAccessibilityLabel(Strings.Inbox.quickCapture)
        inputField.setAccessibilityHelp(Strings.Inbox.captureHint)
        inputField.setAccessibilityIdentifier("quickCapture.inputField")
        inputField.translatesAutoresizingMaskIntoConstraints = false
        inputField.heightAnchor.constraint(greaterThanOrEqualToConstant: 30).isActive = true
        inputField.onMouseDownFocusRequest = { [weak self] responder in
            self?.onFocusRequest?(responder)
        }

        _ = chipsStack
            .with(alignment: .centerY)
            .with(spacing: 6)
        chipsStack.translatesAutoresizingMaskIntoConstraints = false

        chipsScrollView.drawsBackground = false
        chipsScrollView.borderType = .noBorder
        chipsScrollView.hasVerticalScroller = false
        // Overflow chips scroll horizontally instead of being clipped by the panel.
        chipsScrollView.hasHorizontalScroller = true
        chipsScrollView.scrollerStyle = .overlay
        chipsScrollView.horizontalScrollElasticity = .allowed
        chipsScrollView.documentView = chipsStack
        chipsScrollView.translatesAutoresizingMaskIntoConstraints = false
        chipsScrollView.heightAnchor.constraint(equalToConstant: 24).isActive = true
        chipsScrollView.isHidden = true

        NSLayoutConstraint.activate([
            chipsStack.topAnchor.constraint(equalTo: chipsScrollView.contentView.topAnchor),
            chipsStack.bottomAnchor.constraint(equalTo: chipsScrollView.contentView.bottomAnchor),
            chipsStack.leadingAnchor.constraint(equalTo: chipsScrollView.contentView.leadingAnchor)
        ])

        hintsLabel.font = .systemFont(ofSize: 11)
        hintsLabel.textColor = .secondaryLabelColor
        hintsLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        saveButton.keyEquivalent = "\r"
        saveButton.target = self
        saveButton.action = #selector(handleSaveTapped)
        saveButton.setAccessibilityLabel(Strings.Inbox.saveCapture)
        saveButton.setAccessibilityHelp(Strings.Inbox.saveCaptureHelp)
        saveButton.setAccessibilityIdentifier("quickCapture.saveButton")
        inputField.nextKeyView = saveButton
        saveButton.nextKeyView = inputField

        let footerRow = NSStackView(views: [hintsLabel, NSView(), saveButton])
            .with(alignment: .centerY)
            .with(spacing: 8)

        rootStack.addArrangedSubview(headerRow)
        rootStack.addArrangedSubview(inputField)
        rootStack.addArrangedSubview(chipsScrollView)
        rootStack.addArrangedSubview(separator)
        rootStack.addArrangedSubview(footerRow)

        headerRow.width(equalTo: rootStack.widthAnchor, constant: -32)
        inputField.width(equalTo: rootStack.widthAnchor, constant: -32)
        chipsScrollView.width(equalTo: rootStack.widthAnchor, constant: -32)
        separator.width(equalTo: rootStack.widthAnchor, constant: -32)
        footerRow.width(equalTo: rootStack.widthAnchor, constant: -32)

        updateSaveButtonState()
        applyAppearance()
    }

    private func submitCurrentInput() {
        let trimmed = inputField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onSubmit?(trimmed)
    }

    private func setSaveErrorVisible(_ visible: Bool) {
        isSaveErrorVisible = visible
        hintsLabel.stringValue = visible ? Strings.Inbox.saveFailed : Strings.Inbox.captureHint
        hintsLabel.textColor = visible ? .systemRed : EdgeDockTheme.mutedTextColor(isDark: EdgeDockTheme.isDark(effectiveAppearance))
    }

    private func updateSaveButtonState() {
        let hasContent = !inputField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        saveButton.isEnabled = hasContent
    }

    private func updatePreviewChips(for text: String) {
        let parsed = parseCaptureMetadata(from: text)
        guard parsed != currentMetadata else { return }
        currentMetadata = parsed

        chipsStack.arrangedSubviews.forEach {
            chipsStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }

        if let scheduleLabel = parsed.scheduleLabel {
            chipsStack.addArrangedSubview(makeChipView(
                iconImage: Self.scheduleChipIcon,
                text: scheduleLabel,
                tintColor: MarginTheme.pomodoroGreen
            ))
        }

        if let listQuery = parsed.listQuery {
            chipsStack.addArrangedSubview(makeChipView(
                iconImage: Self.listChipIcon,
                text: "/\(listQuery)",
                tintColor: .systemOrange
            ))
        }

        for url in parsed.urls {
            chipsStack.addArrangedSubview(makeChipView(
                iconImage: Self.linkChipIcon,
                text: url.host ?? url.absoluteString,
                tintColor: .systemBlue
            ))
        }

        for tag in parsed.tags {
            chipsStack.addArrangedSubview(makeChipView(
                iconImage: Self.tagChipIcon,
                text: tag,
                tintColor: .systemPurple
            ))
        }

        let wasHidden = chipsScrollView.isHidden
        chipsScrollView.isHidden = parsed.isEmpty
        guard wasHidden != chipsScrollView.isHidden else { return }
        invalidateIntrinsicContentSize()

        let updatedHeight = preferredContentHeight()
        if abs(updatedHeight - lastReportedHeight) > 0.5 {
            lastReportedHeight = updatedHeight
            onPreferredHeightChange?(updatedHeight)
        }
    }

    private func makeChipView(iconImage: NSImage?, text: String, tintColor: NSColor) -> NSView {
        let pill = EdgeDockFlippedView()
        pill.wantsLayer = true
        pill.layer?.cornerRadius = 6
        pill.layer?.backgroundColor = tintColor.withAlphaComponent(0.14).cgColor

        let icon = NSImageView()
        icon.image = iconImage
        icon.contentTintColor = tintColor

        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 10.5, weight: .medium)
        label.textColor = tintColor
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let stack = NSStackView(views: [icon, label])
            .with(alignment: .centerY)
            .with(spacing: 4)
            .with(insets: NSEdgeInsets(top: 3, left: 7, bottom: 3, right: 7))

        pill.addSubview(stack)
        stack.edges(equalTo: pill)
        pill.translatesAutoresizingMaskIntoConstraints = false
        pill.widthAnchor.constraint(lessThanOrEqualToConstant: 180).isActive = true
        return pill
    }

    private func applyAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = EdgeDockTheme.isDark(effectiveAppearance)
            titleLabel.textColor = EdgeDockTheme.primaryTextColor(isDark: isDark)
            hintsLabel.textColor = isSaveErrorVisible ? .systemRed : EdgeDockTheme.mutedTextColor(isDark: isDark)
            EdgeDockBubbleUI.applySeparatorColor(separator, isDark: isDark)
            inputField.applyBubbleAppearance(isDark: isDark)
        }
    }

    // MARK: - Actions

    @objc private func handleSaveTapped() {
        submitCurrentInput()
    }
}

// MARK: - Parsing Helpers

/// Chips use exactly the same parsing (and safe-scheme filtering) as stored captures.
private func parseCaptureMetadata(from text: String) -> CapturePreviewMetadata {
    let parsed = QuickCaptureParser.parse(text)
    return CapturePreviewMetadata(
        scheduleLabel: QuickCaptureParser.scheduleSummary(for: parsed),
        listQuery: parsed.listQuery,
        urls: parsed.urls,
        tags: parsed.tags
    )
}
