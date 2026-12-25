//
//  FocusStatusItemController.swift
//  Calendr
//
//  Dedicated menu bar live countdown capsule for Margin's Flow Focus Engine.
//  Visible only while a focus, overflow, or break timer is active (and when enabled),
//  leaving the menu bar uncluttered when idle.
//  Public macOS APIs only.
//

import AppKit
import RxSwift

final class FocusStatusItemController: NSObject {

    var onOpenWorkspace: (() -> Void)?
    var onOpenRetroactiveLog: (() -> Void)?
    var onToggleDesktopSticky: (() -> Void)?
    var isDesktopStickyEnabled: (() -> Bool)?

    private let statusItem: NSStatusItem
    private let pomodoroTimer: PomodoroTimer
    private let isEnabled: Observable<Bool>
    private let disposeBag = DisposeBag()
    private var latestSnapshot: PomodoroSnapshot?

    init(
        pomodoroTimer: PomodoroTimer,
        isEnabled: Observable<Bool>,
        scheduler: SchedulerType = MainScheduler.instance
    ) {
        self.pomodoroTimer = pomodoroTimer
        self.isEnabled = isEnabled
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.statusItem.autosaveName = StatusItemName.focus
        self.statusItem.isVisible = false
        super.init()

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(handleStatusItemClick)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imagePosition = .imageLeading
            button.setAccessibilityLabel(Strings.EdgeDock.Pomodoro.title)
        }

