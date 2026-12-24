import Foundation

// MARK: - JSON value

/// A dependency-free JSON value used for IPC request parameters and responses.
enum JSONValue: Sendable, Equatable, Decodable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    var objectValue: [String: JSONValue]? {
        if case .object(let object) = self { return object }
        return nil
    }

    var arrayValue: [JSONValue]? {
        if case .array(let values) = self { return values }
        return nil
    }

    var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    var intValue: Int? {
        if case .number(let value) = self, value.isFinite, value == value.rounded(),
           value >= Double(Int.min), value <= Double(Int.max) {
            return Int(value)
        }
        return nil
    }

    static func boolOrString(_ value: Bool) -> JSONValue { .bool(value) }

    static func foundationObject(_ object: [String: JSONValue]) -> [String: Any] {
        object.mapValues(\.foundationValue)
    }

    static func from(_ value: Any?) -> JSONValue {
        guard let value else { return .null }
        if value is NSNull { return .null }
        if let cast = value as? Bool { return .bool(cast) }
        if let cast = value as? Int { return .number(Double(cast)) }
        if let cast = value as? Double { return .number(cast) }
        if let cast = value as? String { return .string(cast) }
        if let cast = value as? [JSONValue] { return .array(cast) }
        if let cast = value as? [String: JSONValue] { return .object(cast) }
        if let cast = value as? [Any] { return .array(cast.map(Self.from)) }
        if let cast = value as? [String: Any] { return .object(cast.mapValues(Self.from)) }
        return .null
    }

    /// Converts to an Foundation object suitable for `JSONSerialization`.
    var foundationValue: Any {
        switch self {
        case .null:
            return NSNull()
        case .bool(let value):
            return value
        case .number(let value):
            return value
        case .string(let value):
            return value
        case .array(let values):
            return values.map(\.foundationValue)
        case .object(let object):
            return object.mapValues(\.foundationValue)
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int.self) {
            self = .number(Double(value))
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
        } else {
            throw DecodingError.typeMismatch(JSONValue.self, .init(codingPath: decoder.codingPath, debugDescription: "Unsupported JSON value"))
        }
    }
}

// MARK: - Errors

enum CLIError: Error, CustomStringConvertible {
    case usage(String, hint: String? = nil)
    case invalidParams(String, hint: String? = nil, details: [String: JSONValue]? = nil)
    case methodNotFound(String, hint: String? = nil)
    case unauthorized(String, hint: String? = nil)
    case permissionDenied(String, hint: String? = nil)
    case deleteNotAllowed(String, hint: String? = nil)
    case conflictSchedule(String, hint: String? = nil, details: [String: JSONValue]? = nil)
    case conflictStale(String, hint: String? = nil, details: [String: JSONValue]? = nil)
    case notFound(String, hint: String? = nil)
    case invalidState(String, hint: String? = nil)
    case appNotRunning(String, hint: String? = nil, details: [String: JSONValue]? = nil)
    case writeOutcomeUnknown
    case internalError(String, hint: String? = nil, details: [String: JSONValue]? = nil, retryable: Bool = false)

    var code: String {
        switch self {
        case .usage, .invalidParams: return "INVALID_PARAMS"
        case .methodNotFound: return "METHOD_NOT_FOUND"
        case .unauthorized: return "UNAUTHORIZED"
        case .permissionDenied: return "PERMISSION_DENIED"
        case .deleteNotAllowed: return "DELETE_NOT_ALLOWED"
        case .conflictSchedule: return "CONFLICT_SCHEDULE"
        case .conflictStale: return "CONFLICT_STALE_VERSION"
        case .notFound: return "NOT_FOUND"
        case .invalidState: return "INVALID_STATE"
        case .appNotRunning: return "APP_NOT_RUNNING"
        case .writeOutcomeUnknown: return "WRITE_OUTCOME_UNKNOWN"
        case .internalError: return "INTERNAL_ERROR"
        }
    }

