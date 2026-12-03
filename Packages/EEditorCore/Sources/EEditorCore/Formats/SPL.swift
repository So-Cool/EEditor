import Foundation

/// SPL V1 spell (read-only).
/// https://gibberlings3.github.io/iesdp/file_formats/ie_formats/spl_v1.htm
public struct SPL: Equatable, Sendable {
    public static let format = "SPL V1"
    static let headerSize = 0x72

    /// The raw 0x72-byte header; accessors below read it at the IESDP offsets.
    public let raw: [UInt8]
    public let abilities: [SpellAbility]
    /// Effects applied to the caster when casting.
    public let castingEffects: [Effect]

    public init(bytes: [UInt8]) throws {
        let r = ByteReader(bytes, format: Self.format)
        try r.checkRegion(offset: 0, count: 1, size: Self.headerSize, field: "header")
        let raw = Array(bytes[0 ..< Self.headerSize])
        try checkSignature(raw, signature: "SPL ", version: "V1  ", format: Self.format)

        let abilityOffset = Int(raw.u32(at: 0x64))
        let abilityCount = Int(raw.u16(at: 0x68))
        try r.checkRegion(offset: abilityOffset, count: abilityCount, size: SpellAbility.size, field: "extended headers")
        let abilityRaws = (0 ..< abilityCount).map { i in
            Array(bytes[abilityOffset + i * SpellAbility.size ..< abilityOffset + (i + 1) * SpellAbility.size])
        }
        var uses = [FeatureBlocks.Use(index: Int(raw.u16(at: 0x6E)), count: Int(raw.u16(at: 0x70)), label: "casting effects")]
        for (i, a) in abilityRaws.enumerated() {
            uses.append(FeatureBlocks.Use(index: Int(a.u16(at: 0x20)), count: Int(a.u16(at: 0x1E)), label: "ability \(i) effects"))
        }
        let effects = try FeatureBlocks.read(r, tableOffset: Int(raw.u32(at: 0x6A)), uses: uses, format: Self.format)

        self.raw = raw
        castingEffects = effects[0]
        abilities = zip(abilityRaws, effects.dropFirst()).map { SpellAbility(raw: $0, effects: $1) }
    }

    public init(contentsOf url: URL) throws {
        try self.init(bytes: Array(try Data(contentsOf: url)))
    }

    /// The spell's name (spells only use the "unidentified" strref).
    public func name(in tlk: TLK) throws -> String? {
        try validStrRef(nameStrRef).flatMap { try tlk.string($0) }
    }

    public func description(in tlk: TLK) throws -> String? {
        try validStrRef(descriptionStrRef).flatMap { try tlk.string($0) }
    }

    public var nameStrRef: StrRef { raw.u32(at: 0x08) }
    public var completionSound: ResRef { raw.resRef(at: 0x10) }
    public var flags: UInt32 { raw.u32(at: 0x18) }
    /// 0 special, 1 wizard, 2 priest, 3 psionic, 4 innate, 5 bard song.
    public var spellType: UInt16 { raw.u16(at: 0x1C) }
    public var exclusionFlags: UInt32 { raw.u32(at: 0x1E) }
    public var castingGraphics: UInt16 { raw.u16(at: 0x22) }
    /// Primary type (school).
    public var school: UInt8 { raw[0x25] }
    public var secondaryType: UInt8 { raw[0x27] }
    public var level: UInt32 { raw.u32(at: 0x34) }
    /// The engine swaps the last character for the memorized/spellbook variant.
    public var spellbookIcon: ResRef { raw.resRef(at: 0x3A) }
    public var descriptionStrRef: StrRef { raw.u32(at: 0x50) }
}

/// A spell extended header ("ability"), 0x28 bytes, usually one per caster-level band.
/// https://gibberlings3.github.io/iesdp/file_formats/ie_formats/spl_v1.htm#splv1_Extended_Header
public struct SpellAbility: Equatable, Sendable {
    static let size = 0x28
    public let raw: [UInt8]
    public let effects: [Effect]

    /// 1 standard, 2 projectile.
    public var form: UInt8 { raw[0x00] }
    /// 0 none, 1 weapon, 2 spell, 3 item, 4 ability.
    public var location: UInt16 { raw.u16(at: 0x02) }
    public var memorizedIcon: ResRef { raw.resRef(at: 0x04) }
    public var target: UInt8 { raw[0x0C] }
    public var targetCount: UInt8 { raw[0x0D] }
    public var range: UInt16 { raw.u16(at: 0x0E) }
    public var levelRequired: UInt16 { raw.u16(at: 0x10) }
    /// Tenths of a round.
    public var castingTime: UInt16 { raw.u16(at: 0x12) }
    public var timesPerDay: UInt16 { raw.u16(at: 0x14) }
    public var projectile: UInt16 { raw.u16(at: 0x26) }
}
