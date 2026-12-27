import Foundation

/// Parsed global options plus the positional command path.
struct GlobalOptions {
    var json = false
    var pretty = false
    var human = false
    var inputPath: String?
    var launch = false
    var url: String?
    var port: Int?
    var token: String?
    var help = false
    var version = false
    var showVersion = false
    var arguments: [String] = []
}

/// A parsed token: either a flag (`--name`, optionally `--name=value`) or a positional value.
enum ParsedToken {
    case flag(String, String?)
    case positional(String)
}

struct CLIParser {
    static let helpText = """
    marginctl 1.0.0 — native CLI for a running Margin.app (JSON-RPC 2.0 over loopback HTTP)

    USAGE
      marginctl [GLOBAL OPTIONS] <command> [subcommand] [ARGS]

    GLOBAL OPTIONS
      --json                 Structured JSON output (default)
      --pretty               Pretty-printed JSON output
      --human                Concise human-readable output
      --input <path|->       Read a JSON object of parameters from a file or stdin
      --launch               Launch Margin.app if the agent endpoint is not running
      --endpoint <url>       Loopback agent URL
      --port <port>          Agent port (rewrites the loopback URL port)
      --token <token>        Bearer token
      --help, -h             Show help
      --version              Show CLI version

    COMMANDS
      version                        Print CLI and API version
      status                         Check app health and agent status
      schema [--method <name>]       List or filter the JSON-RPC schema
      auth set|show|clear            Manage local agent authentication
      install [--dir <path>]         Install a marginctl symlink on PATH
      lists list|get|create|update|delete
      tasks list|get|create|update|complete|reopen|delete
      events list|get|create|update|delete
      blocks list|get|create|move|complete|delete
      captures list|add|update|archive|restore|convert|delete
      plan preview|apply             Preview or apply a JSON operation plan
      analytics summary|report       Aggregate task and event analytics
      history [--limit <n>] [--include-undone]
      undo <operationId>

    SECURITY
      Only http://127.0.0.1, http://localhost and http://[::1] are accepted.
      Tokens are read from flags, environment, ~/.config/margin/agent.json, in that order.

    Run `marginctl <command> --help` for command-specific usage.
    """

    // MARK: - Tokenization

    static func tokenize(_ argv: [String]) -> [ParsedToken] {
        var tokens: [ParsedToken] = []
        var index = 0
        while index < argv.count {
            let argument = argv[index]
            index += 1
            if argument == "--" {
                tokens.append(contentsOf: argv[index...].map(ParsedToken.positional))
                break
            }
            if argument.hasPrefix("--") {
                let body = String(argument.dropFirst(2))
                if let equals = body.firstIndex(of: "=") {
                    tokens.append(.flag(String(body[..<equals]), String(body[body.index(after: equals)...])))
                } else {
                    tokens.append(.flag(body, nil))
                }
            } else if argument.count > 1 && argument.hasPrefix("-") && argument != "-" {
                // Keep negative numeric literals (e.g. `--alert -300`) as value tokens instead of flags.
                let body = String(argument.dropFirst())
                if let first = body.first, first.isASCII && first.isNumber, Double(argument) != nil {
                    tokens.append(.positional(argument))
                } else {
                    tokens.append(.flag(body, nil))
                }
            } else {
                tokens.append(.positional(argument))
            }
        }
        return tokens
    }

    /// Finds command words without mistaking a leading global flag's argument
    /// for a command. The indices distinguish the legacy global `--url`
    /// from an event's own `--url`.
    private static func commandWords(_ tokens: [ParsedToken]) -> [(String, Int)] {
        let valueFlags: Set<String> = ["input", "endpoint", "url", "port", "token"]
        var words: [(String, Int)] = []
        var index = 0
        while index < tokens.count, words.count < 2 {
            switch tokens[index] {
            case .positional(let value):
                words.append((value, index))
            case .flag(let name, let inline):
                if valueFlags.contains(name), inline == nil,
                   index + 1 < tokens.count, case .positional = tokens[index + 1] {
                    index += 1
                }
            }
            index += 1
        }
        return words
    }

