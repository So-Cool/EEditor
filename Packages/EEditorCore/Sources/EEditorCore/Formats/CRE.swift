/// CRE V1.0 creature: party members, NPCs and monsters. Read/write, layout-preserving.
/// https://gibberlings3.github.io/iesdp/file_formats/ie_formats/cre_v1.htm
///
/// Unedited creatures serialize byte-for-byte: every section goes back at its original offset,
/// with any gap and trailing bytes. Only when a section changes size is the file laid out again
/// (see `serialize()`).
public struct CRE: Equatable, Sendable {
    public static let format = "CRE V1.0"

    public var header: CREHeader
    public var knownSpells: [KnownSpell]
    public var memorizationInfo: [MemorizationInfo]
    public var memorizedSpells: [MemorizedSpell]
    /// Every word of the slot block, incl. selected weapon and ability. The count varies by game
    /// (40 in BG/IWD, 57 for PST:EE party members); slot meaning lives in the editing model.
    public var itemSlots: [UInt16]
    public var items: [CREItem]
    public var effects: [Effect]
    var layout: Layout

    public var effectVersion: EffectVersion { header.effectVersion }

    public init(bytes: [UInt8]) throws {
        let r = ByteReader(bytes, format: Self.format)
        try r.checkRegion(offset: 0, count: 1, size: CREHeader.size, field: "header")
        let header = try CREHeader(raw: Array(bytes[0 ..< CREHeader.size]))
        let signature = header.raw.prefix(4)
        guard signature.elementsEqual("CRE ".utf8) else {
            throw FormatError.badSignature(format: Self.format, found: String(decoding: signature, as: UTF8.self))
        }
        let version = header.raw[4 ..< 8]
        guard version.elementsEqual("V1.0".utf8) else {
            throw FormatError.unsupportedVersion(format: Self.format, found: String(decoding: version, as: UTF8.self))
        }
        guard header.raw[0x33] <= 1 else {
            throw FormatError.unsupported(format: Self.format, reason: "effect structure version \(header.raw[0x33])")
        }
        let effectSize = header.effectVersion.size

        // Fixed-size sections: validate before decoding anything.
        var offsets: [Section: Int] = [:]
        var lengths: [Section: Int] = [:]
        for (section, offsetField, countField, size) in [
            (Section.knownSpells, 0x2A0, 0x2A4, KnownSpell.size),
            (.memorizationInfo, 0x2A8, 0x2AC, MemorizationInfo.size),
            (.memorizedSpells, 0x2B0, 0x2B4, MemorizedSpell.size),
            (.items, 0x2BC, 0x2C0, CREItem.size),
            (.effects, 0x2C4, 0x2C8, effectSize),
        ] {
            let offset = Int(header.raw.u32(at: offsetField))
            let count = Int(header.raw.u32(at: countField))
            offsets[section] = offset
            lengths[section] = count == 0 ? 0 : try r.checkRegion(offset: offset, count: count, size: size, field: "\(section)")
        }

        // The slot block runs from its offset to the next section (or the end of the data). Its
        // word count isn't stored, so any bytes there count as slots; an odd leftover byte is
        // kept as a gap or trailing byte. Either way it round-trips unchanged.
        let slotOffset = Int(header.raw.u32(at: 0x2B8))
        try r.checkRegion(offset: slotOffset, count: 0, size: 1, field: "item slots")
        let nextStart = lengths.filter { $0.value > 0 }.compactMap { offsets[$0.key] }.filter { $0 >= slotOffset }.min()
        let slotLength = ((nextStart ?? bytes.count) - slotOffset) & ~1
        offsets[.itemSlots] = slotOffset
        lengths[.itemSlots] = slotLength

        // Regions in file order; the slot block is always present.
        let regions = Section.allCases
            .filter { $0 == .itemSlots || lengths[$0]! > 0 }
            .sorted { (offsets[$0]!, $0.rawValue) < (offsets[$1]!, $1.rawValue) }
        var gaps: [Section: [UInt8]] = [:]
        var position = CREHeader.size
        var previous = "header"
        for section in regions {
            let start = offsets[section]!
            guard start >= position else {
                throw FormatError.overlappingSections(format: Self.format, first: previous, second: "\(section)")
            }
            if start > position { gaps[section] = Array(bytes[position ..< start]) }
            position = start + lengths[section]!
            previous = "\(section)"
        }

        func entries<T>(_ section: Section, size: Int, _ decode: (inout ByteReader) throws -> T) throws -> [T] {
            let length = lengths[section]!
            guard length > 0 else { return [] }
            var sub = ByteReader(Array(bytes[offsets[section]! ..< offsets[section]! + length]), format: Self.format)
            return try (0 ..< length / size).map { _ in try decode(&sub) }
        }

        self.header = header
        knownSpells = try entries(.knownSpells, size: KnownSpell.size, KnownSpell.init)
        memorizationInfo = try entries(.memorizationInfo, size: MemorizationInfo.size, MemorizationInfo.init)
        memorizedSpells = try entries(.memorizedSpells, size: MemorizedSpell.size, MemorizedSpell.init)
        itemSlots = try entries(.itemSlots, size: 2) { try $0.u16() }
        items = try entries(.items, size: CREItem.size, CREItem.init)
        effects = try entries(.effects, size: effectSize) { [version = header.effectVersion] in
            try Effect(version: version, raw: try $0.bytes(effectSize))
        }
        layout = Layout(order: regions, offsets: offsets, lengths: lengths, gaps: gaps,
                        trailing: Array(bytes[position...]))
    }

