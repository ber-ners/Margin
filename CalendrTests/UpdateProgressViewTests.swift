//
//  UpdateProgressViewTests.swift
//  CalendrTests
//

import AppKit
import Foundation
import RxSwift
import Testing
@testable import Calendr

@MainActor
struct UpdateProgressViewTests {

    @Test func presentationState_mapsStatusAndProgress() {
        #expect(UpdatePresentationState.make(status: .initial, progress: nil) == .idle)
        #expect(UpdatePresentationState.make(status: .fetching, progress: nil) == .checking)
        #expect(
            UpdatePresentationState.make(status: .newVersion("v0.5.0"), progress: nil)
                == .available(version: "v0.5.0", details: nil)
        )

        let fallbackDownloading = UpdatePresentationState.make(status: .downloading("v0.5.0"), progress: nil)
        #expect(
            fallbackDownloading
                == .downloading(version: "v0.5.0", progress: UpdateDownloadProgress(phase: .connecting), details: nil)
        )

        let progress = UpdateDownloadProgress(phase: .downloading, bytesWritten: 512, totalBytesExpected: 1024)
        #expect(
            UpdatePresentationState.make(status: .downloading("v0.5.0"), progress: progress)
                == .downloading(version: "v0.5.0", progress: progress, details: nil)
        )

        #expect(
            UpdatePresentationState.make(status: .readyToInstall("v0.5.0"), progress: nil)
                == .readyToInstall(version: "v0.5.0", details: nil)
        )
    }

    @Test func byteFormatter_formatsAllPhasesAndSpeedETA() {
        #expect(UpdateByteFormatter.detailText(for: UpdateDownloadProgress(phase: .connecting)) == Strings.AutoUpdate.connecting)
        #expect(UpdateByteFormatter.detailText(for: UpdateDownloadProgress(phase: .downloading, bytesWritten: 0, totalBytesExpected: 1024)) == Strings.AutoUpdate.connecting)

        let knownTotal = UpdateByteFormatter.detailText(
            for: UpdateDownloadProgress(
                phase: .downloading,
                bytesWritten: 1_500_000,
                totalBytesExpected: 3_000_000,
                bytesPerSecond: 500_000,
                estimatedSecondsRemaining: 3
            )
        )
        #expect(knownTotal.contains("/"))
        #expect(knownTotal.contains("/s"))
        #expect(knownTotal.contains("3s"))

        let unknownTotal = UpdateByteFormatter.detailText(
            for: UpdateDownloadProgress(phase: .downloading, bytesWritten: 1_500_000, totalBytesExpected: nil)
        )
        #expect(!unknownTotal.contains("/"))
        #expect(!unknownTotal.isEmpty)

        #expect(UpdateByteFormatter.detailText(for: UpdateDownloadProgress(phase: .verifying)) == Strings.AutoUpdate.verifyingDetail)
        #expect(UpdateByteFormatter.detailText(for: UpdateDownloadProgress(phase: .installing)) == Strings.AutoUpdate.installingDetail)
    }

    @Test func releaseNotesFormatter_parsesHeadingsBulletsAndInlineMarkdown() {
        let markdown = """
        ## Added
        - Support **bold** and `code` in notes
        - Keep animations native
        """
        let rendered = UpdateReleaseNotesFormatter.attributedString(from: markdown, isDark: true)
        #expect(rendered.string.contains("Added"))
        #expect(rendered.string.contains("•  Support bold and code in notes"))
        #expect(!rendered.string.contains("**"))
    }

    @Test func bannerView_updatesTextAndAnimationsAcrossLifecycle() {
        let banner = UpdateProgressBannerView(reduceMotionProvider: { false })
        let window = makeVisibleWindow(hosting: banner, size: NSSize(width: 460, height: 120))
        defer { window.orderOut(nil) }

        banner.update(state: .checking, animated: false)
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(banner.renderedTitleText == Strings.AutoUpdate.fetchingReleases)
        #expect(banner.renderedDetailText == Strings.AutoUpdate.checkingChannel)
        #expect(banner.renderedPercentText.isEmpty)
        #expect(!banner.isTrackHidden)
        #expect(banner.hasActiveLoopAnimations)

        let details = UpdateReleaseDetails(
            version: "v0.5.0",
            releaseNotes: "## Added\n- Faster updates",
            releasePageURL: URL(string: "https://github.com/ber-ners/Margin/releases/tag/margin-v0.5.0")!,
            publishedAt: nil,
            assetSize: 10_000_000,
            lastDownloadError: Strings.AutoUpdate.Failed.timedOut
        )

        banner.update(state: .available(version: "v0.5.0", details: details), animated: false)
        #expect(banner.renderedTitleText == Strings.AutoUpdate.newVersion("v0.5.0"))
        #expect(banner.renderedDetailText.contains(Strings.AutoUpdate.readyToInstall))
        #expect(banner.renderedErrorText == Strings.AutoUpdate.Failed.timedOut)
        #expect(banner.isTrackHidden)
        #expect(banner.isSkipVisible)
        #expect(banner.isReleaseNotesToggleVisible)
        #expect(!banner.isReleaseNotesVisible)
        #expect(!banner.hasActiveLoopAnimations)

        banner.toggleReleaseNotesForTesting()
        #expect(banner.isReleaseNotesVisible)

        banner.update(
            state: .downloading(
                version: "v0.5.0",
                progress: UpdateDownloadProgress(phase: .downloading, bytesWritten: 5_000_000, totalBytesExpected: 10_000_000),
                details: details.withDownloadError(nil)
            ),
            animated: false
        )
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(banner.renderedTitleText == Strings.AutoUpdate.downloading("v0.5.0"))
        #expect(banner.renderedPercentText == "50%")
        #expect(!banner.isTrackHidden)
        #expect(banner.isCancelVisible)
        #expect(banner.renderedErrorText.isEmpty)
        #expect(banner.hasActiveLoopAnimations)

        banner.update(
            state: .downloading(
                version: "v0.5.0",
                progress: UpdateDownloadProgress(phase: .verifying, bytesWritten: 10_000_000, totalBytesExpected: 10_000_000),
                details: details.withDownloadError(nil)
            ),
            animated: false
        )
        #expect(banner.renderedTitleText == Strings.AutoUpdate.verifying)
        #expect(banner.renderedPercentText == "100%")
        #expect(!banner.isCancelVisible)
        #expect(banner.hasActiveLoopAnimations)

        banner.update(
            state: .downloading(
                version: "v0.5.0",
                progress: UpdateDownloadProgress(phase: .installing),
                details: details.withDownloadError(nil)
            ),
            animated: false
        )
        #expect(banner.renderedTitleText == Strings.AutoUpdate.installing)
        #expect(banner.renderedPercentText == "100%")
        #expect(banner.hasActiveLoopAnimations)

        banner.setFocusSessionActive(true)
        banner.update(
            state: .readyToInstall(version: "v0.5.0", details: details.withDownloadError(nil)),
            animated: false
        )
        #expect(banner.renderedTitleText == Strings.AutoUpdate.readyToRestart("v0.5.0"))
        #expect(banner.renderedDetailText == Strings.AutoUpdate.readyToRestartFocusSafe)
        #expect(banner.renderedPercentText == "100%")
        #expect(!banner.isTrackHidden)
        #expect(!banner.hasActiveLoopAnimations)

        banner.update(
            state: .downloading(
                version: "v0.5.0",
                progress: UpdateDownloadProgress(phase: .downloading, bytesWritten: 5_000_000, totalBytesExpected: 10_000_000),
                details: details.withDownloadError(nil)
            ),
            animated: false
        )
        #expect(banner.hasActiveLoopAnimations)

        banner.isHidden = true
        #expect(!banner.hasActiveLoopAnimations)

        banner.isHidden = false
        #expect(banner.hasActiveLoopAnimations)

        banner.update(state: .idle, animated: false)
        #expect(!banner.hasActiveLoopAnimations)
    }

    @Test func bannerView_respectsReduceMotion() {
        let banner = UpdateProgressBannerView(reduceMotionProvider: { true })
        let window = makeVisibleWindow(hosting: banner, size: NSSize(width: 460, height: 120))
        defer { window.orderOut(nil) }

        banner.update(state: .checking, animated: true)
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(!banner.hasActiveLoopAnimations)

        banner.update(
            state: .downloading(
                version: "v0.5.0",
                progress: UpdateDownloadProgress(phase: .downloading, bytesWritten: 2_500_000, totalBytesExpected: 10_000_000),
                details: nil
            ),
            animated: true
        )
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(banner.renderedPercentText == "25%")
        #expect(!banner.hasActiveLoopAnimations)
    }

    @Test func sidebarIndicator_togglesVisibilityAndOrbitAnimation() {
        let indicator = UpdateSidebarIndicatorView(reduceMotionProvider: { false })
        let window = makeVisibleWindow(hosting: indicator, size: NSSize(width: 40, height: 40))
        defer { window.orderOut(nil) }

        #expect(indicator.isHidden)
        #expect(!indicator.hasActiveLoopAnimation)

        indicator.update(state: .available(version: "v0.5.0", details: nil), animated: false)
        #expect(!indicator.isHidden)
        #expect(!indicator.hasActiveLoopAnimation)

        indicator.update(state: .checking, animated: false)
        #expect(!indicator.isHidden)
        #expect(indicator.hasActiveLoopAnimation)

        indicator.update(
            state: .downloading(
                version: "v0.5.0",
                progress: UpdateDownloadProgress(phase: .downloading, bytesWritten: 500, totalBytesExpected: 1000),
                details: nil
            ),
            animated: false
        )
        #expect(!indicator.isHidden)
        #expect(!indicator.hasActiveLoopAnimation)

        indicator.update(state: .readyToInstall(version: "v0.5.0", details: nil), animated: false)
        #expect(!indicator.isHidden)
        #expect(!indicator.hasActiveLoopAnimation)

        indicator.update(state: .idle, animated: false)
        #expect(indicator.isHidden)
        #expect(!indicator.hasActiveLoopAnimation)
    }

    @Test func networkServiceProvider_streamsChunkedDownloadProgress() async throws {
        let payload = Data(repeating: 0xAB, count: 128 * 1024)
        ChunkedDownloadURLProtocol.configure(payload: payload, chunkSize: 32 * 1024)
        defer { ChunkedDownloadURLProtocol.reset() }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ChunkedDownloadURLProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        let provider = NetworkServiceProvider(session: session)
        let collector = ProgressCollector()

        let url = URL(string: "https://margin.test/Margin-0.5.0.zip")!
        let downloadedURL = try await provider.download(from: url) { progress in
            collector.append(progress)
        }
        defer { try? FileManager.default.removeItem(at: downloadedURL) }

        let downloadedData = try Data(contentsOf: downloadedURL)
        #expect(downloadedData == payload)

        let events = collector.snapshot()
        #expect(!events.isEmpty)
        let bytes = events.map(\.bytesWritten)
        #expect(bytes == bytes.sorted())
        #expect(events.last?.bytesWritten == Int64(payload.count))
        #expect(events.last?.totalBytesExpected == Int64(payload.count))
        #expect(events.last?.fractionCompleted == 1.0)
    }

    @Test func networkServiceProvider_handlesETag304AndRateLimit403() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ConditionalHTTPURLProtocol.self]
        let session = URLSession(configuration: config)
        defer {
            session.invalidateAndCancel()
            ConditionalHTTPURLProtocol.reset()
        }

        let provider = NetworkServiceProvider(session: session)
        let url = URL(string: "https://margin.test/releases/latest")!

        ConditionalHTTPURLProtocol.setResponse(
            statusCode: 200,
            headers: ["ETag": "\"abc-123\""],
            body: Data("{\"ok\":true}".utf8)
        )
        let first = try await provider.data(from: url, ifNoneMatch: nil)
        #expect(first == .modified(Data("{\"ok\":true}".utf8), etag: "\"abc-123\""))

        ConditionalHTTPURLProtocol.setResponse(statusCode: 304, headers: [:], body: Data())
        let second = try await provider.data(from: url, ifNoneMatch: "\"abc-123\"")
        #expect(second == .notModified)
        #expect(ConditionalHTTPURLProtocol.lastIfNoneMatch() == "\"abc-123\"")

        ConditionalHTTPURLProtocol.setResponse(
            statusCode: 403,
            headers: ["X-RateLimit-Remaining": "0", "X-RateLimit-Reset": "1800000000"],
            body: Data()
        )
        do {
            _ = try await provider.data(from: url, ifNoneMatch: nil)
            Issue.record("Expected rateLimited error")
        } catch let error as NetworkServiceError {
            guard case .rateLimited = error else {
                Issue.record("Unexpected NetworkServiceError: \(error)")
                return
            }
        }
    }

    // MARK: - Helpers

    private func makeVisibleWindow(hosting view: NSView, size: NSSize) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let container = NSView(frame: NSRect(origin: .zero, size: size))
        view.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            view.topAnchor.constraint(equalTo: container.topAnchor)
        ])
        window.contentView = container
        window.orderFront(nil)
        container.layoutSubtreeIfNeeded()
        return window
    }
}

