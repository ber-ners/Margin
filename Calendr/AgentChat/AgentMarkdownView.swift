//
//  AgentMarkdownView.swift
//  Calendr
//
//  Pure native SwiftUI block-level Markdown renderer for Margin's built-in AI chat.
//  Supports headings, fenced code blocks (language bar + one-click copy), GFM pipe
//  tables, nested bullet/ordered lists, blockquotes (with copy), dividers, inline
//  formatting, and clickable web & local file links — zero WebView.
//  Public macOS APIs only.
//

import AppKit
import SwiftUI

// MARK: - Block AST & Parser

struct AgentMarkdownListItem: Equatable, Identifiable, Sendable {
    let id: Int
    let indentLevel: Int
    let marker: String
    let text: String
    let checkboxState: Bool?

    init(id: Int, indentLevel: Int, marker: String, text: String, checkboxState: Bool? = nil) {
        self.id = id
        self.indentLevel = indentLevel
        self.marker = marker
        self.text = text
        self.checkboxState = checkboxState
    }
}

enum AgentMarkdownBlock: Equatable, Identifiable, Sendable {
    case heading(id: Int, level: Int, text: String)
    case paragraph(id: Int, text: String)
    case codeBlock(id: Int, language: String?, code: String)
    case table(id: Int, headers: [String], rows: [[String]])
    case list(id: Int, items: [AgentMarkdownListItem])
    case blockquote(id: Int, text: String)
    case divider(id: Int)
    case genUI(id: Int, blocks: [AgentGenUIBlock])
    case genUILoading(id: Int)

    var id: Int {
        switch self {
        case .heading(let id, _, _),
             .paragraph(let id, _),
             .codeBlock(let id, _, _),
             .table(let id, _, _),
             .list(let id, _),
             .blockquote(let id, _),
             .divider(let id),
             .genUI(let id, _),
             .genUILoading(let id):
            return id
        }
    }
}

enum AgentMarkdownParser {

    private final class BlockCacheBox: NSObject {
        let blocks: [AgentMarkdownBlock]
        init(_ blocks: [AgentMarkdownBlock]) { self.blocks = blocks }
    }

    private static let settledBlockCache: NSCache<NSString, BlockCacheBox> = {
        let cache = NSCache<NSString, BlockCacheBox>()
        cache.countLimit = 256
        return cache
    }()

    private static let streamingBlockCache: NSCache<NSString, BlockCacheBox> = {
        let cache = NSCache<NSString, BlockCacheBox>()
        cache.countLimit = 64
        return cache
    }()

    static func parse(_ source: String, isStreaming: Bool = true) -> [AgentMarkdownBlock] {
        let cache = isStreaming ? streamingBlockCache : settledBlockCache
        let cacheKey = source as NSString
        if source.count <= 65_536, let cached = cache.object(forKey: cacheKey) {
            return cached.blocks
        }
        let normalized = source.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var blocks: [AgentMarkdownBlock] = []
        var nextID = 0
        func takeID() -> Int { defer { nextID += 1 }; return nextID }

        var i = 0
        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                i += 1
                continue
            }

            // 1. Fenced code block (``` or ~~~) — including declarative ```margin-ui GenUI blocks
            if let fence = openingFence(trimmed) {
                let lang = fence.language.isEmpty ? nil : fence.language
                var codeLines: [String] = []
                var isClosed = false
                i += 1
                while i < lines.count {
                    let cur = lines[i]
                    if isClosingFence(cur.trimmingCharacters(in: .whitespaces), marker: fence.marker, minCount: fence.count) {
                        isClosed = true
                        i += 1
                        break
                    }
                    codeLines.append(cur)
                    i += 1
                }
                let rawBody = codeLines.joined(separator: "\n")
                if AgentGenUIParser.isGenUILanguage(lang) {
                    if !isClosed {
                        if isStreaming {
                            blocks.append(.genUILoading(id: takeID()))
                        } else {
                            blocks.append(.codeBlock(id: takeID(), language: lang, code: rawBody))
                        }
                    } else {
                        let parsed = AgentGenUIParser.parseBlocks(from: rawBody)
                        if !parsed.isEmpty {
                            blocks.append(.genUI(id: takeID(), blocks: parsed))
                        }
                    }
                } else {
                    blocks.append(.codeBlock(id: takeID(), language: lang, code: rawBody))
                }
                continue
            }

            // 2. Thematic break / horizontal rule
            if isHorizontalRule(trimmed) {
                blocks.append(.divider(id: takeID()))
                i += 1
                continue
            }

            // 3. ATX Heading (#, ##, ###, ####, ...)
            if let (level, text) = parseHeading(trimmed) {
                blocks.append(.heading(id: takeID(), level: min(level, 4), text: text))
                i += 1
                continue
            }

            // 4. GFM Pipe Table (header line + separator line with ---)
            if i + 1 < lines.count,
               line.contains("|"),
               isTableSeparator(lines[i + 1]) {
                let headers = splitTableRow(line)
                var rows: [[String]] = []
                i += 2
                while i < lines.count {
                    let rowLine = lines[i]
                    let rowTrim = rowLine.trimmingCharacters(in: .whitespaces)
                    if rowTrim.isEmpty || !rowLine.contains("|") { break }
                    rows.append(splitTableRow(rowLine))
                    i += 1
                }
                if !headers.isEmpty {
                    blocks.append(.table(id: takeID(), headers: headers, rows: rows))
                    continue
                }
            }

