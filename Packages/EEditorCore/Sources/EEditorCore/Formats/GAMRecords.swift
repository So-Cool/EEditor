import Foundation

// Fixed-size records of GAM V2.0/V2.1.
// https://gibberlings3.github.io/iesdp/file_formats/ie_formats/gam_v2.0.htm

/// Reads a fixed-length, NUL-padded text field as Latin-1/UTF-8 up to the first NUL.
func fixedText(_ raw: ArraySlice<UInt8>) -> String {
    let bytes = Array(raw.prefix { $0 != 0 })
    return String(bytes: bytes, encoding: .utf8) ?? String(decoding: bytes.map { UInt16($0) }, as: UTF16.self)
}

/// The 0xB4-byte GAM header, kept raw. Section offsets and counts are read-only here:
/// `GAM.serialize()` owns them.
/// https://gibberlings3.github.io/iesdp/file_formats/ie_formats/gam_v2.0.htm#GAMEV2_0_Header
public struct GAMHeader: Equatable, Sendable {
    public static let size = 0xB4
    public private(set) var raw: [UInt8]

    init(raw: [UInt8]) throws {
        guard raw.count == Self.size else {
            throw FormatError.truncated(format: GAM.format, offset: 0, needed: Self.size, available: raw.count)
        }
        self.raw = raw
    }

    public var version: String { fixedText(raw[4 ..< 8]) }

    /// 300 units = 1 hour.
    public var gameTime: UInt32 { get { raw.u32(at: 0x08) } set { raw.setU32(newValue, at: 0x08) } }
    public var selectedFormation: UInt16 { get { raw.u16(at: 0x0C) } set { raw.setU16(newValue, at: 0x0C) } }
    public var gold: UInt32 { get { raw.u32(at: 0x18) } set { raw.setU32(newValue, at: 0x18) } }
    public var mainArea: ResRef { get { raw.resRef(at: 0x40) } set { raw.setResRef(newValue, at: 0x40) } }
    /// Reputation × 10 (a dword, see docs/format-notes.md).
    public var partyReputation: UInt32 { get { raw.u32(at: 0x54) } set { raw.setU32(newValue, at: 0x54) } }
    public var currentArea: ResRef { get { raw.resRef(at: 0x58) } set { raw.setResRef(newValue, at: 0x58) } }
    public var guiFlags: UInt32 { get { raw.u32(at: 0x60) } set { raw.setU32(newValue, at: 0x60) } }
    public var loadingProgress: UInt32 { get { raw.u32(at: 0x64) } set { raw.setU32(newValue, at: 0x64) } }
    public var realTimeSeconds: UInt32 { get { raw.u32(at: 0x74) } set { raw.setU32(newValue, at: 0x74) } }
    /// EE: zoom percent (0 or 100 = default).
    public var zoom: UInt32 { get { raw.u32(at: 0x80) } set { raw.setU32(newValue, at: 0x80) } }
    /// EE: current worldmap.
    public var worldmap: ResRef { get { raw.resRef(at: 0x8C) } set { raw.setResRef(newValue, at: 0x8C) } }
    /// EE: campaign, e.g. "SOD" or "PST"; empty for the base campaign.
    public var campaign: String { fixedText(raw[0x94 ..< 0x9C]) }

    // MARK: Section table (read-only)

    public var partyOffset: UInt32 { raw.u32(at: 0x20) }
    public var partyCount: UInt32 { raw.u32(at: 0x24) }
    public var partyInventoryOffset: UInt32 { raw.u32(at: 0x28) }
    public var partyInventoryCount: UInt32 { raw.u32(at: 0x2C) }
    public var nonPartyOffset: UInt32 { raw.u32(at: 0x30) }
    public var nonPartyCount: UInt32 { raw.u32(at: 0x34) }
    public var globalsOffset: UInt32 { raw.u32(at: 0x38) }
    public var globalsCount: UInt32 { raw.u32(at: 0x3C) }
    /// `0xFFFFFFFF` in every EE save seen so far.
    public var familiarExtraOffset: UInt32 { raw.u32(at: 0x48) }
    public var journalCount: UInt32 { raw.u32(at: 0x4C) }
    public var journalOffset: UInt32 { raw.u32(at: 0x50) }
    public var familiarInfoOffset: UInt32 { raw.u32(at: 0x68) }
    public var storedLocationsOffset: UInt32 { raw.u32(at: 0x6C) }
    public var storedLocationsCount: UInt32 { raw.u32(at: 0x70) }
    public var pocketPlaneOffset: UInt32 { raw.u32(at: 0x78) }
    public var pocketPlaneCount: UInt32 { raw.u32(at: 0x7C) }

