//
//  AgentGenUICardsView.swift
//  Calendr
//
//  Native macOS Liquid Glass GenUI component library for Margin's built-in AI
//  workspace: Apple Bento KPI & distribution widgets (Concept 1), interactive
//  mini day timeline (Concept 2), actionable task triage & side-by-side A/B
//  decision comparison cards (Concept 3), callouts, quick actions, and streaming
//  shimmer skeletons. Zero WebView; public macOS APIs only.
//

import AppKit
import SwiftUI

// MARK: - Unified Callbacks

struct AgentGenUIActionHandler {
    var isBusy: Bool = false
    var persistedState: AgentGenUIInteractionState = AgentGenUIInteractionState()
    var onStateChange: (AgentGenUIInteractionState) -> Void = { _ in }
    var onSendPrompt: (String) -> Void
    var onOpenAnalytics: (AnalyticsPeriod) -> Void
    var onRevealTask: (UUID) -> Void
    var onToggleTaskCompletion: ((UUID, Bool) -> Void)?
    var onAddInboxTask: ((String) -> UUID?)?

    static let noop = AgentGenUIActionHandler(
        isBusy: false,
        persistedState: AgentGenUIInteractionState(),
        onStateChange: { _ in },
        onSendPrompt: { _ in },
        onOpenAnalytics: { _ in },
        onRevealTask: { _ in },
        onToggleTaskCompletion: nil,
        onAddInboxTask: nil
    )
}

// MARK: - Color Helpers

private extension AgentGenUITone {
    @MainActor
    func color(theme: AgentChatThemeState) -> Color {
        switch self {
        case .accent:
            return Color.accentColor
        case .green:
            return theme.healthyGreen
        case .purple:
            return Color(nsColor: NSColor(srgbRed: 158 / 255, green: 120 / 255, blue: 255 / 255, alpha: 1))
        case .teal:
            return Color(nsColor: NSColor(srgbRed: 72 / 255, green: 204 / 255, blue: 196 / 255, alpha: 1))
        case .amber:
            return theme.warningAccent
        case .red:
            return theme.stopButtonFill
        case .neutral:
            return theme.secondaryText
        }
    }
}

@MainActor
func agentGenUIColor(hex: String?, fallbackTone: AgentGenUITone, theme: AgentChatThemeState) -> Color {
    if let hex, let parsed = parseHexColor(hex) {
        return parsed
    }
    return fallbackTone.color(theme: theme)
}

private func parseHexColor(_ raw: String) -> Color? {
    let cleaned = raw.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "#")))
    guard cleaned.count == 6, let rgb = UInt32(cleaned, radix: 16) else { return nil }
    let r = Double((rgb >> 16) & 0xFF) / 255.0
    let g = Double((rgb >> 8) & 0xFF) / 255.0
    let b = Double(rgb & 0xFF) / 255.0
    return Color(nsColor: NSColor(srgbRed: r, green: g, blue: b, alpha: 1))
}

// MARK: - Top-Level Dispatcher

struct AgentGenUIBlockStackView: View {
    let blocks: [AgentGenUIBlock]
    let theme: AgentChatThemeState
    let handler: AgentGenUIActionHandler

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(blocks) { block in
                AgentGenUIBlockView(block: block, theme: theme, handler: handler)
            }
        }
    }
}

struct AgentGenUIBlockView: View {
    let block: AgentGenUIBlock
    let theme: AgentChatThemeState
    let handler: AgentGenUIActionHandler

    var body: some View {
        switch block {
        case .metrics(let data):
            AgentGenUIMetricsRow(data: data, theme: theme)
        case .bars(let data):
            AgentGenUIBarsCard(data: data, theme: theme, handler: handler)
        case .timeline(let data):
            AgentGenUITimelineCard(data: data, theme: theme, handler: handler)
        case .tasks(let data):
            AgentGenUITasksCard(data: data, theme: theme, handler: handler)
        case .options(let data):
            AgentGenUIOptionsGrid(data: data, theme: theme, handler: handler)
        case .diff(let data):
            AgentGenUIDiffCard(data: data, theme: theme)
        case .callout(let data):
            AgentGenUICalloutCard(data: data, theme: theme)
        case .actions(let data):
            AgentGenUIActionsRow(data: data, theme: theme, handler: handler)
        }
    }
}

// MARK: - Deterministic Layouts (Zero GeometryReader / Zero fixedSize+maxHeight Cycles)