            // 5. Blockquote (> ...)
            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while i < lines.count {
                    let qt = lines[i].trimmingCharacters(in: .whitespaces)
                    guard qt.hasPrefix(">") else { break }
                    var stripped = String(qt.dropFirst())
                    if stripped.hasPrefix(" ") { stripped.removeFirst() }
                    quoteLines.append(stripped)
                    i += 1
                }
                blocks.append(.blockquote(id: takeID(), text: quoteLines.joined(separator: "\n")))
                continue
            }

            // 6. Bullet or Ordered list (supporting indentation levels)
            if parseListItem(line) != nil {
                var items: [AgentMarkdownListItem] = []
                var itemID = 0
                while i < lines.count {
                    if let parsed = parseListItem(lines[i]) {
                        items.append(AgentMarkdownListItem(
                            id: itemID,
                            indentLevel: parsed.indentLevel,
                            marker: parsed.marker,
                            text: parsed.text,
                            checkboxState: parsed.checkboxState
                        ))
                        itemID += 1
                        i += 1
                    } else if lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                        // Allow single blank line only if next non-empty line continues the list.
                        if i + 1 < lines.count, parseListItem(lines[i + 1]) != nil {
                            i += 1
                        } else {
                            break
                        }
                    } else if (lines[i].hasPrefix("  ") || lines[i].hasPrefix("\t")), !items.isEmpty {
                        // Continuation line of previous list item.
                        let cont = lines[i].trimmingCharacters(in: .whitespaces)
                        let prev = items[items.count - 1]
                        items[items.count - 1] = AgentMarkdownListItem(
                            id: prev.id,
                            indentLevel: prev.indentLevel,
                            marker: prev.marker,
                            text: prev.text + "\n" + cont,
                            checkboxState: prev.checkboxState
                        )
                        i += 1
                    } else {
                        break
                    }
                }
                blocks.append(.list(id: takeID(), items: items))
                continue
            }

            // 7. Paragraph (accumulate until blank line or start of another block)
            var paraLines: [String] = []
            while i < lines.count {
                let cur = lines[i]
                let curTrim = cur.trimmingCharacters(in: .whitespaces)
                if curTrim.isEmpty { break }
                if !paraLines.isEmpty {
                    if openingFence(curTrim) != nil
                        || isHorizontalRule(curTrim)
                        || parseHeading(curTrim) != nil
                        || curTrim.hasPrefix(">")
                        || parseListItem(cur) != nil
                        || (i + 1 < lines.count && cur.contains("|") && isTableSeparator(lines[i + 1])) {
                        break
                    }
                }
                paraLines.append(cur)
                i += 1
            }
            blocks.append(.paragraph(id: takeID(), text: paraLines.joined(separator: "\n")))
        }

        if source.count <= 65_536 {
            cache.setObject(BlockCacheBox(blocks), forKey: cacheKey)
        }
        return blocks
    }

    // MARK: - Line Matchers

    private static func openingFence(_ trimmed: String) -> (marker: Character, count: Int, language: String)? {
        guard let first = trimmed.first, first == "`" || first == "~" else { return nil }
        var count = 0
        for ch in trimmed {
            if ch == first { count += 1 } else { break }
        }
        guard count >= 3 else { return nil }
        let rest = String(trimmed.dropFirst(count)).trimmingCharacters(in: .whitespaces)
        // Backtick info string cannot contain backticks (prevents inline ```foo``` false positives).
        if first == "`", rest.contains("`") { return nil }
        let lang = rest.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
        return (first, count, lang)
    }

    private static func isClosingFence(_ trimmed: String, marker: Character, minCount: Int) -> Bool {
        guard trimmed.count >= minCount else { return false }
        return trimmed.allSatisfy { $0 == marker }
    }

    private static func isHorizontalRule(_ trimmed: String) -> Bool {
        let stripped = trimmed.replacingOccurrences(of: " ", with: "")
        guard stripped.count >= 3 else { return false }
        return stripped.allSatisfy { $0 == "-" }
            || stripped.allSatisfy { $0 == "*" }
            || stripped.allSatisfy { $0 == "_" }
    }

    private static func parseHeading(_ trimmed: String) -> (Int, String)? {
        var hashes = 0
        for ch in trimmed {
            if ch == "#" { hashes += 1 } else { break }
        }
        guard (1...6).contains(hashes) else { return nil }
        let rest = trimmed.dropFirst(hashes)
        guard rest.first == " " || rest.first == "\t" else { return nil }
        var title = rest.trimmingCharacters(in: .whitespaces)
        let withoutTrailingHashes = title.reversed().drop(while: { $0 == "#" })
        if withoutTrailingHashes.count < title.count {
            let candidate = String(withoutTrailingHashes.reversed())
            if candidate.isEmpty || candidate.last?.isWhitespace == true {
                title = candidate.trimmingCharacters(in: .whitespaces)
            }
        }
        guard !title.isEmpty else { return nil }
        return (hashes, title)
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("|"), trimmed.contains("-") else { return false }
        let cells = splitTableRow(trimmed)
        guard !cells.isEmpty else { return false }
        return cells.allSatisfy { cell in
            let s = cell.trimmingCharacters(in: .whitespaces)
            guard !s.isEmpty else { return false }
            let core = s.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
            return core.count >= 2 && core.allSatisfy { $0 == "-" }
        }
    }

    private static func splitTableRow(_ line: String) -> [String] {
        var s = line.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("|") { s.removeFirst() }
        if s.hasSuffix("|") && !s.hasSuffix("\\|") { s.removeLast() }
        var cells: [String] = []
        var current = ""
        let chars = Array(s)
        var i = 0
        while i < chars.count {
            if chars[i] == "\\", i + 1 < chars.count, chars[i + 1] == "|" {
                current.append("|")
                i += 2
                continue
            }
            if chars[i] == "|" {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current.removeAll(keepingCapacity: true)
            } else {
                current.append(chars[i])
            }
            i += 1
        }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }

    private static func parseListItem(_ line: String) -> (indentLevel: Int, marker: String, text: String, checkboxState: Bool?)? {
        var spaces = 0
        for ch in line {
            if ch == " " { spaces += 1 }
            else if ch == "\t" { spaces += 2 }
            else { break }
        }
        let rest = line.dropFirst(line.prefix(while: { $0 == " " || $0 == "\t" }).count)
        guard !rest.isEmpty else { return nil }

        // Bullet list: -, *, + (including GFM task list `- [x] ` / `- [ ] `)
        if let first = rest.first, (first == "-" || first == "*" || first == "+") {
            let after = rest.dropFirst()
            if after.first == " " || after.first == "\t" {
                let text = after.trimmingCharacters(in: .whitespaces)
                if !text.isEmpty {
                    let level = min(spaces / 2, 4)
                    if text.hasPrefix("[x] ") || text.hasPrefix("[X] ") {
                        let body = String(text.dropFirst(4)).trimmingCharacters(in: .whitespaces)
                        if !body.isEmpty { return (level, "✓", body, true) }
                    } else if text.hasPrefix("[ ] ") {
                        let body = String(text.dropFirst(4)).trimmingCharacters(in: .whitespaces)
                        if !body.isEmpty { return (level, "○", body, false) }
                    }
                    return (level, "•", text, nil)
                }
            }
        }

        // Ordered list: 1. or 1)
        let digits = rest.prefix(while: \.isNumber)
        if !digits.isEmpty, digits.count <= 3 {
            let afterDigits = rest.dropFirst(digits.count)
            if let punct = afterDigits.first, (punct == "." || punct == ")") {
                let afterPunct = afterDigits.dropFirst()
                if afterPunct.first == " " || afterPunct.first == "\t" {
                    let text = afterPunct.trimmingCharacters(in: .whitespaces)
                    if !text.isEmpty {
                        return (min(spaces / 2, 4), "\(digits).", text, nil)
                    }
                }
            }
        }

        return nil
    }
}

