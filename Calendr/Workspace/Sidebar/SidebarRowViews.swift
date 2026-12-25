//
//  SidebarRowViews.swift
//  Calendr
//

import AppKit
import QuartzCore
import RxSwift

extension NSPasteboard.PasteboardType {
    static let marginTaskIds = NSPasteboard.PasteboardType("com.margin.workspace.task-ids")
}

enum SidebarRowMetrics {
    static let rowHeight: CGFloat = 30
    static let cornerRadius: CGFloat = 8
    static let horizontalInset: CGFloat = 10
    static let iconPointSize: CGFloat = 12.5
    static let iconWidth: CGFloat = 18
    static let itemSpacing: CGFloat = 10
}

enum ListRowMetrics {
    static let height: CGFloat = 26
    static let maxVisibleRows = 4
}

final class QuickCaptureField: NSTextField {
    var onFocus: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        onFocus?()
        super.mouseDown(with: event)
    }
}

final class QuickCaptureBox: NSView {
    weak var field: QuickCaptureField?

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point), let field else { return nil }
        return hit === field || hit.isDescendant(of: field) ? hit : self
    }

    override func mouseDown(with event: NSEvent) {
        if let field, window?.makeFirstResponder(field) == true {
            field.onFocus?()
        }
    }
}

final class TaskSelectionRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        NSColor.controlAccentColor.withAlphaComponent(0.20).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 0), xRadius: 7, yRadius: 7).fill()
    }
}

// MARK: - Sidebar Subviews

final class WorkspaceSidebarRootView: NSView {
    var onAppearanceChanged: (() -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onAppearanceChanged?()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChanged?()
    }
}

final class SidebarMenuButton: CursorButton {
    override func mouseDown(with event: NSEvent) {
        guard !MarginMotion.reduceMotionEnabled else {
            super.mouseDown(with: event)
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = MarginMotion.press.duration
            context.timingFunction = MarginMotion.press.mediaTiming
            animator().alphaValue = 0.62
        }
        super.mouseDown(with: event)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = MarginMotion.hover.duration
            context.timingFunction = MarginMotion.hover.mediaTiming
            animator().alphaValue = 1
        }
    }
}

final class SidebarBucketRow: NSView {

    var onClick: (() -> Void)?

    var isSelected: Bool = false {
        didSet {
            if isSelected != oldValue {
                if MarginMotion.canAnimate(in: self) {
                    let fade = CATransition()
                    fade.type = .fade
                    fade.duration = MarginMotion.selection.duration
                    fade.timingFunction = MarginMotion.selection.mediaTiming
                    layer?.add(fade, forKey: "selection")
                }
                applyTheme(isDark: MarginTheme.isDark(effectiveAppearance))
            }
        }
    }

    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "0")
    private var isHovered = false

    init(iconName: String, title: String) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = SidebarRowMetrics.cornerRadius

        iconView.image = NSImage(systemSymbolName: iconName, accessibilityDescription: title)?
            .withSymbolConfiguration(.init(pointSize: SidebarRowMetrics.iconPointSize, weight: .medium))
        iconView.imageScaling = .scaleNone
        iconView.imageAlignment = .alignCenter
        iconView.width(equalTo: SidebarRowMetrics.iconWidth)
        iconView.setContentHuggingPriority(.required, for: .horizontal)

        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: 13, weight: .medium)

        countLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        countLabel.alignment = .right

        let stack = NSStackView(views: [iconView, titleLabel, .spacer, countLabel])
            .with(spacing: SidebarRowMetrics.itemSpacing)
            .with(alignment: .centerY)
        addSubview(stack)
        stack.center(in: self, orientation: .vertical)
        stack.leading(equalTo: self, constant: SidebarRowMetrics.horizontalInset)
        stack.trailing(equalTo: self, constant: -SidebarRowMetrics.horizontalInset)
        height(equalTo: SidebarRowMetrics.rowHeight)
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
        applyTheme(isDark: MarginTheme.isDark(effectiveAppearance))
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        applyTheme(isDark: MarginTheme.isDark(effectiveAppearance))
    }

    override func mouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if bounds.contains(pt) {
            onClick?()
        }
    }

    func setCount(_ count: Int) {
        countLabel.stringValue = "\(count)"
    }

    func applyTheme(isDark: Bool) {
        // The shared pill owns the selected background so it can slide.
        let background = !isSelected && isHovered
            ? MarginTheme.nestedOverlay(isDark: isDark, alpha: 0.05) : NSColor.clear
        MarginMotion.fill(layer, with: background, timing: MarginMotion.hover, animated: MarginMotion.canAnimate(in: self))
        if isSelected {
            iconView.contentTintColor = MarginTheme.primaryText(isDark: isDark)
            titleLabel.textColor = MarginTheme.primaryText(isDark: isDark)
            countLabel.textColor = MarginTheme.primaryText(isDark: isDark).withAlphaComponent(0.85)
        } else {
            iconView.contentTintColor = MarginTheme.secondaryText(isDark: isDark)
            titleLabel.textColor = MarginTheme.secondaryText(isDark: isDark)
            countLabel.textColor = MarginTheme.subtleText(isDark: isDark)
        }
    }
}

