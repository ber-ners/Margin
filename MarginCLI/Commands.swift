import Foundation

/// Command dispatch and parameter construction for Margin's local API.
struct Commands {
    let client: AgentClient

    func run(_ path: [String], tokens: [ParsedToken], options: GlobalOptions, input: [String: JSONValue]?) throws -> CLIResult {
        guard let command = path.first else {
            throw CLIError.usage("Missing command.", hint: "Run marginctl --help for usage.")
        }
        switch command {
        case "version":
            return try versionCommand(tokens: tokens)
        case "status":
            return try statusCommand()
        case "schema":
            return try schemaCommand(tokens: tokens)
        case "auth":
            throw CLIError.usage("auth requires a subcommand (set, show, clear).", hint: "Run marginctl auth --help.")
        case "install":
            return try installCommand(tokens: tokens)
        case "lists":
            return try listsCommand(tokens: tokens, options: options, input: input)
        case "tasks":
            return try tasksCommand(tokens: tokens, options: options, input: input)
        case "events":
            return try eventsCommand(tokens: tokens, options: options, input: input)
        case "blocks":
            return try blocksCommand(tokens: tokens, options: options, input: input)
        case "captures":
            return try capturesCommand(tokens: tokens, options: options, input: input)
        case "plan":
            return try planCommand(tokens: tokens, options: options, input: input)
        case "analytics":
            return try analyticsCommand(tokens: tokens, options: options, input: input)
        case "history":
            return try historyCommand(tokens: tokens, options: options, input: input)
        case "undo":
            return try undoCommand(tokens: tokens, options: options, input: input)
        default:
            throw CLIError.methodNotFound("Unknown command '\(command)'.", hint: "Run marginctl --help for available commands.")
        }
    }

    // MARK: - Local commands

    private func versionCommand(tokens: [ParsedToken]) throws -> CLIResult {
        let flags = try CLIParser.parseFlags(tokens, valueFlags: [])
        guard flags.positionals.isEmpty else {
            throw CLIError.invalidParams("version takes no arguments.", hint: "Run marginctl version --help.")
        }
        let path = Bundle.main.executablePath ?? CommandLine.arguments.first ?? ProcessInfo.processInfo.processName
        return CLIResult(method: "cli.version", data: .object([
            "version": .string("1.0.0"),
            "apiVersion": .string(OutputFormatting.apiVersion),
            "executablePath": .string(path),
        ]))
    }

    private func statusCommand() throws -> CLIResult {
        let probe = client.healthProbe()
        guard case .healthy(let health) = probe else {
            if case .unreachable(let error) = probe { throw error }
            throw CLIError.appNotRunning("Margin.app is not reachable.")
        }

        var data: [String: JSONValue] = [
            "running": .bool(health.running ?? health.ok ?? true),
            "enabled": .bool(health.enabled ?? false),
            "authenticated": .bool(false),
            "port": health.port.map { .number(Double($0)) } ?? .null,
            "buildVariant": health.buildVariant.map(JSONValue.string) ?? .null,
        ]
        data["apiVersion"] = health.apiVersion.map(JSONValue.string) ?? .string(OutputFormatting.apiVersion)
        data["accessMode"] = health.accessMode.map(JSONValue.string) ?? .null
        data["allowDelete"] = health.allowDelete.map(JSONValue.bool) ?? .null
        if let counts = health.counts { data["counts"] = .object(counts) }

        if client.configuration.token != nil {
            let rpc = try client.call("system.status")
            let status = AgentClient.dataObject(from: rpc.result)
            for (key, value) in status where data[key] == nil || data[key] == .null { data[key] = value }
            data["authenticated"] = .bool(true)
            return CLIResult(method: "system.status", operationId: rpc.operationId, data: .object(data), warnings: rpc.warnings)
        }
        return CLIResult(method: "cli.status", data: .object(data))
    }

    private func schemaCommand(tokens: [ParsedToken]) throws -> CLIResult {
        let flags = try CLIParser.parseFlags(tokens, valueFlags: ["method"])
        var params: [String: JSONValue] = [:]
        Params.string(flags.string("method"), for: "method", into: &params)
        let rpc = try client.call("schema.get", params: Params.merged(params, with: nil))
        return CLIResult(method: "schema.get", operationId: rpc.operationId,
                         data: .object(AgentClient.dataObject(from: rpc.result)), warnings: rpc.warnings)
    }

