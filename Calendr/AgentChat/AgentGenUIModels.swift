//
//  AgentGenUIModels.swift
//  Calendr
//
//  Declarative, native SwiftUI GenUI data models, lenient streaming-safe JSON
//  parser for ```margin-ui blocks, and real-data builders for Margin analytics
//  and schedule visualizations. Zero WebView; public macOS APIs only.
//

import Foundation

// MARK: - Core Semantic Tokens

enum AgentGenUITone: String, Codable, Equatable, Sendable {
    case accent
    case green
    case purple
    case teal
    case amber
    case red
    case neutral

    init(flexible raw: String?) {
        switch (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "green", "emerald", "success", "positive", "done", "agent":
            self = .green
        case "purple", "violet", "indigo":
            self = .purple
        case "teal", "cyan", "mint":
            self = .teal
        case "amber", "orange", "yellow", "warning", "warn", "waiting":
            self = .amber
        case "red", "rose", "danger", "error", "conflict":
            self = .red
        case "blue", "accent", "primary", "info", "self", "user":
            self = .accent
        default:
            self = .neutral
        }
    }
}

// MARK: - GenUI Block Sum Type

enum AgentGenUIBlock: Codable, Equatable, Identifiable, Sendable {
    case metrics(AgentGenUIMetricsData)
    case bars(AgentGenUIBarsData)
    case timeline(AgentGenUITimelineData)
    case tasks(AgentGenUITasksData)
    case options(AgentGenUIOptionsData)
    case diff(AgentGenUIDiffData)
    case callout(AgentGenUICalloutData)
    case actions(AgentGenUIActionsData)
    case notePreview(AgentGenUINotePreviewData)

    var id: String {
        switch self {
        case .metrics(let d): return d.id
        case .bars(let d): return d.id
        case .timeline(let d): return d.id
        case .tasks(let d): return d.id
        case .options(let d): return d.id
        case .diff(let d): return d.id
        case .callout(let d): return d.id
        case .actions(let d): return d.id
        case .notePreview(let d): return d.id
        }
    }
}

enum AgentNoteWriteMode: String, Codable, Equatable, Sendable {
    case append
    case replace

    init(flexible raw: String?) {
        switch (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "replace", "overwrite", "set":
            self = .replace
        default:
            self = .append
        }
    }
}

struct AgentGenUINoteOutcome: Codable, Equatable, Sendable {
    enum Status: String, Codable, Equatable, Sendable {
        case applied
        case dismissed
        case undone
    }

    var status: Status
    var mode: AgentNoteWriteMode
    var targetKind: AgentMentionEntityKind
    var targetID: String
    var targetTitle: String
    var operationID: String?
    var savedContent: String?

    init(
        status: Status,
        mode: AgentNoteWriteMode = .append,
        targetKind: AgentMentionEntityKind = .task,
        targetID: String = "",
        targetTitle: String = "",
        operationID: String? = nil,
        savedContent: String? = nil
    ) {
        self.status = status
        self.mode = mode
        self.targetKind = targetKind
        self.targetID = targetID
        self.targetTitle = targetTitle
        self.operationID = operationID
        self.savedContent = savedContent
    }
}

/// Persisted per-message interaction state so checkbox toggles, selected A/B
/// options, note preview saves, and one-click inbox additions survive pane switches
/// and app relaunches.
struct AgentGenUIInteractionState: Codable, Equatable, Sendable {
    var chosenOptionByBlockID: [String: String]
    var checkedTaskIDsByBlockID: [String: [String]]
    var createdTaskIDsByRowID: [String: String]
    var appliedTimelineBlockIDs: [String]
    var noteOutcomeByBlockID: [String: AgentGenUINoteOutcome]

    init(
        chosenOptionByBlockID: [String: String] = [:],
        checkedTaskIDsByBlockID: [String: [String]] = [:],
        createdTaskIDsByRowID: [String: String] = [:],
        appliedTimelineBlockIDs: [String] = [],
        noteOutcomeByBlockID: [String: AgentGenUINoteOutcome] = [:]
    ) {
        self.chosenOptionByBlockID = chosenOptionByBlockID
        self.checkedTaskIDsByBlockID = checkedTaskIDsByBlockID
        self.createdTaskIDsByRowID = createdTaskIDsByRowID
        self.appliedTimelineBlockIDs = appliedTimelineBlockIDs
        self.noteOutcomeByBlockID = noteOutcomeByBlockID
    }

    private enum CodingKeys: String, CodingKey {
        case chosenOptionByBlockID
        case checkedTaskIDsByBlockID
        case createdTaskIDsByRowID
        case appliedTimelineBlockIDs
        case noteOutcomeByBlockID
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        chosenOptionByBlockID = try c.decodeIfPresent([String: String].self, forKey: .chosenOptionByBlockID) ?? [:]
        checkedTaskIDsByBlockID = try c.decodeIfPresent([String: [String]].self, forKey: .checkedTaskIDsByBlockID) ?? [:]
        createdTaskIDsByRowID = try c.decodeIfPresent([String: String].self, forKey: .createdTaskIDsByRowID) ?? [:]
        appliedTimelineBlockIDs = try c.decodeIfPresent([String].self, forKey: .appliedTimelineBlockIDs) ?? []
        noteOutcomeByBlockID = try c.decodeIfPresent([String: AgentGenUINoteOutcome].self, forKey: .noteOutcomeByBlockID) ?? [:]
    }

    var isEmpty: Bool {
        chosenOptionByBlockID.isEmpty
            && checkedTaskIDsByBlockID.isEmpty
            && createdTaskIDsByRowID.isEmpty
            && appliedTimelineBlockIDs.isEmpty
            && noteOutcomeByBlockID.isEmpty
    }
}

// MARK: - Concept 1: Apple Bento KPI Metrics & Distribution Bars

struct AgentGenUIMetricItem: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let label: String
    let value: String
    let subtitle: String?
    let badge: String?
    let badgeTone: AgentGenUITone
    let ringProgress: Double? // 0...1
    let ringLabel: String?
    let tone: AgentGenUITone

    init(
        id: String = UUID().uuidString,
        label: String,
        value: String,
        subtitle: String? = nil,
        badge: String? = nil,
        badgeTone: AgentGenUITone = .green,
        ringProgress: Double? = nil,
        ringLabel: String? = nil,
        tone: AgentGenUITone = .green
    ) {
        self.id = id
        self.label = label
        self.value = value
        self.subtitle = subtitle
        self.badge = badge
        self.badgeTone = badgeTone
        self.ringProgress = ringProgress
        self.ringLabel = ringLabel
        self.tone = tone
    }
}

