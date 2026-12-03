/// A creature embedded in a GAM NPC record.
public enum EmbeddedCreature: Equatable, Sendable {
    case parsed(CRE)
    /// Kept byte-for-byte because it couldn't be parsed; the rest of the save stays usable.
    case unparsed(bytes: [UInt8], reason: String)
    /// The NPC record has no CRE data (size 0).
    case absent

    public var cre: CRE? {
        if case let .parsed(cre) = self { return cre }
        return nil
    }

    func encoded() throws -> [UInt8] {
        switch self {
        case let .parsed(cre): try cre.serialize()
        case let .unparsed(bytes, _): bytes
        case .absent: []
        }
    }
}

/// A party member or non-party NPC: the GAM record plus its creature.
public struct GAMCharacter: Equatable, Sendable {
    public var npc: GAMNPC
    public var creature: EmbeddedCreature

    public init(npc: GAMNPC, creature: EmbeddedCreature) {
        self.npc = npc
        self.creature = creature
    }
}

/// GAM V2.0/V2.1: the main file of a save (`BALDUR.gam`). Read/write, layout-preserving.
/// https://gibberlings3.github.io/iesdp/file_formats/ie_formats/gam_v2.0.htm
///
/// Unedited saves serialize byte-for-byte. When any section changes size, sections are laid
/// out again and **every** offset is rewritten, including the tail sections (familiar info,
/// stored locations, pocket plane, familiar resources) that the legacy editor left stale.
public struct GAM: Equatable, Sendable {
    public static let format = "GAM V2.0"
    /// Inferred from data (see docs/format-notes.md); the IESDP doesn't give it.
    static let partyInventoryEntrySize = 0x14

    public var header: GAMHeader
    public var party: [GAMCharacter]
    public var nonParty: [GAMCharacter]
    /// Party inventory as raw bytes: 20 bytes per entry, undocumented by the IESDP. Every file
    /// seen so far is a starting save with 100 zeroed entries (saves have none).
    public var partyInventory: [UInt8]
    public var globals: [GameVariable]
    public var journal: [JournalEntry]
    public var familiarInfo: FamiliarInfo?
    public var storedLocations: [StoredLocation]
    public var pocketPlane: [StoredLocation]
    public var familiarExtra: [ResRef]
    var layout: Layout

