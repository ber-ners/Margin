//
//  AgentIntegrationConfig.swift
//  Calendr
//
//  Agent capability policy and the loopback bearer-token store.
//  Public macOS APIs only (Foundation + Security).
//

import Foundation
import Security

struct AgentIntegrationPolicy: Equatable, Sendable {
    var enabled: Bool = false
    var accessMode: AgentAccessMode = .readOnly
    var allowDelete: Bool = false
    var port: Int = AgentIntegrationPolicy.defaultPortForBuild

    static let defaultPort = 47821
    static let debugDefaultPort = 47822

    /// Debug builds run beside the production app and must not bind the
    /// production endpoint. Release keeps 47821 for compatibility.
    static var defaultPortForBuild: Int {
        BuildConfig.isDebug ? debugDefaultPort : defaultPort
    }
    static let validPortRange = 1024...65535

    /// Ephemeral port 0 is accepted by the IPC server for tests; persisted
    /// configuration always stores a concrete, routable loopback port.
    init(enabled: Bool = false, accessMode: AgentAccessMode = .readOnly,
         allowDelete: Bool = false, port: Int = AgentIntegrationPolicy.defaultPortForBuild) {
        self.enabled = enabled
        self.accessMode = accessMode
        self.allowDelete = allowDelete
        self.port = Self.validPortRange.contains(port) ? port : Self.defaultPortForBuild
    }
}

protocol AgentTokenStoring: AnyObject, Sendable {
    func loadToken() -> String?
    func loadOrCreateToken() throws -> String
    func rotateToken() throws -> String
    func saveToken(_ token: String) throws
}

/// Constant-time comparison for bearer tokens. Length is public metadata, but
/// byte comparisons run over the full fixed-size buffer to avoid early exit.
func constantTimeEquals(_ lhs: String, _ rhs: String) -> Bool {
    let left = Array(lhs.utf8)
    let right = Array(rhs.utf8)
    var difference = left.count ^ right.count
    let count = max(left.count, right.count)
    for index in 0..<count {
        let a = index < left.count ? left[index] : 0
        let b = index < right.count ? right[index] : 0
        difference |= Int(a ^ b)
    }
    return difference == 0
}

final class FileAgentTokenStore: AgentTokenStoring {
    let tokenURL: URL

    init(tokenURL: URL? = nil) throws {
        if let tokenURL {
            self.tokenURL = tokenURL
        } else {
            let support = try FileManager.default.url(
                for: .applicationSupportDirectory, in: .userDomainMask,
                appropriateFor: nil, create: true
            )
            self.tokenURL = support.appendingPathComponent("Margin/.agent-token")
        }
    }

    func loadToken() -> String? {
        guard let data = try? Data(contentsOf: tokenURL) else { return nil }
        let token = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return token.isEmpty ? nil : token
    }

    func loadOrCreateToken() throws -> String {
        if let token = loadToken() { return token }
        return try rotateToken()
    }

    func rotateToken() throws -> String {
        let token = try Self.generateToken()
        try saveToken(token)
        return token
    }

    func saveToken(_ token: String) throws {
        guard !token.isEmpty else { throw AgentServiceError(
            code: .invalidState, message: "Agent token must not be empty"
        ) }
        let directory = tokenURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let temporary = directory.appendingPathComponent(
            ".\(tokenURL.lastPathComponent).\(UUID().uuidString).tmp"
        )
        var installed = false
        defer { if !installed { try? FileManager.default.removeItem(at: temporary) } }

        // O_EXCL prevents a race from following a symlink at the temporary path.
        let fd = temporary.path.withCString { path in
            open(path, O_WRONLY | O_CREAT | O_EXCL, mode_t(0o600))
        }
        guard fd >= 0 else {
            throw AgentServiceError(
                code: .internalError,
                message: "Could not create agent token file: \(String(cString: strerror(errno)))",
                retryable: true
            )
        }
        defer { close(fd) }
        let payload = Data(token.utf8)
        let written = payload.withUnsafeBytes { raw in
            write(fd, raw.baseAddress, raw.count)
        }
        guard written == payload.count else {
            throw AgentServiceError(code: .internalError, message: "Could not write agent token", retryable: true)
        }
        // fsync before replacing so a crash never leaves an empty token file.
        fsync(fd)
        if FileManager.default.fileExists(atPath: tokenURL.path) {
            try FileManager.default.removeItem(at: tokenURL)
        }
        try FileManager.default.moveItem(at: temporary, to: tokenURL)
        installed = true
        try FileManager.default.setAttributes([.posixPermissions: NSNumber(value: 0o600)], ofItemAtPath: tokenURL.path)
    }

    private static func generateToken() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = bytes.withUnsafeMutableBytes { buffer in
            SecRandomCopyBytes(kSecRandomDefault, buffer.count, buffer.baseAddress!)
        }
        guard status == errSecSuccess else {
            throw AgentServiceError(code: .internalError, message: "Could not generate agent token", retryable: true)
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
}
