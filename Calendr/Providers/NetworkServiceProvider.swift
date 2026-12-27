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

enum ConditionalDataResponse: Equatable, Sendable {
    case modified(Data, etag: String?)
    case notModified
}

enum NetworkServiceError: LocalizedError, Equatable, Sendable {
    case rateLimited(resetDate: Date?)
    case badStatusCode(Int)

    var errorDescription: String? {
        switch self {
        case .rateLimited:
            return Strings.AutoUpdate.Failed.rateLimited
        case .badStatusCode(let code):
            return HTTPURLResponse.localizedString(forStatusCode: code)
        }
    }
}

struct DownloadResumeError: LocalizedError, Sendable {
    let underlying: Error
    let resumeData: Data?

    var errorDescription: String? {
        underlying.localizedDescription
    }
}

protocol NetworkServiceProviding {
    func data(from url: URL) async throws -> Data
    func data(from url: URL, ifNoneMatch etag: String?) async throws -> ConditionalDataResponse
    func download(from url: URL) async throws -> URL
    func download(
        from url: URL,
        progress: @escaping @Sendable (DownloadProgress) -> Void
    ) async throws -> URL
    func download(
        from url: URL,
        resumeData: Data?,
        progress: @escaping @Sendable (DownloadProgress) -> Void
    ) async throws -> URL
}

extension NetworkServiceProviding {
    func data(from url: URL, ifNoneMatch etag: String?) async throws -> ConditionalDataResponse {
        let data = try await data(from: url)
        return .modified(data, etag: nil)
    }

    func download(
        from url: URL,
        progress: @escaping @Sendable (DownloadProgress) -> Void
    ) async throws -> URL {
        try await download(from: url)
    }

    func download(
        from url: URL,
        resumeData: Data?,
        progress: @escaping @Sendable (DownloadProgress) -> Void
    ) async throws -> URL {
        try await download(from: url, progress: progress)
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

    func data(from url: URL, ifNoneMatch etag: String?) async throws -> ConditionalDataResponse {
        var request = URLRequest(url: url)
        if let etag, !etag.isEmpty {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        if http.statusCode == 304 {
            return .notModified
        }
        try assertSuccess(http)
        return .modified(data, etag: http.value(forHTTPHeaderField: "ETag"))
    }

    func download(from url: URL) async throws -> URL {
        try await download(from: url, resumeData: nil, progress: { _ in })
    }

    func download(
        from url: URL,
        progress: @escaping @Sendable (DownloadProgress) -> Void
    ) async throws -> URL {
        try await download(from: url, resumeData: nil, progress: progress)
    }

    func download(
        from url: URL,
        resumeData: Data?,
        progress: @escaping @Sendable (DownloadProgress) -> Void
    ) async throws -> URL {
        let bridge = ResumableDownloadBridge(
            session: session,
            url: url,
            resumeData: resumeData,
            onProgress: progress
        )
        return try await bridge.run()
    }
}

private final class ResumableDownloadBridge: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {

    private let session: URLSession
    private let url: URL
    private let resumeData: Data?
    private let onProgress: @Sendable (DownloadProgress) -> Void

    private let lock = NSLock()
    private var task: URLSessionDownloadTask?
    private var continuation: CheckedContinuation<URL, Error>?
    private var downloadedFileURL: URL?
    private var moveError: Error?
    private var lastBytesWritten: Int64 = -1
    private var lastTotalExpected: Int64?
    private var isCancelled = false

    init(
        session: URLSession,
        url: URL,
        resumeData: Data?,
        onProgress: @escaping @Sendable (DownloadProgress) -> Void
    ) {
        self.session = session
        self.url = url
        self.resumeData = resumeData
        self.onProgress = onProgress
        super.init()
    }

    func run() async throws -> URL {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
                let shouldCancelImmediately: Bool = lock.withLock {
                    self.continuation = continuation
                    if isCancelled {
                        return true
                    }
                    let downloadTask: URLSessionDownloadTask
                    if let resumeData, !resumeData.isEmpty {
                        downloadTask = session.downloadTask(withResumeData: resumeData)
                    } else {
                        downloadTask = session.downloadTask(with: url)
                    }
                    downloadTask.delegate = self
                    self.task = downloadTask
                    downloadTask.resume()
                    return false
                }
                if shouldCancelImmediately {
                    finish(with: .failure(CancellationError()))
                }
            }
        } onCancel: {
            self.cancel()
        }
    }