    /// Consumes global flags once, leaving command-specific flags and positional
    /// arguments. A plan's input file or stdin is read in main, like other commands.
    static func splitGlobal(_ tokens: [ParsedToken]) throws -> (GlobalOptions, [ParsedToken]) {
        var options = GlobalOptions()
        let words = commandWords(tokens)
        let command = words.first?.0
        let subcommand = words.count > 1 ? words[1] : nil
        let tokenIsCommandFlag = command == "auth" && subcommand?.0 == "set"
        let isEventWrite = command == "events" && ["create", "update"].contains(subcommand?.0 ?? "")
        var hasExplicitEndpoint = false
        var hasAmbiguousEventLink = false

        var remainder: [ParsedToken] = []
        var index = 0

        func nextValue(_ flag: String, _ inline: String?) throws -> String {
            if let inline { return inline }
            guard index < tokens.count, case .positional(let value) = tokens[index] else {
                throw CLIError.usage("Missing value for \(flag).", hint: "Pass \(flag) <value>.")
            }
            index += 1
            return value
        }

        while index < tokens.count {
            let token = tokens[index]
            index += 1
            guard case .flag(let name, let inline) = token else {
                remainder.append(token)
                continue
            }
            switch name {
            case "json":
                options.json = true
            case "pretty":
                options.pretty = true
            case "human":
                options.human = true
            case "launch":
                options.launch = true
            case "help", "h":
                options.help = true
            case "version":
                options.version = true
            case "V":
                options.showVersion = true
            case "input":
                guard options.inputPath == nil else {
                    throw CLIError.invalidParams("Pass --input only once.")
                }
                options.inputPath = try nextValue("--input", inline)
            case "endpoint", "url":
                let belongsToEvent = name == "url" && isEventWrite && index - 1 > (subcommand?.1 ?? index)
                let value = try nextValue("--\(name)", inline)
                if belongsToEvent {
                    remainder.append(.flag(name, value))
                    if (try? AgentURLGuard.validate(value)) != nil {
                        hasAmbiguousEventLink = true
                    }
                } else {
                    options.url = value
                    if name == "endpoint" { hasExplicitEndpoint = !value.isEmpty }
                }
            case "port":
                let raw = try nextValue("--port", inline)
                guard let port = Int(raw), (1...65535).contains(port) else {
                    throw CLIError.invalidParams("--port must be an integer between 1 and 65535.", hint: "Example: --port 47821")
                }
                options.port = port
            case "token":
                let value = try nextValue("--token", inline)
                if tokenIsCommandFlag {
                    remainder.append(.flag(name, value))
                } else {
                    options.token = value
                }
            case "token-stdin", "conflict", "dry-run":
                remainder.append(token)
            default:
                remainder.append(token)
            }
        }
        // A legacy endpoint placed after the event subcommand must not fall
        // through as an event link and silently select the default workspace.
        if hasAmbiguousEventLink, (!hasExplicitEndpoint || options.url?.isEmpty != false),
           !options.help, !options.version, !options.showVersion {
            throw CLIError.invalidParams(
                "A loopback HTTP URL after events create/update is ambiguous.",
                hint: "Use --endpoint <agent-url> to choose Margin. To store a loopback URL on the event, use both --endpoint <agent-url> and --url <event-link>."
            )
        }
        return (options, remainder)
    }

    // MARK: - Flag set

    struct FlagSet {
        var values: [String: String] = [:]
        var toggles: Set<String> = []
        var positionals: [String] = []

        func string(_ key: String) -> String? { values[key] }
        func bool(_ key: String) -> Bool? {
            guard let raw = values[key] else { return toggles.contains(key) ? true : nil }
            switch raw.lowercased() {
            case "true", "1", "yes": return true
            case "false", "0", "no": return false
            default: return nil
            }
        }
        func strictBool(_ key: String) throws -> Bool? {
            guard let raw = values[key] else { return toggles.contains(key) ? true : nil }
            switch raw.lowercased() {
            case "true", "1", "yes": return true
            case "false", "0", "no": return false
            default:
                throw CLIError.invalidParams(
                    "Invalid boolean value '\(raw)' for --\(key).",
                    hint: "Use true or false."
                )
            }
        }
        func requiredString(_ key: String, hint: String) throws -> String {
            guard let value = values[key], !value.isEmpty else {
                throw CLIError.invalidParams("Missing --\(key).", hint: hint)
            }
            return value
        }
        func requiredBool(_ key: String, hint: String) throws -> Bool {
            guard let value = bool(key) else {
                throw CLIError.invalidParams("Missing or invalid --\(key).", hint: hint)
            }
            return value
        }
        func int(_ key: String) throws -> Int? {
            guard let raw = values[key] else { return nil }
            guard let value = Int(raw) else {
                throw CLIError.invalidParams("--\(key) must be an integer.", hint: "Example: --\(key) 10")
            }
            return value
        }
        func double(_ key: String) throws -> Double? {
            guard let raw = values[key] else { return nil }
            guard let value = Double(raw), value.isFinite else {
                throw CLIError.invalidParams("--\(key) must be a number.", hint: "Example: --\(key) 60")
            }
            return value
        }
    }

