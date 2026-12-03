/// Who can't use an item, from its usability flags (a set bit means unusable), not from its
/// description text. ITM 0x1E: https://gibberlings3.github.io/iesdp/file_formats/ie_formats/itm_v1.htm#Header_Usability
/// (PST:EE: https://gibberlings3.github.io/iesdp/file_formats/ie_formats/itm_v1.1.htm#Header_Usability);
/// kit bytes 0x29/0x2B/0x2D/0x2F, matched against `KITLIST.2DA`'s `UNUSABLE` column.
public struct ItemRestrictions: Sendable, Equatable {
    /// One kind of restriction: what the flags exclude, out of everything the game has.
    public struct Group: Sendable, Equatable {
        public var excluded: [String] = []
        public var all: [String] = []
        public var allowed: [String] { all.filter { !excluded.contains($0) } }
        /// Shorter to say who can use it than who can't.
        public var isShorterAsAllowed: Bool { allowed.count < excluded.count }
    }

    public var classes = Group()
    /// Kits whose class could otherwise use the item.
    public var kits = Group()
    public var races = Group()
    /// The nine alignments; "evil" excludes all three evil ones.
    public var alignments = Group()
    /// PST:EE: factions and named companions.
    public var factions = Group()
    public var characters = Group()
    /// Opcode-319 and ITEM_USE.2DA rules naming one character or group, e.g. "Only Keldorn".
    public var special: [String] = []
    /// Minimum level and abilities, e.g. "Strength 18/50".
    public var requirements: [String] = []

    public var isEmpty: Bool {
        [classes, kits, races, alignments, factions, characters].allSatisfy { $0.excluded.isEmpty }
            && special.isEmpty && requirements.isEmpty
    }
}

extension GameText {
    /// Nil if the item isn't in the game.
    public func itemRestrictions(_ resref: String) -> ItemRestrictions? {
        guard let info = itemInfo(resref) else { return nil }
        let rules = info.use
        let flags = rules.flags
        func group(_ labels: [(bit: UInt32, name: String)]) -> ItemRestrictions.Group {
            .init(excluded: labels.filter { flags & (1 << $0.bit) != 0 }.map(\.name), all: labels.map(\.name))
        }
        var result = ItemRestrictions()
        result.alignments = Self.alignments(flags)
        if game == .pstee {
            result.classes = group(Self.pstLabels.filter { $0.kind == .classes }.map { ($0.bit, $0.name) })
            result.factions = group(Self.pstLabels.filter { $0.kind == .faction }.map { ($0.bit, $0.name) })
            result.characters = group(Self.pstLabels.filter { $0.kind == .character }.map { ($0.bit, $0.name) })
            return result
        }
        // Sorcerer, monk and shaman only where the game has them.
        result.classes = group(Self.classBits.flatMap { entry in
            entry.names.filter { name in Self.optionalClasses[name].map { symbol("CLASS", $0) != nil } ?? true }
                .map { (entry.bit, $0) }
        })
        result.races = group(Self.raceBits)
        result.kits = kits(rules.kitMask, classFlags: flags)
        for effect in rules.effects {
            let name = useEffectSubject(effect)
            if effect.idsFile == 5, result.classes.all.contains(name) {
                // Class rules join the class list: "not Druid", or only one class.
                let excluded = effect.isOnly ? result.classes.all.filter { $0 != name } : [name]
                for n in excluded where !result.classes.excluded.contains(n) { result.classes.excluded.append(n) }
            } else {
                result.special.append(effect.isOnly ? String(localized: "Only \(name)", bundle: .module)
                    : String(localized: "Not \(name)", bundle: .module))
            }
        }
        if let owner = itemOwners[info.resref], owner.isExclusive {
            let owner = string(owner.name) ?? Self.readable(owner.scriptName)
            let line = String(localized: "Only \(owner)", bundle: .module)
            if !result.special.contains(line) { result.special.append(line) }
        }
        result.requirements = rules.requirements.descriptions
        return result
    }

    /// What an opcode-319 rule names: a class, race or general group, or a character.
    func useEffectSubject(_ effect: ItemUseEffect) -> String {
        let table = [3: "GENERAL", 4: "RACE", 5: "CLASS", 6: "SPECIFIC", 7: "GENDER", 8: "ALIGNMEN"][Int(effect.idsFile)]
        switch effect.idsFile {
        case 5: return className(Int(effect.value)) ?? String(localized: "class \(String(effect.value))", bundle: .module)
        case 10:
            return effect.value >= 0 ? string(StrRef(effect.value)) ?? String(localized: "character \(String(effect.value))", bundle: .module)
                : String(localized: "player-made characters", bundle: .module)
        case 11: return effect.resource.isEmpty ? String(localized: "player-made characters", bundle: .module) : Self.readable(effect.resource)
        default:
            if let table, let symbol = symbol(table, Int(effect.value)) { return Self.readable(symbol) }
            // The IDS file's name, e.g. "race 9".
            if let table { return "\(table.lowercased()) \(effect.value)" }
            return String(localized: "group \(String(effect.value))", bundle: .module)
        }
    }

