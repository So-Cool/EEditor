import Foundation

/// Names and text from a game install: TLK strings and readable IDS symbols. Immutable after
/// loading (the IDS tables used for display are read up front), so it can be shared freely.
public final class GameText: Sendable {
    /// Values worked out once per install (e.g. the colour gradients).
    let gradientCache = OnceCache<RGBAImage?>()
    /// BAMs the in-world view draws, parsed once (some hold hundreds of frames).
    let bamCache = KeyedCache<String, BAM?>()
    /// Animations' INI settings, parsed once per animation ID.
    let paperDollInfoCache = KeyedCache<UInt32, PaperDollInfo?>()
    let worldInfoCache = KeyedCache<UInt32, WorldInfo?>()
    public let game: GameID
    public let resources: ResourceManager
    public let tlk: TLK?
    private let tables: [String: IDS]
    /// What each CRE item-slot word means in this game.
    public let inventoryLayout: InventoryLayout
    /// KITLIST.2DA: kit ID (`KITIDS`) → name strref (`MIXED`).
    private let kits: [UInt32: StrRef]
    /// KITLIST.2DA: kit ID → `UNUSABLE` (the item kit-usability bits that exclude the kit).
    let kitUnusable: [UInt32: UInt32]
    /// ITEM_USE.2DA: items bound to one NPC, by item resref.
    let itemOwners: [String: ItemOwner]
    let pageCache = PVRZPageCache()

    /// IDS tables loaded up front for display names.
    static let displayTables = ["CLASS", "RACE", "ALIGNMEN", "GENDER", "ANIMATE", "GENERAL"]

    public init(install: GameInstall, language: String = "en_US") throws {
        let resources = try ResourceManager(installRoot: install.root, language: language)
        self.game = install.game
        self.resources = resources
        tlk = try resources.tlk()
        var tables: [String: IDS] = [:]
        for name in Self.displayTables {
            if let bytes = try resources.data(name, .ids) { tables[name] = IDS(bytes: bytes) }
        }
        self.tables = tables
        var kits: [UInt32: StrRef] = [:]
        var kitUnusable: [UInt32: UInt32] = [:]
        if let kitlist = try resources.twoDA("KITLIST"), let idColumn = kitlist.columnIndex("KITIDS"),
           let nameColumn = kitlist.columnIndex("MIXED") {
            let unusableColumn = kitlist.columnIndex("UNUSABLE")
            for r in kitlist.rows.indices {
                guard let id = kitlist.int(rowIndex: r, columnIndex: idColumn).map({ UInt32(truncatingIfNeeded: $0) })
                else { continue }
                if let strref = kitlist.int(rowIndex: r, columnIndex: nameColumn), strref >= 0 { kits[id] = StrRef(strref) }
                if let unusableColumn, let value = kitlist.int(rowIndex: r, columnIndex: unusableColumn) {
                    kitUnusable[id] = UInt32(truncatingIfNeeded: value)
                }
            }
        }
        self.kits = kits
        self.kitUnusable = kitUnusable
        itemOwners = (try? resources.twoDA("ITEM_USE")).map(ItemOwner.table) ?? [:]
        if install.game == .pstee, let slots = try resources.twoDA("ITMSLOTS") {
            inventoryLayout = .fromItemSlotsTable(slots)
        } else {
            inventoryLayout = .standard
        }
    }

    /// The kit's name, or nil for none / true class. The CRE stores the kit with its 16-bit
    /// halves swapped relative to KITLIST's `KITIDS` (e.g. `0x40010000` is kit `0x4001`).
    public func kitName(_ creKit: UInt32) -> String? {
        let id = Self.kitID(creKit)
        guard id != 0, id != 0x4000, let strref = kits[id] else { return nil }
        return string(strref)
    }

    static func kitID(_ creKit: UInt32) -> UInt32 { (creKit >> 16) | (creKit << 16) }

    /// The opcode's IESDP name, e.g. "Stat: Proficiency Modifier".
    public func opcodeName(_ opcode: UInt32) -> String {
        Self.opcodeName(opcode, game: game)
    }

    public static func opcodeName(_ opcode: UInt32, game: GameID?) -> String {
        (game == .pstee ? OpcodeNames.pstee : OpcodeNames.bgee)[opcode] ?? String(localized: "Opcode \(String(opcode))", bundle: .module)
    }

    /// Every opcode the IESDP lists for the game, in number order.
    public static func opcodes(game: GameID?) -> [(opcode: UInt32, name: String)] {
        (game == .pstee ? OpcodeNames.pstee : OpcodeNames.bgee).sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }

    /// The opcode's IESDP page (parameters differ by opcode).
    public static func opcodeURL(_ opcode: UInt32, game: GameID?) -> URL? {
        let page = switch game {
        case .pstee: "pstee"
        case .iwdee: "iwdee"
        default: "bgee"
        }
        return URL(string: "https://gibberlings3.github.io/iesdp/opcodes/\(page).htm#op\(opcode)")
    }

