//
//  WorkspaceCalendarViews.swift
//  Calendr
//
//  Small shared controls used by the calendar workspace.
//

import AppKit
import QuartzCore

/// Keeps SF Symbol `alignmentRectInsets` from expanding the button frame beyond
/// its constrained circular bounds in the top toolbar.
final class ToolbarCircleButton: CursorButton {
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }

    override func mouseDown(with event: NSEvent) {
        animatePress(to: 0.95)
        super.mouseDown(with: event)
        animatePress(to: 1)
    }

    private func animatePress(to scale: CGFloat) {
        guard let backing = layer else { return }
        guard MarginMotion.canAnimate(in: self) else {
            backing.removeAnimation(forKey: "press")
            backing.transform = CATransform3DIdentity
            return
        }
        let x = bounds.width * (0.5 - backing.anchorPoint.x) * (1 - scale)
        let y = bounds.height * (0.5 - backing.anchorPoint.y) * (1 - scale)
        let target = CATransform3DScale(CATransform3DMakeTranslation(x, y, 0), scale, scale, 1)
        let animation = CABasicAnimation(keyPath: "transform")
        animation.fromValue = layer?.presentation()?.transform ?? CATransform3DIdentity
        animation.toValue = target
        let timing = scale == 1 ? MarginMotion.hover : MarginMotion.press
        animation.duration = timing.duration
        animation.timingFunction = timing.mediaTiming
        layer?.add(animation, forKey: "press")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.transform = target
        CATransaction.commit()
    }
}