    public init(bytes: [UInt8]) throws {
        let r = ByteReader(bytes, format: Self.format)
        try r.checkRegion(offset: 0, count: 1, size: GAMHeader.size, field: "header")
        let header = try GAMHeader(raw: Array(bytes[0 ..< GAMHeader.size]))
        guard header.raw.prefix(4).elementsEqual("GAME".utf8) else {
            throw FormatError.badSignature(format: Self.format, found: fixedText(header.raw[0 ..< 4]))
        }
        guard ["V2.0", "V2.1"].contains(header.version) else {
            throw FormatError.unsupportedVersion(format: Self.format, found: header.version)
        }

        var offsets: [Region: Int] = [:]
        var lengths: [Region: Int] = [:]
        // Any integer count: the familiar table's length is a sum of 81 counts and can pass UInt32.max.
        func region(_ region: Region, offset: UInt32, count: some BinaryInteger, size: Int) throws {
            offsets[region] = Int(offset)
            lengths[region] = count == 0 ? 0 : try r.checkRegion(offset: Int(offset), count: Int(count), size: size, field: "\(region)")
        }

        func characters(table: Region, offset: UInt32, count: UInt32, creRegion: (Int) -> Region) throws -> [GAMCharacter] {
            try region(table, offset: offset, count: count, size: GAMNPC.size)
            return try (0 ..< Int(count)).map { i in
                let start = Int(offset) + i * GAMNPC.size
                let npc = try GAMNPC(raw: Array(bytes[start ..< start + GAMNPC.size]))
                try region(creRegion(i), offset: npc.creOffset, count: npc.creSize == 0 ? 0 : 1, size: Int(npc.creSize))
                guard npc.creSize > 0 else { return GAMCharacter(npc: npc, creature: .absent) }
                let creBytes = Array(bytes[Int(npc.creOffset) ..< Int(npc.creOffset) + Int(npc.creSize)])
                do {
                    return GAMCharacter(npc: npc, creature: .parsed(try CRE(bytes: creBytes)))
                } catch {
                    return GAMCharacter(npc: npc, creature: .unparsed(bytes: creBytes, reason: "\(error)"))
                }
            }
        }
        party = try characters(table: .partyTable, offset: header.partyOffset, count: header.partyCount) { .partyCRE($0) }
        nonParty = try characters(table: .nonPartyTable, offset: header.nonPartyOffset, count: header.nonPartyCount) { .nonPartyCRE($0) }

        try region(.partyInventory, offset: header.partyInventoryOffset, count: header.partyInventoryCount, size: Self.partyInventoryEntrySize)
        try region(.globals, offset: header.globalsOffset, count: header.globalsCount, size: GameVariable.size)
        try region(.journal, offset: header.journalOffset, count: header.journalCount, size: JournalEntry.size)
        try region(.storedLocations, offset: header.storedLocationsOffset, count: header.storedLocationsCount, size: StoredLocation.size)
        try region(.pocketPlane, offset: header.pocketPlaneOffset, count: header.pocketPlaneCount, size: StoredLocation.size)

        var familiarInfo: FamiliarInfo?
        if header.familiarInfoOffset != 0 {
            try region(.familiarInfo, offset: header.familiarInfoOffset, count: 1, size: FamiliarInfo.size)
            let start = Int(header.familiarInfoOffset)
            let info = try FamiliarInfo(raw: Array(bytes[start ..< start + FamiliarInfo.size]))
            try region(.familiarExtra, offset: info.resourcesOffset, count: info.totalCount, size: ResRef.size)
            familiarInfo = info
        }

        // Regions in file order; reject overlaps with each other or the header.
        let regions = offsets.keys.filter { lengths[$0]! > 0 }.sorted { (offsets[$0]!, $0.rank) < (offsets[$1]!, $1.rank) }
        var gaps: [Region: [UInt8]] = [:]
        var position = GAMHeader.size
        var previous = "header"
        for region in regions {
            let start = offsets[region]!
            guard start >= position else {
                throw FormatError.overlappingSections(format: Self.format, first: previous, second: "\(region)")
            }
            if start > position { gaps[region] = Array(bytes[position ..< start]) }
            position = start + lengths[region]!
            previous = "\(region)"
        }

        func entries<T>(_ region: Region, size: Int, _ decode: (inout ByteReader) throws -> T) throws -> [T] {
            guard let length = lengths[region], length > 0 else { return [] }
            var sub = ByteReader(Array(bytes[offsets[region]! ..< offsets[region]! + length]), format: Self.format)
            return try (0 ..< length / size).map { _ in try decode(&sub) }
        }
        partyInventory = lengths[.partyInventory]! > 0
            ? Array(bytes[offsets[.partyInventory]! ..< offsets[.partyInventory]! + lengths[.partyInventory]!]) : []
        globals = try entries(.globals, size: GameVariable.size) { try GameVariable(raw: try $0.bytes(GameVariable.size)) }
        journal = try entries(.journal, size: JournalEntry.size, JournalEntry.init)
        storedLocations = try entries(.storedLocations, size: StoredLocation.size, StoredLocation.init)
        pocketPlane = try entries(.pocketPlane, size: StoredLocation.size, StoredLocation.init)
        familiarExtra = try entries(.familiarExtra, size: ResRef.size) { try $0.resRef() }
        self.familiarInfo = familiarInfo
        self.header = header
        layout = Layout(order: regions, offsets: offsets, lengths: lengths, gaps: gaps,
                        trailing: Array(bytes[position...]), fileSize: bytes.count)
    }

    // MARK: Writing

