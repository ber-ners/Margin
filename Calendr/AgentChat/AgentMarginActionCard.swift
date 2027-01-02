//
//  AgentMarginActionCard.swift
//  Calendr
//
//  Native Margin schedule preview & write-result cards rendered inline in the
//  built-in AI chat stream. Intercepts MarginToolBridge RPC calls so users can
//  apply previewed plans in one click, undo any AI write by operationId, and
//  click items to reveal them directly in Margin's Calendar or Sidebar.
//  Public macOS APIs only.
//

import Foundation
import SwiftUI

enum MarginActionCardKind: String, Codable, Equatable, Sendable {
    case planPreview
    case writeResult
}

enum MarginActionCardState: String, Codable, Equatable, Sendable {
    case pending
    case applied
    case dismissed
    case undone
}

struct MarginActionEntry: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let badge: String
    let title: String
    let timeRangeText: String?
    let targetKind: String? // "block", "event", "task"
    let targetUUID: String?
    let targetDate: Date?
    let endDate: Date?
    let durationText: String?
    let colorHex: String?
    let opIndex: Int?
    let opIndices: [Int]?
    let isExisting: Bool

    var effectiveOpIndices: [Int] {
        if let opIndices, !opIndices.isEmpty { return opIndices }
        if let opIndex { return [opIndex] }
        return []
    }

    init(
        id: String = UUID().uuidString,
        badge: String,
        title: String,
        timeRangeText: String? = nil,
        targetKind: String? = nil,
        targetUUID: String? = nil,
        targetDate: Date? = nil,
        endDate: Date? = nil,
        durationText: String? = nil,
        colorHex: String? = nil,
        opIndex: Int? = nil,
        opIndices: [Int]? = nil,
        isExisting: Bool = false
    ) {
        self.id = id
        self.badge = badge
        self.title = title
        self.timeRangeText = timeRangeText
        self.targetKind = targetKind
        self.targetUUID = targetUUID
        self.targetDate = targetDate
        self.endDate = endDate
        self.durationText = durationText
        self.colorHex = colorHex
        self.opIndex = opIndex
        self.opIndices = opIndices
        self.isExisting = isExisting
    }

    private enum CodingKeys: String, CodingKey {
        case id, badge, title, timeRangeText, targetKind, targetUUID, targetDate, endDate, durationText, colorHex, opIndex, opIndices, isExisting
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        badge = try c.decode(String.self, forKey: .badge)
        title = try c.decode(String.self, forKey: .title)
        timeRangeText = try c.decodeIfPresent(String.self, forKey: .timeRangeText)
        targetKind = try c.decodeIfPresent(String.self, forKey: .targetKind)
        targetUUID = try c.decodeIfPresent(String.self, forKey: .targetUUID)
        targetDate = try c.decodeIfPresent(Date.self, forKey: .targetDate)
        endDate = try c.decodeIfPresent(Date.self, forKey: .endDate)
        durationText = try c.decodeIfPresent(String.self, forKey: .durationText)
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex)
        opIndex = try c.decodeIfPresent(Int.self, forKey: .opIndex)
        opIndices = try c.decodeIfPresent([Int].self, forKey: .opIndices)
        isExisting = try c.decodeIfPresent(Bool.self, forKey: .isExisting) ?? false
    }
}

/// Live workspace lookup snapshot used to hydrate plan preview / write entries
/// with real task/event titles and list colors instead of raw RPC op names.
struct MarginPlanContext: Sendable {
    var taskTitlesByID: [String: String] = [:]
    var taskColorHexByID: [String: String] = [:]
    var blockTaskTitleByID: [String: String] = [:]
    var blockColorHexByID: [String: String] = [:]
    var eventTitleByID: [String: String] = [:]
    var eventColorHexByID: [String: String] = [:]
    var listColorHexByID: [String: String] = [:]

    static let empty = MarginPlanContext()
}

