import Foundation

/// 2DA V1.0 text table (read-only).
/// https://gibberlings3.github.io/iesdp/file_formats/ie_formats/2da.htm
public struct TwoDA: Sendable {
    public static let format = "2DA"

    public struct Row: Equatable, Sendable {
        public let label: String
        /// Cells as written. May be shorter than `columns` (missing cells use the default) or
        /// longer (extra cells have no column name).
        public let values: [String]
    }

    public let defaultValue: String
    public let columns: [String]
    public let rows: [Row]

    public init(bytes: [UInt8]) throws {
        let plain = Self.decrypt(bytes)
        let text = String(bytes: plain, encoding: .utf8)
            ?? String(bytes: plain, encoding: .windowsCP1252)
            ?? String(decoding: plain, as: UTF8.self)
        try self.init(text: text)
    }

    public init(text: String) throws {
        let lines = text.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r\n" || $0 == "\r" }
        let tokenized = lines.map { $0.split(whereSeparator: \.isWhitespace).map(String.init) }

        guard let signature = tokenized.first,
              signature.count >= 2,
              signature[0].uppercased() == "2DA",
              signature[1].uppercased() == "V1.0"
        else {
            throw FormatError.malformedText(format: Self.format, line: 1, reason: "missing '2DA V1.0' signature")
        }
        // Line 2 is the default value; it may be blank.
        defaultValue = tokenized.count > 1 ? tokenized[1].first ?? "" : ""

        // Line 3 onwards: the first non-blank line is the column header, the rest are rows.
        var remaining = tokenized.dropFirst(2).filter { !$0.isEmpty }[...]
        guard let header = remaining.popFirst() else {
            throw FormatError.malformedText(format: Self.format, line: 3, reason: "missing column header line")
        }
        columns = header
        rows = remaining.map { Row(label: $0[0], values: Array($0.dropFirst())) }
    }

    public init(contentsOf url: URL) throws {
        try self.init(bytes: Array(try Data(contentsOf: url)))
    }

    public var rowLabels: [String] { rows.map(\.label) }

    public func rowIndex(_ label: String) -> Int? {
        let key = label.uppercased()
        return rows.firstIndex { $0.label.uppercased() == key }
    }

    public func columnIndex(_ name: String) -> Int? {
        let key = name.uppercased()
        return columns.firstIndex { $0.uppercased() == key }
    }

    /// Cell by index; missing cells give `defaultValue`. Nil only if `row` is out of range.
    public func value(rowIndex row: Int, columnIndex column: Int) -> String? {
        guard rows.indices.contains(row), column >= 0 else { return nil }
        let values = rows[row].values
        return values.indices.contains(column) ? values[column] : defaultValue
    }

    /// Cell by row label and column name (both case-insensitive, first match wins).
    public func value(row: String, column: String) -> String? {
        guard let r = rowIndex(row), let c = columnIndex(column) else { return nil }
        return value(rowIndex: r, columnIndex: c)
    }

    /// Integer cell; accepts decimal and `0x` hex, with an optional sign.
    public func int(row: String, column: String) -> Int? {
        value(row: row, column: column).flatMap(Self.parseInt)
    }

    public func int(rowIndex row: Int, columnIndex column: Int) -> Int? {
        value(rowIndex: row, columnIndex: column).flatMap(Self.parseInt)
    }

    static func parseInt(_ s: String) -> Int? {
        var body = Substring(s)
        var negative = false
        if body.first == "-" || body.first == "+" {
            negative = body.first == "-"
            body = body.dropFirst()
        }
        let value: Int?
        if body.lowercased().hasPrefix("0x") {
            value = Int(body.dropFirst(2), radix: 16)
        } else {
            value = Int(body)
        }
        return value.map { negative ? -$0 : $0 }
    }

    // MARK: Encryption
    // https://gibberlings3.github.io/iesdp/file_formats/ie_formats/encryption.htm

    static let xorKey: [UInt8] = [
        0x88, 0xA8, 0x8F, 0xBA, 0x8A, 0xD3, 0xB9, 0xF5, 0xED, 0xB1, 0xCF, 0xEA, 0xAA, 0xE4, 0xB5, 0xFB,
        0xEB, 0x82, 0xF9, 0x90, 0xCA, 0xC9, 0xB5, 0xE7, 0xDC, 0x8E, 0xB7, 0xAC, 0xEE, 0xF7, 0xE0, 0xCA,
        0x8E, 0xEA, 0xCA, 0x80, 0xCE, 0xC5, 0xAD, 0xB7, 0xC4, 0xD0, 0x84, 0x93, 0xD5, 0xF0, 0xEB, 0xC8,
        0xB4, 0x9D, 0xCC, 0xAF, 0xA5, 0x95, 0xBA, 0x99, 0x87, 0xD2, 0x9D, 0xE3, 0x91, 0xBA, 0x90, 0xCA,
    ]

    /// Returns plaintext: encrypted files start with `FF FF`, followed by the XOR'd text.
    static func decrypt(_ bytes: [UInt8]) -> [UInt8] {
        guard bytes.count >= 2, bytes[0] == 0xFF, bytes[1] == 0xFF else { return bytes }
        return bytes.dropFirst(2).enumerated().map { $0.element ^ xorKey[$0.offset % xorKey.count] }
    }
}
