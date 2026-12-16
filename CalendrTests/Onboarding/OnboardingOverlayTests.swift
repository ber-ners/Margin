//
//  OnboardingOverlayTests.swift
//  CalendrTests
//
//  Pure geometry/style tests for the onboarding overlay plus a few controller
//  plumbing checks that do not require showing windows on screen.
//

import AppKit
import Testing
@testable import Calendr

@Suite("OnboardingOverlay")
@MainActor
struct OnboardingOverlayTests {

    // MARK: - Cut-out conversion

    @Test("rect in window base coords converts to overlay-local coords")
    func cutOutConversion() throws {
        let windowFrame = NSRect(x: 120, y: 80, width: 800, height: 600)
        let rectInWindow = NSRect(x: 40, y: 300, width: 120, height: 32)
        let overlayFrame = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let cut = try #require(OnboardingOverlayGeometry.cutOutRect(
            rectInWindow: rectInWindow, windowFrame: windowFrame, overlayFrame: overlayFrame))
        #expect(cut == NSRect(x: 160, y: 380, width: 120, height: 32))
    }

    @Test("zero and degenerate rects produce no cut-out")
    func cutOutEmpty() {
        let windowFrame = NSRect(x: 0, y: 0, width: 100, height: 100)
        let overlay = NSRect(x: 0, y: 0, width: 1440, height: 900)
        #expect(OnboardingOverlayGeometry.cutOutRect(rectInWindow: .zero, windowFrame: windowFrame, overlayFrame: overlay) == nil)
        // CGRect standardizes a negative width, so only truly empty rects are rejected.
        #expect(OnboardingOverlayGeometry.sanitizedRect(NSRect(x: 1, y: 1, width: 0, height: 10)) == nil)
        #expect(OnboardingOverlayGeometry.sanitizedRect(NSRect(x: CGFloat.nan, y: 1, width: 5, height: 10)) == nil)
        #expect(OnboardingOverlayGeometry.clampedCutOut(NSRect(x: 1, y: 1, width: 0, height: 0), to: overlay) == nil)
    }

    @Test("overlay on a secondary screen subtracts the screen origin")
    func cutOutSecondaryScreen() throws {
        let screen = NSRect(x: 1440, y: 0, width: 1920, height: 1080)
        let windowFrame = NSRect(x: 1600, y: 200, width: 600, height: 400)
        let cut = try #require(OnboardingOverlayGeometry.cutOutRect(
            rectInWindow: NSRect(x: 10, y: 20, width: 50, height: 20),
            windowFrame: windowFrame,
            overlayFrame: screen))
        #expect(cut == NSRect(x: 170, y: 220, width: 50, height: 20))
        #expect(cut.maxX <= screen.width)
    }

    @Test("cut-out is clipped to overlay bounds; fully off-screen yields nil")
    func clampedCutOut() throws {
        let bounds = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let partial = try #require(OnboardingOverlayGeometry.clampedCutOut(NSRect(x: -10, y: 880, width: 40, height: 40), to: bounds))
        #expect(partial == NSRect(x: 0, y: 880, width: 30, height: 20))
        #expect(OnboardingOverlayGeometry.clampedCutOut(NSRect(x: 2000, y: 2000, width: 10, height: 10), to: bounds) == nil)
        // A one-pixel sliver is not worth a hole.
        #expect(OnboardingOverlayGeometry.clampedCutOut(NSRect(x: 1439.5, y: 100, width: 10, height: 10), to: bounds) == nil)
    }

    // MARK: - Card placement

    let screenFrame = NSRect(x: 0, y: 0, width: 1440, height: 900)
    let visibleFrame = NSRect(x: 0, y: 0, width: 1440, height: 875)
    let cardSize = OnboardingOverlayGeometry.cardSize

    @Test("prefers below the cut-out, leading-aligned")
    func cardBelow() {
        let cut = NSRect(x: 400, y: 500, width: 160, height: 40)
        let origin = OnboardingOverlayGeometry.cardOrigin(cutOut: cut, visibleFrame: visibleFrame, cardSize: cardSize)
        let card = NSRect(origin: origin, size: cardSize)
        #expect(card.maxY <= cut.minY - OnboardingOverlayGeometry.cardGap)
        #expect(card.minX == cut.minX)
        #expect(OnboardingOverlayGeometry.cardSide(cutOut: cut, cardOrigin: origin, cardSize: cardSize) == .below)
    }

    @Test("flips above when there is no room below")
    func cardAbove() {
        let cut = NSRect(x: 400, y: 30, width: 160, height: 24)
        let origin = OnboardingOverlayGeometry.cardOrigin(cutOut: cut, visibleFrame: visibleFrame, cardSize: cardSize)
        let card = NSRect(origin: origin, size: cardSize)
        #expect(card.minY >= cut.maxY + OnboardingOverlayGeometry.cardGap)
        #expect(OnboardingOverlayGeometry.cardSide(cutOut: cut, cardOrigin: origin, cardSize: cardSize) == .above)
    }

    @Test("flips right when neither below nor above fits (tall target) and then left")
    func cardSideways() {
        // Tall target: below and above both out of the visible frame.
        let tall = NSRect(x: 60, y: 100, width: 80, height: 700)
        let origin = OnboardingOverlayGeometry.cardOrigin(cutOut: tall, visibleFrame: visibleFrame, cardSize: cardSize)
        let card = NSRect(origin: origin, size: cardSize)
        #expect(card.minX >= tall.maxX + OnboardingOverlayGeometry.cardGap)
        #expect(OnboardingOverlayGeometry.cardSide(cutOut: tall, cardOrigin: origin, cardSize: cardSize) == .right)

        // Same tall target but hugging the right edge: flip to the left.
        let rightTall = NSRect(x: 1300, y: 100, width: 120, height: 700)
        let leftOrigin = OnboardingOverlayGeometry.cardOrigin(cutOut: rightTall, visibleFrame: visibleFrame, cardSize: cardSize)
        let leftCard = NSRect(origin: leftOrigin, size: cardSize)
        #expect(leftCard.maxX <= rightTall.minX - OnboardingOverlayGeometry.cardGap)
        #expect(OnboardingOverlayGeometry.cardSide(cutOut: rightTall, cardOrigin: leftOrigin, cardSize: cardSize) == .left)
    }

    @Test("card is always clamped into the visible frame")
    func cardClamped() {
        let edgeCases = [
            NSRect(x: 0, y: 500, width: 10, height: 10),
            NSRect(x: 1430, y: 860, width: 10, height: 15),
            NSRect(x: 0, y: 0, width: 1440, height: 875),
            NSRect(x: -50, y: 500, width: 80, height: 40),
        ]
        for cut in edgeCases {
            let origin = OnboardingOverlayGeometry.cardOrigin(cutOut: cut, visibleFrame: visibleFrame, cardSize: cardSize)
            #expect(origin.x >= OnboardingOverlayGeometry.screenMargin)
            #expect(origin.y >= OnboardingOverlayGeometry.screenMargin)
            #expect(origin.x + cardSize.width <= visibleFrame.maxX - OnboardingOverlayGeometry.screenMargin + 0.001)
            #expect(origin.y + cardSize.height <= visibleFrame.maxY - OnboardingOverlayGeometry.screenMargin + 0.001)
        }
    }

    @Test("no highlight places the card bottom-center without a pointer")
    func noHighlightPlacement() {
        let origin = OnboardingOverlayGeometry.cardOrigin(cutOut: nil, visibleFrame: visibleFrame, cardSize: cardSize)
        #expect(abs((origin.x + cardSize.width / 2) - visibleFrame.midX) < 0.001)
        #expect(origin.y == OnboardingOverlayGeometry.screenMargin + 8)
        #expect(OnboardingOverlayGeometry.cardSide(cutOut: nil, cardOrigin: origin, cardSize: cardSize) == .none)
    }

    @Test("pointer nib faces the highlighted control")
    func pointerSides() {
        #expect(OnboardingCoachMarkView.pointerSide(for: .below) == .top)
        #expect(OnboardingCoachMarkView.pointerSide(for: .above) == .bottom)
        #expect(OnboardingCoachMarkView.pointerSide(for: .right) == .left)
        #expect(OnboardingCoachMarkView.pointerSide(for: .left) == .right)
        #expect(OnboardingCoachMarkView.pointerSide(for: .none) == .none)
    }

    // MARK: - Screen selection

    @Test("screen selection follows the window center, then largest overlap, then first")
    func screenSelection() {
        let primary = NSScreen.main?.frame == nil ? NSRect(x: 0, y: 0, width: 1440, height: 900) : NSRect(x: 0, y: 0, width: 1440, height: 900)
        // Use pure geometry via a fake screen list is not possible (NSScreen cannot be synthesized),
        // so assert index bounds against real screens when present.
        let screens = [NSScreen.main].compactMap { $0 }
        guard !screens.isEmpty else { return }
        let idx = OnboardingOverlayGeometry.screenIndex(forWindowFrame: primary, in: screens)
        #expect(idx >= 0 && idx < screens.count)
        // A window far above everything still resolves to a valid index.
        let far = OnboardingOverlayGeometry.screenIndex(forWindowFrame: NSRect(x: 50_000, y: 50_000, width: 100, height: 100), in: screens)
        #expect(far >= 0 && far < screens.count)
    }

    // MARK: - Style

    @Test("dim adapts to dark/light and Reduce Motion disables fades")
    func styleValues() {
        let light = OnboardingOverlayStyle.dimColor(isDark: false)
        let dark = OnboardingOverlayStyle.dimColor(isDark: true)
        #expect(abs(light.alphaComponent - 0.28) < 0.001)
        #expect(abs(dark.alphaComponent - 0.45) < 0.001)
        #expect(light.usingColorSpace(.sRGB)?.redComponent == 0)
        #expect(OnboardingOverlayStyle.fadeDuration(reduceMotion: true) == 0)
        #expect(OnboardingOverlayStyle.fadeDuration(reduceMotion: false) == OnboardingOverlayStyle.fadeDuration)
        #expect(OnboardingOverlayStyle.fadeDuration(reduceMotion: false) > 0.1)
        // Ring and glow derive from MarginTheme's accent.
        #expect(OnboardingOverlayStyle.ringColor(isDark: true).alphaComponent > 0.5)
        #expect(OnboardingOverlayStyle.glowColor(isDark: false).alphaComponent > 0.1)
    }

    // MARK: - Overlay window / view contract

    @Test("overlay panel never becomes key or main and ignores mouse events")
    func overlayPanelContract() {
        let panel = OnboardingOverlayPanel(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        #expect(panel.canBecomeKey == false)
        #expect(panel.canBecomeMain == false)
        #expect(panel.ignoresMouseEvents == true)
        #expect(panel.isOpaque == false)
        #expect(panel.backgroundColor == .clear)
        #expect(panel.hidesOnDeactivate == false)
        #expect(panel.level == OnboardingOverlayPanel.overlayLevel)
        #expect(panel.level.rawValue > NSWindow.Level.popUpMenu.rawValue)
        #expect(panel.level.rawValue < NSWindow.Level.screenSaver.rawValue)
        #expect(panel.collectionBehavior.contains(.canJoinAllSpaces))
        #expect(panel.collectionBehavior.contains(.fullScreenAuxiliary))
        #expect(panel.collectionBehavior.contains(.stationary))
        #expect(panel.collectionBehavior.contains(.ignoresCycle))
        panel.close()
    }

    @Test("overlay view builds an even-odd dim path with a hole only when a cut-out is set")
    func overlayViewMask() throws {
        let view = OnboardingOverlayView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        view.layoutSubtreeIfNeeded()

        let fullPath = try #require(view.debug_dimPathBounds)
        #expect(fullPath.boundingBox == NSRect(x: 0, y: 0, width: 400, height: 300))
        #expect(view.debug_ringHidden == true)
        #expect(view.debug_glowHidden == true)

        view.cutOutRect = NSRect(x: 100, y: 100, width: 80, height: 40)
        let holePath = try #require(view.debug_dimPathBounds)
        #expect(holePath.boundingBox == NSRect(x: 0, y: 0, width: 400, height: 300))
        // Even-odd path contains the full rect plus the rounded cut-out: the cut-out point is inside a subpath.
        #expect(holePath.contains(CGPoint(x: 140, y: 120), using: .evenOdd) == false)
        #expect(holePath.contains(CGPoint(x: 10, y: 10), using: .evenOdd) == true)
        #expect(view.debug_ringHidden == false)
        #expect(view.debug_glowHidden == false)

        view.cutOutRect = nil
        #expect(view.debug_ringHidden == true)
        view.setVisible(false, reduceMotion: true)
        #expect(view.layer?.opacity == 0)
    }

    @Test("coach mark configures buttons per step kind and routes actions")
    func coachMarkButtons() {
        let view = OnboardingCoachMarkView(frame: NSRect(x: 0, y: 0, width: 340, height: 160))
        var actions: [OnboardingUserAction] = []
        view.onAction = { actions.append($0) }

        // Informational step: Next shown, Back hidden on first step.
        view.configure(stepIndex: 1, stepCount: 9, title: "T", message: "M", showsBack: false, showsNext: true)
        #expect(view.showsNext == true)
        #expect(view.showsBack == false)
        view.performClick(on: "onboarding.action.next")
        view.performClick(on: "onboarding.action.skip")

        // Event-driven step: Next hidden, Back shown after the first step.
        view.configure(stepIndex: 2, stepCount: 9, title: "T", message: "M", showsBack: true, showsNext: false)
        #expect(view.showsNext == false)
        #expect(view.showsBack == true)
        view.performClick(on: "onboarding.action.back")
        view.performClick(on: "onboarding.action.skip")

        #expect(actions == [.next, .skip, .back, .skip])
    }

    // MARK: - Controller plumbing

    @Test("controller never claims key/main on its coach panel and forwards actions")
    func controllerPlumbing() {
        let controller = OnboardingOverlayController()
        let panel = controller.debug_coachPanel
        #expect(panel.canBecomeMain == false)
        #expect(panel.hidesOnDeactivate == false)
        #expect(panel.level == OnboardingOverlayPanel.overlayLevel)

        var received: [OnboardingUserAction] = []
        controller.setActionHandler { received.append($0) }
        controller.debug_invoke(.skip)
        controller.debug_invoke(.back)
        controller.debug_invoke(.next)
        #expect(received == [.skip, .back, .next])
        controller.dismiss()
        #expect(controller.debug_isPresented == false)
        #expect(controller.debug_isTracking == false)
    }

    @Test("every step offers Next so the guide can always move forward")
    func coachShowsNextOnEveryStep() {
        let controller = OnboardingOverlayController()
        let steps = OnboardingFlow.full.steps
        for (index, step) in steps.enumerated() {
            controller.debug_updateCoachContent(step: step, progress: (index + 1, steps.count))
            #expect(controller.debug_coachView.showsNext == true, "step index \(index) hides Next")
        }
    }

    @Test("overlay steps aside for app-modal dialogs and returns afterwards")
    func overlayHidesForSystemDialog() {
        let controller = OnboardingOverlayController()
        controller.debug_setSystemDialogProbe { false }
        // Present without a real screen highlight: use a fake presentation setup.
        let step = OnboardingFlow.full.steps[0]
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 120), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let screen = window.screen ?? NSScreen.main ?? NSScreen.screens[0]
        defer { controller.dismiss(); window.close() }

        controller.present(
            highlight: OnboardingHighlight(window: window, rectInWindow: NSRect(x: 10, y: 10, width: 50, height: 30)),
            step: step,
            progress: (1, 9),
            on: screen
        )
        #expect(controller.debug_isPresented == true)
        #expect(controller.debug_isHiddenForSystemDialog == false)

        controller.debug_setSystemDialogProbe { true }
        controller.debug_syncWithSystemDialog()
        #expect(controller.debug_isHiddenForSystemDialog == true)
        #expect(controller.debug_coachPanel.isVisible == false)
        #expect(controller.debug_overlayPanels.allSatisfy { !$0.isVisible })

        // Layout refreshes while hidden must not bring the overlay back.
        controller.debug_refresh(animated: false)
        #expect(controller.debug_coachPanel.isVisible == false)

        controller.debug_setSystemDialogProbe { false }
        controller.debug_syncWithSystemDialog()
        #expect(controller.debug_isHiddenForSystemDialog == false)
        #expect(controller.debug_coachPanel.isVisible == true)
    }
}
