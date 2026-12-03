/// An 8-byte resource reference. The raw bytes are kept exactly, including any bytes after
/// the first NUL, so writing back never changes them.
/// https://gibberlings3.github.io/iesdp/file_formats/general.htm
public struct ResRef: Hashable, Sendable, CustomStringConvertible {
    public static let size = 8

    public let raw: [UInt8]

    /// `raw` must be exactly 8 bytes; shorter input is NUL-padded, longer is truncated.
    public init(raw: [UInt8]) {
        if raw.count == Self.size {
            self.raw = raw
        } else {
            self.raw = Array(raw.prefix(Self.size)) + Array(repeating: 0, count: max(0, Self.size - raw.count))
        }
    }

    /// Builds a resref from a name, NUL-padded. Names longer than 8 bytes are truncated.
    public init(_ name: String) {
        self.init(raw: Array(name.utf8.prefix(Self.size)))
    }

    /// The name up to the first NUL, as Latin-1.
    public var name: String {
        latin1(raw.prefix { $0 != 0 })
    }

    public var isEmpty: Bool { raw.first == 0 || raw.first == nil }

    public var description: String { name }

    /// Case-insensitive name comparison, as the engine resolves resrefs.
    public func matches(_ other: ResRef) -> Bool {
        name.uppercased() == other.name.uppercased()
    }
}

/// Bytes as Latin-1 text, as the games store names (each byte one character). ASCII, nearly
/// always the case, takes a fast path: the bytes are already UTF-8.
func latin1(_ bytes: some Collection<UInt8>) -> String {
    bytes.allSatisfy { $0 < 0x80 }
        ? String(decoding: bytes, as: UTF8.self)
        : String(decoding: bytes.map { UInt16($0) }, as: UTF16.self)
}
