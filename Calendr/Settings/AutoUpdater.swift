//
//  AutoUpdater.swift
//  Calendr
//
//  Created by Paker on 17/08/2024.
//

import AppKit
import UserNotifications
import RxSwift
import Sentry

enum UpdateStatus: Equatable {
    case initial
    case fetching
    case newVersion(String)
    case downloading(String)
}

enum UpdateError: Equatable {

    enum Check: Equatable {
        case latest
        case incompatible
        case error(String)
    }

    case check(Check)
    case download(String)
    case install(String)

    var title: String {
        switch self {
            case .check(.latest): Strings.AutoUpdate.Failed.latest
            case .check(.incompatible): Strings.AutoUpdate.Failed.incompatible
            case .check: Strings.AutoUpdate.Failed.check
            case .download: Strings.AutoUpdate.Failed.download
            case .install: Strings.AutoUpdate.Failed.install
        }
    }

    var message: String {
        switch self {
            case .check(.error(let msg)), .download(let msg), .install(let msg): msg
            case .check: ""
        }
    }

    var style: NSAlert.Style {
        switch self {
            case .check(.latest), .check(.incompatible): .informational
            case .check(.error), .download, .install: .critical
        }
    }
}

protocol AutoUpdating {
    typealias NotificationAction = AutoUpdater.NotificationAction

    var status: Observable<UpdateStatus> { get }
    var error: Observable<UpdateError> { get }
    var notificationTap: Observable<NotificationAction> { get }

    @MainActor func start()
    @MainActor func stop()
    @MainActor func checkRelease(userInitiated: Bool)
    @MainActor func downloadAndInstall()
}

private class AutoUpdaterSaveModalFactory: SaveModalFactory {

    func make(for url: URL) -> SaveModal {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = url
        panel.prompt = Strings.AutoUpdate.install
        panel.message = Strings.AutoUpdate.Replace.message
        return panel
    }
}

class AutoUpdater: AutoUpdating {

    enum NotificationAction {

        enum NewVersion: String {
            case `default`
            case install
        }

        case newVersion(NewVersion)
        case updated

        fileprivate static func from(_ response: NotificationResponse) -> NotificationAction {

            switch response.category {
            case .newVersion:
                return NotificationAction.newVersion(
                    response.actionId.flatMap(NotificationAction.NewVersion.init(rawValue:)) ?? .default
                )

            case .updated:
                return NotificationAction.updated
            }
        }
    }

    enum NotificationCategory {

        static let newVersion = UNNotificationCategory(
            categoryId: LocalNotification.Category.newVersion.rawValue,
            actionId: NotificationAction.NewVersion.install.rawValue,
            title: Strings.AutoUpdate.install
        )

        static let updated = UNNotificationCategory(
            categoryId: LocalNotification.Category.updated.rawValue
        )
    }

    private struct Release {
        let tag: String
        let version: String
        let name: String
        let downloadURL: URL
    }

    private enum ReleaseMetadata: String {
        case MARKETING_VERSION
        case MACOSX_DEPLOYMENT_TARGET
    }

    let notificationTap: Observable<NotificationAction>

    private let statusObserver: AnyObserver<UpdateStatus>
    let status: Observable<UpdateStatus>

    private let errorObserver: AnyObserver<UpdateError>
    let error: Observable<UpdateError>

    private var newRelease: Release?

    private let launchServices: LaunchServiceProviding
    private let localStorage: LocalStorageProvider
    private(set) var notificationProvider: LocalNotificationProviding
    private let networkProvider: NetworkServiceProviding
    private let fileProvider: FileProviding
    private let saveModalFactory: SaveModalFactory
    private let bundleInfo: BundleInfo

    init(
        launchServices: LaunchServiceProviding,
        localStorage: LocalStorageProvider,
        notificationProvider: LocalNotificationProviding,
        networkProvider: NetworkServiceProviding,
        fileProvider: FileProviding,
        bundleInfo: BundleInfo,
        saveModalFactory: SaveModalFactory = AutoUpdaterSaveModalFactory()
    ) {
        self.launchServices = launchServices
        self.localStorage = localStorage
        self.notificationProvider = notificationProvider
        self.networkProvider = networkProvider
        self.fileProvider = fileProvider
        self.saveModalFactory = saveModalFactory
        self.bundleInfo = bundleInfo

        (status, statusObserver) = BehaviorSubject.pipe(value: .initial)
        (error, errorObserver) = PublishSubject.pipe()

        notificationTap = notificationProvider.notificationTap.map(NotificationAction.from)

        setUpNotifications()

        cleanUpDownloads()
    }

    private var autoCheck: Task<Void, Error>?

    func start() {
        autoCheck?.cancel()

        autoCheck = Task {
            while !Task.isCancelled {
                await self.checkRelease(userInitiated: false)
                try await Task.sleep(for: .seconds(3 * 60 * 60))
            }
        }
    }