    /// Extracts the first subcommand positional token, skipping any leading command-level flags
    /// (e.g. `marginctl --dry-run plan apply` or `marginctl plan --dry-run apply`).
    static func popSubcommand(from tokens: [ParsedToken]) -> (String, [ParsedToken])? {
        let valueTakingFlags: Set<String> = [
            "conflict", "request-id", "dir", "method", "kind", "bucket", "list",
            "query", "due-before", "due-after", "from", "to", "task", "status",
            "period", "date", "limit", "title", "color", "notes", "due", "start",
            "end", "location", "url", "alert", "text", "reassign-to", "if-match",
            "pinned", "visible", "archive", "token", "all-day", "include-completed"
        ]
        var idx = 0
        while idx < tokens.count {
            switch tokens[idx] {
            case .positional(let value):
                var rest = tokens
                rest.remove(at: idx)
                return (value, rest)
            case .flag(let name, let inline):
                if inline == nil, valueTakingFlags.contains(name), idx + 1 < tokens.count {
                    if case .positional = tokens[idx + 1] {
                        idx += 2
                        continue
                    }
                }
                idx += 1
            }
        }
        return nil
    }

    /// Parses command-level tokens against an allow-list of value flags and boolean flags.
    static func parseFlags(_ tokens: [ParsedToken], valueFlags: Set<String>, boolFlags: Set<String> = []) throws -> FlagSet {
        var flags = FlagSet()
        var iterator = tokens.makeIterator()
        while let token = iterator.next() {
            switch token {
            case .positional(let value):
                flags.positionals.append(value)
            case .flag(let name, let inline):
                if boolFlags.contains(name) {
                    if let inline {
                        guard let parsed = Bool(inline.lowercased()) else {
                            throw CLIError.invalidParams("--\(name) expects true or false.", hint: "Use --\(name) or --\(name) false.")
                        }
                        if parsed { flags.toggles.insert(name) } else { flags.values[name] = "false" }
                    } else {
                        flags.toggles.insert(name)
                    }
                } else if valueFlags.contains(name) {
                    if let inline {
                        flags.values[name] = inline
                    } else {
                        guard let next = iterator.next(), case .positional(let value) = next else {
                            throw CLIError.usage("Missing value for --\(name).", hint: "Pass --\(name) <value>.")
                        }
                        flags.values[name] = value
                    }
                } else {
                    throw CLIError.usage("Unknown option --\(name).", hint: "Run `marginctl \(flags.positionals.first ?? "") --help`.")
                }
            }
        }
        return flags
    }
}

// MARK: - Command help

