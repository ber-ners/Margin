//
//  BundleInfo.swift
//  Calendr
//
//  Created by Paker on 16/06/2026.
//

import Foundation

struct BundleInfo {
    let bundleURL: URL
}

extension BundleInfo {

    static let main = Self(bundleURL: Bundle.main.bundleURL)
}