struct AgentGenUIMetricsData: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let items: [AgentGenUIMetricItem]

    init(id: String = UUID().uuidString, items: [AgentGenUIMetricItem]) {
        self.id = id
        self.items = items
    }
}

struct AgentGenUIBarItem: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let label: String
    let valueText: String
    let ratio: Double // 0...1
    let colorHex: String?
    let tone: AgentGenUITone

    init(
        id: String = UUID().uuidString,
        label: String,
        valueText: String,
        ratio: Double,
        colorHex: String? = nil,
        tone: AgentGenUITone = .accent
    ) {
        self.id = id
        self.label = label
        self.valueText = valueText
        self.ratio = max(0, min(1, ratio))
        self.colorHex = colorHex
        self.tone = tone
    }
}

struct AgentGenUISparkBar: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let label: String
    let primaryValue: Double
    let secondaryValue: Double?
    let tooltip: String?

    init(
        id: String = UUID().uuidString,
        label: String,
        primaryValue: Double,
        secondaryValue: Double? = nil,
        tooltip: String? = nil
    ) {
        self.id = id
        self.label = label
        self.primaryValue = max(0, primaryValue)
        self.secondaryValue = secondaryValue.map { max(0, $0) }
        self.tooltip = tooltip
    }
}

struct AgentGenUIBarsData: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let title: String
    let actionTitle: String?
    let analyticsPeriod: String? // "day", "week", "month"
    let items: [AgentGenUIBarItem]
    let sparkline: [AgentGenUISparkBar]

    init(
        id: String = UUID().uuidString,
        title: String,
        actionTitle: String? = nil,
        analyticsPeriod: String? = nil,
        items: [AgentGenUIBarItem],
        sparkline: [AgentGenUISparkBar] = []
    ) {
        self.id = id
        self.title = title
        self.actionTitle = actionTitle
        self.analyticsPeriod = analyticsPeriod
        self.items = items
        self.sparkline = sparkline
    }
}

// MARK: - Concept 2: Interactive Mini Timeline

struct AgentGenUITimelineSlot: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let title: String
    let startTime: String // "16:00"
    let endTime: String   // "18:00"
    let durationText: String?
    let tag: String?
    let isExisting: Bool
    let isChecked: Bool
    let colorHex: String?
    let tone: AgentGenUITone
    let targetKind: String?
    let targetUUID: String?

    init(
        id: String = UUID().uuidString,
        title: String,
        startTime: String,
        endTime: String,
        durationText: String? = nil,
        tag: String? = nil,
        isExisting: Bool = false,
        isChecked: Bool = true,
        colorHex: String? = nil,
        tone: AgentGenUITone = .accent,
        targetKind: String? = nil,
        targetUUID: String? = nil
    ) {
        self.id = id
        self.title = title
        self.startTime = startTime
        self.endTime = endTime
        self.durationText = durationText
        self.tag = tag
        self.isExisting = isExisting
        self.isChecked = isChecked
        self.colorHex = colorHex
        self.tone = tone
        self.targetKind = targetKind
        self.targetUUID = targetUUID
    }
}

struct AgentGenUITimelineData: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let title: String
    let statusBadge: String?
    let statusTone: AgentGenUITone
    let slots: [AgentGenUITimelineSlot]
    let applyPrompt: String?
    let applyLabel: String?

    init(
        id: String = UUID().uuidString,
        title: String,
        statusBadge: String? = nil,
        statusTone: AgentGenUITone = .green,
        slots: [AgentGenUITimelineSlot],
        applyPrompt: String? = nil,
        applyLabel: String? = nil
    ) {
        self.id = id
        self.title = title
        self.statusBadge = statusBadge
        self.statusTone = statusTone
        self.slots = slots
        self.applyPrompt = applyPrompt
        self.applyLabel = applyLabel
    }
}

// MARK: - Concept 3: Actionable Task Triage & Side-by-Side A/B Options

struct AgentGenUITaskRow: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let title: String
    let isChecked: Bool
    let badge: String?
    let badgeTone: AgentGenUITone
    let duration: String?
    let actionLabel: String?
    let actionPrompt: String?
    let colorHex: String?
    let tone: AgentGenUITone
    let targetUUID: String?

    init(
        id: String = UUID().uuidString,
        title: String,
        isChecked: Bool = false,
        badge: String? = nil,
        badgeTone: AgentGenUITone = .accent,
        duration: String? = nil,
        actionLabel: String? = nil,
        actionPrompt: String? = nil,
        colorHex: String? = nil,
        tone: AgentGenUITone = .accent,
        targetUUID: String? = nil
    ) {
        self.id = id
        self.title = title
        self.isChecked = isChecked
        self.badge = badge
        self.badgeTone = badgeTone
        self.duration = duration
        self.actionLabel = actionLabel
        self.actionPrompt = actionPrompt
        self.colorHex = colorHex
        self.tone = tone
        self.targetUUID = targetUUID
    }
}

struct AgentGenUITasksData: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let title: String
    let hintBadge: String?
    let items: [AgentGenUITaskRow]

    init(
        id: String = UUID().uuidString,
        title: String,
        hintBadge: String? = nil,
        items: [AgentGenUITaskRow]
    ) {
        self.id = id
        self.title = title
        self.hintBadge = hintBadge
        self.items = items
    }
}

struct AgentGenUIOptionBullet: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let icon: String?
    let text: String

    init(id: String = UUID().uuidString, icon: String? = nil, text: String) {
        self.id = id
        self.icon = icon
        self.text = text
    }
}

