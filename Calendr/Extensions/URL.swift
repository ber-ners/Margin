//
//  URL.swift
//  Calendr
//
//  Created by Paker on 04/09/2024.
//

import Foundation

extension URL {

    init(parse string: String) throws {
        try self.init(string, strategy: .url)
    }
}
