//
//  FileProvider.swift
//  Calendr
//
//  Created by Paker on 16/06/2026.
//

import Foundation
import Security
import ZIPFoundation

protocol FileProviding {
    var temporaryDirectory: URL { get }

    func url(for directory: FileManager.SearchPathDirectory) -> URL?
    func removeItem(at url: URL) throws
    func installUpdate(at url: URL, archive: URL, version: String) throws

    func resolveSecurityScopedURL(from bookmark: Data, isStale: inout Bool) -> URL?
    func bookmarkData(for url: URL) throws -> Data
    func startAccessingSecurityScopedResource(_ url: URL) -> Bool
    func stopAccessingSecurityScopedResource(_ url: URL)
}

class FileProvider: FileProviding {

    private let fileManager: FileManager = .default

    var temporaryDirectory: URL { fileManager.temporaryDirectory }

    func url(for directory: FileManager.SearchPathDirectory) -> URL? {
        try? fileManager.url(for: directory, in: .localDomainMask, appropriateFor: nil, create: false)
    }

    func removeItem(at url: URL) throws {
        try fileManager.removeItem(at: url)
    }

    func installUpdate(at url: URL, archive: URL, version: String) throws {
        try Self.stageUpdate(at: url, archive: archive) { candidate in
            var current: SecStaticCode?
            var requirement: SecRequirement?
            var incoming: SecStaticCode?
            let flags = SecCSFlags()
            guard let bundle = Bundle(url: candidate),
                  bundle.bundleIdentifier == BuildConfig.bundleIdentifier,
                  let shortVersion = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                  version == "v\(shortVersion)",
                  SecStaticCodeCreateWithPath(Bundle.main.bundleURL as CFURL, flags, &current) == errSecSuccess,
                  let current,
                  SecCodeCopyDesignatedRequirement(current, flags, &requirement) == errSecSuccess,
                  let requirement,
                  SecStaticCodeCreateWithPath(candidate as CFURL, flags, &incoming) == errSecSuccess,
                  let incoming,
                  SecStaticCodeCheckValidity(incoming, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate), requirement) == errSecSuccess
            else { throw .unexpected("Invalid Margin update identity, version or signature") }
        }
    }

    static func stageUpdate(at url: URL, archive: URL, validate: (URL) throws -> Void) throws {
        let manager = FileManager.default
        let staging = url.deletingLastPathComponent().appendingPathComponent(".margin-\(UUID())", isDirectory: true)
        try manager.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: staging) }
        try manager.unzipItem(at: archive, to: staging)
        let candidate = staging.appendingPathComponent("Margin.app", isDirectory: true)
        guard url.lastPathComponent == "Margin.app",
              try candidate.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false
        else { throw .unexpected("Invalid Margin archive") }
        try validate(candidate)
        if manager.fileExists(atPath: url.path) {
            _ = try manager.replaceItemAt(url, withItemAt: candidate, options: .usingNewMetadataOnly)
        } else {
            try manager.moveItem(at: candidate, to: url)
        }
    }

    func resolveSecurityScopedURL(from bookmark: Data, isStale: inout Bool) -> URL? {
        try? URL(
            resolvingBookmarkData: bookmark,
            options: .withSecurityScope,
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )
    }

    func bookmarkData(for url: URL) throws -> Data {
        try url.bookmarkData(
            options: .withSecurityScope,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
    }

    func startAccessingSecurityScopedResource(_ url: URL) -> Bool {
        url.startAccessingSecurityScopedResource()
    }

    func stopAccessingSecurityScopedResource(_ url: URL) {
        url.stopAccessingSecurityScopedResource()
    }
}
