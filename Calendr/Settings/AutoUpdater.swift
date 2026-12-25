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

struct UpdateDownloadProgress: Equatable, Sendable {

    enum Phase: Equatable, Sendable {
        case connecting
        case downloading
        case verifying
        case installing
    }

    let phase: Phase
    let bytesWritten: Int64
    let totalBytesExpected: Int64?

    init(phase: Phase, bytesWritten: Int64 = 0, totalBytesExpected: Int64? = nil) {
        self.phase = phase
        self.bytesWritten = max(0, bytesWritten)
        if let totalBytesExpected, totalBytesExpected > 0 {
            self.totalBytesExpected = totalBytesExpected
        } else {
            self.totalBytesExpected = nil
        }
    }

    var fractionCompleted: Double? {
        switch phase {
        case .connecting:
            return nil
        case .downloading:
            guard let totalBytesExpected, totalBytesExpected > 0 else { return nil }
            return min(max(Double(bytesWritten) / Double(totalBytesExpected), 0), 1)
        case .verifying, .installing:
            return 1
        }
    }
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
    var downloadProgress: Observable<UpdateDownloadProgress?> { get }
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

private final class AutoUpdaterState: @unchecked Sendable {
    enum Work {
        case check
        case install
    }

    private let lock = NSLock()
    private var activeWork: Work?

    func begin(_ work: Work) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard activeWork == nil else { return false }
        activeWork = work
        return true
    }

