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
        #expect(UpdatePresentationState.make(status: .newVersion("v0.5.0"), progress: nil) == .available(version: "v0.5.0"))

        let fallbackDownloading = UpdatePresentationState.make(status: .downloading("v0.5.0"), progress: nil)
        #expect(fallbackDownloading == .downloading(version: "v0.5.0", progress: UpdateDownloadProgress(phase: .connecting)))

        let progress = UpdateDownloadProgress(phase: .downloading, bytesWritten: 512, totalBytesExpected: 1024)
        #expect(
            UpdatePresentationState.make(status: .downloading("v0.5.0"), progress: progress)
                == .downloading(version: "v0.5.0", progress: progress)
        )
    }

    @Test func byteFormatter_formatsAllPhases() {
        #expect(UpdateByteFormatter.detailText(for: UpdateDownloadProgress(phase: .connecting)) == Strings.AutoUpdate.connecting)
        #expect(UpdateByteFormatter.detailText(for: UpdateDownloadProgress(phase: .downloading, bytesWritten: 0, totalBytesExpected: 1024)) == Strings.AutoUpdate.connecting)

        let knownTotal = UpdateByteFormatter.detailText(
            for: UpdateDownloadProgress(phase: .downloading, bytesWritten: 1_500_000, totalBytesExpected: 3_000_000)
        )
        #expect(knownTotal.contains("/"))

        let unknownTotal = UpdateByteFormatter.detailText(
            for: UpdateDownloadProgress(phase: .downloading, bytesWritten: 1_500_000, totalBytesExpected: nil)
        )
        #expect(!unknownTotal.contains("/"))
        #expect(!unknownTotal.isEmpty)

        #expect(UpdateByteFormatter.detailText(for: UpdateDownloadProgress(phase: .verifying)) == Strings.AutoUpdate.verifyingDetail)
        #expect(UpdateByteFormatter.detailText(for: UpdateDownloadProgress(phase: .installing)) == Strings.AutoUpdate.installingDetail)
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

        banner.update(state: .available(version: "v0.5.0"), animated: false)
        #expect(banner.renderedTitleText == Strings.AutoUpdate.newVersion("v0.5.0"))
        #expect(banner.renderedDetailText == Strings.AutoUpdate.readyToInstall)
        #expect(banner.isTrackHidden)
        #expect(!banner.hasActiveLoopAnimations)

        banner.update(
            state: .downloading(
                version: "v0.5.0",
                progress: UpdateDownloadProgress(phase: .downloading, bytesWritten: 5_000_000, totalBytesExpected: 10_000_000)
            ),
            animated: false
        )
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(banner.renderedTitleText == Strings.AutoUpdate.downloading("v0.5.0"))
        #expect(banner.renderedPercentText == "50%")
        #expect(!banner.isTrackHidden)
        #expect(banner.hasActiveLoopAnimations)

        banner.update(
            state: .downloading(
                version: "v0.5.0",
                progress: UpdateDownloadProgress(phase: .verifying, bytesWritten: 10_000_000, totalBytesExpected: 10_000_000)
            ),
            animated: false
        )
        #expect(banner.renderedTitleText == Strings.AutoUpdate.verifying)
        #expect(banner.renderedPercentText == "100%")
        #expect(banner.hasActiveLoopAnimations)

        banner.update(
            state: .downloading(
                version: "v0.5.0",
                progress: UpdateDownloadProgress(phase: .installing)
            ),
            animated: false
        )
        #expect(banner.renderedTitleText == Strings.AutoUpdate.installing)
        #expect(banner.renderedPercentText == "100%")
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
                progress: UpdateDownloadProgress(phase: .downloading, bytesWritten: 2_500_000, totalBytesExpected: 10_000_000)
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

        indicator.update(state: .available(version: "v0.5.0"), animated: false)
        #expect(!indicator.isHidden)
        #expect(!indicator.hasActiveLoopAnimation)

        indicator.update(state: .checking, animated: false)
        #expect(!indicator.isHidden)
        #expect(indicator.hasActiveLoopAnimation)

        indicator.update(
            state: .downloading(
                version: "v0.5.0",
                progress: UpdateDownloadProgress(phase: .downloading, bytesWritten: 500, totalBytesExpected: 1000)
            ),
            animated: false
        )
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
