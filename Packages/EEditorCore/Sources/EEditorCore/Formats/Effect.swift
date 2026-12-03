/// Which effect structure a CRE embeds (CRE byte 0x33).
public enum EffectVersion: Sendable {
    /// 0x30-byte feature block. https://gibberlings3.github.io/iesdp/file_formats/ie_formats/itm_v1.htm#featureBlock
    case v1
    /// EFF V2 without its 8-byte file header.
    /// https://gibberlings3.github.io/iesdp/file_formats/ie_formats/eff_v2.htm
    case v2

    public var size: Int {
        switch self {
        case .v1: 0x30
        case .v2: 0x108
        }
    }
}

/// An effect embedded in a CRE. The raw bytes are the source of truth, so fields we don't
/// model survive untouched; accessors read and write them at the IESDP offsets.
///
/// V1 stores several fields in fewer bits than V2 (e.g. target and power are bytes). Setting
/// a V1 field keeps only the bits the field can hold; callers validate ranges.
public struct Effect: Hashable, Sendable {
    public let version: EffectVersion
    public private(set) var raw: [UInt8]

    public init(version: EffectVersion, raw: [UInt8]) throws {
        guard raw.count == version.size else {
            throw FormatError.truncated(format: "EFF", offset: 0, needed: version.size, available: raw.count)
        }
        self.version = version
        self.raw = raw
    }

    /// A zeroed effect of the given version.
    public init(version: EffectVersion) {
        self.version = version
        self.raw = Array(repeating: 0, count: version.size)
    }

    private func get(_ v1: (Int, Int), _ v2: Int) -> UInt32 {
        switch version {
        case .v1:
            switch v1.1 {
            case 1: UInt32(raw.u8(at: v1.0))
            case 2: UInt32(raw.u16(at: v1.0))
            default: raw.u32(at: v1.0)
            }
        case .v2: raw.u32(at: v2)
        }
    }

    private mutating func set(_ value: UInt32, _ v1: (Int, Int), _ v2: Int) {
        switch version {
        case .v1:
            switch v1.1 {
            case 1: raw.setU8(UInt8(truncatingIfNeeded: value), at: v1.0)
            case 2: raw.setU16(UInt16(truncatingIfNeeded: value), at: v1.0)
            default: raw.setU32(value, at: v1.0)
            }
        case .v2: raw.setU32(value, at: v2)
        }
    }

    // (V1 offset, V1 width), V2 offset
    public var opcode: UInt32 {
        get { get((0x00, 2), 0x08) }
        set { set(newValue, (0x00, 2), 0x08) }
    }
    public var target: UInt32 {
        get { get((0x02, 1), 0x0C) }
        set { set(newValue, (0x02, 1), 0x0C) }
    }
    public var power: UInt32 {
        get { get((0x03, 1), 0x10) }
        set { set(newValue, (0x03, 1), 0x10) }
    }
    public var parameter1: UInt32 {
        get { get((0x04, 4), 0x14) }
        set { set(newValue, (0x04, 4), 0x14) }
    }
    public var parameter2: UInt32 {
        get { get((0x08, 4), 0x18) }
        set { set(newValue, (0x08, 4), 0x18) }
    }
    /// V2 stores timing as a word at 0x1C (with another word after it).
    public var timing: UInt32 {
        get { version == .v1 ? UInt32(raw.u8(at: 0x0C)) : UInt32(raw.u16(at: 0x1C)) }
        set {
            if version == .v1 { raw.setU8(UInt8(truncatingIfNeeded: newValue), at: 0x0C) }
            else { raw.setU16(UInt16(truncatingIfNeeded: newValue), at: 0x1C) }
        }
    }
    public var dispelResistance: UInt32 {
        get { get((0x0D, 1), 0x54) }
        set { set(newValue, (0x0D, 1), 0x54) }
    }
    public var duration: UInt32 {
        get { get((0x0E, 4), 0x20) }
        set { set(newValue, (0x0E, 4), 0x20) }
    }
    public var probability1: UInt32 {
        get { version == .v1 ? UInt32(raw.u8(at: 0x12)) : UInt32(raw.u16(at: 0x24)) }
        set {
            if version == .v1 { raw.setU8(UInt8(truncatingIfNeeded: newValue), at: 0x12) }
            else { raw.setU16(UInt16(truncatingIfNeeded: newValue), at: 0x24) }
        }
    }
    public var probability2: UInt32 {
        get { version == .v1 ? UInt32(raw.u8(at: 0x13)) : UInt32(raw.u16(at: 0x26)) }
        set {
            if version == .v1 { raw.setU8(UInt8(truncatingIfNeeded: newValue), at: 0x13) }
            else { raw.setU16(UInt16(truncatingIfNeeded: newValue), at: 0x26) }
        }
    }
    public var resource: ResRef {
        get { raw.resRef(at: version == .v1 ? 0x14 : 0x28) }
        set { raw.setResRef(newValue, at: version == .v1 ? 0x14 : 0x28) }
    }
    public var diceThrown: UInt32 {
        get { get((0x1C, 4), 0x30) }
        set { set(newValue, (0x1C, 4), 0x30) }
    }
    public var diceSides: UInt32 {
        get { get((0x20, 4), 0x34) }
        set { set(newValue, (0x20, 4), 0x34) }
    }
    public var savingThrowType: UInt32 {
        get { get((0x24, 4), 0x38) }
        set { set(newValue, (0x24, 4), 0x38) }
    }
    public var saveBonus: Int32 {
        get { Int32(bitPattern: get((0x28, 4), 0x3C)) }
        set { set(UInt32(bitPattern: newValue), (0x28, 4), 0x3C) }
    }
    public var special: UInt32 {
        get { get((0x2C, 4), 0x40) }
        set { set(newValue, (0x2C, 4), 0x40) }
    }

