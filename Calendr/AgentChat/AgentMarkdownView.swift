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
}

enum AgentMarkdownBlock: Equatable, Identifiable, Sendable {
    case heading(id: Int, level: Int, text: String)
    case paragraph(id: Int, text: String)
    case codeBlock(id: Int, language: String?, code: String)
    case table(id: Int, headers: [String], rows: [[String]])
    case list(id: Int, items: [AgentMarkdownListItem])
    case blockquote(id: Int, text: String)
    case divider(id: Int)

    var id: Int {
        switch self {
        case .heading(let id, _, _),
             .paragraph(let id, _),
             .codeBlock(let id, _, _),
             .table(let id, _, _),
             .list(let id, _),
             .blockquote(let id, _),
             .divider(let id):
            return id
        }
    }
}

enum AgentMarkdownParser {

    static func parse(_ source: String) -> [AgentMarkdownBlock] {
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

            // 1. Fenced code block (``` or ~~~)
            if let fence = openingFence(trimmed) {
                let lang = fence.language.isEmpty ? nil : fence.language
                var codeLines: [String] = []
                i += 1
                while i < lines.count {
                    let cur = lines[i]
                    if isClosingFence(cur.trimmingCharacters(in: .whitespaces), marker: fence.marker, minCount: fence.count) {
                        i += 1
                        break
                    }
                    codeLines.append(cur)
                    i += 1
                }
                blocks.append(.codeBlock(id: takeID(), language: lang, code: codeLines.joined(separator: "\n")))
                continue
            }

            // 2. Thematic break / horizontal rule
            if isHorizontalRule(trimmed) {
                blocks.append(.divider(id: takeID()))
                i += 1
                continue
            }

            // 3. ATX Heading (#, ##, ###, ...)
            if let (level, text) = parseHeading(trimmed) {
                blocks.append(.heading(id: takeID(), level: min(level, 3), text: text))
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
                            text: parsed.text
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
                            text: prev.text + "\n" + cont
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

        return blocks
    }

    // MARK: - Line Matchers

    private static func openingFence(_ trimmed: String) -> (marker: Character, count: Int, language: String)? {
        guard let first = trimmed.first, first == "`" || first == "~" else { return nil }
        var count = 0
        for ch in trimmed where ch == first { count += 1 }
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
        let title = rest.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: #"\s+#+\s*$"#, with: "", options: .regularExpression)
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
        if s.hasSuffix("|") { s.removeLast() }
        return s.split(separator: "|", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func parseListItem(_ line: String) -> (indentLevel: Int, marker: String, text: String)? {
        var spaces = 0
        for ch in line {
            if ch == " " { spaces += 1 }
            else if ch == "\t" { spaces += 2 }
            else { break }
        }
        let rest = line.dropFirst(line.prefix(while: { $0 == " " || $0 == "\t" }).count)
        guard !rest.isEmpty else { return nil }

        // Bullet list: -, *, +
        if let first = rest.first, (first == "-" || first == "*" || first == "+") {
            let after = rest.dropFirst()
            if after.first == " " || after.first == "\t" {
                let text = after.trimmingCharacters(in: .whitespaces)
                if !text.isEmpty {
                    return (min(spaces / 2, 4), "•", text)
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
                        return (min(spaces / 2, 4), "\(digits).", text)
                    }
                }
            }
        }

        return nil
    }
}

// MARK: - SwiftUI Block Renderer

struct AgentMarkdownView: View {
    let text: String
    let theme: AgentChatThemeState

    var body: some View {
        let blocks = AgentMarkdownParser.parse(text)
        VStack(alignment: .leading, spacing: 7) {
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
            inlineMarkdownText(content)
                .font(.system(size: level == 1 ? 14.5 : (level == 2 ? 13.5 : 12.8), weight: .semibold))
                .foregroundStyle(theme.primaryText)
                .padding(.top, level == 1 ? 4 : 2)

        case .paragraph(_, let content):
            inlineMarkdownText(content)
                .font(.system(size: 12.5))
                .foregroundStyle(theme.primaryText)
                .lineSpacing(2.5)
                .fixedSize(horizontal: false, vertical: true)

        case .codeBlock(_, let language, let code):
            MarkdownCodeBlockView(language: language, code: code, theme: theme)

        case .table(_, let headers, let rows):
            MarkdownTableView(headers: headers, rows: rows, theme: theme)

        case .list(_, let items):
            VStack(alignment: .leading, spacing: 3.5) {
                ForEach(items) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(item.marker)
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundStyle(theme.secondaryText)
                            .frame(minWidth: item.marker == "•" ? 8 : 16, alignment: .trailing)
                        inlineMarkdownText(item.text)
                            .font(.system(size: 12.5))
                            .foregroundStyle(theme.primaryText)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.leading, CGFloat(item.indentLevel) * 14)
                }
            }

        case .blockquote(_, let content):
            MarkdownBlockquoteView(text: content, theme: theme)

        case .divider:
            Rectangle()
                .fill(theme.hairline)
                .frame(height: 1)
                .padding(.vertical, 3)
        }
    }

