/// The 0x2D4-byte CRE V1.0 header, kept as raw bytes so every field (documented or not)
/// survives. Accessors read and write at the IESDP offsets.
/// https://gibberlings3.github.io/iesdp/file_formats/ie_formats/cre_v1.htm#CREV1_0_Header
///
/// Section offsets and counts (0x2A0–0x2C8) are read-only here: `CRE.serialize()` owns them.
public struct CREHeader: Equatable, Sendable {
    public static let size = 0x2D4
    public private(set) var raw: [UInt8]

    init(raw: [UInt8]) throws {
        guard raw.count == Self.size else {
            throw FormatError.truncated(format: CRE.format, offset: 0, needed: Self.size, available: raw.count)
        }
        self.raw = raw
    }

    // MARK: Generic access for fields without a named accessor

    public func byte(at offset: Int) -> UInt8 { raw.u8(at: offset) }
    public func word(at offset: Int) -> UInt16 { raw.u16(at: offset) }
    public func dword(at offset: Int) -> UInt32 { raw.u32(at: offset) }

    /// Writes a byte outside the section table; offsets 0x2A0–0x2CB are refused.
    public mutating func setByte(_ v: UInt8, at offset: Int) throws {
        try checkWritable(offset, 1); raw.setU8(v, at: offset)
    }
    public mutating func setWord(_ v: UInt16, at offset: Int) throws {
        try checkWritable(offset, 2); raw.setU16(v, at: offset)
    }
    public mutating func setDword(_ v: UInt32, at offset: Int) throws {
        try checkWritable(offset, 4); raw.setU32(v, at: offset)
    }

    private func checkWritable(_ offset: Int, _ width: Int) throws {
        let sectionTable = 0x2A0 ..< 0x2CC
        guard offset >= 8, offset + width <= Self.size, !sectionTable.overlaps(offset ..< offset + width) else {
            throw FormatError.invalidModel(format: CRE.format, reason: "header offset 0x\(String(offset, radix: 16)) is not writable")
        }
    }

    // MARK: Identity

    public var longName: StrRef { get { raw.u32(at: 0x08) } set { raw.setU32(newValue, at: 0x08) } }
    public var shortName: StrRef { get { raw.u32(at: 0x0C) } set { raw.setU32(newValue, at: 0x0C) } }
    public var flags: UInt32 { get { raw.u32(at: 0x10) } set { raw.setU32(newValue, at: 0x10) } }
    public var xpValue: UInt32 { get { raw.u32(at: 0x14) } set { raw.setU32(newValue, at: 0x14) } }
    /// Party members: current XP. Others: power level.
    public var xp: UInt32 { get { raw.u32(at: 0x18) } set { raw.setU32(newValue, at: 0x18) } }
    public var gold: UInt32 { get { raw.u32(at: 0x1C) } set { raw.setU32(newValue, at: 0x1C) } }
    /// STATE.IDS bits.
    public var stateFlags: UInt32 { get { raw.u32(at: 0x20) } set { raw.setU32(newValue, at: 0x20) } }
    public var currentHP: UInt16 { get { raw.u16(at: 0x24) } set { raw.setU16(newValue, at: 0x24) } }
    public var maxHP: UInt16 { get { raw.u16(at: 0x26) } set { raw.setU16(newValue, at: 0x26) } }
    public var animationID: UInt32 { get { raw.u32(at: 0x28) } set { raw.setU32(newValue, at: 0x28) } }

    /// Metal, minor, major, skin, leather, armor, hair (0x2C–0x32).
    public var colors: [UInt8] {
        get { Array(raw[0x2C ..< 0x33]) }
        set { for (i, v) in newValue.prefix(7).enumerated() { raw[0x2C + i] = v } }
    }

    /// CRE byte 0x33. Fixed for the life of the creature (it decides the effect record size).
    public var effectVersion: EffectVersion { raw[0x33] == 0 ? .v1 : .v2 }

    public var smallPortrait: ResRef { get { raw.resRef(at: 0x34) } set { raw.setResRef(newValue, at: 0x34) } }
    public var largePortrait: ResRef { get { raw.resRef(at: 0x3C) } set { raw.setResRef(newValue, at: 0x3C) } }

    // MARK: Combat and skills