struct MarginActionCardData: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let kind: MarginActionCardKind
    var state: MarginActionCardState
    let title: String
    let method: String
    var entries: [MarginActionEntry]
    var existingEntries: [MarginActionEntry]
    let conflictSummaries: [String]
    var operationID: String?
    let rawPlanParamsJSON: String?

    init(
        id: String = UUID().uuidString,
        kind: MarginActionCardKind,
        state: MarginActionCardState,
        title: String,
        method: String,
        entries: [MarginActionEntry],
        existingEntries: [MarginActionEntry] = [],
        conflictSummaries: [String] = [],
        operationID: String? = nil,
        rawPlanParamsJSON: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.state = state
        self.title = title
        self.method = method
        self.entries = entries
        self.existingEntries = existingEntries
        self.conflictSummaries = conflictSummaries
        self.operationID = operationID
        self.rawPlanParamsJSON = rawPlanParamsJSON
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, state, title, method, entries, existingEntries, conflictSummaries, operationID, rawPlanParamsJSON
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = try c.decode(MarginActionCardKind.self, forKey: .kind)
        state = try c.decode(MarginActionCardState.self, forKey: .state)
        title = try c.decode(String.self, forKey: .title)
        method = try c.decode(String.self, forKey: .method)
        entries = try c.decodeIfPresent([MarginActionEntry].self, forKey: .entries) ?? []
        existingEntries = try c.decodeIfPresent([MarginActionEntry].self, forKey: .existingEntries) ?? []
        conflictSummaries = try c.decodeIfPresent([String].self, forKey: .conflictSummaries) ?? []
        operationID = try c.decodeIfPresent(String.self, forKey: .operationID)
        rawPlanParamsJSON = try c.decodeIfPresent(String.self, forKey: .rawPlanParamsJSON)
    }
}

// MARK: - RPC Result → Native Action Card Builder

enum MarginActionCardBuilder {
    private static let writeMethods: Set<String> = [
        "plan.apply",
        "lists.create", "lists.update", "lists.delete",
        "blocks.create", "blocks.move", "blocks.setCompleted", "blocks.delete",
        "events.create", "events.update", "events.delete",
        "tasks.create", "tasks.update", "tasks.setCompleted", "tasks.delete",
        "captures.add", "captures.update", "captures.convert", "captures.archive", "captures.restore", "captures.delete"
    ]

    static func build(
        method: String,
        params: [String: JSONValue]?,
        result: AgentDispatchResult,
        context: MarginPlanContext = .empty
    ) -> MarginActionCardData? {
        let args = params ?? [:]
        if args["dryRun"] == .bool(true) && method != "plan.preview" {
            return nil
        }

        let conflicts = result.conflicts.map { c in
            "\(c.title) (\(formatTimeRange(start: c.startDate, end: c.endDate)))"
        }

        if method == "plan.preview" {
            let ops = args["operations"]?.arrayValue ?? []
            let entries = entriesFromPlanOps(
                ops,
                resolvedRefs: result.response.data["resolvedRefs"]?.objectValue,
                context: context
            )
            guard !entries.isEmpty else { return nil }
            let rawJSON: String? = {
                guard let data = try? JSONEncoder().encode(JSONValue.object(args)) else { return nil }
                return String(decoding: data, as: UTF8.self)
            }()
            let summaryTitle = args["summary"]?.stringValue ?? Strings.AgentChat.cardPlanPreview
            return MarginActionCardData(
                kind: .planPreview,
                state: .pending,
                title: summaryTitle,
                method: method,
                entries: entries,
                conflictSummaries: conflicts,
                operationID: nil,
                rawPlanParamsJSON: rawJSON
            )
        }

        guard writeMethods.contains(method) else { return nil }
        let opID = result.response.operationId?.uuidString

        if method == "plan.apply" {
            let ops = args["operations"]?.arrayValue ?? []
            let refs = result.response.data["resolvedRefs"]?.objectValue
            let entries = entriesFromPlanOps(ops, resolvedRefs: refs, context: context)
            let summaryTitle = args["summary"]?.stringValue ?? Strings.AgentChat.cardPlanApplied
            return MarginActionCardData(
                kind: .writeResult,
                state: .applied,
                title: summaryTitle,
                method: method,
                entries: entries,
                conflictSummaries: conflicts,
                operationID: opID
            )
        }

        let data = result.response.data
        let entry = entryFromSingleWrite(method: method, args: args, data: data, context: context)
        return MarginActionCardData(
            kind: .writeResult,
            state: .applied,
            title: Strings.AgentChat.cardWriteApplied,
            method: method,
            entries: [entry],
            conflictSummaries: conflicts,
            operationID: opID
        )
    }

