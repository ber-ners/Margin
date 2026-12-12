//
//  WorkspaceServiceProvider.swift
//  Calendr
//
//  Created by Paker on 21/02/2021.
//
import Foundation

import AppKit.NSWorkspace
import UniformTypeIdentifiers

protocol WorkspaceServiceProviding {

    var localStorage: LocalStorageProvider { get }
    var dateProvider: DateProviding { get }
    var notificationCenter: NotificationCenter { get }

    func urlForApplication(toOpen url: URL) -> URL?

    func urlsForApplications(toOpen url: URL) -> [URL]

    func urlForApplication(toOpen contentType: UTType) -> URL?

    func urlsForApplications(toOpen contentType: UTType) -> [URL]

    @discardableResult func open(_ url: URL) -> Bool

    func open(_ url: URL, withApplicationAt applicationURL: URL)
}

private let httpsSchemeURL = URL(string: "https:")!

extension WorkspaceServiceProviding {

    func supports(scheme: String) -> Bool {
        URL(string: scheme).flatMap(urlForApplication(toOpen:)) != nil
    }

    func urlForDefaultBrowserApplication() -> URL? {
        urlForApplication(toOpen: .html)
    }

    func urlsForBrowsersApplications() -> [URL] {
        let htmlHandlerAppsURLs = urlsForApplications(toOpen: .html)
        let httpsHandlerAppsURLs = urlsForApplications(toOpen: httpsSchemeURL)

        return Array(Set(htmlHandlerAppsURLs).intersection(httpsHandlerAppsURLs))
    }

    func open(_ link: EventLink) {
        guard
            !link.isNative,
            let browserPath = localStorage.defaultBrowserPerCalendar[link.calendarId],
            let browserUrl = URL(string: browserPath)
        else {
            open(link.url)
            return
        }
        open(link.url, withApplicationAt: browserUrl)
    }

    func open(_ attachment: Attachment) {
        guard let localURL = attachment.localURL else {
            if let url = attachment.url {
                _ = open(url)
            }
            return
        }

        let panel = NSOpenPanel()
        panel.directoryURL = attachment.directoryURL
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.message = Strings.Attachments.Open.message
        panel.prompt = Strings.Attachments.Open.authorize

        panel.begin { (result) in
            guard
                result == .OK, let url = panel.url,
                url.startAccessingSecurityScopedResource()
            else { return }
            defer { url.stopAccessingSecurityScopedResource() }
            guard open(localURL) else { return }
        }

        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

class Workspace: WorkspaceServiceProviding {

    private let workspace: NSWorkspace = .shared

    let localStorage: LocalStorageProvider
    let dateProvider: DateProviding
    let notificationCenter: NotificationCenter

    init(localStorage: LocalStorageProvider, dateProvider: DateProviding) {
        self.localStorage = localStorage
        self.dateProvider = dateProvider
        self.notificationCenter = workspace.notificationCenter
    }

    func urlForApplication(toOpen url: URL) -> URL? {
        workspace.urlForApplication(toOpen: url)
    }

    func urlsForApplications(toOpen url: URL) -> [URL] {
        workspace.urlsForApplications(toOpen: url)
    }

    func urlForApplication(toOpen contentType: UTType) -> URL? {
        workspace.urlForApplication(toOpen: contentType)
    }

    func urlsForApplications(toOpen contentType: UTType) -> [URL] {
        workspace.urlsForApplications(toOpen: contentType)
    }

    func open(_ url: URL) -> Bool {
        Popover.closeAll()
        return workspace.open(url)
    }

    func open(_ url: URL, withApplicationAt applicationURL: URL) {
        Popover.closeAll()
        workspace.open([url], withApplicationAt: applicationURL, configuration: NSWorkspace.OpenConfiguration())
    }
}
