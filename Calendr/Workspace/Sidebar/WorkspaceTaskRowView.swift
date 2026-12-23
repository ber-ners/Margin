//
//  WorkspaceTaskRowView.swift
//  Calendr
//

import AppKit
import QuartzCore
import RxSwift

final class WorkspaceTaskRowView: NSTableCellView, NSTextFieldDelegate {

    static let headerHeight: CGFloat = 32
    static let sessionHeight: CGFloat = 26
    var onDisclosure: (() -> Void)?
    var onReveal: ((WorkspaceTimeBlockItem) -> Void)?
    private let disclosure = CursorButton(cursor: .pointingHand)
    private var sessionButtons: [NSButton] = []
    private var sessionChecks: [NSButton] = []
    private var sessionCalendar: Calendar?
    private var sessions: [WorkspaceTimeBlockItem] = []

    var onToggleCompleted: ((Bool) -> Void)?
    var onToggleSession: ((WorkspaceTimeBlockItem) -> Bool?)?
    var onCommitRename: ((String) -> Void)?

    private let cardView = NSView()
    private let checkboxButton = CursorButton(cursor: .pointingHand)
    private let titleField = NSTextField()
    private let durationBadge = NSTextField(labelWithString: "")
    private let listDot = NSView()

    private var task: WorkspaceTaskItem?
    private var accentColor: NSColor = .systemBlue
    private var isDark = true
    private var isHovered = false
    var isWorkspaceStarterTarget = false {
        didSet { if oldValue != isWorkspaceStarterTarget { applyVisuals() } }
    }

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        cardView.wantsLayer = true
        cardView.clipsToBounds = true
        cardView.layer?.cornerRadius = 8
        cardView.layer?.borderWidth = 1
        addSubview(cardView)
        cardView.edges(equalTo: self, margins: .init(horizontal: 2, vertical: 1))

        checkboxButton.wantsLayer = true
        titleField.wantsLayer = true
        checkboxButton.isBordered = false
        checkboxButton.bezelStyle = .regularSquare
        checkboxButton.target = self
        checkboxButton.action = #selector(handleToggle)
        checkboxButton.size(equalTo: 18)

        titleField.isBordered = false
        titleField.drawsBackground = false
        titleField.focusRingType = .none
        titleField.font = .systemFont(ofSize: 13)
        titleField.lineBreakMode = .byTruncatingTail
        titleField.delegate = self

        durationBadge.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        durationBadge.setContentHuggingPriority(.required, for: .horizontal)

        listDot.wantsLayer = true
        listDot.layer?.cornerRadius = 3.5
        listDot.size(equalTo: 7)