extension CLIParser {
    static func commandHelp(_ path: [String]) -> String? {
        switch path {
        case ["version"]:
            return """
            USAGE
              marginctl version

            Prints the CLI version, API version and executable path. Does not require Margin.app.
            """
        case ["status"]:
            return """
            USAGE
              marginctl status

            Calls GET /health and system.status (when authenticated). Reports running state,
            access mode, delete permission, port and object counts.
            """
        case ["schema"]:
            return """
            USAGE
              marginctl schema [--method <name>]

            Lists the JSON-RPC schema exposed by Margin.app. --method filters one method.
            """
        case ["auth"]:
            return authHelp
        case ["auth", "set"]:
            return """
            USAGE
              marginctl auth set [--token <token> | --token-stdin] [--endpoint <url>] [--port <port>]

            Stores agent credentials in ~/.config/margin/agent.json with mode 0600.
            --token-stdin reads the token from standard input without echoing it.
            """
        case ["auth", "show"]:
            return "USAGE\n  marginctl auth show\n\nShows the resolved URL, its source and whether a token is configured."
        case ["auth", "clear"]:
            return "USAGE\n  marginctl auth clear\n\nDeletes ~/.config/margin/agent.json."
        case ["install"]:
            return """
            USAGE
              marginctl install [--dir <path>]

            Creates or updates a marginctl symlink in <dir> (default ~/.local/bin).
            """
        case ["lists"]:
            return """
            USAGE
              marginctl lists <list|get|create|update|delete> [ARGS]

              list   [--kind taskList|calendar|all]
              get    <id>
              create --title <title> [--kind taskList|calendar] [--color #RRGGBB]
              update <id> [--title <title>] [--color #RRGGBB] [--pinned true|false] [--if-match <rev>]
              delete <id> [--reassign-to <id>] [--if-match <rev>]
            """
        case ["tasks"]:
            return """
            USAGE
              marginctl tasks <list|get|create|update|complete|reopen|delete> [ARGS]

              list     [--bucket inbox|today|scheduled|completed|all] [--list <id>] [--include-completed]
                       [--query <text>] [--due-before <date>] [--due-after <date>] [--limit <n>]
              get      <id>
              create   --title <title> [--list <id>] [--notes <text>] [--due <date>] [--all-day]
              update   <id> [--title <text>] [--notes <text>] [--clear-notes] [--list <id>]
                       [--due <date>] [--clear-due] [--if-match <rev>]
              complete <id> [--if-match <rev>]
              reopen   <id> [--if-match <rev>]
              delete   <id> [--if-match <rev>]
            """
        case ["events"]:
            return """
            USAGE
              marginctl events <list|get|create|update|delete> [ARGS]

              list   [--from <date>] [--to <date>] [--list <id>] [--query <text>] [--limit <n>]
              get    <id>
              create --title <title> --start <date> --end <date> [--list <id>] [--all-day]
                     [--location <text>] [--url <value>] [--notes <text>] [--alert <seconds>]
                     [--conflict fail|warn|allow] [--dry-run]
              update <id> [--title <title>] [--list <id>] [--start <date>] [--end <date>]
                     [--all-day true|false] [--location <text>] [--clear-location] [--url <value>]
                     [--clear-url] [--notes <text>] [--clear-notes] [--alert <seconds>]
                     [--clear-alert] [--conflict fail|warn|allow] [--dry-run] [--if-match <rev>]
              delete <id> [--if-match <rev>]

            Use --endpoint for the Margin connection. To save a loopback HTTP event link
            with --url, also specify --endpoint explicitly.
            """
        case ["blocks"]:
            return """
            USAGE
              marginctl blocks <list|get|create|move|complete|delete> [ARGS]

              list     [--from <date>] [--to <date>] [--task <id>] [--list <id>] [--include-completed true|false]
              get      <id>
              create   --task <id> --start <date> --end <date> [--alert <seconds>]
                       [--conflict fail|warn|allow] [--dry-run]
              move     <id> --start <date> --end <date> [--conflict fail|warn|allow]
                       [--dry-run] [--if-match <rev>]
              complete <id> [--incomplete] [--if-match <rev>]
              delete   <id> [--if-match <rev>]
            """
        case ["captures"]:
            return """
            USAGE
              marginctl captures <list|add|update|archive|restore|convert|delete> [ARGS]

              list    [--status pending|converted|archived|all] [--query <text>] [--limit <n>]
              add     --text <text> | <text>
              update  <id> --text <text> [--if-match <rev>]
              archive <id> [--if-match <rev>]
              restore <id> [--if-match <rev>]
              convert <id> --kind task|event [--list <id>] [--due <date>] [--start <date>]
                      [--end <date>] [--all-day] [--archive true|false] [--if-match <rev>]
                      [--conflict fail|warn|allow]
              delete  <id> [--if-match <rev>]
            """
        case ["plan"]:
            return """
            USAGE
              marginctl plan <preview|apply> [--input <file|->] [--conflict fail|warn|allow]
                             [--request-id <uuid>] [--dry-run]

              preview  Calls plan.preview to validate a JSON operation plan.
              apply    Calls plan.apply; --dry-run routes to plan.preview instead.
              Reuse --request-id only for a retry of the exact same plan.
            """
        case ["analytics"]:
            return """
            USAGE
              marginctl analytics <summary|report> [--period day|week|month] [--date <date>] [--list <id>]

            Computes aggregate task and event analytics for the supplied period.
            """
        case ["history"]:
            return "USAGE\n  marginctl history [--limit <n>] [--include-undone]\n\nLists recent reversible operations."
        case ["undo"]:
            return "USAGE\n  marginctl undo <operationId>\n\nUndoes one named operation. Requires delete access."
        default:
            return nil
        }
    }

    private static let authHelp = """
    USAGE
      marginctl auth <set|show|clear> [ARGS]

      set   [--token <token> | --token-stdin] [--endpoint <url>] [--port <port>]
      show  Shows resolved URL, source and token status.
      clear Removes the local agent configuration file.
    """
}
