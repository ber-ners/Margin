//
//  MockNetworkServiceProvider.swift
//  Calendr
//
//  Created by Paker on 18/08/2024.
//

#if DEBUG

import Foundation

class MockNetworkServiceProvider: NetworkServiceProviding {

    var m_dataHandler: ((URL) async throws -> Data)?
    var m_conditionalDataHandler: ((URL, String?) async throws -> ConditionalDataResponse)?
    var m_downloadHandler: ((URL) async throws -> URL)?
    var m_downloadProgressHandler: ((URL, @escaping @Sendable (DownloadProgress) -> Void) async throws -> URL)?
    var m_resumableDownloadHandler: ((URL, Data?, @escaping @Sendable (DownloadProgress) -> Void) async throws -> URL)?

    func data(from url: URL) async throws -> Data {
        guard let handler = m_dataHandler else {
            throw UnexpectedError(message: "data not mocked")
        }
        return try await handler(url)
    }

    func data(from url: URL, ifNoneMatch etag: String?) async throws -> ConditionalDataResponse {
        if let conditionalHandler = m_conditionalDataHandler {
            return try await conditionalHandler(url, etag)
        }
        return .modified(try await data(from: url), etag: nil)
    }

    func download(from url: URL) async throws -> URL {
        guard let handler = m_downloadHandler else {
            throw UnexpectedError(message: "download not mocked")
        }
        return try await handler(url)
    }

    func download(
        from url: URL,
        progress: @escaping @Sendable (DownloadProgress) -> Void
    ) async throws -> URL {
        if let progressHandler = m_downloadProgressHandler {
            return try await progressHandler(url, progress)
        }
        return try await download(from: url)
    }

    func download(
        from url: URL,
        resumeData: Data?,
        progress: @escaping @Sendable (DownloadProgress) -> Void
    ) async throws -> URL {
        if let resumableHandler = m_resumableDownloadHandler {
            return try await resumableHandler(url, resumeData, progress)
        }
        return try await download(from: url, progress: progress)
    }
}

#endif
