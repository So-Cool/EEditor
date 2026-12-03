/// Minimal read-only zip reader for DLC archives such as `sod-dlc.zip`, whose members are all
/// stored (uncompressed). It only reads the central directory up front; member data is exposed
/// as a `SubrangeSource`, so a 1.9 GB archive is never loaded whole.
/// Zip64, multi-disk, encrypted and compressed members are rejected with typed errors.
/// Reference: PKWARE APPNOTE.TXT, sections 4.3.7 (local header), 4.3.12 (central directory),
/// 4.3.16 (end of central directory).
public struct StoredZip: Sendable {
    public static let format = "ZIP"
    static let eocdSize = 22
    static let centralEntrySize = 46
    static let localHeaderSize = 30

    public struct Member: Equatable, Sendable {
        /// As stored in the archive, e.g. `data/SoDPVRA.bif`.
        public let path: String
        public let method: UInt16
        public let flags: UInt16
        public let compressedSize: Int
        public let size: Int
        /// Absolute offset of the local header in the source.
        public let localHeaderOffset: Int
    }

    public let source: any ByteSource
    /// Keyed by `normalize(path)`.
    private let members: [String: Member]

    public init(source: any ByteSource) throws {
        let format = "\(Self.format) (\(source.name))"
        let (eocdOffset, eocd) = try Self.findEndOfCentralDirectory(in: source, format: format)
        var r = ByteReader(eocd, format: format)
        try r.skip(4)
        let disk = try r.u16()
        let centralDisk = try r.u16()
        let entriesOnDisk = try r.u16()
        let entries = try r.u16()
        let centralSize = try r.u32()
        let centralOffset = try r.u32()
        guard disk == 0, centralDisk == 0, entriesOnDisk == entries else {
            throw FormatError.unsupported(format: format, reason: "multi-disk archive")
        }
        guard entries != 0xFFFF, centralSize != 0xFFFF_FFFF, centralOffset != 0xFFFF_FFFF else {
            throw FormatError.unsupported(format: format, reason: "zip64 archive")
        }
        // Data prepended to the archive (e.g. a self-extractor stub) shifts every stored offset;
        // trust the EOCD position and correct for it.
        let shift = eocdOffset - Int(centralSize) - Int(centralOffset)
        guard shift >= 0 else {
            throw FormatError.outOfBounds(format: format, field: "central directory", offset: Int(centralOffset),
                                          length: Int(centralSize), fileSize: source.size)
        }
        var cd = ByteReader(try source.read(offset: Int(centralOffset) + shift, count: Int(centralSize)), format: format)

        var members: [String: Member] = [:]
        members.reserveCapacity(Int(entries))
        for i in 0 ..< Int(entries) {
            guard try cd.u32() == 0x0201_4B50 else {
                throw FormatError.badSignature(format: format, found: "central directory entry \(i)")
            }
            try cd.skip(4) // version made by, version needed
            let flags = try cd.u16()
            let method = try cd.u16()
            try cd.skip(8) // time, date, CRC
            let compressedSize = try cd.u32()
            let size = try cd.u32()
            let nameLength = Int(try cd.u16())
            let extraLength = Int(try cd.u16())
            let commentLength = Int(try cd.u16())
            try cd.skip(8) // disk start, internal attributes, external attributes
            let localOffset = try cd.u32()
            let nameBytes = try cd.bytes(nameLength)
            try cd.skip(extraLength + commentLength)
            guard compressedSize != 0xFFFF_FFFF, size != 0xFFFF_FFFF, localOffset != 0xFFFF_FFFF else {
                throw FormatError.unsupported(format: format, reason: "zip64 member")
            }
            let path = String(decoding: nameBytes, as: UTF8.self)
            if path.hasSuffix("/") { continue } // directory
            let member = Member(path: path, method: method, flags: flags, compressedSize: Int(compressedSize),
                                size: Int(size), localHeaderOffset: Int(localOffset) + shift)
            let key = Self.normalize(path)
            if members[key] == nil { members[key] = member }
        }
        self.source = source
        self.members = members
    }

    public var paths: [String] { members.values.map(\.path).sorted() }

    public func member(_ path: String) -> Member? { members[Self.normalize(path)] }

    /// Paths of members directly inside `directory` (case-insensitive), e.g. `override/`.
    public func paths(in directory: String) -> [String] {
        let prefix = Self.normalize(directory.hasSuffix("/") ? directory : directory + "/")
        return members.compactMap { key, member in
            key.hasPrefix(prefix) && !key.dropFirst(prefix.count).contains("/") ? member.path : nil
        }.sorted()
    }

    /// A random-access view of a member's bytes, or nil if there's no such member.
    public func source(for path: String) throws -> SubrangeSource? {
        guard let member = member(path) else { return nil }
        let format = "\(Self.format) (\(source.name): \(member.path))"
        guard member.flags & 0x1 == 0 else { throw FormatError.unsupported(format: format, reason: "encrypted member") }
        guard member.method == 0, member.compressedSize == member.size else {
            throw FormatError.unsupported(format: format, reason: "compressed member (method \(member.method))")
        }
        var local = ByteReader(try source.read(offset: member.localHeaderOffset, count: Self.localHeaderSize), format: format)
        guard try local.u32() == 0x0403_4B50 else { throw FormatError.badSignature(format: format, found: "local header") }
        try local.skip(22)
        let nameLength = Int(try local.u16())
        let extraLength = Int(try local.u16())
        return try SubrangeSource(base: source, offset: member.localHeaderOffset + Self.localHeaderSize + nameLength + extraLength,
                                  size: member.size, name: member.path)
    }

    /// A member's bytes, or nil if there's no such member.
    public func data(_ path: String) throws -> [UInt8]? {
        guard let s = try source(for: path) else { return nil }
        return try s.read(offset: 0, count: s.size)
    }

    static func normalize(_ path: String) -> String {
        path.replacingOccurrences(of: "\\", with: "/").uppercased()
    }

    /// Finds the EOCD record by scanning backwards from the end (it may be followed by a comment).
    private static func findEndOfCentralDirectory(in source: any ByteSource, format: String) throws -> (Int, [UInt8]) {
        let tailLength = min(source.size, eocdSize + 0xFFFF)
        let tailStart = source.size - tailLength
        let tail = try source.read(offset: tailStart, count: tailLength)
        var i = tail.count - eocdSize
        while i >= 0 {
            if tail[i] == 0x50, tail[i + 1] == 0x4B, tail[i + 2] == 0x05, tail[i + 3] == 0x06 {
                let commentLength = Int(tail[i + 20]) | Int(tail[i + 21]) << 8
                if i + eocdSize + commentLength <= tail.count {
                    return (tailStart + i, Array(tail[i ..< i + eocdSize]))
                }
            }
            i -= 1
        }
        throw FormatError.badSignature(format: format, found: "no end of central directory record")
    }
}
