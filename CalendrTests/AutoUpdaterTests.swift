//
//  AutoUpdaterTests.swift
//  CalendrTests
//
//  Created by Paker on 16/06/2026.
//

import CryptoKit
import Foundation
import RxSwift
import Testing
@testable import Calendr

class AutoUpdaterTests {

    let disposeBag = DisposeBag()

    let launchServices = MockLaunchServiceProvider()
    let localStorage = MockLocalStorageProvider()
    let notificationProvider = MockLocalNotificationProvider()
    let networkProvider = MockNetworkServiceProvider()
    let fileProvider = MockFileProvider()
    let saveModalFactory = MockSaveModalFactory()

    lazy var updater = AutoUpdater(
        launchServices: launchServices,
        localStorage: localStorage,
        notificationProvider: notificationProvider,
        networkProvider: networkProvider,
        fileProvider: fileProvider,
        bundleInfo: .main,
        updatesEnabled: true,
        saveModalFactory: saveModalFactory
    )

    private var tempDirs: [URL] = []

    init() {
        localStorage.reset()
    }

    deinit {
        saveModalFactory.cancel()
        for dir in tempDirs {
            try? FileManager.default.removeItem(at: dir)
        }
        tempDirs.removeAll()
    }

    // MARK: - NotificationAction mapping via notificationTap

    @Test func testNotificationTap_mapsNewVersion_default() {

        var received: AutoUpdater.NotificationAction?

        updater.notificationTap
            .bind { received = $0 }
            .disposed(by: disposeBag)

        notificationProvider.simulateNotificationTap(.init(category: .newVersion, actionId: nil))

        guard case .newVersion(.default) = received else {
            Issue.record("Expected .newVersion(.default), got \(String(describing: received))")
            return
        }
    }

    @Test func testNotificationTap_withNewVersionCategory_install() {

        var received: AutoUpdater.NotificationAction?

        updater.notificationTap
            .bind { received = $0 }
            .disposed(by: disposeBag)

        notificationProvider.simulateNotificationTap(.init(category: .newVersion, actionId: "install"))

        guard case .newVersion(.install) = received else {
            Issue.record("Expected .newVersion(.install), got \(String(describing: received))")
            return
        }
    }

    @Test func testNotificationTap_withUpdatedCategory_shouldTriggerDefaultAction() {

        var received: AutoUpdater.NotificationAction?

        updater.notificationTap
            .bind { received = $0 }
            .disposed(by: disposeBag)

        notificationProvider.simulateNotificationTap(.init(category: .updated, actionId: nil))

        guard case .updated = received else {
            Issue.record("Expected .updated(.default), got \(String(describing: received))")
            return
        }
    }

    @Test func testNotificationTap_mapsNewVersion_unknownActionId() {

        var received: AutoUpdater.NotificationAction?

        updater.notificationTap
            .bind { received = $0 }
            .disposed(by: disposeBag)

        notificationProvider.simulateNotificationTap(.init(category: .newVersion, actionId: "unknown"))

        guard case .newVersion(.default) = received else {
            Issue.record("Expected .newVersion(.default) for unknown action, got \(String(describing: received))")
            return
        }
    }

    // MARK: - Initial status

    @Test func testInitialStatus() {

        var status: UpdateStatus?

        updater.status
            .bind { status = $0 }
            .disposed(by: disposeBag)

        guard case .initial = status else {
            Issue.record("Expected .initial, got \(String(describing: status))")
            return
        }
    }

    // MARK: - checkRelease

    @Test func testCheckRelease_userInitiated_authorizationDenied_shouldStillFetch() async throws {

        let json = makeReleaseJSON(name: "v99.0.0")
        let env = makeReleaseMetadata(version: "99.0.0")
        networkProvider.m_dataHandler = mockResponses(release: json, metadata: env)

        var statuses: [UpdateStatus] = []
        updater.status
            .bind { statuses.append($0) }
            .disposed(by: disposeBag)

        var sentNotifications = 0
        notificationProvider.m_requestAuthorization = false
        notificationProvider.spySendNotification = { _, _ in
            sentNotifications += 1
            return true
        }

        await updater.checkRelease(userInitiated: true)

        #expect(statuses == [.initial, .fetching, .newVersion("v99.0.0")])
        #expect(sentNotifications == 0)
        #expect(localStorage.lastCheckedVersion == "v99.0.0")
    }

    @Test func testCheckRelease_background_authorizationDenied_shouldNotSendNotification() async throws {

        let json = makeReleaseJSON(name: "v99.0.0")
        let env = makeReleaseMetadata(version: "99.0.0")
        networkProvider.m_dataHandler = mockResponses(release: json, metadata: env)

        var sentNotifications = 0
        notificationProvider.m_requestAuthorization = false
        notificationProvider.spySendNotification = { _, _ in
            sentNotifications += 1
            return true
        }

        await updater.checkRelease(userInitiated: false)

        #expect(sentNotifications == 0)
        #expect(localStorage.lastCheckedVersion == nil)
    }

    @Test func testCheckRelease_latestVersion_resetsToInitial() async throws {

        let json = makeReleaseJSON(name: BuildConfig.appVersion)
        let env = makeReleaseMetadata(version: BuildConfig.shortVersion)

        networkProvider.m_dataHandler = mockResponses(release: json, metadata: env)

        var statuses: [UpdateStatus] = []

        updater.status
            .bind { statuses.append($0) }
            .disposed(by: disposeBag)

        var error: UpdateError?

        updater.error
            .bind { error = $0 }
            .disposed(by: disposeBag)

        await updater.checkRelease(userInitiated: true)

        #expect(statuses == [.initial, .fetching, .initial])
        #expect(localStorage.lastCheckedVersion == BuildConfig.appVersion)
        #expect(try #require(error) == .check(.latest))
    }

    @Test func testCheckRelease_latestVersion_inBackground_shouldNotReportError() async throws {

        let json = makeReleaseJSON(name: BuildConfig.appVersion)
        let env = makeReleaseMetadata(version: BuildConfig.shortVersion)

        networkProvider.m_dataHandler = mockResponses(release: json, metadata: env)

        var error: UpdateError?

        updater.error
            .bind { error = $0 }
            .disposed(by: disposeBag)

        await updater.checkRelease(userInitiated: false)

        #expect(error == nil)
    }

    @Test func testCheckRelease_newVersion_updatesStatus() async {

        let initialExpectation = expectation(description: "Initial")
        let fetchExpectation = expectation(description: "Fetching")
        let newVersionExpectation = expectation(description: "New Version")

        let json = makeReleaseJSON(name: "v99.0.0")
        let env = makeReleaseMetadata(version: "99.0.0")

        networkProvider.m_dataHandler = mockResponses(release: json, metadata: env)

        updater.status
            .enumerated()
            .bind {
                switch $0 {
                    case (0, .initial): initialExpectation.fulfill()
                    case (1, .fetching): fetchExpectation.fulfill()

                    case (2, .newVersion(let v)):
                        newVersionExpectation.fulfill()
                        #expect(v == "v99.0.0")

                    default: Issue.record("Unexpected status: \($0)")
                }
            }
            .disposed(by: disposeBag)

        await updater.checkRelease(userInitiated: false)

        await fulfillment(of: [initialExpectation, fetchExpectation, newVersionExpectation])
    }