    @ViewBuilder
    private func inlineMarkdownText(_ raw: String) -> some View {
        let prepared = Self.linkifyLocalPathsAndURLs(raw)
        if let attributed = try? AttributedString(
            markdown: prepared,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            Text(attributed)
                .tint(Color.accentColor)
        } else {
            Text(raw)
        }
    }

    /// Ensures bare URLs remain clickable via AttributedString markdown links.
    private static func linkifyLocalPathsAndURLs(_ raw: String) -> String {
        // Avoid modifying strings that already contain explicit markdown links or inline code ticks.
        guard !raw.contains("]("), !raw.contains("`") else { return raw }
        guard let regex = try? NSRegularExpression(
            pattern: #"https?://[^\s<>"'\u3000-\u303F\uFF00-\uFFEF]+"#
        ) else { return raw }
        let ns = raw as NSString
        let matches = regex.matches(in: raw, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return raw }
        var result = raw
        for match in matches.reversed() {
            guard let range = Range(match.range, in: result) else { continue }
            var url = String(result[range])
            var trailing = ""
            while let last = url.last, ".,;:!?)".contains(last) {
                trailing.insert(last, at: trailing.startIndex)
                url.removeLast()
            }
            guard url.count > 8 else { continue }
            result.replaceSubrange(range, with: "[\(url)](\(url))\(trailing)")
        }
        return result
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

            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(theme.secondaryText)
                .lineSpacing(2)
                .textSelection(.enabled)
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
    let headers: [String]
    let rows: [[String]]
    let theme: AgentChatThemeState

    var body: some View {
        let colCount = max(headers.count, rows.map(\.count).max() ?? 0)
        ScrollView(.horizontal, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 0) {
                // Header row
                HStack(spacing: 0) {
                    ForEach(0..<colCount, id: \.self) { col in
                        let title = col < headers.count ? headers[col] : ""
                        Text(title)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(theme.primaryText)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .frame(minWidth: 72, maxWidth: 160, alignment: .leading)
                    }
                }
                .background(theme.isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.045))

                Rectangle().fill(theme.hairline).frame(height: 1)

                // Body rows
                ForEach(Array(rows.enumerated()), id: \.offset) { rowIdx, row in
                    HStack(spacing: 0) {
                        ForEach(0..<colCount, id: \.self) { col in
                            let val = col < row.count ? row[col] : ""
                            Text(val)
                                .font(.system(size: 11.5))
                                .foregroundStyle(theme.secondaryText)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .frame(minWidth: 72, maxWidth: 160, alignment: .leading)
                        }
                    }
                    .background(rowIdx % 2 == 1 ? theme.surfaceCard.opacity(0.6) : Color.clear)
                    if rowIdx < rows.count - 1 {
                        Rectangle().fill(theme.hairline.opacity(0.6)).frame(height: 1)
                    }
                }
            }
            .background(theme.surfaceCard.opacity(0.45), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(theme.hairline, lineWidth: 1)
            )
        }
    }
}

func copyToPasteboard(_ text: String) {
    let pb = NSPasteboard.general
    pb.clearContents()
    pb.setString(text, forType: .string)
}