    func stop() {
        autoCheck?.cancel()
        autoCheck = nil
    }

    func checkRelease(userInitiated: Bool) {
        Task {
            await checkRelease(userInitiated: userInitiated)
        }
    }

    func checkRelease(userInitiated: Bool) async {
        guard await notificationProvider.requestAuthorization() else { return }
        do {
            try await checkReleaseImpl(userInitiated: userInitiated)
        } catch {
            if userInitiated {
                errorObserver.onNext(.check(.error(error.localizedDescription)))
            }
            statusObserver.onNext(.initial)
        }
    }

    func downloadAndInstall() {
        Task {
            do {
                try await downloadAndInstallAsync()
            } catch {
                statusObserver.onNext(.initial)
            }
        }
    }

    private func downloadAndInstallAsync() async throws {
        guard let release = newRelease else {
            throw .unexpected("Missing release")
        }

        statusObserver.onNext(.downloading(release.name))

        let archiveURL: URL
        do {
            archiveURL = try await networkProvider.download(from: release.downloadURL)
        } catch {
            errorObserver.onNext(.download(error.localizedDescription))
            throw error
        }

        do {
            try await install(version: release.name, archiveUrl: archiveURL)
        } catch {
            SentrySDK.capture(error: error)
            errorObserver.onNext(.install(error.localizedDescription))
            throw error
        }
    }

    private func setUpNotifications() {

        notificationProvider.register(
            NotificationCategory.newVersion,
            NotificationCategory.updated
        )

        sendUpdatedNotification()
    }

    private func sendUpdatedNotification()  {

        guard let updated = localStorage.updatedVersion else { return }

        localStorage.updatedVersion = nil

        guard updated == BuildConfig.appVersion else { return }

        let content = UNMutableNotificationContent()
        content.title = Strings.AutoUpdate.updatedTo("\(BuildConfig.appVersion) 🎉")
        content.sound = .default
        content.categoryIdentifier = NotificationCategory.updated.identifier

        notificationProvider.send(id: .uuid, content)
    }

    private func fetchRelease() async throws -> Release {

        let url = "https://api.github.com/repos/ber-ners/Margin/releases/latest"
        let data = try await networkProvider.data(from: URL(string: url)!)

        struct Response: Decodable {
            struct Asset: Decodable {
                let name: String
                let browser_download_url: URL
            }
            let tag_name: String?
            let name: String
            let assets: [Asset]
        }

        let release = try JSONDecoder().decode(Response.self, from: data)
        let tag = release.tag_name ?? release.name

        guard let version = normalizedSemVer(from: tag),
              tag == "margin-v\(version)",
              version.range(of: #"^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$"#, options: .regularExpression) != nil else {
            throw .unexpected("Invalid release version: \(tag)")
        }

        let expectedAsset = "Margin-\(version).zip"
        guard let asset = release.assets.first(where: { $0.name == expectedAsset })
        else {
            throw .unexpected("Missing release asset")
        }

        return Release(tag: tag, version: version, name: "v\(version)", downloadURL: asset.browser_download_url)
    }

    private func fetchReleaseMetadata(tag: String) async throws -> [ReleaseMetadata: String] {

        let url = "https://github.com/ber-ners/Margin/releases/download/\(tag)/update.txt"
        let data = try await networkProvider.data(from: try URL(parse: url))

        guard let contents = String(data: data, encoding: .utf8) else {
            throw .unexpected("Could not decode update.txt")
        }

        return EnvParser.parse(text: contents)
    }

    private func checkReleaseImpl(userInitiated: Bool) async throws {

        guard !BuildConfig.isUITesting else { return }

        statusObserver.onNext(.fetching)

        let release = try await fetchRelease()

        guard isNewerVersion(release.version, than: BuildConfig.shortVersion) else {
            localStorage.lastCheckedVersion = release.name
            statusObserver.onNext(.initial)
            if userInitiated {
                errorObserver.onNext(.check(.latest))
            }
            return
        }

        let env = try await fetchReleaseMetadata(tag: release.tag)

        guard
            let marketingVersion = env[.MARKETING_VERSION],
            marketingVersion == release.version
        else {
            // env file is outdated, re-check later
            statusObserver.onNext(.initial)
            return
        }

        guard
            let targetOS = env[.MACOSX_DEPLOYMENT_TARGET],
            isOperatingSystemAtLeast(targetOS)
        else {
            localStorage.lastCheckedVersion = release.name
            statusObserver.onNext(.initial)
            if userInitiated {
                errorObserver.onNext(.check(.incompatible))
            }
            return
        }

        newRelease = release
        statusObserver.onNext(.newVersion(release.name))

        guard !userInitiated else {
            localStorage.lastCheckedVersion = release.name
            return
        }

        guard release.name != localStorage.lastCheckedVersion else {
            return // only notify each version once
        }

        await sendNotification(version: release.name)
    }

