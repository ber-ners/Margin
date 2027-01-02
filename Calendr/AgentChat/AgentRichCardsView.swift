//
//  AgentRichCardsView.swift
//  Calendr
//
//  Rich interactive message cards for Margin's built-in AI assistant:
//  collapsible thinking card with duration, expandable tool steps with per-step
//  status/duration/command/output details, live elapsed timer bar, quick-reply
//  suggestion chips, and upgraded Ask/Approval cards with free-text "Other" input.
//  Public macOS APIs only.
//

import AppKit
import ImageIO
import SwiftUI

// MARK: - Collapsible Thinking Card

struct ThinkingCardView: View {
    let item: ChatMessageItem
    let isActiveStreaming: Bool
    let theme: AgentChatThemeState

    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(theme.subtleText)
                    Image(systemName: "brain.head.profile")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(isActiveStreaming ? Color.accentColor : theme.secondaryText)
                    Text(headerTitle)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(isActiveStreaming ? theme.primaryText : theme.secondaryText)
                    if isActiveStreaming {
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.6)
                    }
                    Spacer(minLength: 4)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(theme.surfaceCard, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(isActiveStreaming ? Color.accentColor.opacity(0.32) : theme.hairline, lineWidth: 1)
                )
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)

            if isExpanded || isActiveStreaming {
                let display = isExpanded ? item.text : livePreviewTail(item.text)
                if !display.isEmpty {
                    Text(display)
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.secondaryText)
                        .lineSpacing(2)
                        .textSelection(.enabled)
                        .lineLimit(isExpanded ? nil : 3)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(theme.surfaceCard.opacity(0.75), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(theme.hairline.opacity(0.8), lineWidth: 1)
                        )
                }
            }
        }
        .padding(.horizontal, 2)
    }

    private var headerTitle: String {
        if isActiveStreaming {
            return Strings.AgentChat.thinking
        }
        if let secs = item.thinkingDurationSeconds, secs >= 1 {
            return "\(Strings.AgentChat.thinkingHeader) · \(Strings.AgentChat.thoughtForSeconds(Int(secs.rounded())))"
        }
        return Strings.AgentChat.thinkingHeader
    }

    private func livePreviewTail(_ raw: String) -> String {
        let lines = raw
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return lines.suffix(2).joined(separator: "\n")
    }
}

// MARK: - Expandable Tool Steps Card

struct ToolStepsCardView: View {
    let item: ChatMessageItem
    var isLive: Bool = false
    let theme: AgentChatThemeState

    @State private var isExpanded = false
    @State private var expandedStepIDs: Set<String> = []

