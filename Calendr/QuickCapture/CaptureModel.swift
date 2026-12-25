import Foundation

enum CaptureStatus: String, Codable, Sendable {
    case pending
    case converted
    case archived
}

enum CaptureConversionKind: String, Codable, Sendable {
    case reminder
    case event
}

struct CaptureItem: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    private(set) var text: String
    private(set) var detectedURLs: [URL]
    private(set) var tags: [String]
    var status: CaptureStatus
    var convertedKind: CaptureConversionKind?
    let createdAt: Date
    var updatedAt: Date

    private let explicitTags: [String]?

    init(
        id: UUID = UUID(),
        text: String,
        tags: [String] = [],
        status: CaptureStatus = .pending,
        convertedKind: CaptureConversionKind? = nil,
        createdAt: Date,
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.text = text
        let extracted = Self.extractMetadata(from: text)
        detectedURLs = extracted.urls
        self.tags = uniqueTags(in: tags + extracted.tags)
        explicitTags = tags.isEmpty ? nil : uniqueTags(in: tags)
        self.status = status
        self.convertedKind = convertedKind
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
    }

    mutating func updateText(_ text: String, at date: Date) {
        let parsedTags = Set(Self.extractTags(from: self.text).map { $0.lowercased() })
        let explicit = explicitTags ?? tags.filter { !parsedTags.contains($0.lowercased()) }
        self.text = text
        let extracted = Self.extractMetadata(from: text)
        detectedURLs = extracted.urls
        tags = uniqueTags(in: explicit + extracted.tags)
        updatedAt = date
    }

    static func extractMetadata(from text: String) -> (urls: [URL], tags: [String]) {
        let links = detectLinks(in: text)
        let urls = uniqueURLs(in: links)
        let tags = uniqueTags(in: inlineTags(in: text, links: links))
        return (urls, tags)
    }

    static func extractURLs(from text: String) -> [URL] {
        uniqueURLs(in: detectLinks(in: text))
    }

    static func extractTags(from text: String) -> [String] {
        guard text.contains("#") else { return [] }
        return uniqueTags(in: inlineTags(in: text, links: detectLinks(in: text)))
    }

    func matches(query: String) -> Bool {
        let fields = [text] + tags.map { "#\($0)" } + detectedURLs.map(\.absoluteString)
        return query.split(whereSeparator: \.isWhitespace).allSatisfy { term in
            fields.contains { $0.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }
}

/// Fast shared check for links that are safe to open or attach to a calendar item.
enum CaptureLink {
    static let allowedSchemes: Set<String> = ["http", "https", "mailto"]

    static func isSafe(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return allowedSchemes.contains(scheme)
    }
}

private let linkDetector = try! NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
private let tagPattern = try! NSRegularExpression(pattern: #"(?<![\p{L}\p{M}\p{N}_#/])#([\p{L}\p{N}_][\p{L}\p{M}\p{N}_-]*)"#)

/// `NSDataDetector` is shared across threads, so serialize every match through
/// one lock instead of relying on caller discipline.
private let detectorLock = NSLock()

private func detectLinks(in text: String) -> [NSTextCheckingResult] {
    guard text.contains(".") || text.contains(":") else { return [] }
    return detectorLock.withLock {
        linkDetector.matches(in: text, range: NSRange(text.startIndex..., in: text))
    }
}

private func uniqueURLs(in links: [NSTextCheckingResult]) -> [URL] {
    guard !links.isEmpty else { return [] }
    var seen = Set<URL>()
    return links.compactMap(\.url).filter { CaptureLink.isSafe($0) && seen.insert($0).inserted }
}

private func inlineTags(in text: String, links: [NSTextCheckingResult]) -> [String] {
    guard text.contains("#") else { return [] }
    return tagPattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
        guard !links.contains(where: { NSIntersectionRange($0.range, match.range).length > 0 }),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }
}

private func uniqueTags(in tags: [String]) -> [String] {
    var seen = Set<String>()
    return tags.compactMap { tag in
        let normalized = String(tag.trimmingCharacters(in: .whitespacesAndNewlines).drop(while: { $0 == "#" }))
        guard !normalized.isEmpty, seen.insert(normalized.lowercased()).inserted else { return nil }
        return normalized
    }
}
