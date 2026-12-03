import Foundation

/// A string reference into a TLK file. `0xFFFFFFFF` means "no string".
public typealias StrRef = UInt32

/// TLK V1 string table (read-only).
/// https://gibberlings3.github.io/iesdp/file_formats/ie_formats/tlk_v1.htm
///
/// Entries are decoded on demand, so opening a large `dialog.tlk` only validates the header and
/// entry table, and one corrupt entry doesn't make the whole file unusable.
public struct TLK: Sendable {
    public static let format = "TLK V1"
    static let headerSize = 0x12
    static let entrySize = 0x1A
    public static let noString: StrRef = 0xFFFF_FFFF

    /// One TLK V1 entry, as stored.
    public struct Entry: Equatable, Sendable {
        public var flags: UInt16
        public var sound: ResRef
        public var volumeVariance: UInt32
        public var pitchVariance: UInt32
        /// Relative to `stringDataOffset`.
        public var offset: UInt32
        public var length: UInt32

        public var hasText: Bool { flags & 0x1 != 0 }
        public var hasSound: Bool { flags & 0x2 != 0 }
    }

    public let languageID: UInt16
    public let count: Int
    public let stringDataOffset: Int
    private let reader: ByteReader

    public init(bytes: [UInt8]) throws {
        var r = ByteReader(bytes, format: Self.format)
        let signature = try r.fixedString(4)
        guard signature == "TLK " else { throw FormatError.badSignature(format: Self.format, found: signature) }
        let version = try r.fixedString(4)
        guard version == "V1  " else { throw FormatError.unsupportedVersion(format: Self.format, found: version) }
        languageID = try r.u16()
        count = Int(try r.u32())
        stringDataOffset = Int(try r.u32())
        try r.checkRegion(offset: Self.headerSize, count: count, size: Self.entrySize, field: "entries")
        try r.checkRegion(offset: stringDataOffset, count: 0, size: 1, field: "string data offset")
        reader = r
    }

    public init(contentsOf url: URL) throws {
        try self.init(bytes: Array(try Data(contentsOf: url)))
    }

    /// The raw entry, or nil if `strref` is out of range.
    public func entry(_ strref: StrRef) throws -> Entry? {
        guard strref != Self.noString, Int(strref) < count else { return nil }
        var r = reader
        try r.seek(to: Self.headerSize + Int(strref) * Self.entrySize)
        return Entry(
            flags: try r.u16(),
            sound: try r.resRef(),
            volumeVariance: try r.u32(),
            pitchVariance: try r.u32(),
            offset: try r.u32(),
            length: try r.u32()
        )
    }

    /// The text for `strref`, or nil if it's out of range or `0xFFFFFFFF`. Throws if the entry
    /// points outside the file. Text is cut at the first NUL within the stored length.
    public func string(_ strref: StrRef) throws -> String? {
        guard let entry = try entry(strref) else { return nil }
        let (start, overflow) = stringDataOffset.addingReportingOverflow(Int(entry.offset))
        guard !overflow else {
            throw FormatError.outOfBounds(format: Self.format, field: "string \(strref)", offset: Int.max,
                                          length: Int(entry.length), fileSize: reader.count)
        }
        let raw = try reader.slice(offset: start, count: Int(entry.length), field: "string \(strref)")
        let text = raw.prefix { $0 != 0 }
        return String(bytes: text, encoding: .utf8)
            ?? String(bytes: text, encoding: .windowsCP1252)
            ?? String(decoding: text, as: UTF8.self)
    }
}