    /// Writes the save.
    /// - If no section changed size, every region goes back at its original offset, so an
    ///   unedited save is byte-identical.
    /// - Otherwise regions are written in their original order (new ones at their IESDP-order
    ///   position) with gap and trailing bytes kept, and every offset is rewritten. Offsets of
    ///   empty sections that pointed at a section boundary follow that boundary; literal values
    ///   such as `0` or `0xFFFFFFFF` are kept.
    public func serialize() throws -> [UInt8] {
        guard partyInventory.count % Self.partyInventoryEntrySize == 0 else {
            throw FormatError.invalidModel(format: Self.format, reason: "party inventory must be whole 20-byte entries")
        }
        guard familiarInfo != nil || familiarExtra.isEmpty else {
            throw FormatError.invalidModel(format: Self.format, reason: "familiar resources need familiar info")
        }
        if let info = familiarInfo, info.totalCount != familiarExtra.count {
            throw FormatError.invalidModel(format: Self.format, reason: "familiar counts (\(info.totalCount)) don't match familiar resources (\(familiarExtra.count))")
        }

        var payload: [Region: [UInt8]] = [:]
        for (i, c) in party.enumerated() { payload[.partyCRE(i)] = try c.creature.encoded() }
        for (i, c) in nonParty.enumerated() { payload[.nonPartyCRE(i)] = try c.creature.encoded() }
        payload[.partyTable] = Array(repeating: 0, count: party.count * GAMNPC.size)       // filled below
        payload[.nonPartyTable] = Array(repeating: 0, count: nonParty.count * GAMNPC.size) // filled below
        payload[.partyInventory] = partyInventory
        payload[.globals] = globals.flatMap(\.raw)
        var w = ByteWriter(); journal.forEach { $0.write(to: &w) }; payload[.journal] = w.bytes
        w = ByteWriter(); storedLocations.forEach { $0.write(to: &w) }; payload[.storedLocations] = w.bytes
        w = ByteWriter(); pocketPlane.forEach { $0.write(to: &w) }; payload[.pocketPlane] = w.bytes
        w = ByteWriter(); familiarExtra.forEach { w.resRef($0) }; payload[.familiarExtra] = w.bytes
        payload[.familiarInfo] = familiarInfo.map(\.raw) ?? []

        let unchanged = Set(payload.keys).union(layout.lengths.keys).allSatisfy {
            payload[$0, default: []].count == layout.lengths[$0, default: 0]
        }

        // New positions of every region.
        var order: [Region]
        var gaps = layout.gaps
        var trailing = layout.trailing
        if unchanged {
            order = layout.order
        } else {
            order = []
            var carried: [UInt8] = []
            for region in layout.order {
                if !payload[region, default: []].isEmpty {
                    if !carried.isEmpty { gaps[region] = carried + (gaps[region] ?? []); carried = [] }
                    order.append(region)
                } else {
                    carried += gaps[region] ?? []
                    gaps[region] = nil
                }
            }
            trailing = carried + trailing
            for region in payload.keys.sorted(by: { $0.rank < $1.rank })
            where !order.contains(region) && !payload[region]!.isEmpty {
                let index = order.firstIndex { $0.rank > region.rank } ?? order.endIndex
                order.insert(region, at: index)
            }
        }
        var newOffsets: [Region: Int] = [:]
        var position = GAMHeader.size
        for region in order {
            position += gaps[region]?.count ?? 0
            newOffsets[region] = position
            position += payload[region]!.count
        }
        guard position + trailing.count <= Int(UInt32.max) else {
            throw FormatError.invalidModel(format: Self.format, reason: "save larger than 4 GB")
        }

        // Old → new boundary map, for offsets of empty sections.
        var boundaries: [Int: Int] = [GAMHeader.size: GAMHeader.size]
        if !unchanged {
            for region in layout.order {
                guard let newStart = newOffsets[region] else { continue }
                let oldStart = layout.offsets[region]!
                boundaries[oldStart + layout.lengths[region]!] = newStart + payload[region]!.count
            }
            for region in layout.order {
                if let newStart = newOffsets[region] { boundaries[layout.offsets[region]!] = newStart }
            }
            // A section emptied by the edit: where the next remaining one now starts (its old start
            // may have followed a gap, so no other boundary names it).
            for (i, region) in layout.order.enumerated() where newOffsets[region] == nil {
                let next = layout.order[(i + 1)...].lazy.compactMap { newOffsets[$0] }.first ?? position
                boundaries[layout.offsets[region]!] = boundaries[layout.offsets[region]!] ?? next
            }
            boundaries[layout.fileSize - layout.trailing.count] = position
            boundaries[layout.fileSize] = position + trailing.count
        }
        func offsetField(_ region: Region, original: UInt32) -> UInt32 {
            if unchanged { return original }
            if let start = newOffsets[region] { return UInt32(start) }
            return boundaries[Int(original)].map(UInt32.init) ?? original
        }

        var header = self.header
        func setSection(_ region: Region, offsetAt: Int, countAt: Int?, count: Int) {
            header.setSectionField(offsetField(region, original: header.raw.u32(at: offsetAt)), at: offsetAt)
            if let countAt { header.setSectionField(UInt32(count), at: countAt) }
        }
        setSection(.partyTable, offsetAt: 0x20, countAt: 0x24, count: party.count)
        setSection(.nonPartyTable, offsetAt: 0x30, countAt: 0x34, count: nonParty.count)
        setSection(.partyInventory, offsetAt: 0x28, countAt: 0x2C, count: partyInventory.count / Self.partyInventoryEntrySize)
        setSection(.globals, offsetAt: 0x38, countAt: 0x3C, count: globals.count)
        setSection(.journal, offsetAt: 0x50, countAt: 0x4C, count: journal.count)
        setSection(.storedLocations, offsetAt: 0x6C, countAt: 0x70, count: storedLocations.count)
        setSection(.pocketPlane, offsetAt: 0x78, countAt: 0x7C, count: pocketPlane.count)
        if familiarInfo != nil {
            setSection(.familiarInfo, offsetAt: 0x68, countAt: nil, count: 1)
        } else {
            header.setSectionField(0, at: 0x68)
        }
        // Header 0x48 (familiar extra) is the 0xFFFFFFFF sentinel in EE saves: keep it. Any other
        // value tracks the familiar resource table like the pointer inside familiar info.
        if self.header.familiarExtraOffset != 0xFFFF_FFFF {
            header.setSectionField(offsetField(.familiarExtra, original: self.header.familiarExtraOffset), at: 0x48)
        }

        var familiar = familiarInfo
        familiar?.setResourcesOffset(offsetField(.familiarExtra, original: familiarInfo?.resourcesOffset ?? 0))
        if let familiar { payload[.familiarInfo] = familiar.raw }

        func table(_ characters: [GAMCharacter], creRegion: (Int) -> Region) -> [UInt8] {
            characters.enumerated().flatMap { i, c -> [UInt8] in
                var npc = c.npc
                let size = payload[creRegion(i)]!.count
                npc.setCRE(offset: size == 0 ? offsetField(creRegion(i), original: npc.creOffset) : UInt32(newOffsets[creRegion(i)]!),
                           size: UInt32(size))
                return npc.raw
            }
        }
        payload[.partyTable] = table(party) { .partyCRE($0) }
        payload[.nonPartyTable] = table(nonParty) { .nonPartyCRE($0) }

        var out = header.raw
        out.reserveCapacity(position + trailing.count)
        for region in order {
            out += gaps[region] ?? []
            out += payload[region]!
        }
        out += trailing
        return out
    }

