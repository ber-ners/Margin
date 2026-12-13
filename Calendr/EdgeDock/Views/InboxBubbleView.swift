//
//  InboxBubbleView.swift
//  Calendr
//
//  Created for Margin Edge Dock (Phase 4).
//  Public macOS APIs only.
//

import AppKit

// Prototype Inbox surface retained for DEBUG previews only.
#if DEBUG

/// Self-contained display model for `InboxBubbleView` rows.
struct InboxRowModel: Equatable, Identifiable {
    let id: UUID
    let text: String
    let detectedURLs: [URL]
    let tags: [String]
    let createdAt: Date
    let isArchived: Bool
    let convertedKind: CaptureConversionKind?

    init(
        id: UUID,
        text: String,
        detectedURLs: [URL],
        tags: [String],
        createdAt: Date,
        isArchived: Bool,
        convertedKind: CaptureConversionKind? = nil
    ) {
        self.id = id
        self.text = text
        self.detectedURLs = detectedURLs
        self.tags = tags
        self.createdAt = createdAt
        self.isArchived = isArchived
        self.convertedKind = convertedKind
    }
}

typealias InboxDisplayItem = InboxRowModel

/// Non-activating `NSSearchField` that requests panel key focus on mouse down.
private final class EdgeDockBubbleSearchField: NSSearchField {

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
    }
}

/// Edge Dock `.inbox` module bubble view displaying local Quick Capture items,
/// search filtering, inline editing, URL/tag chips, and conversion actions.
final class InboxBubbleView: EdgeDockFlippedView, NSTextFieldDelegate, NSSearchFieldDelegate {

    var onFocusRequest: ((NSResponder) -> Void)?
    var onEscape: (() -> Void)?
    var onSearchQueryChange: ((String) -> Void)?
    var onAddItem: ((String) -> Bool)?
    var onUpdateItem: ((UUID, String) -> Void)?
    var onAttemptUpdateItem: ((UUID, String) -> Bool)?
    var onConvertToReminder: ((UUID) -> Void)?
    var onConvertToEvent: ((UUID) -> Void)?
    var onArchiveItem: ((UUID) -> Void)?
    var onRestoreItem: ((UUID) -> Void)?
    var onDeleteItem: ((UUID) -> Void)?
    var onPreferredHeightChange: (() -> Void)?

    var textInputResponder: NSResponder? { quickAddField }

    private var items: [InboxRowModel] = []
    private var archivedItems: [InboxRowModel] = []
    private var showingArchive = false
    private var editingItemID: UUID?
    private weak var editingField: EdgeDockBubbleTextField?
    private var emptyLabel: NSTextField?
    private var rowPrimaryLabels: [NSTextField] = []
    private var rowMutedLabels: [NSTextField] = []
    private var rowActionButtons: [NSButton] = []

    private var displayedItems: [InboxRowModel] {
        showingArchive ? archivedItems : items
    }

    private let rootStack = NSStackView(.vertical)
    private let titleLabel = NSTextField(labelWithString: Strings.Inbox.title)
    private let pendingBadge = EdgeDockBubbleUI.makeHeaderBadge(text: "0")
    private let filterSwitch = NSSegmentedControl(
        labels: [Strings.Inbox.pending, Strings.Inbox.archive],
        trackingMode: .selectOne,
        target: nil,
        action: nil
    )
    private let searchField = EdgeDockBubbleSearchField()
    private let separator = EdgeDockBubbleUI.makeSeparator()

    private let listDocumentView = EdgeDockFlippedView()
    private let itemsStack = NSStackView(.vertical)
    private lazy var scrollContainer = EdgeDockBubbleUI.makeScrollContainer(documentView: listDocumentView, maxHeight: 236)
    private let quickAddField = EdgeDockBubbleTextField()
    private let saveErrorLabel = NSTextField(wrappingLabelWithString: Strings.Inbox.saveFailed)