    var rpcCode: Int {
        switch self {
        case .usage, .invalidParams: return -32602
        case .methodNotFound: return -32601
        case .internalError: return -32603
        case .unauthorized: return -32001
        case .permissionDenied: return -32003
        case .deleteNotAllowed: return -32004
        case .conflictSchedule: return -32009
        case .conflictStale: return -32010
        case .notFound: return -32005
        case .invalidState: return -32006
        case .appNotRunning: return -32007
        case .writeOutcomeUnknown: return -32011
        }
    }

    var exitCode: Int32 {
        switch self {
        case .usage, .invalidParams, .methodNotFound: return 2
        case .unauthorized, .permissionDenied, .deleteNotAllowed: return 3
        case .conflictSchedule, .conflictStale: return 4
        case .notFound, .invalidState: return 5
        case .appNotRunning: return 6
        case .internalError, .writeOutcomeUnknown: return 1
        }
    }

    var message: String {
        switch self {
        case .usage(let message, _), .invalidParams(let message, _, _),
             .methodNotFound(let message, _), .unauthorized(let message, _),
             .permissionDenied(let message, _), .deleteNotAllowed(let message, _),
             .conflictSchedule(let message, _, _), .conflictStale(let message, _, _),
             .notFound(let message, _), .invalidState(let message, _),
             .appNotRunning(let message, _, _), .internalError(let message, _, _, _):
            return message
        case .writeOutcomeUnknown:
            return "No reliable response was received. Margin might already have applied this change."
        }
    }

    var hint: String? {
        switch self {
        case .usage(_, let hint), .invalidParams(_, let hint, _),
             .methodNotFound(_, let hint), .unauthorized(_, let hint),
             .permissionDenied(_, let hint), .deleteNotAllowed(_, let hint),
             .conflictSchedule(_, let hint, _), .conflictStale(_, let hint, _),
             .notFound(_, let hint), .invalidState(_, let hint),
             .appNotRunning(_, let hint, _), .internalError(_, let hint, _, _):
            return hint
        case .writeOutcomeUnknown:
            return "Check marginctl status, history, and the affected records before retrying. Do not send a new write blindly."
        }
    }

    var details: [String: JSONValue]? {
        switch self {
        case .invalidParams(_, _, let details), .conflictSchedule(_, _, let details),
             .conflictStale(_, _, let details), .appNotRunning(_, _, let details),
             .internalError(_, _, let details, _):
            return details
        default:
            return nil
        }
    }

    var isRetryable: Bool {
        switch self {
        case .appNotRunning: return true
        case .internalError(_, _, _, let retryable): return retryable
        default: return false
        }
    }

    var description: String { message }

    /// Maps a wire error code from the app to a typed CLI error.
    init(code: String?, rpcCode: Int?, message: String?, hint: String?, details: [String: JSONValue]?,
         retryable: Bool = false) {
        let text = message ?? "Margin IPC request failed."
        let normalizedHint = hint ?? Self.defaultHint(for: code)
        switch code {
        case "INVALID_PARAMS", "PARSE_ERROR":
            self = .invalidParams(text, hint: normalizedHint, details: details)
        case "METHOD_NOT_FOUND":
            self = .methodNotFound(text, hint: normalizedHint)
        case "UNAUTHORIZED":
            self = .unauthorized(text, hint: normalizedHint)
        case "PERMISSION_DENIED":
            self = .permissionDenied(text, hint: normalizedHint)
        case "DELETE_NOT_ALLOWED":
            self = .deleteNotAllowed(text, hint: normalizedHint)
        case "CONFLICT_SCHEDULE":
            self = .conflictSchedule(text, hint: normalizedHint, details: details)
        case "CONFLICT_STALE_VERSION":
            self = .conflictStale(text, hint: normalizedHint, details: details)
        case "NOT_FOUND":
            self = .notFound(text, hint: normalizedHint)
        case "INVALID_STATE":
            self = .invalidState(text, hint: normalizedHint)
        case "APP_NOT_RUNNING":
            self = .appNotRunning(text, hint: normalizedHint, details: details)
        default:
            switch rpcCode {
            case -32602: self = .invalidParams(text, hint: normalizedHint, details: details)
            case -32601: self = .methodNotFound(text, hint: normalizedHint)
            case -32001: self = .unauthorized(text, hint: normalizedHint)
            case -32003: self = .permissionDenied(text, hint: normalizedHint)
            case -32004: self = .deleteNotAllowed(text, hint: normalizedHint)
            case -32005: self = .notFound(text, hint: normalizedHint)
            case -32006: self = .invalidState(text, hint: normalizedHint)
            case -32009: self = .conflictSchedule(text, hint: normalizedHint, details: details)
            case -32010: self = .conflictStale(text, hint: normalizedHint, details: details)
            case -32007: self = .appNotRunning(text, hint: normalizedHint, details: details)
            default: self = .internalError(text, hint: normalizedHint, details: details, retryable: retryable)
            }
        }
    }

