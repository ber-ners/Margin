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

    init(
        id: String = UUID().uuidString,
        badge: String,
        title: String,
        timeRangeText: String? = nil,
        targetKind: String? = nil,
        targetUUID: String? = nil,
        targetDate: Date? = nil
    ) {
        self.id = id
        self.badge = badge
        self.title = title
        self.timeRangeText = timeRangeText
        self.targetKind = targetKind
        self.targetUUID = targetUUID
        self.targetDate = targetDate
    }
}

struct MarginActionCardData: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let kind: MarginActionCardKind
    var state: MarginActionCardState
    let title: String
    let method: String
    let entries: [MarginActionEntry]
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
        self.conflictSummaries = conflictSummaries
        self.operationID = operationID
        self.rawPlanParamsJSON = rawPlanParamsJSON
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
        result: AgentDispatchResult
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
            let entries = ops.enumerated().map { idx, op in
                entryFromPlanOp(op, index: idx, resolvedRefs: result.response.data["resolvedRefs"]?.objectValue)
            }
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
            let entries = ops.enumerated().map { idx, op in
                entryFromPlanOp(op, index: idx, resolvedRefs: refs)
            }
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
        let entry = entryFromSingleWrite(method: method, args: args, data: data)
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

    private static func entryFromPlanOp(
        _ op: JSONValue,
        index: Int,
        resolvedRefs: [String: JSONValue]?
    ) -> MarginActionEntry {
        let type = op["type"]?.stringValue ?? "action"
        let title = op["title"]?.stringValue
            ?? op["summary"]?.stringValue
            ?? op["ref"]?.stringValue
            ?? type
        let start = parseDate(op["startDate"]?.stringValue ?? op["start"]?.stringValue)
        let end = parseDate(op["endDate"]?.stringValue ?? op["end"]?.stringValue)
        let rangeText = (start != nil && end != nil) ? formatTimeRange(start: start!, end: end!) : nil

        let ref = op["ref"]?.stringValue
        let resolvedUUID = ref.flatMap { resolvedRefs?[$0]?.stringValue }
            ?? op["blockId"]?.stringValue
            ?? op["eventId"]?.stringValue
            ?? op["taskId"]?.stringValue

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
            targetDate: start
        )
    }

    private static func entryFromSingleWrite(
        method: String,
        args: [String: JSONValue],
        data: JSONValue
    ) -> MarginActionEntry {
        let record = data["block"]?.objectValue
            ?? data["event"]?.objectValue
            ?? data["task"]?.objectValue
            ?? data["capture"]?.objectValue
            ?? data.objectValue
            ?? [:]
        let title = record["title"]?.stringValue
            ?? record["text"]?.stringValue
            ?? args["title"]?.stringValue
            ?? args["text"]?.stringValue
            ?? method
        let start = parseDate(record["startDate"]?.stringValue ?? args["startDate"]?.stringValue)
        let end = parseDate(record["endDate"]?.stringValue ?? args["endDate"]?.stringValue)
        let rangeText = (start != nil && end != nil) ? formatTimeRange(start: start!, end: end!) : nil
        let targetUUID = record["id"]?.stringValue
            ?? args["id"]?.stringValue
            ?? args["blockId"]?.stringValue
            ?? args["eventId"]?.stringValue
            ?? args["taskId"]?.stringValue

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
            targetDate: start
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

// MARK: - SwiftUI Card View

struct MarginActionCardView: View {
    let card: MarginActionCardData
    let theme: AgentChatThemeState
    let onApplyPreview: () -> Void
    let onDismissPreview: () -> Void
    let onUndoOperation: () -> Void
    let onRevealEntry: (MarginActionEntry) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: headerIcon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(headerAccent)
                Text(card.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.primaryText)
                    .lineLimit(1)
                Spacer(minLength: 4)
                statusBadge
            }

            if !card.entries.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(card.entries.prefix(8)) { entry in
                        entryRow(entry)
                    }
                }
            }

            if !card.conflictSummaries.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(theme.warningAccent)
                        Text(Strings.AgentChat.cardConflictsWarning(card.conflictSummaries.count))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(theme.warningAccent)
                    }
                    ForEach(card.conflictSummaries.prefix(3), id: \.self) { line in
                        Text("• \(line)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(theme.secondaryText)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(theme.warningFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }

            actionFooter
        }
        .padding(10)
        .background(theme.surfaceCard, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(borderColor, lineWidth: 1)
        )
    }

    private func entryRow(_ entry: MarginActionEntry) -> some View {
        let canReveal = (entry.targetKind != nil) && (entry.targetUUID != nil || entry.targetDate != nil)
        return Button {
            if canReveal { onRevealEntry(entry) }
        } label: {
            HStack(spacing: 6) {
                Text(entry.badge)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Color.accentColor.opacity(0.14), in: Capsule())

                Text(entry.title)
                    .font(.system(size: 11.5, weight: .medium))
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
            .padding(.horizontal, 7)
            .padding(.vertical, 4.5)
            .background(theme.pillBackground.opacity(0.65), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!canReveal || card.state == .undone)
        .help(canReveal ? Strings.AgentChat.cardRevealInWorkspace : "")
    }

    @ViewBuilder
    private var actionFooter: some View {
        if card.kind == .planPreview, card.state == .pending, card.rawPlanParamsJSON != nil {
            HStack(spacing: 8) {
                Button(Strings.AgentChat.cardConfirmApply, action: onApplyPreview)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                Button(Strings.AgentChat.cardCancelPlan, action: onDismissPreview)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Spacer()
            }
        } else if card.state == .applied, card.operationID != nil {
            HStack(spacing: 8) {
                Button(action: onUndoOperation) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.system(size: 10))
                        Text(Strings.AgentChat.cardUndoOperation)
                            .font(.system(size: 11, weight: .medium))
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Spacer()
            }
        }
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
        let label: String = {
            switch card.state {
            case .pending: return Strings.AgentChat.cardPlanPreview
            case .applied: return Strings.AgentChat.cardPlanApplied
            case .dismissed: return Strings.AgentChat.cardCancelPlan
            case .undone: return Strings.AgentChat.cardUndone
            }
        }()
        Text(label)
            .font(.system(size: 9.5, weight: .medium))
            .foregroundStyle(headerAccent)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(headerAccent.opacity(0.14), in: Capsule())
    }
}
