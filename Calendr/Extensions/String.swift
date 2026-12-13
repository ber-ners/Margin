//
//  String.swift
//  Calendr
//
//  Created by Paker on 21/02/2021.
//

import Cocoa

private let invalidHtmlTags = try! NSRegularExpression(pattern: "<https?://[^>]+>")
private let whitespacesBetweenHtmlLineBreaks = try! NSRegularExpression(pattern: "<br\\s*>\\s+<br\\s*>")
private let threeOrMoreHtmlLineBreaks = try! NSRegularExpression(pattern: "(<br\\s*>){3,}")
private let htmlTags = try! NSRegularExpression(pattern: "<[^>]+>")

extension StringProtocol {

    static var uuid: String { UUID().uuidString }

    var nsRange: NSRange { .init(startIndex..., in: self) }

    var range: Range<Index> { startIndex..<endIndex }

    var trimmed: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func replacingOccurrences(of set: CharacterSet, with replacement: any StringProtocol) -> String {

        String(components(separatedBy: set).joined(separator: replacement))
    }

    func replacingOccurrences(of regex: NSRegularExpression, with replacement: String) -> String {

        regex.stringByReplacingMatches(
            in: String(self),
            range: nsRange,
            withTemplate: replacement
        )
    }

    /// Converts simple HTML note markup into an attributed string without
    /// WebKit. Remote content is never fetched; only entities and basic tags
    /// are decoded so no remote pixels can load.
    func html(font: NSFont, color: NSColor) -> NSAttributedString? {
        let normalized = trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: invalidHtmlTags, with: "")
            .replacingOccurrences(of: whitespacesBetweenHtmlLineBreaks, with: "<br><br>")
            .replacingOccurrences(of: threeOrMoreHtmlLineBreaks, with: "<br><br>")
        var text = normalized
            .replacingOccurrences(of: "<br>", with: "\n")
            .replacingOccurrences(of: "</p>", with: "\n")
            .replacingOccurrences(of: "</div>", with: "\n")
            .replacingOccurrences(of: "</li>", with: "\n")
        text = htmlTags.stringByReplacingMatches(in: text, range: text.nsRange, withTemplate: "")
        text = text
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
        let attributed = NSAttributedString(string: text, attributes: [
            .foregroundColor: color,
            .font: font
        ])
        return attributed.string.isEmpty ? nil : attributed
    }

    var ucfirst: String {
        guard !isEmpty else { return String(self) }
        return replacingCharacters(in: ...startIndex, with: prefix(1).uppercased())
    }

    var urlEncodedQueryItem: String? {
        addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)?
            .replacingOccurrences(of: "+", with: "%2B")
            .replacingOccurrences(of: "/", with: "%2F")
            .replacingOccurrences(of: "=", with: "%3D")
            .replacingOccurrences(of: ">", with: "%3E")
            .replacingOccurrences(of: "<", with: "%3C")
            .replacingOccurrences(of: "@", with: "%40")
            .replacingOccurrences(of: "?", with: "%3F")
            .replacingOccurrences(of: "&", with: "%26")
    }

    var isBlank: Bool { trimmed.isEmpty }

    var isNotBlank: Bool { !trimmed.isEmpty }

    var notEmpty: Self? { isEmpty ? nil : self }
}

extension Optional where Wrapped: StringProtocol {

    var isNilOrEmpty: Bool { self == nil || self!.isEmpty }
}
