//
//  FocusAutomationBridge.swift
//  Calendr
//
//  Coordinates Focus Engine side effects strictly via public macOS APIs:
//  - Optional Apple Shortcuts execution when focus starts/ends (e.g. toggling
//    macOS System Focus Mode via a user-configured Shortcut)
//  - Gentle local chime when a focus goal or break concludes
//

import AppKit
import Foundation
import RxSwift

protocol FocusShortcutRunning: AnyObject {
    func runShortcut(named name: String)
}

final class SystemFocusShortcutRunner: FocusShortcutRunning {
    func runShortcut(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        DispatchQueue.global(qos: .utility).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            process.arguments = ["run", "--", trimmed]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
            } catch {
                NSLog("Margin focus shortcut '%@' failed: %@", trimmed, error.localizedDescription)
            }
        }
    }
}

final class FocusAutomationBridge {

    private let pomodoroTimer: PomodoroTimer
    private let localStorage: LocalStorageProvider
    private let shortcutRunner: FocusShortcutRunning
    private let playCompletionChime: (PomodoroPhase) -> Void
    private let disposeBag = DisposeBag()
    private var wasFocusing = false

    init(
        pomodoroTimer: PomodoroTimer,
        localStorage: LocalStorageProvider,
        shortcutRunner: FocusShortcutRunning = SystemFocusShortcutRunner(),
        scheduler: SchedulerType = MainScheduler.instance,
        playCompletionChime: @escaping (PomodoroPhase) -> Void = { _ in
            NSSound(named: NSSound.Name("Glass"))?.play()
        }
    ) {
        self.pomodoroTimer = pomodoroTimer
        self.localStorage = localStorage
        self.shortcutRunner = shortcutRunner
        self.playCompletionChime = playCompletionChime

        pomodoroTimer.onPhaseCompleted = { [weak self] phase in
            self?.playCompletionChime(phase)
        }

        pomodoroTimer.state
            .observe(on: scheduler)
            .subscribe(onNext: { [weak self] snapshot in
                self?.handleState(snapshot)
            })
            .disposed(by: disposeBag)
    }

    func stop() {
        if wasFocusing {
            wasFocusing = false
            let endName = localStorage.pomodoroEndShortcut.trimmingCharacters(in: .whitespacesAndNewlines)
            if !endName.isEmpty {
                shortcutRunner.runShortcut(named: endName)
            }
        }
    }

    private func handleState(_ snapshot: PomodoroSnapshot) {
        let isActivelyFocusing = snapshot.phase == .focus && snapshot.isRunning

        if isActivelyFocusing && !wasFocusing {
            wasFocusing = true
            let startName = localStorage.pomodoroStartShortcut.trimmingCharacters(in: .whitespacesAndNewlines)
            if !startName.isEmpty {
                shortcutRunner.runShortcut(named: startName)
            }
        } else if !isActivelyFocusing && wasFocusing {
            wasFocusing = false
            let endName = localStorage.pomodoroEndShortcut.trimmingCharacters(in: .whitespacesAndNewlines)
            if !endName.isEmpty {
                shortcutRunner.runShortcut(named: endName)
            }
        }
    }
}