    /// The string for a strref, or nil if it's unset, out of range or empty. A save's
    /// overrides (its TOH) take precedence over the game's TLK.
    public func string(_ strref: StrRef, overrides: TOH? = nil) -> String? {
        guard let s = validStrRef(strref) else { return nil }
        if let text = overrides?.string(s), !text.isEmpty { return text }
        guard let text = try? tlk?.string(s), !text.isEmpty else { return nil }
        return text
    }

    /// The entries of a loaded IDS table (`ANIMATE` etc.), in file order.
    public func idsEntries(_ table: String) -> [IDS.Entry] { tables[table.uppercased()]?.entries ?? [] }

    /// The raw IDS symbol, e.g. `FIGHTER_MAGE`.
    public func symbol(_ table: String, _ value: Int) -> String? {
        tables[table.uppercased()]?.symbol(for: value)
    }

    /// "Fighter/Mage/Thief" from `FIGHTER_MAGE_THIEF`.
    public func className(_ id: Int) -> String? {
        symbol("CLASS", id).map { Self.readable($0, separator: "/") }
    }

    public func raceName(_ id: Int) -> String? { symbol("RACE", id).map { Self.readable($0) } }
    public func alignmentName(_ id: Int) -> String? { symbol("ALIGNMEN", id).map { Self.readable($0) } }
    public func genderName(_ id: Int) -> String? { symbol("GENDER", id).map { Self.readable($0) } }

    /// The nine alignments (ALIGNMEN.IDS without its MASK_ entries), as (value, name).
    public var alignments: [(value: Int, name: String)] {
        (tables["ALIGNMEN"]?.entries ?? [])
            .filter { (1 ... 3).contains($0.value >> 4) && (1 ... 3).contains($0.value & 0xF) }
            .map { ($0.value, Self.readable($0.symbol)) }
    }

    /// The body animation matching `gender` (GENDER.IDS: 1 male, 2 female) for a character using
    /// `current`: player-character animations come in ANIMATE.IDS twins such as
    /// `FIGHTER_MALE_HUMAN` / `FIGHTER_FEMALE_HUMAN`. Nil when there's no twin (other creatures,
    /// PST:EE) or for other genders.
    public func animationID(_ current: Int, forGender gender: Int) -> Int? {
        guard let table = tables["ANIMATE"], let symbol = table.symbol(for: current) else { return nil }
        let (from, to) = gender == 2 ? ("_MALE_", "_FEMALE_") : gender == 1 ? ("_FEMALE_", "_MALE_") : ("", "")
        guard !from.isEmpty else { return nil }
        if symbol.contains(to) { return current } // already that gender
        guard symbol.contains(from) else { return nil }
        return table.value(for: symbol.replacingOccurrences(of: from, with: to))
    }

    /// The sex an animation shows (GENDER.IDS: 1 male, 2 female), from its `ANIMATE.IDS` name
    /// (`THIEF_FEMALE_HALFLING`); nil when the name doesn't say.
    public func animationGender(_ id: Int) -> Int? {
        guard let symbol = tables["ANIMATE"]?.symbol(for: id) else { return nil }
        if symbol.contains("_FEMALE") { return 2 }
        if symbol.contains("_MALE") { return 1 }
        return nil
    }

    /// `LAWFUL_GOOD` → "Lawful Good"; with `separator: "/"`, `FIGHTER_MAGE` → "Fighter/Mage".
    public static func readable(_ symbol: String, separator: String = " ") -> String {
        symbol.split(separator: "_").map { $0.lowercased().capitalized }.joined(separator: separator)
    }
}

extension GameText {
    /// A character's biography: its string (the save's own first), or, for one of the save's own
    /// strrefs (0xF00000 and up) that the save doesn't hold, the default biography the game shows
    /// then (`ENGINEST.2DA` `STRREF_GUI_MIXED_DEFAULTCHARACTERBIOGRAPHY`; BG2:EE "Your history is
    /// nearly as unknown as your future …", checked in game).
    public func biography(_ strref: StrRef, overrides: TOH?) -> String? {
        if let text = string(strref, overrides: overrides) ?? overrides?.string(strref) { return text }
        guard strref >= 0xF0_0000, strref < 0xFF00_0000,
              let value = (try? resources.twoDA("ENGINEST"))??.int(row: "STRREF_GUI_MIXED_DEFAULTCHARACTERBIOGRAPHY", column: "StrRef"),
              value >= 0 else { return nil }
        return string(StrRef(value))
    }
}

/// A value computed on first use and kept; thread-safe.
final class OnceCache<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value?
    private var isSet = false

    func value(_ make: () -> Value) -> Value {
        lock.lock()
        defer { lock.unlock() }
        if isSet, let stored { return stored }
        let made = make()
        stored = made
        isSet = true
        return made
    }
}


/// Values computed on first use per key and kept; thread-safe.
final class KeyedCache<Key: Hashable & Sendable, Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Key: Value] = [:]

    func value(_ key: Key, _ make: () -> Value) -> Value {
        lock.lock()
        defer { lock.unlock() }
        if let value = stored[key] { return value }
        let made = make()
        stored[key] = made
        return made
    }
}
