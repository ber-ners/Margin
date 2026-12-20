//
//  OnboardingL10n.swift
//  Calendr
//
//  Localization lookup helper for the unified Workspace onboarding guide.
//

import Foundation

enum OnboardingL10n {
    static func string(_ key: String) -> String {
        NSLocalizedString(key, bundle: .main, comment: "")
    }
}
