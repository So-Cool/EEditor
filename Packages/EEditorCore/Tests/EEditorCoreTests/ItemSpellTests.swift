import Testing
@testable import EEditorCore

@Suite("ITM V1 and SPL V1")
struct ItemSpellTests {
    /// Header, then a padding gap (extended headers aren't contiguous), the extended headers,
    /// and a feature table of `effects` entries. `uses` = (index, count) for the equipping/casting
    /// set, then for each ability.
    static func build(signature: String, abilitySize: Int, abilities: Int, effects: Int,
                      uses: [(Int, Int)], header: (inout [UInt8]) -> Void = { _ in }) -> [UInt8] {
        let headerSize = 0x72
        let gap = 16
        let abilityOffset = headerSize + gap
        let tableOffset = abilityOffset + abilities * abilitySize
        var raw = [UInt8](repeating: 0, count: headerSize)
        raw.replaceSubrange(0 ..< 8, with: Array("\(signature)V1  ".utf8))
        raw.setU32(UInt32(abilityOffset), at: 0x64)
        raw.setU16(UInt16(abilities), at: 0x68)
        raw.setU32(UInt32(tableOffset), at: 0x6A)
        raw.setU16(UInt16(uses[0].0), at: 0x6E)
        raw.setU16(UInt16(uses[0].1), at: 0x70)
        header(&raw)
        var body = [UInt8](repeating: 0xEE, count: gap)
        for i in 0 ..< abilities {
            var a = [UInt8](repeating: 0, count: abilitySize)
            a[0] = UInt8(i + 1)
            a.setU16(UInt16(uses[i + 1].1), at: 0x1E)
            a.setU16(UInt16(uses[i + 1].0), at: 0x20)
            body += a
        }
        for i in 0 ..< effects {
            var e = Effect(version: .v1)
            e.opcode = UInt32(100 + i)
            body += e.raw
        }
        return raw + body
    }

    static func item(effects: Int = 3, uses: [(Int, Int)] = [(0, 1), (1, 1), (2, 1)]) -> [UInt8] {
        build(signature: "ITM ", abilitySize: ItemAbility.size, abilities: 2, effects: effects, uses: uses) { h in
            h.setU32(1234, at: 0x08)            // unidentified name
            h.setU32(5678, at: 0x0C)            // identified name
            h.setU16(20, at: 0x1C)              // type
            h.setU32(250, at: 0x34)             // price
            h.setResRef(ResRef("ISW1H01"), at: 0x3A)
            h.setU32(4, at: 0x4C)               // weight
        }
    }

    static func spell() -> [UInt8] {
        build(signature: "SPL ", abilitySize: SpellAbility.size, abilities: 2, effects: 4, uses: [(0, 1), (1, 2), (3, 1)]) { h in
            h.setU32(4321, at: 0x08)
            h.setU16(1, at: 0x1C)               // wizard
            h.setU32(7, at: 0x34)               // level
            h.setResRef(ResRef("SPWI710C"), at: 0x3A)
        }
    }

    @Test func readsItem() throws {
        let itm = try ITM(bytes: Self.item())
        #expect(itm.unidentifiedName == 1234)
        #expect(itm.identifiedName == 5678)
        #expect(itm.itemType == 20)
        #expect(itm.price == 250)
        #expect(itm.weight == 4)
        #expect(itm.inventoryIcon.name == "ISW1H01")
        #expect(itm.abilities.map(\.attackType) == [1, 2])
        #expect(itm.equippingEffects.map(\.opcode) == [100])
        #expect(itm.abilities.map { $0.effects.map(\.opcode) } == [[101], [102]])
    }

    @Test func readsSpell() throws {
        let spl = try SPL(bytes: Self.spell())
        #expect(spl.nameStrRef == 4321)
        #expect(spl.spellType == 1)
        #expect(spl.level == 7)
        #expect(spl.spellbookIcon.name == "SPWI710C")
        #expect(spl.castingEffects.map(\.opcode) == [100])
        #expect(spl.abilities.map { $0.effects.map(\.opcode) } == [[101, 102], [103]])
    }

    @Test func namesComeFromTheTLKWithFallback() throws {
        var strings = Array(repeating: "", count: 6000)
        strings[1234] = "Sword"
        strings[5678] = "Long Sword +1"
        let tlk = try TLK(bytes: TLKTests.makeTLK(strings))
        let itm = try ITM(bytes: Self.item())
        #expect(try itm.name(in: tlk) == "Long Sword +1")
        #expect(try itm.name(in: tlk, identified: false) == "Sword")
        // An unset identified name falls back to the unidentified one.
        var bytes = Self.item()
        bytes.setU32(0xFFFF_FFFF, at: 0x0C)
        #expect(try ITM(bytes: bytes).name(in: tlk) == "Sword")
    }

    @Test func rejectsMalformedFiles() throws {
        #expect(throws: FormatError.self) { try ITM(bytes: Array(Self.item().prefix(0x40))) }
        #expect(throws: FormatError.badSignature(format: ITM.format, found: "SPL ")) { try ITM(bytes: Self.spell()) }
        var bad = Self.item()
        bad.replaceSubrange(4 ..< 8, with: Array("V1.1".utf8))
        #expect(throws: FormatError.unsupportedVersion(format: ITM.format, found: "V1.1")) { try ITM(bytes: bad) }

        bad = Self.item() // extended headers past EOF
        bad.setU16(500, at: 0x68)
        #expect(throws: FormatError.self) { try ITM(bytes: bad) }

        // An ability's effects run past the table (and the file).
        #expect(throws: FormatError.self) { try ITM(bytes: Self.item(effects: 3, uses: [(0, 1), (1, 1), (2, 9)])) }

        bad = Self.spell() // feature table offset past EOF
        bad.setU32(0xFFFF_0000, at: 0x6A)
        #expect(throws: FormatError.self) { try SPL(bytes: bad) }
    }

    @Test func noEffectsAtAll() throws {
        let bytes = Self.build(signature: "ITM ", abilitySize: ItemAbility.size, abilities: 0, effects: 0, uses: [(0, 0)])
        let itm = try ITM(bytes: bytes)
        #expect(itm.abilities.isEmpty)
        #expect(itm.equippingEffects.isEmpty)
    }
}
