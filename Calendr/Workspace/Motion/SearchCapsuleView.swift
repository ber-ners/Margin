//
//  SearchCapsuleView.swift
//  Calendr
//
//  Toolbar search control: a 32pt circle that grows into a capsule. The icon
//  stays anchored at the leading edge while the field fades in, and the
//  trailing-aligned toolbar makes room by shifting the other buttons left.
//

import AppKit

final class SearchCapsuleView: NSView, NSTextFieldDelegate {

    var onQueryChanged: ((String) -> Void)?
    var onExpandedChanged: ((Bool) -> Void)?
    var onSubmit: (() -> Void)?

    private let iconButton = CursorButton(cursor: .pointingHand)
    private let textField = NSTextField()
    private let runner = MotionRunner()
    private let expandKey = "search.capsule"
    private var widthConstraint: NSLayoutConstraint!
    private var previousFirstResponder: NSResponder?
    private var isExpanded = false

    private static let collapsedWidth: CGFloat = 32
    private static let expandedWidth: CGFloat = 200

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = Self.collapsedWidth / 2
        layer?.borderWidth = 1

        iconButton.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: Strings.search)?
            .withSymbolConfiguration(.init(pointSize: 13.5, weight: .medium))
        iconButton.imagePosition = .imageOnly
        iconButton.imageScaling = .scaleProportionallyDown
        iconButton.isBordered = false
        iconButton.target = self
        iconButton.action = #selector(toggle)
        iconButton.setAccessibilityLabel(Strings.search)
        iconButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconButton)

        textField.isBordered = false
        textField.drawsBackground = false
        textField.focusRingType = .none
        textField.font = .systemFont(ofSize: 12)
        textField.placeholderString = Strings.search
        textField.delegate = self
        textField.alphaValue = 0
        textField.isHidden = true
        textField.translatesAutoresizingMaskIntoConstraints = false
        addSubview(textField)

        widthConstraint = widthAnchor.constraint(equalToConstant: Self.collapsedWidth)
        widthConstraint.isActive = true
        height(equalTo: Self.collapsedWidth)

        NSLayoutConstraint.activate([
            iconButton.leadingAnchor.constraint(equalTo: leadingAnchor),
            iconButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconButton.widthAnchor.constraint(equalToConstant: Self.collapsedWidth),
            iconButton.heightAnchor.constraint(equalToConstant: Self.collapsedWidth),
            textField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 32),
            textField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            textField.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        runner.cancelAll()
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: Self.collapsedWidth, height: Self.collapsedWidth)
    }

    func applyTheme(isDark: Bool) {
        layer?.backgroundColor = MarginTheme.nestedOverlay(isDark: isDark, alpha: 0.06).cgColor
        layer?.borderColor = MarginTheme.hairlineColor(isDark: isDark).cgColor
        iconButton.contentTintColor = MarginTheme.secondaryText(isDark: isDark)
        textField.textColor = MarginTheme.primaryText(isDark: isDark)
        textField.placeholderAttributedString = NSAttributedString(
            string: Strings.search,
            attributes: [
                .foregroundColor: MarginTheme.secondaryText(isDark: isDark),
                .font: NSFont.systemFont(ofSize: 12)
            ]
        )
    }

    func collapse() {
        setExpanded(false)
    }

    @objc private func toggle() {
        setExpanded(!isExpanded)
    }

    private func setExpanded(_ expanded: Bool) {
        guard expanded != isExpanded else { return }
        isExpanded = expanded

        if expanded {
            previousFirstResponder = window?.firstResponder
            textField.isHidden = false
            window?.makeFirstResponder(textField)
        } else {
            textField.stringValue = ""
            onQueryChanged?("")
            textField.isHidden = true
            if let previousFirstResponder {
                window?.makeFirstResponder(previousFirstResponder)
            }
            self.previousFirstResponder = nil
        }
        onExpandedChanged?(expanded)

        let fromWidth = widthConstraint.constant
        let toWidth = expanded ? Self.expandedWidth : Self.collapsedWidth
        let startAlpha = textField.alphaValue
        let endAlpha: CGFloat = expanded ? 1 : 0

        runner.run(expandKey, timing: MarginMotion.reveal, update: { [weak self] progress in
            guard let self else { return }
            widthConstraint.constant = MarginMotion.lerp(fromWidth, toWidth, progress)
            textField.alphaValue = MarginMotion.lerp(startAlpha, endAlpha, progress)
            layer?.cornerRadius = widthConstraint.constant / 2
            invalidateIntrinsicContentSize()
            superview?.layoutSubtreeIfNeeded()
        })
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            collapse()
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            onSubmit?()
            collapse()
            return true
        }
        return false
    }

    func controlTextDidChange(_ obj: Notification) {
        onQueryChanged?(textField.stringValue)
    }
}
