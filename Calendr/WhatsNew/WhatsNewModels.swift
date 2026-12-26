//
//  WhatsNewModels.swift
//  Calendr
//
//  Native What's New domain models, SemVer launch policy, curated highlights
//  catalog, and cached GitHub Release Markdown resolver.
//  Public macOS APIs only.
//

import Foundation

/// Normalized semantic version (`major.minor.patch`) used to compare installed
/// Margin versions against `lastSeenWhatsNewVersion` and cached releases.
struct WhatsNewSemVer: Equatable, Comparable, Sendable {
    let major: Int
    let minor: Int
    let patch: Int

    var normalizedString: String { "\(major).\(minor).\(patch)" }
    var displayTag: String { "v\(normalizedString)" }

    init?(raw: String) {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.lowercased().hasPrefix("margin-") {
            cleaned.removeFirst("margin-".count)
        }
        if cleaned.lowercased().hasPrefix("v") {
            cleaned.removeFirst()
        }
        if let dashIndex = cleaned.firstIndex(of: "-") {
            cleaned = String(cleaned[..<dashIndex])
        }
        if let plusIndex = cleaned.firstIndex(of: "+") {
            cleaned = String(cleaned[..<plusIndex])
        }
        let parts = cleaned.split(separator: ".").map(String.init)
        guard parts.count >= 2, parts.count <= 3,
              let major = Int(parts[0]), major >= 0,
              let minor = Int(parts[1]), minor >= 0 else {
            return nil
        }
        let patch: Int
        if parts.count == 3 {
            guard let parsed = Int(parts[2]), parsed >= 0 else { return nil }
            patch = parsed
        } else {
            patch = 0
        }
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    static func normalized(_ raw: String) -> String {
        WhatsNewSemVer(raw: raw)?.normalizedString ?? raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func < (lhs: WhatsNewSemVer, rhs: WhatsNewSemVer) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        return lhs.patch < rhs.patch
    }
}

/// Interactive deep-link actions attached to What's New highlight cards.
enum WhatsNewAction: Equatable, Sendable {
    case openAppearanceSettings
    case openEdgeDockSettings
    case openCalendarSettings
    case openAgentSettings
    case openAboutSettings
    case openWorkspace
    case openQuickCapture
    case openReleaseURL(URL)
}

/// A single curated highlight item shown inside a What's New release card.
struct WhatsNewFeature: Equatable, Identifiable, Sendable {
    let id: String
    let symbolName: String
    let accentHex: String
    let title: String
    let summary: String
    let action: WhatsNewAction?
    let actionTitle: String?
}

/// A release entry rendered by `WhatsNewViewController`.
struct WhatsNewRelease: Equatable, Identifiable, Sendable {
    var id: String { version }
    let version: String
    let headline: String
    let subtitle: String
    let releaseNotesMarkdown: String?
    let releaseURL: URL
    let features: [WhatsNewFeature]

    var displayVersion: String { "v\(version)" }

    func withReleaseNotes(_ markdown: String?, releaseURL: URL? = nil) -> WhatsNewRelease {
        WhatsNewRelease(
            version: version,
            headline: headline,
            subtitle: subtitle,
            releaseNotesMarkdown: markdown ?? releaseNotesMarkdown,
            releaseURL: releaseURL ?? self.releaseURL,
            features: features
        )
    }
}

/// Launch-time decision for presenting What's New after an upgrade.
enum WhatsNewLaunchDecision: Equatable, Sendable {
    case skip
    case seedCurrentVersionWithoutPresenting(String)
    case present(version: String)
}

/// Pure launch-policy evaluator so upgrade detection is deterministic and unit-tested.
enum WhatsNewPolicy {

    static func evaluateLaunch(
        currentVersion: String,
        lastSeenVersion: String?,
        justUpdatedVersion: String?,
        isFreshWorkspace: Bool,
        isTesting: Bool,
        isUITesting: Bool,
        isPreview: Bool
    ) -> WhatsNewLaunchDecision {
        guard !isTesting, !isUITesting, !isPreview else {
            return .skip
        }

        guard let currentSemVer = WhatsNewSemVer(raw: currentVersion) else {
            return .skip
        }
        let normalizedCurrent = currentSemVer.normalizedString

        // Explicit post-update relaunch from AutoUpdater always presents What's New.
        if let justUpdatedVersion,
           let updatedSemVer = WhatsNewSemVer(raw: justUpdatedVersion),
           updatedSemVer == currentSemVer {
            return .present(version: normalizedCurrent)
        }

        // First launch on a brand-new machine seeds the version silently so
        // First-Run Onboarding remains the sole welcome experience.
        guard let lastSeenVersion, !lastSeenVersion.isEmpty else {
            if isFreshWorkspace {
                return .seedCurrentVersionWithoutPresenting(normalizedCurrent)
            }
            return .present(version: normalizedCurrent)
        }

        guard let lastSeenSemVer = WhatsNewSemVer(raw: lastSeenVersion) else {
            return isFreshWorkspace
                ? .seedCurrentVersionWithoutPresenting(normalizedCurrent)
                : .present(version: normalizedCurrent)
        }

        if currentSemVer > lastSeenSemVer {
            return .present(version: normalizedCurrent)
        }
        return .skip
    }
}

/// Curated bilingual release highlights for Margin releases.
enum WhatsNewCatalog {

