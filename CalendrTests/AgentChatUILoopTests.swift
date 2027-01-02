//
//  AgentChatUILoopTests.swift
//  CalendrTests
//
//  Regression tests for AgentChat UI hangs, Markdown ReDoS/quadratic parsing,
//  composer scroll-bar oscillation, idle ProgressView churn, EqualHeightRowLayout
//  non-finite guards, quota ID deduplication & probe timeout cleanup, and
//  TimeZonePicker caching.
//

import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Calendr

struct AgentChatUILoopTests {

    // MARK: - 1. AgentInlineMarkdown Linear-Time & Huge-Line Fallback

    @Test func testInlineMarkdownAdversarialInputsCompleteFast() {
        let cases: [(name: String, input: String)] = [
            ("stars_plus_backticks", String(repeating: "*a ", count: 100) + String(repeating: "`", count: 1000)),
            ("many_unclosed_stars", String(repeating: "*a ", count: 3000)),
            ("many_unclosed_brackets", String(repeating: "[", count: 6000)),
            ("many_unclosed_link_parens", String(repeating: "[a](", count: 3000)),
            ("many_unclosed_bold", String(repeating: "**a ", count: 3000)),
            ("many_unclosed_strike", String(repeating: "~~a ", count: 3000)),
            ("many_unclosed_underscores", String(repeating: "_a ", count: 3000)),
            ("many_unclosed_double_underscores", String(repeating: "__a ", count: 3000)),
            ("many_unclosed_backtick_runs", (1...80).map { String(repeating: "`", count: $0) + "a " }.joined()),
            ("32kb_single_line", String(repeating: "*a ", count: 11_000))
        ]

        for (name, input) in cases {
            let start = CFAbsoluteTimeGetCurrent()
            let attr = AgentInlineMarkdown.attributedString(input, fontSize: 13, isDark: true)
            let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
            #expect(
                elapsedMs < 50.0,
                "Inline markdown case '\(name)' took \(elapsedMs)ms (expected < 50ms)"
            )
            #expect(!attr.characters.isEmpty, "Case '\(name)' should preserve text content")
        }
    }

    @Test func testInlineMarkdownPreservesValidFormattingBesideUnclosedDelimiters() {
        // Inline code before an unclosed backtick inside an unclosed ** must still format.
        let codeInput = "**a `code` and ` unclosed"
        let codeAttr = AgentInlineMarkdown.attributedString(codeInput, fontSize: 13, isDark: true)
        let codePlain = String(codeAttr.characters)
        #expect(codePlain.contains("code"))
        #expect(codePlain.contains("and ` unclosed"))

        // Nested unclosed `[` before a valid Markdown link must still linkify the valid link.
        let linkInput = "[ [ [Margin](https://margin.app)"
        let linkAttr = AgentInlineMarkdown.attributedString(linkInput, fontSize: 13, isDark: false)
        let links = linkAttr.runs.compactMap(\.link).map(\.absoluteString)
        #expect(links == ["https://margin.app"])

        // Unclosed `*` on line 1 must not suppress valid `*italic*` on line 2.
        let multiLine = "*unclosed line 1\n*italic line 2*"
        let multiPlain = AgentInlineMarkdown.plainText(multiLine)
        #expect(multiPlain == "*unclosed line 1\nitalic line 2")

        // Heading trailing-hash stripping must stay linear on long whitespace runs.
        let longHeading = "# a" + String(repeating: " ", count: 10_000) + "b"
        let start = CFAbsoluteTimeGetCurrent()
        let blocks = AgentMarkdownParser.parse(longHeading, isStreaming: false)
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        #expect(elapsedMs < 50.0)
        #expect(blocks.count == 1)
    }

    // MARK: - 2. Unclosed margin-ui Fence Streaming vs Settled + Cache Isolation

    @Test func testUnclosedMarginUIFenceRespectsIsStreamingFlagAndCache() {
        let unclosed = """
        Summary text:

        ```margin-ui
        {"type":"metrics","items":[{"label":"Focus"
        """

        let streamingBlocks = AgentMarkdownParser.parse(unclosed, isStreaming: true)
        #expect(streamingBlocks.count == 2)
        if case .genUILoading = streamingBlocks[1] {
            // Expected while actively streaming.
        } else {
            Issue.record("Expected .genUILoading when isStreaming == true, got \(streamingBlocks[1])")
        }

        // Calling with isStreaming == false right after must NOT hit a stale .genUILoading cache entry.
        let settledBlocks = AgentMarkdownParser.parse(unclosed, isStreaming: false)
        #expect(settledBlocks.count == 2)
        if case .codeBlock(_, let lang, let code) = settledBlocks[1] {
            #expect(lang == "margin-ui")
            #expect(code.contains("\"metrics\""))
        } else {
            Issue.record("Expected .codeBlock when isStreaming == false, got \(settledBlocks[1])")
        }
    }

    @Test @MainActor func testAgentMarkdownViewEquatableIncludesIsStreamingAndSkipsSettledSpinner() {
        let theme = AgentChatThemeState(isDark: true, appearance: .liquidGlass, glassOpacity: 35)
        let v1 = theme.version
        let settledView = AgentMarkdownView(text: "```margin-ui\n{", theme: theme, themeVersion: v1, isStreaming: false)
        let streamingView = AgentMarkdownView(text: "```margin-ui\n{", theme: theme, themeVersion: v1, isStreaming: true)
        #expect(settledView != streamingView)

        let hosting = NSHostingView(rootView: settledView)
        hosting.frame = NSRect(x: 0, y: 0, width: 400, height: 200)
        hosting.layoutSubtreeIfNeeded()
        #expect(Self.findProgressIndicators(in: hosting).isEmpty)
    }

    // MARK: - 3. AutoSizingComposerScrollView Overlay Style & Layout Settlement

    @Test @MainActor func testAutoSizingComposerScrollViewOverlayAndNoOscillation() {
        let scrollView = AutoSizingComposerScrollView(frame: NSRect(x: 0, y: 0, width: 280, height: 48))
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.borderType = .noBorder

        // Scroller style must remain .overlay even if AppKit/caller tries to force .legacy.
        #expect(scrollView.scrollerStyle == .overlay)
        scrollView.scrollerStyle = .legacy
        #expect(scrollView.scrollerStyle == .overlay)

        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 280, height: 80))
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.minSize = NSSize(width: 0, height: 80)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.string = "Hello world wrapping across multiple lines when the composer shrinks to narrow widths."
        scrollView.documentView = textView

        var widthChangeCallbacks = 0
        scrollView.onLayoutWidthChange = { widthChangeCallbacks += 1 }

        // Transition across narrow, wide, and height-shrinking frames.
        for frame in [
            NSRect(x: 0, y: 0, width: 220, height: 48),
            NSRect(x: 0, y: 0, width: 220, height: 32),
            NSRect(x: 0, y: 0, width: 340, height: 32),
            NSRect(x: 0, y: 0, width: 180, height: 64),
            NSRect(x: 0, y: 0, width: 180, height: 34)
        ] {
            scrollView.frame = frame
            scrollView.layoutSubtreeIfNeeded()
            #expect(abs(textView.minSize.height - max(frame.height, 32)) <= 0.5)
            #expect(abs(scrollView.contentSize.width - frame.width) <= 0.5)
        }

        // Repeated layouts at a fixed width must settle cleanly with zero additional callbacks.
        let countAfterTransitions = widthChangeCallbacks
        for _ in 0..<10 {
            scrollView.needsLayout = true
            scrollView.layoutSubtreeIfNeeded()
        }
        #expect(widthChangeCallbacks == countAfterTransitions)
        #expect(countAfterTransitions <= 4)
    }

    // MARK: - 4. Idle Trace/Tool Cards Never Mount ProgressView When !isLive

    @Test @MainActor func testHistoricalRunningToolStepsDoNotMountProgressIndicator() {
        let theme = AgentChatThemeState(isDark: true, appearance: .liquidGlass, glassOpacity: 35)
        var toolItem = ChatMessageItem.tools(firstLabel: "Read file", provider: .claude, at: Date())
        toolItem.toolSteps = [
            ChatToolStep(id: "stale-1", title: "Read file", status: .running)
        ]

        let traceHosting = NSHostingView(
            rootView: AgentTurnTraceCardView(
                items: [toolItem],
                isLive: false,
                theme: theme,
                themeVersion: theme.version
            )
        )
        traceHosting.frame = NSRect(x: 0, y: 0, width: 420, height: 120)
        traceHosting.layoutSubtreeIfNeeded()
        #expect(Self.findProgressIndicators(in: traceHosting).isEmpty)

        let toolHosting = NSHostingView(
            rootView: ToolStepsCardView(item: toolItem, isLive: false, theme: theme)
        )
        toolHosting.frame = NSRect(x: 0, y: 0, width: 420, height: 120)
        toolHosting.layoutSubtreeIfNeeded()
        #expect(Self.findProgressIndicators(in: toolHosting).isEmpty)
    }

    // MARK: - 5. EqualHeightRowLayout Non-Finite & Zero Width Guards

    @Test @MainActor func testEqualHeightRowLayoutHandlesNonFiniteAndZeroWidths() {
        let layout = EqualHeightRowLayout(spacing: 10, minHeight: 82, minColumnWidth: 155)
        #expect(layout.columnCount(for: .nan, subviewCount: 3) == 1)
        #expect(layout.columnCount(for: .infinity, subviewCount: 3) == 1)
        #expect(layout.columnCount(for: -.infinity, subviewCount: 3) == 1)
        #expect(layout.columnCount(for: 0, subviewCount: 3) == 1)
        #expect(layout.columnCount(for: -50, subviewCount: 3) == 1)
        #expect(layout.columnCount(for: .greatestFiniteMagnitude, subviewCount: 3) == 3)
        #expect(layout.columnCount(for: 520, subviewCount: 3) == 3)
        #expect(layout.columnCount(for: 200, subviewCount: 3) == 1)

        // Verify non-finite spacing / minColumnWidth also never trap.
        let weirdLayout = EqualHeightRowLayout(spacing: .nan, minHeight: .infinity, minColumnWidth: .nan)
        #expect(weirdLayout.columnCount(for: 400, subviewCount: 3) >= 1)

        // Verify SwiftUI hosting at zero width does not trap.
        let theme = AgentChatThemeState(isDark: true, appearance: .liquidGlass, glassOpacity: 35)
        let metrics = AgentGenUIMetricsData(items: [
            AgentGenUIMetricItem(id: "m1", label: "Focus", value: "2h"),
            AgentGenUIMetricItem(id: "m2", label: "Planned", value: "3h")
        ])
        let hosting = NSHostingView(rootView: AgentGenUIMetricsRow(data: metrics, theme: theme))
        hosting.frame = NSRect(x: 0, y: 0, width: 0, height: 0)
        hosting.layoutSubtreeIfNeeded()
        hosting.frame = NSRect(x: 0, y: 0, width: 420, height: 120)
        hosting.layoutSubtreeIfNeeded()
    }

    // MARK: - 6. AgentQuotaWindow ID Deduplication & Probe Hardening

    @Test func testQuotaWindowParsingDeduplicatesIDsOnDuplicateOrMissingDurations() {
        // Codex: both primary and secondary missing windowDurationMins map to "week" bucket.
        let codexLimits: [String: JSONValue] = [
            "primary": .object(["usedPercent": .double(20)]),
            "secondary": .object(["usedPercent": .double(55)])
        ]
        let codexWins = AgentQuotaMath.parseCodexRateLimits(codexLimits)
        #expect(codexWins.count == 2)
        #expect(Set(codexWins.map(\.id)).count == 2)

        // Claude: duplicate lines for the same scope must still yield unique IDs.
        let claudeRaw = """
        Current session: 10% used
        Current session: 20% used
        Current week (Opus): 30% used
        Current week (Opus): 40% used
        """
        let claudeWins = AgentQuotaMath.parseClaudeUsage(claudeRaw)
        #expect(claudeWins.count == 4)
        #expect(Set(claudeWins.map(\.id)).count == 4)

        // Antigravity: duplicate 5-hour rows in the same model group must yield unique IDs.
        let agyRaw = """
        Gemini\t5-hour\t80%
        Gemini\t5-hour\t75%
        Gemini\tWeekly\t60%
        """
        let agyWins = AgentQuotaMath.parseAntigravityUsage(agyRaw)["Gemini"] ?? []
        #expect(agyWins.count == 3)
        #expect(Set(agyWins.map(\.id)).count == 3)
    }

    @Test func testQuickCommandKillsProcessGroupOnTimeoutAndCapsOutput() async {
        // Spawn a shell that forks a background grandchild inheriting stdout/stderr.
        // Without POSIX_SPAWN_SETPGROUP + kill(-pid), the pipe reader would block for 30s.
        // Capture elapsed time on the worker thread before resuming so cooperative-pool
        // contention across parallel test suites never masks or inflates kill latency.
        let (timedOut, timeoutElapsed): (String?, TimeInterval) = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let timeoutStart = CFAbsoluteTimeGetCurrent()
                let output = AgentQuotaQuickProbe.runQuickCommandSync(
                    executablePath: "/bin/sh",
                    arguments: ["-c", "sleep 30 & wait"],
                    env: ["PATH": "/usr/bin:/bin"],
                    timeoutSeconds: 0.25,
                    maxOutputBytes: 1_048_576
                )
                continuation.resume(returning: (output, CFAbsoluteTimeGetCurrent() - timeoutStart))
            }
        }
        #expect(timedOut == nil)
        #expect(timeoutElapsed < 3.0, "Timed-out command with grandchild should return promptly, took \(timeoutElapsed)s")

        // Verify stdout byte cap works without deadlocking on larger output.
        let capped = await AgentQuotaQuickProbe.runQuickCommand(
            executablePath: "/bin/sh",
            arguments: ["-c", "head -c 4096 /dev/zero | tr '\\0' 'A'"],
            env: ["PATH": "/usr/bin:/bin"],
            timeoutSeconds: 3.0,
            maxOutputBytes: 512
        )
        #expect(capped?.utf8.count == 512)
    }

    // MARK: - 7. TimeZonePicker Caching & Equatable Short-Circuit

    @Test func testTimeZoneOptionsCachingAndPickerEquatable() {
        TimeZone.resetOptionsCache()
        let winter = Date.make(year: 2026, month: 1, day: 1, hour: 12)
        let sameBucket = Date.make(year: 2026, month: 1, day: 1, hour: 12, minute: 5)
        let summer = Date.make(year: 2026, month: 8, day: 1, hour: 12)

        let snap1 = TimeZone.cachedOptionsSnapshot(for: winter)
        let snap2 = TimeZone.cachedOptionsSnapshot(for: sameBucket)
        let snapSummer = TimeZone.cachedOptionsSnapshot(for: summer)

        #expect(snap1 == snap2)
        #expect(snap1.cacheID == snap2.cacheID)
        #expect(snap1 != snapSummer)
        #expect(snap1.options.count == TimeZone.options(for: winter).count)

        let nyWinter = snap1.options.first { $0.identifier == "America/New_York" }
        let nySummer = snapSummer.options.first { $0.identifier == "America/New_York" }
        #expect(nyWinter?.displayName == "(GMT-05:00) America/New_York")
        #expect(nySummer?.displayName == "(GMT-04:00) America/New_York")

        // Repeated cached lookups across keystrokes must stay sub-millisecond in aggregate.
        let start = CFAbsoluteTimeGetCurrent()
        for _ in 0..<100 {
            let hit = TimeZone.cachedOptionsSnapshot(for: winter)
            #expect(hit.cacheID == snap1.cacheID)
        }
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        #expect(elapsedMs < 20.0, "100 cached timezone lookups should be near-instant, took \(elapsedMs)ms")

        // TimeZonePickerContent Equatable skips body diffing when selection & snapshot match.
        let a = TimeZonePickerContent(selectedIdentifier: "UTC", snapshot: snap1, onSelect: { _ in })
        let b = TimeZonePickerContent(selectedIdentifier: "UTC", snapshot: snap2, onSelect: { _ in })
        let c = TimeZonePickerContent(selectedIdentifier: "America/New_York", snapshot: snap1, onSelect: { _ in })
        #expect(a == b)
        #expect(a != c)
    }

    // MARK: - Helpers

    @MainActor
    private static func findProgressIndicators(in view: NSView) -> [NSProgressIndicator] {
        var result: [NSProgressIndicator] = []
        if let indicator = view as? NSProgressIndicator {
            result.append(indicator)
        }
        for subview in view.subviews {
            result.append(contentsOf: findProgressIndicators(in: subview))
        }
        return result
    }
}