    // MARK: Layout

    enum Region: Hashable, Sendable, CustomStringConvertible {
        case partyTable, partyCRE(Int), nonPartyTable, nonPartyCRE(Int), partyInventory
        case globals, journal, familiarInfo, storedLocations, pocketPlane, familiarExtra

        /// IESDP order, used to sort ties and to place regions that didn't exist when read.
        var rank: Int {
            let section = 1 << 32
            return switch self {
            case .partyTable: 0
            case let .partyCRE(i): 1 * section + i
            case .nonPartyTable: 2 * section
            case let .nonPartyCRE(i): 3 * section + i
            case .partyInventory: 3 * section + section / 2
            case .globals: 4 * section
            case .journal: 5 * section
            case .familiarInfo: 6 * section
            case .storedLocations: 7 * section
            case .pocketPlane: 8 * section
            case .familiarExtra: 9 * section
            }
        }

        var description: String {
            switch self {
            case .partyTable: "party NPC table"
            case let .partyCRE(i): "party CRE \(i)"
            case .nonPartyTable: "non-party NPC table"
            case let .nonPartyCRE(i): "non-party CRE \(i)"
            case .partyInventory: "party inventory"
            case .globals: "global variables"
            case .journal: "journal"
            case .familiarInfo: "familiar info"
            case .storedLocations: "stored locations"
            case .pocketPlane: "pocket plane"
            case .familiarExtra: "familiar resources"
            }
        }
    }

    struct Layout: Equatable, Sendable {
        var order: [Region]
        var offsets: [Region: Int]
        var lengths: [Region: Int]
        var gaps: [Region: [UInt8]]
        var trailing: [UInt8]
        var fileSize: Int
    }
}
