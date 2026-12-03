import Testing
@testable import EEditorCore

@Suite("CRE V1.0")
struct CRETests {
    /// Builds a CRE with explicit control over section order, gaps, trailing bytes and the
    /// offsets stored for empty sections.
    struct Builder {
        var effectVersion: EffectVersion = .v2
        var known: [KnownSpell] = [KnownSpell(resource: ResRef("SPWI112"), level: 0, type: 1)]
        var memInfo: [MemorizationInfo] = [MemorizationInfo(level: 0, memorizable: 1, memorizableAfterEffects: 1,
                                                            type: 1, firstMemorizedIndex: 0, memorizedCount: 1)]
        var memorized: [MemorizedSpell] = [MemorizedSpell(resource: ResRef("SPWI112"), flags: 1)]
        var slots: [UInt16] = Array(repeating: 0xFFFF, count: 40)
        var items: [CREItem] = [CREItem(resource: ResRef("SW1H01"), charges1: 1, flags: 1)]
        var effectCount = 2
        var order: [CRE.Section] = CRE.Section.allCases
        var gaps: [CRE.Section: [UInt8]] = [:]
        var trailing: [UInt8] = []
        var emptyOffset: UInt32 = 0

        func effects() -> [Effect] {
            (0 ..< effectCount).map { i in
                var e = Effect(version: effectVersion)
                e.opcode = UInt32(233 + i)
                e.parameter2 = UInt32(i)
                return e
            }
        }

        func build() -> [UInt8] {
            var payload: [CRE.Section: [UInt8]] = [:]
            var w = ByteWriter(); known.forEach { $0.write(to: &w) }; payload[.knownSpells] = w.bytes
            w = ByteWriter(); memInfo.forEach { $0.write(to: &w) }; payload[.memorizationInfo] = w.bytes
            w = ByteWriter(); memorized.forEach { $0.write(to: &w) }; payload[.memorizedSpells] = w.bytes
            w = ByteWriter(); slots.forEach { w.u16($0) }; payload[.itemSlots] = w.bytes
            w = ByteWriter(); items.forEach { $0.write(to: &w) }; payload[.items] = w.bytes
            payload[.effects] = effects().flatMap(\.raw)

            var header = [UInt8](repeating: 0, count: CREHeader.size)
            header.replaceSubrange(0 ..< 8, with: Array("CRE V1.0".utf8))
            header[0x33] = effectVersion == .v1 ? 0 : 1
            header.setU32(1234, at: 0x18) // XP
            header[0x273] = 10           // class
            var body: [UInt8] = []
            var offsets: [CRE.Section: Int] = [:]
            for s in order {
                body += gaps[s] ?? []
                offsets[s] = CREHeader.size + body.count
                body += payload[s]!
            }
            func put(_ s: CRE.Section, _ offsetField: Int, _ countField: Int?, _ count: Int) {
                header.setU32(count == 0 && s != .itemSlots ? emptyOffset : UInt32(offsets[s]!), at: offsetField)
                if let countField { header.setU32(UInt32(count), at: countField) }
            }
            put(.knownSpells, 0x2A0, 0x2A4, known.count)
            put(.memorizationInfo, 0x2A8, 0x2AC, memInfo.count)
            put(.memorizedSpells, 0x2B0, 0x2B4, memorized.count)
            put(.itemSlots, 0x2B8, nil, 1)
            put(.items, 0x2BC, 0x2C0, items.count)
            put(.effects, 0x2C4, 0x2C8, effectCount)
            return header + body + trailing
        }
    }

    static let bifOrder: [CRE.Section] = [.knownSpells, .memorizationInfo, .memorizedSpells, .effects, .items, .itemSlots]

    // MARK: Round-trip

    @Test("Round-trips byte-for-byte", arguments: [
        ("save order, V2", Builder()),
        ("BIF order, V1", Builder(effectVersion: .v1, order: CRETests.bifOrder)),
        ("gaps and trailing", Builder(gaps: [.items: [1, 2, 3], .knownSpells: [9]], trailing: [0xAB, 0xCD])),
        ("empty sections with non-zero offsets", Builder(known: [], memorized: [], items: [], effectCount: 0, emptyOffset: 0x2D4)),
        ("57 slot words", Builder(slots: Array(repeating: 0xFFFF, count: 57))),
        ("slots last", Builder(order: [.knownSpells, .memorizationInfo, .memorizedSpells, .items, .effects, .itemSlots])),
    ])
    func roundTrip(_ name: String, _ builder: Builder) throws {
        let bytes = builder.build()
        let cre = try CRE(bytes: bytes)
        #expect(try cre.serialize() == bytes, "\(name)")
    }

    @Test func decodesSections() throws {
        let cre = try CRE(bytes: Builder().build())
        #expect(cre.header.xp == 1234)
        #expect(cre.header.classID == 10)
        #expect(cre.effectVersion == .v2)
        #expect(cre.knownSpells.first?.resource.name == "SPWI112")
        #expect(cre.memorizedSpells.first?.flags == 1)
        #expect(cre.itemSlots.count == 40)
        #expect(cre.items.first?.resource.name == "SW1H01")
        #expect(cre.effects.map(\.opcode) == [233, 234])
    }