    mutating func setSectionField(_ v: UInt32, at offset: Int) { raw.setU32(v, at: offset) }
}

/// A party or non-party NPC record (0x160 bytes, kept raw). The CRE offset and size are owned
/// by `GAM.serialize()`.
/// https://gibberlings3.github.io/iesdp/file_formats/ie_formats/gam_v2.0.htm#GAMEV2_0_NPC
public struct GAMNPC: Equatable, Sendable {
    public static let size = 0x160
    public private(set) var raw: [UInt8]

    init(raw: [UInt8]) throws {
        guard raw.count == Self.size else {
            throw FormatError.truncated(format: GAM.format, offset: 0, needed: Self.size, available: raw.count)
        }
        self.raw = raw
    }

    /// 0 = not selected, 1 = selected, 0x8000 = dead.
    public var selection: UInt16 { get { raw.u16(at: 0x00) } set { raw.setU16(newValue, at: 0x00) } }
    /// 0–5 = party slot, 0xFFFF = not in party.
    public var partyOrder: UInt16 { get { raw.u16(at: 0x02) } set { raw.setU16(newValue, at: 0x02) } }
    public var creOffset: UInt32 { raw.u32(at: 0x04) }
    public var creSize: UInt32 { raw.u32(at: 0x08) }
    /// The CRE resref, with its first letter replaced by `*` for party members.
    public var creResRef: ResRef { raw.resRef(at: 0x0C) }
    public var orientation: UInt32 { get { raw.u32(at: 0x14) } set { raw.setU32(newValue, at: 0x14) } }
    public var area: ResRef { get { raw.resRef(at: 0x18) } set { raw.setResRef(newValue, at: 0x18) } }
    public var x: UInt16 { get { raw.u16(at: 0x20) } set { raw.setU16(newValue, at: 0x20) } }
    public var y: UInt16 { get { raw.u16(at: 0x22) } set { raw.setU16(newValue, at: 0x22) } }
    public var happiness: UInt16 { get { raw.u16(at: 0x2A) } set { raw.setU16(newValue, at: 0x2A) } }
    /// The protagonist's name lives here, not in the CRE. Joinable NPCs leave it empty and take
    /// their name from the text table through the CRE.
    public var name: String { fixedText(raw[0xC0 ..< 0xE0]) }

    /// The longest name the 32-byte field holds, in UTF-8 bytes.
    public static let maxNameBytes = 32

    /// Writes the name field: UTF-8, 1–32 bytes, zero-filled after the name as the game writes it.
    public mutating func setName(_ name: String) throws {
        let bytes = Array(name.utf8)
        guard !bytes.isEmpty, !bytes.contains(0) else { throw CharacterEditError.nameEmpty }
        guard bytes.count <= Self.maxNameBytes else { throw CharacterEditError.nameTooLong }
        raw.replaceSubrange(0xC0 ..< 0xE0, with: bytes + Array(repeating: 0, count: Self.maxNameBytes - bytes.count))
    }
    public var talkCount: UInt32 { get { raw.u32(at: 0xE0) } set { raw.setU32(newValue, at: 0xE0) } }
    /// The 116-byte character stats block (kills, favourite spells/weapons, …) at 0xE4.
    public var stats: ArraySlice<UInt8> { raw[0xE4 ..< 0x158] }
    /// The voice set (IESDP "Voice Set"): a sound-file stem such as `MALE1`, upper case and
    /// NUL-padded; empty when none was chosen (joinable NPCs). See `VoiceSet`.
    public var voiceSet: String {
        get { fixedText(raw[0x158 ..< 0x160]) }
        set {
            let bytes = Array(newValue.uppercased().utf8.prefix(8))
            raw.replaceSubrange(0x158 ..< 0x160, with: bytes + Array(repeating: 0, count: 8 - bytes.count))
        }
    }

    mutating func setCRE(offset: UInt32, size: UInt32) {
        raw.setU32(offset, at: 0x04)
        raw.setU32(size, at: 0x08)
    }
}

/// A GLOBAL-namespace variable (0x54 bytes, kept raw; the engine only uses the int value).
/// https://gibberlings3.github.io/iesdp/file_formats/ie_formats/gam_v2.0.htm#GAMEV2_0_Variable
public struct GameVariable: Equatable, Sendable {
    public static let size = 0x54
    public private(set) var raw: [UInt8]