struct AgentGenUIOptionCard: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let title: String
    let badge: String?
    let badgeTone: AgentGenUITone
    let isRecommended: Bool
    let bullets: [AgentGenUIOptionBullet]
    let buttonTitle: String
    let replyPrompt: String

    init(
        id: String = UUID().uuidString,
        title: String,
        badge: String? = nil,
        badgeTone: AgentGenUITone = .green,
        isRecommended: Bool = false,
        bullets: [AgentGenUIOptionBullet],
        buttonTitle: String,
        replyPrompt: String
    ) {
        self.id = id
        self.title = title
        self.badge = badge
        self.badgeTone = badgeTone
        self.isRecommended = isRecommended
        self.bullets = bullets
        self.buttonTitle = buttonTitle
        self.replyPrompt = replyPrompt
    }
}

struct AgentGenUIOptionsData: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let title: String?
    let options: [AgentGenUIOptionCard]

    init(id: String = UUID().uuidString, title: String? = nil, options: [AgentGenUIOptionCard]) {
        self.id = id
        self.title = title
        self.options = options
    }
}

// MARK: - Concept 3C: Material Revision & Change Diff Card

enum AgentGenUIDiffStatus: String, Codable, Equatable, Sendable {
    case changed
    case kept
    case pending

    init(flexible raw: String?) {
        switch (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "kept", "unchanged", "same", "valid", "仍有效", "未变", "沿用":
            self = .kept
        case "pending", "tbd", "confirm", "unknown", "warning", "待确认", "存疑", "缺件":
            self = .pending
        default:
            self = .changed
        }
    }
}

struct AgentGenUIDiffItem: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let field: String
    let before: String?
    let after: String?
    let status: AgentGenUIDiffStatus
    let source: String?

    init(
        id: String = UUID().uuidString,
        field: String,
        before: String? = nil,
        after: String? = nil,
        status: AgentGenUIDiffStatus = .changed,
        source: String? = nil
    ) {
        self.id = id
        self.field = field
        self.before = before
        self.after = after
        self.status = status
        self.source = source
    }
}

struct AgentGenUIDiffData: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let title: String
    let sourceBadge: String?
    let items: [AgentGenUIDiffItem]

    init(
        id: String = UUID().uuidString,
        title: String,
        sourceBadge: String? = nil,
        items: [AgentGenUIDiffItem]
    ) {
        self.id = id
        self.title = title
        self.sourceBadge = sourceBadge
        self.items = items
    }
}

// MARK: - Supporting Callout & Quick Action Pills

struct AgentGenUICalloutData: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let title: String?
    let message: String
    let tone: AgentGenUITone

    init(id: String = UUID().uuidString, title: String? = nil, message: String, tone: AgentGenUITone = .accent) {
        self.id = id
        self.title = title
        self.message = message
        self.tone = tone
    }
}

struct AgentGenUIActionButton: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let title: String
    let prompt: String?
    let openAnalyticsPeriod: String?
    let tone: AgentGenUITone

    init(
        id: String = UUID().uuidString,
        title: String,
        prompt: String? = nil,
        openAnalyticsPeriod: String? = nil,
        tone: AgentGenUITone = .neutral
    ) {
        self.id = id
        self.title = title
        self.prompt = prompt
        self.openAnalyticsPeriod = openAnalyticsPeriod
        self.tone = tone
    }
}

struct AgentGenUIActionsData: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let items: [AgentGenUIActionButton]

    init(id: String = UUID().uuidString, items: [AgentGenUIActionButton]) {
        self.id = id
        self.items = items
    }
}

// MARK: - Concept 4: Interactive Note Preview & Direct Save Card

struct AgentGenUINoteTarget: Codable, Equatable, Identifiable, Hashable, Sendable {
    let kind: AgentMentionEntityKind
    let id: String
    let title: String
    let subtitle: String?
    let colorHex: String?
    let hasExistingNotes: Bool?

    var compositeID: String { "\(kind.rawValue):\(id)" }

    init(
        kind: AgentMentionEntityKind,
        id: String,
        title: String,
        subtitle: String? = nil,
        colorHex: String? = nil,
        hasExistingNotes: Bool? = nil
    ) {
        self.kind = kind
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.colorHex = colorHex
        self.hasExistingNotes = hasExistingNotes
    }
}

struct AgentGenUINotePreviewData: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let title: String
    let targetKind: AgentMentionEntityKind?
    let targetID: String?
    let targetTitle: String?
    let existingNotesPreview: String?
    let content: String
    let suggestedMode: AgentNoteWriteMode
    let candidates: [AgentGenUINoteTarget]

    init(
        id: String = UUID().uuidString,
        title: String,
        targetKind: AgentMentionEntityKind? = nil,
        targetID: String? = nil,
        targetTitle: String? = nil,
        existingNotesPreview: String? = nil,
        content: String,
        suggestedMode: AgentNoteWriteMode = .append,
        candidates: [AgentGenUINoteTarget] = []
    ) {
        self.id = id
        self.title = title
        self.targetKind = targetKind
        self.targetID = targetID
        self.targetTitle = targetTitle
        self.existingNotesPreview = existingNotesPreview
        self.content = content
        self.suggestedMode = suggestedMode
        self.candidates = candidates
    }
}

// MARK: - Lenient Parser for ```margin-ui JSON Blocks

enum AgentGenUIParser {
    static let supportedFenceLanguages: Set<String> = [
        "margin-ui", "margin_ui", "marginui", "genui"
    ]