    private func installCommand(tokens: [ParsedToken]) throws -> CLIResult {
        let flags = try CLIParser.parseFlags(tokens, valueFlags: ["dir"])
        guard flags.positionals.isEmpty else {
            throw CLIError.invalidParams("install takes no positional arguments.", hint: "Run marginctl install --help.")
        }
        let home = ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory()
        let directory = flags.string("dir").map { ($0 as NSString).expandingTildeInPath } ?? "\(home)/.local/bin"
        let directoryURL = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)

        let target = executablePath()
        let symlinkURL = directoryURL.appendingPathComponent("marginctl")
        let fileManager = FileManager.default
        // `attributesOfItem` reports dangling symlinks too (fileExists would not).
        if let attributes = try? fileManager.attributesOfItem(atPath: symlinkURL.path) {
            let isSymlink = (attributes[.type] as? FileAttributeType) == .typeSymbolicLink
            guard isSymlink else {
                throw CLIError.invalidState(
                    "\(symlinkURL.path) already exists and is not a symbolic link.",
                    hint: "Remove it manually or pass --dir with another directory."
                )
            }
            // Atomically swap existing symlink via temp symlink + rename to avoid TOCTOU gaps.
            let temporary = directoryURL.appendingPathComponent(".marginctl-\(UUID().uuidString)")
            do {
                try fileManager.createSymbolicLink(at: temporary, withDestinationURL: URL(fileURLWithPath: target))
                guard rename(temporary.path, symlinkURL.path) == 0 else {
                    let message = String(cString: strerror(errno))
                    _ = unlink(temporary.path)
                    throw CLIError.internalError("Could not replace \(symlinkURL.path): \(message)")
                }
            } catch let error as CLIError {
                throw error
            } catch {
                _ = unlink(temporary.path)
                throw CLIError.internalError("Could not replace \(symlinkURL.path): \(error.localizedDescription)")
            }
        } else {
            do {
                try fileManager.createSymbolicLink(at: symlinkURL, withDestinationURL: URL(fileURLWithPath: target))
            } catch {
                throw CLIError.internalError("Could not create \(symlinkURL.path): \(error.localizedDescription)")
            }
        }