    private static func entriesFromPlanOps(
        _ ops: [JSONValue],
        resolvedRefs: [String: JSONValue]?,
        context: MarginPlanContext
    ) -> [MarginActionEntry] {
        // Pass 1: index createTask refs inside the same plan so paired createTimeBlock
        // ops inherit the real task title & color and merge into a single checkable row.
        var createdTaskByRef: [String: (index: Int, title: String, colorHex: String?)] = [:]
        for (idx, op) in ops.enumerated() {
            guard op["type"]?.stringValue == "createTask",
                  let ref = op["ref"]?.stringValue, !ref.isEmpty,
                  let title = op["title"]?.stringValue, !title.isEmpty else { continue }
            let listID = op["listId"]?.stringValue
            let colorHex = listID.flatMap { context.listColorHexByID[$0] }
            createdTaskByRef[ref] = (idx, title, colorHex)
        }

        var mergedTaskOpIndices = Set<Int>()
        for op in ops where op["type"]?.stringValue == "createTimeBlock" {
            if let taskRef = op["taskRef"]?.stringValue, let created = createdTaskByRef[taskRef] {
                mergedTaskOpIndices.insert(created.index)
            }
        }

        // Pass 2: build hydrated human-readable entries.
        var entries: [MarginActionEntry] = []
        for (idx, op) in ops.enumerated() {
            if mergedTaskOpIndices.contains(idx) { continue }
            entries.append(entryFromPlanOp(
                op,
                index: idx,
                resolvedRefs: resolvedRefs,
                createdTaskByRef: createdTaskByRef,
                context: context
            ))
        }
        return entries
    }