    private let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter
    }()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupView()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func refreshAppearance() {
        applyAppearance()
    }

    func preferredContentHeight(maxHeight: CGFloat) -> CGFloat {
        EdgeDockBubbleUI.preferredContentHeight(for: self, maxHeight: maxHeight)
    }

    func configure(
        items: [InboxRowModel],
        archivedItems: [InboxRowModel] = [],
        totalPendingCount: Int
    ) {
        let pendingText = "\(totalPendingCount)"
        guard items != self.items
            || archivedItems != self.archivedItems
            || pendingBadge.stringValue != pendingText else { return }
        self.items = items
        self.archivedItems = archivedItems
        if let editingItemID, !displayedItems.contains(where: { $0.id == editingItemID }) {
            self.editingItemID = nil
        }

        pendingBadge.stringValue = pendingText
        pendingBadge.setAccessibilityLabel(Strings.Inbox.pendingCaptures)
        pendingBadge.setAccessibilityValue(pendingText)
        rebuildRows()
        applyAppearance()
        invalidateIntrinsicContentSize()
    }

    func endEditing() {
        guard editingItemID != nil else { return }
        editingItemID = nil
        rebuildRows()
        applyAppearance()
    }

    // MARK: - NSTextFieldDelegate & NSSearchFieldDelegate

    func controlTextDidChange(_ obj: Notification) {
        guard let control = obj.object as? NSControl else { return }
        if control === searchField {
            searchQueryChanged()
        } else if control === quickAddField || control === editingField {
            setSaveErrorVisible(false)
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if control === quickAddField {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                let trimmed = textView.string.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return true }
                let saved = onAddItem?(trimmed) == true
                if saved {
                    textView.string = ""
                    quickAddField.stringValue = ""
                }
                setSaveErrorVisible(!saved)
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                onEscape?()
                return true
            }
            return false
        }

        if control === searchField {
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                if !searchField.stringValue.isEmpty {
                    textView.string = ""
                    searchField.stringValue = ""
                    searchQueryChanged()
                } else {
                    onEscape?()
                }
                return true
            }
            return false
        }

        if let editingID = editingItemID, control === editingField {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                let trimmed = textView.string.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    setSaveErrorVisible(false)
                    endEditing()
                    onPreferredHeightChange?()
                    return true
                }
                let saved: Bool
                if let onAttemptUpdateItem {
                    saved = onAttemptUpdateItem(editingID, trimmed)
                } else {
                    onUpdateItem?(editingID, trimmed)
                    saved = true
                }
                if saved {
                    setSaveErrorVisible(false)
                    endEditing()
                } else {
                    setSaveErrorVisible(true)
                }
                onPreferredHeightChange?()
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                setSaveErrorVisible(false)
                endEditing()
                onPreferredHeightChange?()
                return true
            }
        }

        return false
    }

    // MARK: - Setup

    private func setupView() {
        wantsLayer = true
        clipsToBounds = true
        setAccessibilityRole(.group)
        setAccessibilityLabel(Strings.Inbox.title)
        setAccessibilityIdentifier("edgeDock.bubble.inbox")

        _ = rootStack
            .with(alignment: .leading)
            .with(distribution: .fill)
            .with(spacing: 8)
            .with(insets: NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16))

        addSubview(rootStack)
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        let bottomConstraint = rootStack.bottomAnchor.constraint(equalTo: bottomAnchor)
        bottomConstraint.priority = .defaultHigh
        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: topAnchor),
            rootStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            rootStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            bottomConstraint
        ])

        titleLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        titleLabel.textColor = .labelColor
        let headerRow = NSStackView(views: [titleLabel, NSView(), pendingBadge])
            .with(alignment: .centerY)

        filterSwitch.selectedSegment = 0
        filterSwitch.controlSize = .small
        filterSwitch.segmentDistribution = .fillEqually
        filterSwitch.refusesFirstResponder = false
        filterSwitch.focusRingType = .default
        filterSwitch.target = self
        filterSwitch.action = #selector(handleFilterChanged)
        filterSwitch.setAccessibilityIdentifier("edgeDock.inbox.filterSwitch")

        searchField.delegate = self
        searchField.controlSize = .small
        searchField.font = .systemFont(ofSize: 12)
        searchField.placeholderString = Strings.Inbox.searchPlaceholder
        searchField.focusRingType = .default
        searchField.sendsSearchStringImmediately = true
        searchField.target = self
        searchField.action = #selector(searchQueryChanged)
        searchField.setAccessibilityLabel(Strings.Inbox.searchLabel)
        searchField.setAccessibilityHelp(Strings.Inbox.searchHelp)
        searchField.setAccessibilityIdentifier("edgeDock.inbox.searchField")
        searchField.onMouseDownFocusRequest = { [weak self] responder in
            self?.onFocusRequest?(responder)
        }

        _ = itemsStack
            .with(alignment: .leading)
            .with(distribution: .fill)
            .with(spacing: 6)

        listDocumentView.translatesAutoresizingMaskIntoConstraints = false
        listDocumentView.addSubview(itemsStack)
        itemsStack.edges(equalTo: listDocumentView)

        quickAddField.delegate = self
        quickAddField.bezelStyle = .roundedBezel
        quickAddField.font = .systemFont(ofSize: 12)
        quickAddField.focusRingType = .default
        quickAddField.drawsBackground = true
        quickAddField.placeholderString = Strings.Inbox.quickAddPlaceholder
        quickAddField.setAccessibilityLabel(Strings.Inbox.quickAddLabel)
        quickAddField.setAccessibilityHelp(Strings.Inbox.quickAddHelp)
        quickAddField.setAccessibilityIdentifier("edgeDock.inbox.quickAddField")
        filterSwitch.nextKeyView = searchField
        searchField.nextKeyView = quickAddField
        quickAddField.nextKeyView = filterSwitch
        quickAddField.onMouseDownFocusRequest = { [weak self] responder in
            self?.onFocusRequest?(responder)
        }

        saveErrorLabel.font = .systemFont(ofSize: 11)
        saveErrorLabel.textColor = .systemRed
        saveErrorLabel.isHidden = true

        rootStack.addArrangedSubview(headerRow)
        rootStack.addArrangedSubview(filterSwitch)
        rootStack.addArrangedSubview(searchField)
        rootStack.addArrangedSubview(separator)
        rootStack.addArrangedSubview(scrollContainer.scrollView)
        rootStack.addArrangedSubview(quickAddField)
        rootStack.addArrangedSubview(saveErrorLabel)

        headerRow.width(equalTo: rootStack.widthAnchor, constant: -32)
        filterSwitch.width(equalTo: rootStack.widthAnchor, constant: -32)
        searchField.width(equalTo: rootStack.widthAnchor, constant: -32)
        separator.width(equalTo: rootStack.widthAnchor, constant: -32)
        scrollContainer.scrollView.width(equalTo: rootStack.widthAnchor, constant: -32)
        listDocumentView.width(equalTo: scrollContainer.scrollView.widthAnchor)
        quickAddField.width(equalTo: rootStack.widthAnchor, constant: -32)
        saveErrorLabel.width(equalTo: rootStack.widthAnchor, constant: -32)

        rebuildRows()
        applyAppearance()
    }

    private func rebuildRows(focusEditor: Bool = false) {
        let editor = editingField?.currentEditor()
        let draft = editor?.string ?? editingField?.stringValue
        let restoreEditorFocus = focusEditor || (editor != nil && editor === window?.firstResponder)
        editingField = nil
        emptyLabel = nil
        rowPrimaryLabels.removeAll()
        rowMutedLabels.removeAll()
        rowActionButtons.removeAll()
        itemsStack.arrangedSubviews.forEach {
            itemsStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }

        let currentItems = displayedItems
        if currentItems.isEmpty {
            let message: String
            if !searchField.stringValue.isEmpty {
                message = Strings.Inbox.noMatches
            } else {
                message = showingArchive ? Strings.Inbox.noArchived : Strings.Inbox.noCaptures
            }
            let emptyLabel = NSTextField(wrappingLabelWithString: message)
            emptyLabel.font = .systemFont(ofSize: 11.5)
            emptyLabel.alignment = .center
            itemsStack.addArrangedSubview(emptyLabel)
            emptyLabel.width(equalTo: itemsStack.widthAnchor)
            self.emptyLabel = emptyLabel
            scrollContainer.heightConstraint.constant = 48
            return
        }

        for (index, item) in currentItems.enumerated() {
            let row = makeItemRow(for: item, index: index)
            itemsStack.addArrangedSubview(row)
            row.width(equalTo: itemsStack.widthAnchor)
        }

        if let editingField {
            if let draft { editingField.stringValue = draft }
            if restoreEditorFocus {
                DispatchQueue.main.async { [weak self, weak editingField] in
                    guard let self, let editingField, editingField === self.editingField else { return }
                    self.onFocusRequest?(editingField)
                }
            }
        }

        itemsStack.layoutSubtreeIfNeeded()
        let contentHeight = ceil(itemsStack.fittingSize.height)
        scrollContainer.heightConstraint.constant = min(max(contentHeight, 44), 236)
    }

    private func makeItemRow(for item: InboxRowModel, index: Int) -> NSView {
        let card = EdgeDockFlippedView()
        card.wantsLayer = true
        card.layer?.cornerRadius = 8

        let rowStack = NSStackView(.vertical)
            .with(alignment: .leading)
            .with(spacing: 5)
            .with(insets: NSEdgeInsets(top: 7, left: 9, bottom: 7, right: 9))

        card.addSubview(rowStack)
        rowStack.edges(equalTo: card)

        if editingItemID == item.id {
            let editField = EdgeDockBubbleTextField()
            editField.delegate = self
            editField.bezelStyle = .roundedBezel
            editField.font = .systemFont(ofSize: 12)
            editField.drawsBackground = true
            editField.stringValue = item.text
            editField.setAccessibilityLabel(Strings.Inbox.editCapture)
            editField.setAccessibilityIdentifier("edgeDock.inbox.editField.\(index)")
            editField.onMouseDownFocusRequest = { [weak self] responder in
                self?.onFocusRequest?(responder)
            }
            rowStack.addArrangedSubview(editField)
            editField.width(equalTo: rowStack.widthAnchor, constant: -18)

            editingField = editField
        } else {
            let textLabel = NSTextField(wrappingLabelWithString: item.text)
            textLabel.font = .systemFont(ofSize: 12, weight: .regular)
            textLabel.setContentCompressionResistancePriority(.required, for: .vertical)
            if item.isArchived {
                rowMutedLabels.append(textLabel)
            } else {
                rowPrimaryLabels.append(textLabel)
            }

            if !item.isArchived {
                let doubleClick = NSClickGestureRecognizer(target: self, action: #selector(handleDoubleClickRow(_:)))
                doubleClick.numberOfClicksRequired = 2
                textLabel.addGestureRecognizer(doubleClick)
                textLabel.tag = index
            }

            rowStack.addArrangedSubview(textLabel)
            textLabel.width(equalTo: rowStack.widthAnchor, constant: -18)
        }

        if !item.detectedURLs.isEmpty || !item.tags.isEmpty {
            let metaRow = NSStackView(.horizontal)
                .with(alignment: .centerY)
                .with(spacing: 4)

            for url in item.detectedURLs.prefix(2) {
                let linkButton = EdgeDockBubbleUI.makePillButton(
                    title: url.host ?? url.absoluteString,
                    fontSize: 10,
                    weight: .medium
                )
                linkButton.image = NSImage(systemSymbolName: "link", accessibilityDescription: url.absoluteString)?
                    .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 9.5, weight: .medium))
                linkButton.imagePosition = .imageLeading
                linkButton.toolTip = url.absoluteString
                linkButton.identifier = NSUserInterfaceItemIdentifier(url.absoluteString)
                linkButton.setAccessibilityLabel(Strings.Inbox.openLink(url.host ?? url.absoluteString))
                linkButton.setAccessibilityIdentifier("edgeDock.inbox.link.\(index)")
                linkButton.target = self
                linkButton.action = #selector(handleOpenURL(_:))
                metaRow.addArrangedSubview(linkButton)
            }

            for tag in item.tags.prefix(3) {
                let badge = NSTextField(labelWithString: "#\(tag)")
                badge.font = .systemFont(ofSize: 10, weight: .medium)
                badge.textColor = .systemPurple
                metaRow.addArrangedSubview(badge)
            }

            metaRow.addArrangedSubview(NSView())
            rowStack.addArrangedSubview(metaRow)
            metaRow.width(equalTo: rowStack.widthAnchor, constant: -18)
        }

        let timeLabel = NSTextField(labelWithString: relativeFormatter.localizedString(for: item.createdAt, relativeTo: Date()))
        timeLabel.font = .systemFont(ofSize: 10)
        rowMutedLabels.append(timeLabel)

        let deleteButton = EdgeDockBubbleUI.makeSymbolButton(
            symbolName: "trash",
            accessibilityDescription: Strings.Inbox.delete,
            pointSize: 10.5,
            tintColor: MarginTheme.currentTimeRed.withAlphaComponent(0.85)
        )
        deleteButton.tag = index
        deleteButton.target = self
        deleteButton.action = #selector(handleDeleteItem(_:))
        deleteButton.setAccessibilityLabel(Strings.Inbox.deleteCapture)
        deleteButton.setAccessibilityIdentifier("edgeDock.inbox.delete.\(index)")

        let actionRow: NSStackView
        if showingArchive || item.isArchived {
            var views: [NSView] = [timeLabel]
            if let convertedKind = item.convertedKind {
                let kindText = convertedKind == .reminder
                    ? Strings.Inbox.Converted.reminder
                    : Strings.Inbox.Converted.event
                let badge = NSTextField(labelWithString: kindText)
                badge.font = .systemFont(ofSize: 10, weight: .semibold)
                badge.textColor = convertedKind == .reminder ? .systemBlue : .systemOrange
                badge.setContentHuggingPriority(.required, for: .horizontal)
                views.append(badge)
            }
            views.append(NSView())

            let restoreButton = EdgeDockBubbleUI.makePillButton(
                title: Strings.Inbox.restore,
                fontSize: 10,
                weight: .medium
            )
            restoreButton.tag = index
            restoreButton.target = self
            restoreButton.action = #selector(handleRestoreItem(_:))
            restoreButton.setAccessibilityLabel(Strings.Inbox.restore)
            restoreButton.setAccessibilityIdentifier("edgeDock.inbox.restore.\(index)")
            views.append(restoreButton)
            views.append(deleteButton)

            actionRow = NSStackView(views: views)
                .with(alignment: .centerY)
                .with(spacing: 4)
        } else {
            let editButton = EdgeDockBubbleUI.makeSymbolButton(
                symbolName: "pencil",
                accessibilityDescription: Strings.Inbox.edit,
                pointSize: 10.5
            )
            editButton.tag = index
            editButton.target = self
            editButton.action = #selector(handleEditButton(_:))
            editButton.setAccessibilityLabel(Strings.Inbox.editCapture)
            editButton.setAccessibilityIdentifier("edgeDock.inbox.edit.\(index)")
            rowActionButtons.append(editButton)

            let reminderButton = EdgeDockBubbleUI.makePillButton(title: Strings.Inbox.toTask, fontSize: 10, weight: .medium)
            reminderButton.tag = index
            reminderButton.target = self
            reminderButton.action = #selector(handleConvertToReminder(_:))
            reminderButton.setAccessibilityLabel(Strings.Inbox.convertToTask)
            reminderButton.setAccessibilityHelp(Strings.Inbox.convertToTaskHelp)
            reminderButton.setAccessibilityIdentifier("edgeDock.inbox.toTask.\(index)")

            let eventButton = EdgeDockBubbleUI.makePillButton(title: Strings.Inbox.toEvent, fontSize: 10, weight: .medium)
            eventButton.tag = index
            eventButton.target = self
            eventButton.action = #selector(handleConvertToEvent(_:))
            eventButton.setAccessibilityLabel(Strings.Inbox.convertToEvent)
            eventButton.setAccessibilityHelp(Strings.Inbox.convertToEventHelp)
            eventButton.setAccessibilityIdentifier("edgeDock.inbox.toEvent.\(index)")

            let archiveButton = EdgeDockBubbleUI.makeSymbolButton(
                symbolName: "archivebox",
                accessibilityDescription: Strings.Inbox.archiveAction,
                pointSize: 10.5
            )
            archiveButton.tag = index
            archiveButton.target = self
            archiveButton.action = #selector(handleArchiveItem(_:))
            archiveButton.setAccessibilityLabel(Strings.Inbox.archiveCapture)
            archiveButton.setAccessibilityIdentifier("edgeDock.inbox.archive.\(index)")
            rowActionButtons.append(archiveButton)

            actionRow = NSStackView(views: [
                timeLabel,
                NSView(),
                editButton,
                reminderButton,
                eventButton,
                archiveButton,
                deleteButton
            ])
            .with(alignment: .centerY)
            .with(spacing: 4)
        }

        rowStack.addArrangedSubview(actionRow)
        actionRow.width(equalTo: rowStack.widthAnchor, constant: -18)

        return card
    }

    private func applyAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = EdgeDockTheme.isDark(effectiveAppearance)
            let primary = EdgeDockTheme.primaryTextColor(isDark: isDark)
            let muted = EdgeDockTheme.mutedTextColor(isDark: isDark)
            titleLabel.textColor = primary
            pendingBadge.textColor = muted
            emptyLabel?.textColor = muted
            for label in rowPrimaryLabels {
                label.textColor = primary
            }
            for label in rowMutedLabels {
                label.textColor = muted
            }
            for button in rowActionButtons {
                button.contentTintColor = muted
            }
            EdgeDockBubbleUI.applySeparatorColor(separator, isDark: isDark)
            searchField.applyBubbleAppearance(isDark: isDark)
            quickAddField.applyBubbleAppearance(isDark: isDark)

            let cardBackground = EdgeDockTheme.elevatedOverlayColor(isDark: isDark, alpha: isDark ? 0.06 : 0.04)

            for view in itemsStack.arrangedSubviews {
                if view is EdgeDockFlippedView {
                    view.layer?.backgroundColor = cardBackground.cgColor
                }
                for subview in view.subviews {
                    if let stack = subview as? NSStackView {
                        for arranged in stack.arrangedSubviews {
                            if let field = arranged as? EdgeDockBubbleTextField {
                                field.applyBubbleAppearance(isDark: isDark)
                            }
                        }
                    }
                }
            }
        }
    }

    private func item(forTag tag: Int) -> InboxRowModel? {
        let currentItems = displayedItems
        guard currentItems.indices.contains(tag) else { return nil }
        return currentItems[tag]
    }

    private func setSaveErrorVisible(_ visible: Bool) {
        guard saveErrorLabel.isHidden == visible else { return }
        saveErrorLabel.isHidden = !visible
        onPreferredHeightChange?()
    }

    private func beginEditing(_ item: InboxRowModel) {
        if editingItemID != item.id {
            editingItemID = item.id
            editingField = nil
        }
        rebuildRows(focusEditor: true)
        applyAppearance()
        onPreferredHeightChange?()
    }

    // MARK: - Actions

    @objc private func handleFilterChanged() {
        showingArchive = filterSwitch.selectedSegment == 1
        quickAddField.isHidden = showingArchive
        setSaveErrorVisible(false)
        endEditing()
        rebuildRows()
        applyAppearance()
        onPreferredHeightChange?()
    }

    @objc private func searchQueryChanged() {
        onSearchQueryChange?(searchField.stringValue)
    }

    @objc private func handleDoubleClickRow(_ gesture: NSClickGestureRecognizer) {
        guard let view = gesture.view, let item = item(forTag: view.tag) else { return }
        beginEditing(item)
    }

    @objc private func handleEditButton(_ sender: NSButton) {
        guard let item = item(forTag: sender.tag) else { return }
        beginEditing(item)
    }

    @objc private func handleOpenURL(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue, let url = URL(string: raw),
              ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func handleConvertToReminder(_ sender: NSButton) {
        guard let item = item(forTag: sender.tag) else { return }
        onConvertToReminder?(item.id)
    }

    @objc private func handleConvertToEvent(_ sender: NSButton) {
        guard let item = item(forTag: sender.tag) else { return }
        onConvertToEvent?(item.id)
    }

    @objc private func handleArchiveItem(_ sender: NSButton) {
        guard let item = item(forTag: sender.tag) else { return }
        onArchiveItem?(item.id)
    }

    @objc private func handleRestoreItem(_ sender: NSButton) {
        guard let item = item(forTag: sender.tag) else { return }
        onRestoreItem?(item.id)
    }

    @objc private func handleDeleteItem(_ sender: NSButton) {
        guard let item = item(forTag: sender.tag) else { return }
        onDeleteItem?(item.id)
    }
}

#endif