    init(raw: [UInt8]) throws {
        guard raw.count == Self.size else {
            throw FormatError.truncated(format: GAM.format, offset: 0, needed: Self.size, available: raw.count)
        }
        self.raw = raw
    }

    /// A new variable: every byte zero but the name and the integer value, as in every save seen.
    /// The name is upper-cased, ASCII only (as the engine's variables are), and cut to 32 bytes.
    public init(name: String, value: Int32) {
        var raw = [UInt8](repeating: 0, count: Self.size)
        let bytes = name.uppercased().unicodeScalars.filter(\.isASCII).prefix(32).map { UInt8($0.value) }
        raw.replaceSubrange(0 ..< bytes.count, with: bytes)
        self.raw = raw
        intValue = value
    }

    public var name: String { fixedText(raw[0x00 ..< 0x20]) }
    public var type: UInt16 { raw.u16(at: 0x20) }
    public var intValue: Int32 {
        get { Int32(bitPattern: raw.u32(at: 0x28)) }
        set { raw.setU32(UInt32(bitPattern: newValue), at: 0x28) }
    }
}

/// https://gibberlings3.github.io/iesdp/file_formats/ie_formats/gam_v2.0.htm#GAMEV2_0_Journal
public struct JournalEntry: Equatable, Sendable {
    static let size = 0x0C
    public var text: StrRef
    /// Ticks: game time × 15 (every fixture's entries; the IESDP says seconds).
    public var time: UInt32
    public var chapter: UInt8
    public var readBy: UInt8
    /// Bit 0 quest, bit 1 completed quest, bit 2 journal info; none = user note.
    public var section: UInt8
    /// 0x1F = external TOT/TOH, 0xFF = internal TLK.
    public var location: UInt8

    public init(text: StrRef, time: UInt32, chapter: UInt8, readBy: UInt8, section: UInt8, location: UInt8) {
        self.text = text
        self.time = time
        self.chapter = chapter
        self.readBy = readBy
        self.section = section
        self.location = location
    }

    init(_ r: inout ByteReader) throws {
        self.init(text: try r.u32(), time: try r.u32(), chapter: try r.u8(), readBy: try r.u8(),
                  section: try r.u8(), location: try r.u8())
    }

    func write(to w: inout ByteWriter) {
        w.u32(text); w.u32(time); w.u8(chapter); w.u8(readBy); w.u8(section); w.u8(location)
    }
}

/// A stored-location or pocket-plane entry.
/// https://gibberlings3.github.io/iesdp/file_formats/ie_formats/gam_v2.0.htm#GAMEV2_0_StoredLocs
public struct StoredLocation: Equatable, Sendable {
    static let size = 0x0C
    public var area: ResRef
    public var x: UInt16
    public var y: UInt16

    public init(area: ResRef, x: UInt16, y: UInt16) {
        self.area = area
        self.x = x
        self.y = y
    }

    init(_ r: inout ByteReader) throws {
        self.init(area: try r.resRef(), x: try r.u16(), y: try r.u16())
    }

    func write(to w: inout ByteWriter) {
        w.resRef(area); w.u16(x); w.u16(y)
    }
}

/// Familiar info: 9 familiar resrefs (by caster alignment), the offset of the familiar
/// resource table, and 81 counts (9 alignments × 9 levels): 0x190 bytes in every EE save.
/// (The IESDP table runs to 0x24C; see docs/format-notes.md.) The offset at +0x48 is owned by
/// `GAM.serialize()`.
public struct FamiliarInfo: Equatable, Sendable {
    public static let size = 0x190
    public private(set) var raw: [UInt8]

    init(raw: [UInt8]) throws {
        guard raw.count == Self.size else {
            throw FormatError.truncated(format: GAM.format, offset: 0, needed: Self.size, available: raw.count)
        }
        self.raw = raw
    }

    /// LG, LN, LE, NG, N, NE, CG, CN, CE (index 0–8).
    public func familiar(_ alignment: Int) -> ResRef { raw.resRef(at: 8 * alignment) }
    public var resourcesOffset: UInt32 { raw.u32(at: 0x48) }
    /// Count for alignment index 0–8 at familiar level 1–9.
    public func count(alignment: Int, level: Int) -> UInt32 { raw.u32(at: 0x4C + 4 * (alignment * 9 + level - 1)) }
    /// Sum of all 81 counts: the length of the familiar resource table.
    public var totalCount: Int { (0 ..< 81).reduce(0) { $0 + Int(raw.u32(at: 0x4C + 4 * $1)) } }

    mutating func setResourcesOffset(_ v: UInt32) { raw.setU32(v, at: 0x48) }
}
