//
//  BrowserPickerViewModel.swift
//  Calendr
//
//  Created by Paker on 02/08/2026.
//

import AppKit
import RxSwift

enum BrowserPickerSource {
    case settings
    case event
}

class BrowserPickerViewModel {

    private struct CachedDiscovery {
        let defaultURL: URL?
        let options: [BrowserOption]
        let timestamp: TimeInterval
    }

    private static let cacheTTL: TimeInterval = 60
    private static let cacheLock = NSLock()
    private static var cachedDiscovery: CachedDiscovery?

    let options: [BrowserOption]
    let selectedIndex: Observable<Int>
    let selectedIndexObserver: AnyObserver<Int>
    let controlShowIcon: Observable<Bool>
    let controlShowImageOnly: Bool

    init(
        calendarId: String,
        workspace: WorkspaceServiceProviding,
        localStorage: LocalStorageProvider,
        source: BrowserPickerSource
    ) {
        controlShowImageOnly = source == .event

        let (defaultBrowserURL, discoveredOptions) = Self.discoverBrowsers(using: workspace)
        options = discoveredOptions

        selectedIndex = localStorage.rx.observe(\.defaultBrowserPerCalendar)
            .map { [options] in
                let url = if let path = $0[calendarId], let pathUrl = URL(string: path) {
                    pathUrl
                } else {
                    defaultBrowserURL
                }
                return options.firstIndex { $0.url == url } ?? 0
            }

        selectedIndexObserver = localStorage.rx.observer(for: \.defaultBrowserPerCalendar)
            .mapObserver { [options] index in
                var mapping = localStorage.defaultBrowserPerCalendar
                if let option = options[safe: index], index > 0 {
                    mapping[calendarId] = option.url.absoluteString
                } else {
                    mapping.removeValue(forKey: calendarId)
                }
                return mapping
            }

        controlShowIcon = selectedIndex.map { source != .event || $0 > 0 }.take(until: \.isTrue, behavior: .inclusive)
    }

    private static func discoverBrowsers(using workspace: WorkspaceServiceProviding) -> (URL?, [BrowserOption]) {
        let shouldCache = workspace is Workspace
        if shouldCache {
            let now = CACurrentMediaTime()
            if let cached = cacheLock.withLock({ cachedDiscovery }),
               now - cached.timestamp < cacheTTL {
                return (cached.defaultURL, cached.options)
            }
        }

        let defaultBrowserURL = workspace.urlForDefaultBrowserApplication()
        let options = workspace.urlsForBrowsersApplications()
            .compactMap { url -> BrowserOption? in
                guard
                    url.lastPathComponent.hasSuffix(".app"),
                    url.deletingLastPathComponent().lastPathComponent == "Applications",
                    let res = try? url.resourceValues(forKeys: [.nameKey, .effectiveIconKey]),
                    let icon = res.effectiveIcon as? NSImage,
                    let name = res.name
                else {
                    return nil
                }
                return .init(
                    icon: icon,
                    name: String(name.dropLast(4)),
                    url: url,
                    isDefault: url == defaultBrowserURL
                )
            }
            .sorted {
                if $0.isDefault && !$1.isDefault {
                    return true // $0 is default, so it should come first
                }
                if !$0.isDefault && $1.isDefault {
                    return false // $1 is default, so it should come first
                }
                return $0.name < $1.name // Otherwise, sort by name
            }

        if shouldCache {
            let now = CACurrentMediaTime()
            cacheLock.withLock {
                cachedDiscovery = CachedDiscovery(
                    defaultURL: defaultBrowserURL,
                    options: options,
                    timestamp: now
                )
            }
        }
        return (defaultBrowserURL, options)
    }
}
