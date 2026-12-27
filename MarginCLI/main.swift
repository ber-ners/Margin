import Foundation

struct MarginCLIApp {
    static func main() {
        let argv = Array(CommandLine.arguments.dropFirst())
        let options: GlobalOptions
        let tokens: [ParsedToken]
        do {
            let parsed = try CLIParser.splitGlobal(CLIParser.tokenize(argv))
            options = parsed.0
            tokens = parsed.1
        } catch let error as CLIError {
            OutputFormatting.writeError(error, options: GlobalOptions())
            exit(error.exitCode)
        } catch {
            OutputFormatting.writeError(.internalError(error.localizedDescription), options: GlobalOptions())
            exit(1)
        }

        if options.version || options.showVersion {
            print("1.0.0")
            return
        }

        let commandPath = tokens.compactMap { token -> String? in
            if case .positional(let value) = token { return value }
            return nil
        }
        if options.help || commandPath.isEmpty {
            let help: String
            if commandPath.isEmpty {
                help = CLIParser.helpText
            } else if commandPath.count >= 2, let subHelp = CLIParser.commandHelp(Array(commandPath.prefix(2))) {
                help = subHelp
            } else {
                help = CLIParser.commandHelp([commandPath[0]]) ?? CLIParser.helpText
            }
            print(help)
            return
        }

        // Remove only the leading command positional token at its actual index so any
        // command-level flags placed before the command word (e.g. `marginctl --dry-run plan apply`) are preserved.
        let commandPathArray = Array(commandPath.prefix(1))
        var dispatchTokens = tokens
        if let firstPosIndex = dispatchTokens.firstIndex(where: {
            if case .positional = $0 { return true }
            return false
        }) {
            dispatchTokens.remove(at: firstPosIndex)
        }
        do {
            let config = try AgentClientConfiguration.resolve(options: options)
            if commandPathArray == ["auth"] {
                try runAuth(tokens: dispatchTokens, options: options, config: config)
                return
            }
            let client = try AgentClient(configuration: config)
            if options.launch {
                if let error = AppLauncher.launchAndWait(health: { client.healthProbe() }) { throw error }
            }
            var input: [String: JSONValue]?
            if let path = options.inputPath { input = try InputReader.read(path) }
            let result = try Commands(client: client).run(commandPathArray, tokens: dispatchTokens, options: options, input: input)
            OutputFormatting.write(result, options: options)
        } catch let error as CLIError {
            OutputFormatting.writeError(error, options: options)
            exit(error.exitCode)
        } catch {
            OutputFormatting.writeError(.internalError(error.localizedDescription), options: options)
            exit(1)
        }
    }

    // MARK: - Auth subcommands (local, no app required)

    private static func runAuth(tokens: [ParsedToken], options: GlobalOptions, config: AgentClientConfiguration) throws {
        guard let (name, rest) = CLIParser.popSubcommand(from: tokens) else {
            throw CLIError.usage("auth requires a subcommand (set, show, clear).", hint: "Run marginctl auth --help.")
        }

        switch name {
        case "set":
            let flags = try CLIParser.parseFlags(
                rest,
                valueFlags: ["token", "token-stdin"],
                boolFlags: ["token-stdin"]
            )
            // --token-stdin is a switch that reads stdin; disallow supplying it a value.
            if flags.values["token-stdin"] != nil {
                throw CLIError.invalidParams("--token-stdin takes no value.", hint: "Pipe the token into marginctl auth set --token-stdin")
            }
            let url = config.url
            _ = try AgentURLGuard.validate(url)

            let token: String
            if flags.toggles.contains("token-stdin") {
                token = try TokenIO.readStdin()
            } else if let inline = flags.string("token"), !inline.isEmpty {
                token = inline
            } else {
                throw CLIError.invalidParams("Provide --token or --token-stdin.", hint: "Run marginctl auth set --help.")
            }
            try ConfigStore.save(AgentConfig(url: url, token: token))
            let mode = FileProtection.posixMode(at: ConfigStore.configURL.path) ?? 0
            OutputFormatting.write(CLIResult(method: "auth.set", data: .object([
                "path": .string(ConfigStore.configURL.path),
                "url": .string(url),
                "token": .string(TokenIO.mask(token)),
                "configured": .bool(true),
                "mode": .string(String(format: "%04o", mode)),
            ])), options: options)

        case "show":
            let flags = try CLIParser.parseFlags(rest, valueFlags: [])
            guard flags.positionals.isEmpty else {
                throw CLIError.invalidParams("auth show takes no arguments.", hint: "Run marginctl auth show --help.")
            }
            OutputFormatting.write(CLIResult(method: "auth.show", data: .object([
                "url": .string(config.url),
                "urlSource": .string(config.urlSource.rawValue),
                "token": config.token.map { .string(TokenIO.mask($0)) } ?? .null,
                "tokenSource": config.tokenSource.map { .string($0.rawValue) } ?? .null,
                "configured": .bool(config.token != nil),
                "configPath": .string(ConfigStore.configURL.path),
            ])), options: options)

        case "clear":
            let flags = try CLIParser.parseFlags(rest, valueFlags: [])
            guard flags.positionals.isEmpty else {
                throw CLIError.invalidParams("auth clear takes no arguments.", hint: "Run marginctl auth clear --help.")
            }
            try ConfigStore.clear()
            OutputFormatting.write(CLIResult(method: "auth.clear", data: .object([
                "path": .string(ConfigStore.configURL.path),
                "removed": .bool(true),
            ])), options: options)

        default:
            throw CLIError.methodNotFound("Unknown auth subcommand '\(name)'.", hint: "Run marginctl auth --help.")
        }
    }
}

MarginCLIApp.main()