        let path = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        let onPath = path.contains(directory) || path.contains(directoryURL.standardizedFileURL.path)
        return CLIResult(method: "cli.install", data: .object([
            "symlinkPath": .string(symlinkURL.path),
            "targetPath": .string(target),
            "onPath": .bool(onPath),
        ]))
    }

    private func executablePath() -> String {
        if let path = Bundle.main.executablePath, FileManager.default.isExecutableFile(atPath: path) {
            // Resolve symlinks so reinstalling from ~/.local/bin/marginctl does
            // not point the link at itself.
            return (path as NSString).resolvingSymlinksInPath
        }
        let argv0 = CommandLine.arguments.first ?? "marginctl"
        return (URL(fileURLWithPath: argv0).standardizedFileURL.path as NSString).resolvingSymlinksInPath
    }

    // MARK: - Lists

    private func listsCommand(tokens: [ParsedToken], options: GlobalOptions, input: [String: JSONValue]?) throws -> CLIResult {
        guard let (name, rest) = CLIParser.popSubcommand(from: tokens) else {
            throw CLIError.usage("Missing lists subcommand.", hint: "Run marginctl lists --help.")
        }
        switch name {
        case "list":
            let flags = try CLIParser.parseFlags(rest, valueFlags: ["kind"])
            var params: [String: JSONValue] = [:]
            Params.string(flags.string("kind"), for: "kind", into: &params)
            return try call("lists.list", params, options, input)
        case "get":
            let flags = try CLIParser.parseFlags(rest, valueFlags: [])
            let id = try requireID(flags, input: input, hint: "Run marginctl lists get <id>.")
            return try call("lists.get", ["id": .string(id)], options, input)
        case "create":
            let flags = try CLIParser.parseFlags(rest, valueFlags: ["title", "kind", "color"])
            guard flags.string("title") != nil || input?["title"]?.stringValue != nil else {
                throw CLIError.invalidParams("Missing --title for lists create.", hint: "Run marginctl lists --help.")
            }
            var params: [String: JSONValue] = [:]
            Params.string(flags.string("title"), for: "title", into: &params)
            Params.string(flags.string("kind"), for: "kind", into: &params)
            Params.string(flags.string("color"), for: "colorHex", into: &params)
            return try call("lists.create", params, options, input)
        case "update":
            let flags = try CLIParser.parseFlags(rest, valueFlags: ["title", "color", "pinned", "visible", "if-match"])
            let id = try requireID(flags, input: input, hint: "Run marginctl lists update <id> --title <title>.")
            var params: [String: JSONValue] = ["id": .string(id)]
            Params.string(flags.string("title"), for: "title", into: &params)
            Params.string(flags.string("color"), for: "colorHex", into: &params)
            Params.bool(try flags.strictBool("pinned"), for: "isPinned", into: &params)
            Params.bool(try flags.strictBool("visible"), for: "isVisible", into: &params)
            addIfMatch(flags, &params)
            return try call("lists.update", params, options, input)
        case "delete":
            let flags = try CLIParser.parseFlags(rest, valueFlags: ["reassign-to", "if-match"])
            let id = try requireID(flags, input: input, hint: "Run marginctl lists delete <id>.")
            var params: [String: JSONValue] = ["id": .string(id)]
            Params.string(flags.string("reassign-to"), for: "reassignTo", into: &params)
            addIfMatch(flags, &params)
            return try call("lists.delete", params, options, input)
        default:
            throw CLIError.methodNotFound("Unknown lists subcommand '\(name)'.", hint: "Run marginctl lists --help.")
        }
    }

    // MARK: - Tasks

    private func tasksCommand(tokens: [ParsedToken], options: GlobalOptions, input: [String: JSONValue]?) throws -> CLIResult {
        guard let (name, rest) = CLIParser.popSubcommand(from: tokens) else {
            throw CLIError.usage("Missing tasks subcommand.", hint: "Run marginctl tasks --help.")
        }
        switch name {
        case "list":
            let flags = try CLIParser.parseFlags(rest, valueFlags: ["bucket", "list", "query", "due-before", "due-after", "limit"], boolFlags: ["include-completed"])
            var params: [String: JSONValue] = [:]
            Params.string(flags.string("bucket"), for: "bucket", into: &params)
            Params.string(flags.string("list"), for: "listId", into: &params)
            Params.bool(flags.bool("include-completed"), for: "includeCompleted", into: &params)
            Params.string(flags.string("query"), for: "query", into: &params)
            Params.string(flags.string("due-before"), for: "dueBefore", into: &params)
            Params.string(flags.string("due-after"), for: "dueAfter", into: &params)
            try addLimit(flags, &params)
            return try call("tasks.list", params, options, input)
        case "get":
            let flags = try CLIParser.parseFlags(rest, valueFlags: [], boolFlags: ["include-blocks"])
            var params: [String: JSONValue] = [
                "id": .string(try requireID(flags, input: input, hint: "Run marginctl tasks get <id>."))
            ]
            Params.bool(flags.bool("include-blocks"), for: "includeBlocks", into: &params)
            return try call("tasks.get", params, options, input)
        case "create":
            let flags = try CLIParser.parseFlags(rest, valueFlags: ["title", "list", "notes", "due"], boolFlags: ["all-day"])
            guard flags.string("title") != nil || input?["title"]?.stringValue != nil else {
                throw CLIError.invalidParams("Missing --title for tasks create.", hint: "Run marginctl tasks --help.")
            }
            var params: [String: JSONValue] = [:]
            Params.string(flags.string("title"), for: "title", into: &params)
            Params.string(flags.string("list"), for: "listId", into: &params)
            Params.string(flags.string("notes"), for: "notes", into: &params)
            Params.string(flags.string("due"), for: "dueDate", into: &params)
            Params.bool(flags.bool("all-day"), for: "isAllDayDue", into: &params)
            return try call("tasks.create", params, options, input)
        case "update":
            let flags = try CLIParser.parseFlags(rest, valueFlags: ["title", "notes", "list", "due", "all-day", "if-match"], boolFlags: ["clear-notes", "clear-due"])
            let id = try requireID(flags, input: input, hint: "Run marginctl tasks update <id>.")
            var params: [String: JSONValue] = ["id": .string(id)]
            Params.string(flags.string("title"), for: "title", into: &params)
            Params.string(flags.string("notes"), for: "notes", into: &params)
            Params.bool(flags.bool("clear-notes"), for: "clearNotes", into: &params)
            Params.string(flags.string("list"), for: "listId", into: &params)
            Params.string(flags.string("due"), for: "dueDate", into: &params)
            Params.bool(try flags.strictBool("all-day"), for: "isAllDayDue", into: &params)
            Params.bool(flags.bool("clear-due"), for: "clearDueDate", into: &params)
            addIfMatch(flags, &params)
            return try call("tasks.update", params, options, input)
        case "complete", "reopen":
            let flags = try CLIParser.parseFlags(rest, valueFlags: ["if-match"])
            let id = try requireID(flags, input: input, hint: "Run marginctl tasks \(name) <id>.")
            var params: [String: JSONValue] = [
                "id": .string(id),
                "isCompleted": .bool(name == "complete"),
            ]
            addIfMatch(flags, &params)
            return try call("tasks.setCompleted", params, options, input)
        case "delete":
            let flags = try CLIParser.parseFlags(rest, valueFlags: ["if-match"])
            let id = try requireID(flags, input: input, hint: "Run marginctl tasks delete <id>.")
            var params: [String: JSONValue] = ["id": .string(id)]
            addIfMatch(flags, &params)
            return try call("tasks.delete", params, options, input)
        default:
            throw CLIError.methodNotFound("Unknown tasks subcommand '\(name)'.", hint: "Run marginctl tasks --help.")
        }
    }

    // MARK: - Events

    private func eventsCommand(tokens: [ParsedToken], options: GlobalOptions, input: [String: JSONValue]?) throws -> CLIResult {
        guard let (name, rest) = CLIParser.popSubcommand(from: tokens) else {
            throw CLIError.usage("Missing events subcommand.", hint: "Run marginctl events --help.")
        }
        switch name {
        case "list":
            let flags = try CLIParser.parseFlags(rest, valueFlags: ["from", "to", "list", "query", "limit"])
            var params: [String: JSONValue] = [:]
            Params.string(flags.string("from"), for: "from", into: &params)
            Params.string(flags.string("to"), for: "to", into: &params)
            Params.string(flags.string("list"), for: "listId", into: &params)
            Params.string(flags.string("query"), for: "query", into: &params)
            try addLimit(flags, &params)
            return try call("events.list", params, options, input)
        case "get":
            let flags = try CLIParser.parseFlags(rest, valueFlags: [])
            return try call("events.get", ["id": .string(try requireID(flags, input: input, hint: "Run marginctl events get <id>."))], options, input)
        case "create":
            let flags = try CLIParser.parseFlags(
                rest,
                valueFlags: ["title", "start", "end", "list", "location", "url", "notes", "alert", "conflict"],
                boolFlags: ["all-day", "dry-run"]
            )
            guard flags.string("title") != nil || input?["title"]?.stringValue != nil else {
                throw CLIError.invalidParams("Missing --title for events create.", hint: "Run marginctl events --help.")
            }
            var params: [String: JSONValue] = [:]
            Params.string(flags.string("title"), for: "title", into: &params)
            Params.string(flags.string("start"), for: "startDate", into: &params)
            Params.string(flags.string("end"), for: "endDate", into: &params)
            Params.string(flags.string("list"), for: "listId", into: &params)
            Params.bool(flags.bool("all-day"), for: "isAllDay", into: &params)
            Params.string(flags.string("location"), for: "location", into: &params)
            Params.string(flags.string("url"), for: "url", into: &params)
            Params.string(flags.string("notes"), for: "notes", into: &params)
            try addAlert(flags, &params)
            try addConflict(flags, &params, options: options)
            Params.bool(flags.bool("dry-run"), for: "dryRun", into: &params)
            return try call("events.create", params, options, input)
        case "update":
            let flags = try CLIParser.parseFlags(
                rest,
                valueFlags: ["title", "list", "start", "end", "all-day", "location", "url", "notes", "alert", "conflict", "if-match"],
                boolFlags: ["clear-location", "clear-url", "clear-notes", "clear-alert", "dry-run"]
            )
            let id = try requireID(flags, input: input, hint: "Run marginctl events update <id>.")
            var params: [String: JSONValue] = ["id": .string(id)]
            Params.string(flags.string("title"), for: "title", into: &params)
            Params.string(flags.string("list"), for: "listId", into: &params)
            Params.string(flags.string("start"), for: "startDate", into: &params)
            Params.string(flags.string("end"), for: "endDate", into: &params)
            Params.bool(try flags.strictBool("all-day"), for: "isAllDay", into: &params)
            Params.string(flags.string("location"), for: "location", into: &params)
            Params.bool(flags.bool("clear-location"), for: "clearLocation", into: &params)
            Params.string(flags.string("url"), for: "url", into: &params)
            Params.bool(flags.bool("clear-url"), for: "clearUrl", into: &params)
            Params.string(flags.string("notes"), for: "notes", into: &params)
            Params.bool(flags.bool("clear-notes"), for: "clearNotes", into: &params)
            try addAlert(flags, &params)
            Params.bool(flags.bool("clear-alert"), for: "clearAlert", into: &params)
            try addConflict(flags, &params, options: options)
            addIfMatch(flags, &params)
            Params.bool(flags.bool("dry-run"), for: "dryRun", into: &params)
            return try call("events.update", params, options, input)
        case "delete":
            let flags = try CLIParser.parseFlags(rest, valueFlags: ["if-match"])
            let id = try requireID(flags, input: input, hint: "Run marginctl events delete <id>.")
            var params: [String: JSONValue] = ["id": .string(id)]
            addIfMatch(flags, &params)
            return try call("events.delete", params, options, input)
        default:
            throw CLIError.methodNotFound("Unknown events subcommand '\(name)'.", hint: "Run marginctl events --help.")
        }
    }

    // MARK: - Blocks

    private func blocksCommand(tokens: [ParsedToken], options: GlobalOptions, input: [String: JSONValue]?) throws -> CLIResult {
        guard let (name, rest) = CLIParser.popSubcommand(from: tokens) else {
            throw CLIError.usage("Missing blocks subcommand.", hint: "Run marginctl blocks --help.")
        }
        switch name {
        case "list":
            let flags = try CLIParser.parseFlags(rest, valueFlags: ["from", "to", "task", "list", "include-completed"])
            var params: [String: JSONValue] = [:]
            Params.string(flags.string("from"), for: "from", into: &params)
            Params.string(flags.string("to"), for: "to", into: &params)
            Params.string(flags.string("task"), for: "taskId", into: &params)
            Params.string(flags.string("list"), for: "listId", into: &params)
            Params.bool(try flags.strictBool("include-completed"), for: "includeCompleted", into: &params)
            return try call("blocks.list", params, options, input)
        case "get":
            let flags = try CLIParser.parseFlags(rest, valueFlags: [])
            return try call("blocks.get", ["id": .string(try requireID(flags, input: input, hint: "Run marginctl blocks get <id>."))], options, input)
        case "create":
            let flags = try CLIParser.parseFlags(rest, valueFlags: ["task", "start", "end", "alert", "conflict"], boolFlags: ["dry-run"])
            var params: [String: JSONValue] = [:]
            Params.string(flags.string("task"), for: "taskId", into: &params)
            if params["taskId"] == nil && input?["taskId"]?.stringValue == nil {
                throw CLIError.invalidParams("Missing --task for blocks create.", hint: "Run marginctl blocks --help.")
            }
            Params.string(flags.string("start"), for: "startDate", into: &params)
            Params.string(flags.string("end"), for: "endDate", into: &params)
            try addAlert(flags, &params)
            try addConflict(flags, &params, options: options)
            Params.bool(flags.bool("dry-run"), for: "dryRun", into: &params)
            return try call("blocks.create", params, options, input)
        case "move":
            let flags = try CLIParser.parseFlags(rest, valueFlags: ["start", "end", "conflict", "if-match"], boolFlags: ["dry-run"])
            let id = try requireID(flags, input: input, hint: "Run marginctl blocks move <id> --start <date> --end <date>.")
            var params: [String: JSONValue] = ["id": .string(id)]
            Params.string(flags.string("start"), for: "startDate", into: &params)
            Params.string(flags.string("end"), for: "endDate", into: &params)
            try addConflict(flags, &params, options: options)
            addIfMatch(flags, &params)
            Params.bool(flags.bool("dry-run"), for: "dryRun", into: &params)
            return try call("blocks.move", params, options, input)
        case "complete":
            let flags = try CLIParser.parseFlags(rest, valueFlags: ["if-match"], boolFlags: ["incomplete"])
            let id = try requireID(flags, input: input, hint: "Run marginctl blocks complete <id>.")
            var params: [String: JSONValue] = [
                "id": .string(id),
                "isCompleted": .bool(!flags.toggles.contains("incomplete")),
            ]
            addIfMatch(flags, &params)
            return try call("blocks.setCompleted", params, options, input)
        case "delete":
            let flags = try CLIParser.parseFlags(rest, valueFlags: ["if-match"])
            let id = try requireID(flags, input: input, hint: "Run marginctl blocks delete <id>.")
            var params: [String: JSONValue] = ["id": .string(id)]
            addIfMatch(flags, &params)
            return try call("blocks.delete", params, options, input)
        default:
            throw CLIError.methodNotFound("Unknown blocks subcommand '\(name)'.", hint: "Run marginctl blocks --help.")
        }
    }

    // MARK: - Captures

    private func capturesCommand(tokens: [ParsedToken], options: GlobalOptions, input: [String: JSONValue]?) throws -> CLIResult {
        guard let (name, rest) = CLIParser.popSubcommand(from: tokens) else {
            throw CLIError.usage("Missing captures subcommand.", hint: "Run marginctl captures --help.")
        }
        switch name {
        case "list":
            let flags = try CLIParser.parseFlags(rest, valueFlags: ["status", "query", "limit"])
            var params: [String: JSONValue] = [:]
            Params.string(flags.string("status"), for: "status", into: &params)
            Params.string(flags.string("query"), for: "query", into: &params)
            try addLimit(flags, &params)
            return try call("captures.list", params, options, input)
        case "add":
            let flags = try CLIParser.parseFlags(rest, valueFlags: ["text"])
            let text = flags.string("text") ?? flags.positionals.first ?? input?["text"]?.stringValue
            guard let text, !text.isEmpty else {
                throw CLIError.invalidParams("Missing capture text.", hint: "Run `marginctl captures add --text '...'`.")
            }
            var params: [String: JSONValue] = [:]
            if let cliText = flags.string("text") ?? flags.positionals.first {
                params["text"] = .string(cliText)
            }
            return try call("captures.add", params, options, input)
        case "update":
            let flags = try CLIParser.parseFlags(rest, valueFlags: ["text", "if-match"])
            let id = try requireID(flags, input: input, hint: "Run marginctl captures update <id> --text <text>.")
            var params: [String: JSONValue] = ["id": .string(id)]
            Params.string(flags.string("text"), for: "text", into: &params)
            if params["text"] == nil && input?["text"]?.stringValue == nil {
                throw CLIError.invalidParams("Missing --text for captures update.", hint: "Run marginctl captures --help.")
            }
            addIfMatch(flags, &params)
            return try call("captures.update", params, options, input)
        case "archive", "restore", "delete":
            let flags = try CLIParser.parseFlags(rest, valueFlags: ["if-match"])
            let id = try requireID(flags, input: input, hint: "Run marginctl captures \(name) <id>.")
            var params: [String: JSONValue] = ["id": .string(id)]
            addIfMatch(flags, &params)
            return try call("captures.\(name)", params, options, input)
        case "convert":
            let flags = try CLIParser.parseFlags(
                rest,
                valueFlags: ["kind", "list", "due", "start", "end", "archive", "if-match", "conflict"],
                boolFlags: ["all-day"]
            )
            let id = try requireID(flags, input: input, hint: "Run marginctl captures convert <id> --kind task|event.")
            let kind = flags.string("kind") ?? input?["kind"]?.stringValue
            guard let kind, ["task", "event"].contains(kind) else {
                throw CLIError.invalidParams("Missing or invalid --kind for captures convert.", hint: "Use --kind task or --kind event.")
            }
            var params: [String: JSONValue] = ["id": .string(id), "kind": .string(kind)]
            Params.string(flags.string("list"), for: "listId", into: &params)
            Params.string(flags.string("due"), for: "dueDate", into: &params)
            Params.string(flags.string("start"), for: "startDate", into: &params)
            Params.string(flags.string("end"), for: "endDate", into: &params)
            Params.bool(flags.bool("all-day"), for: "isAllDay", into: &params)
            Params.bool(try flags.strictBool("archive"), for: "archive", into: &params)
            try addConflict(flags, &params, options: options)
            addIfMatch(flags, &params)
            return try call("captures.convert", params, options, input)
        default:
            throw CLIError.methodNotFound("Unknown captures subcommand '\(name)'.", hint: "Run marginctl captures --help.")
        }
    }

    // MARK: - Plan, analytics, history, undo

    private func planCommand(tokens: [ParsedToken], options: GlobalOptions, input: [String: JSONValue]?) throws -> CLIResult {
        guard let (name, rest) = CLIParser.popSubcommand(from: tokens) else {
            throw CLIError.usage("Missing plan subcommand.", hint: "Run marginctl plan --help.")
        }
        guard ["preview", "apply"].contains(name) else {
            throw CLIError.methodNotFound("Unknown plan subcommand '\(name)'.", hint: "Run marginctl plan --help.")
        }
        let flags = try CLIParser.parseFlags(rest, valueFlags: ["conflict", "request-id"], boolFlags: ["dry-run"])
        guard flags.positionals.isEmpty else { throw CLIError.invalidParams("plan takes no positional arguments.") }
        var params: [String: JSONValue] = [:]
        try addConflict(flags, &params, options: options)
        let method = (name == "apply" && flags.toggles.contains("dry-run")) ? "plan.preview" : "plan.\(name)"
        Params.string(flags.string("request-id"), for: "requestId", into: &params)
        var merged = Params.merged(params, with: input)
        if method == "plan.preview" { merged.removeValue(forKey: "requestId") }
        if let key = merged["requestId"], key != .null {
            guard let text = key.stringValue, UUID(uuidString: text) != nil else {
                throw CLIError.invalidParams("requestId must be a UUID.", hint: "Generate one with uuidgen and keep it with the plan.")
            }
            // A newer CLI might be pointing at an older running app. That app
            // would simply ignore requestId; don't send a write with a false retry guarantee.
            let schema = try client.call("schema.get", params: ["method": .string("plan.apply")])
            let methods = AgentClient.dataObject(from: schema.result)["methods"]?.arrayValue ?? []
            let apply = methods.compactMap(\.objectValue).first { $0["name"]?.stringValue == "plan.apply" }
            let acceptsKey = apply?["params"]?.arrayValue?.contains { $0.objectValue?["name"]?.stringValue == "requestId" } ?? false
            guard acceptsKey else {
                throw CLIError.invalidState("The running Margin app does not support safe plan retries.",
                                            hint: "Update the app. No plan was submitted.")
            }
        }
        let rpc = try client.call(method, params: merged)
        return CLIResult(method: method, operationId: rpc.operationId,
                         data: .object(AgentClient.dataObject(from: rpc.result)), warnings: rpc.warnings)
    }

    private func analyticsCommand(tokens: [ParsedToken], options: GlobalOptions, input: [String: JSONValue]?) throws -> CLIResult {
        guard let (name, rest) = CLIParser.popSubcommand(from: tokens) else {
            throw CLIError.usage("Missing analytics subcommand.", hint: "Run marginctl analytics --help.")
        }
        guard ["summary", "report"].contains(name) else {
            throw CLIError.methodNotFound("Unknown analytics subcommand '\(name)'.", hint: "Run marginctl analytics --help.")
        }
        let flags = try CLIParser.parseFlags(rest, valueFlags: ["period", "date", "list"])
        var params: [String: JSONValue] = [:]
        Params.string(flags.string("period"), for: "period", into: &params)
        Params.string(flags.string("date"), for: "date", into: &params)
        Params.string(flags.string("list"), for: "listId", into: &params)
        return try call("analytics.\(name)", params, options, input)
    }

    private func historyCommand(tokens: [ParsedToken], options: GlobalOptions, input: [String: JSONValue]?) throws -> CLIResult {
        let flags = try CLIParser.parseFlags(tokens, valueFlags: ["limit"], boolFlags: ["include-undone"])
        var params: [String: JSONValue] = [:]
        Params.bool(flags.bool("include-undone"), for: "includeUndone", into: &params)
        try addLimit(flags, &params)
        return try call("history.list", params, options, input)
    }

    private func undoCommand(tokens: [ParsedToken], options: GlobalOptions, input: [String: JSONValue]?) throws -> CLIResult {
        let flags = try CLIParser.parseFlags(tokens, valueFlags: [])
        guard flags.positionals.count == 1, let id = flags.positionals.first, UUID(uuidString: id) != nil else {
            throw CLIError.invalidParams("Provide exactly one operation UUID.", hint: "Use marginctl history --json to find it.")
        }
        return try call("undo.apply", ["operationId": .string(id)], options, input)
    }

    // MARK: - Helpers

    private func call(_ method: String, _ params: [String: JSONValue], _ options: GlobalOptions, _ input: [String: JSONValue]?) throws -> CLIResult {
        let rpc = try client.call(method, params: Params.merged(params, with: input))
        return CLIResult(method: method, operationId: rpc.operationId,
                         data: .object(AgentClient.dataObject(from: rpc.result)), warnings: rpc.warnings)
    }

    private func requireID(_ flags: CLIParser.FlagSet, input: [String: JSONValue]? = nil, hint: String) throws -> String {
        if let id = flags.positionals.first, !id.isEmpty {
            return id
        }
        if let id = input?["id"]?.stringValue, !id.isEmpty {
            return id
        }
        throw CLIError.invalidParams("Missing object id.", hint: hint)
    }

    private func addIfMatch(_ flags: CLIParser.FlagSet, _ params: inout [String: JSONValue]) {
        Params.string(flags.string("if-match"), for: "ifMatch", into: &params)
        Params.string(flags.string("if-match"), for: "expectedRevision", into: &params)
    }

    private func addLimit(_ flags: CLIParser.FlagSet, _ params: inout [String: JSONValue]) throws {
        if let limit = try flags.int("limit") {
            guard limit > 0 else {
                throw CLIError.invalidParams("--limit must be greater than zero.", hint: "Example: --limit 50")
            }
            params["limit"] = .number(Double(limit))
        }
    }

    private func addAlert(_ flags: CLIParser.FlagSet, _ params: inout [String: JSONValue]) throws {
        if let alert = try flags.double("alert") {
            // Margin represents pre-start alerts as negative relative offsets (e.g. -300 = 5m before start).
            // Accept both positive lead seconds (`--alert 300`) and negative relative offsets (`--alert -300`).
            let normalizedOffset = alert > 0 ? -alert : alert
            params["alertOffset"] = .number(normalizedOffset)
        }
    }

    private func addConflict(_ flags: CLIParser.FlagSet, _ params: inout [String: JSONValue], options: GlobalOptions) throws {
        // Only set the key when the caller passed --conflict; otherwise let the
        // server default (warn) or the --input payload decide.
        guard let value = flags.string("conflict") else { return }
        guard ["fail", "warn", "allow"].contains(value) else {
            throw CLIError.invalidParams("Invalid --conflict value '\(value)'.", hint: "Use fail, warn, or allow.")
        }
        params["conflictPolicy"] = .string(value)
    }
}