        Observable
            .combineLatest(isEnabled.distinctUntilChanged(), pomodoroTimer.state)
            .observe(on: scheduler)
            .subscribe(onNext: { [weak self] enabled, snapshot in
                self?.apply(enabled: enabled, snapshot: snapshot)
            })
            .disposed(by: disposeBag)
    }

    deinit {
        NSStatusBar.system.removeStatusItem(statusItem)
    }

    static func capsuleTitle(for snapshot: PomodoroSnapshot) -> String {
        let clock = snapshot.formattedClockText
        if let title = snapshot.taskTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
           !title.isEmpty, !snapshot.isBreak {
            let clipped = title.count > 14 ? String(title.prefix(13)) + "…" : title
            return "\(clock) · \(clipped)"
        }
        return clock
    }

    static func shouldShowCapsule(enabled: Bool, snapshot: PomodoroSnapshot) -> Bool {
        enabled && snapshot.hasActiveActivity
    }

    private func apply(enabled: Bool, snapshot: PomodoroSnapshot) {
        latestSnapshot = snapshot
        let visible = Self.shouldShowCapsule(enabled: enabled, snapshot: snapshot)
        if statusItem.isVisible != visible {
            statusItem.isVisible = visible
        }
        guard visible, let button = statusItem.button else { return }

        let titleText = Self.capsuleTitle(for: snapshot)
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        button.attributedTitle = NSAttributedString(
            string: " " + titleText,
            attributes: [.font: font]
        )

        let dotColor: NSColor
        if snapshot.isBreak {
            dotColor = .systemTeal
        } else if snapshot.isOverflowing {
            dotColor = .systemOrange
        } else if snapshot.isRunning {
            dotColor = MarginTheme.pomodoroGreen
        } else {
            dotColor = .secondaryLabelColor
        }
        button.image = Self.makeIndicatorDot(color: dotColor, isPulsing: snapshot.isRunning)
        button.toolTip = "\(snapshot.statusText) · \(snapshot.formattedClockText)"
    }

    private static func makeIndicatorDot(color: NSColor, isPulsing: Bool) -> NSImage {
        let size = NSSize(width: 10, height: 10)
        let image = NSImage(size: size, flipped: false) { rect in
            if isPulsing {
                color.withAlphaComponent(0.28).setFill()
                NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5)).fill()
            }
            color.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 2.2, dy: 2.2)).fill()
            return true
        }
        image.isTemplate = false
        return image
    }

    @objc private func handleStatusItemClick() {
        guard let button = statusItem.button else { return }
        let menu = buildMenu()
        statusItem.menu = menu
        button.performClick(nil)
        statusItem.menu = nil
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        let snapshot = latestSnapshot

        if let snapshot {
            let header = NSMenuItem(
                title: "\(snapshot.statusText) · \(snapshot.formattedClockText)",
                action: nil,
                keyEquivalent: ""
            )
            header.isEnabled = false
            menu.addItem(header)

            if let taskTitle = snapshot.taskTitle, !taskTitle.isEmpty {
                let taskItem = NSMenuItem(title: taskTitle, action: nil, keyEquivalent: "")
                taskItem.isEnabled = false
                menu.addItem(taskItem)
            }
            menu.addItem(.separator())

            if snapshot.isBreak {
                let toggle = NSMenuItem(
                    title: snapshot.isRunning ? Strings.EdgeDock.Pomodoro.pause : Strings.EdgeDock.Pomodoro.resume,
                    action: #selector(handleToggle),
                    keyEquivalent: ""
                )
                toggle.target = self
                menu.addItem(toggle)

                let skip = NSMenuItem(
                    title: Strings.FocusEngine.skipBreak,
                    action: #selector(handleSkipBreak),
                    keyEquivalent: ""
                )
                skip.target = self
                menu.addItem(skip)
            } else {
                let toggleTitle: String = if snapshot.hasPendingSave {
                    Strings.EdgeDock.Pomodoro.retrySave
                } else if snapshot.isRunning {
                    Strings.EdgeDock.Pomodoro.pause
                } else if snapshot.hasSession {
                    Strings.EdgeDock.Pomodoro.resume
                } else {
                    Strings.EdgeDock.Pomodoro.start
                }
                let toggle = NSMenuItem(title: toggleTitle, action: #selector(handleToggle), keyEquivalent: "")
                toggle.target = self
                menu.addItem(toggle)

                if snapshot.hasSession {
                    let finish = NSMenuItem(
                        title: Strings.FocusEngine.finishSession,
                        action: #selector(handleFinish),
                        keyEquivalent: ""
                    )
                    finish.target = self
                    menu.addItem(finish)
                }
            }

            // Overflow toggle
            let overflow = NSMenuItem(
                title: Strings.FocusEngine.overflowMode,
                action: #selector(handleToggleOverflow),
                keyEquivalent: ""
            )
            overflow.target = self
            overflow.state = snapshot.overflowEnabled ? .on : .off
            menu.addItem(overflow)

            // Ambient sound submenu
            let ambientItem = NSMenuItem(title: Strings.FocusEngine.ambientSound, action: nil, keyEquivalent: "")
            let ambientMenu = NSMenu()
            for sound in FocusAmbientSound.allCases {
                let item = NSMenuItem(
                    title: sound.localizedTitle,
                    action: #selector(handleSelectAmbient(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = sound.rawValue
                item.state = snapshot.ambientSound == sound ? .on : .off
                ambientMenu.addItem(item)
            }
            ambientItem.submenu = ambientMenu
            menu.addItem(ambientItem)
        }

        menu.addItem(.separator())

        let logItem = NSMenuItem(
            title: Strings.FocusEngine.retroactiveLogTitle,
            action: #selector(handleRetroactiveLog),
            keyEquivalent: ""
        )
        logItem.target = self
        menu.addItem(logItem)

        if let isSticky = isDesktopStickyEnabled {
            let stickyItem = NSMenuItem(
                title: Strings.DesktopSticky.title,
                action: #selector(handleToggleDesktopSticky),
                keyEquivalent: ""
            )
            stickyItem.target = self
            stickyItem.state = isSticky() ? .on : .off
            menu.addItem(stickyItem)
        }

        let openWorkspace = NSMenuItem(
            title: Strings.DesktopSticky.openWorkspace,
            action: #selector(handleOpenWorkspace),
            keyEquivalent: ""
        )
        openWorkspace.target = self
        menu.addItem(openWorkspace)

        return menu
    }

    @objc private func handleToggle() { pomodoroTimer.toggle() }
    @objc private func handleFinish() { pomodoroTimer.reset() }
    @objc private func handleSkipBreak() { pomodoroTimer.skipBreak() }
    @objc private func handleToggleOverflow() {
        pomodoroTimer.setOverflowEnabled(!pomodoroTimer.currentSettings.overflowEnabled)
    }
    @objc private func handleSelectAmbient(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let sound = FocusAmbientSound(rawValue: raw) else { return }
        pomodoroTimer.setAmbientSound(sound)
    }
    @objc private func handleRetroactiveLog() { onOpenRetroactiveLog?() }
    @objc private func handleToggleDesktopSticky() { onToggleDesktopSticky?() }
    @objc private func handleOpenWorkspace() { onOpenWorkspace?() }
}