    @Test func testCheckRelease_newVersion_setsLastCheckedVersion() async {

        let newVersionExpectation = expectation(description: "New Version")

        let json = makeReleaseJSON(name: "v99.0.0")
        let env = makeReleaseMetadata(version: "99.0.0")

        networkProvider.m_dataHandler = mockResponses(release: json, metadata: env)

        updater.status
            .bind {
                if case .newVersion = $0 {
                    newVersionExpectation.fulfill()
                }
            }
            .disposed(by: disposeBag)

        await updater.checkRelease(userInitiated: true)

        await fulfillment(of: [newVersionExpectation])

        #expect(localStorage.lastCheckedVersion == "v99.0.0")
    }

    @Test func testCheckRelease_missingAsset_reportsError() async {

        let json = makeReleaseJSON(name: "v99.0.0", assetName: "Other.zip")
        let env = makeReleaseMetadata(version: "99.0.0")

        networkProvider.m_dataHandler = mockResponses(release: json, metadata: env)

        var error: UpdateError?

        updater.error
            .bind { error = $0 }
            .disposed(by: disposeBag)

        await updater.checkRelease(userInitiated: true)

        guard let error else {
            Issue.record("Expected error")
            return
        }
        guard case .check = error else {
            Issue.record("Unexpected error \(error)")
            return
        }
        #expect(error.title == Strings.AutoUpdate.Failed.check)
        #expect(error.message == "Missing release asset")
    }

    @Test func testCheckRelease_networkError_reportsError() async {

        networkProvider.m_dataHandler = { _ in
            throw UnexpectedError(message: "Network failed")
        }

        var statuses: [UpdateStatus] = []

        updater.status
            .bind { statuses.append($0) }
            .disposed(by: disposeBag)

        var error: UpdateError?

        updater.error
            .bind { error = $0 }
            .disposed(by: disposeBag)

        await updater.checkRelease(userInitiated: true)

        #expect(statuses == [.initial, .fetching, .initial])

        guard let error else {
            Issue.record("Expected error")
            return
        }
        guard case .check = error else {
            Issue.record("Unexpected error \(error)")
            return
        }
        #expect(error.title == Strings.AutoUpdate.Failed.check)
        #expect(error.message == "Network failed")
    }

    @Test func testCheckRelease_emptyResponse_reportsError() async {

        await assertCheckRelease_invalidData(Data())
    }

    @Test func testCheckRelease_htmlResponse_reportsError() async {

        await assertCheckRelease_invalidData(Data("<html><body>Not Found</body></html>".utf8))
    }

    private func assertCheckRelease_invalidData(_ data: Data) async {

        networkProvider.m_dataHandler = { _ in data }

        var statuses: [UpdateStatus] = []

        updater.status
            .bind { statuses.append($0) }
            .disposed(by: disposeBag)

        var error: UpdateError?

        updater.error
            .bind { error = $0 }
            .disposed(by: disposeBag)

        await updater.checkRelease(userInitiated: true)

        #expect(statuses == [.initial, .fetching, .initial])

        guard case .check = error else {
            Issue.record("Unexpected error \(String(describing: error))")
            return
        }
        #expect(error?.title == Strings.AutoUpdate.Failed.check)
    }

    // MARK: - downloadAndInstall

    @Test func testDownloadAndInstall_withoutRelease_resetsToInitial() async {

        var statuses: [UpdateStatus] = []

        updater.status
            .bind { statuses.append($0) }
            .disposed(by: disposeBag)

        await updater.downloadAndInstallAsync()

        #expect(statuses == [.initial])
    }

    @Test func testDownloadAndInstall_downloadError_reportsError() async {

        let initialExpectation = expectation(description: "Initial")
        let fetchExpectation = expectation(description: "Fetching")
        let newVersionExpectation = expectation(description: "New Version")
        let downloadingExpectation = expectation(description: "Downloading")
        let rollbackExpectation = expectation(description: "Rollback")

        // First set up a release via checkRelease
        let json = makeReleaseJSON(name: "v99.0.0")
        let env = makeReleaseMetadata(version: "99.0.0")

        networkProvider.m_dataHandler = mockResponses(release: json, metadata: env)

        networkProvider.m_downloadHandler = { _ in
            throw UnexpectedError(message: "Download failed")
        }

        updater.status
            .enumerated()
            .bind {
                switch $0 {
                    case (0, .initial): initialExpectation.fulfill()
                    case (1, .fetching): fetchExpectation.fulfill()
                    case (2, .newVersion("v99.0.0")): newVersionExpectation.fulfill()
                    case (3, .downloading("v99.0.0")): downloadingExpectation.fulfill()
                    case (4, .initial): rollbackExpectation.fulfill()
                    default: Issue.record("Unexpected status: \($0)")
                }
            }
            .disposed(by: disposeBag)

        var error: UpdateError?

        updater.error
            .bind { error = $0 }
            .disposed(by: disposeBag)

        await updater.checkRelease(userInitiated: true)

        await fulfillment(of: [initialExpectation, fetchExpectation, newVersionExpectation])

        #expect(error == nil)

        await updater.downloadAndInstallAsync()

        await fulfillment(of: [downloadingExpectation, rollbackExpectation])

        guard let error else {
            Issue.record("Expected error")
            return
        }
        guard case .download = error else {
            Issue.record("Unexpected error \(error)")
            return
        }
        #expect(error.title == Strings.AutoUpdate.Failed.download)
        #expect(error.message == "Download failed")
    }

    @Test func testDownloadAndInstall_setsDownloadingStatus() async throws {

        let initialExpectation = expectation(description: "Initial")
        let fetchExpectation = expectation(description: "Fetching")
        let newVersionExpectation = expectation(description: "New Version")
        let downloadingExpectation = expectation(description: "Downloading")

        let rollbackExpectation = expectation(description: "Rollback")
        rollbackExpectation.isInverted = true

        let errorExpectation = expectation(description: "Error")
        errorExpectation.isInverted = true

        // First set up a release via checkRelease
        let json = makeReleaseJSON(name: "v99.0.0")
        let env = makeReleaseMetadata(version: "99.0.0")

        networkProvider.m_dataHandler = mockResponses(release: json, metadata: env)

        let archiveURL = try makeFixtureArchive()
        networkProvider.m_downloadHandler = { _ in archiveURL }

        // hang on the permission prompt so the flow stalls at downloading
        saveModalFactory.hang = true

        // scoped locally so the subscription is released before tearDown cancels the
        // hanging modal, which would otherwise emit a trailing rollback status
        let localBag = DisposeBag()

        updater.status
            .enumerated()
            .bind {
                switch $0 {
                    case (0, .initial): initialExpectation.fulfill()
                    case (1, .fetching): fetchExpectation.fulfill()
                    case (2, .newVersion("v99.0.0")): newVersionExpectation.fulfill()
                    case (3, .downloading("v99.0.0")): downloadingExpectation.fulfill()
                    case (_, .initial): rollbackExpectation.fulfill()
                    default: Issue.record("Unexpected status: \($0)")
                }
            }
            .disposed(by: localBag)

        updater.error
            .bind { _ in
                errorExpectation.fulfill()
            }
            .disposed(by: localBag)

        await updater.checkRelease(userInitiated: true)

        await fulfillment(of: [initialExpectation, fetchExpectation, newVersionExpectation])

        await updater.downloadAndInstall()

        await fulfillment(of: [downloadingExpectation, errorExpectation, rollbackExpectation])
    }

    // MARK: - Installation flow

