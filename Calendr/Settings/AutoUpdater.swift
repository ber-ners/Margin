//
//  AutoUpdater.swift
//  Calendr
//
//  Created by Paker on 17/08/2024.
//

import AppKit
import UserNotifications
import RxSwift

enum UpdateStatus: Equatable {
    case initial
    case fetching
    case newVersion(String)
    case downloading(String)
    case readyToInstall(String)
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
    let bytesPerSecond: Double?
    let estimatedSecondsRemaining: TimeInterval?

    init(
        phase: Phase,
        bytesWritten: Int64 = 0,
        totalBytesExpected: Int64? = nil,
        bytesPerSecond: Double? = nil,
        estimatedSecondsRemaining: TimeInterval? = nil
    ) {
        self.phase = phase
        self.bytesWritten = max(0, bytesWritten)
        if let totalBytesExpected, totalBytesExpected > 0 {
            self.totalBytesExpected = totalBytesExpected
        } else {
            self.totalBytesExpected = nil
        }
        if let bytesPerSecond, bytesPerSecond.isFinite, bytesPerSecond > 0 {
            self.bytesPerSecond = bytesPerSecond
        } else {
            self.bytesPerSecond = nil
        }
        if let estimatedSecondsRemaining, estimatedSecondsRemaining.isFinite, estimatedSecondsRemaining >= 0 {
            self.estimatedSecondsRemaining = estimatedSecondsRemaining
        } else {
            self.estimatedSecondsRemaining = nil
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

struct UpdateReleaseDetails: Equatable, Sendable {
    let version: String
    let releaseNotes: String?
    let releasePageURL: URL
    let publishedAt: Date?
    let assetSize: Int64?
    let lastDownloadError: String?

    func withDownloadError(_ message: String?) -> UpdateReleaseDetails {
        UpdateReleaseDetails(
            version: version,
            releaseNotes: releaseNotes,
            releasePageURL: releasePageURL,
            publishedAt: publishedAt,
            assetSize: assetSize,
            lastDownloadError: message
        )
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
    var releaseDetails: Observable<UpdateReleaseDetails?> { get }
    var error: Observable<UpdateError> { get }
    var notificationTap: Observable<NotificationAction> { get }
    var justUpdatedVersion: String? { get }

    @MainActor func start()
    @MainActor func stop()
    @MainActor func checkRelease(userInitiated: Bool)
    @MainActor func downloadAndInstall()
    @MainActor func downloadUpdate()
    @MainActor func installReadyUpdate()
    @MainActor func cancelDownload()
    @MainActor func skipCurrentVersion()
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
        case download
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

    private static let backgroundCheckIntervalSeconds = 12 * 60 * 60
    private static let minimumFreeDiskBytes: Int64 = 120 * 1024 * 1024
    private static let fallbackReleasePageURL = URL(string: "https://github.com/ber-ners/Margin/releases/latest")!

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
        let tag: String
        let version: String
        let name: String
        let downloadURL: URL
        let expectedSHA256: String
        let details: UpdateReleaseDetails
    }

    private struct StagedArchive: Sendable {
        let release: Release
        let archiveURL: URL
    }

    private enum ReleaseMetadata: String {
        case MARKETING_VERSION
        case MACOSX_DEPLOYMENT_TARGET
        case ARCHIVE_SHA256
        case ARCHIVE_SIGNATURE
    }

    let notificationTap: Observable<NotificationAction>
    private(set) var justUpdatedVersion: String?

    private let statusObserver: AnyObserver<UpdateStatus>
    let status: Observable<UpdateStatus>

    private let downloadProgressObserver: AnyObserver<UpdateDownloadProgress?>
    let downloadProgress: Observable<UpdateDownloadProgress?>

    private let releaseDetailsObserver: AnyObserver<UpdateReleaseDetails?>
    let releaseDetails: Observable<UpdateReleaseDetails?>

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
    private let ed25519PublicKey: String?

    private let updateState: AutoUpdaterState
    private let releaseState: ReleaseState

    private final class ReleaseState: @unchecked Sendable {
        private let lock = NSLock()
        private var release: Release?
        private var stagedArchive: StagedArchive?
        private var resumeDataByVersion: [String: Data] = [:]

        func set(_ release: Release?) -> URL? {
            lock.lock()
            defer { lock.unlock() }
            let staleArchive: URL?
            if stagedArchive?.release.name != release?.name {
                staleArchive = stagedArchive?.archiveURL
                stagedArchive = nil
            } else {
                staleArchive = nil
            }
            if release == nil {
                resumeDataByVersion.removeAll()
            } else if let name = release?.name {
                resumeDataByVersion = resumeDataByVersion.filter { $0.key == name }
            }
            self.release = release
            return staleArchive
        }

        func get() -> Release? {
            lock.withLock { release }
        }

        func setStagedArchive(_ archive: StagedArchive?) -> URL? {
            lock.withLock {
                let previous = stagedArchive?.archiveURL
                stagedArchive = archive
                if let archive {
                    resumeDataByVersion.removeValue(forKey: archive.release.name)
                }
                return previous == archive?.archiveURL ? nil : previous
            }
        }

        func getStagedArchive() -> StagedArchive? {
            lock.withLock { stagedArchive }
        }

        func clearStagedArchive() -> URL? {
            lock.withLock {
                let url = stagedArchive?.archiveURL
                stagedArchive = nil
                return url
            }
        }

        func setResumeData(_ data: Data?, for version: String) {
            lock.withLock {
                if let data, !data.isEmpty {
                    resumeDataByVersion[version] = data
                } else {
                    resumeDataByVersion.removeValue(forKey: version)
                }
            }
        }

        func takeResumeData(for version: String) -> Data? {
            lock.withLock {
                resumeDataByVersion.removeValue(forKey: version)
            }
        }

        func clearAll() -> URL? {
            lock.withLock {
                let url = stagedArchive?.archiveURL
                release = nil
                stagedArchive = nil
                resumeDataByVersion.removeAll()
                return url
            }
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
        saveModalFactory: SaveModalFactory = AutoUpdaterSaveModalFactory(),
        ed25519PublicKey: String? = BuildConfig.updateSigningPublicKey
    ) {
        self.launchServices = launchServices
        self.localStorage = localStorage
        self.notificationProvider = notificationProvider
        self.networkProvider = networkProvider
        self.fileProvider = fileProvider
        self.saveModalFactory = saveModalFactory
        self.bundleInfo = bundleInfo
        self.updatesEnabled = updatesEnabled
        self.ed25519PublicKey = ed25519PublicKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.updateState = AutoUpdaterState()
        self.releaseState = ReleaseState()

        (status, statusObserver) = BehaviorSubject.pipe(value: .initial)
        let (rawDownloadProgress, downloadProgressObserver) = BehaviorSubject<UpdateDownloadProgress?>.pipe(value: nil)
        self.downloadProgress = rawDownloadProgress.distinctUntilChanged()
        self.downloadProgressObserver = downloadProgressObserver

        let (rawReleaseDetails, releaseDetailsObserver) = BehaviorSubject<UpdateReleaseDetails?>.pipe(value: nil)
        self.releaseDetails = rawReleaseDetails.distinctUntilChanged()
        self.releaseDetailsObserver = releaseDetailsObserver

        (error, errorObserver) = PublishSubject.pipe()

        notificationTap = notificationProvider.notificationTap.map(NotificationAction.from)

        setUpNotifications()
    }

    private var autoCheck: Task<Void, Error>?
    private var activeDownloadTask: Task<Void, Never>?

    deinit {
        autoCheck?.cancel()
        activeDownloadTask?.cancel()
        if let leftover = releaseState.clearAll() {
            try? fileProvider.removeItem(at: leftover)
        }
    }

    @MainActor
    func start() {
        autoCheck?.cancel()
        // Debug builds never contact the official release channel.
        guard updatesEnabled else { return }

        autoCheck = Task { [weak self] in
            while !Task.isCancelled, self != nil {
                await self?.checkRelease(userInitiated: false)
                try await Task.sleep(for: .seconds(Self.backgroundCheckIntervalSeconds))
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

        let existingStaged = releaseState.getStagedArchive()
        // If a release is not already staged, clear any stale un-staged metadata before checking.
        if existingStaged == nil {
            if let stale = releaseState.set(nil) {
                try? fileProvider.removeItem(at: stale)
            }
            releaseDetailsObserver.onNext(nil)
        }

        do {
            try await checkReleaseImpl(userInitiated: userInitiated, existingStaged: existingStaged)
        } catch {
            if userInitiated {
                errorObserver.onNext(.check(.error(Self.userFacingErrorMessage(for: error))))
            }
            if let existingStaged, FileManager.default.fileExists(atPath: existingStaged.archiveURL.path) {
                releaseDetailsObserver.onNext(existingStaged.release.details)
                statusObserver.onNext(.readyToInstall(existingStaged.release.name))
            } else {
                statusObserver.onNext(.initial)
            }
        }
    }

    @MainActor
    func downloadAndInstall() {
        guard updatesEnabled else { return }
        let previous = activeDownloadTask
        previous?.cancel()
        activeDownloadTask = Task { [weak self] in
            await previous?.value
            await self?.downloadAndInstallAsync()
        }
    }

    @MainActor
    func downloadUpdate() {
        guard updatesEnabled else { return }
        let previous = activeDownloadTask
        previous?.cancel()
        activeDownloadTask = Task { [weak self] in
            await previous?.value
            await self?.downloadUpdateAsync()
        }
    }

    @MainActor
    func installReadyUpdate() {
        guard updatesEnabled else { return }
        Task { [weak self] in
            await self?.installReadyUpdateAsync()
        }
    }

    @MainActor
    func cancelDownload() {
        activeDownloadTask?.cancel()
        activeDownloadTask = nil
    }

    @MainActor
    func skipCurrentVersion() {
        activeDownloadTask?.cancel()
        activeDownloadTask = nil
        guard let version = releaseState.get()?.name ?? releaseState.getStagedArchive()?.release.name else {
            return
        }
        localStorage.skippedUpdateVersion = version
        if let stale = releaseState.clearAll() {
            try? fileProvider.removeItem(at: stale)
        }
        downloadProgressObserver.onNext(nil)
        releaseDetailsObserver.onNext(nil)
        statusObserver.onNext(.initial)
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

        clearSkippedIfMatching(release.name)
        releaseDetailsObserver.onNext(release.details.withDownloadError(nil))
        downloadProgressObserver.onNext(UpdateDownloadProgress(phase: .connecting))
        statusObserver.onNext(.downloading(release.name))

        let archiveURL: URL
        do {
            archiveURL = try await verifiedArchive(for: release)
        } catch is CancellationError {
            downloadProgressObserver.onNext(nil)
            statusObserver.onNext(.newVersion(release.name))
            return
        } catch let resumeError as DownloadResumeError where resumeError.underlying is CancellationError {
            releaseState.setResumeData(resumeError.resumeData, for: release.name)
            downloadProgressObserver.onNext(nil)
            statusObserver.onNext(.newVersion(release.name))
            return
        } catch {
            if let resumeError = error as? DownloadResumeError {
                releaseState.setResumeData(resumeError.resumeData, for: release.name)
            }
            downloadProgressObserver.onNext(nil)
            errorObserver.onNext(.download(Self.userFacingErrorMessage(for: error)))
            statusObserver.onNext(.initial)
            return
        }

        do {
            try await install(
                version: release.name,
                archiveUrl: archiveURL,
                removeArchiveOnCancel: true,
                cancelledStatus: .newVersion(release.name)
            )
        } catch {
            downloadProgressObserver.onNext(nil)
            NSLog("AutoUpdater install failed: %@", String(describing: error))
            errorObserver.onNext(.install(Self.userFacingErrorMessage(for: error)))
            statusObserver.onNext(.initial)
        }
    }

    /// Stage 1 of two-stage updates: download and verify the archive without
    /// interrupting the user's active session, then transition to `.readyToInstall`.
    func downloadUpdateAsync() async {
        guard updatesEnabled, updateState.begin(.download) else { return }
        defer { updateState.end() }

        guard let release = releaseState.get() else {
            errorObserver.onNext(.install("Missing release"))
            return
        }

        clearSkippedIfMatching(release.name)
        releaseDetailsObserver.onNext(release.details.withDownloadError(nil))
        downloadProgressObserver.onNext(UpdateDownloadProgress(phase: .connecting))
        statusObserver.onNext(.downloading(release.name))

        do {
            let archiveURL = try await verifiedArchive(for: release)
            if let replaced = releaseState.setStagedArchive(StagedArchive(release: release, archiveURL: archiveURL)) {
                try? fileProvider.removeItem(at: replaced)
            }
            downloadProgressObserver.onNext(nil)
            releaseDetailsObserver.onNext(release.details.withDownloadError(nil))
            statusObserver.onNext(.readyToInstall(release.name))
        } catch is CancellationError {
            downloadProgressObserver.onNext(nil)
            statusObserver.onNext(.newVersion(release.name))
        } catch let resumeError as DownloadResumeError where resumeError.underlying is CancellationError {
            releaseState.setResumeData(resumeError.resumeData, for: release.name)
            downloadProgressObserver.onNext(nil)
            statusObserver.onNext(.newVersion(release.name))
        } catch {
            if let resumeError = error as? DownloadResumeError {
                releaseState.setResumeData(resumeError.resumeData, for: release.name)
            }
            let message = Self.userFacingErrorMessage(for: error)
            downloadProgressObserver.onNext(nil)
            releaseDetailsObserver.onNext(release.details.withDownloadError(message))
            statusObserver.onNext(.newVersion(release.name))
        }
    }

    /// Stage 2 of two-stage updates: install the already-downloaded & verified
    /// archive and relaunch Margin.
    func installReadyUpdateAsync() async {
        guard updatesEnabled, updateState.begin(.install) else { return }
        defer {
            downloadProgressObserver.onNext(nil)
            updateState.end()
        }

        guard let staged = releaseState.getStagedArchive() else {
            errorObserver.onNext(.install("Missing staged release"))
            if let release = releaseState.get() {
                statusObserver.onNext(.newVersion(release.name))
            } else {
                statusObserver.onNext(.initial)
            }
            return
        }

        downloadProgressObserver.onNext(UpdateDownloadProgress(phase: .installing))
        statusObserver.onNext(.downloading(staged.release.name))

        do {
            // Re-verify archive SHA-256 right before extraction to protect against TOCTOU or temp cleanup.
            guard try FileProvider.sha256Hex(of: staged.archiveURL) == staged.release.expectedSHA256 else {
                throw .unexpected("Release archive checksum mismatch")
            }
            let installed = try await install(
                version: staged.release.name,
                archiveUrl: staged.archiveURL,
                removeArchiveOnCancel: false,
                cancelledStatus: .readyToInstall(staged.release.name)
            )
            if installed {
                _ = releaseState.clearStagedArchive()
            }
        } catch {
            if let stale = releaseState.clearStagedArchive() {
                try? fileProvider.removeItem(at: stale)
            }
            downloadProgressObserver.onNext(nil)
            NSLog("AutoUpdater staged install failed: %@", String(describing: error))
            errorObserver.onNext(.install(Self.userFacingErrorMessage(for: error)))
            statusObserver.onNext(.newVersion(staged.release.name))
        }
    }

    /// Once a download returns, the archive is owned by the updater and must be
    /// removed if verification fails; transport errors leave it to URLSession.
    private func verifiedArchive(for release: Release) async throws -> URL {
        let progressGate = DownloadProgressCoalescer()
        let progressObserver = downloadProgressObserver
        let resumeData = releaseState.takeResumeData(for: release.name)

        let archiveURL = try await networkProvider.download(
            from: release.downloadURL,
            resumeData: resumeData
        ) { progress in
            guard let emitted = progressGate.accept(progress) else { return }
            progressObserver.onNext(emitted)
        }

        try Task.checkCancellation()

        let finalBytes = progressGate.latestBytes
        downloadProgressObserver.onNext(
            UpdateDownloadProgress(
                phase: .verifying,
                bytesWritten: finalBytes.written,
                totalBytesExpected: finalBytes.total
            )
        )

        do {
            guard try FileProvider.sha256Hex(of: archiveURL) == release.expectedSHA256 else {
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

    private func sendUpdatedNotification() {

        guard let updated = localStorage.updatedVersion else { return }

        localStorage.updatedVersion = nil

        guard updated == BuildConfig.appVersion else { return }

        justUpdatedVersion = updated

        let content = UNMutableNotificationContent()
        content.title = Strings.AutoUpdate.updatedTo("\(BuildConfig.appVersion) 🎉")
        content.sound = .default
        content.categoryIdentifier = NotificationCategory.updated.identifier

        notificationProvider.send(id: .uuid, content)
    }

    private struct FetchedRelease {
        let tag: String
        let version: String
        let name: String
        let downloadURL: URL
        let details: UpdateReleaseDetails
    }

    private func fetchRelease() async throws -> FetchedRelease {

        let url = URL(string: "https://api.github.com/repos/ber-ners/Margin/releases/latest")!
        let etag = localStorage.cachedReleaseData != nil ? localStorage.releaseETag : nil
        let response = try await networkProvider.data(from: url, ifNoneMatch: etag)

        let data: Data
        switch response {
        case .modified(let newData, let newETag):
            data = newData
            localStorage.cachedReleaseData = newData
            if let newETag, !newETag.isEmpty {
                localStorage.releaseETag = newETag
            }
        case .notModified:
            guard let cached = localStorage.cachedReleaseData else {
                throw .unexpected("Missing cached release payload")
            }
            data = cached
        }

        struct Response: Decodable {
            struct Asset: Decodable {
                let name: String
                let browser_download_url: URL
                let size: Int64?
            }
            let tag_name: String?
            let name: String
            let body: String?
            let html_url: URL?
            let published_at: String?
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

        let trimmedNotes = release.body?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let releaseNotes = (trimmedNotes?.isEmpty == false) ? trimmedNotes : nil
        let releasePageURL: URL
        if let htmlURL = release.html_url, htmlURL.scheme?.lowercased() == "https" {
            releasePageURL = htmlURL
        } else {
            releasePageURL = URL(string: "https://github.com/ber-ners/Margin/releases/tag/\(tag)")
                ?? Self.fallbackReleasePageURL
        }
        let publishedAt = release.published_at.flatMap { ISO8601DateFormatter().date(from: $0) }
        let displayName = "v\(version)"

        return FetchedRelease(
            tag: tag,
            version: version,
            name: displayName,
            downloadURL: asset.browser_download_url,
            details: UpdateReleaseDetails(
                version: displayName,
                releaseNotes: releaseNotes,
                releasePageURL: releasePageURL,
                publishedAt: publishedAt,
                assetSize: asset.size,
                lastDownloadError: nil
            )
        )
    }

    private func fetchReleaseMetadata(tag: String) async throws -> [ReleaseMetadata: String] {

        let url = "https://github.com/ber-ners/Margin/releases/download/\(tag)/update.txt"
        let data = try await networkProvider.data(from: try URL(parse: url))

        guard let contents = String(data: data, encoding: .utf8) else {
            throw .unexpected("Could not decode update.txt")
        }

        return EnvParser.parse(text: contents)
    }

    private func checkReleaseImpl(userInitiated: Bool, existingStaged: StagedArchive? = nil) async throws {

        guard !BuildConfig.isUITesting else { return }

        if existingStaged == nil || userInitiated {
            statusObserver.onNext(.fetching)
        }

        let release = try await fetchRelease()
        try Task.checkCancellation()

        guard isNewerVersion(release.version, than: BuildConfig.shortVersion) else {
            if let stale = releaseState.set(nil) {
                try? fileProvider.removeItem(at: stale)
            }
            releaseDetailsObserver.onNext(nil)
            localStorage.lastCheckedVersion = release.name
            statusObserver.onNext(.initial)
            if userInitiated {
                errorObserver.onNext(.check(.latest))
            }
            return
        }

        if !userInitiated, localStorage.skippedUpdateVersion == release.name {
            if let stale = releaseState.set(nil) {
                try? fileProvider.removeItem(at: stale)
            }
            releaseDetailsObserver.onNext(nil)
            statusObserver.onNext(.initial)
            return
        }

        let env = try await fetchReleaseMetadata(tag: release.tag)
        try Task.checkCancellation()

        guard
            let marketingVersion = env[.MARKETING_VERSION],
            marketingVersion == release.version
        else {
            // env file is outdated, re-check later
            if existingStaged == nil { statusObserver.onNext(.initial) }
            return
        }

        guard
            let targetOS = env[.MACOSX_DEPLOYMENT_TARGET],
            isOperatingSystemAtLeast(targetOS)
        else {
            if let stale = releaseState.set(nil) {
                try? fileProvider.removeItem(at: stale)
            }
            releaseDetailsObserver.onNext(nil)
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
            if existingStaged == nil { statusObserver.onNext(.initial) }
            return
        }

        if let publicKey = ed25519PublicKey, !publicKey.isEmpty {
            guard
                let signature = env[.ARCHIVE_SIGNATURE],
                let signedPayload = "\(release.tag)\n\(expectedSHA256)".data(using: .utf8),
                FileProvider.verifyEd25519Signature(
                    signatureBase64: signature,
                    message: signedPayload,
                    publicKeyBase64: publicKey
                )
            else {
                if existingStaged == nil { statusObserver.onNext(.initial) }
                return
            }
        }

        let nextRelease = Release(
            tag: release.tag,
            version: release.version,
            name: release.name,
            downloadURL: release.downloadURL,
            expectedSHA256: expectedSHA256,
            details: release.details
        )

        // Preserve an already-staged & verified archive for the exact same version & checksum.
        if let existingStaged,
           existingStaged.release.name == nextRelease.name,
           existingStaged.release.expectedSHA256 == nextRelease.expectedSHA256,
           FileManager.default.fileExists(atPath: existingStaged.archiveURL.path) {
            _ = releaseState.set(nextRelease)
            releaseDetailsObserver.onNext(nextRelease.details)
            statusObserver.onNext(.readyToInstall(nextRelease.name))
            return
        }

        if let stale = releaseState.set(nextRelease) {
            try? fileProvider.removeItem(at: stale)
        }
        releaseDetailsObserver.onNext(release.details)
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

    private func clearSkippedIfMatching(_ version: String) {
        if localStorage.skippedUpdateVersion == version {
            localStorage.skippedUpdateVersion = nil
        }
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

    @discardableResult
    private func install(
        version: String,
        archiveUrl: URL,
        removeArchiveOnCancel: Bool,
        cancelledStatus: UpdateStatus
    ) async throws -> Bool {

        let containerUrl = getAppContainingFolderUrl()

        if let available = fileProvider.availableDiskSpace(at: containerUrl) {
            let archiveBytes = fileProvider.fileSize(at: archiveUrl) ?? 0
            let required = max(Self.minimumFreeDiskBytes, archiveBytes * 3)
            if available < required {
                try? fileProvider.removeItem(at: archiveUrl)
                throw .unexpected(Strings.AutoUpdate.Failed.insufficientSpace)
            }
        }

        let didInstall: Bool
        do {
            // A successful relaunch can exit the process before this method returns,
            // so clean up the archive right after installation (before relaunching).
            var shouldRemove = removeArchiveOnCancel
            defer {
                if shouldRemove {
                    try? fileProvider.removeItem(at: archiveUrl)
                }
            }
            didInstall = try await withSecurityScope(for: containerUrl) { secureUrl in
                downloadProgressObserver.onNext(UpdateDownloadProgress(phase: .installing))
                let appUrl = secureUrl.withAppComponent()
                try fileProvider.installUpdate(at: appUrl, archive: archiveUrl, version: version)
            }
            if didInstall {
                shouldRemove = true
            }
        }

        // if there's no error, the user just cancelled
        guard didInstall else {
            downloadProgressObserver.onNext(nil)
            statusObserver.onNext(cancelledStatus)
            return false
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

        return true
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
            NSLog("AutoUpdater failed to create installation bookmark: %@", String(describing: error))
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

    static func userFacingErrorMessage(for error: Error) -> String {
        let unwrapped: Error
        if let resumeError = error as? DownloadResumeError {
            unwrapped = resumeError.underlying
        } else {
            unwrapped = error
        }

        if let networkError = unwrapped as? NetworkServiceError {
            return networkError.localizedDescription
        }

        if let urlError = unwrapped as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
                return Strings.AutoUpdate.Failed.offline
            case .timedOut:
                return Strings.AutoUpdate.Failed.timedOut
            case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
                return Strings.AutoUpdate.Failed.unreachable
            default:
                break
            }
        }

        return unwrapped.localizedDescription
    }
}

private final class DownloadProgressCoalescer: @unchecked Sendable {

    private let lock = NSLock()
    private var lastEmittedFraction: Double?
    private var lastEmittedBytes: Int64 = -1
    private var lastBytesWritten: Int64 = 0
    private var lastTotalExpected: Int64?
    private var lastSampleTime: CFAbsoluteTime?
    private var lastSampleBytes: Int64 = 0
    private var smoothedBytesPerSecond: Double?

    var latestBytes: (written: Int64, total: Int64?) {
        lock.withLock { (lastBytesWritten, lastTotalExpected) }
    }

    func accept(_ progress: DownloadProgress) -> UpdateDownloadProgress? {
        lock.withLock {
            let now = CFAbsoluteTimeGetCurrent()
            let previousBytes = lastBytesWritten
            lastBytesWritten = max(lastBytesWritten, progress.bytesWritten)
            if let total = progress.totalBytesExpected, total > 0 {
                lastTotalExpected = total
            }

            if let prevTime = lastSampleTime {
                let dt = now - prevTime
                let delta = lastBytesWritten - lastSampleBytes
                if dt >= 0.25, delta > 0 {
                    let instantRate = Double(delta) / dt
                    if let existing = smoothedBytesPerSecond {
                        smoothedBytesPerSecond = existing * 0.65 + instantRate * 0.35
                    } else {
                        smoothedBytesPerSecond = instantRate
                    }
                    lastSampleTime = now
                    lastSampleBytes = lastBytesWritten
                }
            } else if lastBytesWritten > previousBytes {
                lastSampleTime = now
                lastSampleBytes = lastBytesWritten
            }

            let eta: TimeInterval?
            if let rate = smoothedBytesPerSecond, rate > 0,
               let total = lastTotalExpected, total > lastBytesWritten {
                eta = Double(total - lastBytesWritten) / rate
            } else {
                eta = nil
            }

            let candidate = UpdateDownloadProgress(
                phase: .downloading,
                bytesWritten: lastBytesWritten,
                totalBytesExpected: lastTotalExpected,
                bytesPerSecond: smoothedBytesPerSecond,
                estimatedSecondsRemaining: eta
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