    private static func entryFromPlanOp(
        _ op: JSONValue,
        index: Int,
        resolvedRefs: [String: JSONValue]?,
        createdTaskByRef: [String: (index: Int, title: String, colorHex: String?)],
        context: MarginPlanContext
    ) -> MarginActionEntry {
        let type = op["type"]?.stringValue ?? "action"
        let start = parseDate(op["startDate"]?.stringValue ?? op["start"]?.stringValue)
        let end = parseDate(op["endDate"]?.stringValue ?? op["end"]?.stringValue)
        let rangeText = (start != nil && end != nil) ? formatTimeRange(start: start!, end: end!) : nil
        let durationText: String? = (start != nil && end != nil && end! > start!)
            ? MarginGenUIBentoBuilder.formatDuration(end!.timeIntervalSince(start!))
            : nil

        let ref = op["ref"]?.stringValue
        let taskRef = op["taskRef"]?.stringValue
        let opID = op["id"]?.stringValue
        let blockID = op["blockId"]?.stringValue ?? (type.contains("TimeBlock") ? opID : nil)
        let eventID = op["eventId"]?.stringValue ?? (type.contains("Event") ? opID : nil)
        let taskID = op["taskId"]?.stringValue ?? (type.contains("Task") ? opID : nil)

        var opIndices = [index]
        var colorHex: String?
        let title: String

        switch type {
        case "createTimeBlock":
            if let taskRef, let created = createdTaskByRef[taskRef] {
                title = op["title"]?.stringValue ?? created.title
                colorHex = created.colorHex
                opIndices = [created.index, index]
            } else if let taskID {
                title = op["title"]?.stringValue ?? context.taskTitlesByID[taskID] ?? Strings.AgentChat.genUITimeBlockFallback
                colorHex = context.taskColorHexByID[taskID]
            } else {
                title = op["title"]?.stringValue ?? Strings.AgentChat.genUITimeBlockFallback
            }

        case "moveTimeBlock", "updateTimeBlock", "deleteTimeBlock":
            if let blockID {
                title = op["title"]?.stringValue
                    ?? context.blockTaskTitleByID[blockID]
                    ?? taskID.flatMap { context.taskTitlesByID[$0] }
                    ?? Strings.AgentChat.genUITimeBlockFallback
                colorHex = context.blockColorHexByID[blockID] ?? taskID.flatMap { context.taskColorHexByID[$0] }
            } else {
                title = op["title"]?.stringValue ?? Strings.AgentChat.genUITimeBlockFallback
            }

        case "setTaskCompleted":
            let base = taskID.flatMap { context.taskTitlesByID[$0] } ?? op["title"]?.stringValue ?? Strings.AgentChat.genUITaskFallback
            let completed = op["isCompleted"]?.boolValue ?? true
            title = completed
                ? Strings.AgentChat.genUICompleteTask(base)
                : Strings.AgentChat.genUIReopenTask(base)
            colorHex = taskID.flatMap { context.taskColorHexByID[$0] }

        case "createTask", "updateTask":
            let listID = op["listId"]?.stringValue
            title = op["title"]?.stringValue
                ?? taskID.flatMap { context.taskTitlesByID[$0] }
                ?? Strings.AgentChat.genUITaskFallback
            colorHex = listID.flatMap { context.listColorHexByID[$0] } ?? taskID.flatMap { context.taskColorHexByID[$0] }

        case "createEvent", "updateEvent":
            let listID = op["listId"]?.stringValue
            title = op["title"]?.stringValue
                ?? eventID.flatMap { context.eventTitleByID[$0] }
                ?? Strings.AgentChat.genUIEventFallback
            colorHex = listID.flatMap { context.listColorHexByID[$0] } ?? eventID.flatMap { context.eventColorHexByID[$0] }

        default:
            title = op["title"]?.stringValue ?? op["summary"]?.stringValue ?? type
        }

        let resolvedUUID = ref.flatMap { resolvedRefs?[$0]?.stringValue }
            ?? blockID
            ?? eventID
            ?? taskID

        let (badge, targetKind): (String, String?) = {
            switch type {
            case "createTimeBlock", "moveTimeBlock", "updateTimeBlock":
                return ("Block", "block")
            case "createEvent", "updateEvent":
                return ("Event", "event")
            case "createTask", "updateTask", "setTaskCompleted":
                return ("Task", "task")
            default:
                return (type, nil)
            }
        }()

        return MarginActionEntry(
            id: "op-\(index)-\(resolvedUUID ?? title)",
            badge: badge,
            title: title,
            timeRangeText: rangeText,
            targetKind: targetKind,
            targetUUID: resolvedUUID,
            targetDate: start,
            endDate: end,
            durationText: durationText,
            colorHex: colorHex,
            opIndex: index,
            opIndices: opIndices,
            isExisting: false
        )
    }

