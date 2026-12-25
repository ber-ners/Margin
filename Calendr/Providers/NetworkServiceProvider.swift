//
//  NetworkServiceProvider.swift
//  Calendr
//
//  Created by Paker on 18/08/2024.
//

import Foundation

struct DownloadProgress: Equatable, Sendable {
    let bytesWritten: Int64
    let totalBytesExpected: Int64?

    var fractionCompleted: Double? {
        guard let totalBytesExpected, totalBytesExpected > 0 else { return nil }
        return min(max(Double(bytesWritten) / Double(totalBytesExpected), 0), 1)
    }
}

protocol NetworkServiceProviding {
    func data(from url: URL) async throws -> Data
    func download(from url: URL) async throws -> URL
    func download(
        from url: URL,
        progress: @escaping @Sendable (DownloadProgress) -> Void
    ) async throws -> URL
}

extension NetworkServiceProviding {
    func download(
        from url: URL,
        progress: @escaping @Sendable (DownloadProgress) -> Void
    ) async throws -> URL {
        try await download(from: url)
    }
}

class NetworkServiceProvider: NetworkServiceProviding {

    private let session: URLSession

    init(session: URLSession) {
        self.session = session
    }

    func data(from url: URL) async throws -> Data {
        let (data, response) = try await session.data(from: url)
        try assertSuccess(response)
        return data
    }

    func download(from url: URL) async throws -> URL {
        try await download(from: url, progress: { _ in })
    }

    func download(
        from url: URL,
        progress: @escaping @Sendable (DownloadProgress) -> Void
    ) async throws -> URL {
        let delegate = DownloadProgressDelegate(onProgress: progress)
        defer { delegate.invalidate() }
        let (download, response) = try await session.download(from: url, delegate: delegate)
        do {
            try assertSuccess(response)
            return download
        } catch {
            try? FileManager.default.removeItem(at: download)
            throw error
        }
    }
}

private final class DownloadProgressDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {

    private let lock = NSLock()
    private let onProgress: @Sendable (DownloadProgress) -> Void
    private var observations: [NSKeyValueObservation] = []
    private var lastBytesWritten: Int64 = -1
    private var lastTotalExpected: Int64?

    init(onProgress: @escaping @Sendable (DownloadProgress) -> Void) {
        self.onProgress = onProgress
        super.init()
    }

    deinit {
        invalidate()
    }

    func invalidate() {
        let toInvalidate: [NSKeyValueObservation] = lock.withLock {
            let current = observations
            observations.removeAll()
            return current
        }
        toInvalidate.forEach { $0.invalidate() }
    }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        let receivedObs = task.observe(\.countOfBytesReceived, options: [.new]) { [weak self] task, _ in
            self?.emit(
                bytesWritten: task.countOfBytesReceived,
                expectedBytes: task.countOfBytesExpectedToReceive
            )
        }
        let expectedObs = task.observe(\.countOfBytesExpectedToReceive, options: [.new]) { [weak self] task, _ in
            self?.emit(
                bytesWritten: task.countOfBytesReceived,
                expectedBytes: task.countOfBytesExpectedToReceive
            )
        }
        lock.withLock {
            observations = [receivedObs, expectedObs]
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        emit(bytesWritten: totalBytesWritten, expectedBytes: totalBytesExpectedToWrite)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // Handled by URLSession.download(from:delegate:).
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        invalidate()
    }

    private func emit(bytesWritten: Int64, expectedBytes: Int64) {
        let clampedWritten = max(0, bytesWritten)
        let normalizedTotal: Int64? = expectedBytes > 0 ? expectedBytes : nil

        let progress: DownloadProgress? = lock.withLock {
            guard clampedWritten > lastBytesWritten
                || (clampedWritten == lastBytesWritten && normalizedTotal != lastTotalExpected)
            else {
                return nil
            }
            lastBytesWritten = clampedWritten
            lastTotalExpected = normalizedTotal
            return DownloadProgress(bytesWritten: clampedWritten, totalBytesExpected: normalizedTotal)
        }

        if let progress {
            onProgress(progress)
        }
    }
}

private func assertSuccess(_ response: URLResponse) throws {
    guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
        throw URLError(.badServerResponse)
    }
}