    public var reputation: UInt8 { get { raw[0x44] } set { raw[0x44] = newValue } }
    public var hideInShadows: UInt8 { get { raw[0x45] } set { raw[0x45] = newValue } }
    /// Setting it sets the effective AC (0x48) too, as the engine keeps them (equal in all 318
    /// creatures of the fixtures).
    public var naturalAC: Int16 {
        get { Int16(bitPattern: raw.u16(at: 0x46)) }
        set {
            raw.setU16(UInt16(bitPattern: newValue), at: 0x46)
            raw.setU16(UInt16(bitPattern: newValue), at: 0x48)
        }
    }
    public var effectiveAC: Int16 { get { Int16(bitPattern: raw.u16(at: 0x48)) } set { raw.setU16(UInt16(bitPattern: newValue), at: 0x48) } }
    public var thac0: UInt8 { get { raw[0x52] } set { raw[0x52] = newValue } }
    public var attacks: UInt8 { get { raw[0x53] } set { raw[0x53] = newValue } }
    /// Death, wands, polymorph, breath, spells (0x54–0x58).
    public var savingThrows: [UInt8] {
        get { Array(raw[0x54 ..< 0x59]) }
        set { for (i, v) in newValue.prefix(5).enumerated() { raw[0x54 + i] = v } }
    }
    /// Fire, cold, electricity, acid, magic, magic fire, magic cold, slashing, crushing,
    /// piercing, missile (0x59–0x63).
    public var resistances: [UInt8] {
        get { Array(raw[0x59 ..< 0x64]) }
        set { for (i, v) in newValue.prefix(11).enumerated() { raw[0x59 + i] = v } }
    }
    public var detectIllusion: UInt8 { get { raw[0x64] } set { raw[0x64] = newValue } }
    public var setTraps: UInt8 { get { raw[0x65] } set { raw[0x65] = newValue } }
    public var lore: UInt8 { get { raw[0x66] } set { raw[0x66] = newValue } }
    public var lockpicking: UInt8 { get { raw[0x67] } set { raw[0x67] = newValue } }
    public var moveSilently: UInt8 { get { raw[0x68] } set { raw[0x68] = newValue } }
    public var findTraps: UInt8 { get { raw[0x69] } set { raw[0x69] = newValue } }
    public var pickPockets: UInt8 { get { raw[0x6A] } set { raw[0x6A] = newValue } }
    public var fatigue: UInt8 { get { raw[0x6B] } set { raw[0x6B] = newValue } }
    public var intoxication: UInt8 { get { raw[0x6C] } set { raw[0x6C] = newValue } }
    public var luck: UInt8 { get { raw[0x6D] } set { raw[0x6D] = newValue } }
    public var turnUndeadLevel: UInt8 { get { raw[0x82] } set { raw[0x82] = newValue } }
    public var tracking: UInt8 { get { raw[0x83] } set { raw[0x83] = newValue } }
    // Single resistances and the rest of the Skills tab's fields.
    public var resistFire: UInt8 { get { raw[0x59] } set { raw[0x59] = newValue } }
    public var resistCold: UInt8 { get { raw[0x5A] } set { raw[0x5A] = newValue } }
    public var resistElectricity: UInt8 { get { raw[0x5B] } set { raw[0x5B] = newValue } }
    public var resistAcid: UInt8 { get { raw[0x5C] } set { raw[0x5C] = newValue } }
    public var resistMagic: UInt8 { get { raw[0x5D] } set { raw[0x5D] = newValue } }
    public var resistMagicFire: UInt8 { get { raw[0x5E] } set { raw[0x5E] = newValue } }
    public var resistMagicCold: UInt8 { get { raw[0x5F] } set { raw[0x5F] = newValue } }
    public var resistSlashing: UInt8 { get { raw[0x60] } set { raw[0x60] = newValue } }
    public var resistCrushing: UInt8 { get { raw[0x61] } set { raw[0x61] = newValue } }
    public var resistPiercing: UInt8 { get { raw[0x62] } set { raw[0x62] = newValue } }
    public var resistMissile: UInt8 { get { raw[0x63] } set { raw[0x63] = newValue } }
    /// Signed.
    public var luckValue: Int8 { get { Int8(bitPattern: raw[0x6D]) } set { raw[0x6D] = UInt8(bitPattern: newValue) } }
    public var moraleRecoveryTime: UInt16 { get { raw.u16(at: 0x242) } set { raw.setU16(newValue, at: 0x242) } }