    private static func entryFromSingleWrite(
        method: String,
        args: [String: JSONValue],
        data: JSONValue,
        context: MarginPlanContext
    ) -> MarginActionEntry {
        let record = data["block"]?.objectValue
            ?? data["event"]?.objectValue
            ?? data["task"]?.objectValue
            ?? data["capture"]?.objectValue
            ?? data.objectValue
            ?? [:]
        let targetUUID = record["id"]?.stringValue
            ?? args["id"]?.stringValue
            ?? args["blockId"]?.stringValue
            ?? args["eventId"]?.stringValue
            ?? args["taskId"]?.stringValue
        let taskID = record["taskId"]?.stringValue ?? args["taskId"]?.stringValue

        let rawTitle = record["title"]?.stringValue
            ?? record["text"]?.stringValue
            ?? args["title"]?.stringValue
            ?? args["text"]?.stringValue
            ?? taskID.flatMap { context.taskTitlesByID[$0] }
            ?? targetUUID.flatMap { context.blockTaskTitleByID[$0] ?? context.taskTitlesByID[$0] ?? context.eventTitleByID[$0] }

        let title: String = {
            if method == "tasks.setCompleted" {
                let base = rawTitle ?? Strings.AgentChat.genUITaskFallback
                let completed = args["isCompleted"]?.boolValue ?? record["isCompleted"]?.boolValue ?? true
                return completed ? Strings.AgentChat.genUICompleteTask(base) : Strings.AgentChat.genUIReopenTask(base)
            }
            return rawTitle ?? method
        }()

        let colorHex = taskID.flatMap { context.taskColorHexByID[$0] }
            ?? targetUUID.flatMap { context.blockColorHexByID[$0] ?? context.taskColorHexByID[$0] ?? context.eventColorHexByID[$0] }
            ?? args["listId"]?.stringValue.flatMap { context.listColorHexByID[$0] }

        let start = parseDate(record["startDate"]?.stringValue ?? args["startDate"]?.stringValue)
        let end = parseDate(record["endDate"]?.stringValue ?? args["endDate"]?.stringValue)
        let rangeText = (start != nil && end != nil) ? formatTimeRange(start: start!, end: end!) : nil
        let durationText: String? = (start != nil && end != nil && end! > start!)
            ? MarginGenUIBentoBuilder.formatDuration(end!.timeIntervalSince(start!))
            : nil

        let (badge, targetKind): (String, String?) = {
            if method.hasPrefix("blocks.") { return ("Block", "block") }
            if method.hasPrefix("events.") { return ("Event", "event") }
            if method.hasPrefix("tasks.") { return ("Task", "task") }
            return ("Capture", nil)
        }()

        return MarginActionEntry(
            badge: badge,
            title: title,
            timeRangeText: rangeText,
            targetKind: targetKind,
            targetUUID: targetUUID,
            targetDate: start,
            endDate: end,
            durationText: durationText,
            colorHex: colorHex
        )
    }

    private static func parseDate(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = isoFrac.date(from: raw) { return d }
        return ISO8601DateFormatter().date(from: raw)
    }

    static func formatTimeRange(start: Date, end: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return "\(f.string(from: start))–\(f.string(from: end))"
    }
}

// MARK: - SwiftUI Interactive Mini-Timeline & Action Card View (Concept 2)

struct MarginActionCardView: View {
    let card: MarginActionCardData
    let theme: AgentChatThemeState
    var isTurnBusy: Bool = false
    let onApplyPreview: (Set<Int>?) -> Void
    let onDismissPreview: () -> Void
    let onUndoOperation: () -> Void
    let onRevealEntry: (MarginActionEntry) -> Void

    @State private var uncheckedEntryIDs: Set<String> = []
    @State private var isApplyHovered = false
    @State private var isDismissHovered = false
    @State private var isUndoHovered = false

    private var hasTimedTimeline: Bool {
        card.entries.contains(where: { $0.targetDate != nil })
            || !card.existingEntries.isEmpty
    }

    private var selectableEntries: [MarginActionEntry] {
        card.entries.filter { !$0.effectiveOpIndices.isEmpty }
    }

    private var selectedOpIndices: Set<Int> {
        var out = Set<Int>()
        for entry in selectableEntries where !uncheckedEntryIDs.contains(entry.id) {
            out.formUnion(entry.effectiveOpIndices)
        }
        return out
    }

    private var selectedEntryCount: Int {
        guard card.kind == .planPreview, card.state == .pending, !selectableEntries.isEmpty else {
            return card.entries.count
        }
        return selectableEntries.filter { !uncheckedEntryIDs.contains($0.id) }.count
    }

    private struct DaySection: Identifiable {
        let id: String
        let header: String?
        let entries: [MarginActionEntry]
    }