    static let fallbackReleasesURL = URL(string: "https://github.com/ber-ners/Margin/releases")!

    static func releaseURL(for version: String) -> URL {
        URL(string: "https://github.com/ber-ners/Margin/releases/tag/margin-v\(version)") ?? fallbackReleasesURL
    }

    /// Ordered newest-first.
    static var curatedReleases: [WhatsNewRelease] {
        [
            WhatsNewRelease(
                version: "0.7.1",
                headline: Strings.WhatsNew.V071.headline,
                subtitle: Strings.WhatsNew.V071.subtitle,
                releaseNotesMarkdown: nil,
                releaseURL: releaseURL(for: "0.7.1"),
                features: [
                    WhatsNewFeature(
                        id: "0.7.1.aiAssistant",
                        symbolName: "sparkles",
                        accentHex: "#439fcf",
                        title: Strings.WhatsNew.V071.aiAssistantTitle,
                        summary: Strings.WhatsNew.V071.aiAssistantSummary,
                        action: .openWorkspace,
                        actionTitle: Strings.WhatsNew.actionOpenWorkspace
                    ),
                    WhatsNewFeature(
                        id: "0.7.1.cockpitQuota",
                        symbolName: "dial.medium",
                        accentHex: "#3eb8a0",
                        title: Strings.WhatsNew.V071.cockpitQuotaTitle,
                        summary: Strings.WhatsNew.V071.cockpitQuotaSummary,
                        action: .openAgentSettings,
                        actionTitle: Strings.WhatsNew.actionConfigure
                    ),
                    WhatsNewFeature(
                        id: "0.7.1.marginCards",
                        symbolName: "calendar.badge.checkmark",
                        accentHex: "#4285f4",
                        title: Strings.WhatsNew.V071.marginCardsTitle,
                        summary: Strings.WhatsNew.V071.marginCardsSummary,
                        action: .openWorkspace,
                        actionTitle: Strings.WhatsNew.actionOpenWorkspace
                    ),
                    WhatsNewFeature(
                        id: "0.7.1.migration",
                        symbolName: "externaldrive.badge.checkmark",
                        accentHex: "#eb803d",
                        title: Strings.WhatsNew.V071.migrationTitle,
                        summary: Strings.WhatsNew.V071.migrationSummary,
                        action: .openAgentSettings,
                        actionTitle: Strings.WhatsNew.actionConfigure
                    )
                ]
            ),
            WhatsNewRelease(
                version: "0.6.0",
                headline: Strings.WhatsNew.V060.headline,
                subtitle: Strings.WhatsNew.V060.subtitle,
                releaseNotesMarkdown: nil,
                releaseURL: releaseURL(for: "0.6.0"),
                features: [
                    WhatsNewFeature(
                        id: "0.6.0.liquidGlass",
                        symbolName: "sparkles",
                        accentHex: "#439fcf",
                        title: Strings.WhatsNew.V060.liquidGlassTitle,
                        summary: Strings.WhatsNew.V060.liquidGlassSummary,
                        action: .openAppearanceSettings,
                        actionTitle: Strings.WhatsNew.actionOpenAppearance
                    ),
                    WhatsNewFeature(
                        id: "0.6.0.desktopSticky",
                        symbolName: "rectangle.on.rectangle.angled",
                        accentHex: "#3eb8a0",
                        title: Strings.WhatsNew.V060.desktopStickyTitle,
                        summary: Strings.WhatsNew.V060.desktopStickySummary,
                        action: .openEdgeDockSettings,
                        actionTitle: Strings.WhatsNew.actionConfigure
                    ),
                    WhatsNewFeature(
                        id: "0.6.0.appleCalendarSync",
                        symbolName: "arrow.triangle.2.circlepath.circle",
                        accentHex: "#4285f4",
                        title: Strings.WhatsNew.V060.calendarSyncTitle,
                        summary: Strings.WhatsNew.V060.calendarSyncSummary,
                        action: .openCalendarSettings,
                        actionTitle: Strings.WhatsNew.actionConfigure
                    ),
                    WhatsNewFeature(
                        id: "0.6.0.flowFocus",
                        symbolName: "timer",
                        accentHex: "#eb803d",
                        title: Strings.WhatsNew.V060.flowFocusTitle,
                        summary: Strings.WhatsNew.V060.flowFocusSummary,
                        action: .openEdgeDockSettings,
                        actionTitle: Strings.WhatsNew.actionConfigure
                    ),
                    WhatsNewFeature(
                        id: "0.6.0.recurrenceNlp",
                        symbolName: "repeat",
                        accentHex: "#9b7ede",
                        title: Strings.WhatsNew.V060.recurrenceNlpTitle,
                        summary: Strings.WhatsNew.V060.recurrenceNlpSummary,
                        action: .openWorkspace,
                        actionTitle: Strings.WhatsNew.actionOpenWorkspace
                    )
                ]
            ),
            WhatsNewRelease(
                version: "0.5.0",
                headline: Strings.WhatsNew.V050.headline,
                subtitle: Strings.WhatsNew.V050.subtitle,
                releaseNotesMarkdown: nil,
                releaseURL: releaseURL(for: "0.5.0"),
                features: [
                    WhatsNewFeature(
                        id: "0.5.0.updater",
                        symbolName: "arrow.down.circle",
                        accentHex: "#3eb8a0",
                        title: Strings.WhatsNew.V050.updaterTitle,
                        summary: Strings.WhatsNew.V050.updaterSummary,
                        action: .openAboutSettings,
                        actionTitle: Strings.WhatsNew.actionOpenAbout
                    ),
                    WhatsNewFeature(
                        id: "0.5.0.guide",
                        symbolName: "map",
                        accentHex: "#4285f4",
                        title: Strings.WhatsNew.V050.guideTitle,
                        summary: Strings.WhatsNew.V050.guideSummary,
                        action: .openWorkspace,
                        actionTitle: Strings.WhatsNew.actionOpenWorkspace
                    ),
                    WhatsNewFeature(
                        id: "0.5.0.agent",
                        symbolName: "terminal",
                        accentHex: "#52b788",
                        title: Strings.WhatsNew.V050.agentTitle,
                        summary: Strings.WhatsNew.V050.agentSummary,
                        action: nil,
                        actionTitle: nil
                    )
                ]
            )
        ]
    }
}

/// Resolves the ordered list of releases to display in `WhatsNewViewController`,
/// combining curated entries with live GitHub Release Markdown cached by `AutoUpdater`.
enum WhatsNewReleaseResolver {

