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

    private static let chevronRightImage: NSImage? = NSImage(
        systemSymbolName: "chevron.right",
        accessibilityDescription: Strings.Workspace.toggleSessions
    )?.withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))

    private static let checkboxCheckedImage: NSImage? = NSImage(
        systemSymbolName: "checkmark.circle.fill",
        accessibilityDescription: Strings.workspaceCompleteAccessibility
    )?.withSymbolConfiguration(.init(pointSize: 14, weight: .regular))

    private static let checkboxUncheckedImage: NSImage? = NSImage(
        systemSymbolName: "circle",
        accessibilityDescription: Strings.workspaceCompleteAccessibility
    )?.withSymbolConfiguration(.init(pointSize: 14, weight: .regular))

    private static let sessionCheckedImage: NSImage? = NSImage(
        systemSymbolName: "checkmark.circle.fill",
        accessibilityDescription: Strings.workspaceCompleteAccessibility
    )?.withSymbolConfiguration(.init(pointSize: 12, weight: .regular))

    private static let sessionUncheckedImage: NSImage? = NSImage(
        systemSymbolName: "circle",
        accessibilityDescription: Strings.workspaceCompleteAccessibility
    )?.withSymbolConfiguration(.init(pointSize: 12, weight: .regular))

    private static var cachedSessionFormatters: (calendar: Calendar, date: DateFormatter, time: DateFormatter)?

    private static func sessionFormatters(for calendar: Calendar) -> (date: DateFormatter, time: DateFormatter) {
        if let cached = cachedSessionFormatters, cached.calendar == calendar {
            return (cached.date, cached.time)
        }
        let date = DateFormatter(format: "MM.dd", calendar: calendar)
        let time = DateFormatter(format: "HH:mm", calendar: calendar)
        cachedSessionFormatters = (calendar, date, time)
        return (date, time)
    }

    private var task: WorkspaceTaskItem?
    private var accentColor: NSColor = .systemBlue
    private var isDark = true
    private var isHovered = false
    private var lastAnimatedToggle: (id: UUID, completed: Bool)?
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
        disclosure.image = Self.chevronRightImage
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
            if lastAnimatedToggle?.id == task.id && lastAnimatedToggle?.completed == task.isCompleted {
                lastAnimatedToggle = nil
            } else {
                animateCompletion()
            }
        } else {
            lastAnimatedToggle = nil
        }
        self.task = task
        self.accentColor = MarginTheme.readableAccent(accentColor, isDark: isDark)
        self.isDark = isDark

        if titleField.stringValue != task.title {
            titleField.stringValue = task.title
        }
        let hasRepeat = task.recurrenceRule != nil
        if task.scheduledBlockCount > 0 || hasRepeat {
            durationBadge.isHidden = false
            var parts: [String] = []
            if hasRepeat { parts.append("↻") }
            if task.scheduledBlockCount > 0 {
                let duration = WorkspaceViewModel.formattedDuration(task.scheduledDuration)
                parts.append(task.scheduledBlockCount > 1 ? "\(task.scheduledBlockCount) · \(duration)" : duration)
            }
            let badgeText = parts.joined(separator: " · ")
            if durationBadge.stringValue != badgeText {
                durationBadge.stringValue = badgeText
            }
        } else if !durationBadge.isHidden {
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
        var chevronTransform = CATransform3DMakeTranslation(x, y, 0)
        chevronTransform = CATransform3DRotate(chevronTransform, disclosure.isFlipped ? angle : -angle, 0, 0, 1)
        let reduceMotion = MarginMotion.reduceMotionEnabled
        let count = sessions.count
        let directionY: CGFloat = cardView.isFlipped ? -1 : 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = CATransform3DTranslate(chevronTransform, -x, -y, 0)
        for index in 0..<count {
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
            let button = sessionButtons[index]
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
        let secondaryColor = MarginTheme.secondaryText(isDark: isDark)
        disclosure.contentTintColor = secondaryColor
        titleField.isSelectable = !expandable
        titleField.isEditable = !expandable
        if reuse {
            for (index, block) in blocks.enumerated() {
                sessionButtons[index].contentTintColor = secondaryColor
                configureCheck(sessionChecks[index], completed: block.isCompleted)
            }
            return
        }

        // Hide excess pooled controls instead of destroying & recreating AutoLayout constraints.
        if blocks.count < sessionButtons.count {
            for index in blocks.count..<sessionButtons.count {
                sessionButtons[index].isHidden = true
                sessionChecks[index].isHidden = true
            }
        }
        guard !blocks.isEmpty else { return }

        let (date, time) = Self.sessionFormatters(for: calendar)
        for (index, block) in blocks.enumerated() {
            let button: NSButton
            let check: NSButton
            if index < sessionButtons.count {
                button = sessionButtons[index]
                check = sessionChecks[index]
            } else {
                let newButton = CursorButton(cursor: .pointingHand)
                newButton.wantsLayer = true
                newButton.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
                newButton.isBordered = false
                newButton.alignment = .left
                newButton.lineBreakMode = .byTruncatingTail
                newButton.tag = index
                newButton.target = self
                newButton.action = #selector(revealSession(_:))
                newButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                cardView.addSubview(newButton)
                newButton.leading(equalTo: cardView, constant: 52)
                newButton.trailing(equalTo: cardView, constant: -6)
                newButton.top(equalTo: cardView, constant: Self.headerHeight - 2 + CGFloat(index) * Self.sessionHeight)
                newButton.height(equalTo: Self.sessionHeight - 2)
                sessionButtons.append(newButton)
                button = newButton

                let newCheck = CursorButton(cursor: .pointingHand)
                newCheck.wantsLayer = true
                newCheck.isBordered = false
                newCheck.tag = index
                newCheck.target = self
                newCheck.action = #selector(toggleSession(_:))
                cardView.addSubview(newCheck)
                newCheck.leading(equalTo: cardView, constant: 32)
                newCheck.size(equalTo: 18)
                newCheck.centerYAnchor.constraint(equalTo: newButton.centerYAnchor).isActive = true
                sessionChecks.append(newCheck)
                check = newCheck
            }

            let start = date.string(from: block.startDate) + "   " + time.string(from: block.startDate)
            let endDay = calendar.isDate(block.startDate, inSameDayAs: block.endDate) ? "" : date.string(from: block.endDate) + " "
            let title = start + "–" + endDay + time.string(from: block.endDate)
            button.title = title
            button.toolTip = title + "  ·  " + WorkspaceViewModel.formattedDuration(block.endDate.timeIntervalSince(block.startDate))
            button.contentTintColor = secondaryColor
            configureCheck(check, completed: block.isCompleted)
        }
    }

    @objc private func handleDisclosure() { onDisclosure?() }

    private func configureCheck(_ check: NSButton, completed: Bool) {
        check.image = completed ? Self.sessionCheckedImage : Self.sessionUncheckedImage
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

        checkboxButton.image = completed ? Self.checkboxCheckedImage : Self.checkboxUncheckedImage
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
        let nextCompleted = !task.isCompleted
        lastAnimatedToggle = (task.id, nextCompleted)
        animateCompletion()
        onToggleCompleted?(nextCompleted)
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