    private var timelineSections: [DaySection] {
        let all = (card.existingEntries + card.entries).sorted { lhs, rhs in
            let lDate = lhs.targetDate ?? .distantFuture
            let rDate = rhs.targetDate ?? .distantFuture
            if lDate != rDate { return lDate < rDate }
            if lhs.isExisting != rhs.isExisting { return lhs.isExisting }
            return lhs.title < rhs.title
        }
        let capped = Array(all.prefix(14))
        let cal = Calendar.current
        let uniqueDays = Set(capped.compactMap { $0.targetDate.map { cal.startOfDay(for: $0) } })
        guard uniqueDays.count > 1 else {
            return [DaySection(id: "single", header: nil, entries: capped)]
        }

        var order: [String] = []
        var grouped: [String: (header: String?, entries: [MarginActionEntry])] = [:]
        for entry in capped {
            let key: String
            let label: String?
            if let date = entry.targetDate {
                let day = cal.startOfDay(for: date)
                key = "\(Int(day.timeIntervalSince1970))"
                label = Self.formatDayHeader(day)
            } else {
                key = "unscheduled"
                label = Strings.AgentChat.genUIUnscheduledSection
            }
            if grouped[key] == nil {
                order.append(key)
                grouped[key] = (label, [])
            }
            grouped[key]?.entries.append(entry)
        }
        return order.compactMap { key in
            guard let item = grouped[key] else { return nil }
            return DaySection(id: key, header: item.header, entries: item.entries)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                Image(systemName: headerIcon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(headerAccent)
                Text(card.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.primaryText)
                    .lineLimit(1)
                Spacer(minLength: 4)
                statusBadge
            }

            if hasTimedTimeline {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(timelineSections) { section in
                        VStack(alignment: .leading, spacing: 6) {
                            if let header = section.header {
                                Text(header)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(theme.subtleText)
                                    .padding(.leading, 4)
                            }
                            ForEach(Array(section.entries.enumerated()), id: \.element.id) { idx, entry in
                                timelineRow(entry, showConnectorBelow: idx < section.entries.count - 1)
                            }
                        }
                    }
                }
            } else if !card.entries.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(card.entries.prefix(8)) { entry in
                        entryRow(entry)
                    }
                }
            }

            if !card.conflictSummaries.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(theme.warningAccent)
                        Text(Strings.AgentChat.cardConflictsWarning(card.conflictSummaries.count))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(theme.warningAccent)
                    }
                    ForEach(Array(card.conflictSummaries.prefix(3).enumerated()), id: \.offset) { _, line in
                        Text("• \(line)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(theme.secondaryText)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(theme.warningFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(theme.warningBorder, lineWidth: 1)
                )
            }

            actionFooter
        }
        .padding(14)
        .background(theme.surfaceCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(borderColor, lineWidth: 1)
        )
    }

    private func timelineRow(_ entry: MarginActionEntry, showConnectorBelow: Bool) -> some View {
        let isPendingSelect = card.kind == .planPreview && card.state == .pending && !entry.isExisting && !entry.effectiveOpIndices.isEmpty
        let isChecked = !uncheckedEntryIDs.contains(entry.id)
        let canReveal = !entry.isExisting
            && card.state != .undone
            && (entry.targetKind != nil)
            && (entry.targetUUID != nil || entry.targetDate != nil)
        let accent = entryAccent(for: entry)
        let startLabel = entry.targetDate.map(Self.formatHHmm) ?? "—"
        let endLabel = entry.endDate.map(Self.formatHHmm)
        let minBlockHeight = Self.proportionalHeight(for: entry)

        return HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .trailing, spacing: 1) {
                Text(startLabel)
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(theme.secondaryText)
                if let endLabel {
                    Text(endLabel)
                        .font(.system(size: 9.5).monospacedDigit())
                        .foregroundStyle(theme.subtleText)
                }
            }
            .frame(width: 40, alignment: .trailing)

            // Subtle vertical timeline guide rail.
            VStack(spacing: 0) {
                Circle()
                    .fill(entry.isExisting ? theme.subtleText.opacity(0.6) : (isChecked ? accent : theme.subtleText.opacity(0.45)))
                    .frame(width: 6, height: 6)
                if showConnectorBelow {
                    Rectangle()
                        .fill(theme.hairline)
                        .frame(width: 1)
                        .frame(minHeight: max(12, minBlockHeight * 0.45))
                }
            }
            .frame(width: 8)

            HStack(spacing: 8) {
                if isPendingSelect {
                    Button {
                        if uncheckedEntryIDs.contains(entry.id) {
                            uncheckedEntryIDs.remove(entry.id)
                        } else {
                            uncheckedEntryIDs.insert(entry.id)
                        }
                    } label: {
                        Image(systemName: isChecked ? "checkmark.square.fill" : "square")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(isChecked ? accent : theme.subtleText)
                    }
                    .buttonStyle(.plain)
                }

                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(entry.isExisting ? theme.subtleText.opacity(0.7) : accent)
                    .frame(width: 3, height: max(16, minBlockHeight - 20))

                Button {
                    if canReveal { onRevealEntry(entry) }
                } label: {
                    Text(entry.title)
                        .font(.system(size: 12, weight: entry.isExisting ? .regular : .semibold))
                        .foregroundStyle(
                            (entry.isExisting || card.state == .undone || !isChecked)
                                ? theme.secondaryText
                                : theme.primaryText
                        )
                        .strikethrough(card.state == .undone || (!entry.isExisting && !isChecked), color: theme.subtleText)
                        .lineLimit(2)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .disabled(!canReveal)

                if entry.isExisting {
                    Text(Strings.AgentChat.genUIExistingSchedule)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(theme.subtleText)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2)
                        .background(theme.pillBackground, in: Capsule())
                        .fixedSize()
                } else {
                    if let dur = entry.durationText {
                        Text(dur)
                            .font(.system(size: 10, weight: .semibold).monospacedDigit())
                            .foregroundStyle(theme.secondaryText)
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 2)
                            .background(theme.pillBackground, in: Capsule())
                            .fixedSize()
                    }
                    if canReveal {
                        Button {
                            onRevealEntry(entry)
                        } label: {
                            Image(systemName: "arrow.up.right.square")
                                .font(.system(size: 10.5))
                                .foregroundStyle(theme.subtleText)
                        }
                        .buttonStyle(.plain)
                        .help(Strings.AgentChat.cardRevealInWorkspace)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, minHeight: minBlockHeight, alignment: .leading)
            .background(
                entry.isExisting
                    ? theme.pillBackground.opacity(0.60)
                    : (isChecked && card.state != .undone
                        ? accent.opacity(theme.isDark ? 0.19 : 0.13)
                        : theme.pillBackground.opacity(0.40)),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        entry.isExisting
                            ? theme.hairline
                            : (isChecked && card.state != .undone ? accent.opacity(theme.isDark ? 0.48 : 0.36) : theme.hairline),
                        lineWidth: 1
                    )
            )
        }
    }

    private static func proportionalHeight(for entry: MarginActionEntry) -> CGFloat {
        guard let start = entry.targetDate, let end = entry.endDate, end > start else {
            return 38
        }
        let minutes = end.timeIntervalSince(start) / 60.0
        if minutes >= 120 { return 58 }
        if minutes >= 75 { return 50 }
        if minutes >= 45 { return 44 }
        return 38
    }

    private func entryAccent(for entry: MarginActionEntry) -> Color {
        let fallback: AgentGenUITone = {
            switch entry.targetKind {
            case "block": return .purple
            case "event": return .teal
            default: return .accent
            }
        }()
        return agentGenUIColor(hex: entry.colorHex, fallbackTone: fallback, theme: theme)
    }

    private func entryRow(_ entry: MarginActionEntry) -> some View {
        let canReveal = (entry.targetKind != nil) && (entry.targetUUID != nil || entry.targetDate != nil)
        let accent = entryAccent(for: entry)
        return Button {
            if canReveal { onRevealEntry(entry) }
        } label: {
            HStack(spacing: 7) {
                Circle()
                    .fill(accent)
                    .frame(width: 6.5, height: 6.5)

                Text(entry.title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(card.state == .undone ? theme.subtleText : theme.primaryText)
                    .strikethrough(card.state == .undone)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 4)

                if let timeText = entry.timeRangeText {
                    Text(timeText)
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(theme.secondaryText)
                }

                if canReveal && card.state != .undone {
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: 10))
                        .foregroundStyle(theme.subtleText)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(theme.pillBackground.opacity(0.65), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!canReveal || card.state == .undone)
        .help(canReveal ? Strings.AgentChat.cardRevealInWorkspace : "")
    }

    @ViewBuilder
    private var actionFooter: some View {
        if card.kind == .planPreview, card.state == .pending, card.rawPlanParamsJSON != nil {
            HStack(spacing: 8) {
                Button {
                    let indices: Set<Int>? = selectableEntries.isEmpty ? nil : selectedOpIndices
                    onApplyPreview(indices)
                } label: {
                    Text(
                        selectableEntries.isEmpty
                            ? Strings.AgentChat.cardConfirmApply
                            : Strings.AgentChat.genUIApplySelectedCount(selectedEntryCount)
                    )
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 6)
                    .background(
                        selectedEntryCount > 0
                            ? Color.accentColor.opacity(isApplyHovered ? 1.0 : 0.88)
                            : theme.pillBackground,
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)
                .disabled(selectedEntryCount == 0 || isTurnBusy)
                .onHover { isApplyHovered = $0 }

                Button(action: onDismissPreview) {
                    Text(Strings.AgentChat.cardCancelPlan)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(isDismissHovered ? theme.primaryText : theme.secondaryText)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(isDismissHovered ? theme.pillHoverBackground : theme.pillBackground, in: Capsule())
                        .overlay(Capsule().strokeBorder(theme.hairline, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .onHover { isDismissHovered = $0 }
                Spacer()
            }
            .padding(.top, 2)
        } else if card.state == .applied, card.operationID != nil {
            HStack(spacing: 8) {
                Button(action: onUndoOperation) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.system(size: 10))
                        Text(Strings.AgentChat.cardUndoOperation)
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(isUndoHovered ? theme.primaryText : theme.secondaryText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(isUndoHovered ? theme.pillHoverBackground : theme.pillBackground, in: Capsule())
                    .overlay(Capsule().strokeBorder(theme.hairline, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .disabled(isTurnBusy)
                .onHover { isUndoHovered = $0 }
                Spacer()
            }
            .padding(.top, 2)
        }
    }

    private static let hhmmFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private static let dayHeaderFormatter: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("MdEEE")
        return f
    }()

    private static func formatHHmm(_ date: Date) -> String {
        hhmmFormatter.string(from: date)
    }

    private static func formatDayHeader(_ date: Date) -> String {
        let cal = Calendar.current
        let formatted = dayHeaderFormatter.string(from: date)
        if cal.isDateInToday(date) {
            return "\(Strings.AgentChat.sectionToday) · \(formatted)"
        }
        return formatted
    }

    private var headerIcon: String {
        switch card.state {
        case .pending: return "calendar.badge.clock"
        case .applied: return "checkmark.circle.fill"
        case .dismissed: return "xmark.circle"
        case .undone: return "arrow.uturn.backward.circle.fill"
        }
    }

    private var headerAccent: Color {
        switch card.state {
        case .pending: return Color.accentColor
        case .applied: return theme.healthyGreen
        case .dismissed, .undone: return theme.subtleText
        }
    }

    private var borderColor: Color {
        switch card.state {
        case .pending: return Color.accentColor.opacity(0.36)
        case .applied: return theme.healthyGreen.opacity(0.30)
        case .dismissed, .undone: return theme.hairline
        }
    }

    @ViewBuilder
    private var statusBadge: some View {
        let (label, tint): (String, Color) = {
            if card.kind == .planPreview && card.state == .pending {
                if card.conflictSummaries.isEmpty {
                    return (Strings.AgentChat.genUINoConflicts, theme.healthyGreen)
                } else {
                    return (Strings.AgentChat.cardConflictsWarning(card.conflictSummaries.count), theme.warningAccent)
                }
            }
            switch card.state {
            case .pending: return (Strings.AgentChat.cardPlanPreview, headerAccent)
            case .applied: return (Strings.AgentChat.cardPlanApplied, headerAccent)
            case .dismissed: return (Strings.AgentChat.cardCancelPlan, headerAccent)
            case .undone: return (Strings.AgentChat.cardUndone, headerAccent)
            }
        }()
        HStack(spacing: 4) {
            Circle().fill(tint).frame(width: 5.5, height: 5.5)
            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tint)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(tint.opacity(theme.isDark ? 0.16 : 0.13), in: Capsule())
    }
}