    static func isGenUILanguage(_ language: String?) -> Bool {
        guard let language else { return false }
        return supportedFenceLanguages.contains(language.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    static func parseBlocks(from rawJSON: String) -> [AgentGenUIBlock] {
        let trimmed = rawJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8),
              let root = try? JSONDecoder().decode(JSONValue.self, from: data) else {
            return []
        }

        switch root {
        case .array(let arr):
            return arr.enumerated().compactMap { idx, val in parseSingle(val, index: idx) }
        case .object(let obj):
            if let widgets = obj["widgets"]?.arrayValue ?? obj["blocks"]?.arrayValue ?? obj["cards"]?.arrayValue {
                return widgets.enumerated().compactMap { idx, val in parseSingle(val, index: idx) }
            }
            if let single = parseSingle(root, index: 0) {
                return [single]
            }
            return []
        default:
            return []
        }
    }

    private static func parseSingle(_ value: JSONValue, index: Int) -> AgentGenUIBlock? {
        guard let obj = value.objectValue else { return nil }
        let kind = (obj["type"]?.stringValue ?? obj["kind"]?.stringValue ?? obj["widget"]?.stringValue ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        switch kind {
        case "metrics", "kpi", "kpis", "stats":
            return parseMetrics(obj, index: index)
        case "bars", "distribution", "breakdown", "chart":
            return parseBars(obj, index: index)
        case "timeline", "schedule", "day_plan", "plan":
            return parseTimeline(obj, index: index)
        case "tasks", "checklist", "triage", "todo", "todos":
            return parseTasks(obj, index: index)
        case "options", "compare", "choices", "plans":
            return parseOptions(obj, index: index)
        case "diff", "changes", "revisions", "changelog":
            return parseDiff(obj, index: index)
        case "callout", "alert", "notice", "banner":
            return parseCallout(obj, index: index)
        case "actions", "quick_actions", "buttons":
            return parseActions(obj, index: index)
        case "note_preview", "notes_preview", "note", "notes", "summary_note":
            return parseNotePreview(obj, index: index)
        default:
            return nil
        }
    }

    private static func parseMetrics(_ obj: [String: JSONValue], index: Int) -> AgentGenUIBlock? {
        let rawItems = obj["items"]?.arrayValue ?? obj["metrics"]?.arrayValue ?? []
        let items: [AgentGenUIMetricItem] = rawItems.enumerated().compactMap { i, val in
            guard let o = val.objectValue,
                  let label = nonEmpty(o["label"]?.stringValue ?? o["title"]?.stringValue),
                  let text = nonEmpty(stringOrNumber(o["value"])) else { return nil }
            let ringRaw = o["ringProgress"]?.doubleValue ?? o["progress"]?.doubleValue ?? o["ring"]?.doubleValue
            let normalizedRing: Double? = ringRaw.map { $0 > 1.0 ? min(1, $0 / 100.0) : max(0, $0) }
            let ringLabel = nonEmpty(o["ringLabel"]?.stringValue)
                ?? normalizedRing.map { "\(Int(($0 * 100).rounded()))%" }
            return AgentGenUIMetricItem(
                id: "m-\(index)-\(i)",
                label: label,
                value: text,
                subtitle: nonEmpty(o["subtitle"]?.stringValue ?? o["detail"]?.stringValue),
                badge: nonEmpty(o["badge"]?.stringValue ?? o["delta"]?.stringValue),
                badgeTone: AgentGenUITone(flexible: o["badgeTone"]?.stringValue ?? o["tone"]?.stringValue ?? "green"),
                ringProgress: normalizedRing,
                ringLabel: ringLabel,
                tone: AgentGenUITone(flexible: o["tone"]?.stringValue ?? "green")
            )
        }
        guard !items.isEmpty else { return nil }
        return .metrics(AgentGenUIMetricsData(id: "metrics-\(index)", items: Array(items.prefix(4))))
    }

    private static func parseBars(_ obj: [String: JSONValue], index: Int) -> AgentGenUIBlock? {
        let title = nonEmpty(obj["title"]?.stringValue) ?? Strings.AgentChat.genUIDistributionTitle
        let rawItems = obj["items"]?.arrayValue ?? obj["bars"]?.arrayValue ?? obj["categories"]?.arrayValue ?? []
        let items: [AgentGenUIBarItem] = rawItems.enumerated().compactMap { i, val in
            guard let o = val.objectValue,
                  let label = nonEmpty(o["label"]?.stringValue ?? o["name"]?.stringValue) else { return nil }
            let ratioRaw = o["ratio"]?.doubleValue ?? o["percent"]?.doubleValue ?? o["percentage"]?.doubleValue ?? 0
            let ratio = ratioRaw > 1.0 ? min(1.0, ratioRaw / 100.0) : max(0, ratioRaw)
            let valueText = nonEmpty(o["valueText"]?.stringValue ?? o["value"]?.stringValue)
                ?? "\(Int((ratio * 100).rounded()))%"
            return AgentGenUIBarItem(
                id: "b-\(index)-\(i)",
                label: label,
                valueText: valueText,
                ratio: ratio,
                colorHex: nonEmpty(o["colorHex"]?.stringValue ?? o["color"]?.stringValue),
                tone: AgentGenUITone(flexible: o["tone"]?.stringValue ?? o["color"]?.stringValue ?? defaultBarTone(i))
            )
        }
        let rawSpark = obj["sparkline"]?.arrayValue ?? obj["trend"]?.arrayValue ?? obj["days"]?.arrayValue ?? []
        let spark: [AgentGenUISparkBar] = rawSpark.enumerated().compactMap { i, val in
            guard let o = val.objectValue,
                  let label = nonEmpty(o["label"]?.stringValue ?? o["day"]?.stringValue) else { return nil }
            let primary = o["primary"]?.doubleValue ?? o["focus"]?.doubleValue ?? o["value"]?.doubleValue ?? 0
            let secondary = o["secondary"]?.doubleValue ?? o["planned"]?.doubleValue
            return AgentGenUISparkBar(
                id: "s-\(index)-\(i)",
                label: label,
                primaryValue: primary,
                secondaryValue: secondary,
                tooltip: nonEmpty(o["tooltip"]?.stringValue ?? o["detail"]?.stringValue)
            )
        }
        guard !items.isEmpty || !spark.isEmpty else { return nil }
        return .bars(AgentGenUIBarsData(
            id: "bars-\(index)",
            title: title,
            actionTitle: nonEmpty(obj["actionTitle"]?.stringValue),
            analyticsPeriod: nonEmpty(obj["analyticsPeriod"]?.stringValue ?? obj["period"]?.stringValue),
            items: Array(items.prefix(8)),
            sparkline: Array(spark.prefix(14))
        ))
    }

    private static func parseTimeline(_ obj: [String: JSONValue], index: Int) -> AgentGenUIBlock? {
        let title = nonEmpty(obj["title"]?.stringValue) ?? Strings.AgentChat.cardPlanPreview
        let rawSlots = obj["slots"]?.arrayValue ?? obj["items"]?.arrayValue ?? obj["blocks"]?.arrayValue ?? []
        let slots: [AgentGenUITimelineSlot] = rawSlots.enumerated().compactMap { i, val in
            guard let o = val.objectValue,
                  let name = nonEmpty(o["title"]?.stringValue ?? o["name"]?.stringValue) else { return nil }
            let start = nonEmpty(o["start"]?.stringValue ?? o["startTime"]?.stringValue) ?? ""
            let end = nonEmpty(o["end"]?.stringValue ?? o["endTime"]?.stringValue) ?? ""
            let existing = o["existing"]?.boolValue ?? o["isExisting"]?.boolValue ?? false
            let checked = o["checked"]?.boolValue ?? o["isChecked"]?.boolValue ?? !existing
            return AgentGenUITimelineSlot(
                id: "tl-\(index)-\(i)",
                title: name,
                startTime: start,
                endTime: end,
                durationText: nonEmpty(o["duration"]?.stringValue ?? o["durationText"]?.stringValue),
                tag: nonEmpty(o["tag"]?.stringValue ?? o["badge"]?.stringValue),
                isExisting: existing,
                isChecked: checked,
                colorHex: nonEmpty(o["colorHex"]?.stringValue),
                tone: AgentGenUITone(flexible: o["tone"]?.stringValue ?? o["color"]?.stringValue ?? (existing ? "neutral" : "purple")),
                targetKind: nonEmpty(o["targetKind"]?.stringValue),
                targetUUID: nonEmpty(o["targetUUID"]?.stringValue ?? o["id"]?.stringValue)
            )
        }
        guard !slots.isEmpty else { return nil }
        return .timeline(AgentGenUITimelineData(
            id: "timeline-\(index)",
            title: title,
            statusBadge: nonEmpty(obj["status"]?.stringValue ?? obj["statusBadge"]?.stringValue),
            statusTone: AgentGenUITone(flexible: obj["statusTone"]?.stringValue ?? "green"),
            slots: Array(slots.prefix(12)),
            applyPrompt: nonEmpty(obj["applyPrompt"]?.stringValue),
            applyLabel: nonEmpty(obj["applyLabel"]?.stringValue)
        ))
    }

    private static func parseTasks(_ obj: [String: JSONValue], index: Int) -> AgentGenUIBlock? {
        let title = nonEmpty(obj["title"]?.stringValue) ?? Strings.AgentChat.genUITasksTitle
        let rawItems = obj["items"]?.arrayValue ?? obj["tasks"]?.arrayValue ?? []
        let items: [AgentGenUITaskRow] = rawItems.enumerated().compactMap { i, val in
            guard let o = val.objectValue,
                  let name = nonEmpty(o["title"]?.stringValue ?? o["text"]?.stringValue) else { return nil }
            let badge = nonEmpty(o["badge"]?.stringValue ?? o["owner"]?.stringValue ?? o["status"]?.stringValue)
            let badgeTone = AgentGenUITone(flexible: o["badgeTone"]?.stringValue ?? inferOwnerTone(badge))
            return AgentGenUITaskRow(
                id: "tk-\(index)-\(i)",
                title: name,
                isChecked: o["checked"]?.boolValue ?? o["isChecked"]?.boolValue ?? o["completed"]?.boolValue ?? false,
                badge: badge,
                badgeTone: badgeTone,
                duration: nonEmpty(o["duration"]?.stringValue ?? o["estimate"]?.stringValue),
                actionLabel: nonEmpty(o["actionLabel"]?.stringValue ?? o["action"]?.stringValue),
                actionPrompt: nonEmpty(o["actionPrompt"]?.stringValue ?? o["prompt"]?.stringValue),
                colorHex: nonEmpty(o["colorHex"]?.stringValue),
                tone: AgentGenUITone(flexible: o["tone"]?.stringValue ?? o["color"]?.stringValue ?? defaultBarTone(i)),
                targetUUID: nonEmpty(o["taskId"]?.stringValue ?? o["targetUUID"]?.stringValue ?? o["id"]?.stringValue)
            )
        }
        guard !items.isEmpty else { return nil }
        return .tasks(AgentGenUITasksData(
            id: "tasks-\(index)",
            title: title,
            hintBadge: nonEmpty(obj["hint"]?.stringValue ?? obj["hintBadge"]?.stringValue),
            items: Array(items.prefix(12))
        ))
    }

    private static func parseOptions(_ obj: [String: JSONValue], index: Int) -> AgentGenUIBlock? {
        let rawOpts = obj["options"]?.arrayValue ?? obj["items"]?.arrayValue ?? obj["choices"]?.arrayValue ?? []
        let options: [AgentGenUIOptionCard] = rawOpts.enumerated().compactMap { i, val in
            guard let o = val.objectValue,
                  let title = nonEmpty(o["title"]?.stringValue ?? o["name"]?.stringValue) else { return nil }
            let rawBullets = o["bullets"]?.arrayValue ?? o["points"]?.arrayValue ?? o["items"]?.arrayValue ?? []
            let bullets: [AgentGenUIOptionBullet] = rawBullets.enumerated().compactMap { j, b in
                if let s = nonEmpty(b.stringValue) {
                    return AgentGenUIOptionBullet(id: "ob-\(index)-\(i)-\(j)", icon: nil, text: s)
                }
                if let bo = b.objectValue, let s = nonEmpty(bo["text"]?.stringValue ?? bo["label"]?.stringValue) {
                    return AgentGenUIOptionBullet(
                        id: "ob-\(index)-\(i)-\(j)",
                        icon: nonEmpty(bo["icon"]?.stringValue),
                        text: s
                    )
                }
                return nil
            }
            let recommended = o["recommended"]?.boolValue ?? o["isRecommended"]?.boolValue ?? false
            let badge = nonEmpty(o["badge"]?.stringValue)
            let badgeTone = AgentGenUITone(flexible: o["badgeTone"]?.stringValue ?? (recommended ? "green" : "amber"))
            let buttonTitle = nonEmpty(o["buttonTitle"]?.stringValue ?? o["cta"]?.stringValue)
                ?? Strings.AgentChat.genUIChooseOption(title)
            let replyPrompt = nonEmpty(o["prompt"]?.stringValue ?? o["replyPrompt"]?.stringValue)
                ?? Strings.AgentChat.genUISelectOptionPrompt(title)
            return AgentGenUIOptionCard(
                id: "opt-\(index)-\(i)",
                title: title,
                badge: badge,
                badgeTone: badgeTone,
                isRecommended: recommended,
                bullets: Array(bullets.prefix(5)),
                buttonTitle: buttonTitle,
                replyPrompt: replyPrompt
            )
        }
        guard !options.isEmpty else { return nil }
        return .options(AgentGenUIOptionsData(
            id: "options-\(index)",
            title: nonEmpty(obj["title"]?.stringValue),
            options: Array(options.prefix(3))
        ))
    }

    private static func parseDiff(_ obj: [String: JSONValue], index: Int) -> AgentGenUIBlock? {
        let title = nonEmpty(obj["title"]?.stringValue) ?? Strings.AgentChat.genUIDiffTitle
        let rawItems = obj["items"]?.arrayValue ?? obj["changes"]?.arrayValue ?? obj["rows"]?.arrayValue ?? []
        let items: [AgentGenUIDiffItem] = rawItems.enumerated().compactMap { i, val in
            guard let o = val.objectValue,
                  let field = nonEmpty(o["field"]?.stringValue ?? o["label"]?.stringValue ?? o["item"]?.stringValue) else {
                return nil
            }
            let before = nonEmpty(o["before"]?.stringValue ?? o["old"]?.stringValue ?? o["from"]?.stringValue)
            let after = nonEmpty(o["after"]?.stringValue ?? o["new"]?.stringValue ?? o["to"]?.stringValue ?? o["value"]?.stringValue)
            guard before != nil || after != nil else { return nil }
            return AgentGenUIDiffItem(
                id: "df-\(index)-\(i)",
                field: field,
                before: before,
                after: after,
                status: AgentGenUIDiffStatus(flexible: o["status"]?.stringValue ?? o["state"]?.stringValue),
                source: nonEmpty(o["source"]?.stringValue ?? o["citation"]?.stringValue ?? o["note"]?.stringValue)
            )
        }
        guard !items.isEmpty else { return nil }
        return .diff(AgentGenUIDiffData(
            id: "diff-\(index)",
            title: title,
            sourceBadge: nonEmpty(obj["source"]?.stringValue ?? obj["sourceBadge"]?.stringValue ?? obj["subtitle"]?.stringValue),
            items: Array(items.prefix(12))
        ))
    }

    private static func parseCallout(_ obj: [String: JSONValue], index: Int) -> AgentGenUIBlock? {
        guard let message = nonEmpty(obj["message"]?.stringValue ?? obj["text"]?.stringValue ?? obj["body"]?.stringValue) else {
            return nil
        }
        return .callout(AgentGenUICalloutData(
            id: "callout-\(index)",
            title: nonEmpty(obj["title"]?.stringValue),
            message: message,
            tone: AgentGenUITone(flexible: obj["tone"]?.stringValue ?? obj["level"]?.stringValue ?? "accent")
        ))
    }

    private static func parseActions(_ obj: [String: JSONValue], index: Int) -> AgentGenUIBlock? {
        let rawItems = obj["items"]?.arrayValue ?? obj["actions"]?.arrayValue ?? obj["buttons"]?.arrayValue ?? []
        let items: [AgentGenUIActionButton] = rawItems.enumerated().compactMap { i, val in
            if let text = nonEmpty(val.stringValue) {
                return AgentGenUIActionButton(id: "act-\(index)-\(i)", title: text, prompt: text)
            }
            guard let o = val.objectValue,
                  let title = nonEmpty(o["title"]?.stringValue ?? o["label"]?.stringValue) else { return nil }
            let period = nonEmpty(o["openAnalyticsPeriod"]?.stringValue ?? o["analyticsPeriod"]?.stringValue)
            let prompt = nonEmpty(o["prompt"]?.stringValue) ?? (period == nil ? title : nil)
            return AgentGenUIActionButton(
                id: "act-\(index)-\(i)",
                title: title,
                prompt: prompt,
                openAnalyticsPeriod: period,
                tone: AgentGenUITone(flexible: o["tone"]?.stringValue ?? "neutral")
            )
        }
        guard !items.isEmpty else { return nil }
        return .actions(AgentGenUIActionsData(id: "actions-\(index)", items: Array(items.prefix(5))))
    }

    private static func parseNotePreview(_ obj: [String: JSONValue], index: Int) -> AgentGenUIBlock? {
        let content: String? = {
            if let direct = nonEmpty(
                obj["content"]?.stringValue
                    ?? obj["notes"]?.stringValue
                    ?? obj["markdown"]?.stringValue
                    ?? obj["body"]?.stringValue
                    ?? obj["text"]?.stringValue
            ) {
                return direct
            }
            if let qaList = obj["qa"]?.arrayValue ?? obj["pairs"]?.arrayValue ?? obj["items"]?.arrayValue {
                let formatted = qaList.compactMap { entry -> String? in
                    guard let o = entry.objectValue,
                          let q = nonEmpty(o["q"]?.stringValue ?? o["question"]?.stringValue),
                          let a = nonEmpty(o["a"]?.stringValue ?? o["answer"]?.stringValue) else { return nil }
                    return "Q: \(q)\nA: \(a)"
                }
                if !formatted.isEmpty {
                    return formatted.joined(separator: "\n\n")
                }
            }
            return nil
        }()
        guard let content else { return nil }

        let title = nonEmpty(obj["title"]?.stringValue) ?? Strings.AgentChat.notePreviewTitle
        let rawKind = (obj["targetKind"]?.stringValue ?? obj["entityKind"]?.stringValue ?? obj["targetType"]?.stringValue)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let explicitTaskID = nonEmpty(obj["taskId"]?.stringValue ?? obj["taskID"]?.stringValue)
        let explicitEventID = nonEmpty(obj["eventId"]?.stringValue ?? obj["eventID"]?.stringValue)
        let rawTargetID = nonEmpty(obj["targetId"]?.stringValue ?? obj["targetID"]?.stringValue)
            ?? explicitTaskID
            ?? explicitEventID
        let targetID = rawTargetID.flatMap { UUID(uuidString: $0)?.uuidString }

        let targetKind: AgentMentionEntityKind? = {
            if rawKind == "event" || rawKind == "calendar_event" { return .event }
            if rawKind == "task" || rawKind == "block" || rawKind == "timeblock" { return .task }
            if explicitEventID != nil { return .event }
            if explicitTaskID != nil || targetID != nil { return .task }
            return nil
        }()

        let targetTitle = nonEmpty(
            obj["targetTitle"]?.stringValue
                ?? obj["targetName"]?.stringValue
                ?? obj["target"]?.stringValue
        )
        let existingPreview = nonEmpty(
            obj["existingNotes"]?.stringValue
                ?? obj["existingNotesPreview"]?.stringValue
                ?? obj["existing"]?.stringValue
        )
        let mode = AgentNoteWriteMode(flexible: obj["mode"]?.stringValue ?? obj["writeMode"]?.stringValue)

        let rawCandidates = obj["candidates"]?.arrayValue ?? obj["targets"]?.arrayValue ?? []
        var candidates: [AgentGenUINoteTarget] = []
        var seen = Set<String>()
        for val in rawCandidates {
            guard let o = val.objectValue,
                  let rawID = nonEmpty(o["id"]?.stringValue ?? o["targetId"]?.stringValue ?? o["taskId"]?.stringValue ?? o["eventId"]?.stringValue),
                  let uuid = UUID(uuidString: rawID),
                  let cTitle = nonEmpty(o["title"]?.stringValue ?? o["name"]?.stringValue) else { continue }
            let cKindRaw = (o["kind"]?.stringValue ?? o["type"]?.stringValue ?? "").lowercased()
            let cKind: AgentMentionEntityKind = (cKindRaw == "event" || o["eventId"] != nil) ? .event : .task
            let key = "\(cKind.rawValue):\(uuid.uuidString)"
            guard seen.insert(key).inserted else { continue }
            candidates.append(AgentGenUINoteTarget(
                kind: cKind,
                id: uuid.uuidString,
                title: cTitle,
                subtitle: nonEmpty(o["subtitle"]?.stringValue),
                colorHex: nonEmpty(o["colorHex"]?.stringValue ?? o["color"]?.stringValue),
                hasExistingNotes: o["hasNotes"]?.boolValue ?? o["hasExistingNotes"]?.boolValue
            ))
        }

        return .notePreview(AgentGenUINotePreviewData(
            id: "note-preview-\(index)",
            title: title,
            targetKind: targetKind,
            targetID: targetID,
            targetTitle: targetTitle,
            existingNotesPreview: existingPreview,
            content: content,
            suggestedMode: mode,
            candidates: Array(candidates.prefix(8))
        ))
    }

    private static func nonEmpty(_ s: String?) -> String? {
        guard let trimmed = s?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    private static func stringOrNumber(_ value: JSONValue?) -> String? {
        guard let value else { return nil }
        if let s = value.stringValue { return s }
        if let i = value.intValue { return "\(i)" }
        if let d = value.doubleValue {
            if abs(d.rounded() - d) < 0.01 { return "\(Int(d.rounded()))" }
            return String(format: "%.1f", d)
        }
        return nil
    }

    private static func defaultBarTone(_ idx: Int) -> String {
        switch idx % 4 {
        case 0: return "purple"
        case 1: return "accent"
        case 2: return "teal"
        default: return "green"
        }
    }

    private static func inferOwnerTone(_ badge: String?) -> String {
        guard let lower = badge?.lowercased() else { return "accent" }
        if lower.contains("agent") || lower.contains("已整理") || lower.contains("done") || lower.contains("自动") {
            return "green"
        }
        if lower.contains("等") || lower.contains("wait") || lower.contains("对方") || lower.contains("pend") {
            return "amber"
        }
        return "accent"
    }
}

// MARK: - Real-Data Bento Builder (Intercepts Margin analytics.summary / analytics.report)

enum MarginGenUIBentoBuilder {
    /// Returns true when an analytics payload represents a completely empty period
    /// (typically when AI queries a future date's `analytics.report` solely for `freeSlots`).
    static func isAllZeroFutureProbe(data: JSONValue, now: Date = Date()) -> Bool {
        guard let obj = data.objectValue else { return true }
        let effective = obj["effectiveSeconds"]?.doubleValue ?? 0
        let actual = obj["actualFocusSeconds"]?.doubleValue ?? 0
        let planned = obj["plannedSeconds"]?.doubleValue ?? 0
        let plannedCount = obj["plannedTaskCount"]?.intValue ?? 0
        guard effective <= 0, actual <= 0, planned <= 0, plannedCount == 0 else { return false }

        if let startRaw = obj["range"]?.objectValue?["start"]?.stringValue,
           let startDate = parseFlexibleISO(startRaw),
           startDate > now {
            return true
        }
        // A single-day empty query during scheduling is usually an internal free-slot probe.
        if obj["period"]?.stringValue == "day" {
            return true
        }
        return false
    }

    static func buildAnalyticsBlocks(
        data: JSONValue,
        trendData: JSONValue? = nil,
        locale: Locale = .current
    ) -> [AgentGenUIBlock]? {
        guard let obj = data.objectValue else { return nil }
        let period = obj["period"]?.stringValue ?? "week"
        let effectiveSeconds = obj["effectiveSeconds"]?.doubleValue ?? 0
        let actualFocusSeconds = obj["actualFocusSeconds"]?.doubleValue ?? effectiveSeconds
        let plannedSeconds = obj["plannedSeconds"]?.doubleValue ?? 0
        let plannedTaskCount = obj["plannedTaskCount"]?.intValue ?? 0
        let ratio = obj["completionRatio"]?.doubleValue
            ?? (plannedSeconds > 0 ? min(1, effectiveSeconds / plannedSeconds) : 0)

        let displayFocus = actualFocusSeconds > 0 ? actualFocusSeconds : effectiveSeconds
        let percent = Int((max(0, min(1, ratio)) * 100).rounded())

        let metrics = AgentGenUIMetricsData(
            id: "margin-analytics-metrics-\(period)",
            items: [
                AgentGenUIMetricItem(
                    id: "kpi-focus",
                    label: Strings.AgentChat.genUIMetricFocus,
                    value: formatDuration(displayFocus),
                    subtitle: nil,
                    badge: nil,
                    ringProgress: plannedSeconds > 0 ? min(1, displayFocus / plannedSeconds) : (displayFocus > 0 ? 1 : 0),
                    ringLabel: "\(percent)%",
                    tone: .green
                ),
                AgentGenUIMetricItem(
                    id: "kpi-planned",
                    label: Strings.AgentChat.genUIMetricPlanned,
                    value: formatDuration(plannedSeconds),
                    subtitle: plannedTaskCount > 0 ? Strings.AgentChat.genUIPlannedBlocksCount(plannedTaskCount) : nil,
                    tone: .accent
                ),
                AgentGenUIMetricItem(
                    id: "kpi-rate",
                    label: Strings.AgentChat.genUIMetricCompletion,
                    value: "\(percent)%",
                    subtitle: nil,
                    badge: periodLabel(period),
                    badgeTone: percent >= 70 ? .green : (percent >= 40 ? .accent : .amber),
                    tone: percent >= 70 ? .green : .accent
                )
            ]
        )

        var blocks: [AgentGenUIBlock] = [.metrics(metrics)]

        // Build distribution bars from real list totals (preferring actual focus, falling back to effective/planned).
        let distArray: [JSONValue] = {
            if let d = obj["distribution"]?.arrayValue, !d.isEmpty { return d }
            if let d = obj["actualFocusDistribution"]?.arrayValue, !d.isEmpty { return d }
            if let d = obj["plannedDistribution"]?.arrayValue, !d.isEmpty { return d }
            return []
        }()

        let barItems: [AgentGenUIBarItem] = distArray.enumerated().compactMap { idx, entry in
            guard let o = entry.objectValue,
                  let name = o["name"]?.stringValue,
                  let seconds = o["seconds"]?.doubleValue,
                  seconds > 0 else { return nil }
            let r = o["ratio"]?.doubleValue ?? 0
            let pct = Int((max(0, min(1, r)) * 100).rounded())
            return AgentGenUIBarItem(
                id: "dist-\(idx)-\(name)",
                label: name,
                valueText: "\(formatDuration(seconds)) (\(pct)%)",
                ratio: r,
                colorHex: o["colorHex"]?.stringValue,
                tone: .accent
            )
        }

        let rawTrend = (trendData?.objectValue?["trend"]?.arrayValue
            ?? obj["trend"]?.arrayValue
            ?? trendData?.objectValue?["actualFocusTrend"]?.arrayValue
            ?? obj["actualFocusTrend"]?.arrayValue) ?? []
        let anyPlanned = rawTrend.contains { ($0.objectValue?["plannedSeconds"]?.doubleValue ?? 0) > 0 }
        let sparkBars: [AgentGenUISparkBar] = rawTrend.enumerated().compactMap { idx, entry in
            guard let o = entry.objectValue,
                  let rawLabel = o["label"]?.stringValue else { return nil }
            let label = localizedTrendLabel(rawLabel, dateString: o["date"]?.stringValue, period: period, locale: locale)
            let eff = o["effectiveSeconds"]?.doubleValue ?? 0
            let plan = o["plannedSeconds"]?.doubleValue ?? 0
            let tip = "\(label) · \(Strings.AgentChat.genUILegendFocus) \(formatDuration(eff)) / \(Strings.AgentChat.genUILegendPlanned) \(formatDuration(plan))"
            return AgentGenUISparkBar(
                id: "spark-\(idx)-\(label)",
                label: label,
                primaryValue: eff,
                secondaryValue: anyPlanned ? plan : nil,
                tooltip: tip
            )
        }
        let hasAnySparkData = sparkBars.contains { $0.primaryValue > 0 || ($0.secondaryValue ?? 0) > 0 }

        if !barItems.isEmpty || hasAnySparkData {
            blocks.append(.bars(AgentGenUIBarsData(
                id: "margin-analytics-bars-\(period)",
                title: Strings.AgentChat.genUIDistributionTitle,
                actionTitle: Strings.AgentChat.genUIOpenAnalytics,
                analyticsPeriod: period,
                items: Array(barItems.prefix(6)),
                sparkline: hasAnySparkData ? Array(sparkBars.prefix(12)) : []
            )))
        } else {
            blocks.append(.callout(AgentGenUICalloutData(
                id: "margin-analytics-empty-\(period)",
                title: Strings.AgentChat.genUIEmptyAnalyticsTitle,
                message: Strings.AgentChat.genUIEmptyAnalyticsSubtitle,
                tone: .neutral
            )))
        }

        return blocks
    }

    static func localizedTrendLabel(_ rawLabel: String, dateString: String?, period: String, locale: Locale = .current) -> String {
        if period == "week" {
            let isChinese = locale.language.languageCode?.identifier.hasPrefix("zh") == true
                || (locale == .current && Locale.preferredLanguages.first?.lowercased().hasPrefix("zh") == true)
            if isChinese {
                switch rawLabel.trimmingCharacters(in: .whitespaces).lowercased() {
                case "mon": return "周一"
                case "tue": return "周二"
                case "wed": return "周三"
                case "thu": return "周四"
                case "fri": return "周五"
                case "sat": return "周六"
                case "sun": return "周日"
                default: break
                }
            }
            if let dateString, let date = parseFlexibleISO(dateString) {
                let f = DateFormatter()
                f.locale = locale
                f.setLocalizedDateFormatFromTemplate("EEE")
                return f.string(from: date)
            }
        }
        return rawLabel
    }

    private static func parseFlexibleISO(_ raw: String) -> Date? {
        let frac = ISO8601DateFormatter()
        frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = frac.date(from: raw) { return d }
        return ISO8601DateFormatter().date(from: raw)
    }

    static func formatDuration(_ seconds: Double) -> String {
        let clamped = max(0, seconds)
        let mins = Int((clamped / 60.0).rounded())
        if mins == 0 { return "0m" }
        if mins < 60 { return "\(mins)m" }
        let hours = clamped / 3600.0
        if abs(hours.rounded() - hours) < 0.05 {
            return "\(Int(hours.rounded()))h"
        }
        return String(format: "%.1fh", hours)
    }

    private static func periodLabel(_ period: String) -> String {
        switch period {
        case "day": return Strings.Workspace.View.day
        case "month": return Strings.Workspace.View.month
        default: return Strings.Workspace.View.week
        }
    }
}
