//
//  AgentDriverProtocol.swift
//  Calendr
//
//  Unified driver protocol and event vocabulary shared across Claude Code,
//  Codex app-server, and ACP agents (Antigravity, etc.).
//  Public macOS APIs only.
//

import Foundation

enum AgentTurnPhase: String, Codable, Equatable, Sendable {
    case idle
    case warming
    case running
    case asking
    case done
    case error
    case gone
}

enum AgentErrorKind: String, Codable, Equatable, Sendable {
    case rateLimit
    case authRequired
    case modelUnavailable
    case sessionLost
    case busy
    case network
}

enum AskCardKind: String, Codable, Equatable, Sendable {
    case permission
    case question
    case plan
    case other
}

struct AskOption: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let label: String
    let description: String
    let kind: String?

    init(id: String, label: String, description: String = "", kind: String? = nil) {
        self.id = id
        self.label = label
        self.description = description
        self.kind = kind
    }
}

struct AskQuestion: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let header: String
    let question: String
    let multiSelect: Bool
    let options: [AskOption]

    init(id: String = UUID().uuidString, header: String = "", question: String, multiSelect: Bool = false, options: [AskOption]) {
        self.id = id
        self.header = header
        self.question = question
        self.multiSelect = multiSelect
        self.options = options
    }
}

struct AskCard: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let kind: AskCardKind
    let title: String
    let detail: String
    let options: [AskOption]
    let questions: [AskQuestion]
    var isResolved: Bool

    init(
        id: String,
        kind: AskCardKind,
        title: String = "",
        detail: String = "",
        options: [AskOption] = [],
        questions: [AskQuestion] = [],
        isResolved: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.detail = detail
        self.options = options
        self.questions = questions
        self.isResolved = isResolved
    }
}

struct AskReply: Equatable, Sendable {
    var optionID: String?
    var note: String?
    var answers: [[String]]

    init(optionID: String? = nil, note: String? = nil, answers: [[String]] = []) {
        self.optionID = optionID
        self.note = note
        self.answers = answers
    }
}

enum ToolStepStatus: String, Codable, Equatable, Sendable {
    case running
    case completed
    case failed
}

struct ToolStepUpdate: Codable, Equatable, Sendable {
    let id: String
    let title: String
    let detail: String?
    let status: ToolStepStatus
    let outputSummary: String?

    init(
        id: String,
        title: String,
        detail: String? = nil,
        status: ToolStepStatus = .running,
        outputSummary: String? = nil
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.status = status
        self.outputSummary = outputSummary
    }
}

struct AgentPlanStep: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let title: String
    let status: String

    init(id: String = UUID().uuidString, title: String, status: String = "pending") {
        self.id = id
        self.title = title
        self.status = status
    }
}

enum AgentEvent: Sendable {
    case nativeSessionID(String)
    case turnPhase(phase: AgentTurnPhase, error: String? = nil, kind: AgentErrorKind? = nil)
    case aiText(String, append: Bool, messageKey: Int)
    case thinking(String, append: Bool, messageKey: Int)
    case toolUse(label: String)
    case toolStep(ToolStepUpdate)
    case planUpdate([AgentPlanStep])
    case ask(AskCard)
    case askResolved(id: String)
    case waitHint(milliseconds: Int)
    case rateLimitReset(Date)
    case retrying(String)
    case freshFallback(String)
    case alive
    case log(String)
    case exited(error: String?)
}

struct AgentDriverConfig: Sendable {
    let kind: AgentProviderKind
    let executablePath: String
    let workingDirectory: String
    let environment: [String: String]
    let resumeSessionID: String?
    let model: String?
    let effort: String?
    let askBeforeAct: Bool
    let systemNotes: String
}

protocol AgentDriver: Actor {
    nonisolated var kind: AgentProviderKind { get }
    var nativeSessionID: String? { get }
    nonisolated var events: AsyncStream<AgentEvent> { get }

    func start() async throws
    func send(_ text: String) async throws
    func answer(askID: String, reply: AskReply) async -> Bool
    func answerWithFreeText(_ text: String) async -> Bool
    func retune(model: String?, effort: String?) async -> Bool
    func interrupt() async
    func close() async
}

enum AgentToolFormatter {
    static func label(toolName: String, input: [String: JSONValue] = [:]) -> String {
        func cut(_ s: String?, _ maxLen: Int) -> String {
            let clean = (s ?? "")
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if clean.count <= maxLen { return clean }
            return String(clean.prefix(maxLen - 1)) + "…"
        }
        func base(_ path: String?) -> String {
            guard let path, !path.isEmpty else { return "" }
            return (path as NSString).lastPathComponent
        }
        switch toolName {
        case "Bash":
            let desc = input["description"]?.stringValue ?? input["command"]?.stringValue
            return "Run \(cut(desc, 42))"
        case "Read":
            return "Read \(base(input["file_path"]?.stringValue))"
        case "Edit", "MultiEdit", "NotebookEdit":
            return "Edit \(base(input["file_path"]?.stringValue ?? input["notebook_path"]?.stringValue))"
        case "Write":
            return "Write \(base(input["file_path"]?.stringValue))"
        case "Grep", "Glob":
            return "Search \(cut(input["pattern"]?.stringValue, 30))"
        case "WebFetch":
            return "Fetch \(cut(input["url"]?.stringValue, 36))"
        case "WebSearch":
            return "Search \(cut(input["query"]?.stringValue, 30))"
        case "Agent", "Task":
            return "Subtask \(cut(input["description"]?.stringValue, 30))"
        default:
            let short = toolName.split(separator: "_").last.map(String.init) ?? toolName
            return cut(short, 40)
        }
    }
}
