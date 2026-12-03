import Foundation

/// IDS identifier table: `value SYMBOL` lines (read-only).
/// https://gibberlings3.github.io/iesdp/file_formats/ie_formats/ids.htm
///
/// Header lines vary in practice (`IDS V1.0`, a bare entry count, or blank), so any line whose
/// first token parses as a number (decimal or `0x` hex) is an entry and everything else is
/// skipped. Files may be XOR-encrypted like 2DA.
public struct IDS: Sendable {
    public struct Entry: Equatable, Sendable {
        public let value: Int
        /// The rest of the line, trimmed (simple tables have one word; trigger/action tables
        /// have signatures with spaces).
        public let symbol: String
    }

    public let entries: [Entry]
    private let byValue: [Int: String]
    private let bySymbol: [String: Int]

    public init(bytes: [UInt8]) {
        let plain = TwoDA.decrypt(bytes)
        let text = String(bytes: plain, encoding: .utf8)
            ?? String(bytes: plain, encoding: .windowsCP1252)
            ?? String(decoding: plain, as: UTF8.self)
        self.init(text: text)
    }

    public init(text: String) {
        var entries: [Entry] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let space = trimmed.firstIndex(where: \.isWhitespace),
                  let value = TwoDA.parseInt(String(trimmed[..<space]))
            else { continue }
            let symbol = trimmed[space...].trimmingCharacters(in: .whitespaces)
            guard !symbol.isEmpty else { continue }
            entries.append(Entry(value: value, symbol: symbol))
        }
        self.entries = entries
        // First occurrence wins for both lookups.
        byValue = Dictionary(entries.map { ($0.value, $0.symbol) }, uniquingKeysWith: { first, _ in first })
        bySymbol = Dictionary(entries.map { ($0.symbol.uppercased(), $0.value) }, uniquingKeysWith: { first, _ in first })
    }

    public func symbol(for value: Int) -> String? { byValue[value] }

    /// Case-insensitive.
    public func value(for symbol: String) -> Int? { bySymbol[symbol.uppercased()] }
}
