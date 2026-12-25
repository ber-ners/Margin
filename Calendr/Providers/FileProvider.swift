//
//  FileProvider.swift
//  Calendr
//
//  Created by Paker on 16/06/2026.
//

import CryptoKit
import Foundation
import Security
import ZIPFoundation

protocol FileProviding {
    func url(for directory: FileManager.SearchPathDirectory) -> URL?
    func removeItem(at url: URL) throws
    func installUpdate(at url: URL, archive: URL, version: String) throws
    func availableDiskSpace(at url: URL) -> Int64?
    func fileSize(at url: URL) -> Int64?

    func resolveSecurityScopedURL(from bookmark: Data, isStale: inout Bool) -> URL?
    func bookmarkData(for url: URL) throws -> Data
    func startAccessingSecurityScopedResource(_ url: URL) -> Bool
    func stopAccessingSecurityScopedResource(_ url: URL)
}

extension FileProviding {
    func availableDiskSpace(at url: URL) -> Int64? { nil }
    func fileSize(at url: URL) -> Int64? { nil }
}

class FileProvider: FileProviding {

    private let fileManager: FileManager = .default

    func url(for directory: FileManager.SearchPathDirectory) -> URL? {
        try? fileManager.url(for: directory, in: .localDomainMask, appropriateFor: nil, create: false)
    }

    func removeItem(at url: URL) throws {
        try fileManager.removeItem(at: url)
    }

    func installUpdate(at url: URL, archive: URL, version: String) throws {
        try Self.stageUpdate(at: url, archive: archive) { candidate in
            try Self.validateUpdateCandidate(at: candidate, expectedVersion: version)
        }
    }

    func availableDiskSpace(at url: URL) -> Int64? {
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        if let important = values?.volumeAvailableCapacityForImportantUsage, important > 0 {
            return important
        }
        if let regular = values?.volumeAvailableCapacity, regular > 0 {
            return Int64(regular)
        }
        return nil
    }

    func fileSize(at url: URL) -> Int64? {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        return values?.fileSize.map(Int64.init)
    }

    static func verifyEd25519Signature(
        signatureBase64: String,
        message: Data,
        publicKeyBase64: String
    ) -> Bool {
        guard
            let keyData = Data(base64Encoded: publicKeyBase64.trimmingCharacters(in: .whitespacesAndNewlines)),
            let signatureData = Data(base64Encoded: signatureBase64.trimmingCharacters(in: .whitespacesAndNewlines)),
            let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData)
        else {
            return false
        }
        return publicKey.isValidSignature(signatureData, for: message)
    }

    static func validateUpdateCandidate(
        at candidate: URL,
        expectedVersion: String,
        currentAppURL: URL = Bundle.main.bundleURL,
        expectedBundleIdentifier: String = BuildConfig.bundleIdentifier
    ) throws {
        var current: SecStaticCode?
        var incoming: SecStaticCode?
        let flags = SecCSFlags()
        let strictFlags = SecCSFlags(
            rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate
        )
        guard let bundle = Bundle(url: candidate),
              bundle.bundleIdentifier == expectedBundleIdentifier,
              let shortVersion = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              expectedVersion == "v\(shortVersion)",
              SecStaticCodeCreateWithPath(currentAppURL as CFURL, flags, &current) == errSecSuccess,
              let current,
              SecStaticCodeCreateWithPath(candidate as CFURL, flags, &incoming) == errSecSuccess,
              let incoming
        else { throw .unexpected("Invalid Margin update identity, version or signature") }

        if isAdHocSigned(current) {
            guard SecStaticCodeCheckValidity(incoming, strictFlags, nil) == errSecSuccess,
                  signingIdentifier(of: incoming) == expectedBundleIdentifier
            else { throw .unexpected("Invalid Margin update identity, version or signature") }
        } else {
            var requirement: SecRequirement?
            guard SecCodeCopyDesignatedRequirement(current, flags, &requirement) == errSecSuccess,
                  let requirement,
                  SecStaticCodeCheckValidity(incoming, strictFlags, requirement) == errSecSuccess
            else { throw .unexpected("Invalid Margin update identity, version or signature") }
        }
    }

    static func sha256Hex(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 64 * 1024) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func signingInfo(of code: SecStaticCode) -> [String: Any]? {
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(
            code,
            SecCSFlags(rawValue: kSecCSSigningInformation),
            &info
        ) == errSecSuccess else {
            return nil
        }
        return info as? [String: Any]
    }

    private static func isAdHocSigned(_ code: SecStaticCode) -> Bool {
        guard let flags = signingInfo(of: code)?[kSecCodeInfoFlags as String] as? UInt32 else {
            return false
        }
        return (flags & SecCodeSignatureFlags.adhoc.rawValue) != 0
    }

    private static func signingIdentifier(of code: SecStaticCode) -> String? {
        signingInfo(of: code)?[kSecCodeInfoIdentifier as String] as? String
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