    /// Writes the creature.
    /// - If no section changed size, every region goes back at its original offset, so an
    ///   unedited creature is byte-identical.
    /// - Otherwise sections are laid out again in their original relative order (a section that
    ///   gains its first entries goes where the engine would put it), gap and trailing bytes are
    ///   kept, empty sections get offset 0, and every offset and count is updated.
    public func serialize() throws -> [UInt8] {
        guard effects.allSatisfy({ $0.version == effectVersion }) else {
            throw FormatError.invalidModel(format: Self.format, reason: "effects must all match the creature's effect version")
        }
        let encoded = encodeSections()
        let unchanged = Section.allCases.allSatisfy { encoded[$0]!.count == layout.lengths[$0, default: 0] }

        var out = header.raw
        let order: [Section]
        var gaps = layout.gaps
        var trailing = layout.trailing
        if unchanged {
            order = layout.order
        } else {
            order = relayoutOrder(encoded: encoded, gaps: &gaps, trailing: &trailing)
            var position = CREHeader.size
            var newOffsets: [Section: Int] = [:]
            for section in order {
                position += gaps[section]?.count ?? 0
                newOffsets[section] = position
                position += encoded[section]!.count
            }
            for (section, offsetField, countField, count) in [
                (Section.knownSpells, 0x2A0, 0x2A4, knownSpells.count),
                (.memorizationInfo, 0x2A8, 0x2AC, memorizationInfo.count),
                (.memorizedSpells, 0x2B0, 0x2B4, memorizedSpells.count),
                (.items, 0x2BC, 0x2C0, items.count),
                (.effects, 0x2C4, 0x2C8, effects.count),
            ] {
                out.setU32(UInt32(count == 0 ? 0 : newOffsets[section]!), at: offsetField)
                out.setU32(UInt32(count), at: countField)
            }
            out.setU32(UInt32(newOffsets[.itemSlots]!), at: 0x2B8)
        }
        for section in order {
            out += gaps[section] ?? []
            out += encoded[section]!
        }
        out += trailing
        return out
    }

    private func encodeSections() -> [Section: [UInt8]] {
        var w: [Section: ByteWriter] = [:]
        for section in Section.allCases { w[section] = ByteWriter() }
        knownSpells.forEach { $0.write(to: &w[.knownSpells]!) }
        memorizationInfo.forEach { $0.write(to: &w[.memorizationInfo]!) }
        memorizedSpells.forEach { $0.write(to: &w[.memorizedSpells]!) }
        itemSlots.forEach { w[.itemSlots]!.u16($0) }
        items.forEach { $0.write(to: &w[.items]!) }
        effects.forEach { w[.effects]!.bytes($0.raw) }
        return w.mapValues(\.bytes)
    }

    /// Original order minus sections that became empty, plus newly non-empty sections at their
    /// engine-order position. Gap bytes of a dropped section move to the next region (or the
    /// end) so no unknown bytes are lost.
    private func relayoutOrder(encoded: [Section: [UInt8]], gaps: inout [Section: [UInt8]],
                               trailing: inout [UInt8]) -> [Section] {
        var order: [Section] = []
        var carried: [UInt8] = []
        for section in layout.order {
            if section == .itemSlots || !encoded[section]!.isEmpty {
                if !carried.isEmpty {
                    gaps[section] = carried + (gaps[section] ?? [])
                    carried = []
                }
                order.append(section)
            } else {
                carried += gaps[section] ?? []
                gaps[section] = nil
            }
        }
        trailing = carried + trailing
        for section in Section.allCases where !order.contains(section) && !encoded[section]!.isEmpty {
            let index = order.firstIndex { $0.rawValue > section.rawValue } ?? order.endIndex
            order.insert(section, at: index)
        }
        return order
    }

    /// Sections in engine (save-game) order; `rawValue` is the engine rank.
    enum Section: Int, CaseIterable, Sendable, CustomStringConvertible {
        case knownSpells, memorizationInfo, memorizedSpells, itemSlots, items, effects

        var description: String {
            switch self {
            case .knownSpells: "known spells"
            case .memorizationInfo: "spell memorization info"
            case .memorizedSpells: "memorized spells"
            case .itemSlots: "item slots"
            case .items: "items"
            case .effects: "effects"
            }
        }
    }

