//
//  AppResignFocus.swift
//  Calendr
//
//  Created by Paker on 10/06/24.
//

import AppKit

extension AppDelegate {

    // 🔨 Fix desktop click when user disables:
    ///   System Settings > Desktop & Dock > Desktop & Stage Manager > Show Items > On Desktop
    func setUpResignFocus() {

        NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown],
            handler: resignFocus
        )
    }

    static func shouldInspectWindowForDesktopClick(
        windowNumber: Int,
        eventWindow: NSWindow?,
        hasOwnWindow: (Int) -> Bool
    ) -> Bool {
        guard windowNumber > 0, eventWindow == nil else { return false }
        return !hasOwnWindow(windowNumber)
    }

    private func resignFocus(event: NSEvent) {
        let activePopovers = NSApp.popovers
        guard
            !activePopovers.isEmpty,
            NSApp.keyWindow != nil,
            Self.shouldInspectWindowForDesktopClick(
                windowNumber: event.windowNumber,
                eventWindow: event.window,
                hasOwnWindow: { NSApp.window(withWindowNumber: $0) != nil }
            ),
            isDesktop(event.windowNumber)
        else { return }

        for popover in activePopovers {
            popover.resignKey()
        }
    }

    private func isDesktop(_ windowNumber: Int) -> Bool {
        guard NSApp.window(withWindowNumber: windowNumber) == nil else { return false }
        guard
            let infoList = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as NSArray?
        else { return false }

        return infoList.contains(where: {
            guard
                let info = $0 as? NSDictionary,
                info[kCGWindowNumber as String] as? Int == windowNumber,
                info[kCGWindowOwnerName as String] as? String == "WindowManager"
            else {
                return false
            }

            return true
        })
    }
}
