import AppKit

struct WorkspaceTaskSchedule: Equatable {
    let task: WorkspaceTaskItem
    let sessions: [WorkspaceTimeBlockItem]

    static func group(
        tasks: [WorkspaceTaskItem], blocks: [WorkspaceTimeBlockItem], list: UUID?, showCompleted: Bool
    ) -> [Self] {
        let byTask = Dictionary(grouping: blocks, by: \.taskId)
        return tasks.filter { (list == nil || $0.listId == list) && (showCompleted || !$0.isCompleted) }
            .sorted {
                if $0.isCompleted != $1.isCompleted { return !$0.isCompleted }
                if $0.sortOrder != $1.sortOrder { return $0.sortOrder < $1.sortOrder }
                return $0.id.uuidString < $1.id.uuidString
            }
            .map { task in
                let sessions = (byTask[task.id] ?? []).sorted {
                    if $0.startDate != $1.startDate { return $0.startDate < $1.startDate }
                    return $0.id.uuidString < $1.id.uuidString
                }
                return Self(task: task, sessions: sessions)
            }
    }
}

final class WorkspaceTaskPanel: NSView, NSOutlineViewDataSource, NSOutlineViewDelegate {
    private final class TaskNode: NSObject {
        let task: WorkspaceTaskItem
        let children: [SessionNode]

        init(_ schedule: WorkspaceTaskSchedule) {
            task = schedule.task
            children = schedule.sessions.map(SessionNode.init)
        }
    }

    private final class SessionNode: NSObject {
        let block: WorkspaceTimeBlockItem
        init(_ block: WorkspaceTimeBlockItem) { self.block = block }
    }

    var onJump: ((WorkspaceTimeBlockItem) -> Void)?
    private let outline = NSOutlineView()
    private let header = NSTextField(labelWithString: Strings.Workspace.taskPanel)
    private let empty = NSTextField(labelWithString: Strings.Workspace.noTasks)
    private var nodes: [TaskNode] = []
    private var calendar = Calendar.current
    private var expanded = Set<UUID>()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.documentView = outline
        let column = NSTableColumn(identifier: .init("schedule"))
        column.resizingMask = .autoresizingMask
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        outline.headerView = nil
        outline.backgroundColor = .clear
        outline.style = .plain
        outline.indentationPerLevel = 12
        outline.intercellSpacing = NSSize(width: 0, height: 3)
        outline.delegate = self
        outline.dataSource = self
        outline.target = self
        outline.action = #selector(activateRow)
        outline.setDraggingSourceOperationMask(.copy, forLocal: true)
        outline.setAccessibilityLabel(Strings.Workspace.taskPanel)

        let line = NSBox()
        line.boxType = .separator
        header.font = .systemFont(ofSize: 13, weight: .semibold)
        empty.font = .systemFont(ofSize: 12)
        empty.textColor = .secondaryLabelColor
        for child in [line, header, scroll, empty] {
            child.translatesAutoresizingMaskIntoConstraints = false
            addSubview(child)
        }
        NSLayoutConstraint.activate([
            line.leadingAnchor.constraint(equalTo: leadingAnchor),
            line.topAnchor.constraint(equalTo: topAnchor),
            line.bottomAnchor.constraint(equalTo: bottomAnchor),
            line.widthAnchor.constraint(equalToConstant: 1),
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            header.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 10),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            empty.topAnchor.constraint(equalTo: scroll.topAnchor, constant: 18),
            empty.centerXAnchor.constraint(equalTo: centerXAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(_ schedules: [WorkspaceTaskSchedule], calendar: Calendar) {
        self.calendar = calendar
        for node in nodes where !node.children.isEmpty {
            if outline.isItemExpanded(node) { expanded.insert(node.task.id) }
            else { expanded.remove(node.task.id) }
        }
        nodes = schedules.map(TaskNode.init)
        header.stringValue = "\(Strings.Workspace.taskPanel)  ·  \(nodes.count)"
        empty.isHidden = !nodes.isEmpty
        outline.reloadData()
        for node in nodes where expanded.contains(node.task.id) && !node.children.isEmpty {
            outline.expandItem(node)
        }
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        if item == nil { return nodes.count }
        return (item as? TaskNode)?.children.count ?? 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        if let node = item as? TaskNode { return node.children[index] }
        return nodes[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? TaskNode)?.children.isEmpty == false
    }

    func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
        item is TaskNode ? 42 : 36
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("TaskScheduleCell")
        let cell = outlineView.makeView(withIdentifier: id, owner: self) as? ScheduleCell ?? ScheduleCell()
        cell.identifier = id
        if let node = item as? TaskNode {
            let duration = node.children.reduce(0.0) { $0 + $1.block.endDate.timeIntervalSince($1.block.startDate) }
            let detail = node.children.isEmpty ? Strings.Workspace.unscheduled :
                "\(node.children.count)  ·  \(WorkspaceViewModel.formattedDuration(duration))"
            cell.show(title: (node.task.isCompleted ? "✓ " : "") + node.task.title, detail: detail, isTask: true)
        } else if let node = item as? SessionNode {
            let block = node.block
            let date = DateFormatter(template: "yMMMdEEE", calendar: calendar).string(from: block.startDate)
            let range = WorkspaceViewModel.formattedTimeRange(start: block.startDate, end: block.endDate, calendar: calendar)
            let duration = WorkspaceViewModel.formattedDuration(block.endDate.timeIntervalSince(block.startDate))
            cell.show(title: date, detail: "\(range)  ·  \(duration)", isTask: false)
        }
        return cell
    }

    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        guard let task = (item as? TaskNode)?.task else { return nil }
        let writer = NSPasteboardItem()
        writer.setString(task.id.uuidString, forType: .marginTaskIds)
        writer.setString(task.title, forType: .string)
        return writer
    }

    @objc private func activateRow() {
        let row = outline.clickedRow >= 0 ? outline.clickedRow : outline.selectedRow
        guard row >= 0 else { return }
        let item = outline.item(atRow: row)
        if let node = item as? TaskNode {
            if outline.isItemExpanded(node) { outline.collapseItem(node) }
            else { outline.expandItem(node) }
        } else if let node = item as? SessionNode {
            onJump?(node.block)
        }
    }

    private final class ScheduleCell: NSTableCellView {
        let title = NSTextField(labelWithString: "")
        let detail = NSTextField(labelWithString: "")

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            detail.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
            detail.textColor = .secondaryLabelColor
            for label in [title, detail] {
                label.lineBreakMode = .byTruncatingTail
                label.translatesAutoresizingMaskIntoConstraints = false
                label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                addSubview(label)
                label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 3).isActive = true
                label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4).isActive = true
            }
            title.bottomAnchor.constraint(equalTo: centerYAnchor).isActive = true
            detail.topAnchor.constraint(equalTo: centerYAnchor, constant: 1).isActive = true
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        func show(title: String, detail: String, isTask: Bool) {
            self.title.font = .systemFont(ofSize: isTask ? 13 : 11.5, weight: isTask ? .semibold : .medium)
            self.title.stringValue = title
            self.detail.stringValue = detail
            toolTip = title + "\n" + detail
        }
    }
}
