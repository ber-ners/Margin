//
//  KeyboardViewController.swift
//  Calendr
//
//  Created by Paker on 13/08/2026.
//

import AppKit

final class KeyboardViewController: NSViewController, SettingsUI {
    override func viewDidLoad() {
        super.viewDidLoad()
        let global = GlobalShortcutsViewController()
        let local = LocalShortcutsViewController()
        addChild(global)
        addChild(local)
        installSections([
            makeSection(title: Strings.Settings.Keyboard.GlobalShortcuts.title, content: global.view),
            makeSection(title: Strings.Settings.Keyboard.LocalShortcuts.title, content: local.view)
        ])
    }
}
