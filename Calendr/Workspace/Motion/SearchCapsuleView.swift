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
    private weak var previousFirstResponder: NSResponder?
    private var fieldWidth: NSLayoutConstraint!
    private var isExpanded = false

    private static let collapsedWidth: CGFloat = 32
    private static let expandedWidth: CGFloat = 200

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = Self.collapsedWidth / 2
        layer?.masksToBounds = true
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
        textField.lineBreakMode = .byTruncatingTail
        textField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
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
        fieldWidth = textField.widthAnchor.constraint(equalToConstant: 1)
        height(equalTo: Self.collapsedWidth)

        NSLayoutConstraint.activate([
            iconButton.leadingAnchor.constraint(equalTo: leadingAnchor),
            iconButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconButton.widthAnchor.constraint(equalToConstant: Self.collapsedWidth),
            iconButton.heightAnchor.constraint(equalToConstant: Self.collapsedWidth),
            textField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 32),
            fieldWidth,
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

    override func viewDidHide() {
        super.viewDidHide()
        runner.finishAll()
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: Self.collapsedWidth)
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
            // Field editors are shared by their window. Remember their owning
            // control before requesting the same editor for the search field.
            if let editor = window?.firstResponder as? NSTextView, editor.isFieldEditor {
                previousFirstResponder = editor.delegate as? NSControl
            } else {
                previousFirstResponder = window?.firstResponder
            }
            textField.stringValue = ""
            textField.isHidden = false
            textField.isEditable = true
            window?.makeFirstResponder(textField)
        } else {
            if textField.currentEditor() != nil {
                if let previous = previousFirstResponder as? NSView, previous.window === window,
                   !previous.isHiddenOrHasHiddenAncestor {
                    window?.makeFirstResponder(previous)
                } else {
                    window?.makeFirstResponder(nil)
                }
            }
            previousFirstResponder = nil
            textField.isEditable = false
            onQueryChanged?("")
        }
        onExpandedChanged?(expanded)

        let fromWidth = widthConstraint.constant
        let toWidth = expanded ? Self.expandedWidth : Self.collapsedWidth
        let startAlpha = textField.alphaValue
        let endAlpha: CGFloat = expanded ? 1 : 0

        let timing = MarginMotion.reveal.remaining(
            from: startAlpha, to: endAlpha, animated: MarginMotion.canAnimate(in: self)
        )
        runner.run(expandKey, timing: timing, update: { [weak self] progress in
            guard let self else { return }
            widthConstraint.constant = MarginMotion.lerp(fromWidth, toWidth, progress)
            textField.alphaValue = MarginMotion.lerp(startAlpha, endAlpha, progress)
            fieldWidth.constant = max(1, widthConstraint.constant - Self.collapsedWidth - 10)
            superview?.superview?.layoutSubtreeIfNeeded()
        }, completion: { [weak self] in
            guard let self, !isExpanded else { return }
            textField.isHidden = true
            textField.stringValue = ""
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
