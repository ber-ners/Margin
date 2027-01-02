import Darwin
import Foundation
import Security

// MARK: - Loopback guard

enum AgentURLGuard {
    static func validate(_ raw: String) throws -> URL {
        guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(), scheme == "http" else {
            throw CLIError.invalidParams(
                "Agent URL must use http:// on a loopback host.",
                hint: "Use http://127.0.0.1:47821. HTTPS and remote hosts are rejected to protect the bearer token."
            )
        }
        guard let host = url.host?.lowercased(), ["127.0.0.1", "localhost", "::1", "[::1]"].contains(host) else {
            let displayedHost = url.host ?? "unknown"
            throw CLIError.invalidParams(
                "Refusing to send a bearer token to non-loopback host '\(displayedHost)'.",
                hint: "Use 127.0.0.1, localhost, or [::1]."
            )
        }
        guard url.user == nil, url.password == nil else {
            throw CLIError.invalidParams("Agent URL must not contain credentials.", hint: "Use --token instead.")
        }
        return url
    }

    static func applyingPort(to raw: String, port: Int?) throws -> String {
        guard let port else { return raw }
        var url = try validate(raw)
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.port = port
        url = try validate(components?.string ?? raw)
        return url.absoluteString
    }
}

// MARK: - Resolution

struct AgentClientConfiguration {
    let url: String
    let urlSource: AuthSource
    let token: String?
    let tokenSource: AuthSource?

    static func resolve(options: GlobalOptions) throws -> AgentClientConfiguration {
        let env = ProcessInfo.processInfo.environment
        let hasExplicitToken = (options.token?.isEmpty == false)
            || (env["MARGIN_AGENT_TOKEN"]?.isEmpty == false)
        let stored: AgentConfig?
        do {
            stored = try ConfigStore.load()
        } catch let error as ConfigStoreError {
            if !hasExplicitToken {
                throw CLIError.invalidParams(
                    error.localizedDescription,
                    hint: "Repair or reset ~/.config/margin/agent.json with `marginctl auth set`."
                )
            }
            stored = nil
        }
        var storedURL: String?
        var storedToken: String?
        if let stored {
            storedURL = stored.url.flatMap { $0.isEmpty ? nil : $0 }
            storedToken = stored.token.flatMap { $0.isEmpty ? nil : $0 }
        }

        let url: String
        let urlSource: AuthSource
        if let flag = options.url, !flag.isEmpty {
            url = flag
            urlSource = .flag
        } else if let environment = env["MARGIN_AGENT_URL"], !environment.isEmpty {
            url = environment
            urlSource = .env
        } else if let config = storedURL {
            url = config
            urlSource = .config
        } else {
            url = ResolvedConfig.defaultURL
            urlSource = .default
        }

        let finalURL = try AgentURLGuard.applyingPort(to: url, port: options.port)
        if options.port != nil && urlSource == .default {
            // Port flags always count as explicit CLI overrides, including for the default URL.
            return AgentClientConfiguration(
                url: finalURL,
                urlSource: .flag,
                token: options.token ?? env["MARGIN_AGENT_TOKEN"].flatMap({ $0.isEmpty ? nil : $0 }) ?? storedToken,
                tokenSource: tokenSource(options: options, env: env, storedToken: storedToken)
            )
        }

        let token: String?
        let tokenSourceValue: AuthSource?
        if let flag = options.token, !flag.isEmpty {
            token = flag
            tokenSourceValue = .flag
        } else if let environment = env["MARGIN_AGENT_TOKEN"], !environment.isEmpty {
            token = environment
            tokenSourceValue = .env
        } else if let config = storedToken {
            token = config
            tokenSourceValue = .config
        } else {
            token = nil
            tokenSourceValue = nil
        }

        return AgentClientConfiguration(url: finalURL, urlSource: urlSource, token: token, tokenSource: tokenSourceValue)
    }