final class SidebarListTable: NSTableView, NSTableViewDataSource, NSTableViewDelegate {
    private static let listType = NSPasteboard.PasteboardType("com.margin.workspace.list-id")
    private var rows: [ListFilterRow] = []
    var onMove: ((UUID, Int) -> Bool)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let column = NSTableColumn(identifier: .init("WorkspaceList"))
        column.resizingMask = .autoresizingMask
        addTableColumn(column)
        style = .plain
        headerView = nil
        intercellSpacing = .zero
        rowHeight = ListRowMetrics.height
        backgroundColor = .clear
        selectionHighlightStyle = .none
        delegate = self
        dataSource = self
        target = self
        action = #selector(selectList)
        registerForDraggedTypes([Self.listType])
        setDraggingSourceOperationMask(.move, forLocal: true)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func display(_ updated: [ListFilterRow]) {
        guard !rows.elementsEqual(updated, by: { $0 === $1 }) else { return }
        let oldIDs = rows.map { ObjectIdentifier($0) }
        let newIDs = updated.map { ObjectIdentifier($0) }
        if oldIDs.isEmpty || newIDs.isEmpty {
            rows = updated
            reloadData()
            return
        }
        let diff = newIDs.difference(from: oldIDs).inferringMoves()
        var removed = IndexSet()
        var inserted = IndexSet()
        var moves: [(from: Int, to: Int)] = []
        for change in diff {
            switch change {
            case .remove(let offset, _, let associated):
                if let to = associated {
                    moves.append((offset, to))
                } else {
                    removed.insert(offset)
                }
            case .insert(let offset, _, let associated):
                if associated == nil {
                    inserted.insert(offset)
                }
            }
        }
        let animated = MarginMotion.canAnimate(in: self)
        if moves.count == 1 && removed.isEmpty && inserted.isEmpty {
            let move = moves[0]
            NSAnimationContext.runAnimationGroup { context in
                context.duration = animated ? MarginMotion.selection.duration : 0
                context.timingFunction = MarginMotion.selection.mediaTiming
                beginUpdates()
                rows = updated
                moveRow(at: move.from, to: move.to)
                endUpdates()
            }
        } else if moves.isEmpty {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = animated ? MarginMotion.selection.duration : 0
                context.timingFunction = MarginMotion.selection.mediaTiming
                beginUpdates()
                rows = updated
                if !removed.isEmpty { removeRows(at: removed, withAnimation: animated ? .effectFade : []) }
                if !inserted.isEmpty { insertRows(at: inserted, withAnimation: animated ? .effectFade : []) }
                endUpdates()
            }
        } else {
            rows = updated
            reloadData()
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        rows[safe: row]
    }

    @objc private func selectList() {
        if rows.indices.contains(clickedRow) { rows[clickedRow].onTap?() }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let index = row(at: convert(event.locationInWindow, from: nil))
        return rows.indices.contains(index) ? rows[index].menu : nil
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard let list = rows[safe: row]?.list else { return nil }
        let item = NSPasteboardItem()
        item.setString(list.id.uuidString, forType: Self.listType)
        return item
    }

    private func source(_ info: NSDraggingInfo, insertion: Int) -> UUID? {
        guard (0...rows.count).contains(insertion), info.draggingSource as? NSTableView === self,
              let raw = info.draggingPasteboard.string(forType: Self.listType),
              let id = UUID(uuidString: raw), let from = rows.firstIndex(where: { $0.list.id == id }),
              insertion != from, insertion != from + 1 else { return nil }
        let boundary = rows.prefix(while: { $0.list.isPinned }).count
        return (rows[from].list.isPinned ? insertion <= boundary : insertion >= boundary) ? id : nil
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
        var insertion = row
        if operation == .on, rows.indices.contains(row),
           convert(info.draggingLocation, from: nil).y > rect(ofRow: row).midY { insertion += 1 }
        guard source(info, insertion: insertion) != nil else { return [] }
        setDropRow(insertion, dropOperation: .above)
        return .move
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
                   dropOperation: NSTableView.DropOperation) -> Bool {
        guard let id = source(info, insertion: row) else { return false }
        return onMove?(id, row) ?? false
    }
}

final class ListFilterRow: NSView, NSMenuDelegate {

    private static let pinImage: NSImage? = NSImage(
        systemSymbolName: "pin.fill",
        accessibilityDescription: Strings.Workspace.pinList
    )?.withSymbolConfiguration(.init(pointSize: 10, weight: .medium))

    private static let presetColorSwatches: [(name: String, hex: String, image: NSImage)] =
        MarginTheme.presetPaletteHexes.map { preset in
            let image = NSImage(size: NSSize(width: 14, height: 14), flipped: false) { rect in
                (MarginTheme.color(fromHex: preset.hex) ?? .systemBlue).setFill()
                NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
                return true
            }
            return (preset.name, preset.hex, image)
        }

    var onTap: (() -> Void)?
    var onRename: ((String) -> Void)?
    var onChangeColor: ((String) -> Void)?
    var onDelete: (() -> Void)?