/// Responsive equal-width, equal-height grid layout safe inside `LazyVStack`.
/// Automatically wraps into fewer columns when width narrows below `minColumnWidth`
/// so KPI and A/B option cards never crush into skinny vertical strips.
struct EqualHeightRowLayout: Layout {
    var spacing: CGFloat = 10
    var minHeight: CGFloat = 0
    var minColumnWidth: CGFloat = 140

    func columnCount(for width: CGFloat, subviewCount: Int) -> Int {
        guard subviewCount > 1, width.isFinite, width > 0 else { return 1 }
        let safeSpacing = spacing.isFinite ? max(0, spacing) : 0
        let safeMinCol = minColumnWidth.isFinite ? minColumnWidth : 140
        let denom = max(80, safeMinCol + safeSpacing)
        let raw = floor((width + safeSpacing) / denom)
        guard raw.isFinite else { return 1 }
        let clamped = min(Double(subviewCount), max(1.0, Double(raw)))
        return Int(clamped)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let proposedW = (proposal.width != nil && proposal.width!.isFinite && proposal.width! > 0)
            ? proposal.width!
            : 600
        let safeSpacing = spacing.isFinite ? max(0, spacing) : 0
        let safeMinHeight = minHeight.isFinite ? max(0, minHeight) : 0
        let cols = columnCount(for: proposedW, subviewCount: subviews.count)
        let colWidth = max(80, (proposedW - safeSpacing * CGFloat(max(0, cols - 1))) / CGFloat(cols))

        var totalH: CGFloat = 0
        var idx = 0
        while idx < subviews.count {
            let rowEnd = min(subviews.count, idx + cols)
            var rowH = safeMinHeight
            for i in idx..<rowEnd {
                let sz = subviews[i].sizeThatFits(ProposedViewSize(width: colWidth, height: nil))
                if sz.height.isFinite {
                    rowH = max(rowH, sz.height)
                }
            }
            if idx > 0 { totalH += safeSpacing }
            totalH += rowH
            idx = rowEnd
        }
        return CGSize(width: proposedW, height: totalH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty,
              bounds.width.isFinite, bounds.width > 0,
              bounds.minX.isFinite, bounds.minY.isFinite else { return }
        let safeSpacing = spacing.isFinite ? max(0, spacing) : 0
        let safeMinHeight = minHeight.isFinite ? max(0, minHeight) : 0
        let cols = columnCount(for: bounds.width, subviewCount: subviews.count)
        let colWidth = max(80, (bounds.width - safeSpacing * CGFloat(max(0, cols - 1))) / CGFloat(cols))
        guard colWidth.isFinite else { return }

        var y = bounds.minY
        var idx = 0
        while idx < subviews.count {
            let rowEnd = min(subviews.count, idx + cols)
            var rowH = safeMinHeight
            for i in idx..<rowEnd {
                let sz = subviews[i].sizeThatFits(ProposedViewSize(width: colWidth, height: nil))
                if sz.height.isFinite {
                    rowH = max(rowH, sz.height)
                }
            }
            let childProposal = ProposedViewSize(width: colWidth, height: rowH)
            var x = bounds.minX
            for i in idx..<rowEnd {
                subviews[i].place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: childProposal)
                x += colWidth + safeSpacing
            }
            y += rowH + safeSpacing
            idx = rowEnd
        }
    }
}

/// Deterministic proportional bar fill layout without `GeometryReader` inside `LazyVStack`.
private struct ProportionalBarLayout: Layout {
    var ratio: Double
    var minFilledWidth: CGFloat = 10

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = (proposal.width != nil && proposal.width!.isFinite && proposal.width! > 0) ? proposal.width! : 120
        let h = (proposal.height != nil && proposal.height!.isFinite && proposal.height! > 0) ? proposal.height! : 8
        return CGSize(width: w, height: h)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard bounds.width.isFinite, bounds.height.isFinite, bounds.width >= 0, bounds.height >= 0,
              let track = subviews.first else { return }
        track.place(
            at: CGPoint(x: bounds.minX, y: bounds.midY),
            anchor: .leading,
            proposal: ProposedViewSize(width: bounds.width, height: bounds.height)
        )
        guard subviews.count > 1 else { return }
        let fill = subviews[1]
        let clamped = ratio.isFinite ? max(0, min(1, ratio)) : 0
        let fillW: CGFloat = clamped > 0 ? min(bounds.width, max(minFilledWidth, bounds.width * CGFloat(clamped))) : 0
        fill.place(
            at: CGPoint(x: bounds.minX, y: bounds.midY),
            anchor: .leading,
            proposal: ProposedViewSize(width: fillW, height: bounds.height)
        )
    }
}