    // MARK: Relayout

    static func checkRelayout(_ builder: Builder, edit: (inout CRE) -> Void) throws {
        var cre = try CRE(bytes: builder.build())
        edit(&cre)
        let written = try cre.serialize()
        let reread = try CRE(bytes: written)
        #expect(reread.header.xp == cre.header.xp)
        #expect(reread.knownSpells == cre.knownSpells)
        #expect(reread.memorizationInfo == cre.memorizationInfo)
        #expect(reread.memorizedSpells == cre.memorizedSpells)
        #expect(reread.itemSlots == cre.itemSlots)
        #expect(reread.items == cre.items)
        #expect(reread.effects == cre.effects)
        // A second write of the re-read creature is stable.
        #expect(try reread.serialize() == written)
        // Header counts match the arrays.
        #expect(reread.header.itemsCount == UInt32(cre.items.count))
        #expect(reread.header.effectsCount == UInt32(cre.effects.count))
    }

    @Test func addItemRelaysOut() throws {
        try Self.checkRelayout(Builder()) { $0.items.append(CREItem(resource: ResRef("POTN08"), charges1: 5)) }
        try Self.checkRelayout(Builder(order: Self.bifOrder)) { $0.items.append(CREItem(resource: ResRef("POTN08"))) }
    }

    @Test func addEffectAndEmptySections() throws {
        try Self.checkRelayout(Builder()) { cre in
            var e = Effect(version: .v2)
            e.opcode = 0x13A
            cre.effects.append(e)
            cre.knownSpells = []
            cre.memorizedSpells = []
        }
        // A section gaining its first entries goes to its engine-order position.
        var builder = Builder(known: [], effectCount: 0)
        builder.order = [.memorizationInfo, .memorizedSpells, .itemSlots, .items]
        var cre = try CRE(bytes: builder.build())
        cre.knownSpells = [KnownSpell(resource: ResRef("SPPR101"), level: 0, type: 0)]
        let reread = try CRE(bytes: try cre.serialize())
        #expect(reread.layout.order.first == .knownSpells)
        #expect(reread.header.knownSpellsOffset == UInt32(CREHeader.size))
    }

    @Test func relayoutKeepsUnknownBytes() throws {
        // (A gap right after the slot block would read as slot words, so use other sections.)
        let builder = Builder(gaps: [.effects: [1, 2, 3], .memorizedSpells: [7, 7]], trailing: [0xAB])
        var cre = try CRE(bytes: builder.build())
        cre.memorizedSpells = []   // its gap must move on, not vanish
        cre.items.append(CREItem(resource: ResRef("POTN08")))
        let written = try cre.serialize()
        let reread = try CRE(bytes: written)
        let allGaps = reread.layout.gaps.values.flatMap { $0 } + reread.layout.trailing
        #expect(allGaps.sorted() == [1, 2, 3, 7, 7, 0xAB].sorted())
        #expect(reread.header.memorizedSpellsOffset == 0)
    }

    @Test func mismatchedEffectVersionIsRefused() throws {
        var cre = try CRE(bytes: Builder().build())
        cre.effects.append(Effect(version: .v1))
        #expect(throws: FormatError.self) { try cre.serialize() }
    }

    @Test func headerSectionTableIsNotWritable() throws {
        var cre = try CRE(bytes: Builder().build())
        #expect(throws: FormatError.self) { try cre.header.setDword(0, at: 0x2C0) }
        try cre.header.setByte(5, at: 0x23F)
        #expect(cre.header.morale == 5)
    }

    // MARK: Malformed input

    @Test func rejectsMalformedFiles() throws {
        let good = Builder().build()
        #expect(throws: FormatError.self) { try CRE(bytes: Array(good.prefix(0x100))) }

        var bad = good
        bad.replaceSubrange(4 ..< 8, with: Array("V1.1".utf8))
        #expect(throws: FormatError.unsupportedVersion(format: CRE.format, found: "V1.1")) { try CRE(bytes: bad) }

        bad = good
        bad[0x33] = 7
        #expect(throws: FormatError.self) { try CRE(bytes: bad) }

        // Effect count far past the end.
        bad = good
        bad.setU32(0x7FFF_FFFF, at: 0x2C8)
        #expect(throws: FormatError.self) { try CRE(bytes: bad) }

        // Items overlapping known spells.
        bad = good
        bad.setU32(UInt32(CREHeader.size), at: 0x2BC)
        #expect(throws: FormatError.self) { try CRE(bytes: bad) }

        // Section starting inside the header.
        bad = good
        bad.setU32(0x100, at: 0x2A0)
        #expect(throws: FormatError.self) { try CRE(bytes: bad) }

    }

    @Test func oddBytesAfterSlotsArePreserved() throws {
        // Slots last with one extra byte: it becomes trailing, not a slot.
        let bytes = Builder(order: Self.bifOrder).build() + [0x5A]
        let cre = try CRE(bytes: bytes)
        #expect(cre.itemSlots.count == 40)
        #expect(cre.layout.trailing == [0x5A])
        #expect(try cre.serialize() == bytes)
    }
}
