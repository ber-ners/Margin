//
//  EdgeDockBubbleComponents.swift
//  Calendr
//
//  Created for Margin Edge Dock (Phase 3).
//  Public macOS APIs only.
//

import AppKit

/// `NSTextField` subclass that notifies `BubblePanel` before `mouseDown` so the
/// non-activating panel can become key and focus the field without activating `NSApp`.
final class EdgeDockBubbleTextField: NSTextField {

    var onMouseDownFocusRequest: ((NSResponder) -> Void)?

    override var needsPanelToBecomeKey: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        onMouseDownFocusRequest?(self)
        super.mouseDown(with: event)
    }

    func applyBubbleAppearance(isDark: Bool) {
        textColor = EdgeDockTheme.primaryTextColor(isDark: isDark)
        backgroundColor = EdgeDockTheme.elevatedOverlayColor(isDark: isDark, alpha: isDark ? 0.08 : 0.05)

        if let placeholder = placeholderString {
            placeholderAttributedString = NSAttributedString(
                string: placeholder,
                attributes: [
                    .foregroundColor: EdgeDockTheme.mutedTextColor(isDark: isDark),
                    .font: font ?? NSFont.systemFont(ofSize: 12)
                ]
            )
        }
    }
}

/// Shared factory helpers for Phase 3 Edge Dock module bubble views.
enum EdgeDockBubbleUI {

    static func preferredContentHeight(for view: NSView, maxHeight: CGFloat) -> CGFloat {
        guard maxHeight.isFinite, maxHeight > 0 else { return 0 }
        view.layoutSubtreeIfNeeded()
        let contentHeight = ceil(view.fittingSize.height)
        return min(contentHeight, floor(maxHeight))
    }

    static func makeSeparator() -> EdgeDockFlippedView {
        let separator = EdgeDockFlippedView()
        separator.wantsLayer = true
        separator.translatesAutoresizingMaskIntoConstraints = false
        separator.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return separator
    }

    static func applySeparatorColor(_ separator: NSView, isDark: Bool) {
        separator.layer?.backgroundColor = EdgeDockTheme.separatorColor(isDark: isDark).cgColor
    }

    static func makeSymbolButton(
        symbolName: String,
        accessibilityDescription: String,
        pointSize: CGFloat = 12,
        weight: NSFont.Weight = .medium,
        tintColor: NSColor = .secondaryLabelColor
    ) -> NSButton {
        let button = CursorButton(cursor: .pointingHand)
        button.isBordered = false
        button.bezelStyle = .regularSquare
        button.imagePosition = .imageOnly
        button.refusesFirstResponder = false
        button.focusRingType = .default
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        button.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: accessibilityDescription)?
            .withSymbolConfiguration(config)
        button.contentTintColor = tintColor
        button.toolTip = accessibilityDescription
        button.setAccessibilityLabel(accessibilityDescription)
        return button
    }

    static func makePillButton(title: String, fontSize: CGFloat = 11, weight: NSFont.Weight = .medium) -> NSButton {
        let button = CursorButton(cursor: .pointingHand)
        button.title = title
        button.font = .systemFont(ofSize: fontSize, weight: weight)
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.refusesFirstResponder = false
        button.focusRingType = .default
        return button
    }

    static func makePermissionCard(
        symbolName: String,
        message: String,
        buttonTitle: String,
        accentColor: NSColor,
        target: AnyObject,
        action: Selector
    ) -> NSView {
        let card = EdgeDockFlippedView()
        card.wantsLayer = true
        card.layer?.cornerRadius = 10
        card.layer?.backgroundColor = accentColor.withAlphaComponent(0.10).cgColor

        let iconView = NSImageView()
        let config = NSImage.SymbolConfiguration(pointSize: 20, weight: .medium)
        iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: message)?
            .withSymbolConfiguration(config)
        iconView.contentTintColor = accentColor

        let label = NSTextField(wrappingLabelWithString: message)
        label.font = .systemFont(ofSize: 12)
        label.textColor = .secondaryLabelColor
        label.alignment = .center
        label.setContentCompressionResistancePriority(.required, for: .vertical)

        let button = makePillButton(title: buttonTitle, fontSize: 11.5, weight: .semibold)
        button.target = target
        button.action = action
        button.setAccessibilityLabel(buttonTitle)
        button.setAccessibilityHelp(message)
        button.setAccessibilityIdentifier("edgeDock.permissionButton")

        let stack = NSStackView(views: [iconView, label, button])
            .with(orientation: .vertical)
            .with(alignment: .centerX)
            .with(spacing: 8)
            .with(insets: NSEdgeInsets(top: 14, left: 12, bottom: 14, right: 12))

        card.addSubview(stack)
        stack.edges(equalTo: card)
        return card
    }

    static func makeScrollContainer(documentView: NSView, maxHeight: CGFloat = 240) -> (scrollView: NSScrollView, heightConstraint: NSLayoutConstraint) {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.documentView = documentView

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        let heightConstraint = scrollView.heightAnchor.constraint(equalToConstant: maxHeight)
        heightConstraint.priority = .defaultHigh
        heightConstraint.isActive = true

        return (scrollView, heightConstraint)
    }

    static func makeHeaderBadge(text: String) -> NSTextField {
        let badge = NSTextField(labelWithString: text)
        badge.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        badge.textColor = .secondaryLabelColor
        badge.alignment = .right
        badge.setContentHuggingPriority(.required, for: .horizontal)
        return badge
    }
}
