//
//  AppEditShortcuts.swift
//  Calendr
//
//  Created by Paker on 10/06/24.
//

import AppKit

extension AppDelegate {

    func setUpEditShortcuts() {
        let mainMenu = NSMenu(title: "MainMenu")

        let appItem = mainMenu.addItem(withTitle: Strings.appMenuMargin, action: nil, keyEquivalent: "")
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: Strings.Settings.title, action: #selector(openSettingsFromMenu(_:)), keyEquivalent: ",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: Strings.appMenuHide, action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: Strings.appMenuHideOthers, action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
            .keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: Strings.appMenuShowAll, action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: Strings.appMenuQuit, action: #selector(terminateFromMenu(_:)), keyEquivalent: "q").target = self
        mainMenu.setSubmenu(appMenu, for: appItem)

        let editItem = mainMenu.addItem(withTitle: Strings.appMenuEdit, action: nil, keyEquivalent: "")
        let editMenu = NSMenu(title: Strings.appMenuEdit)
        editMenu.addItem(withTitle: Strings.appMenuUndo, action: #selector(EditMenuActions.undo(_:)), keyEquivalent: "z")
        editMenu.addItem(withTitle: Strings.appMenuRedo, action: #selector(EditMenuActions.redo(_:)), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: Strings.appMenuCut, action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: Strings.appMenuCopy, action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: Strings.appMenuPaste, action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: Strings.appMenuSelectAll, action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        mainMenu.setSubmenu(editMenu, for: editItem)

        let windowItem = mainMenu.addItem(withTitle: Strings.appMenuWindow, action: nil, keyEquivalent: "")
        let windowMenu = NSMenu(title: Strings.appMenuWindow)
        windowMenu.addItem(withTitle: Strings.appMenuClose, action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: Strings.appMenuMinimize, action: #selector(NSWindow.miniaturize(_:)), keyEquivalent: "m")
        mainMenu.setSubmenu(windowMenu, for: windowItem)

        NSApp.mainMenu = mainMenu
    }

    @objc func openSettingsFromMenu(_ sender: AnyObject) {
        viewController?.openSettings()
    }

    @objc func terminateFromMenu(_ sender: AnyObject) {
        viewController?.terminateFromMenu()
    }
}

@objc private protocol EditMenuActions {
    func redo(_ sender: AnyObject)
    func undo(_ sender: AnyObject)
}
