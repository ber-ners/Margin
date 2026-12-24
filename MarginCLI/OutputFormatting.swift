import Foundation

/// Renders structured envelopes, human summaries and errors to the expected file descriptors.
enum OutputFormatting {
    static let apiVersion = "1"

    static func write(_ result: CLIResult, options: GlobalOptions) {
        if options.human {
            print(humanDescription(result))
        } else {
            print(encode(result.envelope, pretty: options.pretty))
        }
    }

    static func writeError(_ error: CLIError, options: GlobalOptions) {
        let payload: [String: JSONValue] = [
            "ok": .bool(false),
            "error": .object([
                "code": .string(error.code),
                "rpcCode": .number(Double(error.rpcCode)),
                "message": .string(error.message),
                "retryable": .bool(error.isRetryable),
                "hint": error.hint.map(JSONValue.string) ?? .null,
                "details": error.details.map(JSONValue.object) ?? .null,
            ]),
        ]
        if options.human {
            var line = "error: \(error.message)"
            if let hint = error.hint { line += "\nhint: \(hint)" }
            FileHandle.standardError.write(Data((line + "\n").utf8))
        } else {
            FileHandle.standardError.write(Data((encode(payload, pretty: options.pretty) + "\n").utf8))
        }
    }

    static func writeText(_ text: String, options: GlobalOptions) {
        if options.human {
            print(text)
        } else {
            print(encode(["ok": .bool(true), "apiVersion": .string(apiVersion), "data": .object(["text": .string(text)])], pretty: options.pretty))
        }
    }

    static func encode(_ value: [String: JSONValue], pretty: Bool) -> String {
        var options: JSONSerialization.WritingOptions = [.sortedKeys, .fragmentsAllowed]
        if pretty { options.insert(.prettyPrinted) }
        guard let data = try? JSONSerialization.data(withJSONObject: JSONValue.foundationObject(value), options: options),
              let text = String(data: data, encoding: .utf8) else {
            return "{\"ok\":false}"
        }
        return text
    }

    static func humanDescription(_ result: CLIResult) -> String {
        var lines: [String] = []
        if let operation = result.operationId.stringValue {
            lines.append("operation: \(operation)")
        }
        if let data = result.data.objectValue {
            for (key, value) in data.sorted(by: { $0.key < $1.key }) {
                lines.append("\(key): \(compact(value))")
            }
            if data.isEmpty { lines.append(compact(result.data)) }
        } else {
            lines.append(compact(result.data))
        }
        for warning in result.warnings {
            lines.append("warning: \(compact(warning))")
        }
        return lines.isEmpty ? "ok" : lines.joined(separator: "\n")
    }

    static func compact(_ value: JSONValue) -> String {
        switch value {
        case .null: return "-"
        case .bool(let bool): return bool ? "true" : "false"
        case .number(let number):
            if let integer = Int(exactly: number) { return String(integer) }
            return String(number)
        case .string(let string): return string
        case .array(let values): return values.map(compact).joined(separator: ", ")
        case .object(let object):
            return object.sorted(by: { $0.key < $1.key })
                .map { "\($0.key)=\(compact($0.value))" }
                .joined(separator: " ")
        }
    }
}

// MARK: - Pretty tables

struct Table {
    let columns: [String]
    let rows: [[String]]

    init(columns: [String], rows: [[String]]) {
        self.columns = columns
        self.rows = rows
    }

    func render() -> String {
        let widths = columns.enumerated().map { index, column in
            max(column.count, rows.map { $0.indices.contains(index) ? $0[index].count : 0 }.max() ?? 0)
        }
        func line(_ values: [String]) -> String {
            values.enumerated().map { index, value in
                value.padding(toLength: widths[index], withPad: " ", startingAt: 0)
            }.joined(separator: "  ").trimmingCharacters(in: .whitespaces)
        }
        var output = [line(columns), widths.map { String(repeating: "-", count: $0) }.joined(separator: "  ")]
        output.append(contentsOf: rows.map(line))
        return output.joined(separator: "\n")
    }
}

enum ResultFormatter {
    /// Converts common list results into a compact table for --human mode.
    static func table(from data: [String: JSONValue]) -> String? {
        let rowsValue = data["items"]?.arrayValue
            ?? data["tasks"]?.arrayValue
            ?? data["events"]?.arrayValue
            ?? data["lists"]?.arrayValue
            ?? data["blocks"]?.arrayValue
            ?? data["captures"]?.arrayValue
            ?? data["results"]?.arrayValue
        guard let rowsValue, !rowsValue.isEmpty else { return nil }
        let objects = rowsValue.compactMap(\.objectValue)
        guard !objects.isEmpty else { return nil }

        let preferred = ["id", "title", "status", "bucket", "due", "start", "end", "kind", "list", "createdAt"]
        let columns = preferred.filter { key in objects.contains { $0.keys.contains(key) } }
        let actualColumns = columns.isEmpty ? Array(objects.first?.keys.sorted().prefix(4) ?? []) : columns
        let table = Table(columns: actualColumns, rows: objects.map { object in
            actualColumns.map { key in OutputFormatting.compact(object[key] ?? .null) }
        })
        return table.render()
    }
}
