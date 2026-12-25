//
//  CapturePanel.swift
//  Calendr
//
//  Created for Margin Quick Capture (Phase 4).
//  Public macOS APIs only.
//

import AppKit

/// Non-activating floating spotlight-style panel hosting `CaptureView` for global Quick Capture.
///
/// Uses `EdgeDockPanel` with `.popover` material, `EdgeDockShapes.cardPath`, and
/// non-activating key focus (`activateForTextInput(responder:)`) while restoring the
/// previously frontmost application on Escape or submit.
final class CapturePanel: EdgeDockPanel {

    static let defaultCornerRadius: CGFloat = 16

    let captureView = CaptureView()

    var onSubmit: ((String) -> Bool)?
    var onClose: (() -> Void)?

    private var previousApplication: NSRunningApplication?
    private let cornerRadius: CGFloat
    private var lastAppliedShapeKey: (width: Int, height: Int, scale: Int)?

    override var acceptsFirstResponder: Bool {
        allowsKeyFocus
    }

    init(
        contentRect: CGRect = CGRect(x: 0, y: 0, width: CaptureView.defaultWidth, height: 132),
        cornerRadius: CGFloat = CapturePanel.defaultCornerRadius
    ) {
        self.cornerRadius = cornerRadius
        super.init(
            contentRect: contentRect,
            material: .hudWindow,
            hasShadow: false,
            allowsKeyFocus: true
        )

        liquidGlassCornerRadius = 20
        setupContent()
    }

    override func cancelOperation(_ sender: Any?) {
        dismiss(restorePreviousApp: true)
    }

    override func resignKey() {
        super.resignKey()
        // Keep the restore target across a transient key loss while the panel is
        // still on screen; only a dismissed panel should forget it.
        guard !isVisible else { return }
        previousApplication = nil
    }

    /// Presents the capture panel centered on `screen` and focuses its input field
    /// without activating `NSApp`.
    func presentCentered(on screen: NSScreen) {
        if !isKeyWindow {
            let frontmost = NSWorkspace.shared.frontmostApplication
            previousApplication = frontmost.flatMap { isOwnApplication($0) ? nil : $0 }
        }

        if !isVisible { captureView.resetInput() }
        let width = CaptureView.defaultWidth
        let height = max(120, captureView.preferredContentHeight())
        let visible = screen.visibleFrame
        let origin = CGPoint(
            x: round(visible.midX - width / 2),
            y: round(visible.midY - height / 2)
        )
        let targetFrame = CGRect(origin: origin, size: CGSize(width: width, height: height))

        setVibrancyActive(true)
        setFrame(targetFrame, display: false)
        applyCardShape(size: targetFrame.size, scale: screen.backingScaleFactor)
        activateForTextInput(responder: captureView.textInputResponder)
    }

    /// Makes the panel key and focuses `responder` without calling `NSApp.activate`.
    func activateForTextInput(responder: NSResponder?) {
        allowsKeyFocus = true
        makeKeyAndOrderFront(nil)
        makeFirstResponder(responder)
    }

    /// Clears first-responder focus without activating or ordering other windows.
    func resignKeyFocus() {
        makeFirstResponder(nil)
        allowsKeyFocus = false
    }

    /// Closes the capture panel and optionally restores focus to the previous application.
    func dismiss(restorePreviousApp: Bool = true) {
        guard isVisible else { return }
        let wasKey = isKeyWindow
        let previous = previousApplication
        previousApplication = nil

        resignKeyFocus()
        orderOut(nil)
        setVibrancyActive(false)

        if restorePreviousApp, wasKey,
           let previous, !previous.isTerminated,
           let frontmost = NSWorkspace.shared.frontmostApplication, isOwnApplication(frontmost) {
            previous.activate(options: [])
        }

        onClose?()
    }

    // MARK: - Setup

    private func setupContent() {
        contentContainerView.addSubview(captureView)
        captureView.edges(equalTo: contentContainerView)

        captureView.onFocusRequest = { [weak self] responder in
            self?.activateForTextInput(responder: responder)
        }

        captureView.onSubmit = { [weak self] text in
            guard let self else { return }
            if onSubmit?(text) == true {
                dismiss(restorePreviousApp: true)
            } else {
                captureView.showSaveError()
            }
        }

        captureView.onEscape = { [weak self] in
            self?.dismiss(restorePreviousApp: true)
        }

        captureView.onPreferredHeightChange = { [weak self] newHeight in
            self?.resizePreservingCenter(height: newHeight)
        }
    }

    private func resizePreservingCenter(height: CGFloat) {
        guard isVisible, height.isFinite, height > 0 else { return }
        let current = frame
        let clampedHeight = max(120, ceil(height))
        guard abs(current.height - clampedHeight) > 0.5 else { return }

        // Keep top edge anchored so the input field does not jump while chips appear below.
        let newOriginY = current.maxY - clampedHeight
        let updatedFrame = CGRect(x: current.origin.x, y: newOriginY, width: current.width, height: clampedHeight)
        setFrame(updatedFrame, display: false)
        applyCardShape(size: updatedFrame.size, scale: screen?.backingScaleFactor ?? backingScaleFactor)
        displayIfNeeded()
    }

    private func applyCardShape(size: CGSize, scale: CGFloat) {
        let key = (
            width: Int((size.width * 2).rounded()),
            height: Int((size.height * 2).rounded()),
            scale: Int((max(1, scale) * 100).rounded())
        )
        if let last = lastAppliedShapeKey, last == key { return }
        lastAppliedShapeKey = key
        let path = EdgeDockShapes.cardPath(
            width: size.width,
            height: size.height,
            radius: cornerRadius
        )
        applyShape(path: path, size: size, scale: scale)
    }

    private func isOwnApplication(_ app: NSRunningApplication) -> Bool {
        if let identifier = Bundle.main.bundleIdentifier {
            return app.bundleIdentifier == identifier
        }
        return app.processIdentifier == ProcessInfo.processInfo.processIdentifier
    }
}
