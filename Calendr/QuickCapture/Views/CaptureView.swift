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
    let urls: [URL]
    let tags: [String]

    var isEmpty: Bool {
        urls.isEmpty && tags.isEmpty
    }

    static let empty = CapturePreviewMetadata(urls: [], tags: [])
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

    private var currentMetadata: CapturePreviewMetadata = .empty
    private var lastReportedHeight: CGFloat = 0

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
        setSaveErrorVisible(false)
        updatePreviewChips(for: inputField.stringValue)
        updateSaveButtonState()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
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
        chipsScrollView.hasHorizontalScroller = false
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
        hintsLabel.stringValue = visible ? Strings.Inbox.saveFailed : Strings.Inbox.captureHint
        hintsLabel.textColor = visible ? .systemRed : .secondaryLabelColor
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

        for url in parsed.urls {
            chipsStack.addArrangedSubview(makeChipView(
                symbolName: "link",
                text: url.host ?? url.absoluteString,
                tintColor: .systemBlue
            ))
        }

        for tag in parsed.tags {
            chipsStack.addArrangedSubview(makeChipView(
                symbolName: "number",
                text: tag,
                tintColor: .systemPurple
            ))
        }

        chipsScrollView.isHidden = parsed.isEmpty
        applyAppearance()
        invalidateIntrinsicContentSize()

        let updatedHeight = preferredContentHeight()
        if abs(updatedHeight - lastReportedHeight) > 0.5 {
            lastReportedHeight = updatedHeight
            onPreferredHeightChange?(updatedHeight)
        }
    }

    private func makeChipView(symbolName: String, text: String, tintColor: NSColor) -> NSView {
        let pill = EdgeDockFlippedView()
        pill.wantsLayer = true
        pill.layer?.cornerRadius = 6
        pill.layer?.backgroundColor = tintColor.withAlphaComponent(0.14).cgColor

        let icon = NSImageView()
        let config = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        icon.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: text)?
            .withSymbolConfiguration(config)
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
            hintsLabel.textColor = EdgeDockTheme.mutedTextColor(isDark: isDark)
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

private func parseCaptureMetadata(from text: String) -> CapturePreviewMetadata {
    let urls = detectURLs(in: text)
    let tags = detectTags(in: text)
    return CapturePreviewMetadata(urls: urls, tags: tags)
}

private func detectURLs(in text: String) -> [URL] {
    guard !text.isEmpty,
          let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
        return []
    }

    let range = NSRange(text.startIndex..., in: text)
    var seen = Set<URL>()
    var results: [URL] = []

    for match in detector.matches(in: text, options: [], range: range) {
        guard let url = match.url, !seen.contains(url) else { continue }
        seen.insert(url)
        results.append(url)
    }

    return results
}

private func detectTags(in text: String) -> [String] {
    guard !text.isEmpty,
          let regex = try? NSRegularExpression(pattern: "(?:^|\\s)#([\\p{L}\\p{N}_-]+)") else {
        return []
    }

    let range = NSRange(text.startIndex..., in: text)
    var seen = Set<String>()
    var results: [String] = []

    for match in regex.matches(in: text, options: [], range: range) {
        guard match.numberOfRanges > 1,
              let tagRange = Range(match.range(at: 1), in: text) else {
            continue
        }
        let tag = String(text[tagRange])
        if !seen.contains(tag) {
            seen.insert(tag)
            results.append(tag)
        }
    }

    return results
}