    private func sendNotification(version: String) async {

        let content = UNMutableNotificationContent()
        content.title = Strings.AutoUpdate.newVersion(version)
        content.sound = .default
        content.categoryIdentifier = NotificationCategory.newVersion.identifier

        if await notificationProvider.send(id: .uuid, content) {
            localStorage.lastCheckedVersion = version
        }
    }

    private func getApplicationsFolderUrl() -> URL? {
        fileProvider.url(for: .applicationDirectory)
    }

    private func getAppContainingFolderUrl() -> URL {
        let appUrl = bundleInfo.bundleURL
        /// gatekeeper might go nuts if you restore the app from the trash 🔮
        if appUrl.pathComponents.contains("AppTranslocation"), let applications = getApplicationsFolderUrl() {
            return applications
        }
        return appUrl.deletingLastPathComponent()
    }

    private func install(version: String, archiveUrl: URL) async throws {

        let containerUrl = getAppContainingFolderUrl()

        defer { try? fileProvider.removeItem(at: archiveUrl) }

        let installed = try await withSecurityScope(for: containerUrl) { secureUrl in
            let appUrl = secureUrl.withAppComponent()
            try fileProvider.installUpdate(at: appUrl, archive: archiveUrl, version: version)
        }

        // if there's no error, the user just cancelled
        guard installed else {
            statusObserver.onNext(.newVersion(version))
            return
        }

        localStorage.updatedVersion = version
        localStorage.synchronize()

        try await launchServices.relaunch(at: containerUrl.withAppComponent())
    }

    private func withSecurityScope(for appContainerUrl: URL, _ task: (URL) async throws -> Void) async throws -> Bool {

        var isStale = true
        var resolvedURL: URL?

        if let bookmarkData = localStorage.installationBookmark {
            resolvedURL = fileProvider.resolveSecurityScopedURL(from: bookmarkData, isStale: &isStale)
        }

        if let resolvedURL, !isStale, resolvedURL == appContainerUrl, fileProvider.startAccessingSecurityScopedResource(resolvedURL) {
            defer { fileProvider.stopAccessingSecurityScopedResource(resolvedURL) }
            try await task(resolvedURL)
            return true
        }

        // if we can't access the secure bookmark, ask the user for permission
        guard await requestPermission(for: appContainerUrl) else {
            return false
        }

        do {
            localStorage.installationBookmark = try fileProvider.bookmarkData(for: appContainerUrl)
        } catch {
            SentrySDK.capture(error: error)
            print("Failed to create bookmark: \(error)")
        }

        try await task(appContainerUrl)
        return true
    }

    @MainActor
    private func requestPermission(for appContainerUrl: URL) async -> Bool {
        NSApp?.modalWindow?.close()

        let panel = saveModalFactory.make(for: appContainerUrl)

        guard await panel.begin() == .OK, let url = panel.url else {
            return false
        }

        guard url == appContainerUrl else {
            errorObserver.onNext(.install(Strings.AutoUpdate.Replace.error))
            return false
        }

        return true
    }

    private func cleanUpDownloads() {
        let tmp = fileProvider.temporaryDirectory
        guard
            let bundleID = bundleInfo.bundleIdentifier,
            // make sure we are sandboxed
            tmp.absoluteString.contains(bundleID)
        else {
            return
        }
        try? fileProvider.removeItem(at: tmp)
    }
}

private extension URL {

    func withAppComponent() -> URL {
        appending(component: "Margin.app", directoryHint: .isDirectory)
    }
}

func isNewerVersion(_ candidate: String, than current: String) -> Bool {
    guard let lhs = parseSemVer(candidate), let rhs = parseSemVer(current) else {
        return false
    }
    return lhs > rhs
}

private func normalizedSemVer(from tag: String) -> String? {
    let stripped: String
    if tag.hasPrefix("margin-v") {
        stripped = String(tag.dropFirst("margin-v".count))
    } else if tag.hasPrefix("v") {
        stripped = String(tag.dropFirst())
    } else {
        stripped = tag
    }
    guard parseSemVer(stripped) != nil else { return nil }
    return stripped
}

private func parseSemVer(_ version: String) -> (Int, Int, Int)? {
    let stripped: String
    if version.hasPrefix("margin-v") {
        stripped = String(version.dropFirst("margin-v".count))
    } else if version.hasPrefix("v") {
        stripped = String(version.dropFirst())
    } else {
        stripped = version
    }
    let core = stripped.split(separator: "-", maxSplits: 1).first.map(String.init) ?? stripped
    let parts = core.split(separator: ".", omittingEmptySubsequences: false)
    guard
        parts.count == 3,
        let major = Int(parts[0]), major >= 0,
        let minor = Int(parts[1]), minor >= 0,
        let patch = Int(parts[2]), patch >= 0
    else {
        return nil
    }
    return (major, minor, patch)
}
