/// BIFF V1 archive (read-only). Only the header and entry tables are read up front; resource
/// data is read on request from the underlying `ByteSource`.
/// https://gibberlings3.github.io/iesdp/file_formats/ie_formats/bif_v1.htm
public struct BIF: Sendable {
    public static let format = "BIFF V1"
    static let headerSize = 0x14
    static let fileEntrySize = 0x10
    static let tilesetEntrySize = 0x14

    public struct FileEntry: Equatable, Sendable {
        public let locator: UInt32
        public let offset: Int
        public let size: Int
        public let type: ResourceType
        /// Only bits 13-0 of the locator identify the file.
        public var fileIndex: Int { Int(locator & 0x3FFF) }
    }

    public struct TilesetEntry: Equatable, Sendable {
        public let locator: UInt32
        public let offset: Int
        public let tileCount: Int
        public let tileSize: Int
        public let type: ResourceType
        public var tilesetIndex: Int { Int((locator >> 14) & 0x3F) }
    }

    public let source: any ByteSource
    public let files: [Int: FileEntry]
    public let tilesets: [Int: TilesetEntry]

    public init(source: any ByteSource) throws {
        let format = "\(Self.format) (\(source.name))"
        guard source.size >= Self.headerSize else {
            throw FormatError.truncated(format: format, offset: 0, needed: Self.headerSize, available: source.size)
        }
        var header = ByteReader(try source.read(offset: 0, count: Self.headerSize), format: format)
        let signature = try header.fixedString(4)
        let version = try header.fixedString(4)
        switch signature {
        case "BIFF":
            guard version == "V1  " else { throw FormatError.unsupportedVersion(format: format, found: version) }
        case "BIFC", "BIF ":
            throw FormatError.unsupported(format: format, reason: "compressed BIF ('\(signature)')")
        default:
            throw FormatError.badSignature(format: format, found: signature)
        }
        let fileCount = Int(try header.u32())
        let tilesetCount = Int(try header.u32())
        let tableOffset = Int(try header.u32())

        // Validate the table sizes before reading; source.read checks the offset.
        let fileBytes = try Self.regionLength(count: fileCount, size: Self.fileEntrySize, field: "file entries", format: format, limit: source.size)
        let tilesetBytes = try Self.regionLength(count: tilesetCount, size: Self.tilesetEntrySize, field: "tileset entries", format: format, limit: source.size)
        var tables = ByteReader(try source.read(offset: tableOffset, count: fileBytes + tilesetBytes), format: format)

        var files: [Int: FileEntry] = [:]
        files.reserveCapacity(fileCount)
        for _ in 0 ..< fileCount {
            let entry = FileEntry(locator: try tables.u32(), offset: Int(try tables.u32()), size: Int(try tables.u32()),
                                  type: ResourceType(rawValue: try tables.u16()))
            try tables.skip(2)
            if files[entry.fileIndex] == nil { files[entry.fileIndex] = entry }
        }
        var tilesets: [Int: TilesetEntry] = [:]
        for _ in 0 ..< tilesetCount {
            let entry = TilesetEntry(locator: try tables.u32(), offset: Int(try tables.u32()), tileCount: Int(try tables.u32()),
                                     tileSize: Int(try tables.u32()), type: ResourceType(rawValue: try tables.u16()))
            try tables.skip(2)
            if tilesets[entry.tilesetIndex] == nil { tilesets[entry.tilesetIndex] = entry }
        }

        self.source = source
        self.files = files
        self.tilesets = tilesets
    }

    /// The file's bytes, or nil if the BIF has no entry with that index. Throws if the entry
    /// points outside the archive.
    public func data(fileIndex: Int) throws -> [UInt8]? {
        guard let entry = files[fileIndex] else { return nil }
        return try source.read(offset: entry.offset, count: entry.size)
    }

    /// A tileset's bytes (tile count × tile size), or nil if there is no such tileset.
    public func data(tilesetIndex: Int) throws -> [UInt8]? {
        guard let entry = tilesets[tilesetIndex] else { return nil }
        let length = try Self.regionLength(count: entry.tileCount, size: entry.tileSize,
                                           field: "tileset \(tilesetIndex)", format: Self.format, limit: source.size)
        return try source.read(offset: entry.offset, count: length)
    }

    private static func regionLength(count: Int, size: Int, field: String, format: String, limit: Int) throws -> Int {
        let (length, overflow) = count.multipliedReportingOverflow(by: size)
        guard count >= 0, size >= 0, !overflow, length <= limit else {
            throw FormatError.countTooLarge(format: format, field: field, count: count)
        }
        return length
    }
}
