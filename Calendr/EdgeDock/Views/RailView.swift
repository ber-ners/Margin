//
//  RailView.swift
//  Calendr
//
//  Created for Margin Edge Dock (Phase 1).
//  Public macOS APIs only.
//

import AppKit

/// Vertical stack view hosting `EdgeDockModuleCellView` items inside `RailPanel`,
/// padded at top and bottom by `shoulderPadding` (`28pt`) with `cellGap` (`2pt`) spacing.
final class RailView: EdgeDockFlippedView {

    var modules: [EdgeDockMockModule] {
        didSet {
            if modules.map(\.kind) != oldValue.map(\.kind) {
                rebuildCells()
            } else if modules != oldValue {
                refreshCellStates()
            }
        }
    }

    var hoveredIndex: Int? {
        didSet {
            if hoveredIndex != oldValue { refreshCellStates() }
        }
    }

    var selectedIndex: Int? {
        didSet {
            if selectedIndex != oldValue { refreshCellStates() }
        }
    }

    var isCompact: Bool {
        didSet {
            if isCompact != oldValue {
                refreshCellStates()
            }
        }
    }

    var shoulderPadding: CGFloat {
        didSet { updateEdgeInsets() }
    }

    var cellGap: CGFloat {
        didSet { stackView.spacing = cellGap }
    }

    /// Indicates whether the rail is detached into a floating capsule during drag.
    var isFloating: Bool = false {
        didSet {
            if isFloating != oldValue {
                updateFloatingAppearance(animated: true)
            }
        }
    }

    var onSelectModule: ((Int) -> Void)?
    var onHoverModule: ((Int?) -> Void)?

    private let stackView = NSStackView(.vertical)
    private let dragAffordanceView = EdgeDockFlippedView()
    private var affordanceTopConstraint: NSLayoutConstraint?
    private var cellViews: [EdgeDockModuleCellView] = []

    init(
        modules: [EdgeDockMockModule] = EdgeDockMockModule.phase1MockModules,
        hoveredIndex: Int? = nil,
        selectedIndex: Int? = nil,
        isCompact: Bool = false,
        shoulderPadding: CGFloat = 32,
        cellGap: CGFloat = 2
    ) {
        self.modules = modules
        self.hoveredIndex = hoveredIndex
        self.selectedIndex = selectedIndex
        self.isCompact = isCompact
        self.shoulderPadding = shoulderPadding
        self.cellGap = cellGap
        super.init(frame: .zero)

        setupStackView()
        setupDragAffordance()
        rebuildCells()
        updateFloatingAppearance(animated: false)

        setAccessibilityElement(false)
        setAccessibilityRole(.toolbar)
        setAccessibilityLabel("Margin Edge Dock")
        setAccessibilityIdentifier("edgeDock.rail")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    func refreshAppearance() {
        updateFloatingAppearance(animated: false)
        cellViews.forEach { $0.refreshAppearance() }
    }

    /// Updates modules, hover/selection state, and compact density together.
    func configure(
        modules: [EdgeDockMockModule],
        hoveredIndex: Int?,
        selectedIndex: Int?,
        isCompact: Bool
    ) {
        self.modules = modules
        self.hoveredIndex = hoveredIndex
        self.selectedIndex = selectedIndex
        self.isCompact = isCompact
    }

    /// Projects a live `EdgeDockDashboardSnapshot` onto the Rail cells.
    func apply(
        snapshot: EdgeDockDashboardSnapshot,
        enabledModules: [EdgeDockModuleKind],
        calendar: Calendar = .current
    ) {
        let updated = EdgeDockMockModule.modules(
            from: snapshot,
            enabledModules: enabledModules,
            calendar: calendar
        )
        configure(
            modules: updated,
            hoveredIndex: hoveredIndex.flatMap { updated.indices.contains($0) ? $0 : nil },
            selectedIndex: selectedIndex.flatMap { updated.indices.contains($0) ? $0 : nil },
            isCompact: isCompact
        )
    }

    private func setupStackView() {
        _ = stackView
            .with(alignment: .centerX)
            .with(distribution: .fill)
            .with(spacing: cellGap)

        addSubview(stackView)
        stackView.edges(equalTo: self)
        updateEdgeInsets()
    }

    private func setupDragAffordance() {
        dragAffordanceView.wantsLayer = true
        dragAffordanceView.layer?.cornerRadius = 1.5
        // Keep the accessibility element without painting a pill across the concave shoulder notch.
        dragAffordanceView.isHidden = true
        addSubview(dragAffordanceView)
        dragAffordanceView.translatesAutoresizingMaskIntoConstraints = false
        affordanceTopConstraint = dragAffordanceView.topAnchor.constraint(
            equalTo: topAnchor,
            constant: max(8, shoulderPadding - 12)
        )
        affordanceTopConstraint?.isActive = true
        dragAffordanceView.centerXAnchor.constraint(equalTo: centerXAnchor).isActive = true
        dragAffordanceView.size(equalTo: CGSize(width: 20, height: 3))

        dragAffordanceView.setAccessibilityElement(true)
        dragAffordanceView.setAccessibilityRole(.handle)
        dragAffordanceView.setAccessibilityLabel("Edge Dock Handle")
        dragAffordanceView.setAccessibilityHelp("Drag to dock on the left or right screen edge, or adjust vertical position")
        dragAffordanceView.setAccessibilityIdentifier("edgeDock.dragHandle")
    }

    private func updateEdgeInsets() {
        stackView.edgeInsets = NSEdgeInsets(
            top: shoulderPadding,
            left: 0,
            bottom: shoulderPadding,
            right: 0
        )
        affordanceTopConstraint?.constant = max(8, shoulderPadding - 12)
    }

    private func updateFloatingAppearance(animated: Bool) {
        let shouldAnimate = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let targetAlpha: CGFloat = isFloating ? 1.0 : 0.72

        effectiveAppearance.performAsCurrentDrawingAppearance {
            let color = NSColor.labelColor.withAlphaComponent(isFloating ? 0.42 : 0.16).cgColor
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            dragAffordanceView.layer?.backgroundColor = color
            CATransaction.commit()
        }

        if shouldAnimate {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                dragAffordanceView.animator().alphaValue = targetAlpha
            }
        } else {
            dragAffordanceView.alphaValue = targetAlpha
        }
    }

    private func rebuildCells() {
        cellViews.forEach {
            stackView.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        cellViews.removeAll()

        for (index, module) in modules.enumerated() {
            let cell = EdgeDockModuleCellView(module: module, isCompact: isCompact)
            cell.onSelect = { [weak self] in
                self?.onSelectModule?(index)
            }
            cell.onHoverChanged = { [weak self] isInside in
                guard let self else { return }
                if isInside {
                    self.onHoverModule?(index)
                } else if self.hoveredIndex == index {
                    self.onHoverModule?(nil)
                }
            }

            stackView.addArrangedSubview(cell)
            cell.width(equalTo: stackView.widthAnchor)
            cellViews.append(cell)
        }

        refreshCellStates()
    }

    private func refreshCellStates() {
        for (index, cell) in cellViews.enumerated() where index < modules.count {
            cell.apply(
                module: modules[index],
                isHovered: hoveredIndex == index,
                isSelected: selectedIndex == index,
                isCompact: isCompact
            )
        }
    }
}