    private func cancel() {
        let activeTask: URLSessionDownloadTask? = lock.withLock {
            isCancelled = true
            return task
        }
        guard let activeTask else {
            finish(with: .failure(CancellationError()))
            return
        }
        activeTask.cancel { [weak self] producedResumeData in
            guard let self else { return }
            self.finish(with: .failure(DownloadResumeError(
                underlying: CancellationError(),
                resumeData: producedResumeData
            )))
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

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didResumeAtOffset fileOffset: Int64,
        expectedTotalBytes: Int64
    ) {
        emit(bytesWritten: fileOffset, expectedBytes: expectedTotalBytes)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        // URLSession deletes `location` immediately after this callback returns,
        // so move the archive to a stable temporary file owned by the caller.
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("margin-download-\(UUID().uuidString).zip")
        do {
            try FileManager.default.moveItem(at: location, to: destination)
            lock.withLock {
                downloadedFileURL = destination
            }
        } catch {
            lock.withLock {
                moveError = error
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let (fileURL, copyError) = lock.withLock {
            (downloadedFileURL, moveError)
        }

        if let error {
            if let fileURL {
                try? FileManager.default.removeItem(at: fileURL)
            }
            let nsError = error as NSError
            let resume = nsError.userInfo[NSURLSessionDownloadTaskResumeData] as? Data
            if nsError.domain == NSURLErrorDomain, nsError.code == NSURLErrorCancelled {
                finish(with: .failure(DownloadResumeError(underlying: CancellationError(), resumeData: resume)))
            } else if let resume {
                finish(with: .failure(DownloadResumeError(underlying: error, resumeData: resume)))
            } else {
                finish(with: .failure(error))
            }
            return
        }

        if let copyError {
            finish(with: .failure(copyError))
            return
        }

        guard let fileURL else {
            finish(with: .failure(URLError(.cannotCreateFile)))
            return
        }

        do {
            guard let response = task.response else {
                throw URLError(.badServerResponse)
            }
            try assertSuccess(response, allowPartialContent: true)
            finish(with: .success(fileURL))
        } catch {
            try? FileManager.default.removeItem(at: fileURL)
            finish(with: .failure(error))
        }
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

    private func finish(with result: Result<URL, Error>) {
        let activeContinuation: CheckedContinuation<URL, Error>? = lock.withLock {
            let current = continuation
            continuation = nil
            task = nil
            return current
        }
        guard let activeContinuation else {
            // If a second completion races after cancellation already resumed,
            // clean up any file that arrived late.
            if case .success(let url) = result {
                try? FileManager.default.removeItem(at: url)
            }
            return
        }
        activeContinuation.resume(with: result)
    }
}

private func assertSuccess(_ response: URLResponse, allowPartialContent: Bool = false) throws {
    guard let http = response as? HTTPURLResponse else {
        throw URLError(.badServerResponse)
    }
    if http.statusCode == 200 || (allowPartialContent && http.statusCode == 206) { return }
    if http.statusCode == 429 || (http.statusCode == 403 && http.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0") {
        let resetDate: Date? = http.value(forHTTPHeaderField: "X-RateLimit-Reset")
            .flatMap(TimeInterval.init)
            .map(Date.init(timeIntervalSince1970:))
            ?? http.value(forHTTPHeaderField: "Retry-After")
                .flatMap { TimeInterval($0.trimmingCharacters(in: .whitespaces)) }
                .map { Date().addingTimeInterval(max(0, $0)) }
        throw NetworkServiceError.rateLimited(resetDate: resetDate)
    }
    throw NetworkServiceError.badStatusCode(http.statusCode)
}