    /// Kits (`KITLIST.2DA`, whose `UNUSABLE` value holds kit byte 0x29 in its top byte down to
    /// 0x2F in its lowest) the item excludes, leaving out kits whose class can't use it anyway.
    private func kits(_ mask: UInt32, classFlags: UInt32) -> ItemRestrictions.Group {
        guard let kitlist = try? resources.twoDA("KITLIST"),
              let unusable = kitlist.columnIndex("UNUSABLE"), let classColumn = kitlist.columnIndex("CLASS"),
              let nameColumn = kitlist.columnIndex("MIXED")
        else { return .init() }
        var result = ItemRestrictions.Group()
        for row in kitlist.rows.indices {
            guard let value = kitlist.int(rowIndex: row, columnIndex: unusable), value != 0xFFFF_FFFF,
                  let strref = kitlist.int(rowIndex: row, columnIndex: nameColumn), strref >= 0,
                  let name = string(StrRef(strref)), !result.all.contains(name)
            else { continue }
            result.all.append(name)
            let classCantUse = kitlist.int(rowIndex: row, columnIndex: classColumn).flatMap { Self.classBit[$0] }
                .map { classFlags & (1 << $0) != 0 } ?? false
            if UInt32(truncatingIfNeeded: value) & mask != 0, !classCantUse { result.excluded.append(name) }
        }
        return result
    }

    /// Bits 0–5: chaotic, evil, good, neutral (good–evil), lawful, neutral (law–chaos).
    static func alignments(_ flags: UInt32) -> ItemRestrictions.Group {
        // ALIGNMEN.IDS nibbles (lawful, neutral, chaotic; good, neutral, evil) and their bits.
        let order: [(value: Int, bit: UInt32)] = [(1, 4), (2, 5), (3, 0)]
        let moral: [(value: Int, bit: UInt32)] = [(1, 2), (2, 3), (3, 1)]
        var result = ItemRestrictions.Group()
        for o in order {
            for m in moral {
                guard let name = alignmentLabel(o.value << 4 | m.value) else { continue }
                result.all.append(name)
                if flags & (1 << o.bit) != 0 || flags & (1 << m.bit) != 0 { result.excluded.append(name) }
            }
        }
        return result
    }

    static let classBits: [(bit: UInt32, names: [String])] = [
        (11, ["Fighter"]), (21, ["Ranger"]), (20, ["Paladin"]), (7, ["Cleric"]), (30, ["Druid", "Shaman"]),
        (18, ["Mage", "Sorcerer"]), (22, ["Thief"]), (6, ["Bard"]), (29, ["Monk"]),
        (8, ["Cleric/Mage"]), (9, ["Cleric/Thief"]), (10, ["Cleric/Ranger"]), (12, ["Fighter/Druid"]),
        (13, ["Fighter/Mage"]), (14, ["Fighter/Cleric"]), (15, ["Fighter/Mage/Cleric"]),
        (16, ["Fighter/Mage/Thief"]), (17, ["Fighter/Thief"]), (19, ["Mage/Thief"]),
    ]
    static let optionalClasses = ["Sorcerer": 19, "Monk": 20, "Shaman": 21]
    /// CLASS.IDS value → its usability bit, for kits' base classes.
    static let classBit: [Int: UInt32] = [1: 18, 2: 11, 3: 7, 4: 22, 5: 6, 6: 20, 11: 30, 12: 21, 19: 18, 20: 29, 21: 30]
    static let raceBits: [(bit: UInt32, name: String)] = [
        (27, String(localized: "Human", bundle: .module)), (23, String(localized: "Elf", bundle: .module)),
        (25, String(localized: "Half-Elf", bundle: .module)), (24, String(localized: "Dwarf", bundle: .module)),
        (26, String(localized: "Halfling", bundle: .module)), (28, String(localized: "Gnome", bundle: .module)),
        (31, String(localized: "Half-Orc", bundle: .module)),
    ]

    enum PSTKind { case classes, faction, character }
    static let pstLabels: [(bit: UInt32, kind: PSTKind, name: String)] = [
        (11, .classes, String(localized: "Fighter", bundle: .module)), (18, .classes, String(localized: "Mage", bundle: .module)),
        (22, .classes, String(localized: "Thief", bundle: .module)), (7, .classes, String(localized: "Priest", bundle: .module)),
        (13, .classes, String(localized: "Fighter/Mage", bundle: .module)),
        (17, .classes, String(localized: "Fighter/Thief", bundle: .module)),
        (19, .classes, String(localized: "Mage/Thief", bundle: .module)),
        (8, .faction, String(localized: "Godsmen", bundle: .module)),
        (9, .faction, String(localized: "Anarchists", bundle: .module)),
        (10, .faction, String(localized: "Chaosmen", bundle: .module)),
        (14, .faction, String(localized: "Dustmen", bundle: .module)),
        (15, .faction, String(localized: "Mercykillers", bundle: .module)),
        (16, .faction, String(localized: "Indeps", bundle: .module)),
        (6, .faction, String(localized: "Sensates", bundle: .module)),
        (12, .faction, String(localized: "No faction", bundle: .module)),
        (30, .character, String(localized: "Nameless One", bundle: .module)),
        (25, .character, String(localized: "Morte", bundle: .module)),
        (20, .character, String(localized: "Dak'kon", bundle: .module)),
        (24, .character, String(localized: "Ignus", bundle: .module)),
        (26, .character, String(localized: "Nordom", bundle: .module)),
        (28, .character, String(localized: "Annah", bundle: .module)),
        (21, .character, String(localized: "Fall-From-Grace", bundle: .module)),
        (23, .character, String(localized: "Vhailor", bundle: .module)),
    ]
}