    @Test func testInstall_permissionDenied_returnsToNewVersion() async throws {

        let containerURL = makeTempDir()
        let updater = makeInstallUpdater(containerURL: containerURL)

        let initialExpectation = expectation(description: "Initial")
        let fetchExpectation = expectation(description: "Fetching")
        let newVersionExpectation = expectation(description: "New Version")
        let downloadingExpectation = expectation(description: "Downloading")
        let backToNewVersionExpectation = expectation(description: "Back to New Version")

        let json = makeReleaseJSON(name: "v99.0.0")
        let env = makeReleaseMetadata(version: "99.0.0")

        networkProvider.m_dataHandler = mockResponses(release: json, metadata: env)
        let archiveURL = try makeFixtureArchive()
        networkProvider.m_downloadHandler = { _ in archiveURL }
        var removedItem: URL?
        fileProvider.spyRemoveItem = { removedItem = $0 }

        saveModalFactory.response = .cancel

        var relaunchURL: URL?
        launchServices.didRelaunch = { relaunchURL = $0 }

        updater.status
            .enumerated()
            .bind {
                switch $0 {
                    case (0, .initial): initialExpectation.fulfill()
                    case (1, .fetching): fetchExpectation.fulfill()
                    case (2, .newVersion("v99.0.0")): newVersionExpectation.fulfill()
                    case (3, .downloading("v99.0.0")): downloadingExpectation.fulfill()
                    case (4, .newVersion("v99.0.0")): backToNewVersionExpectation.fulfill()
                    default: Issue.record("Unexpected status: \($0)")
                }
            }
            .disposed(by: disposeBag)

        await updater.checkRelease(userInitiated: true)

        await fulfillment(of: [initialExpectation, fetchExpectation, newVersionExpectation])

        await updater.downloadAndInstallAsync()

        await fulfillment(of: [downloadingExpectation, backToNewVersionExpectation])

        #expect(saveModalFactory.spyMakeCalled)
        #expect(relaunchURL == nil)
        #expect(localStorage.updatedVersion == nil)
        #expect(localStorage.installationBookmark == nil)
        #expect(removedItem == archiveURL)
    }

    @Test func testInstall_permissionGrantedWrongFolder_reportsInstallError() async throws {

        let containerURL = makeTempDir()
        let updater = makeInstallUpdater(containerURL: containerURL)

        await primeRelease(updater, version: "99.0.0")

        let archiveURL = try makeFixtureArchive()
        networkProvider.m_downloadHandler = { _ in archiveURL }
        saveModalFactory.response = .OK
        saveModalFactory.url = containerURL.appendingPathComponent("Wrong", isDirectory: true)

        var bookmarkSaved = false
        fileProvider.spyBookmarkData = { _ in bookmarkSaved = true; return Data() }

        var relaunchURL: URL?
        launchServices.didRelaunch = { relaunchURL = $0 }

        var error: UpdateError?
        let errorExpectation = expectation(description: "Error")

        updater.error
            .bind {
                error = $0
                errorExpectation.fulfill()
            }
            .disposed(by: disposeBag)

        await updater.downloadAndInstallAsync()

        await fulfillment(of: [errorExpectation])

        guard case .install = error else {
            Issue.record("Expected .install error, got \(String(describing: error))")
            return
        }
        #expect(error?.message == Strings.AutoUpdate.Replace.error)
        #expect(bookmarkSaved == false)
        #expect(relaunchURL == nil)
        #expect(localStorage.installationBookmark == nil)
    }

    @Test func testInstall_existingValidBookmark_usesSecurityScope() async throws {

        let containerURL = makeTempDir()
        let updater = makeInstallUpdater(containerURL: containerURL)

        await primeRelease(updater, version: "99.0.0")

        localStorage.installationBookmark = Data([1, 2, 3])

        let archiveURL = try makeFixtureArchive()
        networkProvider.m_downloadHandler = { _ in archiveURL }

        fileProvider.spyResolveSecurityScopedURL = { _ in (containerURL, false) }

        var startAccessed = false
        var stopAccessed = false
        fileProvider.spyStartAccessing = { _ in startAccessed = true; return true }
        fileProvider.spyStopAccessing = { _ in stopAccessed = true }

        // fail inside the security scope to short-circuit the archive extraction
        fileProvider.spyInstallUpdate = { _, _, _ in throw UnexpectedError(message: "replacement failed") }

        var error: UpdateError?
        let errorExpectation = expectation(description: "Error")

        updater.error
            .bind {
                error = $0
                errorExpectation.fulfill()
            }
            .disposed(by: disposeBag)

        await updater.downloadAndInstallAsync()

        await fulfillment(of: [errorExpectation])

        #expect(startAccessed)
        #expect(stopAccessed)
        #expect(saveModalFactory.spyMakeCalled == false)

        guard case .install = error else {
            Issue.record("Expected .install error, got \(String(describing: error))")
            return
        }
        #expect(error?.message == "replacement failed")
    }

    @Test func testInstall_replaceAppFails_savesBookmarkAndCleansUp() async throws {

        let containerURL = makeTempDir()
        let updater = makeInstallUpdater(containerURL: containerURL)

        let initialExpectation = expectation(description: "Initial")
        let fetchExpectation = expectation(description: "Fetching")
        let newVersionExpectation = expectation(description: "New Version")
        let downloadingExpectation = expectation(description: "Downloading")
        let rollbackExpectation = expectation(description: "Rollback")
        let errorExpectation = expectation(description: "Error")

        let json = makeReleaseJSON(name: "v99.0.0")
        let env = makeReleaseMetadata(version: "99.0.0")

        networkProvider.m_dataHandler = mockResponses(release: json, metadata: env)

        let archiveURL = try makeFixtureArchive()
        networkProvider.m_downloadHandler = { _ in archiveURL }

        saveModalFactory.response = .OK

        fileProvider.spyBookmarkData = { _ in Data([9, 9]) }
        fileProvider.spyInstallUpdate = { _, _, _ in throw UnexpectedError(message: "replacement failed") }

        var removedItem: URL?
        fileProvider.spyRemoveItem = { removedItem = $0 }

        var relaunchURL: URL?
        launchServices.didRelaunch = { relaunchURL = $0 }

        updater.status
            .enumerated()
            .bind {
                switch $0 {
                    case (0, .initial): initialExpectation.fulfill()
                    case (1, .fetching): fetchExpectation.fulfill()
                    case (2, .newVersion("v99.0.0")): newVersionExpectation.fulfill()
                    case (3, .downloading("v99.0.0")): downloadingExpectation.fulfill()
                    case (4, .initial): rollbackExpectation.fulfill()
                    default: Issue.record("Unexpected status: \($0)")
                }
            }
            .disposed(by: disposeBag)

        var error: UpdateError?
        updater.error
            .bind {
                error = $0
                errorExpectation.fulfill()
            }
            .disposed(by: disposeBag)

        await updater.checkRelease(userInitiated: true)

        await fulfillment(of: [initialExpectation, fetchExpectation, newVersionExpectation])

        await updater.downloadAndInstallAsync()

        await fulfillment(of: [downloadingExpectation, errorExpectation, rollbackExpectation])

        guard case .install = error else {
            Issue.record("Expected .install error, got \(String(describing: error))")
            return
        }
        #expect(localStorage.installationBookmark == Data([9, 9]))
        #expect(removedItem == archiveURL)
        #expect(relaunchURL == nil)
    }