    var body: some View {
        let runningStep = isLive ? item.toolSteps.last(where: { $0.status == .running }) : nil
        let totalDuration = item.toolSteps.compactMap(\.durationSeconds).reduce(0, +)

        VStack(alignment: .leading, spacing: 5) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(theme.subtleText)

                    if runningStep != nil {
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.62)
                            .frame(width: 12, height: 12)
                    } else if item.toolSteps.contains(where: { $0.status == .failed }) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(theme.warningAccent)
                    } else {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(theme.healthyGreen)
                    }

                    Text(runningStep.map { Strings.AgentChat.runningStepPrefix($0.title) }
                         ?? Strings.AgentChat.toolsSummary(item.toolCount))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(runningStep != nil ? theme.primaryText : theme.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: 4)

                    if runningStep == nil, totalDuration >= 0.1 {
                        Text(Self.formatDuration(totalDuration))
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(theme.subtleText)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(theme.surfaceCard, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(runningStep != nil ? Color.accentColor.opacity(0.28) : theme.hairline, lineWidth: 1)
                )
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)

            if isExpanded {
                VStack(alignment: .leading, spacing: 4) {
                    if !item.toolSteps.isEmpty {
                        ForEach(item.toolSteps) { step in
                            stepRow(step)
                        }
                    } else {
                        ForEach(Array(item.toolLabels.enumerated()), id: \.offset) { _, label in
                            HStack(spacing: 6) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(theme.healthyGreen)
                                Text(label)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(theme.secondaryText)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                        }
                    }
                }
                .padding(.vertical, 5)
                .padding(.horizontal, 4)
                .background(theme.surfaceCard.opacity(0.65), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(theme.hairline.opacity(0.8), lineWidth: 1)
                )
            }
        }
        .padding(.horizontal, 2)
    }

    private func stepRow(_ step: ChatToolStep) -> some View {
        let hasExtra = (step.detail?.isEmpty == false) || (step.outputSummary?.isEmpty == false)
        let isOpen = expandedStepIDs.contains(step.id)

        return VStack(alignment: .leading, spacing: 4) {
            Button {
                guard hasExtra else { return }
                withAnimation(.easeInOut(duration: 0.14)) {
                    if isOpen { expandedStepIDs.remove(step.id) } else { expandedStepIDs.insert(step.id) }
                }
            } label: {
                HStack(spacing: 6) {
                    statusGlyph(step.status)
                    Text(step.title)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle((isLive && step.status == .running) ? theme.primaryText : theme.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                    if let dur = step.durationSeconds, dur >= 0.05 {
                        Text(Self.formatDuration(dur))
                            .font(.system(size: 9.5).monospacedDigit())
                            .foregroundStyle(theme.subtleText)
                    }
                    if hasExtra {
                        Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                            .font(.system(size: 8))
                            .foregroundStyle(theme.subtleText)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isOpen, hasExtra {
                VStack(alignment: .leading, spacing: 4) {
                    if let detail = step.detail, !detail.isEmpty {
                        Text(detail)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(theme.primaryText.opacity(0.85))
                            .textSelection(.enabled)
                    }
                    if let out = step.outputSummary, !out.isEmpty {
                        Text(out)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(theme.secondaryText)
                            .textSelection(.enabled)
                            .lineLimit(6)
                    }
                }
                .padding(7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(theme.isDark ? Color.black.opacity(0.24) : Color.black.opacity(0.04), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .padding(.horizontal, 8)
                .padding(.bottom, 3)
            }
        }
    }

    @ViewBuilder
    private func statusGlyph(_ status: ToolStepStatus) -> some View {
        switch status {
        case .running:
            if isLive {
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.6)
                    .frame(width: 11, height: 11)
            } else {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(theme.subtleText)
            }
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 10))
                .foregroundStyle(theme.healthyGreen)
        case .failed:
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 10))
                .foregroundStyle(theme.stopButtonFill)
        }
    }

    static func formatDuration(_ seconds: TimeInterval) -> String {
        if seconds < 10 {
            return String(format: "%.1fs", seconds)
        }
        if seconds < 60 {
            return "\(Int(seconds.rounded()))s"
        }
        let mins = Int(seconds) / 60
        let rem = Int(seconds) % 60
        return String(format: "%d:%02d", mins, rem)
    }
}

// MARK: - Live Elapsed Status Bar

struct ActiveTurnStatusBar: View {
    let startedAt: Date?
    let label: String
    let theme: AgentChatThemeState

    @State private var fallbackStartDate = Date()

    private var effectiveStartDate: Date {
        startedAt ?? fallbackStartDate
    }

    var body: some View {
        let anchor = effectiveStartDate
        TimelineView(.periodic(from: anchor, by: 1.0)) { context in
            let elapsed = max(0, Int(context.date.timeIntervalSince(anchor)))
            let clockText = String(format: "%d:%02d", elapsed / 60, elapsed % 60)

            HStack(spacing: 7) {
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.68)
                    .frame(width: 12, height: 12)
                Text(label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(theme.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                Text(clockText)
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(theme.subtleText)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5.5)
            .background(theme.surfaceCard, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(theme.hairline, lineWidth: 1)
            )
        }
    }
}

// MARK: - Quick Reply Extraction & Chips

struct QuickReplyChipOption: Equatable, Identifiable, Sendable {
    let id: String
    let label: String
    let prompt: String
}

enum AgentQuickReplyExtractor {
    private static let choiceRegex = try? NSRegularExpression(
        pattern: #"你选哪|选哪个|选哪|哪一种|倾向哪|which option|which one|prefer"#,
        options: [.caseInsensitive]
    )
    private static let boldItemRegex = try? NSRegularExpression(
        pattern: #"^(?:[-*•]|\d+[.)])\s+\*\*([^*]{1,36})\*\*"#
    )
    private static let confirmRegex = try? NSRegularExpression(
        pattern: #"确认.*吗|要应用吗|可以应用吗|要继续吗|可以继续吗|行吗|可以吗|需要我.*吗|apply this|shall i|would you like me to|ready to apply|proceed\?"#,
        options: [.caseInsensitive]
    )