    // MARK: V2 only (nil for V1; setting them on a V1 effect does nothing)

    private func v2(_ offset: Int) -> UInt32? { version == .v2 ? raw.u32(at: offset) : nil }
    private mutating func setV2(_ value: UInt32?, _ offset: Int) {
        if version == .v2, let value { raw.setU32(value, at: offset) }
    }
    private func v2Ref(_ offset: Int) -> ResRef? { version == .v2 ? raw.resRef(at: offset) : nil }
    private mutating func setV2Ref(_ value: ResRef?, _ offset: Int) {
        if version == .v2, let value { raw.setResRef(value, at: offset) }
    }

    /// The spell school (MSCHOOL.IDS) and secondary type (MSECTYPE.IDS) of what applied it.
    public var school: UInt32? { get { v2(0x44) } set { setV2(newValue, 0x44) } }
    public var parameter3: UInt32? { get { v2(0x58) } set { setV2(newValue, 0x58) } }
    public var parameter4: UInt32? { get { v2(0x5C) } set { setV2(newValue, 0x5C) } }
    /// Game time when applied, in ticks.
    public var timeApplied: UInt32? { get { v2(0x64) } set { setV2(newValue, 0x64) } }
    public var resource2: ResRef? { get { v2Ref(0x68) } set { setV2Ref(newValue, 0x68) } }
    public var resource3: ResRef? { get { v2Ref(0x70) } set { setV2Ref(newValue, 0x70) } }
    /// Caster and target coordinates (x, y), −1 when none.
    public var casterX: UInt32? { get { v2(0x78) } set { setV2(newValue, 0x78) } }
    public var casterY: UInt32? { get { v2(0x7C) } set { setV2(newValue, 0x7C) } }
    public var targetX: UInt32? { get { v2(0x80) } set { setV2(newValue, 0x80) } }
    public var targetY: UInt32? { get { v2(0x84) } set { setV2(newValue, 0x84) } }
    /// 0 = none, 1 = spell, 2 = item.
    public var parentResourceType: UInt32? { get { v2(0x88) } set { setV2(newValue, 0x88) } }
    public var parentResource: ResRef? { get { v2Ref(0x8C) } set { setV2Ref(newValue, 0x8C) } }
    /// The parent spell's or item's header flags.
    public var parentResourceFlags: UInt32? { get { v2(0x94) } set { setV2(newValue, 0x94) } }
    public var projectile: UInt32? { get { v2(0x98) } set { setV2(newValue, 0x98) } }
    /// The inventory slot of the parent item, −1 for none.
    public var parentResourceSlot: UInt32? { get { v2(0x9C) } set { setV2(newValue, 0x9C) } }
    public var casterLevel: UInt32? { get { v2(0xC0) } set { setV2(newValue, 0xC0) } }
    public var secondaryType: UInt32? { get { v2(0xC8) } set { setV2(newValue, 0xC8) } }
    /// The 32-byte variable name at 0xA0 (e.g. for opcode 187, store local variable).
    public var variableName: String? {
        get {
            guard version == .v2 else { return nil }
            return latin1(raw[0xA0 ..< 0xC0].prefix { $0 != 0 })
        }
        set {
            // Up to 32 one-byte characters (Latin-1; others are left out, not mangled), zero-padded;
            // bytes after the first zero are cleared.
            guard version == .v2, let newValue else { return }
            let bytes = newValue.unicodeScalars.filter { $0.value <= 0xFF }.prefix(32).map { UInt8($0.value) }
            for i in 0 ..< 32 { raw[0xA0 + i] = i < bytes.count ? bytes[i] : 0 }
        }
    }

    /// The effect in EFF V2 layout: a V1 feature block's fields at their V2 offsets, with
    /// coordinates and parent slot −1 as the engine writes them (V2 is returned as is).
    /// https://gibberlings3.github.io/iesdp/file_formats/ie_formats/eff_v2.htm
    public func convertedToV2() -> Effect {
        guard version == .v1 else { return self }
        var v2 = Effect(version: .v2)
        v2.opcode = opcode
        v2.target = target
        v2.power = power
        v2.parameter1 = parameter1
        v2.parameter2 = parameter2
        v2.timing = timing
        v2.dispelResistance = dispelResistance
        v2.duration = duration
        v2.probability1 = probability1
        v2.probability2 = probability2
        v2.resource = resource
        v2.diceThrown = diceThrown
        v2.diceSides = diceSides
        v2.savingThrowType = savingThrowType
        v2.saveBonus = saveBonus
        v2.special = special
        for offset in [0x78, 0x7C, 0x80, 0x84, 0x9C] { v2.raw.setU32(0xFFFF_FFFF, at: offset) }
        v2.raw[0xC4] = 1 // "first apply", set on every effect the engine writes
        return v2
    }
}