    /// How the creature was laid out when read.
    struct Layout: Equatable, Sendable {
        /// Regions in file order (non-empty sections, plus the slot block).
        var order: [Section]
        /// Offsets as stored, including those of empty sections.
        var offsets: [Section: Int]
        var lengths: [Section: Int]
        /// Bytes between the previous region (or the header) and this one.
        var gaps: [Section: [UInt8]]
        var trailing: [UInt8]
    }
}

// MARK: - Records

/// https://gibberlings3.github.io/iesdp/file_formats/ie_formats/cre_v1.htm#CREV1_0_KnownSpell
public struct KnownSpell: Equatable, Sendable {
    static let size = 0x0C
    public var resource: ResRef
    /// Spell level minus 1.
    public var level: UInt16
    /// 0 = priest, 1 = wizard, 2 = innate.
    public var type: UInt16

    public init(resource: ResRef, level: UInt16, type: UInt16) {
        self.resource = resource
        self.level = level
        self.type = type
    }

    init(_ r: inout ByteReader) throws {
        self.init(resource: try r.resRef(), level: try r.u16(), type: try r.u16())
    }

    func write(to w: inout ByteWriter) {
        w.resRef(resource); w.u16(level); w.u16(type)
    }
}

/// https://gibberlings3.github.io/iesdp/file_formats/ie_formats/cre_v1.htm#CREV1_0_MemSpellInfo
public struct MemorizationInfo: Equatable, Sendable {
    static let size = 0x10
    /// Spell level minus 1.
    public var level: UInt16
    public var memorizable: UInt16
    public var memorizableAfterEffects: UInt16
    public var type: UInt16
    /// Index of this level's first entry in `memorizedSpells`.
    public var firstMemorizedIndex: UInt32
    public var memorizedCount: UInt32

    public init(level: UInt16, memorizable: UInt16, memorizableAfterEffects: UInt16, type: UInt16,
                firstMemorizedIndex: UInt32, memorizedCount: UInt32) {
        self.level = level
        self.memorizable = memorizable
        self.memorizableAfterEffects = memorizableAfterEffects
        self.type = type
        self.firstMemorizedIndex = firstMemorizedIndex
        self.memorizedCount = memorizedCount
    }

    init(_ r: inout ByteReader) throws {
        self.init(level: try r.u16(), memorizable: try r.u16(), memorizableAfterEffects: try r.u16(),
                  type: try r.u16(), firstMemorizedIndex: try r.u32(), memorizedCount: try r.u32())
    }

    func write(to w: inout ByteWriter) {
        w.u16(level); w.u16(memorizable); w.u16(memorizableAfterEffects); w.u16(type)
        w.u32(firstMemorizedIndex); w.u32(memorizedCount)
    }
}

/// https://gibberlings3.github.io/iesdp/file_formats/ie_formats/cre_v1.htm#CREV1_0_MemSpell
public struct MemorizedSpell: Equatable, Sendable {
    static let size = 0x0C
    public var resource: ResRef
    /// Bit 0: memorized (castable), bit 1: disabled.
    public var flags: UInt32

    public init(resource: ResRef, flags: UInt32) {
        self.resource = resource
        self.flags = flags
    }

    init(_ r: inout ByteReader) throws {
        self.init(resource: try r.resRef(), flags: try r.u32())
    }

    func write(to w: inout ByteWriter) {
        w.resRef(resource); w.u32(flags)
    }
}

/// https://gibberlings3.github.io/iesdp/file_formats/ie_formats/cre_v1.htm#CREV1_0_Item
public struct CREItem: Equatable, Sendable {
    static let size = 0x14
    public var resource: ResRef
    /// Expiry time in days (0 = none).
    public var expiry: UInt16
    public var charges1: UInt16
    public var charges2: UInt16
    public var charges3: UInt16
    /// Bit 0 identified, 1 unstealable, 2 stolen, 3 undroppable.
    public var flags: UInt32

    public init(resource: ResRef, expiry: UInt16 = 0, charges1: UInt16 = 0, charges2: UInt16 = 0,
                charges3: UInt16 = 0, flags: UInt32 = 0) {
        self.resource = resource
        self.expiry = expiry
        self.charges1 = charges1
        self.charges2 = charges2
        self.charges3 = charges3
        self.flags = flags
    }

    init(_ r: inout ByteReader) throws {
        self.init(resource: try r.resRef(), expiry: try r.u16(), charges1: try r.u16(), charges2: try r.u16(),
                  charges3: try r.u16(), flags: try r.u32())
    }

    func write(to w: inout ByteWriter) {
        w.resRef(resource); w.u16(expiry); w.u16(charges1); w.u16(charges2); w.u16(charges3); w.u32(flags)
    }
}