// MARK: - Input file handling

enum InputReader {
    static let maxInputBytes = StdinReader.maxBytes

    static func read(_ path: String) throws -> [String: JSONValue] {
        let data: Data
        if path == "-" {
            data = try StdinReader.readBounded(
                maxBytes: maxInputBytes,
                rejectInteractiveTTY: true,
                ttyErrorMessage: "Refusing to read --input - from an interactive terminal (stdin is a TTY).",
                ttyHint: "Pipe JSON into stdin (e.g. printf '{...}' | marginctl ... --input -) or pass a file path."
            )
        } else {
            let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw CLIError.invalidParams("Input file not found: \(path).", hint: "Pass --input <path|->.")
            }
            if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
               let size = attrs[.size] as? NSNumber,
               size.intValue > maxInputBytes {
                throw CLIError.invalidParams(
                    "Input file \(path) exceeds the 4 MB maximum request size.",
                    hint: "Reduce the JSON payload to at most 4 MB."
                )
            }
            do {
                data = try Data(contentsOf: url)
            } catch {
                throw CLIError.invalidParams("Cannot read input file \(path): \(error.localizedDescription)")
            }
            guard data.count <= maxInputBytes else {
                throw CLIError.invalidParams(
                    "Input file \(path) exceeds the 4 MB maximum request size.",
                    hint: "Reduce the JSON payload to at most 4 MB."
                )
            }
        }
        do {
            // Decode directly so numeric 0/1 cannot bridge through NSNumber as booleans.
            return try JSONDecoder().decode([String: JSONValue].self, from: data)
        } catch {
            throw CLIError.invalidParams("Invalid JSON in --input: \(error.localizedDescription)")
        }
    }
}