    private static func tokenSource(options: GlobalOptions, env: [String: String], storedToken: String?) -> AuthSource? {
        if let token = options.token, !token.isEmpty { return .flag }
        if let token = env["MARGIN_AGENT_TOKEN"], !token.isEmpty { return .env }
        if let token = storedToken, !token.isEmpty { return .config }
        return nil
    }
}

// MARK: - HTTP + JSON-RPC

struct RPCResult {
    let result: JSONValue
    let warnings: [JSONValue]
    let operationId: JSONValue
}

/// A redirect would send a local request body to a different endpoint.
private final class AgentSessionDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// Synchronous, dependency-free JSON-RPC client. Every request is directed at a loopback URL.
final class AgentClient {
    let configuration: AgentClientConfiguration

    private let session: URLSession
    private static let requestTimeout: TimeInterval = 10

    init(configuration: AgentClientConfiguration) throws {
        self.configuration = configuration
        _ = try AgentURLGuard.validate(configuration.url)
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = Self.requestTimeout
        config.timeoutIntervalForResource = Self.requestTimeout
        config.httpAdditionalHeaders = ["Connection": "close"]
        self.session = URLSession(configuration: config, delegate: AgentSessionDelegate(), delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    // MARK: Health

    /// Returns nil for any connection failure; parse and HTTP errors are distinguished by `probe`.
    func healthProbe() -> HealthProbe {
        guard let base = URL(string: configuration.url) else {
            return .unreachable(CLIError.invalidParams("Invalid agent URL.", hint: "Run marginctl auth show."))
        }
        let root = base.path.hasSuffix("/rpc") ? base.deletingLastPathComponent() : base
        var request = URLRequest(url: root.appendingPathComponent("health"))
        request.httpMethod = "GET"
        request.timeoutInterval = 1.5
        let (data, response, error) = send(request)
        if let error {
            return .unreachable(Self.connectionError(error))
        }
        guard let http = response as? HTTPURLResponse else {
            return .unreachable(CLIError.appNotRunning("The agent returned an invalid response."))
        }
        guard (200..<300).contains(http.statusCode) else {
            let body = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            return .unreachable(CLIError.appNotRunning(
                "Agent health check failed with HTTP \(http.statusCode).",
                hint: "Confirm Margin is running and the agent is enabled.",
                details: ["status": .number(Double(http.statusCode)), "body": .string(String(body.prefix(500)))]
            ))
        }
        guard let data, let health = try? JSONDecoder().decode(HealthResponse.self, from: data) else {
            return .unreachable(CLIError.appNotRunning("Agent health response was not valid JSON."))
        }
        guard health.running ?? health.ok ?? false else {
            return .unreachable(CLIError.appNotRunning("The agent did not confirm it was running."))
        }
        return .healthy(health)
    }

    enum HealthProbe {
        case healthy(HealthResponse)
        case unreachable(CLIError)
    }

    // MARK: JSON-RPC

    /// Calls a JSON-RPC method and extracts result/warnings/operationId from known response shapes.
    func call(_ method: String, params: [String: JSONValue] = [:]) throws -> RPCResult {
        guard let baseURL = URL(string: configuration.url) else {
            throw CLIError.invalidParams("Invalid agent URL.", hint: "Run marginctl auth show.")
        }
        let endpoint = baseURL.path.hasSuffix("/rpc")
            ? baseURL
            : baseURL.appendingPathComponent("rpc")
        let id = nextRequestID()
        let body: Data
        do {
            let requestObject: [String: Any] = [
                "jsonrpc": "2.0",
                "id": id,
                "method": method,
                "params": JSONValue.foundationObject(params),
            ]
            body = try JSONSerialization.data(withJSONObject: requestObject)
        } catch {
            throw CLIError.internalError("Could not encode request: \(error.localizedDescription)")
        }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token = configuration.token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = body

        let isDryRun = Self.dryRunMethods.contains(method) && params["dryRun"]?.boolValue == true
        let isWrite = !Self.readMethods.contains(method) && !isDryRun
        if isWrite, let flag = params["dryRun"], flag != .bool(false), flag != .null {
            throw CLIError.invalidParams("Unsupported or invalid dryRun for \(method). No write was sent.")
        }
        let (data, response, transportError) = send(request)
        if let transportError {
            if isWrite { throw CLIError.writeOutcomeUnknown }
            throw Self.connectionError(transportError)
        }
        guard let http = response as? HTTPURLResponse else {
            if isWrite { throw CLIError.writeOutcomeUnknown }
            throw CLIError.appNotRunning("The agent returned an invalid response.")
        }
        guard let data, !data.isEmpty else {
            if isWrite { throw CLIError.writeOutcomeUnknown }
            throw CLIError.internalError("The agent returned an empty response.", hint: "Check Margin's agent logs.")
        }

        if !(200..<300).contains(http.statusCode) {
            if let wireError = try? JSONDecoder().decode(RPCResponse.self, from: data), let error = wireError.error {
                if isWrite, error.code == -32603 { throw CLIError.writeOutcomeUnknown }
                throw CLIError(
                    code: Self.errorCode(from: error.data, fallback: nil),
                    rpcCode: error.code,
                    message: error.message,
                    hint: Self.hint(from: error.data),
                    details: Self.details(from: error.data),
                    retryable: error.data?.objectValue?["retryable"]?.boolValue ?? false
                )
            }
            let text = String(data: data, encoding: .utf8) ?? ""
            if http.statusCode == 401 || http.statusCode == 403 {
                throw CLIError.unauthorized("Agent rejected the bearer token (HTTP \(http.statusCode)).",
                                            hint: "Run `marginctl auth set --token-stdin` with the token shown by Margin.")
            }
            if isWrite { throw CLIError.writeOutcomeUnknown }
            throw CLIError.appNotRunning("Agent returned HTTP \(http.statusCode).",
                                         hint: "Confirm Margin is running and the agent is enabled.",
                                         details: ["status": .number(Double(http.statusCode)), "body": .string(String(text.prefix(500)))])
        }

        let decoded: RPCResponse
        do {
            decoded = try JSONDecoder().decode(RPCResponse.self, from: data)
        } catch {
            if isWrite { throw CLIError.writeOutcomeUnknown }
            throw CLIError.internalError("Could not decode agent response: \(error.localizedDescription)")
        }
        guard decoded.jsonrpc == "2.0", decoded.id == id, decoded.result == nil || decoded.error == nil else {
            if isWrite { throw CLIError.writeOutcomeUnknown }
            throw CLIError.internalError("Mismatched or ambiguous JSON-RPC response.")
        }
        if let rpcError = decoded.error {
            if isWrite, rpcError.code == -32603 { throw CLIError.writeOutcomeUnknown }
            throw CLIError(
                code: Self.errorCode(from: rpcError.data, fallback: nil),
                rpcCode: rpcError.code,
                message: rpcError.message,
                hint: Self.hint(from: rpcError.data),
                details: Self.details(from: rpcError.data),
                retryable: rpcError.data?.objectValue?["retryable"]?.boolValue ?? false
            )
        }
        guard let result = decoded.result else {
            if isWrite { throw CLIError.writeOutcomeUnknown }
            throw CLIError.internalError("Agent response contained neither result nor error.")
        }
        var operationID = Self.operationID(from: result)
        if isWrite {
            if method == "undo.apply", operationID == .null {
                operationID = Self.dataObject(from: result)["operationId"] ?? .null
            }
            guard let rawID = operationID.stringValue, let receipt = UUID(uuidString: rawID) else {
                throw CLIError.writeOutcomeUnknown
            }
            // A keyed plan and an undo both identify the exact expected receipt.
            let expected = method == "plan.apply" ? params["requestId"] : (method == "undo.apply" ? params["operationId"] : nil)
            if let expectedID = expected?.stringValue, UUID(uuidString: expectedID) != receipt {
                throw CLIError.writeOutcomeUnknown
            }
        }
        return RPCResult(result: result, warnings: Self.warnings(from: result), operationId: operationID)
    }

    // MARK: Result extraction

    private static let readMethods: Set<String> = [
        "system.status", "schema.get", "lists.list", "lists.get", "tasks.list", "tasks.get",
        "events.list", "events.get", "blocks.list", "blocks.get", "captures.list",
        "plan.preview", "analytics.summary", "analytics.report", "history.list",
    ]
    private static let dryRunMethods: Set<String> = ["events.create", "events.update", "blocks.create", "blocks.move"]

    static func dataObject(from result: JSONValue) -> [String: JSONValue] {
        guard let object = result.objectValue else { return [:] }
        if let data = object["data"]?.objectValue { return data }
        if let payload = object["payload"]?.objectValue, let data = payload["data"]?.objectValue { return data }
        return object
    }

    static func warnings(from result: JSONValue) -> [JSONValue] {
        guard let object = result.objectValue else { return [] }
        if let warnings = object["warnings"]?.arrayValue { return warnings }
        if let payload = object["payload"]?.objectValue, let warnings = payload["warnings"]?.arrayValue { return warnings }
        return []
    }

    static func operationID(from result: JSONValue) -> JSONValue {
        guard let object = result.objectValue else { return .null }
        if let id = object["operationId"], id != .null { return id }
        if let id = object["operationID"], id != .null { return id }
        if let payload = object["payload"]?.objectValue, let id = payload["operationId"], id != .null { return id }
        return .null
    }

    private static func details(from data: JSONValue?) -> [String: JSONValue]? {
        guard let object = data?.objectValue else { return nil }
        guard let details = object["details"], details != .null else { return nil }
        if let map = details.objectValue { return map }
        let key = errorCode(from: data, fallback: nil) == "CONFLICT_SCHEDULE" ? "conflicts" : "value"
        return [key: details]
    }

    private static func hint(from data: JSONValue?) -> String? {
        guard let object = data?.objectValue else { return nil }
        return object["hint"]?.stringValue
    }

    private static func errorCode(from data: JSONValue?, fallback: String?) -> String? {
        guard let object = data?.objectValue else { return fallback }
        return object["errorCode"]?.stringValue ?? object["code"]?.stringValue ?? fallback
    }

    // MARK: Transport

    private final class ResponseBox: @unchecked Sendable {
        var data: Data?
        var response: URLResponse?
        var error: Error?
    }

    private func send(_ request: URLRequest) -> (Data?, URLResponse?, Error?) {
        let semaphore = DispatchSemaphore(value: 0)
        let box = ResponseBox()
        let task = session.dataTask(with: request) { data, urlResponse, error in
            box.data = data
            box.response = urlResponse
            box.error = error
            semaphore.signal()
        }
        task.resume()
        semaphore.wait()
        return (box.data, box.response, box.error)
    }

    private static func connectionError(_ error: Error) -> CLIError {
        let nsError = error as NSError
        let refused = nsError.domain == NSURLErrorDomain && (
            nsError.code == NSURLErrorCannotConnectToHost ||
            nsError.code == NSURLErrorNetworkConnectionLost ||
            nsError.code == NSURLErrorTimedOut ||
            nsError.code == NSURLErrorCannotFindHost
        )
        if refused {
            return CLIError.appNotRunning("Cannot connect to Margin.app: \(error.localizedDescription)",
                                          hint: "Start Margin.app or rerun with --launch.")
        }
        return CLIError.internalError("Agent request failed: \(error.localizedDescription)")
    }

    private let requestIDLock = NSLock()
    private var currentRequestID = 1

    private func nextRequestID() -> Int {
        requestIDLock.lock()
        defer { requestIDLock.unlock() }
        defer { currentRequestID += 1 }
        return currentRequestID
    }
}

// MARK: - App launching

enum AppLauncher {
    static func launchAndWait(health: () -> AgentClient.HealthProbe, timeout: TimeInterval = 8) -> CLIError? {
        if case .healthy = health() { return nil }
        launch()
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            Thread.sleep(forTimeInterval: 0.2)
            if case .healthy = health() { return nil }
        }
        return CLIError.appNotRunning("Margin.app did not expose the agent within \(Int(timeout)) seconds.",
                                      hint: "Start Margin.app and enable the local agent.")
    }

    static func launch() {
        var candidates: [URL] = []
        if let executable = Bundle.main.executablePath {
            let resolved = URL(fileURLWithPath: executable).resolvingSymlinksInPath()
            // Contents/MacOS/marginctl -> Contents/MacOS -> Contents -> <App>.app
            let enclosingApp = resolved
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
            if enclosingApp.pathExtension == "app",
               FileManager.default.fileExists(atPath: enclosingApp.path) {
                candidates.append(enclosingApp)
            }
        }
        let userApplications = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications/Margin.app")
        if FileManager.default.fileExists(atPath: userApplications.path) {
            candidates.append(userApplications)
        }
        let applications = URL(fileURLWithPath: "/Applications/Margin.app")
        if FileManager.default.fileExists(atPath: applications.path) {
            candidates.append(applications)
        }

        if let app = candidates.first {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            process.arguments = ["-a", app.path]
            try? process.run()
            return
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-ga", "Margin"]
        try? process.run()
    }
}

// MARK: - Bounded stdin reading

enum StdinReader {
    /// Matches `AgentIPCServer.maxBodyBytes` (4 MB).
    static let maxBytes = 4 * 1024 * 1024
    private static let chunkSize = 64 * 1024

    static func readBounded(
        maxBytes: Int = StdinReader.maxBytes,
        rejectInteractiveTTY: Bool = false,
        ttyErrorMessage: String = "Stdin is an interactive terminal.",
        ttyHint: String? = nil
    ) throws -> Data {
        if rejectInteractiveTTY && Darwin.isatty(STDIN_FILENO) != 0 {
            throw CLIError.invalidParams(ttyErrorMessage, hint: ttyHint)
        }

        var result = Data()
        var buffer = [UInt8](repeating: 0, count: chunkSize)
        while true {
            let count = Darwin.read(STDIN_FILENO, &buffer, buffer.count)
            if count > 0 {
                if result.count + count > maxBytes {
                    throw CLIError.invalidParams(
                        "Input from stdin exceeds the 4 MB maximum size.",
                        hint: "Reduce the piped payload to at most 4 MB."
                    )
                }
                result.append(contentsOf: buffer[0..<count])
            } else if count == 0 {
                break
            } else if errno == EINTR {
                continue
            } else {
                let message = String(cString: strerror(errno))
                throw CLIError.invalidParams("Failed to read from stdin: \(message)")
            }
        }
        return result
    }
}

// MARK: - Token handling

enum TokenIO {
    static func readStdin() throws -> String {
        let data = try StdinReader.readBounded(maxBytes: StdinReader.maxBytes, rejectInteractiveTTY: false)
        guard let text = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            throw CLIError.invalidParams("No token was read from stdin.", hint: "Pipe a token: printf '%s' TOKEN | marginctl auth set --token-stdin")
        }
        return text
    }

    static func mask(_ token: String) -> String {
        let characters = Array(token)
        guard characters.count > 8 else { return String(repeating: "•", count: characters.count) }
        return "\(String(characters.prefix(4)))…\(String(characters.suffix(4)))"
    }
}

// MARK: - Keychain-quality permission check (public Security framework only)

enum FileProtection {
    /// Returns the POSIX mode of a path, or nil when unavailable.
    static func posixMode(at path: String) -> Int16? {
        var attributes = stat()
        guard stat(path, &attributes) == 0 else { return nil }
        return Int16(attributes.st_mode & 0o7777)
    }
}
