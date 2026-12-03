import Foundation

/// One file inside a SAV archive. The compressed bytes are the source of truth, so an entry
/// that isn't edited is written back exactly as read.
public struct SAVEntry: Equatable, Sendable {
    /// Largest uncompressed size we'll allocate for (real members are well under 1 MB).
    public static let maxUncompressedSize = 64 << 20

    /// The name as stored, including its terminating NUL.
    public let nameBytes: [UInt8]
    public private(set) var uncompressedSize: Int
    public private(set) var compressed: [UInt8]

    /// e.g. `AR0602.ARE`.
    public var name: String { fixedText(nameBytes[...]) }

    /// The decompressed file. Throws if the stream is corrupt or doesn't match its declared size.
    public func data() throws -> [UInt8] {
        try Zlib.inflate(compressed, expectedSize: uncompressedSize)
    }

    /// A new entry, compressed at level 9 as the engine does.
    public init(name: String, data: [UInt8]) throws {
        let bytes = Array(name.utf8)
        guard !bytes.isEmpty, bytes.count < 255, !bytes.contains(0) else {
            throw FormatError.invalidModel(format: SAV.format, reason: "invalid entry name '\(name)'")
        }
        try self.init(nameBytes: bytes + [0], data: data)
    }

    init(nameBytes: [UInt8], data: [UInt8]) throws {
        guard data.count <= Self.maxUncompressedSize else {
            throw FormatError.invalidModel(format: SAV.format, reason: "entry larger than \(Self.maxUncompressedSize) bytes")
        }
        self.nameBytes = nameBytes
        self.uncompressedSize = data.count
        self.compressed = try Zlib.deflate(data)
    }

    init(nameBytes: [UInt8], uncompressedSize: Int, compressed: [UInt8]) {
        self.nameBytes = nameBytes
        self.uncompressedSize = uncompressedSize
        self.compressed = compressed
    }

    /// Replaces the contents (recompressed at level 9); the name is unchanged.
    public mutating func setData(_ data: [UInt8]) throws {
        self = try SAVEntry(nameBytes: nameBytes, data: data)
    }
}

/// SAV V1.0: the zlib-compressed archive (`BALDUR.SAV`) of area, worldmap, store and other
/// files a save has touched. Sequential entries; no offsets to maintain.
/// https://gibberlings3.github.io/iesdp/file_formats/ie_formats/sav_v1.htm
public struct SAV: Equatable, Sendable {
    public static let format = "SAV V1.0"
    static let maxNameLength = 255

    public var entries: [SAVEntry]
    /// Bytes after the last entry (none in real saves), kept as read.
    var trailing: [UInt8]

    public init(entries: [SAVEntry] = []) {
        self.entries = entries
        self.trailing = []
    }

    public init(bytes: [UInt8]) throws {
        var r = ByteReader(bytes, format: Self.format)
        let signature = try r.fixedString(4)
        guard signature == "SAV " else { throw FormatError.badSignature(format: Self.format, found: signature) }
        let version = try r.fixedString(4)
        guard version == "V1.0" else { throw FormatError.unsupportedVersion(format: Self.format, found: version) }

        var entries: [SAVEntry] = []
        // An entry needs at least 12 bytes of header; anything shorter at the end is trailing data.
        while r.remaining >= 12 {
            let index = entries.count
            let nameLength = Int(try r.u32())
            guard nameLength > 0, nameLength <= Self.maxNameLength else {
                throw FormatError.countTooLarge(format: Self.format, field: "entry \(index) name length", count: nameLength)
            }
            let nameBytes = try r.bytes(nameLength)
            let uncompressedSize = Int(try r.u32())
            let compressedSize = Int(try r.u32())
            guard uncompressedSize <= SAVEntry.maxUncompressedSize else {
                throw FormatError.countTooLarge(format: Self.format, field: "entry \(index) uncompressed size", count: uncompressedSize)
            }
            guard compressedSize <= r.remaining else {
                throw FormatError.outOfBounds(format: Self.format, field: "entry \(index) data", offset: r.offset,
                                              length: compressedSize, fileSize: r.count)
            }
            entries.append(SAVEntry(nameBytes: nameBytes, uncompressedSize: uncompressedSize,
                                    compressed: try r.bytes(compressedSize)))
        }
        self.entries = entries
        trailing = try r.bytes(r.remaining)
    }

    public init(contentsOf url: URL) throws {
        try self.init(bytes: Array(try Data(contentsOf: url)))
    }

    /// The first entry with this name (case-insensitive).
    public func entry(named name: String) -> SAVEntry? {
        entryIndex(named: name).map { entries[$0] }
    }

    public func entryIndex(named name: String) -> Int? {
        let key = name.uppercased()
        return entries.firstIndex { $0.name.uppercased() == key }
    }

    /// Replaces a member's contents, or adds it where the engine puts new members: among the area
    /// and store members, sorted by name (e.g. `AR4000.are, BAG02.sto, BAG29.sto`, then the world
    /// map and `DEFAULT.toh`). Compressed at level 9, which matches the engine byte for byte.
    /// Other members are untouched.
    public mutating func setMember(name: String, data: [UInt8]) throws {
        if let index = entryIndex(named: name) {
            try entries[index].setData(data)
            return
        }
        let entry = try SAVEntry(name: name, data: data)
        let key = name.uppercased()
        func isAreaOrStore(_ e: SAVEntry) -> Bool {
            let n = e.name.uppercased()
            return n.hasSuffix(".ARE") || n.hasSuffix(".STO")
        }
        let index: Int
        if key.hasSuffix(".ARE") || key.hasSuffix(".STO") {
            index = entries.firstIndex { isAreaOrStore($0) && $0.name.uppercased() > key }
                ?? entries.lastIndex(where: isAreaOrStore).map { $0 + 1 }
                ?? 0
        } else {
            // Anything else (the talk-table override) after the world map, as the engine writes it
            // (every fixture: areas and stores by name, the .WMP, DEFAULT.TOH, then PST:EE's OPTIONS.LUA).
            index = entries.lastIndex { $0.name.uppercased().hasSuffix(".WMP") }.map { $0 + 1 }
                ?? entries.lastIndex(where: isAreaOrStore).map { $0 + 1 }
                ?? entries.count
        }
        entries.insert(entry, at: index)
    }

    public func serialize() -> [UInt8] {
        var w = ByteWriter(capacity: 8 + entries.reduce(0) { $0 + 12 + $1.nameBytes.count + $1.compressed.count })
        w.bytes(Array("SAV V1.0".utf8))
        for e in entries {
            w.u32(UInt32(e.nameBytes.count))
            w.bytes(e.nameBytes)
            w.u32(UInt32(e.uncompressedSize))
            w.u32(UInt32(e.compressed.count))
            w.bytes(e.compressed)
        }
        w.bytes(trailing)
        return w.bytes
    }
}
