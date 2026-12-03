import Foundation

/// An INI text resource (EE animation definitions such as `6100.INI`): `[section]` headers and
/// `key=value` lines; `//` and `;` start comments. Sections and keys are case-insensitive; the
/// first of a repeated key wins. Read-only.
public struct INI: Sendable, Equatable {
    public static let format = "INI"

    /// Lower-cased section name → lower-cased key → value (trimmed).
    public let sections: [String: [String: String]]

    public init(bytes: [UInt8]) {
        let text = String(bytes: bytes, encoding: .utf8) ?? String(decoding: bytes, as: UTF8.self)
        var sections: [String: [String: String]] = [:]
        var current = ""
        for rawLine in text.split(whereSeparator: \.isNewline) {
            var line = Substring(rawLine)
            for marker in ["//", ";"] { if let range = line.range(of: marker) { line = line[..<range.lowerBound] } }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            if trimmed.hasPrefix("["), trimmed.hasSuffix("]") {
                current = trimmed.dropFirst().dropLast().trimmingCharacters(in: .whitespaces).lowercased()
                continue
            }
            guard let equals = trimmed.firstIndex(of: "=") else { continue }
            let key = trimmed[..<equals].trimmingCharacters(in: .whitespaces).lowercased()
            let value = trimmed[trimmed.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            if sections[current]?[key] == nil { sections[current, default: [:]][key] = value }
        }
        self.sections = sections
    }

    public func value(_ section: String, _ key: String) -> String? {
        sections[section.lowercased()]?[key.lowercased()]
    }
}