// MARK: - Native Inline Markdown Renderer (CJK-Safe)

enum AgentInlineMarkdown {
    private struct InlineStyle {
        var bold: Bool = false
        var italic: Bool = false
        var strikethrough: Bool = false
    }

    private final class InlineCacheBox: NSObject {
        let attributed: AttributedString
        init(_ attributed: AttributedString) { self.attributed = attributed }
    }

    private static let inlineCache: NSCache<NSString, InlineCacheBox> = {
        let cache = NSCache<NSString, InlineCacheBox>()
        cache.countLimit = 512
        return cache
    }()

    static func plainText(_ raw: String) -> String {
        String(attributedString(raw, fontSize: 12, baseWeight: .regular, isDark: true).characters)
    }

    private static let maxInlineParseLength = 16_384

    /// Parses inline Markdown (`**bold**`, `__bold__`, `*italic*`, `_italic_`, `***bold italic***`,
    /// `` `code` ``, `~~strike~~`, `[label](url)`, bare `https://...`, and backslash escapes)
    /// without CommonMark's CJK punctuation-flanking bug (e.g. `任务**「标题」**完成`).
    static func attributedString(
        _ raw: String,
        fontSize: CGFloat,
        baseWeight: Font.Weight = .regular,
        isDark: Bool
    ) -> AttributedString {
        let baseStyle = InlineStyle(bold: baseWeight == .semibold || baseWeight == .bold)
        // Safe O(1)-guard plain-text fallback for excessively long single inline paragraphs
        // so huge pasted/streamed lines never stall @MainActor.
        if raw.utf8.count > maxInlineParseLength && raw.count > maxInlineParseLength {
            return styledChunk(raw, style: baseStyle, fontSize: fontSize, baseWeight: baseWeight)
        }
        let cacheKey = "\(isDark ? 1 : 0)|\(Int((fontSize * 10).rounded()))|\(String(describing: baseWeight))|\(raw)" as NSString
        if let cached = inlineCache.object(forKey: cacheKey) {
            return cached.attributed
        }
        var result = AttributedString()
        parseSpan(
            raw,
            style: baseStyle,
            fontSize: fontSize,
            baseWeight: baseWeight,
            isDark: isDark,
            into: &result
        )
        inlineCache.setObject(InlineCacheBox(result), forKey: cacheKey)
        return result
    }