    struct CachedReleasePayload: Equatable, Sendable {
        let version: String
        let markdown: String?
        let htmlURL: URL?
    }

    static func parseCachedRelease(from data: Data?) -> CachedReleasePayload? {
        guard let data else { return nil }
        struct GitHubRelease: Decodable {
            let tag_name: String?
            let name: String?
            let body: String?
            let html_url: URL?
        }
        guard let decoded = try? JSONDecoder().decode(GitHubRelease.self, from: data) else {
            return nil
        }
        let rawTag = decoded.tag_name ?? decoded.name ?? ""
        guard let semVer = WhatsNewSemVer(raw: rawTag) else {
            return nil
        }
        let trimmed = decoded.body?.trimmingCharacters(in: .whitespacesAndNewlines)
        let markdown = (trimmed?.isEmpty == false) ? trimmed : nil
        let url = (decoded.html_url?.scheme?.lowercased() == "https") ? decoded.html_url : nil
        return CachedReleasePayload(version: semVer.normalizedString, markdown: markdown, htmlURL: url)
    }

    /// Returns `(releases, initialSelectedVersion)` so the window always opens on the
    /// most relevant version while allowing users to switch to earlier highlights.
    static func resolve(
        currentVersion: String,
        cachedReleaseData: Data?,
        curated: [WhatsNewRelease] = WhatsNewCatalog.curatedReleases
    ) -> (releases: [WhatsNewRelease], selectedVersion: String) {
        let cached = parseCachedRelease(from: cachedReleaseData)
        var releases = curated.map { entry in
            if let cached, cached.version == entry.version {
                return entry.withReleaseNotes(cached.markdown, releaseURL: cached.htmlURL)
            }
            return entry
        }

        let currentSemVer = WhatsNewSemVer(raw: currentVersion)
        let latestCuratedSemVer = releases.first.flatMap { WhatsNewSemVer(raw: $0.version) }

        if let currentSemVer {
            let normalized = currentSemVer.normalizedString
            if releases.contains(where: { $0.version == normalized }) {
                return (releases, normalized)
            }

            // For a future release newer than the latest curated highlights (e.g. 0.6.1 / 0.7.0),
            // synthesize a live entry backed by cached GitHub Release Markdown so users never see
            // stale notes after updating.
            let isNewerThanCurated = latestCuratedSemVer.map { currentSemVer > $0 } ?? true
            if isNewerThanCurated {
                let matchingCache = (cached?.version == normalized) ? cached : nil
                let dynamicRelease = WhatsNewRelease(
                    version: normalized,
                    headline: Strings.WhatsNew.updatedHeadline("v\(normalized)"),
                    subtitle: matchingCache?.markdown != nil
                        ? Strings.WhatsNew.autoReleaseNotesSubtitle
                        : Strings.WhatsNew.githubNotesFallbackSubtitle,
                    releaseNotesMarkdown: matchingCache?.markdown,
                    releaseURL: matchingCache?.htmlURL ?? WhatsNewCatalog.releaseURL(for: normalized),
                    features: []
                )
                releases.insert(dynamicRelease, at: 0)
                return (releases, normalized)
            }
        }

        let fallbackVersion = releases.first?.version ?? WhatsNewSemVer.normalized(currentVersion)
        return (releases, fallbackVersion)
    }
}