        disclosure.isBordered = false
        disclosure.wantsLayer = true
        disclosure.target = self
        disclosure.action = #selector(handleDisclosure)
        disclosure.toolTip = Strings.Workspace.toggleSessions
        disclosure.setAccessibilityLabel(Strings.Workspace.toggleSessions)
        disclosure.size(equalTo: 14)
        titleField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let stack = NSStackView(views: [disclosure, checkboxButton, titleField, durationBadge, listDot])
            .with(spacing: 8)
            .with(alignment: .centerY)
        cardView.addSubview(stack)
        stack.leading(equalTo: cardView, constant: 8)
        stack.trailing(equalTo: cardView, constant: -8)
        stack.top(equalTo: cardView, constant: 4)
        stack.height(equalTo: Self.headerHeight - 10)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow],
            owner: self
        ))
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        applyVisuals()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        applyVisuals()
    }

    var isRenaming: Bool { titleField.currentEditor() != nil }

    func configure(task: WorkspaceTaskItem, accentColor: NSColor, isDark: Bool) {
        if self.task?.id == task.id, self.task?.isCompleted != task.isCompleted {
            animateCompletion()
        }
        self.task = task
        self.accentColor = MarginTheme.readableAccent(accentColor, isDark: isDark)
        self.isDark = isDark

        titleField.stringValue = task.title
        if task.scheduledBlockCount > 0 {
            durationBadge.isHidden = false
            let duration = WorkspaceViewModel.formattedDuration(task.scheduledDuration)
            durationBadge.stringValue = task.scheduledBlockCount > 1 ? "\(task.scheduledBlockCount) · \(duration)" : duration
        } else {
            durationBadge.isHidden = true
            durationBadge.stringValue = ""
        }

        applyVisuals()
    }

    func setDisclosureProgress(_ progress: CGFloat) {
        let angle = (CGFloat.pi / 2) * min(1, max(0, progress))
        guard let layer = disclosure.layer else { return }
        let x = layer.bounds.width * (0.5 - layer.anchorPoint.x)
        let y = layer.bounds.height * (0.5 - layer.anchorPoint.y)
        var transform = CATransform3DMakeTranslation(x, y, 0)
        transform = CATransform3DRotate(transform, disclosure.isFlipped ? angle : -angle, 0, 0, 1)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = CATransform3DTranslate(transform, -x, -y, 0)
        CATransaction.commit()
        let reduceMotion = MarginMotion.reduceMotionEnabled
        let count = sessionButtons.count
        let directionY: CGFloat = cardView.isFlipped ? -1 : 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, button) in sessionButtons.enumerated() {
            let fraction = MarginMotion.staggeredFraction(
                progress: progress,
                index: index,
                count: count,
                totalDuration: MarginMotion.disclosure.duration,
                reduceMotion: reduceMotion
            )
            let offsetY = MarginMotion.staggeredOffsetY(fraction: fraction, reduceMotion: reduceMotion)
            let transform = offsetY > 0.001
                ? CATransform3DMakeTranslation(0, offsetY * directionY, 0)
                : CATransform3DIdentity
            let check = sessionChecks[index]
            button.alphaValue = fraction
            check.alphaValue = fraction
            button.isHidden = fraction == 0
            check.isHidden = fraction == 0
            button.layer?.transform = transform
            check.layer?.transform = transform
        }
        CATransaction.commit()
    }

    func setSessions(_ blocks: [WorkspaceTimeBlockItem], expandable: Bool, calendar: Calendar) {
        let reuse = sessionCalendar == calendar && sessions.elementsEqual(blocks) {
            $0.id == $1.id && $0.startDate == $1.startDate && $0.endDate == $1.endDate
        }
        sessionCalendar = calendar
        sessions = blocks
        disclosure.isHidden = !expandable
        disclosure.image = NSImage(systemSymbolName: "chevron.right",
                                   accessibilityDescription: Strings.Workspace.toggleSessions)?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))
        disclosure.contentTintColor = MarginTheme.secondaryText(isDark: isDark)
        titleField.isSelectable = !expandable
        titleField.isEditable = !expandable
        if reuse {
            for (index, block) in blocks.enumerated() {
                sessionButtons[index].contentTintColor = MarginTheme.secondaryText(isDark: isDark)
                configureCheck(sessionChecks[index], completed: block.isCompleted)
            }
            return
        }
        sessionButtons.forEach { $0.removeFromSuperview() }
        sessionButtons.removeAll()
        sessionChecks.forEach { $0.removeFromSuperview() }
        sessionChecks.removeAll()
        guard !blocks.isEmpty else { return }

        let date = DateFormatter(format: "MM.dd", calendar: calendar)
        let time = DateFormatter(format: "HH:mm", calendar: calendar)
        for (index, block) in blocks.enumerated() {
            let button = CursorButton(cursor: .pointingHand)
            button.wantsLayer = true
            let start = date.string(from: block.startDate) + "   " + time.string(from: block.startDate)
            let endDay = calendar.isDate(block.startDate, inSameDayAs: block.endDate) ? "" : date.string(from: block.endDate) + " "
            button.title = start + "–" + endDay + time.string(from: block.endDate)
            button.toolTip = button.title + "  ·  " + WorkspaceViewModel.formattedDuration(block.endDate.timeIntervalSince(block.startDate))
            button.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            button.isBordered = false
            button.alignment = .left
            button.lineBreakMode = .byTruncatingTail
            button.contentTintColor = MarginTheme.secondaryText(isDark: isDark)
            button.tag = index
            button.target = self
            button.action = #selector(revealSession(_:))
            button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            cardView.addSubview(button)
            button.leading(equalTo: cardView, constant: 52)
            button.trailing(equalTo: cardView, constant: -6)
            button.top(equalTo: cardView, constant: Self.headerHeight - 2 + CGFloat(index) * Self.sessionHeight)
            button.height(equalTo: Self.sessionHeight - 2)
            sessionButtons.append(button)

            let check = CursorButton(cursor: .pointingHand)
            check.wantsLayer = true
            check.isBordered = false
            configureCheck(check, completed: block.isCompleted)
            check.tag = index
            check.target = self
            check.action = #selector(toggleSession(_:))
            cardView.addSubview(check)
            check.leading(equalTo: cardView, constant: 32)
            check.size(equalTo: 18)
            check.centerYAnchor.constraint(equalTo: button.centerYAnchor).isActive = true
            sessionChecks.append(check)
        }
    }

    @objc private func handleDisclosure() { onDisclosure?() }

    private func configureCheck(_ check: NSButton, completed: Bool) {
        check.image = NSImage(systemSymbolName: completed ? "checkmark.circle.fill" : "circle",
                              accessibilityDescription: Strings.workspaceCompleteAccessibility)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .regular))
        let color = MarginTheme.secondaryText(isDark: isDark)
        check.contentTintColor = completed ? color : color.withAlphaComponent(0.75)
    }

    @objc private func toggleSession(_ sender: NSButton) {
        guard sessions.indices.contains(sender.tag) else { return }
        let block = sessions[sender.tag]
        guard let done = onToggleSession?(block),
              let index = sessions.firstIndex(where: { $0.id == block.id }) else { return }
        sessions[index].isCompleted = done
        configureCheck(sessionChecks[index], completed: done)
    }

    @objc private func revealSession(_ sender: NSButton) {
        guard sessions.indices.contains(sender.tag) else { return }
        onReveal?(sessions[sender.tag])
    }

    func beginRename() {
        titleField.isEditable = true
        titleField.selectText(nil)
    }

    private func applyVisuals() {
        guard let task else { return }
        let completed = task.isCompleted

        let symbolName = completed ? "checkmark.circle.fill" : "circle"
        checkboxButton.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: Strings.workspaceCompleteAccessibility)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .regular))
        checkboxButton.contentTintColor = completed
            ? accentColor
            : MarginTheme.secondaryText(isDark: isDark).withAlphaComponent(0.75)

        let textColor = completed
            ? MarginTheme.subtleText(isDark: isDark)
            : MarginTheme.primaryText(isDark: isDark)

        if completed {
            titleField.attributedStringValue = NSAttributedString(
                string: task.title,
                attributes: [
                    .foregroundColor: textColor,
                    .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                    .font: NSFont.systemFont(ofSize: 13)
                ]
            )
        } else {
            titleField.textColor = textColor
            titleField.font = .systemFont(ofSize: 13)
        }

        durationBadge.textColor = MarginTheme.secondaryText(isDark: isDark)
        listDot.layer?.backgroundColor = accentColor.cgColor

        let background = isHovered ? MarginTheme.nestedOverlay(isDark: isDark, alpha: 0.06) : NSColor.clear
        MarginMotion.fill(cardView.layer, with: background, timing: MarginMotion.hover, animated: MarginMotion.canAnimate(in: self))
        if isWorkspaceStarterTarget {
            cardView.layer?.borderColor = NSColor.controlAccentColor.cgColor
        } else {
            cardView.layer?.borderColor = isHovered
                ? MarginTheme.hairlineColor(isDark: isDark, elevated: true).cgColor
                : NSColor.clear.cgColor
        }
    }

    private func animateCompletion() {
        guard !MarginMotion.reduceMotionEnabled else { return }
        for control in [checkboxButton as NSView, titleField] {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = MarginMotion.focus.duration
            fade.timingFunction = MarginMotion.focus.mediaTiming
            control.layer?.add(fade, forKey: "completion")
        }
    }

    @objc private func handleToggle() {
        guard let task else { return }
        animateCompletion()
        onToggleCompleted?(!task.isCompleted)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        if !disclosure.isHidden {
            titleField.isEditable = false
            titleField.isSelectable = false
        }
        guard let task else { return }
        let updated = titleField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if updated.isEmpty {
            titleField.stringValue = task.title
        } else if updated != task.title {
            onCommitRename?(updated)
        }
    }
}