private final class ProgressCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [DownloadProgress] = []

    func append(_ item: DownloadProgress) {
        lock.withLock { items.append(item) }
    }

    func snapshot() -> [DownloadProgress] {
        lock.withLock { items }
    }
}

private final class ChunkedDownloadURLProtocol: URLProtocol, @unchecked Sendable {

    private static let lock = NSLock()
    private static var payload = Data()
    private static var chunkSize = 16 * 1024

    static func configure(payload: Data, chunkSize: Int) {
        lock.withLock {
            self.payload = payload
            self.chunkSize = max(1, chunkSize)
        }
    }

    static func reset() {
        lock.withLock {
            payload = Data()
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let (data, step) = Self.lock.withLock { (Self.payload, Self.chunkSize) }
        let response = HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Length": "\(data.count)"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)

        var offset = 0
        while offset < data.count {
            let end = min(offset + step, data.count)
            client?.urlProtocol(self, didLoad: data[offset..<end])
            offset = end
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class ConditionalHTTPURLProtocol: URLProtocol, @unchecked Sendable {

    private static let lock = NSLock()
    private static var statusCode = 200
    private static var headers: [String: String] = [:]
    private static var body = Data()
    private static var capturedIfNoneMatch: String?

    static func setResponse(statusCode: Int, headers: [String: String], body: Data) {
        lock.withLock {
            self.statusCode = statusCode
            self.headers = headers
            self.body = body
        }
    }

    static func lastIfNoneMatch() -> String? {
        lock.withLock { capturedIfNoneMatch }
    }

    static func reset() {
        lock.withLock {
            statusCode = 200
            headers = [:]
            body = Data()
            capturedIfNoneMatch = nil
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let (code, hdrs, data) = Self.lock.withLock {
            Self.capturedIfNoneMatch = request.value(forHTTPHeaderField: "If-None-Match")
            return (Self.statusCode, Self.headers, Self.body)
        }
        let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: hdrs)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !data.isEmpty {
            client?.urlProtocol(self, didLoad: data)
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