    static func isSafeExternalURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        switch scheme {
        case "http", "https":
            guard let host = url.host, !host.isEmpty else { return false }
            return true
        case "mailto":
            let resource = url.absoluteString.dropFirst("mailto:".count)
            return !resource.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        default:
            return false
        }
    }

    static func safeExternalURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), isSafeExternalURL(url) else { return nil }
        return url
    }

    private static let maxParseDepth = 16
    private static let maxDelimiterLookahead = 4096

    private enum DelimiterSlot {
        case tripleStar
        case doubleStar
        case doubleUnderscore
        case doubleTilde
        case singleStar
        case singleUnderscore
    }

    /// Per-span linear-time scan memoization guaranteeing O(n) worst-case parsing
    /// on adversarial unclosed `*`, `**`, `***`, `_`, `__`, `~~`, `` ` ``, `[`, and `(`.
    private struct SpanScanState {
        struct EmptyRange {
            var from: Int
            var to: Int
        }

        private var noTripleStar: EmptyRange?
        private var noDoubleStar: EmptyRange?
        private var noDoubleUnderscore: EmptyRange?
        private var noDoubleTilde: EmptyRange?
        private var noSingleStar: EmptyRange?
        private var noSingleUnderscore: EmptyRange?
        private var hasTickIndex = false
        private var tickRunsByLength: [Int: [Int]] = [:]

        private var linkIndexStart = 0
        private var linkIndexEnd = 0
        private(set) var bracketMatches: [Int: Int] = [:]
        private(set) var parenMatches: [Int: Int] = [:]

        func emptyRange(for slot: DelimiterSlot) -> EmptyRange? {
            switch slot {
            case .tripleStar: return noTripleStar
            case .doubleStar: return noDoubleStar
            case .doubleUnderscore: return noDoubleUnderscore
            case .doubleTilde: return noDoubleTilde
            case .singleStar: return noSingleStar
            case .singleUnderscore: return noSingleUnderscore
            }
        }

        mutating func recordNoDelimiter(_ slot: DelimiterSlot, from start: Int, to end: Int) {
            guard end > start else { return }
            let merged = Self.merge(existing: emptyRange(for: slot), from: start, to: end)
            switch slot {
            case .tripleStar: noTripleStar = merged
            case .doubleStar: noDoubleStar = merged
            case .doubleUnderscore: noDoubleUnderscore = merged
            case .doubleTilde: noDoubleTilde = merged
            case .singleStar: noSingleStar = merged
            case .singleUnderscore: noSingleUnderscore = merged
            }
        }

        mutating func findClosingTick(in ascii: [UInt8], from start: Int, count: Int, maxLookahead: Int) -> Int? {
            if !hasTickIndex {
                hasTickIndex = true
                var j = 0
                let n = ascii.count
                while j < n {
                    if ascii[j] == 0x60 { // '`'
                        let runStart = j
                        while j < n, ascii[j] == 0x60 { j += 1 }
                        tickRunsByLength[j - runStart, default: []].append(runStart)
                    } else {
                        j += 1
                    }
                }
            }
            guard let positions = tickRunsByLength[count], !positions.isEmpty else { return nil }
            let limit = min(ascii.count, start + maxLookahead)
            var lo = 0
            var hi = positions.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if positions[mid] < start {
                    lo = mid + 1
                } else {
                    hi = mid
                }
            }
            guard lo < positions.count, positions[lo] < limit else { return nil }
            return positions[lo]
        }

        private static func merge(existing: EmptyRange?, from start: Int, to end: Int) -> EmptyRange {
            guard var existing else { return EmptyRange(from: start, to: end) }
            if start <= existing.to && end >= existing.from {
                existing.from = min(existing.from, start)
                existing.to = max(existing.to, end)
                return existing
            }
            return end > existing.to ? EmptyRange(from: start, to: end) : existing
        }

        mutating func ensureLinkIndex(for chars: [Character], ascii: [UInt8], at index: Int) {
            if index >= linkIndexStart && index < linkIndexEnd {
                return
            }
            bracketMatches.removeAll(keepingCapacity: true)
            parenMatches.removeAll(keepingCapacity: true)
            linkIndexStart = index
            var j = index
            let n = ascii.count
            var bracketStack: [Int] = []
            var parenStack: [Int] = []
            while j < n, ascii[j] != 0x0A {
                let b = ascii[j]
                if b == 0x5C, j + 1 < n, AgentInlineMarkdown.isEscapableByte(ascii[j + 1]) {
                    j += 2
                    continue
                }
                if b == 0x5B { // '['
                    bracketStack.append(j)
                } else if b == 0x5D { // ']'
                    if let open = bracketStack.popLast() {
                        bracketMatches[open] = j
                    }
                }
                if (b != 0 && (b == 32 || b == 9 || b == 13 || b == 11 || b == 12))
                    || (b == 0 && chars[j].isWhitespace) {
                    parenStack.removeAll(keepingCapacity: true)
                } else if b == 0x28 { // '('
                    parenStack.append(j)
                } else if b == 0x29 { // ')'
                    if let open = parenStack.popLast() {
                        parenMatches[open] = j
                    }
                }
                j += 1
            }
            linkIndexEnd = max(j, index + 1)
        }
    }

    private static func parseSpan(
        _ text: String,
        style: InlineStyle,
        fontSize: CGFloat,
        baseWeight: Font.Weight,
        isDark: Bool,
        depth: Int = 0,
        into out: inout AttributedString
    ) {
        guard depth < maxParseDepth else {
            out.append(styledChunk(text, style: style, fontSize: fontSize, baseWeight: baseWeight))
            return
        }
        let chars = Array(text)
        let n = chars.count
        var ascii = [UInt8](repeating: 0, count: n)
        for idx in 0..<n {
            ascii[idx] = chars[idx].asciiValue ?? 0
        }
        var scanState = SpanScanState()
        var i = 0
        var plainStart = 0
        var plainBuffer = ""

        func flushPlain(upTo end: Int) {
            if plainBuffer.isEmpty {
                guard plainStart < end else { return }
                let slice = (plainStart == 0 && end == n) ? text : String(chars[plainStart..<end])
                out.append(styledChunk(slice, style: style, fontSize: fontSize, baseWeight: baseWeight))
                plainStart = end
                return
            }
            if plainStart < end {
                plainBuffer.append(contentsOf: chars[plainStart..<end])
            }
            out.append(styledChunk(plainBuffer, style: style, fontSize: fontSize, baseWeight: baseWeight))
            plainBuffer.removeAll(keepingCapacity: true)
            plainStart = end
        }

        while i < n {
            let b = ascii[i]

            // Fast skip for non-delimiter ASCII/Unicode characters (no Unicode grapheme compares).
            if b == 0 || (b != 0x5C && b != 0x60 && b != 0x5B && b != 0x68 && b != 0x2A && b != 0x5F && b != 0x7E) {
                i += 1
                continue
            }

            // 1. Backslash escape
            if b == 0x5C, i + 1 < n, isEscapableByte(ascii[i + 1]) {
                if plainStart < i {
                    plainBuffer.append(contentsOf: chars[plainStart..<i])
                }
                plainBuffer.append(chars[i + 1])
                i += 2
                plainStart = i
                continue
            }

            // 2. Inline code (`...` or ``...``)
            if b == 0x60 {
                var tickCount = 0
                while i + tickCount < n, ascii[i + tickCount] == 0x60 { tickCount += 1 }
                if let closeIdx = findClosingTicks(ascii: ascii, from: i + tickCount, count: tickCount, scanState: &scanState) {
                    flushPlain(upTo: i)
                    var codeText = String(chars[(i + tickCount)..<closeIdx])
                    if codeText.count >= 2, codeText.first == " ", codeText.last == " ", !codeText.trimmingCharacters(in: .whitespaces).isEmpty {
                        codeText = String(codeText.dropFirst().dropLast())
                    }
                    out.append(styledCode(codeText, style: style, fontSize: fontSize, isDark: isDark))
                    i = closeIdx + tickCount
                    plainStart = i
                    continue
                }
                // Advance past the entire unmatched backtick run so runs of N backticks stay O(N).
                i += tickCount
                continue
            }

            // 3. Markdown link [label](url) — strictly allow http/https/mailto only
            if b == 0x5B, let (label, urlStr, nextIndex) = parseMarkdownLink(chars: chars, ascii: ascii, from: i, scanState: &scanState) {
                flushPlain(upTo: i)
                var linkAttr = AttributedString()
                parseSpan(label, style: style, fontSize: fontSize, baseWeight: baseWeight, isDark: isDark, depth: depth + 1, into: &linkAttr)
                if let url = safeExternalURL(from: urlStr) {
                    linkAttr.link = url
                    linkAttr.foregroundColor = Color.accentColor
                }
                out.append(linkAttr)
                i = nextIndex
                plainStart = i
                continue
            }

            // 4. Bare http(s):// URL
            if b == 0x68,
               let (urlStr, nextIndex) = parseBareURL(chars: chars, from: i) {
                flushPlain(upTo: i)
                var linkAttr = styledChunk(urlStr, style: style, fontSize: fontSize, baseWeight: baseWeight)
                if let url = safeExternalURL(from: urlStr) {
                    linkAttr.link = url
                    linkAttr.foregroundColor = Color.accentColor
                }
                out.append(linkAttr)
                i = nextIndex
                plainStart = i
                continue
            }

            // 5. Bold + Italic (***...***)
            if b == 0x2A, i + 2 < n, ascii[i + 1] == 0x2A, ascii[i + 2] == 0x2A,
               !isSpaceOrNewline(at: i + 3, chars: chars, ascii: ascii),
               let closeIdx = findClosingDelimiter(chars: chars, ascii: ascii, from: i + 3, delimByte: 0x2A, delimLen: 3, slot: .tripleStar, allowNewlines: false, scanState: &scanState) {
                flushPlain(upTo: i)
                let inner = String(chars[(i + 3)..<closeIdx])
                var nextStyle = style
                nextStyle.bold = true
                nextStyle.italic = true
                parseSpan(inner, style: nextStyle, fontSize: fontSize, baseWeight: baseWeight, isDark: isDark, depth: depth + 1, into: &out)
                i = closeIdx + 3
                plainStart = i
                continue
            }

            // 6. Bold (**...**) — CJK-punctuation friendly (only requires non-whitespace inner edge)
            if b == 0x2A, i + 1 < n, ascii[i + 1] == 0x2A,
               !isSpaceOrNewline(at: i + 2, chars: chars, ascii: ascii),
               let closeIdx = findClosingDelimiter(chars: chars, ascii: ascii, from: i + 2, delimByte: 0x2A, delimLen: 2, slot: .doubleStar, allowNewlines: false, scanState: &scanState) {
                flushPlain(upTo: i)
                let inner = String(chars[(i + 2)..<closeIdx])
                var nextStyle = style
                nextStyle.bold = true
                parseSpan(inner, style: nextStyle, fontSize: fontSize, baseWeight: baseWeight, isDark: isDark, depth: depth + 1, into: &out)
                i = closeIdx + 2
                plainStart = i
                continue
            }

            // 7. Bold (__...__) when not intraword
            if b == 0x5F, i + 1 < n, ascii[i + 1] == 0x5F,
               !(i > 0 && isASCIIWordByte(ascii[i - 1])),
               !isSpaceOrNewline(at: i + 2, chars: chars, ascii: ascii),
               let closeIdx = findClosingDelimiter(chars: chars, ascii: ascii, from: i + 2, delimByte: 0x5F, delimLen: 2, slot: .doubleUnderscore, allowNewlines: false, requireWordBoundaryAfter: true, scanState: &scanState) {
                flushPlain(upTo: i)
                let inner = String(chars[(i + 2)..<closeIdx])
                var nextStyle = style
                nextStyle.bold = true
                parseSpan(inner, style: nextStyle, fontSize: fontSize, baseWeight: baseWeight, isDark: isDark, depth: depth + 1, into: &out)
                i = closeIdx + 2
                plainStart = i
                continue
            }

            // 8. Strikethrough (~~...~~)
            if b == 0x7E, i + 1 < n, ascii[i + 1] == 0x7E,
               !isSpaceOrNewline(at: i + 2, chars: chars, ascii: ascii),
               let closeIdx = findClosingDelimiter(chars: chars, ascii: ascii, from: i + 2, delimByte: 0x7E, delimLen: 2, slot: .doubleTilde, allowNewlines: false, scanState: &scanState) {
                flushPlain(upTo: i)
                let inner = String(chars[(i + 2)..<closeIdx])
                var nextStyle = style
                nextStyle.strikethrough = true
                parseSpan(inner, style: nextStyle, fontSize: fontSize, baseWeight: baseWeight, isDark: isDark, depth: depth + 1, into: &out)
                i = closeIdx + 2
                plainStart = i
                continue
            }

            // 9. Italic (*...*)
            if b == 0x2A, (i + 1 >= n || ascii[i + 1] != 0x2A),
               !isSpaceOrNewline(at: i + 1, chars: chars, ascii: ascii),
               let closeIdx = findClosingSingleStar(chars: chars, ascii: ascii, from: i + 1, scanState: &scanState) {
                flushPlain(upTo: i)
                let inner = String(chars[(i + 1)..<closeIdx])
                var nextStyle = style
                nextStyle.italic = true
                parseSpan(inner, style: nextStyle, fontSize: fontSize, baseWeight: baseWeight, isDark: isDark, depth: depth + 1, into: &out)
                i = closeIdx + 1
                plainStart = i
                continue
            }

            // 10. Italic (_..._) only at ASCII word boundaries (preserves snake_case identifiers)
            if b == 0x5F, (i + 1 >= n || ascii[i + 1] != 0x5F),
               !(i > 0 && isASCIIWordByte(ascii[i - 1])),
               !isSpaceOrNewline(at: i + 1, chars: chars, ascii: ascii),
               let closeIdx = findClosingDelimiter(chars: chars, ascii: ascii, from: i + 1, delimByte: 0x5F, delimLen: 1, slot: .singleUnderscore, allowNewlines: false, requireWordBoundaryAfter: true, scanState: &scanState) {
                flushPlain(upTo: i)
                let inner = String(chars[(i + 1)..<closeIdx])
                var nextStyle = style
                nextStyle.italic = true
                parseSpan(inner, style: nextStyle, fontSize: fontSize, baseWeight: baseWeight, isDark: isDark, depth: depth + 1, into: &out)
                i = closeIdx + 1
                plainStart = i
                continue
            }

            i += 1
        }

        flushPlain(upTo: n)
    }

    private static func styledChunk(
        _ str: String,
        style: InlineStyle,
        fontSize: CGFloat,
        baseWeight: Font.Weight
    ) -> AttributedString {
        var attr = AttributedString(str)
        let weight: Font.Weight = style.bold ? .bold : baseWeight
        var font = Font.system(size: fontSize, weight: weight)
        if style.italic {
            font = font.italic()
        }
        attr.font = font
        if style.strikethrough {
            attr.strikethroughStyle = .single
        }
        return attr
    }

    private static func styledCode(
        _ str: String,
        style: InlineStyle,
        fontSize: CGFloat,
        isDark: Bool
    ) -> AttributedString {
        var attr = AttributedString("\u{2009}\(str)\u{2009}")
        var font = Font.system(size: max(10.5, fontSize - 1.0), weight: style.bold ? .semibold : .regular, design: .monospaced)
        if style.italic {
            font = font.italic()
        }
        attr.font = font
        attr.backgroundColor = isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.06)
        if style.strikethrough {
            attr.strikethroughStyle = .single
        }
        return attr
    }

    private static func isEscapableByte(_ b: UInt8) -> Bool {
        switch b {
        case 0x5C, 0x60, 0x2A, 0x5F, 0x7B, 0x7D, 0x5B, 0x5D,
             0x28, 0x29, 0x23, 0x2B, 0x2D, 0x2E, 0x21, 0x7E:
            return true
        default:
            return false
        }
    }

    private static func isSpaceOrNewline(at idx: Int, chars: [Character], ascii: [UInt8]) -> Bool {
        guard idx >= 0 && idx < ascii.count else { return true }
        let b = ascii[idx]
        if b != 0 {
            return b == 32 || b == 9 || b == 10 || b == 13 || b == 11 || b == 12
        }
        return chars[idx].isWhitespace || chars[idx].isNewline
    }

    private static func isASCIIWordByte(_ b: UInt8) -> Bool {
        (b >= 48 && b <= 57) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122)
    }

    private static func isASCIIWord(_ ch: Character?) -> Bool {
        guard let ch, let ascii = ch.asciiValue else { return false }
        return isASCIIWordByte(ascii)
    }

    private static func findClosingTicks(
        ascii: [UInt8],
        from start: Int,
        count: Int,
        scanState: inout SpanScanState
    ) -> Int? {
        scanState.findClosingTick(in: ascii, from: start, count: count, maxLookahead: maxDelimiterLookahead)
    }

    private static func findClosingDelimiter(
        chars: [Character],
        ascii: [UInt8],
        from start: Int,
        delimByte: UInt8,
        delimLen: Int,
        slot: DelimiterSlot,
        allowNewlines: Bool,
        requireWordBoundaryAfter: Bool = false,
        scanState: inout SpanScanState
    ) -> Int? {
        let n = ascii.count
        let limit = min(n, start + maxDelimiterLookahead)
        let empty = scanState.emptyRange(for: slot)
        var j = start
        if let empty, j >= empty.from, j < empty.to {
            j = empty.to
        }
        while j + delimLen <= limit {
            if let empty, j >= empty.from, j < empty.to {
                j = empty.to
                continue
            }
            let b = ascii[j]
            if !allowNewlines && b == 0x0A {
                scanState.recordNoDelimiter(slot, from: start + 1, to: j)
                return nil
            }
            if b == 0x5C, j + 1 < n, isEscapableByte(ascii[j + 1]) {
                j += 2
                continue
            }
            if b == 0x60 {
                var ticks = 0
                while j + ticks < n, ascii[j + ticks] == 0x60 { ticks += 1 }
                if let endTick = findClosingTicks(ascii: ascii, from: j + ticks, count: ticks, scanState: &scanState) {
                    j = endTick + ticks
                    continue
                }
                // Advance past the entire unmatched backtick run instead of +1.
                j += ticks
                continue
            }
            if b == delimByte {
                var matched = true
                if delimLen > 1 {
                    for k in 1..<delimLen where ascii[j + k] != delimByte {
                        matched = false
                        break
                    }
                }
                if matched, j > start, !isSpaceOrNewline(at: j - 1, chars: chars, ascii: ascii) {
                    let afterByte: UInt8 = (j + delimLen < n) ? ascii[j + delimLen] : 0
                    if !requireWordBoundaryAfter || !isASCIIWordByte(afterByte) {
                        return j
                    }
                }
            }
            j += 1
        }
        scanState.recordNoDelimiter(slot, from: start + 1, to: j)
        return nil
    }

    private static func findClosingSingleStar(
        chars: [Character],
        ascii: [UInt8],
        from start: Int,
        scanState: inout SpanScanState
    ) -> Int? {
        let n = ascii.count
        let limit = min(n, start + maxDelimiterLookahead)
        let empty = scanState.emptyRange(for: .singleStar)
        var j = start
        if let empty, j >= empty.from, j < empty.to {
            j = empty.to
        }
        while j < limit {
            if let empty, j >= empty.from, j < empty.to {
                j = empty.to
                continue
            }
            let b = ascii[j]
            if b == 0x0A {
                scanState.recordNoDelimiter(.singleStar, from: start + 1, to: j)
                return nil
            }
            if b == 0x5C, j + 1 < n, isEscapableByte(ascii[j + 1]) {
                j += 2
                continue
            }
            if b == 0x60 {
                var ticks = 0
                while j + ticks < n, ascii[j + ticks] == 0x60 { ticks += 1 }
                if let endTick = findClosingTicks(ascii: ascii, from: j + ticks, count: ticks, scanState: &scanState) {
                    j = endTick + ticks
                    continue
                }
                // Advance past the entire unmatched backtick run instead of +1.
                j += ticks
                continue
            }
            if b == 0x2A {
                // Skip ** spans inside italic so `*foo **bar** baz*` doesn't terminate early.
                if j + 1 < n && ascii[j + 1] == 0x2A {
                    j += 2
                    continue
                }
                if j > start, !isSpaceOrNewline(at: j - 1, chars: chars, ascii: ascii) {
                    return j
                }
            }
            j += 1
        }
        scanState.recordNoDelimiter(.singleStar, from: start + 1, to: j)
        return nil
    }

    private static func parseMarkdownLink(
        chars: [Character],
        ascii: [UInt8],
        from start: Int,
        scanState: inout SpanScanState
    ) -> (label: String, url: String, nextIndex: Int)? {
        scanState.ensureLinkIndex(for: chars, ascii: ascii, at: start)
        guard let labelEnd = scanState.bracketMatches[start],
              labelEnd - start <= maxDelimiterLookahead else {
            return nil
        }
        let openParen = labelEnd + 1
        guard openParen < ascii.count,
              ascii[openParen] == 0x28,
              let urlEnd = scanState.parenMatches[openParen],
              urlEnd - openParen <= maxDelimiterLookahead else {
            return nil
        }
        let label = String(chars[(start + 1)..<labelEnd])
        let url = String(chars[(openParen + 1)..<urlEnd])
        guard !label.isEmpty, !url.isEmpty else { return nil }
        return (label, url, urlEnd + 1)
    }

    private static func parseBareURL(chars: [Character], from start: Int) -> (url: String, nextIndex: Int)? {
        let rest = String(chars[start..<min(chars.count, start + 8)])
        guard rest.hasPrefix("https://") || rest.hasPrefix("http://") else { return nil }
        if isASCIIWord(chars[safe: start - 1]) { return nil }
        var j = start
        while j < chars.count {
            let c = chars[j]
            if c.isWhitespace || c.isNewline || "<>\"'（）「」『』【】，。、；：".contains(c) {
                break
            }
            j += 1
        }
        var end = j
        while end > start, ".,;:!?)".contains(chars[end - 1]) {
            end -= 1
        }
        guard end - start > 8 else { return nil }
        return (String(chars[start..<end]), end)
    }
}

