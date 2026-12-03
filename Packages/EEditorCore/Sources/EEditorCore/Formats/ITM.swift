import Foundation

/// ITM V1 item (read-only).
/// https://gibberlings3.github.io/iesdp/file_formats/ie_formats/itm_v1.htm
public struct ITM: Equatable, Sendable {
    public static let format = "ITM V1"
    static let headerSize = 0x72

    /// The raw 0x72-byte header; accessors below read it at the IESDP offsets.
    public let raw: [UInt8]
    public let abilities: [ItemAbility]
    /// Effects applied while the item is equipped.
    public let equippingEffects: [Effect]

    public init(bytes: [UInt8]) throws {
        let r = ByteReader(bytes, format: Self.format)
        try r.checkRegion(offset: 0, count: 1, size: Self.headerSize, field: "header")
        let raw = Array(bytes[0 ..< Self.headerSize])
        try checkSignature(raw, signature: "ITM ", version: "V1  ", format: Self.format)

        let abilityOffset = Int(raw.u32(at: 0x64))
        let abilityCount = Int(raw.u16(at: 0x68))
        try r.checkRegion(offset: abilityOffset, count: abilityCount, size: ItemAbility.size, field: "extended headers")
        let abilityRaws = (0 ..< abilityCount).map { i in
            Array(bytes[abilityOffset + i * ItemAbility.size ..< abilityOffset + (i + 1) * ItemAbility.size])
        }
        var uses = [FeatureBlocks.Use(index: Int(raw.u16(at: 0x6E)), count: Int(raw.u16(at: 0x70)), label: "equipping effects")]
        for (i, a) in abilityRaws.enumerated() {
            uses.append(FeatureBlocks.Use(index: Int(a.u16(at: 0x20)), count: Int(a.u16(at: 0x1E)), label: "ability \(i) effects"))
        }
        let effects = try FeatureBlocks.read(r, tableOffset: Int(raw.u32(at: 0x6A)), uses: uses, format: Self.format)

        self.raw = raw
        equippingEffects = effects[0]
        abilities = zip(abilityRaws, effects.dropFirst()).map { ItemAbility(raw: $0, effects: $1) }
    }

    public init(contentsOf url: URL) throws {
        try self.init(bytes: Array(try Data(contentsOf: url)))
    }

    /// The identified name when `identified` and set, otherwise the unidentified name.
    public func name(in tlk: TLK, identified: Bool = true) throws -> String? {
        let strref = (identified ? validStrRef(identifiedName) : nil) ?? validStrRef(unidentifiedName)
        return try strref.flatMap { try tlk.string($0) }
    }

    public func description(in tlk: TLK, identified: Bool = true) throws -> String? {
        let strref = (identified ? validStrRef(identifiedDescription) : nil) ?? validStrRef(unidentifiedDescription)
        return try strref.flatMap { try tlk.string($0) }
    }

    public var unidentifiedName: StrRef { raw.u32(at: 0x08) }
    public var identifiedName: StrRef { raw.u32(at: 0x0C) }
    /// BG: replacement item. PST:EE: drop sound.
    public var replacement: ResRef { raw.resRef(at: 0x10) }
    public var flags: UInt32 { raw.u32(at: 0x18) }
    /// ITEMCAT.IDS-style type (armor, potion, sword, …).
    public var itemType: UInt16 { raw.u16(at: 0x1C) }
    /// Usability bitmask (bit set = unusable), 4 bytes at 0x1E.
    public var usability: UInt32 { raw.u32(at: 0x1E) }
    public var animation: String { fixedText(raw[0x22 ..< 0x24]) }
    public var minLevel: UInt16 { raw.u16(at: 0x24) }
    public var minStrength: UInt16 { raw.u16(at: 0x26) }
    public var minStrengthBonus: UInt8 { raw[0x28] }
    public var minIntelligence: UInt8 { raw[0x2A] }
    public var minDexterity: UInt8 { raw[0x2C] }
    public var minWisdom: UInt8 { raw[0x2E] }
    public var minConstitution: UInt8 { raw[0x30] }
    public var minCharisma: UInt16 { raw.u16(at: 0x32) }
    /// Kit usability bytes 1–4 (0x29, 0x2B, 0x2D, 0x2F).
    public var kitUsability: [UInt8] { [raw[0x29], raw[0x2B], raw[0x2D], raw[0x2F]] }
    public var proficiency: UInt8 { raw[0x31] }
    public var price: UInt32 { raw.u32(at: 0x34) }
    public var stackAmount: UInt16 { raw.u16(at: 0x38) }
    public var inventoryIcon: ResRef { raw.resRef(at: 0x3A) }
    public var loreToIdentify: UInt16 { raw.u16(at: 0x42) }
    public var groundIcon: ResRef { raw.resRef(at: 0x44) }
    public var weight: UInt32 { raw.u32(at: 0x4C) }
    public var unidentifiedDescription: StrRef { raw.u32(at: 0x50) }
    public var identifiedDescription: StrRef { raw.u32(at: 0x54) }
    public var descriptionIcon: ResRef { raw.resRef(at: 0x58) }
    public var enchantment: UInt32 { raw.u32(at: 0x60) }
}

/// An item extended header ("ability"), 0x38 bytes.
/// https://gibberlings3.github.io/iesdp/file_formats/ie_formats/itm_v1.htm#Header_Abilities
public struct ItemAbility: Equatable, Sendable {
    static let size = 0x38
    public let raw: [UInt8]
    public let effects: [Effect]

    /// 0 none, 1 melee, 2 ranged, 3 magical, 4 launcher.
    public var attackType: UInt8 { raw[0x00] }
    /// Bit 0: identification required.
    public var identificationRequirement: UInt8 { raw[0x01] }
    /// 0 none, 1 weapon, 2 spell, 3 item, 4 ability.
    public var location: UInt8 { raw[0x02] }
    public var useIcon: ResRef { raw.resRef(at: 0x04) }
    public var target: UInt8 { raw[0x0C] }
    public var targetCount: UInt8 { raw[0x0D] }
    public var range: UInt16 { raw.u16(at: 0x0E) }
    public var launcherRequired: UInt8 { raw[0x10] }
    public var speedFactor: UInt8 { raw[0x12] }
    public var thac0Bonus: Int16 { Int16(bitPattern: raw.u16(at: 0x14)) }
    public var diceSides: UInt8 { raw[0x16] }
    public var diceThrown: UInt8 { raw[0x18] }
    public var damageBonus: Int16 { Int16(bitPattern: raw.u16(at: 0x1A)) }
    public var damageType: UInt16 { raw.u16(at: 0x1C) }
    public var maxCharges: UInt16 { raw.u16(at: 0x22) }
    public var chargeDepletion: UInt16 { raw.u16(at: 0x24) }
    public var flags: UInt32 { raw.u32(at: 0x26) }
    public var projectile: UInt16 { raw.u16(at: 0x2A) }
}