    /// The 100 sound-set and other strrefs at 0xA4.
    public func strref(_ index: Int) -> StrRef { raw.u32(at: 0xA4 + 4 * index) }
    /// Sets one of the 100 strrefs (74 is the biography).
    public mutating func setStrref(_ index: Int, _ value: StrRef) {
        guard (0 ..< 100).contains(index) else { return }
        raw.setU32(value, at: 0xA4 + 4 * index)
    }

    // MARK: Class and abilities

    /// Highest level in first, second, third class.
    public var levels: [UInt8] {
        get { Array(raw[0x234 ..< 0x237]) }
        set { for (i, v) in newValue.prefix(3).enumerated() { raw[0x234 + i] = v } }
    }
    public var sex: UInt8 { get { raw[0x237] } set { raw[0x237] = newValue } }
    public var strength: UInt8 { get { raw[0x238] } set { raw[0x238] = newValue } }
    public var strengthBonus: UInt8 { get { raw[0x239] } set { raw[0x239] = newValue } }
    public var intelligence: UInt8 { get { raw[0x23A] } set { raw[0x23A] = newValue } }
    public var wisdom: UInt8 { get { raw[0x23B] } set { raw[0x23B] = newValue } }
    public var dexterity: UInt8 { get { raw[0x23C] } set { raw[0x23C] = newValue } }
    public var constitution: UInt8 { get { raw[0x23D] } set { raw[0x23D] = newValue } }
    public var charisma: UInt8 { get { raw[0x23E] } set { raw[0x23E] = newValue } }
    public var morale: UInt8 { get { raw[0x23F] } set { raw[0x23F] = newValue } }
    public var moraleBreak: UInt8 { get { raw[0x240] } set { raw[0x240] = newValue } }
    public var racialEnemy: UInt8 { get { raw[0x241] } set { raw[0x241] = newValue } }
    public var kit: UInt32 { get { raw.u32(at: 0x244) } set { raw.setU32(newValue, at: 0x244) } }

    /// Override, class, race, general, default scripts (0x248–0x26F).
    public func script(_ index: Int) -> ResRef { raw.resRef(at: 0x248 + 8 * index) }

    public var enemyAlly: UInt8 { get { raw[0x270] } set { raw[0x270] = newValue } }
    public var general: UInt8 { get { raw[0x271] } set { raw[0x271] = newValue } }
    public var race: UInt8 { get { raw[0x272] } set { raw[0x272] = newValue } }
    public var classID: UInt8 { get { raw[0x273] } set { raw[0x273] = newValue } }
    public var specific: UInt8 { get { raw[0x274] } set { raw[0x274] = newValue } }
    public var gender: UInt8 { get { raw[0x275] } set { raw[0x275] = newValue } }
    public var alignment: UInt8 { get { raw[0x27B] } set { raw[0x27B] = newValue } }

    /// Death variable (32 bytes at 0x280), up to the first NUL.
    public var deathVariable: String {
        return latin1(raw[0x280 ..< 0x2A0].prefix { $0 != 0 })
    }

    public var dialog: ResRef { get { raw.resRef(at: 0x2CC) } set { raw.setResRef(newValue, at: 0x2CC) } }

    // MARK: Section table (read-only)

    public var knownSpellsOffset: UInt32 { raw.u32(at: 0x2A0) }
    public var knownSpellsCount: UInt32 { raw.u32(at: 0x2A4) }
    public var memorizationInfoOffset: UInt32 { raw.u32(at: 0x2A8) }
    public var memorizationInfoCount: UInt32 { raw.u32(at: 0x2AC) }
    public var memorizedSpellsOffset: UInt32 { raw.u32(at: 0x2B0) }
    public var memorizedSpellsCount: UInt32 { raw.u32(at: 0x2B4) }
    public var itemSlotsOffset: UInt32 { raw.u32(at: 0x2B8) }
    public var itemsOffset: UInt32 { raw.u32(at: 0x2BC) }
    public var itemsCount: UInt32 { raw.u32(at: 0x2C0) }
    public var effectsOffset: UInt32 { raw.u32(at: 0x2C4) }
    public var effectsCount: UInt32 { raw.u32(at: 0x2C8) }
}
