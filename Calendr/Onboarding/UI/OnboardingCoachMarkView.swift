//
//  OnboardingCoachMarkView.swift
//  Calendr
//
//  Compact floating coach-mark card: step counter, title, message, pointer, and
//  Skip / Back / Next buttons. Pure AppKit, hosted inside its own interactive panel.
//

import AppKit

/// User actions originating from the coach-mark card.
enum OnboardingUserAction: Equatable, Sendable {
    case skip
    case back
    case next
}

/// Which side of the card the pointer nib sits on (points toward the highlighted control).
enum OnboardingCoachMarkPointerSide: Equatable {
    case top, bottom, left, right, none
}

final class OnboardingCoachMarkView: NSView {

    static func pointerSide(for side: OnboardingOverlayGeometry.CardSide) -> OnboardingCoachMarkPointerSide {
        switch side {
        case .below: return .top       // card sits under the target -> nib points up
        case .above: return .bottom    // card sits above the target -> nib points down
        case .right: return .left      // card sits right of the target -> nib points left
        case .left: return .right      // card sits left of the target -> nib points right
        case .none: return .none
        }
    }

    var onAction: ((OnboardingUserAction) -> Void)?

    private let counterLabel = NSTextField(labelWithString: "")
    private let titleLabel = NSTextField(labelWithString: "")
    private let messageLabel = NSTextField(wrappingLabelWithString: "")
    private let skipButton = NSButton(title: "", target: nil, action: nil)
    private let backButton = NSButton(title: "", target: nil, action: nil)
    private let nextButton = NSButton(title: "", target: nil, action: nil)
    private let separator = NSBox()
    private let cardBackground = NSBox()

    private(set) var pointerSide: OnboardingCoachMarkPointerSide = .none
    private(set) var showsBack: Bool = false
    private(set) var showsNext: Bool = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        buildSubviews()
        applyAppearance()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    private func buildSubviews() {
        cardBackground.boxType = .custom
        cardBackground.borderWidth = 1
        cardBackground.cornerRadius = 12
        cardBackground.contentViewMargins = .zero
        cardBackground.translatesAutoresizingMaskIntoConstraints = true
        cardBackground.autoresizingMask = [.width, .height]
        addSubview(cardBackground)

        counterLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        counterLabel.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        messageLabel.font = .systemFont(ofSize: 12, weight: .regular)
        messageLabel.maximumNumberOfLines = 4
        messageLabel.translatesAutoresizingMaskIntoConstraints = false
        messageLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false

        configure(skipButton, action: #selector(skipTapped))
        configure(backButton, action: #selector(backTapped))
        configure(nextButton, action: #selector(nextTapped), primary: true)

        [counterLabel, titleLabel, messageLabel, separator, skipButton, backButton, nextButton].forEach { addSubview($0) }
        NSLayoutConstraint.activate([
            counterLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            counterLabel.topAnchor.constraint(equalTo: cardBackground.topAnchor, constant: 12),
            counterLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),

            titleLabel.leadingAnchor.constraint(equalTo: counterLabel.leadingAnchor),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            titleLabel.topAnchor.constraint(equalTo: counterLabel.bottomAnchor, constant: 4),

            messageLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            messageLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            messageLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4),

            separator.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            separator.topAnchor.constraint(equalTo: messageLabel.bottomAnchor, constant: 10),

            skipButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            skipButton.centerYAnchor.constraint(equalTo: nextButton.centerYAnchor),
            skipButton.topAnchor.constraint(equalTo: separator.bottomAnchor, constant: 8),
            skipButton.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -10),

            nextButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            backButton.trailingAnchor.constraint(equalTo: nextButton.leadingAnchor, constant: -8),
            backButton.centerYAnchor.constraint(equalTo: nextButton.centerYAnchor),
            nextButton.centerYAnchor.constraint(equalTo: skipButton.centerYAnchor),
            nextButton.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
        ])
    }

    private func configure(_ button: NSButton, action: Selector, primary: Bool = false) {
        button.bezelStyle = primary ? .rounded : .rounded
        button.controlSize = primary ? .regular : .small
        button.target = self
        button.action = action
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        addSubview(button)
    }