// MARK: - SwiftUI Block Renderer

struct AgentMarkdownView: View, Equatable {
    let text: String
    let theme: AgentChatThemeState
    var themeVersion: AgentChatThemeVersion? = nil
    var genUIHandler: AgentGenUIActionHandler = .noop
    var isStreaming: Bool = false

    nonisolated static func == (lhs: AgentMarkdownView, rhs: AgentMarkdownView) -> Bool {
        lhs.text == rhs.text
            && lhs.isStreaming == rhs.isStreaming
            && lhs.themeVersion != nil
            && lhs.themeVersion == rhs.themeVersion
            && lhs.genUIHandler.isBusy == rhs.genUIHandler.isBusy
            && lhs.genUIHandler.persistedState == rhs.genUIHandler.persistedState
    }

    var body: some View {
        let blocks = AgentMarkdownParser.parse(text, isStreaming: isStreaming)
        VStack(alignment: .leading, spacing: 9) {
            ForEach(blocks) { block in
                renderBlock(block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func renderBlock(_ block: AgentMarkdownBlock) -> some View {
        switch block {
        case .heading(_, let level, let content):
            let size: CGFloat = switch level {
            case 1: 17.0
            case 2: 15.0
            case 3: 13.5
            default: 13.0
            }
            inlineMarkdownText(content, fontSize: size, baseWeight: level <= 2 ? .bold : .semibold)
                .foregroundStyle(level >= 4 ? theme.primaryText.opacity(0.92) : theme.primaryText)
                .textSelection(.enabled)
                .padding(.top, level <= 2 ? 6 : (level == 3 ? 4 : 2))

        case .paragraph(_, let content):
            inlineMarkdownText(content, fontSize: 13.0, baseWeight: .regular)
                .foregroundStyle(theme.primaryText.opacity(0.94))
                .lineSpacing(3.5)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

        case .codeBlock(_, let language, let code):
            MarkdownCodeBlockView(language: language, code: code, theme: theme)

        case .table(_, let headers, let rows):
            MarkdownTableView(headers: headers, rows: rows, isStreaming: isStreaming, theme: theme)

        case .list(_, let items):
            VStack(alignment: .leading, spacing: 5) {
                ForEach(items) { item in
                    // Avoid `.firstTextBaseline` across selectable text (`SelectionOverlay` /
                    // `FallbackAlignmentProvider` mutates NSTextField during layout passes).
                    HStack(alignment: .top, spacing: 6) {
                        if let checked = item.checkboxState {
                            Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(checked ? theme.healthyGreen : theme.subtleText)
                                .frame(minWidth: 14, alignment: .trailing)
                                .padding(.top, 2.5)
                        } else {
                            Text(item.marker)
                                .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(theme.secondaryText)
                                .frame(minWidth: item.marker == "•" ? 8 : 16, alignment: .trailing)
                                .padding(.top, 0.5)
                        }
                        inlineMarkdownText(item.text, fontSize: 13.0, baseWeight: .regular)
                            .foregroundStyle(item.checkboxState == true ? theme.secondaryText : theme.primaryText.opacity(0.94))
                            .lineSpacing(3.0)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.leading, CGFloat(item.indentLevel) * 14)
                }
            }

        case .blockquote(_, let content):
            MarkdownBlockquoteView(text: content, theme: theme)

        case .genUI(_, let uiBlocks):
            AgentGenUIBlockStackView(blocks: uiBlocks, theme: theme, handler: genUIHandler)
                .padding(.vertical, 2)

        case .genUILoading:
            AgentGenUISkeletonCard(theme: theme)
                .padding(.vertical, 2)

        case .divider:
            Rectangle()
                .fill(theme.hairline)
                .frame(height: 1)
                .padding(.vertical, 3)
        }
    }

    private func inlineMarkdownText(_ raw: String, fontSize: CGFloat, baseWeight: Font.Weight) -> some View {
        Text(AgentInlineMarkdown.attributedString(raw, fontSize: fontSize, baseWeight: baseWeight, isDark: theme.isDark))
            .tint(Color.accentColor)
    }
}

// MARK: - Code Block View (Language Bar + One-Click Copy)

private struct MarkdownCodeBlockView: View {
    let language: String?
    let code: String
    let theme: AgentChatThemeState

    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text((language?.isEmpty == false ? language! : "code").lowercased())
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(theme.subtleText)
                Spacer()
                Button {
                    copyToPasteboard(code)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        copied = false
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 9.5, weight: .medium))
                        Text(copied ? Strings.AgentChat.copiedAction : Strings.AgentChat.copyCode)
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(copied ? theme.healthyGreen : theme.secondaryText)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background(theme.pillBackground, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(theme.isDark ? Color.black.opacity(0.22) : Color.black.opacity(0.04))

            Rectangle()
                .fill(theme.hairline)
                .frame(height: 1)

            ScrollView(.horizontal, showsIndicators: true) {
                Text(code)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(theme.primaryText)
                    .textSelection(.enabled)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(
            theme.isDark ? Color.black.opacity(0.28) : Color.black.opacity(0.035),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(theme.hairline, lineWidth: 1)
        )
    }
}

// MARK: - Blockquote View (With Copy)

private struct MarkdownBlockquoteView: View {
    let text: String
    let theme: AgentChatThemeState

    @State private var isHovered = false
    @State private var copied = false

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(Color.accentColor.opacity(0.65))
                .frame(width: 3)

            Text(AgentInlineMarkdown.attributedString(text, fontSize: 12, baseWeight: .regular, isDark: theme.isDark))
                .foregroundStyle(theme.secondaryText)
                .tint(Color.accentColor)
                .lineSpacing(2)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            if isHovered || copied {
                Button {
                    copyToPasteboard(text)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copied = false }
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 10))
                        .foregroundStyle(copied ? theme.healthyGreen : theme.secondaryText)
                }
                .buttonStyle(.plain)
                .help(Strings.AgentChat.copyAction)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(theme.surfaceCard, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .onHover { isHovered = $0 }
    }
}

// MARK: - GFM Table View

private struct MarkdownTableView: View {
    private static let maxRenderedColumns = 32
    private static let maxRenderedRows = 250
    private static let maxSelectableCells = 120

    let headers: [String]
    let rows: [[String]]
    let isStreaming: Bool
    let theme: AgentChatThemeState

    private func computedColumnWidths(
        colCount: Int,
        renderedHeaders: [AttributedString],
        renderedRows: [[AttributedString]]
    ) -> [CGFloat] {
        (0..<colCount).map { col in
            var maxUnits: CGFloat = 0
            if col < renderedHeaders.count {
                maxUnits = max(maxUnits, visualUnits(String(renderedHeaders[col].characters)))
            }
            for row in renderedRows where col < row.count {
                maxUnits = max(maxUnits, visualUnits(String(row[col].characters)))
            }
            // Roughly 7.4pt per half-width unit + 18pt padding, bounded so cells wrap neatly without ellipsis.
            let estimated = maxUnits * 7.4 + 20
            return min(210, max(74, estimated))
        }
    }

    private func visualUnits(_ text: String) -> CGFloat {
        var units: CGFloat = 0
        for scalar in text.unicodeScalars {
            units += scalar.isASCII ? 1.0 : 1.85
        }
        return units
    }

    var body: some View {
        let rawColCount = max(headers.count, rows.map(\.count).max() ?? 0)
        let colCount = min(rawColCount, Self.maxRenderedColumns)
        let visibleRows = rows.prefix(Self.maxRenderedRows)
        let enableCellSelection = !isStreaming && ((visibleRows.count + 1) * colCount <= Self.maxSelectableCells)
        let renderedHeaders = (0..<colCount).map { col -> AttributedString in
            let title = col < headers.count ? headers[col] : ""
            return AgentInlineMarkdown.attributedString(title, fontSize: 11.2, baseWeight: .semibold, isDark: theme.isDark)
        }
        let renderedRows = visibleRows.map { row in
            (0..<colCount).map { col -> AttributedString in
                let val = col < row.count ? row[col] : ""
                return AgentInlineMarkdown.attributedString(val, fontSize: 11.5, baseWeight: .regular, isDark: theme.isDark)
            }
        }
        let widths = computedColumnWidths(colCount: colCount, renderedHeaders: renderedHeaders, renderedRows: renderedRows)

        ScrollView(.horizontal, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 0) {
                // Header row
                HStack(alignment: .top, spacing: 0) {
                    ForEach(0..<colCount, id: \.self) { col in
                        tableCellText(renderedHeaders[col], selectable: enableCellSelection)
                            .foregroundStyle(theme.primaryText)
                            .tint(Color.accentColor)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6.5)
                            .frame(width: widths[col], alignment: .topLeading)
                    }
                }
                .background(theme.isDark ? Color.white.opacity(0.065) : Color.black.opacity(0.045))

                Rectangle().fill(theme.hairline).frame(height: 1)

                // Body rows
                ForEach(Array(renderedRows.enumerated()), id: \.offset) { rowIdx, row in
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(0..<colCount, id: \.self) { col in
                            tableCellText(row[col], selectable: enableCellSelection)
                                .foregroundStyle(theme.primaryText.opacity(0.88))
                                .tint(Color.accentColor)
                                .lineSpacing(1.8)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 6)
                                .frame(width: widths[col], alignment: .topLeading)
                        }
                    }
                    .background(rowIdx % 2 == 1 ? theme.surfaceCard.opacity(0.55) : Color.clear)
                    if rowIdx < renderedRows.count - 1 {
                        Rectangle().fill(theme.hairline.opacity(0.6)).frame(height: 1)
                    }
                }
            }
            .background(theme.surfaceCard.opacity(0.45), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(theme.hairline, lineWidth: 1)
            )
            .padding(.bottom, 6)
        }
    }

    @ViewBuilder
    private func tableCellText(_ attributed: AttributedString, selectable: Bool) -> some View {
        if selectable {
            Text(attributed).textSelection(.enabled)
        } else {
            Text(attributed)
        }
    }
}

func copyToPasteboard(_ text: String) {
    let pb = NSPasteboard.general
    pb.clearContents()
    pb.setString(text, forType: .string)
}