    func end() {
        lock.lock()
        activeWork = nil
        lock.unlock()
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

    private struct Release: Sendable {
        let name: String
        let downloadURL: URL
        let expectedSHA256: String
    }

    private enum ReleaseMetadata: String {
        case MARKETING_VERSION
        case MACOSX_DEPLOYMENT_TARGET
        case ARCHIVE_SHA256
    }

    let notificationTap: Observable<NotificationAction>

    private let statusObserver: AnyObserver<UpdateStatus>
    let status: Observable<UpdateStatus>

    private let downloadProgressObserver: AnyObserver<UpdateDownloadProgress?>
    let downloadProgress: Observable<UpdateDownloadProgress?>

    private let errorObserver: AnyObserver<UpdateError>
    let error: Observable<UpdateError>

    private let launchServices: LaunchServiceProviding
    private let localStorage: LocalStorageProvider
    private(set) var notificationProvider: LocalNotificationProviding
    private let networkProvider: NetworkServiceProviding
    private let fileProvider: FileProviding
    private let saveModalFactory: SaveModalFactory
    private let bundleInfo: BundleInfo
    private let updatesEnabled: Bool

    private let updateState: AutoUpdaterState
    private let releaseState: ReleaseState

    private final class ReleaseState: @unchecked Sendable {
        private let lock = NSLock()
        private var release: Release?

        func set(_ release: Release?) {
            lock.lock()
            self.release = release
            lock.unlock()
        }

        func get() -> Release? {
            lock.lock()
            defer { lock.unlock() }
            return release
        }
    }

    init(
        launchServices: LaunchServiceProviding,
        localStorage: LocalStorageProvider,
        notificationProvider: LocalNotificationProviding,
        networkProvider: NetworkServiceProviding,
        fileProvider: FileProviding,
        bundleInfo: BundleInfo,
        updatesEnabled: Bool = BuildConfig.autoUpdatesEnabled,
        saveModalFactory: SaveModalFactory = AutoUpdaterSaveModalFactory()
    ) {
        self.launchServices = launchServices
        self.localStorage = localStorage
        self.notificationProvider = notificationProvider
        self.networkProvider = networkProvider
        self.fileProvider = fileProvider
        self.saveModalFactory = saveModalFactory
        self.bundleInfo = bundleInfo
        self.updatesEnabled = updatesEnabled
        self.updateState = AutoUpdaterState()
        self.releaseState = ReleaseState()

        (status, statusObserver) = BehaviorSubject.pipe(value: .initial)
        let (rawDownloadProgress, downloadProgressObserver) = BehaviorSubject<UpdateDownloadProgress?>.pipe(value: nil)
        self.downloadProgress = rawDownloadProgress.distinctUntilChanged()
        self.downloadProgressObserver = downloadProgressObserver
        (error, errorObserver) = PublishSubject.pipe()

        notificationTap = notificationProvider.notificationTap.map(NotificationAction.from)

        setUpNotifications()
    }

    private var autoCheck: Task<Void, Error>?

    deinit {
        autoCheck?.cancel()
    }

    @MainActor
    func start() {
        autoCheck?.cancel()
        // Debug builds never contact the official release channel.
        guard updatesEnabled else { return }

        autoCheck = Task { [weak self] in
            while !Task.isCancelled, self != nil {
                await self?.checkRelease(userInitiated: false)
                try await Task.sleep(for: .seconds(3 * 60 * 60))
            }
        }
    }

    @MainActor
    func stop() {
        autoCheck?.cancel()
        autoCheck = nil
    }

    @MainActor
    func checkRelease(userInitiated: Bool) {
        guard updatesEnabled else { return }
        Task { [weak self] in
            await self?.checkRelease(userInitiated: userInitiated)
        }
    }

    func checkRelease(userInitiated: Bool) async {
        guard updatesEnabled, updateState.begin(.check) else { return }
        defer { updateState.end() }
        // A notification may still refer to a withdrawn or superseded release.
        releaseState.set(nil)

        do {
            try await checkReleaseImpl(userInitiated: userInitiated)
        } catch {
            if userInitiated {
                errorObserver.onNext(.check(.error(error.localizedDescription)))
            }
            statusObserver.onNext(.initial)
        }
    }

    @MainActor
    func downloadAndInstall() {
        guard updatesEnabled else { return }
        Task { [weak self] in
            await self?.downloadAndInstallAsync()
        }
    }

    // Async callers can wait for permission, installation and cleanup to finish.
    func downloadAndInstallAsync() async {
        guard updatesEnabled, updateState.begin(.install) else { return }
        defer {
            downloadProgressObserver.onNext(nil)
            updateState.end()
        }

        guard let release = releaseState.get() else {
            errorObserver.onNext(.install("Missing release"))
            return
        }

        downloadProgressObserver.onNext(UpdateDownloadProgress(phase: .connecting))
        statusObserver.onNext(.downloading(release.name))

        let archiveURL: URL
        do {
            archiveURL = try await verifiedArchive(
                from: release.downloadURL,
                expectedSHA256: release.expectedSHA256
            )
        } catch {
            downloadProgressObserver.onNext(nil)
            errorObserver.onNext(.download(error.localizedDescription))
            statusObserver.onNext(.initial)
            return
        }

        do {
            try await install(version: release.name, archiveUrl: archiveURL)
        } catch {
            downloadProgressObserver.onNext(nil)
            SentrySDK.capture(error: error)
            errorObserver.onNext(.install(error.localizedDescription))
            statusObserver.onNext(.initial)
        }
    }

    /// Once a download returns, the archive is owned by the updater and must be
    /// removed if verification fails; transport errors leave it to URLSession.
    private func verifiedArchive(from url: URL, expectedSHA256: String) async throws -> URL {
        let progressGate = DownloadProgressCoalescer()
        let progressObserver = downloadProgressObserver

        let archiveURL = try await networkProvider.download(from: url) { progress in
            guard let emitted = progressGate.accept(progress) else { return }
            progressObserver.onNext(emitted)
        }

        let finalBytes = progressGate.latestBytes
        downloadProgressObserver.onNext(
            UpdateDownloadProgress(
                phase: .verifying,
                bytesWritten: finalBytes.written,
                totalBytesExpected: finalBytes.total
            )
        )

        do {
            guard try FileProvider.sha256Hex(of: archiveURL) == expectedSHA256 else {
                throw .unexpected("Release archive checksum mismatch")
            }
        } catch {
            try? fileProvider.removeItem(at: archiveURL)
            throw error
        }
        return archiveURL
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

    private func fetchRelease() async throws -> (tag: String, version: String, name: String, downloadURL: URL) {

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
        guard let asset = release.assets.first(where: { $0.name == expectedAsset }),
              asset.browser_download_url.scheme?.lowercased() == "https"
        else {
            throw .unexpected("Missing release asset")
        }

        return (tag, version, "v\(version)", asset.browser_download_url)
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
        try Task.checkCancellation()

        guard isNewerVersion(release.version, than: BuildConfig.shortVersion) else {
            localStorage.lastCheckedVersion = release.name
            statusObserver.onNext(.initial)
            if userInitiated {
                errorObserver.onNext(.check(.latest))
            }
            return
        }

        let env = try await fetchReleaseMetadata(tag: release.tag)
        try Task.checkCancellation()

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

        guard let expectedSHA256 = env[.ARCHIVE_SHA256]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              expectedSHA256.range(of: #"^[0-9a-f]{64}$"#, options: .regularExpression) != nil
        else {
            statusObserver.onNext(.initial)
            return
        }

        releaseState.set(
            Release(
                name: release.name,
                downloadURL: release.downloadURL,
                expectedSHA256: expectedSHA256
            )
        )
        statusObserver.onNext(.newVersion(release.name))

        guard userInitiated else {
            guard release.name != localStorage.lastCheckedVersion else {
                return // only notify each version once
            }
            await sendNotification(version: release.name)
            return
        }

        localStorage.lastCheckedVersion = release.name
    }

    private func sendNotification(version: String) async {

        let content = UNMutableNotificationContent()
        content.title = Strings.AutoUpdate.newVersion(version)
        content.sound = .default
        content.categoryIdentifier = NotificationCategory.newVersion.identifier

        guard await notificationProvider.requestAuthorization() else { return }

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

        let installed: Bool
        do {
            // A successful relaunch can exit the process before this method returns.
            defer { try? fileProvider.removeItem(at: archiveUrl) }
            installed = try await withSecurityScope(for: containerUrl) { secureUrl in
                downloadProgressObserver.onNext(UpdateDownloadProgress(phase: .installing))
                let appUrl = secureUrl.withAppComponent()
                try fileProvider.installUpdate(at: appUrl, archive: archiveUrl, version: version)
            }
        }

        // if there's no error, the user just cancelled
        guard installed else {
            downloadProgressObserver.onNext(nil)
            statusObserver.onNext(.newVersion(version))
            return
        }

        localStorage.updatedVersion = version
        localStorage.synchronize()

        do {
            try await launchServices.relaunch(at: containerUrl.withAppComponent())
        } catch {
            // The new instance never launched; do not report the update as applied.
            localStorage.updatedVersion = nil
            localStorage.synchronize()
            throw error
        }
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

        guard let secureURL = await requestPermission(for: appContainerUrl) else {
            return false
        }

        do {
            localStorage.installationBookmark = try fileProvider.bookmarkData(for: secureURL)
        } catch {
            SentrySDK.capture(error: error)
            print("Failed to create bookmark: \(error)")
        }

        let didStartAccess = fileProvider.startAccessingSecurityScopedResource(secureURL)
        defer {
            if didStartAccess {
                fileProvider.stopAccessingSecurityScopedResource(secureURL)
            }
        }
        try await task(secureURL)
        return true
    }

    @MainActor
    private func requestPermission(for appContainerUrl: URL) async -> URL? {
        let panel = saveModalFactory.make(for: appContainerUrl)

        guard await panel.begin() == .OK, let url = panel.url else {
            return nil
        }

        guard url == appContainerUrl else {
            errorObserver.onNext(.install(Strings.AutoUpdate.Replace.error))
            return nil
        }

        return url
    }
}

private final class DownloadProgressCoalescer: @unchecked Sendable {

    private let lock = NSLock()
    private var lastEmittedFraction: Double?
    private var lastEmittedBytes: Int64 = -1
    private var lastBytesWritten: Int64 = 0
    private var lastTotalExpected: Int64?

    var latestBytes: (written: Int64, total: Int64?) {
        lock.withLock { (lastBytesWritten, lastTotalExpected) }
    }

    func accept(_ progress: DownloadProgress) -> UpdateDownloadProgress? {
        lock.withLock {
            lastBytesWritten = max(lastBytesWritten, progress.bytesWritten)
            if let total = progress.totalBytesExpected, total > 0 {
                lastTotalExpected = total
            }

            let candidate = UpdateDownloadProgress(
                phase: .downloading,
                bytesWritten: lastBytesWritten,
                totalBytesExpected: lastTotalExpected
            )

            if let fraction = candidate.fractionCompleted {
                let isComplete = fraction >= 1
                let significantDelta = lastEmittedFraction.map { abs(fraction - $0) >= 0.005 } ?? true
                guard isComplete || significantDelta || lastEmittedBytes < 0 else {
                    return nil
                }
                lastEmittedFraction = fraction
                lastEmittedBytes = lastBytesWritten
                return candidate
            }

            // Indeterminate total size: emit first byte chunk and every >= 64 KB.
            guard lastEmittedBytes < 0 || (lastBytesWritten - lastEmittedBytes) >= 65_536 else {
                return nil
            }
            lastEmittedBytes = lastBytesWritten
            return candidate
        }
    }
}

private extension URL {

    func withAppComponent() -> URL {
        appending(component: "Margin.app", directoryHint: .isDirectory)
    }
}

func isNewerVersion(_ candidate: String, than current: String) -> Bool {
    guard
        let lhs = parseSemVer(candidate),
        let rhs = parseSemVer(current)
    else {
        return false
    }
    if lhs != rhs { return lhs > rhs }
    return semVerPrerelease(candidate) == nil && semVerPrerelease(current) != nil
}

private func semVerPrerelease(_ version: String) -> String? {
    let stripped: String
    if version.hasPrefix("margin-v") {
        stripped = String(version.dropFirst("margin-v".count))
    } else if version.hasPrefix("v") {
        stripped = String(version.dropFirst())
    } else {
        stripped = version
    }
    let parts = stripped.split(separator: "-", maxSplits: 1)
    return parts.count == 2 ? String(parts[1]) : nil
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