// MARK: - Streaming Shimmer Skeleton

struct AgentGenUISkeletonCard: View {
    let theme: AgentChatThemeState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.75)
                    .frame(width: 12, height: 12)
                Text(Strings.AgentChat.genUIGeneratingCard)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(theme.secondaryText)
                Spacer()
            }

            HStack(spacing: 8) {
                skeletonBar(height: 36)
                skeletonBar(height: 36)
                skeletonBar(height: 36)
            }

            skeletonBar(height: 12)
        }
        .padding(12)
        .background(theme.surfaceCard, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(theme.rimGradient(), lineWidth: 1)
        )
    }

    private func skeletonBar(height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(theme.pillBackground)
            .frame(maxWidth: .infinity)
            .frame(height: height)
    }
}

// MARK: - Concept 1A: Apple Bento KPI Metrics Row

struct AgentGenUIMetricsRow: View {
    let data: AgentGenUIMetricsData
    let theme: AgentChatThemeState

    var body: some View {
        EqualHeightRowLayout(spacing: 10, minHeight: 82, minColumnWidth: 155) {
            ForEach(data.items) { item in
                metricCard(item)
            }
        }
    }

    private func metricCard(_ item: AgentGenUIMetricItem) -> some View {
        let ringColor = item.tone.color(theme: theme)
        let badgeColor = item.badgeTone.color(theme: theme)

        return HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(theme.secondaryText)
                    .lineLimit(1)

                Text(item.value)
                    .font(.system(size: 22, weight: .bold).monospacedDigit())
                    .foregroundStyle(theme.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                if let badge = item.badge {
                    Text(badge)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(badgeColor)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2)
                        .background(badgeColor.opacity(theme.isDark ? 0.16 : 0.14), in: Capsule())
                        .lineLimit(1)
                } else if let subtitle = item.subtitle {
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.subtleText)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let progress = item.ringProgress {
                ZStack {
                    Circle()
                        .stroke(ringColor.opacity(theme.isDark ? 0.18 : 0.20), lineWidth: 4)
                    Circle()
                        .trim(from: 0, to: max(0.03, min(1, progress)))
                        .stroke(
                            ringColor,
                            style: StrokeStyle(lineWidth: 4, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                    if let ringLabel = item.ringLabel {
                        Text(ringLabel)
                            .font(.system(size: 10, weight: .semibold).monospacedDigit())
                            .foregroundStyle(ringColor)
                    }
                }
                .frame(width: 42, height: 42)
                .fixedSize()
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 82, maxHeight: .infinity, alignment: .leading)
        .background(theme.surfaceCard, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(theme.rimGradient(), lineWidth: 1)
        )
    }
}

// MARK: - Concept 1B: Liquid Glass Distribution & 7-Day Sparkline Card

struct AgentGenUIBarsCard: View {
    let data: AgentGenUIBarsData
    let theme: AgentChatThemeState
    let handler: AgentGenUIActionHandler

    @State private var hoveredSparkID: String?
    @State private var isOpenAnalyticsHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(data.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(theme.primaryText)
                Spacer()
                if let actionTitle = data.actionTitle, let periodRaw = data.analyticsPeriod {
                    let period = AnalyticsPeriod(rawValue: periodRaw) ?? .week
                    Button {
                        handler.onOpenAnalytics(period)
                    } label: {
                        HStack(spacing: 4) {
                            Text(actionTitle)
                                .font(.system(size: 10.5, weight: .medium))
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 9, weight: .semibold))
                        }
                        .foregroundStyle(isOpenAnalyticsHovered ? theme.primaryText : theme.secondaryText)
                        .padding(.horizontal, 8.5)
                        .padding(.vertical, 4)
                        .background(
                            isOpenAnalyticsHovered ? theme.pillHoverBackground : theme.pillBackground,
                            in: Capsule()
                        )
                        .overlay(Capsule().strokeBorder(theme.hairline, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .onHover { isOpenAnalyticsHovered = $0 }
                }
            }

            if !data.items.isEmpty {
                VStack(spacing: 8) {
                    ForEach(data.items) { bar in
                        categoryBarRow(bar)
                    }
                }
            }

            if !data.sparkline.isEmpty {
                sparklineSection
                    .padding(.top, 2)
            }
        }
        .padding(14)
        .background(theme.surfaceCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(theme.rimGradient(), lineWidth: 1)
        )
    }

    private func categoryBarRow(_ bar: AgentGenUIBarItem) -> some View {
        let tint = agentGenUIColor(hex: bar.colorHex, fallbackTone: bar.tone, theme: theme)
        return HStack(spacing: 8) {
            HStack(spacing: 6) {
                Circle()
                    .fill(tint)
                    .frame(width: 7, height: 7)
                Text(bar.label)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(theme.primaryText)
                    .lineLimit(1)
            }
            .frame(width: 82, alignment: .leading)

            ProportionalBarLayout(ratio: bar.ratio) {
                Capsule()
                    .fill(theme.pillBackground.opacity(0.9))
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(0.82), tint],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
            }
            .frame(maxWidth: .infinity)
            .frame(height: 8)

            Text(bar.valueText)
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(theme.secondaryText)
                .frame(minWidth: 74, alignment: .trailing)
                .lineLimit(1)
        }
    }