    private func applyAppearance() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        cardBackground.fillColor = MarginTheme.popoverBackground(isDark: dark).withAlphaComponent(0.98)
        cardBackground.borderColor = MarginTheme.hairlineColor(isDark: dark, elevated: true)
        counterLabel.textColor = MarginTheme.secondaryText(isDark: dark)
        titleLabel.textColor = MarginTheme.primaryText(isDark: dark)
        messageLabel.textColor = MarginTheme.secondaryText(isDark: dark)
    }

    /// Populates the card from the step content. The controller shows Next on every
    /// step so the card always offers a way forward alongside the real action.
    func configure(stepIndex: Int, stepCount: Int, title: String, message: String,
                   showsBack: Bool, showsNext: Bool, canSkip: Bool = true) {
        self.showsBack = showsBack
        self.showsNext = showsNext

        counterLabel.stringValue = "\(max(1, stepIndex)) / \(max(1, stepCount))"
        titleLabel.stringValue = title
        messageLabel.stringValue = message

        let skipTitle = OnboardingL10n.string("onboarding.action.skip")
        let backTitle = OnboardingL10n.string("onboarding.action.back")
        let nextTitle = OnboardingL10n.string("onboarding.action.next")
        let finishTitle = OnboardingL10n.string("onboarding.action.finish")

        skipButton.title = skipTitle
        skipButton.isHidden = !canSkip
        skipButton.setAccessibilityLabel(skipTitle)
        skipButton.setAccessibilityIdentifier("onboarding.action.skip")

        backButton.title = backTitle
        backButton.isHidden = !showsBack
        backButton.setAccessibilityLabel(backTitle)
        backButton.setAccessibilityIdentifier("onboarding.action.back")

        let isLast = stepIndex >= stepCount
        let nextResolved = isLast ? finishTitle : nextTitle
        nextButton.title = nextResolved
        nextButton.isHidden = !showsNext
        nextButton.setAccessibilityLabel(nextResolved)
        nextButton.setAccessibilityIdentifier("onboarding.action.next")

        counterLabel.setAccessibilityLabel(counterLabel.stringValue)
        messageLabel.setAccessibilityLabel(OnboardingL10n.string("onboarding.step.message.accessibility"))
        titleLabel.setAccessibilityLabel(OnboardingL10n.string("onboarding.step.title.accessibility"))
        setAccessibilityElement(true)
        setAccessibilityLabel(counterLabel.stringValue + " " + titleLabel.stringValue)

        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    /// Sets the pointer nib side and reserves room for it in the background shape.
    func setPointerSide(_ side: OnboardingCoachMarkPointerSide) {
        guard side != pointerSide else { return }
        pointerSide = side
        needsDisplay = true
        layoutSubtreeIfNeeded()
    }

    /// Space reserved for the pointer nib outside the card background.
    static let pointerLength: CGFloat = 8
    static let pointerWidth: CGFloat = 14

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard pointerSide != .none, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let bg = MarginTheme.popoverBackground(isDark: dark).withAlphaComponent(0.98)
        let border = MarginTheme.hairlineColor(isDark: dark, elevated: true)
        let card = cardFrame
        let p = Self.pointerLength
        let w = Self.pointerWidth / 2
        let tip = CGMutablePath()
        let box = CGRect(x: card.minX, y: card.minY, width: card.width, height: card.height)

        switch pointerSide {
        case .top:
            let cx = box.midX
            tip.move(to: CGPoint(x: cx - w, y: box.maxY))
            tip.addLine(to: CGPoint(x: cx, y: box.maxY + p))
            tip.addLine(to: CGPoint(x: cx + w, y: box.maxY))
            tip.closeSubpath()
        case .bottom:
            let cx = box.midX
            tip.move(to: CGPoint(x: cx - w, y: box.minY))
            tip.addLine(to: CGPoint(x: cx, y: box.minY - p))
            tip.addLine(to: CGPoint(x: cx + w, y: box.minY))
            tip.closeSubpath()
        case .left:
            let cy = box.midY
            tip.move(to: CGPoint(x: box.minX, y: cy - w))
            tip.addLine(to: CGPoint(x: box.minX - p, y: cy))
            tip.addLine(to: CGPoint(x: box.minX, y: cy + w))
            tip.closeSubpath()
        case .right:
            let cy = box.midY
            tip.move(to: CGPoint(x: box.maxX, y: cy - w))
            tip.addLine(to: CGPoint(x: box.maxX + p, y: cy))
            tip.addLine(to: CGPoint(x: box.maxX, y: cy + w))
            tip.closeSubpath()
        case .none:
            break
        }
        ctx.saveGState()
        ctx.setFillColor(bg.cgColor)
        ctx.addPath(tip)
        ctx.fillPath()
        ctx.setStrokeColor(border.cgColor)
        ctx.setLineWidth(1)
        ctx.addPath(tip)
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// Card background frame inside self, leaving nib room on the pointer side.
    private var cardFrame: NSRect {
        let p = Self.pointerLength
        switch pointerSide {
        case .top: return NSRect(x: 0, y: 0, width: bounds.width, height: bounds.height - p)
        case .bottom: return NSRect(x: 0, y: p, width: bounds.width, height: bounds.height - p)
        case .left: return NSRect(x: p, y: 0, width: bounds.width - p, height: bounds.height)
        case .right: return NSRect(x: 0, y: 0, width: bounds.width - p, height: bounds.height)
        case .none: return bounds
        }
    }

    override func layout() {
        super.layout()
        cardBackground.frame = cardFrame
        needsDisplay = true
    }

    func performClick(on identifier: String) {
        switch identifier {
        case "onboarding.action.skip": skipTapped()
        case "onboarding.action.back": backTapped()
        case "onboarding.action.next": nextTapped()
        default: break
        }
    }

    @objc private func skipTapped() { onAction?(.skip) }
    @objc private func backTapped() { onAction?(.back) }
    @objc private func nextTapped() { onAction?(.next) }
}
