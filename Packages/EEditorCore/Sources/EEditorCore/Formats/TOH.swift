import Foundation

/// EE talk-table override (`DEFAULT.TOH` inside a save's `BALDUR.SAV`): strings the save adds
/// on top of `dialog.tlk`, such as created characters' biographies and the player's map notes.
///
/// The EE file is self-contained and differs from the IESDP's original-game TOH/TOT pair
/// (https://gibberlings3.github.io/iesdp/file_formats/ie_formats/toh.htm). Layout found in saves
/// (see docs/format-notes.md): a 0x14-byte header (`TLK `, version 2, a dword that varies,
/// entry count, table offset), a table of (strref, text offset from the table's start), then the
/// NUL-terminated texts in table order.
public struct TOH: Equatable, Sendable {
    public static let format = "TOH (EE)"

    public struct Entry: Equatable, Sendable {
        public var strref: StrRef
        /// The text's bytes (UTF-8), without the NUL.
        public var text: [UInt8]
    }

    /// In file order (not sorted: the game keeps them as it added them).
    public private(set) var entries: [Entry] = []
    private var version: UInt32 = 2
    /// The header dword at 0x08: it varies between saves (meaning unknown), so it's kept.
    private var unknown: UInt32 = 0
    /// The file as read, written back while nothing is edited (any layout the writer wouldn't
    /// reproduce survives unchanged).
    private var original: [UInt8]?

    public init(bytes: [UInt8]) throws {
        var r = ByteReader(bytes, format: Self.format)
        let signature = try r.fixedString(4)
        guard signature == "TLK " else { throw FormatError.badSignature(format: Self.format, found: signature) }
        version = try r.u32()
        unknown = try r.u32()
        let count = Int(try r.u32())
        let table = Int(try r.u32())
        // Each entry needs its 8-byte table row and at least a NUL.
        guard count <= bytes.count / 9 else { throw FormatError.countTooLarge(format: Self.format, field: "entries", count: count) }
        guard table <= bytes.count, count * 8 <= bytes.count - table else {
            throw FormatError.outOfBounds(format: Self.format, field: "entry table", offset: table, length: count * 8, fileSize: bytes.count)
        }
        for i in 0 ..< count {
            let strref = bytes.u32(at: table + i * 8)
            let start = table + Int(bytes.u32(at: table + i * 8 + 4))
            guard start < bytes.count else {
                throw FormatError.outOfBounds(format: Self.format, field: "text \(i)", offset: start, length: 1, fileSize: bytes.count)
            }
            guard let end = bytes[start...].firstIndex(of: 0) else {
                throw FormatError.malformedData(format: Self.format, reason: "text \(i) has no terminating NUL")
            }
            entries.append(Entry(strref: strref, text: Array(bytes[start ..< end])))
        }
        original = bytes
    }

    /// An empty override, as a save without custom strings has it.
    public init() {}

    public func string(_ strref: StrRef) -> String? {
        entries.first { $0.strref == strref }.map { String(bytes: $0.text, encoding: .utf8) ?? String(decoding: $0.text, as: UTF8.self) }
    }

    /// Sets a string: replaces the entry's text where it has one, else adds an entry at the end.
    public mutating func setString(_ text: String, for strref: StrRef) {
        let bytes = Array(text.utf8).filter { $0 != 0 }
        if let i = entries.firstIndex(where: { $0.strref == strref }) {
            guard entries[i].text != bytes else { return }
            entries[i].text = bytes
        } else {
            entries.append(Entry(strref: strref, text: bytes))
        }
        original = nil
    }

    /// Removes a string (nothing happens when there's none).
    public mutating func removeString(_ strref: StrRef) {
        guard let i = entries.firstIndex(where: { $0.strref == strref }) else { return }
        entries.remove(at: i)
        original = nil
    }

    /// The first strref the game uses for created characters' biographies.
    public static let firstCustomStrref: StrRef = 0xF0_000D

    /// A strref for a new custom string: above every custom one (0xF00000 and up) in this file
    /// and in `avoiding` (strrefs the save's creatures point at).
    public func newCustomStrref(avoiding: Set<StrRef> = []) -> StrRef {
        let used = Set(entries.map(\.strref)).union(avoiding).filter { $0 >= 0xF0_0000 && $0 < 0xFF00_0000 }
        return max(Self.firstCustomStrref, (used.max() ?? 0) &+ 1)
    }

    public func serialize() -> [UInt8] {
        if let original { return original }
        var w = ByteWriter()
        w.bytes(Array("TLK ".utf8))
        w.u32(version)
        w.u32(unknown)
        w.u32(UInt32(entries.count))
        w.u32(0x14)
        var offset = entries.count * 8
        for entry in entries {
            w.u32(entry.strref)
            w.u32(UInt32(offset))
            offset += entry.text.count + 1
        }
        for entry in entries { w.bytes(entry.text + [0]) }
        return w.bytes
    }

    /// Equal when the content is: an edit undone compares equal to the file it came from.
    public static func == (a: TOH, b: TOH) -> Bool {
        a.entries == b.entries && a.version == b.version && a.unknown == b.unknown
    }

    /// The layout the writer produces, whether or not the file was read that way (for tests).
    func rebuilt() -> [UInt8] {
        var copy = self
        copy.original = nil
        return copy.serialize()
    }
}