    @Test func invalidSignaturePreservesInstalledApp() throws {
        let container = makeTempDir()
        let app = container.appendingPathComponent("Margin.app", isDirectory: true)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        let marker = app.appendingPathComponent("original")
        try Data([42]).write(to: marker)
        let archive = try makeAppZip(content: "unsigned")
        #expect(throws: (any Error).self) {
            try FileProvider().installUpdate(at: app, archive: archive, version: "v99.0.0")
        }
        #expect(try Data(contentsOf: marker) == Data([42]))
        #expect(try FileManager.default.contentsOfDirectory(atPath: container.path) == ["Margin.app"])
    }

    @Test func testInstall_success_relaunchesAndPersistsVersion() async throws {

        let containerURL = makeTempDir()
        let updater = makeInstallUpdater(containerURL: containerURL)

        let archiveURL = try makeAppZip(content: "v99.0.0")
        let sha256 = try FileProvider.sha256Hex(of: archiveURL)
        await primeRelease(updater, version: "99.0.0", sha256: sha256)

        networkProvider.m_downloadHandler = { _ in archiveURL }

        saveModalFactory.response = .OK
        fileProvider.spyBookmarkData = { _ in Data([5]) }
        let installed = containerURL.appendingPathComponent("Margin.app", isDirectory: true)
        try FileManager.default.createDirectory(at: installed, withIntermediateDirectories: true)
        fileProvider.spyInstallUpdate = { destination, archive, version in
            try FileProvider.stageUpdate(at: destination, archive: archive) { candidate in
                let data = try Data(contentsOf: candidate.appendingPathComponent("Contents/Info.plist"))
                #expect(String(decoding: data, as: UTF8.self) == version)
            }
        }
        var removedArchive: URL?
        fileProvider.spyRemoveItem = { removedArchive = $0 }

        var relaunchURL: URL?
        let relaunchExpectation = expectation(description: "Relaunch")
        launchServices.didRelaunch = {
            #expect(removedArchive == archiveURL)
            relaunchURL = $0
            relaunchExpectation.fulfill()
        }

        await updater.downloadAndInstallAsync()

        await fulfillment(of: [relaunchExpectation])

        let appURL = containerURL.appendingPathComponent("Margin.app", isDirectory: true)
        #expect(relaunchURL == appURL)
        #expect(localStorage.updatedVersion == "v99.0.0")
        #expect(localStorage.installationBookmark == Data([5]))

        let extractedFile = appURL.appendingPathComponent("Contents/Info.plist")
        #expect(FileManager.default.fileExists(atPath: extractedFile.path))
    }

    @Test func testInstall_relaunchFails_doesNotReportUpdateApplied() async throws {

        let containerURL = makeTempDir()
        let updater = makeInstallUpdater(containerURL: containerURL)

        let archiveURL = try makeAppZip(content: "v99.0.0")
        let sha256 = try FileProvider.sha256Hex(of: archiveURL)
        await primeRelease(updater, version: "99.0.0", sha256: sha256)

        networkProvider.m_downloadHandler = { _ in archiveURL }

        saveModalFactory.response = .OK
        fileProvider.spyBookmarkData = { _ in Data([5]) }
        let installed = containerURL.appendingPathComponent("Margin.app", isDirectory: true)
        try FileManager.default.createDirectory(at: installed, withIntermediateDirectories: true)
        fileProvider.spyInstallUpdate = { destination, archive, _ in
            try FileProvider.stageUpdate(at: destination, archive: archive) { _ in }
        }
        var removedItem: URL?
        fileProvider.spyRemoveItem = { removedItem = $0 }

        launchServices.didRelaunch = { _ in throw UnexpectedError(message: "launch failed") }

        var error: UpdateError?
        let errorExpectation = expectation(description: "Error")
        updater.error
            .bind { error = $0; errorExpectation.fulfill() }
            .disposed(by: disposeBag)

        await updater.downloadAndInstallAsync()
        await fulfillment(of: [errorExpectation])

        guard case .install(let message) = error else {
            Issue.record("Expected .install error, got \(String(describing: error))")
            return
        }
        #expect(message == "launch failed")
        #expect(localStorage.updatedVersion == nil)
        #expect(removedItem == archiveURL)
    }

    @Test func testDownloadAndInstall_archiveReadFailure_removesDownloadedFile() async {

        let updater = makeInstallUpdater(containerURL: makeTempDir())
        await primeRelease(updater, version: "99.0.0", sha256: String(repeating: "a", count: 64))

        let missingArchive = makeTempDir().appendingPathComponent("Missing.zip")
        networkProvider.m_downloadHandler = { _ in missingArchive }

        var installCalled = false
        fileProvider.spyInstallUpdate = { _, _, _ in installCalled = true }
        var removedItem: URL?
        fileProvider.spyRemoveItem = { removedItem = $0 }
        var relaunched = false
        launchServices.didRelaunch = { _ in relaunched = true }

        var error: UpdateError?
        let errorExpectation = expectation(description: "Error")
        updater.error
            .bind { error = $0; errorExpectation.fulfill() }
            .disposed(by: disposeBag)

        await updater.downloadAndInstallAsync()
        await fulfillment(of: [errorExpectation])

        guard case .download = error else {
            Issue.record("Expected .download error, got \(String(describing: error))")
            return
        }
        #expect(!installCalled)
        #expect(!relaunched)
        #expect(removedItem == missingArchive)
    }

    @Test func testDownloadAndInstall_checksumMismatch_reportsDownloadErrorAndSkipsInstall() async throws {

        let containerURL = makeTempDir()
        let updater = makeInstallUpdater(containerURL: containerURL)

        await primeRelease(updater, version: "99.0.0", sha256: String(repeating: "0", count: 64))

        let archiveURL = try makeAppZip(content: "v99.0.0")
        networkProvider.m_downloadHandler = { _ in archiveURL }

        var installCalled = false
        fileProvider.spyInstallUpdate = { _, _, _ in installCalled = true }

        var removedItem: URL?
        fileProvider.spyRemoveItem = { removedItem = $0 }

        var relaunched = false
        launchServices.didRelaunch = { _ in relaunched = true }

        var error: UpdateError?
        let errorExpectation = expectation(description: "Error")
        updater.error
            .bind {
                error = $0
                errorExpectation.fulfill()
            }
            .disposed(by: disposeBag)

        await updater.downloadAndInstallAsync()
        await fulfillment(of: [errorExpectation])

        guard case .download(let message) = error else {
            Issue.record("Expected .download error, got \(String(describing: error))")
            return
        }
        #expect(message == "Release archive checksum mismatch")
        #expect(!installCalled)
        #expect(!relaunched)
        #expect(removedItem == archiveURL)
    }

    @Test(arguments: [nil, "", "not-valid-hex"] as [String?])
    func testCheckRelease_invalidChecksumMetadata_skipsUpdate(checksum: String?) async {

        var statuses: [UpdateStatus] = []
        updater.status
            .bind { statuses.append($0) }
            .disposed(by: disposeBag)

        var error: UpdateError?
        updater.error
            .bind { error = $0 }
            .disposed(by: disposeBag)

        let json = makeReleaseJSON(name: "v99.0.0")
        let env = makeReleaseMetadata(version: "99.0.0", sha256: checksum)
        networkProvider.m_dataHandler = mockResponses(release: json, metadata: env)

        await updater.checkRelease(userInitiated: true)

        #expect(statuses == [.initial, .fetching, .initial])
        #expect(localStorage.lastCheckedVersion == nil)
        #expect(error == nil)
    }

    @Test func testRejectedRecheckInvalidatesPreviouslyOfferedDownload() async {
        await primeRelease(updater, version: "99.0.0")
        networkProvider.m_dataHandler = mockResponses(
            release: makeReleaseJSON(name: "v99.0.0"),
            metadata: makeReleaseMetadata(version: "99.0.0", sha256: nil)
        )
        networkProvider.m_downloadHandler = { _ in
            Issue.record("A stale notification must not download a rejected release")
            throw URLError(.badServerResponse)
        }

        await updater.checkRelease(userInitiated: false)
        var error: UpdateError?
        updater.error.bind { error = $0 }.disposed(by: disposeBag)
        await updater.downloadAndInstallAsync()
        #expect(error == .install("Missing release"))
    }

    @Test(arguments: ["x.1", "1..0", "-1.0", "1.0.0.0", "1.0beta"])
    func testMalformedDeploymentTargetIsRejected(target: String) {
        #expect(!isOperatingSystemAtLeast(target))
    }

    @Test func testValidateUpdateCandidate_acceptsValidAdHocBundleAndRejectsTamperedOrWrongIdentity() throws {
        let validBundle = Bundle.main.bundleURL
        try FileProvider.validateUpdateCandidate(
            at: validBundle,
            expectedVersion: BuildConfig.appVersion,
            currentAppURL: validBundle,
            expectedBundleIdentifier: BuildConfig.bundleIdentifier
        )

        #expect(throws: (any Error).self) {
            try FileProvider.validateUpdateCandidate(
                at: validBundle,
                expectedVersion: "v99.99.99",
                currentAppURL: validBundle,
                expectedBundleIdentifier: BuildConfig.bundleIdentifier
            )
        }

        #expect(throws: (any Error).self) {
            try FileProvider.validateUpdateCandidate(
                at: validBundle,
                expectedVersion: BuildConfig.appVersion,
                currentAppURL: validBundle,
                expectedBundleIdentifier: "io.github.ber-ners.Wrong"
            )
        }

        let copyDir = makeTempDir()
        let tamperedBundle = copyDir.appendingPathComponent("Margin.app", isDirectory: true)
        try FileManager.default.copyItem(at: validBundle, to: tamperedBundle)
        try Data("tampered".utf8).write(
            to: tamperedBundle.appendingPathComponent("Contents/Resources/tampered.txt")
        )
        #expect(throws: (any Error).self) {
            try FileProvider.validateUpdateCandidate(
                at: tamperedBundle,
                expectedVersion: BuildConfig.appVersion,
                currentAppURL: validBundle,
                expectedBundleIdentifier: BuildConfig.bundleIdentifier
            )
        }
    }

    // MARK: - Updated notification on init

    @Test func testInit_withUpdatedVersion_matchingAppVersion_sendsNotification() async {

        localStorage.updatedVersion = BuildConfig.appVersion

        let expectation = expectation(description: "notification")

        let notificationProvider = MockLocalNotificationProvider()

        notificationProvider.spySendNotification = { _, _ in
            expectation.fulfill()
            return true
        }

        let updater = AutoUpdater(
            launchServices: launchServices,
            localStorage: localStorage,
            notificationProvider: notificationProvider,
            networkProvider: networkProvider,
            fileProvider: fileProvider,
            bundleInfo: .main,
            updatesEnabled: true
        )

        await fulfillment(of: [expectation])

        #expect(localStorage.updatedVersion == nil)
        #expect(updater.justUpdatedVersion == BuildConfig.appVersion)
    }

    @Test func testInit_withUpdatedVersion_differentVersion_shouldNotSendNotification() async {

        localStorage.updatedVersion = "v0.0.1"

        let expectation = expectation(description: "notification")
        expectation.isInverted = true

        let notificationProvider = MockLocalNotificationProvider()

        notificationProvider.spySendNotification = { _, _ in
            expectation.fulfill()
            return true
        }

        let updater = AutoUpdater(
            launchServices: launchServices,
            localStorage: localStorage,
            notificationProvider: notificationProvider,
            networkProvider: networkProvider,
            fileProvider: fileProvider,
            bundleInfo: .main,
            updatesEnabled: true
        )

        await fulfillment(of: [expectation])

        #expect(localStorage.updatedVersion == nil)
        #expect(updater.justUpdatedVersion == nil)
    }

    @Test func testInit_withoutUpdatedVersion_shouldNotSendNotification() async {

        let expectation = expectation(description: "notification")
        expectation.isInverted = true

        let notificationProvider = MockLocalNotificationProvider()

        notificationProvider.spySendNotification = { _, _ in
            expectation.fulfill()
            return true
        }

        _ = AutoUpdater(
            launchServices: launchServices,
            localStorage: localStorage,
            notificationProvider: notificationProvider,
            networkProvider: networkProvider,
            fileProvider: fileProvider,
            bundleInfo: .main,
            updatesEnabled: true
        )

        await fulfillment(of: [expectation])
    }

    // MARK: - Notification categories registration

    @Test func testInit_registersNotificationCategories() {

        let notificationProvider = MockLocalNotificationProvider()

        _ = AutoUpdater(
            launchServices: launchServices,
            localStorage: localStorage,
            notificationProvider: notificationProvider,
            networkProvider: networkProvider,
            fileProvider: fileProvider,
            bundleInfo: .main,
            updatesEnabled: true
        )

        #expect(notificationProvider.spyRegisteredCategories.count == 2)

        let identifiers = notificationProvider.spyRegisteredCategories.map(\.identifier)
        #expect(identifiers.contains(LocalNotification.Category.newVersion.rawValue))
        #expect(identifiers.contains(LocalNotification.Category.updated.rawValue))
    }

    // MARK: - UpdateError properties

    @Test func testUpdateError_latest() {

        let error = UpdateError.check(.latest)
        #expect(error.style == .informational)
        #expect(error.title == Strings.AutoUpdate.Failed.latest)
        #expect(error.message == "")
    }

    @Test func testUpdateError_incompatible() {

        let error = UpdateError.check(.incompatible)
        #expect(error.style == .informational)
        #expect(error.title == Strings.AutoUpdate.Failed.incompatible)
        #expect(error.message == "")
    }

    @Test func testUpdateError_check() {

        let error = UpdateError.check(.error("test"))
        #expect(error.style == .critical)
        #expect(error.title == Strings.AutoUpdate.Failed.check)
        #expect(error.message == "test")
    }

    @Test func testUpdateError_download() {

        let error = UpdateError.download("test")
        #expect(error.style == .critical)
        #expect(error.title == Strings.AutoUpdate.Failed.download)
        #expect(error.message == "test")
    }

    @Test func testUpdateError_install() {

        let error = UpdateError.install("test")
        #expect(error.style == .critical)
        #expect(error.title == Strings.AutoUpdate.Failed.install)
        #expect(error.message == "test")
    }

    // MARK: - start / stop

    @Test func testStop_cancelsAutoCheck() async {
        let fetchStarted = expectation(description: "fetch started")
        let fetchCancelled = expectation(description: "fetch cancelled")
        fetchCancelled.expectedFulfillmentCount = 1
        let fetchFinished = expectation(description: "fetch finished")
        let (waitForFetch, releaseGate) = AutoUpdaterTestGate.make()

        let statusReset = expectation(description: "Cancelled check returned to initial")
        var statuses: [UpdateStatus] = []
        updater.status
            .bind { status in
                let returnedToInitial = statuses.last == .fetching && status == .initial
                statuses.append(status)
                if returnedToInitial { statusReset.fulfill() }
            }
            .disposed(by: disposeBag)

        networkProvider.m_dataHandler = { _ in
            fetchStarted.fulfill()
            defer { fetchFinished.fulfill() }
            await waitForFetch()
            #expect(Task.isCancelled)
            fetchCancelled.fulfill()
            try Task.checkCancellation()
            return Data()
        }

        await updater.start()
        await fulfillment(of: [fetchStarted])
        await updater.stop()
        await releaseGate()
        await fulfillment(of: [fetchCancelled, fetchFinished, statusReset])

        #expect(statuses == [.initial, .fetching, .initial])
    }

    // MARK: - Target OS support

    @Test func testCheckRelease_withSupportedTargetOS_shouldReportNewVersion() async {

        var statuses: [UpdateStatus] = []

        updater.status
            .bind { statuses.append($0) }
            .disposed(by: disposeBag)

        let json = makeReleaseJSON(name: "v99.0.0")
        let env = makeReleaseMetadata(version: "99.0.0")

        networkProvider.m_dataHandler = mockResponses(release: json, metadata: env)

        await updater.checkRelease(userInitiated: true)

        #expect(statuses == [.initial, .fetching, .newVersion("v99.0.0")])
        #expect(localStorage.lastCheckedVersion == "v99.0.0")
    }

    @Test func testCheckRelease_withUnsupportedTargetOS_shouldSkipUpdate() async throws {

        var statuses: [UpdateStatus] = []

        updater.status
            .bind { statuses.append($0) }
            .disposed(by: disposeBag)

        var error: UpdateError?

        updater.error
            .bind { error = $0 }
            .disposed(by: disposeBag)

        let json = makeReleaseJSON(name: "v99.0.0")
        let env = makeReleaseMetadata(version: "99.0.0", targetOS: "99.0")

        networkProvider.m_dataHandler = mockResponses(release: json, metadata: env)

        await updater.checkRelease(userInitiated: true)

        #expect(statuses == [.initial, .fetching, .initial])
        #expect(localStorage.lastCheckedVersion == "v99.0.0")
        #expect(try #require(error) == .check(.incompatible))
    }

    @Test func testCheckRelease_withUnsupportedTargetOS_inBackground_shouldNotReportError() async throws {

        var error: UpdateError?

        updater.error
            .bind { error = $0 }
            .disposed(by: disposeBag)

        let json = makeReleaseJSON(name: "v99.0.0")
        let env = makeReleaseMetadata(version: "99.0.0", targetOS: "99.0")

        networkProvider.m_dataHandler = mockResponses(release: json, metadata: env)

        await updater.checkRelease(userInitiated: false)

        #expect(error == nil)
    }

    @Test func testCheckRelease_withOutdatedEnvFile_shouldTemporarilySkipUpdate() async {

        var statuses: [UpdateStatus] = []

        updater.status
            .bind { statuses.append($0) }
            .disposed(by: disposeBag)

        var error: UpdateError?

        updater.error
            .bind { error = $0 }
            .disposed(by: disposeBag)

        let json = makeReleaseJSON(name: "v99.0.0")
        let env = makeReleaseMetadata(version: "88.0.0")

        networkProvider.m_dataHandler = mockResponses(release: json, metadata: env)

        await updater.checkRelease(userInitiated: true)

        #expect(statuses == [.initial, .fetching, .initial])
        #expect(localStorage.lastCheckedVersion == nil)
        #expect(error == nil)
    }

    @Test func testCheckRelease_marginTagAndVersionedAsset_updatesStatus() async {

        let newVersionExpectation = expectation(description: "New Version")
        let json = makeReleaseJSON(tagName: "margin-v99.0.0", name: "Margin 99.0.0", assetName: "Margin-99.0.0.zip")
        let env = makeReleaseMetadata(version: "99.0.0")
        var requestedURLs: [String] = []

        networkProvider.m_dataHandler = { url in
            requestedURLs.append(url.absoluteString)
            return try await self.mockResponses(release: json, metadata: env)(url)
        }

        updater.status
            .bind {
                if case .newVersion("v99.0.0") = $0 {
                    newVersionExpectation.fulfill()
                }
            }
            .disposed(by: disposeBag)

        await updater.checkRelease(userInitiated: false)

        await fulfillment(of: [newVersionExpectation])
        #expect(requestedURLs.contains { $0.contains("api.github.com/repos/ber-ners/Margin/releases/latest") })
        #expect(requestedURLs.contains { $0.contains("github.com/ber-ners/Margin/releases/download/margin-v99.0.0/update.txt") })
    }

    @Test func testCheckRelease_downgradeOrEqualVersion_isIgnored() async throws {

        let json = makeReleaseJSON(tagName: "margin-v0.0.0", name: "Margin 0.0.0", assetName: "Margin-0.0.0.zip")
        let env = makeReleaseMetadata(version: "0.0.0")
        networkProvider.m_dataHandler = mockResponses(release: json, metadata: env)

        var error: UpdateError?
        updater.error.bind { error = $0 }.disposed(by: disposeBag)

        await updater.checkRelease(userInitiated: true)

        #expect(try #require(error) == .check(.latest))
        #expect(isNewerVersion("0.2.0", than: "0.1.9"))
        #expect(isNewerVersion("1.0.0", than: "0.9.9"))
        #expect(!isNewerVersion("0.1.0", than: "0.1.0"))
        #expect(!isNewerVersion("0.0.9", than: "0.1.0"))
        #expect(!isNewerVersion("margin-v0.1.0", than: "0.1.0"))
        #expect(isNewerVersion("margin-v0.2.0", than: "0.1.0"))
        #expect(isNewerVersion("1.2.3", than: "1.2.3-rc.1"))
        #expect(!isNewerVersion("1.2.3-rc.1", than: "1.2.3"))
        #expect(!isNewerVersion("1.2.3", than: "1.2.3"))
    }

    @Test func testDownloadAndInstall_emitsPhasedDownloadProgressAndResets() async throws {

        let containerURL = makeTempDir()
        let updater = makeInstallUpdater(containerURL: containerURL)
        await primeRelease(updater, version: "99.0.0")

        let archiveURL = try makeFixtureArchive()
        networkProvider.m_downloadProgressHandler = { _, report in
            report(DownloadProgress(bytesWritten: 256, totalBytesExpected: 1024))
            report(DownloadProgress(bytesWritten: 512, totalBytesExpected: 1024))
            report(DownloadProgress(bytesWritten: 1024, totalBytesExpected: 1024))
            return archiveURL
        }

        saveModalFactory.response = .OK
        fileProvider.spyInstallUpdate = { _, _, _ in }

        var events: [UpdateDownloadProgress?] = []
        updater.downloadProgress
            .bind { events.append($0) }
            .disposed(by: disposeBag)

        await updater.downloadAndInstallAsync()

        #expect(try #require(events.first) == nil)
        #expect(events.contains(UpdateDownloadProgress(phase: .connecting)))
        #expect(events.contains(UpdateDownloadProgress(phase: .downloading, bytesWritten: 256, totalBytesExpected: 1024)))
        #expect(events.contains(UpdateDownloadProgress(phase: .downloading, bytesWritten: 512, totalBytesExpected: 1024)))
        #expect(events.contains(UpdateDownloadProgress(phase: .downloading, bytesWritten: 1024, totalBytesExpected: 1024)))
        #expect(events.contains(UpdateDownloadProgress(phase: .verifying, bytesWritten: 1024, totalBytesExpected: 1024)))
        #expect(events.contains(UpdateDownloadProgress(phase: .installing)))
        #expect(try #require(events.last) == nil)
    }

    @Test func testStagedDownloadAndInstall_twoStageFlow_stagesThenInstalls() async throws {

        let containerURL = makeTempDir()
        let updater = makeInstallUpdater(containerURL: containerURL)
        await primeRelease(updater, version: "99.0.0")

        let archiveURL = try makeFixtureArchive()
        networkProvider.m_resumableDownloadHandler = { _, _, report in
            report(DownloadProgress(bytesWritten: 1024, totalBytesExpected: 1024))
            return archiveURL
        }

        var installCalled = false
        fileProvider.spyInstallUpdate = { _, _, _ in installCalled = true }
        var relaunchURL: URL?
        launchServices.didRelaunch = { relaunchURL = $0 }

        var statuses: [UpdateStatus] = []
        updater.status
            .bind { statuses.append($0) }
            .disposed(by: disposeBag)

        await updater.downloadUpdateAsync()

        #expect(statuses.last == .readyToInstall("v99.0.0"))
        #expect(!installCalled)
        #expect(relaunchURL == nil)

        // Cancelling permission prompt during stage 2 preserves .readyToInstall and archive.
        saveModalFactory.response = .cancel
        var removedURLs: [URL] = []
        fileProvider.spyRemoveItem = { removedURLs.append($0) }

        await updater.installReadyUpdateAsync()
        #expect(statuses.last == .readyToInstall("v99.0.0"))
        #expect(!removedURLs.contains(archiveURL))

        // Confirming permission installs and relaunches.
        saveModalFactory.response = .OK
        await updater.installReadyUpdateAsync()
        #expect(installCalled)
        #expect(relaunchURL == containerURL.appendingPathComponent("Margin.app", isDirectory: true))
    }

    @Test func testDownloadUpdate_cancelAndRetryWithResumeData() async throws {

        let containerURL = makeTempDir()
        let updater = makeInstallUpdater(containerURL: containerURL)
        await primeRelease(updater, version: "99.0.0")

        let expectedResume = Data("partial-resume-token".utf8)
        let archiveURL = try makeFixtureArchive()
        var receivedResumeData: [Data?] = []
        var attempt = 0

        networkProvider.m_resumableDownloadHandler = { _, resumeData, _ in
            receivedResumeData.append(resumeData)
            attempt += 1
            if attempt == 1 {
                throw DownloadResumeError(underlying: CancellationError(), resumeData: expectedResume)
            }
            return archiveURL
        }

        var statuses: [UpdateStatus] = []
        updater.status.bind { statuses.append($0) }.disposed(by: disposeBag)
        var errors: [UpdateError] = []
        updater.error.bind { errors.append($0) }.disposed(by: disposeBag)

        await updater.downloadUpdateAsync()
        #expect(statuses.last == .newVersion("v99.0.0"))
        #expect(errors.isEmpty)

        await updater.downloadUpdateAsync()
        #expect(statuses.last == .readyToInstall("v99.0.0"))
        #expect(receivedResumeData.count == 2)
        #expect(receivedResumeData[0] == nil)
        #expect(receivedResumeData[1] == expectedResume)
    }

    @Test func testDownloadUpdate_failurePreservesNewVersionAndStoresInlineError() async {

        await primeRelease(updater, version: "99.0.0")
        networkProvider.m_resumableDownloadHandler = { _, _, _ in
            throw URLError(.timedOut)
        }

        var latestStatus: UpdateStatus?
        updater.status.bind { latestStatus = $0 }.disposed(by: disposeBag)
        var latestDetails: UpdateReleaseDetails?
        updater.releaseDetails.bind { latestDetails = $0 }.disposed(by: disposeBag)

        await updater.downloadUpdateAsync()

        #expect(latestStatus == .newVersion("v99.0.0"))
        #expect(latestDetails?.lastDownloadError == Strings.AutoUpdate.Failed.timedOut)
    }

    @Test func testSkipCurrentVersion_suppressesBackgroundCheck_allowsManualCheck() async {

        let json = makeReleaseJSON(name: "v99.0.0")
        let env = makeReleaseMetadata(version: "99.0.0")
        networkProvider.m_dataHandler = mockResponses(release: json, metadata: env)

        var latestStatus: UpdateStatus?
        updater.status.bind { latestStatus = $0 }.disposed(by: disposeBag)

        await updater.checkRelease(userInitiated: true)
        #expect(latestStatus == .newVersion("v99.0.0"))

        await updater.skipCurrentVersion()
        #expect(localStorage.skippedUpdateVersion == "v99.0.0")
        #expect(latestStatus == .initial)

        var sentNotifications = 0
        notificationProvider.spySendNotification = { _, _ in
            sentNotifications += 1
            return true
        }

        await updater.checkRelease(userInitiated: false)
        #expect(latestStatus == .initial)
        #expect(sentNotifications == 0)

        await updater.checkRelease(userInitiated: true)
        #expect(latestStatus == .newVersion("v99.0.0"))
    }

    @Test func testCheckRelease_usesETagAndCachedPayloadOn304() async {

        let json = makeReleaseJSON(name: "v99.0.0")
        let env = makeReleaseMetadata(version: "99.0.0")
        var observedETags: [String?] = []
        var callCount = 0

        networkProvider.m_conditionalDataHandler = { url, etag in
            if url.absoluteString.hasSuffix("releases/latest") {
                observedETags.append(etag)
                callCount += 1
                if callCount == 1 {
                    return .modified(json, etag: "\"etag-v99\"")
                }
                return .notModified
            }
            return .modified(env, etag: nil)
        }
        networkProvider.m_dataHandler = mockResponses(release: json, metadata: env)

        var latestStatus: UpdateStatus?
        updater.status.bind { latestStatus = $0 }.disposed(by: disposeBag)

        await updater.checkRelease(userInitiated: true)
        #expect(latestStatus == .newVersion("v99.0.0"))
        #expect(localStorage.releaseETag == "\"etag-v99\"")

        await updater.checkRelease(userInitiated: true)
        #expect(latestStatus == .newVersion("v99.0.0"))
        #expect(observedETags == [nil, "\"etag-v99\""])
    }

    @Test func testCheckRelease_ed25519SignatureVerification_enforcesValidSignatureWhenConfigured() async throws {

        let privateKey = Curve25519.Signing.PrivateKey()
        let publicKeyBase64 = privateKey.publicKey.rawRepresentation.base64EncodedString()
        let signedUpdater = AutoUpdater(
            launchServices: launchServices,
            localStorage: localStorage,
            notificationProvider: notificationProvider,
            networkProvider: networkProvider,
            fileProvider: fileProvider,
            bundleInfo: .main,
            updatesEnabled: true,
            saveModalFactory: saveModalFactory,
            ed25519PublicKey: publicKeyBase64
        )

        let json = makeReleaseJSON(name: "v99.0.0")
        var latestStatus: UpdateStatus?
        signedUpdater.status.bind { latestStatus = $0 }.disposed(by: disposeBag)

        // Missing signature must be rejected when public key is configured.
        let unsignedEnv = makeReleaseMetadata(version: "99.0.0")
        networkProvider.m_dataHandler = mockResponses(release: json, metadata: unsignedEnv)
        await signedUpdater.checkRelease(userInitiated: true)
        #expect(latestStatus == .initial)

        // Invalid signature must be rejected.
        let badEnv = Data((String(decoding: unsignedEnv, as: UTF8.self) + "\nARCHIVE_SIGNATURE=aW52YWxpZA==").utf8)
        networkProvider.m_dataHandler = mockResponses(release: json, metadata: badEnv)
        await signedUpdater.checkRelease(userInitiated: true)
        #expect(latestStatus == .initial)

        // Valid Ed25519 signature over "margin-v99.0.0\n<sha256>" is accepted.
        let payload = Data("margin-v99.0.0\n\(fixtureSHA256)".utf8)
        let signature = try privateKey.signature(for: payload).base64EncodedString()
        let validEnv = Data((String(decoding: unsignedEnv, as: UTF8.self) + "\nARCHIVE_SIGNATURE=\(signature)").utf8)
        networkProvider.m_dataHandler = mockResponses(release: json, metadata: validEnv)
        await signedUpdater.checkRelease(userInitiated: true)
        #expect(latestStatus == .newVersion("v99.0.0"))
    }

    @Test func testInstall_insufficientDiskSpace_failsBeforeInstalling() async throws {

        let containerURL = makeTempDir()
        let updater = makeInstallUpdater(containerURL: containerURL)
        await primeRelease(updater, version: "99.0.0")

        let archiveURL = try makeFixtureArchive()
        networkProvider.m_downloadHandler = { _ in archiveURL }
        fileProvider.spyAvailableDiskSpace = { _ in 1024 }

        var installCalled = false
        fileProvider.spyInstallUpdate = { _, _, _ in installCalled = true }

        var receivedError: UpdateError?
        updater.error.bind { receivedError = $0 }.disposed(by: disposeBag)

        await updater.downloadAndInstallAsync()

        #expect(!installCalled)
        #expect(receivedError == .install(Strings.AutoUpdate.Failed.insufficientSpace))
    }

    @Test func testCheckRelease_parsesReleaseNotesAndPageURL() async {

        let json = """
        {
            "tag_name": "margin-v99.0.0",
            "name": "Margin 99.0.0",
            "body": "## Added\\n- Native download animation",
            "html_url": "https://github.com/ber-ners/Margin/releases/tag/margin-v99.0.0",
            "published_at": "2026-12-25T12:00:00Z",
            "assets": [
                {
                    "name": "Margin-99.0.0.zip",
                    "browser_download_url": "https://example.com/Margin-99.0.0.zip",
                    "size": 18500000
                }
            ]
        }
        """.data(using: .utf8)!
        let env = makeReleaseMetadata(version: "99.0.0")
        networkProvider.m_dataHandler = mockResponses(release: json, metadata: env)

        var details: UpdateReleaseDetails?
        updater.releaseDetails.bind { details = $0 }.disposed(by: disposeBag)

        await updater.checkRelease(userInitiated: true)

        #expect(details?.version == "v99.0.0")
        #expect(details?.releaseNotes == "## Added\n- Native download animation")
        #expect(details?.releasePageURL.absoluteString == "https://github.com/ber-ners/Margin/releases/tag/margin-v99.0.0")
        #expect(details?.assetSize == 18_500_000)
        #expect(details?.publishedAt != nil)
    }

    // MARK: - Helpers

    private func makeFixtureArchive() throws -> URL {
        let archive = makeTempDir().appendingPathComponent("Margin.zip")
        try fixtureData.write(to: archive)
        return archive
    }

    private func makeTempDir() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempDirs.append(dir)
        return dir
    }

    private func makeInstallUpdater(containerURL: URL) -> AutoUpdater {
        AutoUpdater(
            launchServices: launchServices,
            localStorage: localStorage,
            notificationProvider: notificationProvider,
            networkProvider: networkProvider,
            fileProvider: fileProvider,
            bundleInfo: .init(
                bundleURL: containerURL.appendingPathComponent("Margin.app", isDirectory: true)
            ),
            updatesEnabled: true,
            saveModalFactory: saveModalFactory
        )
    }

    private func primeRelease(_ updater: AutoUpdater, version: String, sha256: String? = fixtureSHA256) async {
        let json = makeReleaseJSON(name: "v\(version)")
        let env = makeReleaseMetadata(version: version, sha256: sha256)
        networkProvider.m_dataHandler = mockResponses(release: json, metadata: env)

        let newVersionExpectation = expectation(description: "Primed New Version")
        let subscription = updater.status.subscribe(onNext: {
            if case .newVersion = $0 { newVersionExpectation.fulfill() }
        })
        defer { subscription.dispose() }

        await updater.checkRelease(userInitiated: true)
        await fulfillment(of: [newVersionExpectation])
    }

    private func mockResponses(release: Data, metadata: Data) -> (URL) async throws -> Data {
        {
            let url = $0.absoluteString

            if url.hasSuffix("releases/latest") {
                return release
            }

            if url.hasSuffix("update.txt") {
                return metadata
            }

            throw .unexpected("Unexpected url: \(url)")
        }
    }

    /// Builds a real zip containing a `Margin.app` bundle so the install flow can extract it.
    private func makeAppZip(content: String) throws -> URL {

        let work = makeTempDir()
        let appURL = work.appendingPathComponent("Margin.app", isDirectory: true)
        let contentsURL = appURL.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contentsURL, withIntermediateDirectories: true)
        try Data(content.utf8).write(to: contentsURL.appendingPathComponent("Info.plist"))

        let zipURL = makeTempDir().appendingPathComponent("Margin.zip")

        var coordinatorError: NSError?
        var copyError: Error?

        NSFileCoordinator().coordinate(readingItemAt: appURL, options: [.forUploading], error: &coordinatorError) { tempZipURL in
            do {
                try FileManager.default.copyItem(at: tempZipURL, to: zipURL)
            } catch {
                copyError = error
            }
        }

        if let coordinatorError { throw coordinatorError }
        if let copyError { throw copyError }

        return zipURL
    }

    private func makeReleaseJSON(tagName: String? = nil, name: String, assetName: String? = nil) -> Data {
        let tag = tagName ?? "margin-\(name)"
        let assetName = assetName ?? "Margin-\(tag.dropFirst(8)).zip"
        assert(tag.hasPrefix("v") || tag.hasPrefix("margin-v"))
        return """
        {
            "tag_name": "\(tag)",
            "name": "\(name)",
            "assets": [
                {
                    "name": "\(assetName)",
                    "browser_download_url": "https://example.com/\(assetName)"
                }
            ]
        }
        """.data(using: .utf8)!
    }

    private func makeReleaseMetadata(
        version: String,
        targetOS: String = operatingSystemVersion,
        sha256: String? = fixtureSHA256
    ) -> Data {
        assert(!version.hasPrefix("v"))
        var lines = [
            "MARKETING_VERSION=\(version)",
            "CURRENT_PROJECT_VERSION=1",
            "MACOSX_DEPLOYMENT_TARGET=\(targetOS)"
        ]
        if let sha256 {
            lines.append("ARCHIVE_SHA256=\(sha256)")
        }
        return lines.joined(separator: "\n").data(using: .utf8)!
    }
}

private actor AutoUpdaterTestGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    static func make() -> (wait: () async -> Void, `continue`: () async -> Void) {
        let gate = AutoUpdaterTestGate()
        return ({ await gate.wait() }, { await gate.continue() })
    }

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func `continue`() {
        isOpen = true
        let waiters = self.waiters
        self.waiters.removeAll()
        for waiter in waiters {
            waiter.resume()
        }
    }
}

// Tests that mock installation still exercise the real archive checksum check.
private let fixtureData = Data("Mock archive".utf8)
private let fixtureSHA256 = SHA256.hash(data: fixtureData).map { String(format: "%02x", $0) }.joined()

private let operatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion.description
