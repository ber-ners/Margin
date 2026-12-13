//
//  WorkspaceLeftSidebarViewController+TableView.swift
//  Calendr
//

import AppKit
import QuartzCore
import RxSwift

// MARK: - NSTableViewDataSource & Delegate (Inline Edit, Reorder & Drag-to-Schedule)

extension WorkspaceLeftSidebarViewController: NSTableViewDataSource, NSTableViewDelegate {

    private func sessions(at row: Int) -> [WorkspaceTimeBlockItem] {
        guard schedules.indices.contains(row) else { return [] }
        return schedules[row].sessions
    }

    private func disclosureProgress(at row: Int) -> CGFloat {
        guard schedules.indices.contains(row) else { return 0 }
        let id = schedules[row].task.id
        if motionRunner.isAnimating("disclosure.\(id.uuidString)") {
            return expansionProgress[id] ?? 0
        }
        return expandedTaskIDs.contains(id) ? 1 : 0
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        let extra = CGFloat(sessions(at: row).count) * WorkspaceTaskRowView.sessionHeight * disclosureProgress(at: row)
        return WorkspaceTaskRowView.headerHeight + extra
    }

    @objc func toggleTaskRow() {
        let row = tableView.clickedRow >= 0 ? tableView.clickedRow : tableView.selectedRow
        guard schedules.indices.contains(row), tableView.numberOfSelectedRows <= 1,
              !NSEvent.modifierFlags.contains(.command), !NSEvent.modifierFlags.contains(.shift) else { return }
        let task = schedules[row].task
        viewModel.selectedCalendarItemId.onNext(nil)
        viewModel.linkedTaskID.onNext(task.id)
        toggleSessions(for: task.id)
    }

    private func toggleSessions(for id: UUID) {
        guard let row = schedules.firstIndex(where: { $0.task.id == id }), !schedules[row].sessions.isEmpty else { return }
        if !expandedTaskIDs.insert(id).inserted { expandedTaskIDs.remove(id) }

        let target: CGFloat = expandedTaskIDs.contains(id) ? 1 : 0
        let key = "disclosure.\(id.uuidString)"
        let from = expansionProgress[id] ?? (target == 1 ? 0 : 1)
        expansionProgress[id] = from
        let timing = MarginMotion.disclosure.remaining(
            from: from, to: target, animated: MarginMotion.canAnimate(in: view)
        )
        motionRunner.run(key, timing: timing, update: { [weak self] progress in
            guard let self else { return }
            expansionProgress[id] = MarginMotion.lerp(from, target, progress)
            guard let index = currentTasks.firstIndex(where: { $0.id == id }) else { return }
            NSAnimationContext.runAnimationGroup { context in
                // The motion runner already interpolates height. Avoid nested AppKit easing.
                context.duration = 0
                self.tableView.noteHeightOfRows(withIndexesChanged: IndexSet(integer: index))
                self.updateDisclosureCell(row: index)
            }
        }, completion: { [weak self] in
            guard let self else { return }
            expansionProgress[id] = nil
        })
    }

    private func updateDisclosureCell(row: Int) {
        guard let cell = tableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? WorkspaceTaskRowView else { return }
        cell.setDisclosureProgress(disclosureProgress(at: row))
    }

    @objc func renameTaskRow() {
        let row = tableView.clickedRow
        guard schedules.indices.contains(row),
              let cell = tableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? WorkspaceTaskRowView else { return }
        cell.beginRename()
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let id = NSUserInterfaceItemIdentifier("TaskSelectionRowView")
        let view = tableView.makeView(withIdentifier: id, owner: self) as? TaskSelectionRowView ?? TaskSelectionRowView()
        view.identifier = id
        return view
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        currentTasks.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < currentTasks.count else { return nil }
        let id = NSUserInterfaceItemIdentifier("WorkspaceTaskRowView")
        let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? WorkspaceTaskRowView) ?? WorkspaceTaskRowView(identifier: id)
        configure(cell, row: row)
        return cell
    }

    func configure(_ cell: WorkspaceTaskRowView, row: Int) {
        let task = currentTasks[row]
        let listColor = currentLists.first(where: { $0.id == task.listId })?.color ?? NSColor.systemBlue
        let isDark = MarginTheme.isDark(view.effectiveAppearance)

        cell.configure(task: task, accentColor: listColor, isDark: isDark)
        let rowSessions = sessions(at: row)
        cell.setSessions(rowSessions, expandable: !rowSessions.isEmpty,
                         calendar: viewModel.dateProvider.calendar)
        cell.setDisclosureProgress(disclosureProgress(at: row))
        cell.onDisclosure = { [weak self] in self?.toggleSessions(for: task.id) }
        cell.onReveal = { [weak self] block in self?.onRevealSession?(block) }
        cell.onToggleSession = { [weak self] block in self?.viewModel.toggleSessionCompleted(block) }
        cell.onToggleCompleted = { [weak self] completed in
            self?.viewModel.toggleTaskCompleted(id: task.id, isCompleted: completed)
        }
        cell.onCommitRename = { [weak self] newTitle in
            self?.viewModel.renameTask(id: task.id, title: newTitle)
        }
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard row < currentTasks.count else { return nil }
        let selected = tableView.selectedRowIndexes
        let ids: [UUID]
        if selected.contains(row) && selected.count > 1 {
            ids = selected.compactMap { $0 < currentTasks.count ? currentTasks[$0].id : nil }
        } else {
            ids = [currentTasks[row].id]
        }

        let item = NSPasteboardItem()
        let encoded = ids.map(\.uuidString).joined(separator: ",")
        item.setString(encoded, forType: .marginTaskIds)
        item.setString(currentTasks[row].title, forType: .string)
        return item
    }

    func tableView(
        _ tableView: NSTableView,
        validateDrop info: NSDraggingInfo,
        proposedRow row: Int,
        proposedDropOperation dropOperation: NSTableView.DropOperation
    ) -> NSDragOperation {
        if info.draggingPasteboard.types?.contains(.marginTimeBlockId) == true {
            tableView.setDropRow(-1, dropOperation: .on)
            return .move
        }
        if info.draggingPasteboard.types?.contains(.marginTaskIds) == true {
            if dropOperation == .on {
                tableView.setDropRow(row, dropOperation: .above)
            }
            return .move
        }
        return []
    }

    func tableView(
        _ tableView: NSTableView,
        acceptDrop info: NSDraggingInfo,
        row: Int,
        dropOperation: NSTableView.DropOperation
    ) -> Bool {
        let pb = info.draggingPasteboard

        if let blockIdString = pb.string(forType: .marginTimeBlockId),
           let blockId = UUID(uuidString: blockIdString) {
            viewModel.unscheduleTimeBlock(blockId: blockId)
            return true
        }

        if let rawIds = pb.string(forType: .marginTaskIds) {
            let movingIds = rawIds.split(separator: ",").compactMap { UUID(uuidString: String($0)) }
            guard !movingIds.isEmpty else { return false }
            let targetId = row < currentTasks.count ? currentTasks[row].id : nil
            viewModel.reorderVisibleTasks(movingIds: movingIds, beforeTargetId: targetId)
            return true
        }

        return false
    }
}
