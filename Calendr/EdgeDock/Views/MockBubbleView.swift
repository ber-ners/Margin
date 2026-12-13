//
//  MockBubbleView.swift
//  Calendr
//
//  Created for Margin Edge Dock (Phase 1).
//  Public macOS APIs only.
//

import AppKit

// Phase 1 prototype; no production caller. Keep it out of Release builds.
#if DEBUG

/// Phase 1 Bubble content view displaying the active mock module's details
/// and an editable `NSTextField` when `supportsInput` is true to verify
/// non-activating panel keyboard focus.
final class MockBubbleView: EdgeDockFlippedView, NSTextFieldDelegate {

    var onFocusRequest: ((NSResponder) -> Void)?
    var onSubmit: ((String) -> Void)?
    var onEscape: (() -> Void)?

    private(set) var module: EdgeDockMockModule
    private var submittedItems: [String] = []

    private let rootStack = NSStackView(.vertical)
    private let headerStack = NSStackView(.horizontal)
    private let accentDot = EdgeDockFlippedView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let badgeLabel = NSTextField(labelWithString: "")
    private let separator = EdgeDockFlippedView()
    private let itemsStack = NSStackView(.vertical)
    private let inputField = EdgeDockFocusableTextField()

    init(module: EdgeDockMockModule = EdgeDockMockModule.phase1MockModules[0]) {
        self.module = module
        super.init(frame: .zero)
        setupView()
        configure(with: module)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    /// Exposes the input field so a caller can focus it directly when opening an input module.
    var textInputResponder: NSResponder? {
        module.supportsInput ? inputField : nil
    }

    /// Returns a deterministic, integer-rounded content height clamped to `maxHeight`,
    /// keeping `fittingSize` accurate across spring module transitions.
    func preferredContentHeight(maxHeight: CGFloat) -> CGFloat {
        guard maxHeight.isFinite, maxHeight > 0 else { return 0 }
        layoutSubtreeIfNeeded()
        let contentHeight = ceil(fittingSize.height)
        return min(contentHeight, floor(maxHeight))
    }

    /// Updates the bubble to display `module`.
    func configure(with module: EdgeDockMockModule) {
        if self.module.id != module.id {
            submittedItems.removeAll()
            inputField.stringValue = ""
        }
        self.module = module

        titleLabel.stringValue = module.title
        subtitleLabel.stringValue = module.subtitle
        badgeLabel.stringValue = module.badgeText
        badgeLabel.isHidden = module.badgeText.isEmpty

        inputField.isHidden = !module.supportsInput
        let placeholder = module.kind == .tasks
            ? "Filter or add mock task..."
            : "Type to test non-activating focus..."
        inputField.placeholderString = placeholder

        rebuildItems()
        applyAppearance()
        invalidateIntrinsicContentSize()
    }

    // MARK: - NSTextFieldDelegate

    func controlTextDidBeginEditing(_ obj: Notification) {
        onFocusRequest?(inputField)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            let trimmed = inputField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return true }
            submittedItems.append(trimmed)
            inputField.stringValue = ""
            rebuildItems()
            onSubmit?(trimmed)
            return true
        }

        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            onEscape?()
            return true
        }

        return false
    }

    // MARK: - Layout

    private func setupView() {
        wantsLayer = true
        clipsToBounds = true

        _ = rootStack
            .with(alignment: .leading)
            .with(distribution: .fill)
            .with(spacing: 10)
            .with(insets: NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16))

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

        accentDot.wantsLayer = true
        accentDot.layer?.cornerRadius = 4
        accentDot.size(equalTo: CGSize(width: 8, height: 8))

        titleLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        subtitleLabel.font = .systemFont(ofSize: 11, weight: .regular)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        badgeLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        badgeLabel.textColor = .secondaryLabelColor
        badgeLabel.alignment = .right
        badgeLabel.setContentHuggingPriority(.required, for: .horizontal)

        let titleColumn = NSStackView(.vertical)
            .with(alignment: .leading)
            .with(spacing: 1)
        titleColumn.addArrangedSubview(titleLabel)
        titleColumn.addArrangedSubview(subtitleLabel)

        _ = headerStack
            .with(alignment: .centerY)
            .with(spacing: 8)
        headerStack.addArrangedSubview(accentDot)
        headerStack.addArrangedSubview(titleColumn)
        headerStack.addArrangedSubview(NSView())
        headerStack.addArrangedSubview(badgeLabel)

        separator.wantsLayer = true
        separator.translatesAutoresizingMaskIntoConstraints = false
        separator.heightAnchor.constraint(equalToConstant: 1).isActive = true

        _ = itemsStack
            .with(alignment: .leading)
            .with(spacing: 6)

        inputField.delegate = self
        inputField.bezelStyle = .roundedBezel
        inputField.font = .systemFont(ofSize: 12)
        inputField.focusRingType = .default
        inputField.drawsBackground = true
        inputField.onMouseDownFocusRequest = { [weak self] responder in
            self?.onFocusRequest?(responder)
        }

        rootStack.addArrangedSubview(headerStack)
        rootStack.addArrangedSubview(separator)
        rootStack.addArrangedSubview(itemsStack)
        rootStack.addArrangedSubview(inputField)

        headerStack.width(equalTo: rootStack.widthAnchor, constant: -32)
        separator.width(equalTo: rootStack.widthAnchor, constant: -32)
        itemsStack.width(equalTo: rootStack.widthAnchor, constant: -32)
        inputField.width(equalTo: rootStack.widthAnchor, constant: -32)
    }

    private func rebuildItems() {
        itemsStack.arrangedSubviews.forEach {
            itemsStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }

        let maxRowWidth = max(120, (bounds.width > 0 ? bounds.width : 280) - 32)
        let allItems = module.sampleItems + submittedItems
        for item in allItems {
            let row = NSTextField(wrappingLabelWithString: item)
            row.font = .systemFont(ofSize: 12)
            row.textColor = .labelColor
            row.isSelectable = false
            row.preferredMaxLayoutWidth = maxRowWidth
            row.setContentCompressionResistancePriority(.required, for: .vertical)
            row.setContentHuggingPriority(.required, for: .vertical)
            itemsStack.addArrangedSubview(row)
        }

        applyAppearance()
        invalidateIntrinsicContentSize()
    }

    private func applyAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

            accentDot.layer?.backgroundColor = module.accentColor.cgColor
            titleLabel.textColor = .labelColor
            subtitleLabel.textColor = .secondaryLabelColor
            badgeLabel.textColor = isDark
                ? NSColor.white.withAlphaComponent(0.78)
                : NSColor.black.withAlphaComponent(0.65)
            separator.layer?.backgroundColor = NSColor.labelColor
                .withAlphaComponent(isDark ? 0.14 : 0.10)
                .cgColor

            let rowColor = isDark
                ? NSColor.white.withAlphaComponent(0.90)
                : NSColor.labelColor
            for case let row as NSTextField in itemsStack.arrangedSubviews {
                row.textColor = rowColor
            }

            inputField.applyAppearance(isDark: isDark)
        }
    }
}

/// `NSTextField` subclass that notifies `BubblePanel` before `mouseDown` so the
/// non-activating panel can become key and focus the field without activating `NSApp`.
private final class EdgeDockFocusableTextField: NSTextField {

    var onMouseDownFocusRequest: ((NSResponder) -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        onMouseDownFocusRequest?(self)
        super.mouseDown(with: event)
    }

    func applyAppearance(isDark: Bool) {
        textColor = .labelColor
        backgroundColor = isDark
            ? NSColor.white.withAlphaComponent(0.08)
            : NSColor.black.withAlphaComponent(0.05)

        if let placeholder = placeholderString {
            placeholderAttributedString = NSAttributedString(
                string: placeholder,
                attributes: [
                    .foregroundColor: NSColor.secondaryLabelColor,
                    .font: font ?? NSFont.systemFont(ofSize: 12)
                ]
            )
        }
    }
}

#endif