    static func extract(from assistantText: String) -> [QuickReplyChipOption] {
        let lines = assistantText
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard let last = lines.last else { return [] }

        // Look at last line (or penultimate if last is a short trailing remark).
        let askIdx: Int
        if !last.contains("?") && !last.contains("？") && last.count <= 40 && lines.count >= 2,
           lines[lines.count - 2].contains("?") || lines[lines.count - 2].contains("？") {
            askIdx = lines.count - 2
        } else {
            askIdx = lines.count - 1
        }
        let askLine = lines[askIdx]
        guard askLine.contains("?") || askLine.contains("？") else { return [] }
        let askRange = NSRange(askLine.startIndex..<askLine.endIndex, in: askLine)

        // Pattern 1: Bold option list right before a choice question ("- **Option A**: ...").
        if choiceRegex?.firstMatch(in: askLine, range: askRange) != nil {
            var picks: [String] = []
            for idx in stride(from: askIdx - 1, through: max(0, askIdx - 8), by: -1) {
                let candidate = lines[idx]
                let range = NSRange(candidate.startIndex..<candidate.endIndex, in: candidate)
                if let m = boldItemRegex?.firstMatch(in: candidate, range: range),
                   let r = Range(m.range(at: 1), in: candidate) {
                    picks.insert(String(candidate[r]).trimmingCharacters(in: .whitespaces), at: 0)
                } else if !picks.isEmpty {
                    break
                }
            }
            if (2...5).contains(picks.count) {
                return picks.enumerated().map { idx, text in
                    QuickReplyChipOption(id: "opt-\(idx)", label: text, prompt: text)
                }
            }
        }

        // Pattern 2: Yes/No confirmation prompt (plan apply, continue, proceed).
        if confirmRegex?.firstMatch(in: askLine, range: askRange) != nil {
            return [
                QuickReplyChipOption(id: "yes", label: Strings.AgentChat.quickReplyYes, prompt: Strings.AgentChat.quickReplyYes),
                QuickReplyChipOption(id: "wait", label: Strings.AgentChat.quickReplyWait, prompt: Strings.AgentChat.quickReplyWait)
            ]
        }

        return []
    }
}

struct QuickRepliesBar: View {
    let options: [QuickReplyChipOption]
    let theme: AgentChatThemeState
    let onSelect: (String) -> Void