    private static func defaultHint(for code: String?) -> String? {
        switch code {
        case "UNAUTHORIZED":
            return "Run `marginctl auth set --token-stdin` with the token shown by Margin."
        case "APP_NOT_RUNNING":
            return "Start Margin.app or rerun with --launch."
        case "CONFLICT_STALE_VERSION":
            return "Rerun with --if-match using the latest revision."
        case "CONFLICT_SCHEDULE":
            return "Use --conflict allow or choose a different time range."
        case "DELETE_NOT_ALLOWED", "PERMISSION_DENIED":
            return "Enable the matching capability in Margin settings."
        default:
            return nil
        }
    }
}

// MARK: - Wire schemas

struct RPCRequest {
    let jsonrpc = "2.0"
    let id: Int
    let method: String
    let params: [String: JSONValue]
}

struct RPCResponse: Decodable {
    let jsonrpc: String?
    let id: Int?
    let result: JSONValue?
    let error: RPCErrorObject?

    struct RPCErrorObject: Decodable {
        let code: Int?
        let message: String?
        let data: JSONValue?
    }
}

struct HealthResponse: Decodable {
    let ok: Bool?
    let running: Bool?
    let enabled: Bool?
    let apiVersion: String?
    let buildVariant: String?
    let accessMode: String?
    let allowDelete: Bool?
    let port: Int?
    let counts: [String: JSONValue]?

    enum CodingKeys: String, CodingKey {
        case ok, running, enabled, port, counts
        case apiVersion, buildVariant, accessMode, allowDelete
        case snakeApiVersion = "api_version"
        case snakeAccessMode = "access_mode"
        case snakeAllowDelete = "allow_delete"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        ok = try container.decodeIfPresent(Bool.self, forKey: .ok)
        running = try container.decodeIfPresent(Bool.self, forKey: .running)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled)
        apiVersion = try container.decodeIfPresent(String.self, forKey: .apiVersion)
            ?? container.decodeIfPresent(String.self, forKey: .snakeApiVersion)
        buildVariant = try container.decodeIfPresent(String.self, forKey: .buildVariant)
        accessMode = try container.decodeIfPresent(String.self, forKey: .accessMode)
            ?? container.decodeIfPresent(String.self, forKey: .snakeAccessMode)
        allowDelete = try container.decodeIfPresent(Bool.self, forKey: .allowDelete)
            ?? container.decodeIfPresent(Bool.self, forKey: .snakeAllowDelete)
        port = try container.decodeIfPresent(Int.self, forKey: .port)
        counts = try container.decodeIfPresent([String: JSONValue].self, forKey: .counts)
    }
}

/// A successful CLI response, serialized to the documented stable envelope.
struct CLIResult {
    let method: String
    let operationId: JSONValue
    let data: JSONValue
    let warnings: [JSONValue]

    init(method: String, operationId: JSONValue = .null, data: JSONValue = .object([:]), warnings: [JSONValue] = []) {
        self.method = method
        self.operationId = operationId
        self.data = data
        self.warnings = warnings
    }

