import Foundation

/// A resource name + type, normalised for case-insensitive lookup.
public struct ResourceKey: Hashable, Sendable, CustomStringConvertible {
    public let name: String
    public let type: ResourceType

    public init(_ name: String, _ type: ResourceType) {
        // Most names are upper-case ASCII already (every KEY entry); skip the work then.
        self.name = name.utf8.allSatisfy({ $0 < 0x80 && !(0x61 ... 0x7A).contains($0) }) ? name : name.uppercased()
        self.type = type
    }

    public var description: String { "\(name).\(type)" }
}

/// KEY V1: maps resources to BIF archives (read-only).
/// https://gibberlings3.github.io/iesdp/file_formats/ie_formats/key_v1.htm
public struct KEY: Sendable {
    public static let format = "KEY V1"
    static let headerSize = 0x18
    static let bifEntrySize = 0x0C
    static let resourceEntrySize = 0x0E

    public struct BIFEntry: Equatable, Sendable {
        public let length: UInt32
        /// As stored, e.g. `data/AR02XX.BIF`.
        public let fileName: String
        /// Location bit field (bit 0 = data directory).
        public let location: UInt16
    }

    /// Resource locator: bits 31-20 BIF index, 19-14 tileset index, 13-0 file index.
    public struct Locator: Hashable, Sendable {
        public let rawValue: UInt32
        public init(rawValue: UInt32) { self.rawValue = rawValue }
        public var bifIndex: Int { Int(rawValue >> 20) }
        public var tilesetIndex: Int { Int((rawValue >> 14) & 0x3F) }
        public var fileIndex: Int { Int(rawValue & 0x3FFF) }
        public var isTileset: Bool { tilesetIndex != 0 }
    }

    public struct Resource: Equatable, Sendable {
        public let name: ResRef
        public let type: ResourceType
        public let locator: Locator
    }

    public let bifs: [BIFEntry]
    public let resources: [Resource]
    private let index: [ResourceKey: Int]

    public init(bytes: [UInt8]) throws {
        var r = ByteReader(bytes, format: Self.format)
        let signature = try r.fixedString(4)
        guard signature == "KEY " else { throw FormatError.badSignature(format: Self.format, found: signature) }
        let version = try r.fixedString(4)
        guard version == "V1  " else { throw FormatError.unsupportedVersion(format: Self.format, found: version) }
        let bifCount = Int(try r.u32())
        let resourceCount = Int(try r.u32())
        let bifOffset = Int(try r.u32())
        let resourceOffset = Int(try r.u32())
        try r.checkRegion(offset: bifOffset, count: bifCount, size: Self.bifEntrySize, field: "BIF entries")
        try r.checkRegion(offset: resourceOffset, count: resourceCount, size: Self.resourceEntrySize, field: "resource entries")

        var bifs: [BIFEntry] = []
        bifs.reserveCapacity(bifCount)
        try r.seek(to: bifOffset)
        for i in 0 ..< bifCount {
            let length = try r.u32()
            let nameOffset = Int(try r.u32())
            let nameLength = Int(try r.u16())
            let location = try r.u16()
            let raw = try r.slice(offset: nameOffset, count: nameLength, field: "BIF \(i) name")
            let name = latin1(raw.prefix { $0 != 0 })
            bifs.append(BIFEntry(length: length, fileName: name, location: location))
        }

        var resources: [Resource] = []
        resources.reserveCapacity(resourceCount)
        var index: [ResourceKey: Int] = [:]
        index.reserveCapacity(resourceCount)
        try r.seek(to: resourceOffset)
        for i in 0 ..< resourceCount {
            let resource = Resource(name: try r.resRef(), type: ResourceType(rawValue: try r.u16()),
                                    locator: Locator(rawValue: try r.u32()))
            resources.append(resource)
            // First entry wins if a key is listed twice.
            let key = ResourceKey(resource.name.name, resource.type)
            if index[key] == nil { index[key] = i }
        }

        self.bifs = bifs
        self.resources = resources
        self.index = index
    }

    public init(contentsOf url: URL) throws {
        try self.init(bytes: Array(try Data(contentsOf: url)))
    }

    public func resource(_ key: ResourceKey) -> Resource? {
        index[key].map { resources[$0] }
    }

    public func contains(_ key: ResourceKey) -> Bool { index[key] != nil }
}