    var body: some View {
        FlowWrapHStack(spacing: 6) {
            ForEach(options) { opt in
                Button {
                    onSelect(opt.prompt)
                } label: {
                    Text(opt.label)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(theme.primaryText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(theme.pillBackground, in: Capsule())
                        .overlay(Capsule().strokeBorder(theme.elevatedHairline, lineWidth: 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, 2)
    }
}

// MARK: - Bounded Async Thumbnail Cache (Zero Main-Thread Image Decoding)

final class AgentThumbnailCache: @unchecked Sendable {
    static let shared = AgentThumbnailCache()

    private let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 80
        c.totalCostLimit = 24 * 1024 * 1024
        return c
    }()

    func cached(path: String, maxPixelSize: Int) -> NSImage? {
        cache.object(forKey: "\(path)#\(maxPixelSize)" as NSString)
    }

    func loadThumbnail(path: String, maxPixelSize: Int) async -> NSImage? {
        let key = "\(path)#\(maxPixelSize)" as NSString
        if let hit = cache.object(forKey: key) {
            return hit
        }
        let image: NSImage? = await Task.detached(priority: .utility) {
            let url = URL(fileURLWithPath: path)
            if let source = CGImageSourceCreateWithURL(url as CFURL, nil) {
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
                ]
                if let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                    return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                }
            }
            return NSImage(contentsOf: url)
        }.value
        if let image {
            let cost = Int(image.size.width * image.size.height * 4)
            cache.setObject(image, forKey: key, cost: max(1, cost))
        }
        return image
    }
}

struct AgentAsyncThumbnailView: View {
    let path: String
    let size: CGFloat
    let cornerRadius: CGFloat
    let strokeColor: Color
    let placeholderColor: Color

    @State private var image: NSImage?

    var body: some View {
        let maxPx = max(64, Int(size * 2))
        Group {
            if let img = image ?? AgentThumbnailCache.shared.cached(path: path, maxPixelSize: maxPx) {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    placeholderColor
                    Image(systemName: "photo")
                        .font(.system(size: max(12, size * 0.24)))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(strokeColor, lineWidth: 1)
        )
        .task(id: path) {
            if image == nil {
                image = await AgentThumbnailCache.shared.loadThumbnail(path: path, maxPixelSize: maxPx)
            }
        }
    }
}

/// Groups each turn's interleaved `.thinking` and `.tools` trace items into ONE
/// sleek expandable pill so multi-step tool turns never stack 10+ vertical bars
/// above the assistant's response and GenUI cards.
enum AgentDisplayStreamEntry: Equatable, Identifiable {
    case single(ChatMessageItem)
    case traceGroup(id: String, items: [ChatMessageItem], isLive: Bool)

    var id: String {
        switch self {
        case .single(let item): return item.id
        case .traceGroup(let id, _, _): return id
        }
    }
}

enum AgentDisplayStreamBuilder {
    static func project(_ items: [ChatMessageItem], isTurnBusy: Bool) -> [AgentDisplayStreamEntry] {
        var result: [AgentDisplayStreamEntry] = []
        var turnStart = 0

        func flushTurn(_ slice: ArraySlice<ChatMessageItem>, isLastTurn: Bool) {
            var traceItems: [ChatMessageItem] = []
            var visibleItems: [ChatMessageItem] = []
            var userHeader: ChatMessageItem?

            for item in slice {
                if item.kind == .user && userHeader == nil && traceItems.isEmpty && visibleItems.isEmpty {
                    userHeader = item
                } else if item.kind == .thinking || item.kind == .tools {
                    traceItems.append(item)
                } else {
                    visibleItems.append(item)
                }
            }

            if let userHeader {
                result.append(.single(userHeader))
            }
            if !traceItems.isEmpty {
                let isLive = isLastTurn && isTurnBusy && (slice.last?.kind == .thinking || slice.last?.kind == .tools)
                result.append(.traceGroup(
                    id: "trace-\(traceItems[0].id)",
                    items: traceItems,
                    isLive: isLive
                ))
            }
            for item in visibleItems {
                result.append(.single(item))
            }
        }

        for idx in items.indices {
            if items[idx].kind == .user && idx > turnStart {
                flushTurn(items[turnStart..<idx], isLastTurn: false)
                turnStart = idx
            }
        }
        if turnStart < items.count {
            flushTurn(items[turnStart..<items.count], isLastTurn: true)
        }
        return result
    }
}

/// Compact unified collapsible pill replacing stacked alternating thinking/tool rows.
struct AgentTurnTraceCardView: View, Equatable {
    let items: [ChatMessageItem]
    let isLive: Bool
    let theme: AgentChatThemeState
    var themeVersion: AgentChatThemeVersion? = nil

    nonisolated static func == (lhs: AgentTurnTraceCardView, rhs: AgentTurnTraceCardView) -> Bool {
        lhs.items == rhs.items
            && lhs.isLive == rhs.isLive
            && lhs.themeVersion != nil
            && lhs.themeVersion == rhs.themeVersion
    }

    @State private var isExpanded = false
    @State private var isHovered = false

    private var allToolSteps: [ChatToolStep] {
        items.filter { $0.kind == .tools }.flatMap(\.toolSteps)
    }

    private var totalToolCount: Int {
        items.filter { $0.kind == .tools }.reduce(0) { $0 + max($1.toolSteps.count, $1.toolCount) }
    }

    private var totalThinkingSeconds: Double {
        items.filter { $0.kind == .thinking }.compactMap(\.thinkingDurationSeconds).reduce(0, +)
    }

    private var totalToolDuration: Double {
        allToolSteps.compactMap(\.durationSeconds).reduce(0, +)
    }

    private var runningStep: ChatToolStep? {
        guard isLive else { return nil }
        return allToolSteps.last(where: { $0.status == .running })
    }

    private var hasFailure: Bool {
        allToolSteps.contains(where: { $0.status == .failed })
    }

    private var latestThinkingTail: String? {
        guard isLive, runningStep == nil,
              let lastThinking = items.last(where: { $0.kind == .thinking && !$0.text.isEmpty }) else {
            return nil
        }
        let lines = lastThinking.text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let tail = lines.suffix(2).joined(separator: "\n")
        return tail.isEmpty ? nil : tail
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    if isLive {
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.62)
                            .frame(width: 12, height: 12)
                    } else if hasFailure {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(theme.warningAccent)
                    } else if totalToolCount > 0 {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(theme.healthyGreen)
                    } else {
                        Image(systemName: "brain.head.profile")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(theme.secondaryText)
                    }

                    Text(summaryText)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle((isLive || isHovered) ? theme.primaryText : theme.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if let elapsed = durationBadgeText {
                        Text("·")
                            .font(.system(size: 10.5))
                            .foregroundStyle(theme.subtleText)
                        Text(elapsed)
                            .font(.system(size: 10.5).monospacedDigit())
                            .foregroundStyle(theme.subtleText)
                    }

                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(theme.subtleText)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    isHovered ? theme.surfaceCardHover : theme.surfaceCard,
                    in: Capsule()
                )
                .overlay(
                    Capsule().strokeBorder(
                        isLive ? Color.accentColor.opacity(0.32) : theme.hairline,
                        lineWidth: 1
                    )
                )
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .onHover { isHovered = $0 }

            if !isExpanded, let tail = latestThinkingTail {
                Text(tail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.secondaryText)
                    .lineSpacing(2)
                    .lineLimit(2)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(theme.surfaceCard.opacity(0.7), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(theme.hairline.opacity(0.8), lineWidth: 1)
                    )
            }

            if isExpanded {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(items) { item in
                        if item.kind == .thinking {
                            ThinkingCardView(
                                item: item,
                                isActiveStreaming: false,
                                theme: theme
                            )
                        } else if item.kind == .tools {
                            ToolStepsCardView(
                                item: item,
                                isLive: isLive && item.id == items.last?.id,
                                theme: theme
                            )
                        }
                    }
                }
                .padding(.leading, 8)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(theme.hairline)
                        .frame(width: 1.5)
                        .padding(.vertical, 2)
                }
            }
        }
    }

    private var summaryText: String {
        if let step = runningStep {
            return Strings.AgentChat.runningStepPrefix(step.title)
        }
        if isLive {
            return Strings.AgentChat.thinking
        }
        if totalToolCount > 0 {
            return Strings.AgentChat.toolsSummary(totalToolCount)
        }
        return Strings.AgentChat.thinkingHeader
    }

    private var durationBadgeText: String? {
        guard !isLive, runningStep == nil else { return nil }
        let total = totalThinkingSeconds + totalToolDuration
        guard total >= 0.5 else { return nil }
        if total < 60 {
            return String(format: "%.1fs", total)
        }
        let mins = Int(total) / 60
        let secs = Int(total) % 60
        return "\(mins)m \(secs)s"
    }
}

/// Compact wrapping horizontal layout for quick-reply chips and context tags.
struct FlowWrapHStack: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rawW = proposal.width
        let maxWidth = (rawW != nil && rawW!.isFinite && rawW! > 0) ? rawW! : 320
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