    var onTogglePin: (() -> Void)?
    private let pinItem = NSMenuItem()
    private let pinIcon = NSImageView()
    private let colorMenu = NSMenu()
    private var didBuildColorMenu = false
    fileprivate private(set) var list: WorkspaceListItem
    private let countLabel = NSTextField(labelWithString: "")
    private let dot = NSView()
    private let label = NSTextField(labelWithString: "")

    private struct RenderState: Equatable {
        let count: Int
        let list: WorkspaceListItem
        let isSelected: Bool
        let isDark: Bool
    }
    private var lastRenderState: RenderState?

    func update(count: Int, list: WorkspaceListItem, isSelected: Bool, isDark: Bool) {
        let nextState = RenderState(count: count, list: list, isSelected: isSelected, isDark: isDark)
        guard nextState != lastRenderState else { return }
        lastRenderState = nextState

        self.list = list
        updatePin()
        let accent = MarginTheme.readableAccent(list.color, isDark: isDark)
        label.stringValue = list.title
        label.font = .systemFont(ofSize: 12.5, weight: isSelected ? .semibold : .medium)
        label.textColor = MarginTheme.primaryText(isDark: isDark)
        countLabel.stringValue = String(count)
        countLabel.textColor = MarginTheme.secondaryText(isDark: isDark)
        let fill = isSelected ? MarginTheme.blockFill(accent: accent, isDark: isDark, isHovered: true) : NSColor.clear
        let animate = MarginMotion.canAnimate(in: self)
        MarginMotion.fill(layer, with: fill, timing: MarginMotion.selection, animated: animate)
        MarginMotion.fill(dot.layer, with: accent, timing: MarginMotion.selection, animated: animate)
    }

    init(count: Int, list: WorkspaceListItem, isSelected: Bool, isDark: Bool) {
        self.list = list
        self.lastRenderState = RenderState(count: count, list: list, isSelected: isSelected, isDark: isDark)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 6
        height(equalTo: ListRowMetrics.height)

        let accent = MarginTheme.readableAccent(list.color, isDark: isDark)
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3.5
        dot.layer?.backgroundColor = accent.cgColor
        dot.size(equalTo: 7)

        label.stringValue = list.title
        label.font = .systemFont(ofSize: 12.5, weight: isSelected ? .semibold : .medium)
        label.textColor = MarginTheme.primaryText(isDark: isDark)
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        countLabel.stringValue = String(count)
        countLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        countLabel.textColor = MarginTheme.secondaryText(isDark: isDark)
        countLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        layer?.backgroundColor = isSelected
            ? MarginTheme.blockFill(accent: accent, isDark: isDark, isHovered: true).cgColor
            : NSColor.clear.cgColor
        pinIcon.image = Self.pinImage
        pinIcon.contentTintColor = .secondaryLabelColor
        updatePin()
        let stack = NSStackView(views: [dot, label, .spacer, pinIcon, countLabel]).with(spacing: 10).with(alignment: .centerY)
        addSubview(stack)
        stack.edges(equalTo: self, margins: .init(horizontal: 10, vertical: 4))

        let menu = NSMenu()
        pinItem.action = #selector(togglePin)
        pinItem.target = self
        menu.addItem(pinItem)
        let renameItem = NSMenuItem(title: Strings.Workspace.renameList, action: #selector(handleRename), keyEquivalent: "")
        renameItem.target = self
        menu.addItem(renameItem)

        colorMenu.delegate = self
        let colorParent = NSMenuItem(title: Strings.Workspace.changeColor, action: nil, keyEquivalent: "")
        colorParent.submenu = colorMenu
        menu.addItem(colorParent)

        menu.addItem(.separator())
        let delItem = NSMenuItem(title: Strings.Workspace.deleteList, action: #selector(handleDelete), keyEquivalent: "")
        delItem.target = self
        menu.addItem(delItem)
        self.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === colorMenu, !didBuildColorMenu else { return }
        didBuildColorMenu = true
        for preset in Self.presetColorSwatches {
            let item = NSMenuItem(title: preset.name, action: #selector(handleColor(_:)), keyEquivalent: "")
            item.image = preset.image
            item.representedObject = preset.hex
            item.target = self
            colorMenu.addItem(item)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func updatePin() {
        pinIcon.isHidden = !list.isPinned
        pinItem.title = list.isPinned ? Strings.Workspace.unpinList : Strings.Workspace.pinList
    }

    @objc private func togglePin() { onTogglePin?() }

    @objc private func handleRename() {
        let alert = NSAlert()
        alert.messageText = Strings.Workspace.renameList
        let field = NSTextField(string: list.title)
        field.frame = NSRect(x: 0, y: 0, width: 220, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: Strings.Workspace.save)
        alert.addButton(withTitle: Strings.Workspace.cancel)
        alert.window.initialFirstResponder = field
        if alert.runModal() == .alertFirstButtonReturn {
            let updated = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !updated.isEmpty { onRename?(updated) }
        }
    }

    @objc private func handleColor(_ sender: NSMenuItem) {
        if let hex = sender.representedObject as? String {
            onChangeColor?(hex)
        }
    }

    @objc private func handleDelete() {
        onDelete?()
    }
}