    private var sparklineSection: some View {
        let maxVal = max(
            1,
            data.sparkline.map { max($0.primaryValue, $0.secondaryValue ?? 0) }.max() ?? 1
        )
        let hasSecondary = data.sparkline.contains { $0.secondaryValue != nil }
        let hoveredBar = data.sparkline.first(where: { $0.id == hoveredSparkID })

        return VStack(spacing: 7) {
            HStack(spacing: 10) {
                HStack(spacing: 4) {
                    Circle().fill(theme.healthyGreen).frame(width: 6, height: 6)
                    Text(Strings.AgentChat.genUILegendFocus)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(theme.subtleText)
                }
                if hasSecondary {
                    HStack(spacing: 4) {
                        Circle().fill(Color.accentColor).frame(width: 6, height: 6)
                        Text(Strings.AgentChat.genUILegendPlanned)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(theme.subtleText)
                    }
                }
                Spacer()
                if let tip = hoveredBar?.tooltip {
                    Text(tip)
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundStyle(theme.primaryText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(theme.pillActiveBackground, in: Capsule())
                        .transition(.opacity)
                }
            }
            .frame(minHeight: 18)

            HStack(alignment: .bottom, spacing: 6) {
                ForEach(data.sparkline) { point in
                    let hasPrimary = point.primaryValue > 0
                    let primaryH: CGFloat = hasPrimary ? max(6, CGFloat(point.primaryValue / maxVal) * 44) : 3
                    let secondaryVal = point.secondaryValue
                    let hasSec = (secondaryVal ?? 0) > 0
                    let secondaryH: CGFloat? = secondaryVal.map { $0 > 0 ? max(6, CGFloat($0 / maxVal) * 44) : 3 }
                    let isHovered = hoveredSparkID == point.id

                    VStack(spacing: 5) {
                        HStack(alignment: .bottom, spacing: 3) {
                            RoundedRectangle(cornerRadius: hasPrimary ? 4 : 1.5, style: .continuous)
                                .fill(
                                    hasPrimary
                                        ? AnyShapeStyle(LinearGradient(
                                            colors: [theme.healthyGreen.opacity(0.72), theme.healthyGreen],
                                            startPoint: .bottom,
                                            endPoint: .top
                                        ))
                                        : AnyShapeStyle(theme.hairline.opacity(0.9))
                                )
                                .frame(width: 9, height: primaryH)
                                .opacity(isHovered ? 1 : 0.92)

                            if let secondaryH {
                                RoundedRectangle(cornerRadius: hasSec ? 4 : 1.5, style: .continuous)
                                    .fill(
                                        hasSec
                                            ? AnyShapeStyle(LinearGradient(
                                                colors: [Color.accentColor.opacity(0.65), Color.accentColor],
                                                startPoint: .bottom,
                                                endPoint: .top
                                            ))
                                            : AnyShapeStyle(theme.hairline.opacity(0.7))
                                    )
                                    .frame(width: 9, height: secondaryH)
                                    .opacity(isHovered ? 1 : 0.88)
                            }
                        }
                        .frame(height: 46, alignment: .bottom)

                        Text(point.label)
                            .font(.system(size: 10, weight: isHovered ? .semibold : .regular))
                            .foregroundStyle(isHovered ? theme.primaryText : theme.subtleText)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                    .onHover { hovering in
                        hoveredSparkID = hovering ? point.id : (hoveredSparkID == point.id ? nil : hoveredSparkID)
                    }
                }
            }
        }
        .animation(.easeOut(duration: 0.14), value: hoveredSparkID)
    }
}

// MARK: - Concept 2: Interactive Mini Day Timeline Card (Declarative)

struct AgentGenUITimelineCard: View {
    let data: AgentGenUITimelineData
    let theme: AgentChatThemeState
    let handler: AgentGenUIActionHandler

    @State private var checkedIDs: Set<String> = []
    @State private var initialized = false
    @State private var didApply = false

    private var isApplied: Bool {
        didApply || handler.persistedState.appliedTimelineBlockIDs.contains(data.id)
    }

    private var proposedSlots: [AgentGenUITimelineSlot] {
        data.slots.filter { !$0.isExisting }
    }

    private var selectedCount: Int {
        proposedSlots.filter { checkedIDs.contains($0.id) }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "calendar.badge.clock")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text(data.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.primaryText)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let badge = data.statusBadge {
                    let toneColor = data.statusTone.color(theme: theme)
                    HStack(spacing: 4) {
                        Circle().fill(toneColor).frame(width: 5.5, height: 5.5)
                        Text(badge)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(toneColor)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(toneColor.opacity(theme.isDark ? 0.16 : 0.13), in: Capsule())
                }
            }

            VStack(spacing: 6) {
                ForEach(data.slots) { slot in
                    timelineRow(slot)
                }
            }

            if !proposedSlots.isEmpty {
                HStack(spacing: 8) {
                    if isApplied {
                        HStack(spacing: 5) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text(Strings.AgentChat.genUIRequestSent)
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(theme.healthyGreen)
                    } else {
                        Button {
                            let chosen = proposedSlots
                                .filter { checkedIDs.contains($0.id) }
                                .map { "\($0.startTime)–\($0.endTime) \($0.title)" }
                            let prompt = data.applyPrompt
                                ?? Strings.AgentChat.genUIApplyTimelinePrompt(chosen.joined(separator: "、"))
                            didApply = true
                            var next = handler.persistedState
                            if !next.appliedTimelineBlockIDs.contains(data.id) {
                                next.appliedTimelineBlockIDs.append(data.id)
                            }
                            handler.onStateChange(next)
                            handler.onSendPrompt(prompt)
                        } label: {
                            Text(data.applyLabel ?? Strings.AgentChat.genUIApplySelectedCount(selectedCount))
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(
                                    selectedCount > 0 ? Color.accentColor : theme.pillBackground,
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(selectedCount == 0 || handler.isBusy)
                    }
                    Spacer()
                }
                .padding(.top, 2)
            }
        }
        .padding(14)
        .background(theme.surfaceCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(theme.rimGradient(), lineWidth: 1)
        )
        .onAppear {
            guard !initialized else { return }
            initialized = true
            checkedIDs = Set(data.slots.filter { !$0.isExisting && $0.isChecked }.map(\.id))
        }
    }

    private func timelineRow(_ slot: AgentGenUITimelineSlot) -> some View {
        let isSelected = checkedIDs.contains(slot.id)
        let tint = agentGenUIColor(hex: slot.colorHex, fallbackTone: slot.tone, theme: theme)

        return HStack(spacing: 10) {
            VStack(alignment: .trailing, spacing: 1) {
                Text(slot.startTime.isEmpty ? "—" : slot.startTime)
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(theme.secondaryText)
                if !slot.endTime.isEmpty {
                    Text(slot.endTime)
                        .font(.system(size: 9.5).monospacedDigit())
                        .foregroundStyle(theme.subtleText)
                }
            }
            .frame(width: 40, alignment: .trailing)

            HStack(spacing: 8) {
                if !slot.isExisting {
                    Button {
                        if isSelected { checkedIDs.remove(slot.id) } else { checkedIDs.insert(slot.id) }
                    } label: {
                        Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(isSelected ? tint : theme.subtleText)
                    }
                    .buttonStyle(.plain)
                }

                Circle()
                    .fill(slot.isExisting ? theme.subtleText : tint)
                    .frame(width: 6.5, height: 6.5)

                Text(slot.title)
                    .font(.system(size: 12, weight: slot.isExisting ? .regular : .semibold))
                    .foregroundStyle(
                        slot.isExisting || !isSelected ? theme.secondaryText : theme.primaryText
                    )
                    .strikethrough(!slot.isExisting && !isSelected, color: theme.subtleText)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if let tag = slot.tag {
                    Text(tag)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(slot.isExisting ? theme.subtleText : tint)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2)
                        .background(
                            (slot.isExisting ? theme.pillBackground : tint.opacity(theme.isDark ? 0.16 : 0.12)),
                            in: Capsule()
                        )
                }
                if let dur = slot.durationText {
                    Text(dur)
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(theme.secondaryText)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(theme.pillBackground, in: Capsule())
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                slot.isExisting
                    ? theme.pillBackground.opacity(0.65)
                    : (isSelected ? tint.opacity(theme.isDark ? 0.18 : 0.12) : theme.pillBackground.opacity(0.4)),
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(
                        slot.isExisting
                            ? theme.hairline
                            : (isSelected ? tint.opacity(theme.isDark ? 0.45 : 0.35) : theme.hairline),
                        lineWidth: 1
                    )
            )
        }
    }
}

// MARK: - Concept 3A: Actionable Task Triage & Ownership Card

struct AgentGenUITasksCard: View {
    let data: AgentGenUITasksData
    let theme: AgentChatThemeState
    let handler: AgentGenUIActionHandler

    @State private var checkedIDs: Set<String> = []
    @State private var initialized = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(data.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(theme.primaryText)
                Spacer(minLength: 4)
                if let hint = data.hintBadge {
                    Text(hint)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(theme.subtleText)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(theme.pillBackground, in: Capsule())
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)

            Rectangle().fill(theme.hairline).frame(height: 1)

            VStack(spacing: 0) {
                ForEach(Array(data.items.enumerated()), id: \.element.id) { idx, row in
                    taskRowView(row)
                    if idx < data.items.count - 1 {
                        Rectangle()
                            .fill(theme.hairline.opacity(0.7))
                            .frame(height: 1)
                            .padding(.leading, 38)
                    }
                }
            }
        }
        .background(theme.surfaceCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(theme.rimGradient(), lineWidth: 1)
        )
        .onAppear {
            guard !initialized else { return }
            initialized = true
            if let saved = handler.persistedState.checkedTaskIDsByBlockID[data.id] {
                checkedIDs = Set(saved)
            } else {
                checkedIDs = Set(data.items.filter(\.isChecked).map(\.id))
            }
        }
    }

    private func taskRowView(_ row: AgentGenUITaskRow) -> some View {
        let isChecked = checkedIDs.contains(row.id)
        let dotColor = agentGenUIColor(hex: row.colorHex, fallbackTone: row.tone, theme: theme)
        let badgeColor = row.badgeTone.color(theme: theme)
        let createdUUIDStr = handler.persistedState.createdTaskIDsByRowID[row.id]
        let effectiveUUIDStr = createdUUIDStr ?? row.targetUUID
        let realUUID = effectiveUUIDStr.flatMap(UUID.init(uuidString:))

        return HStack(spacing: 8) {
            Button {
                let next = !isChecked
                if next { checkedIDs.insert(row.id) } else { checkedIDs.remove(row.id) }
                var updated = handler.persistedState
                updated.checkedTaskIDsByBlockID[data.id] = Array(checkedIDs).sorted()
                handler.onStateChange(updated)
                if let realUUID {
                    handler.onToggleTaskCompletion?(realUUID, next)
                }
            } label: {
                Image(systemName: isChecked ? "checkmark.square.fill" : "square")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(isChecked ? Color.accentColor : theme.subtleText)
            }
            .buttonStyle(.plain)

            Circle()
                .fill(dotColor)
                .frame(width: 6.5, height: 6.5)

            Button {
                if let realUUID {
                    handler.onRevealTask(realUUID)
                }
            } label: {
                Text(row.title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isChecked ? theme.secondaryText : theme.primaryText)
                    .strikethrough(isChecked, color: theme.subtleText)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .disabled(realUUID == nil)

            if let badge = row.badge {
                Text(badge)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(badgeColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(badgeColor.opacity(theme.isDark ? 0.16 : 0.13), in: Capsule())
                    .fixedSize()
            }

            if let duration = row.duration {
                Text(duration)
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(theme.secondaryText)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2.5)
                    .background(theme.pillBackground, in: Capsule())
                    .fixedSize()
            }

            if let createdUUID = createdUUIDStr.flatMap(UUID.init(uuidString:)) {
                Button {
                    handler.onRevealTask(createdUUID)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9, weight: .bold))
                        Text(Strings.AgentChat.genUIAddedToInbox)
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(theme.healthyGreen)
                    .padding(.horizontal, 7.5)
                    .padding(.vertical, 3.5)
                    .background(theme.healthyGreen.opacity(theme.isDark ? 0.16 : 0.13), in: Capsule())
                }
                .buttonStyle(.plain)
                .fixedSize()
            } else if realUUID == nil, let addInbox = handler.onAddInboxTask, row.actionLabel == nil {
                GenUIPillMicroButton(title: Strings.AgentChat.genUIAddToInbox, theme: theme, disabled: false) {
                    if let newID = addInbox(row.title) {
                        var updated = handler.persistedState
                        updated.createdTaskIDsByRowID[row.id] = newID.uuidString
                        handler.onStateChange(updated)
                    }
                }
            } else if let actionLabel = row.actionLabel {
                GenUIPillMicroButton(title: actionLabel, theme: theme, disabled: handler.isBusy && row.actionPrompt != nil) {
                    if let prompt = row.actionPrompt {
                        handler.onSendPrompt(prompt)
                    } else if let realUUID {
                        handler.onRevealTask(realUUID)
                    } else {
                        handler.onSendPrompt("\(actionLabel)：\(row.title)")
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

// MARK: - Concept 3B: Side-by-Side A/B Plan Comparison Cards

struct AgentGenUIOptionsGrid: View {
    let data: AgentGenUIOptionsData
    let theme: AgentChatThemeState
    let handler: AgentGenUIActionHandler

    @State private var chosenOptionID: String?
    @State private var hoveredOptionID: String?

    private var effectiveChosenID: String? {
        chosenOptionID ?? handler.persistedState.chosenOptionByBlockID[data.id]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title = data.title {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(theme.primaryText)
            }

            EqualHeightRowLayout(spacing: 10, minHeight: 136, minColumnWidth: 235) {
                ForEach(data.options) { option in
                    optionCard(option)
                }
            }
        }
    }

    private func optionCard(_ option: AgentGenUIOptionCard) -> some View {
        let isChosen = effectiveChosenID == option.id
        let isHovered = hoveredOptionID == option.id
        let isHighlighted = option.isRecommended || isChosen
        let badgeColor = option.badgeTone.color(theme: theme)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text(option.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.primaryText)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let badge = option.badge {
                    Text(badge)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(badgeColor)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(badgeColor.opacity(theme.isDark ? 0.18 : 0.14), in: Capsule())
                        .fixedSize()
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                ForEach(option.bullets) { bullet in
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: safeSFSymbol(bullet.icon))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(isHighlighted ? Color.accentColor : theme.subtleText)
                            .frame(width: 13)
                            .padding(.top, 2.5)
                        Text(bullet.text)
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            Spacer(minLength: 2)

            Button {
                chosenOptionID = option.id
                var updated = handler.persistedState
                updated.chosenOptionByBlockID[data.id] = option.id
                handler.onStateChange(updated)
                handler.onSendPrompt(option.replyPrompt)
            } label: {
                HStack(spacing: 5) {
                    if isChosen {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10.5, weight: .bold))
                    }
                    Text(option.buttonTitle)
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(isHighlighted ? Color.white : theme.primaryText)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .background(
                    isHighlighted
                        ? Color.accentColor.opacity(isHovered ? 0.96 : (theme.isDark ? 0.78 : 0.90))
                        : (isHovered ? theme.pillHoverBackground : theme.pillBackground),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(isHighlighted ? Color.accentColor.opacity(0.6) : theme.hairline, lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .disabled(handler.isBusy)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            isHighlighted
                ? Color.accentColor.opacity(isHovered ? 0.12 : (theme.isDark ? 0.09 : 0.06))
                : (isHovered ? theme.surfaceCardHover : theme.surfaceCard),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    isHighlighted
                        ? AnyShapeStyle(Color.accentColor.opacity(theme.isDark ? 0.55 : 0.45))
                        : AnyShapeStyle(theme.rimGradient(hovered: isHovered)),
                    lineWidth: isHighlighted ? 1.25 : 1
                )
        )
        .onHover { hovering in
            hoveredOptionID = hovering ? option.id : (hoveredOptionID == option.id ? nil : hoveredOptionID)
        }
    }

    private func safeSFSymbol(_ raw: String?) -> String {
        switch (raw ?? "").lowercased() {
        case "clock", "time": return "clock"
        case "calendar", "schedule": return "calendar"
        case "moon", "rest", "sleep": return "moon"
        case "bolt", "fast", "sprint": return "bolt"
        case "warning", "alert": return "exclamationmark.triangle"
        case "inbox", "tray": return "tray"
        case "check", "done": return "checkmark.circle"
        default: return "circle.fill"
        }
    }
}

// MARK: - Concept 3C: Material Revision & Change Diff Card

struct AgentGenUIDiffCard: View {
    let data: AgentGenUIDiffData
    let theme: AgentChatThemeState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text(data.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(theme.primaryText)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let badge = data.sourceBadge {
                    Text(badge)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(theme.subtleText)
                        .padding(.horizontal, 7.5)
                        .padding(.vertical, 2.5)
                        .background(theme.pillBackground, in: Capsule())
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)

            Rectangle().fill(theme.hairline).frame(height: 1)

            VStack(spacing: 0) {
                ForEach(Array(data.items.enumerated()), id: \.element.id) { idx, row in
                    diffRow(row)
                    if idx < data.items.count - 1 {
                        Rectangle()
                            .fill(theme.hairline.opacity(0.7))
                            .frame(height: 1)
                            .padding(.leading, 14)
                    }
                }
            }
        }
        .background(theme.surfaceCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(theme.rimGradient(), lineWidth: 1)
        )
    }

    private func diffRow(_ row: AgentGenUIDiffItem) -> some View {
        let (badgeLabel, tint): (String, Color) = {
            switch row.status {
            case .changed: return (Strings.AgentChat.genUIDiffChanged, Color.accentColor)
            case .kept: return (Strings.AgentChat.genUIDiffKept, theme.healthyGreen)
            case .pending: return (Strings.AgentChat.genUIDiffPending, theme.warningAccent)
            }
        }()

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(row.field)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.primaryText)
                Spacer(minLength: 4)
                if let source = row.source {
                    Text(source)
                        .font(.system(size: 10))
                        .foregroundStyle(theme.subtleText)
                        .lineLimit(1)
                }
                Text(badgeLabel)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(tint)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(tint.opacity(theme.isDark ? 0.16 : 0.13), in: Capsule())
                    .fixedSize()
            }

            HStack(alignment: .top, spacing: 6) {
                if let before = row.before, row.status == .changed {
                    Text(before)
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.subtleText)
                        .strikethrough(true, color: theme.subtleText)
                        .padding(.top, 0.5)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(tint)
                        .padding(.top, 3)
                }
                if let after = row.after {
                    Text(after)
                        .font(.system(size: 12, weight: row.status == .changed ? .semibold : .regular))
                        .foregroundStyle(row.status == .pending ? theme.warningAccent : theme.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let before = row.before {
                    Text(before)
                        .font(.system(size: 12))
                        .foregroundStyle(theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

// MARK: - Supporting Callout & Quick Action Pills

private struct GenUIPillMicroButton: View {
    let title: String
    let theme: AgentChatThemeState
    var disabled: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(isHovered ? theme.primaryText : theme.secondaryText)
                .padding(.horizontal, 8.5)
                .padding(.vertical, 3.5)
                .background(isHovered ? theme.pillHoverBackground : theme.pillBackground, in: Capsule())
                .overlay(Capsule().strokeBorder(theme.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { isHovered = $0 }
        .fixedSize()
    }
}

struct AgentGenUICalloutCard: View {
    let data: AgentGenUICalloutData
    let theme: AgentChatThemeState

    var body: some View {
        let tint = data.tone.color(theme: theme)
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: iconName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                if let title = data.title {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(theme.primaryText)
                }
                Text(data.message)
                    .font(.system(size: 12))
                    .foregroundStyle(theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(tint.opacity(theme.isDark ? 0.12 : 0.10), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(tint.opacity(theme.isDark ? 0.34 : 0.30), lineWidth: 1)
        )
    }

    private var iconName: String {
        switch data.tone {
        case .amber, .red: return "exclamationmark.triangle.fill"
        case .green: return "checkmark.circle.fill"
        default: return "sparkles"
        }
    }
}

struct AgentGenUIActionsRow: View {
    let data: AgentGenUIActionsData
    let theme: AgentChatThemeState
    let handler: AgentGenUIActionHandler

    @State private var hoveredID: String?

    var body: some View {
        FlowWrapHStack(spacing: 7) {
            ForEach(data.items) { action in
                let isHovered = hoveredID == action.id
                Button {
                    if let periodRaw = action.openAnalyticsPeriod {
                        handler.onOpenAnalytics(AnalyticsPeriod(rawValue: periodRaw) ?? .week)
                    } else if let prompt = action.prompt {
                        handler.onSendPrompt(prompt)
                    }
                } label: {
                    Text(action.title)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(theme.primaryText)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(
                            isHovered ? theme.pillHoverBackground : theme.pillBackground,
                            in: Capsule()
                        )
                        .overlay(
                            Capsule().strokeBorder(
                                isHovered ? theme.elevatedHairline : theme.hairline,
                                lineWidth: 1
                            )
                        )
                }
                .buttonStyle(.plain)
                .disabled(handler.isBusy && action.openAnalyticsPeriod == nil)
                .onHover { hovering in
                    hoveredID = hovering ? action.id : (hoveredID == action.id ? nil : hoveredID)
                }
            }
        }
    }
}
