//
//  SyncLocalizations.swift
//  Calendr
//
//  Created by Paker on 22/09/2024.
//

import Foundation

struct SyncLocalizations {

    struct Error: LocalizedError {

        let message: String

        init(_ message: String) {
            self.message = message
        }

        var errorDescription: String? { message }
    }

    static func main() throws {

        guard let srcRoot = ProcessInfo.processInfo.environment["SRCROOT"] else {
            throw Error("Missing SRCROOT environment variable.")
        }
        guard let targetName = ProcessInfo.processInfo.environment["TARGET_NAME"] else {
            throw Error("Missing TARGET_NAME environment variable.")
        }
        let assetsPath = "\(srcRoot)/\(targetName)/Assets"

        // Function to get supported languages based on .lproj directories
        func getSupportedLanguages() throws -> [String] {
            let fileManager = FileManager.default
            guard let contents = try? fileManager.contentsOfDirectory(atPath: assetsPath) else {
                throw Error("Failed to read Assets directory.")
            }

            return contents.compactMap { item -> String? in
                if item.hasSuffix(".lproj"), item != "en.lproj" {
                    return String(item.dropLast(6)) // Remove ".lproj"
                }
                return nil
            }
        }

        // Function to parse a localization file into a dictionary
        func parseLocalizationFile(at path: String) throws -> (header: String, keys: [String], result: [String: String]) {
            guard let contents = try? String(contentsOfFile: path, encoding: .utf8) else {
                throw Error("Failed to read file at path: \(path)")
            }

            guard contents.hasPrefix("/*") else {
                throw Error("Missing header comment in file at path: \(path)")
            }

            var header = ""
            var keys: [String] = []
            var result: [String: String] = [:]

            var error: Error?

            var parsingHeader = true
            var inBlockComment = false

            contents.enumerateLines { rawLine, stop in
                let trimmed = rawLine.trimmingCharacters(in: .whitespaces)

                guard !parsingHeader else {
                    header.append(rawLine + "\n")
                    parsingHeader = !trimmed.hasSuffix("*/")
                    return
                }

                if inBlockComment {
                    if trimmed.contains("*/") {
                        inBlockComment = false
                    }
                    return
                }

                guard !trimmed.isEmpty else {
                    keys.append("")
                    return
                }

                if trimmed.hasPrefix("/*") {
                    if !trimmed.contains("*/") {
                        inBlockComment = true
                    }
                    return
                }

                guard !trimmed.hasPrefix("//") else {
                    return
                }

                let components = trimmed.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                guard components.count == 2,
                      components[0].hasPrefix("\""), components[0].hasSuffix("\""), components[0].count >= 2,
                      components[1].hasPrefix("\""), components[1].hasSuffix("\";"), components[1].count >= 3 else {
                    error = Error("Corrupted localization file at path: \(path)\nLine: \(trimmed)")
                    stop = true
                    return
                }
                let key = String(components[0].dropFirst().dropLast())
                let value = String(components[1].dropFirst().dropLast(2))
                if result[key] != nil {
                    error = Error("Duplicate localization key '\(key)' at path: \(path)")
                    stop = true
                    return
                }
                keys.append(key)
                result[key] = value
            }

            if let error {
                throw error
            }

            return (header, keys, result)
        }

        func writeFile(content: String, to path: String) throws {
            do {
                try content.write(toFile: path, atomically: true, encoding: .utf8)
            } catch {
                throw Error("Failed to write file at path: \(path)")
            }
        }

        // Function to sync localizations
        func syncLocalizations() throws {
            let enLocalizationPath = "\(assetsPath)/en.lproj/Localizable.strings"
            let (_, lineKeys, enLocalizations) = try parseLocalizationFile(at: enLocalizationPath)
            let supportedLanguages = try getSupportedLanguages()

            print("Supported languages:", supportedLanguages)

            var missingLang: [(lang: String, path: String, count: Int)] = []

            for language in supportedLanguages {
                let localizationPath = "\(assetsPath)/\(language).lproj/Localizable.strings"
                var (header, _, localizations) = try parseLocalizationFile(at: localizationPath)

                var hasMissing = false
                var missingKeys: Set<String> = []

                // Add missing keys
                for (key, value) in enLocalizations {
                    if localizations[key] == nil {
                        missingKeys.insert(key)
                        localizations[key] = value
                        hasMissing = true
                    }
                }

                // Remove non-existing keys
                for key in localizations.keys where enLocalizations[key] == nil {
                    localizations.removeValue(forKey: key)
                }

                var content = header
                for key in lineKeys {
                    guard !key.isEmpty else {
                        content.append("\n")
                        continue
                    }
                    let value = localizations[key]!
                    let comment = missingKeys.contains(key) ? "//" : ""

                    content.append("\(comment)\"\(key)\" = \"\(value)\";\n")
                }

                // Write updated localizations back to the file
                try writeFile(content: content, to: localizationPath)

                if hasMissing {
                    let path = "\(targetName)/Assets/\(language).lproj/Localizable.strings"
                    missingLang.append((language, path, missingKeys.count))
                }
            }

            let body = missingLang.map { lang, path, count in

                let locale = Locale(identifier: lang)
                let enLocale = Locale(identifier: "en")
                let nativeName = locale.localizedString(forIdentifier: lang) ?? ""
                let englishName = enLocale.localizedString(forIdentifier: lang) ?? ""
                let languageNames = [englishName, nativeName, "(\(lang))"].joined(separator: " - ")

                return "[\(languageNames)](\(path))|\(count)"

            }.sorted().joined(separator: "\n")

            let missingTranslationsPath = "\(srcRoot)/MISSING_TRANSLATIONS.md"

            guard !body.isEmpty else {
                if FileManager.default.fileExists(atPath: missingTranslationsPath) {
                    try FileManager.default.removeItem(atPath: missingTranslationsPath)
                }
                return
            }

            let content = "# The following languages have missing translations\n"
            + "Language|Count\n"
            + "-|-"
            + "\n\(body)\n\n"
            + "Feel free to open a new issue or pull request with the missing values.\n\n"
            + "All missing translations in the files start with a `//`.\n\n"
            + "<sub>This file is auto-generated and should be always up to date.</sub>\n"

            try writeFile(content: content, to: missingTranslationsPath)
        }

        try syncLocalizations()
    }
}

do {
    try SyncLocalizations.main()
} catch {
    print("error: \(error.localizedDescription)")
    exit(1)
}
