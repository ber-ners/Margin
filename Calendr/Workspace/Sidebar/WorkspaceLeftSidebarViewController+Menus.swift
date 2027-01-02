//
//  WorkspaceLeftSidebarViewController+Menus.swift
//  Calendr
//

import AppKit
import QuartzCore
import RxSwift

// MARK: - Context Menu for Task Row

extension WorkspaceLeftSidebarViewController: NSMenuDelegate {

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let row = tableView.clickedRow
        guard row >= 0, row < currentTasks.count else { return }
        let task = currentTasks[row]

        let toggleItem = NSMenuItem(
            title: task.isCompleted ? Strings.Workspace.markIncomplete : Strings.Workspace.markComplete,
            action: #selector(contextToggleTask(_:)),
            keyEquivalent: ""
        )
        toggleItem.representedObject = task
        toggleItem.target = self
        menu.addItem(toggleItem)

        let schedule = NSMenuItem(title: Strings.Workspace.multipleDays, action: #selector(scheduleAcrossDays(_:)), keyEquivalent: "")
        schedule.target = self
        schedule.representedObject = task
        menu.addItem(schedule)

        let repeatMenu = NSMenu()
        let repeatOptions: [(String, LocalRecurrenceRule?)] = [
            (Strings.Recurrence.never, nil),
            (Strings.Recurrence.daily, .daily),
            (Strings.Recurrence.weekdays, .weekdays),
            (Strings.Recurrence.weekly, .weekly),
            (Strings.Recurrence.monthly, .monthly)
        ]
        for (title, rule) in repeatOptions {
            let item = NSMenuItem(title: title, action: #selector(contextSetRecurrence(_:)), keyEquivalent: "")
            item.representedObject = (task.id, rule)
            item.state = task.recurrenceRule?.frequency == rule?.frequency ? .on : .off
            item.target = self
            repeatMenu.addItem(item)
        }
        let repeatItem = NSMenuItem(title: Strings.Recurrence.repeatTitle, action: nil, keyEquivalent: "")
        repeatItem.submenu = repeatMenu
        menu.addItem(repeatItem)

        let listMenu = NSMenu()
        for list in currentLists {
            let item = NSMenuItem(title: list.title, action: #selector(contextAssignList(_:)), keyEquivalent: "")
            item.representedObject = (task.id, list.id)
            item.state = list.id == task.listId ? .on : .off
            item.target = self
            listMenu.addItem(item)
        }
        let assignItem = NSMenuItem(title: Strings.Workspace.moveToList, action: nil, keyEquivalent: "")
        assignItem.submenu = listMenu
        menu.addItem(assignItem)

        if onAskAI != nil {
            menu.addItem(.separator())

            let askAIItem = NSMenuItem(
                title: Strings.AgentChat.workspaceAskAI,
                action: #selector(contextAskAI(_:)),
                keyEquivalent: ""
            )
            askAIItem.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: Strings.AgentChat.workspaceAskAI)
            askAIItem.representedObject = task
            askAIItem.target = self
            menu.addItem(askAIItem)

            if !(task.notes?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
                let resumeAIItem = NSMenuItem(
                    title: Strings.AgentChat.workspaceResumeAI,
                    action: #selector(contextResumeAI(_:)),
                    keyEquivalent: ""
                )
                resumeAIItem.image = NSImage(systemSymbolName: "arrow.uturn.forward.circle", accessibilityDescription: Strings.AgentChat.workspaceResumeAI)
                resumeAIItem.representedObject = task
                resumeAIItem.target = self
                menu.addItem(resumeAIItem)
            }
        }

        menu.addItem(.separator())

        let deleteItem = NSMenuItem(title: Strings.Workspace.deleteTask, action: #selector(contextDeleteTask(_:)), keyEquivalent: "")
        deleteItem.representedObject = task.id
        deleteItem.target = self
        menu.addItem(deleteItem)
    }

    @objc private func scheduleAcrossDays(_ sender: NSMenuItem) {
        guard let task = sender.representedObject as? WorkspaceTaskItem else { return }
        let calendar = viewModel.dateProvider.calendar
        let date = (try? viewModel.focusDate.value()) ?? viewModel.dateProvider.now
        let start = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: date) ?? date
        let minutes = UserDefaults.standard.integer(forKey: "workspace.dropMinutes")
        let editor = TaskSessionEditor(calendar: calendar, start: start, minutes: (5...1440).contains(minutes) ? minutes : 60)
        let alert = NSAlert()
        alert.messageText = task.title
        alert.informativeText = Strings.Workspace.dayHint
        alert.accessoryView = editor
        alert.addButton(withTitle: Strings.Workspace.save)
        alert.addButton(withTitle: Strings.Workspace.cancel)
        while alert.runModal() == .alertFirstButtonReturn {
            guard let plan = WorkspaceViewModel.sessionPlan(task: task, sessions: editor.sessions),
                  let first = plan.first else {
                alert.informativeText = Strings.Workspace.dayError
                continue
            }
            guard viewModel.scheduleTasks(plan) else {
                alert.informativeText = Strings.Workspace.dayFailed
                continue
            }
            viewModel.navigate(bucket: .scheduled, date: first.startDate)
            if plan.contains(where: { calendar.isDateInWeekend($0.startDate) }) {
                viewModel.showWeekend.onNext(true)
            }
            return
        }
    }

    @objc private func contextToggleTask(_ sender: NSMenuItem) {
        guard let task = sender.representedObject as? WorkspaceTaskItem else { return }
        viewModel.toggleTaskCompleted(id: task.id, isCompleted: !task.isCompleted)
    }

    @objc private func contextSetRecurrence(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? (UUID, LocalRecurrenceRule?) else { return }
        viewModel.setTaskRecurrence(id: pair.0, rule: pair.1)
    }

    @objc private func contextAssignList(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? (UUID, UUID) else { return }
        do {
            try viewModel.dataProvider.tryUpdateTask(id: pair.0, title: nil, notes: nil, listId: pair.1, dueDate: nil)
        } catch { viewModel.reportPersistenceError(error) }
    }

    @objc private func contextAskAI(_ sender: NSMenuItem) {
        guard let task = sender.representedObject as? WorkspaceTaskItem else { return }
        onAskAI?(task, false)
    }

    @objc private func contextResumeAI(_ sender: NSMenuItem) {
        guard let task = sender.representedObject as? WorkspaceTaskItem else { return }
        onAskAI?(task, true)
    }

    @objc private func contextDeleteTask(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        do { try viewModel.dataProvider.tryDeleteTask(id: id) }
        catch { viewModel.reportPersistenceError(error) }
    }
}