    var envelope: [String: JSONValue] {
        [
            "ok": .bool(true),
            "apiVersion": .string(OutputFormatting.apiVersion),
            "method": .string(method),
            "operationId": operationId,
            "data": data,
            "warnings": .array(warnings),
        ]
    }
}

// MARK: - Auth configuration

enum AuthSource: String {
    case flag
    case env
    case config
    case `default`
}

struct AgentConfig: Codable {
    var url: String?
    var token: String?
}

struct ResolvedConfig {
    let url: String
    let urlSource: AuthSource
    let token: String?
    let tokenSource: AuthSource?

    static let defaultURL = "http://127.0.0.1:47821"
}

enum ConfigStoreError: Error {
    case unreadable(String)
    case malformed(String)
    case unwritable(String)
}

struct ConfigStore {
    static let fileManager = FileManager.default

    static var configURL: URL {
        let home = ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory()
        return URL(fileURLWithPath: home).appendingPathComponent(".config/margin/agent.json")
    }

    static func load() throws -> AgentConfig? {
        let url = configURL
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        do {
            let data = try Data(contentsOf: url)
            if data.isEmpty { return nil }
            return try JSONDecoder().decode(AgentConfig.self, from: data)
        } catch {
            throw ConfigStoreError.malformed("Cannot read \(url.path): \(error.localizedDescription)")
        }
    }

    static func save(_ config: AgentConfig) throws {
        let url = configURL
        do {
            try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            var data = try encoder.encode(config)
            data.append(Data([0x0A]))
            let temporary = url.deletingLastPathComponent().appendingPathComponent(".agent-\(UUID().uuidString).tmp")
            let fd = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL, mode_t(0o600))
            guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { _ = unlink(temporary.path) }
            try handle.write(contentsOf: data)
            try handle.synchronize()
            try handle.close()
            guard rename(temporary.path, url.path) == 0 else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
        } catch {
            throw ConfigStoreError.unwritable("Cannot write \(url.path): \(error.localizedDescription)")
        }
    }

    static func clear() throws {
        let url = configURL
        // Never recursively remove a directory occupying the config path.
        if unlink(url.path) != 0, errno != ENOENT {
            throw ConfigStoreError.unwritable("Cannot remove \(url.path): \(String(cString: strerror(errno)))")
        }
    }
}

// MARK: - Parameter builders

enum Params {
    static let trueValue = JSONValue.bool(true)
    static let falseValue = JSONValue.bool(false)

    static func string(_ value: String?, for key: String, into params: inout [String: JSONValue]) {
        guard let value else { return }
        params[key] = .string(value)
    }

    static func bool(_ value: Bool?, for key: String, into params: inout [String: JSONValue]) {
        guard let value else { return }
        params[key] = .bool(value)
    }

    static func int(_ value: Int?, for key: String, into params: inout [String: JSONValue]) {
        guard let value else { return }
        params[key] = .number(Double(value))
    }

    static func array(_ value: [JSONValue]?, for key: String, into params: inout [String: JSONValue]) {
        guard let value else { return }
        params[key] = .array(value)
    }

    /// Merges an --input JSON object with CLI values: CLI values win, while `.null`
    /// placeholders for local defaults do not erase explicit input values.
    static func merged(_ cli: [String: JSONValue], with input: [String: JSONValue]?) -> [String: JSONValue] {
        guard let input else { return cli.filter { $0.value != .null } }
        var result = input
        for (key, value) in cli where value != .null {
            result[key] = value
        }
        return result
    }

    /// Converts dashed CLI keys (`if-match`, `include-completed`) to camelCase wire keys.
    static func camelCase(_ key: String) -> String {
        var parts = key.split(separator: "-").map(String.init)
        guard let first = parts.first else { return key }
        parts[0] = first
        return parts.enumerated().map { index, part in
            index == 0 ? part : part.prefix(1).uppercased() + part.dropFirst()
        }.joined()
    }
}
