/// Who may use an item, as stored in the ITM: usability flags (0x1E), kit bytes (0x29, 0x2B,
/// 0x2D, 0x2F), requirements (0x24–0x32) and opcode-319 rules among its equipping effects.
/// https://gibberlings3.github.io/iesdp/file_formats/ie_formats/itm_v1.htm and
/// https://gibberlings3.github.io/iesdp/opcodes/bgee.htm#op319
public struct ItemUseRules: Sendable, Hashable {
    /// Set bits exclude a class, race or alignment.
    public var flags: UInt32 = 0
    /// Kit byte 0x29 in the top byte down to 0x2F in the lowest, as `KITLIST.2DA`'s `UNUSABLE`.
    public var kitMask: UInt32 = 0
    public var requirements = ItemRequirements()
    public var effects: [ItemUseEffect] = []

    public init() {}

    init(itm: ITM) {
        flags = itm.usability
        let kit = itm.kitUsability
        kitMask = UInt32(kit[0]) << 24 | UInt32(kit[1]) << 16 | UInt32(kit[2]) << 8 | UInt32(kit[3])
        requirements = ItemRequirements(
            level: Int(itm.minLevel), strength: Int(itm.minStrength), strengthBonus: Int(itm.minStrengthBonus),
            intelligence: Int(itm.minIntelligence), dexterity: Int(itm.minDexterity), wisdom: Int(itm.minWisdom),
            constitution: Int(itm.minConstitution), charisma: Int(itm.minCharisma))
        effects = itm.equippingEffects.filter { $0.opcode == 319 }.map {
            ItemUseEffect(idsFile: $0.parameter2, value: Int32(bitPattern: $0.parameter1),
                          resource: $0.resource.name.uppercased(), isOnly: $0.power == 1)
        }
    }
}

/// Minimum level and abilities. Level counts as the average of the active classes' levels,
/// rounded up; a Strength of 19 or more has no Strength bonus, so it fails a bonus requirement.
public struct ItemRequirements: Sendable, Hashable {
    public var level = 0, strength = 0, strengthBonus = 0
    public var intelligence = 0, dexterity = 0, wisdom = 0, constitution = 0, charisma = 0

    /// "Strength 18/50", "Dexterity 12", … "Level 10".
    public var descriptions: [String] {
        var lines: [String] = []
        if strength > 0 || strengthBonus > 0 {
            lines.append(String(localized: "Strength \(Self.strength(strength, strengthBonus))", bundle: .module))
        }
        for (value, line) in [(dexterity, String(localized: "Dexterity \(dexterity)", bundle: .module)),
                              (constitution, String(localized: "Constitution \(constitution)", bundle: .module)),
                              (intelligence, String(localized: "Intelligence \(intelligence)", bundle: .module)),
                              (wisdom, String(localized: "Wisdom \(wisdom)", bundle: .module)),
                              (charisma, String(localized: "Charisma \(charisma)", bundle: .module)),
                              (level, String(localized: "Level \(level)", bundle: .module))] where value > 0 {
            lines.append(line)
        }
        return lines
    }

    static func strength(_ value: Int, _ bonus: Int) -> String {
        guard value == 18, bonus > 0 else { return "\(value)" }
        return bonus >= 100 ? "18/00" : "18/" + (bonus < 10 ? "0\(bonus)" : "\(bonus)")
    }
}

/// Opcode 319: with power 1 only creatures matching the IDS entry may use the item, with power 0
/// they may not. Files: 3 GENERAL, 4 RACE, 5 CLASS, 6 SPECIFIC, 7 GENDER, 8 ALIGN, 10 actor name
/// (strref), 11 script name (resource; empty means player-made characters).
public struct ItemUseEffect: Sendable, Hashable {
    public var idsFile: UInt32
    public var value: Int32
    public var resource: String
    public var isOnly: Bool
}

/// An ITEM_USE.2DA row: the item belongs to one NPC (by script name). Flag bit 1 refuses it to
/// anyone else; the other bits are about removing it.
/// https://gibberlings3.github.io/iesdp/files/2da/2da_bgee/item_use.htm
struct ItemOwner: Sendable {
    let scriptName: String
    let name: StrRef
    let flags: Int

    var isExclusive: Bool { flags & 0x2 != 0 }

    static func table(_ table: TwoDA) -> [String: ItemOwner] {
        guard let user = table.columnIndex("USER"), let flag = table.columnIndex("FLAG") else { return [:] }
        let name = table.columnIndex("USERNAME")
        var owners: [String: ItemOwner] = [:]
        for row in table.rows.indices {
            guard let script = table.value(rowIndex: row, columnIndex: user) else { continue }
            owners[table.rows[row].label.uppercased()] = ItemOwner(
                scriptName: script.uppercased(),
                name: name.flatMap { table.int(rowIndex: row, columnIndex: $0) }.map { StrRef(truncatingIfNeeded: $0) } ?? 0xFFFF_FFFF,
                flags: table.int(rowIndex: row, columnIndex: flag) ?? 0)
        }
        return owners
    }
}

/// What the usability check needs to know about a character.
public struct ItemUser: Sendable, Equatable {
    public struct Abilities: Sendable, Equatable {
        public var strength = 0, strengthBonus = 0, intelligence = 0, dexterity = 0, wisdom = 0, constitution = 0, charisma = 0
    }

    public var name: String
    public var classID: Int
    /// The usability bit checked: the class's own, a multiclass's combined one, or for a
    /// dual-class character whose old class is still inactive, the new class's.
    public var classBit: UInt32?
    public var className: String
    /// KITLIST kit ID (0 or 0x4000 for none).
    public var kitID: UInt32
    public var kitName: String?
    public var race: Int, alignment: Int, gender: Int, general: Int, specific: Int
    public var scriptName: String
    /// Average of the active classes' levels, rounded up.
    public var level: Int
    /// Base abilities plus what worn items add or set.
    public var abilities = Abilities()
    /// Abilities changed by worn items, for the explanation.
    public var raisedByItems: Set<String> = []
    /// Opcode 302 on the creature or its worn items.
    public var hasUseAnyItem = false

    /// Player-made characters have no script name (saved as "None").
    var isPlayerMade: Bool { scriptName.isEmpty || scriptName == "NONE" }
}

/// The verdict for one item and character.
public struct ItemUsability: Sendable, Equatable {
    /// Why the character can't use it, e.g. "Class: Fighter/Druid", "Strength 15 (needs 18)".
    public var blockers: [String] = []
    /// Restrictions Use Any Item lifts for this character.
    public var lifted: [String] = []
    public var canUse: Bool { blockers.isEmpty }
}

extension GameText {
    static let singleClassBits: [String: UInt32] = [
        "MAGE": 18, "FIGHTER": 11, "CLERIC": 7, "THIEF": 22, "BARD": 6, "PALADIN": 20, "DRUID": 30, "RANGER": 21,
        "SORCERER": 18, "MONK": 29, "SHAMAN": 30,
    ]
    static let multiClassBits: [String: UInt32] = [
        "CLERIC_MAGE": 8, "CLERIC_THIEF": 9, "CLERIC_RANGER": 10, "FIGHTER_DRUID": 12, "FIGHTER_MAGE": 13,
        "FIGHTER_CLERIC": 14, "FIGHTER_MAGE_CLERIC": 15, "FIGHTER_MAGE_THIEF": 16, "FIGHTER_THIEF": 17, "MAGE_THIEF": 19,
    ]
    static let raceBit: [Int: UInt32] = [1: 27, 2: 23, 3: 25, 4: 24, 5: 26, 6: 28, 7: 31]

    /// The character as the usability check sees it. Nil for PST:EE, whose flags name factions
    /// (kept in game variables) and companions, and whose requirement fields are unused.
    public func itemUser(_ cre: CRE, name: String) -> ItemUser? {
        guard game != .pstee else { return nil }
        let header = cre.header
        let symbol = symbol("CLASS", Int(header.classID))?.uppercased() ?? ""
        let parts = symbol.split(separator: "_").map(String.init)
        let levels = header.levels.map(Int.init)
        var classBit = Self.multiClassBits[symbol] ?? Self.singleClassBits[symbol]
        var className = className(Int(header.classID)) ?? String(localized: "Class \(header.classID)", bundle: .module)
        var activeLevels = Array(levels.prefix(max(parts.count, 1)))
        if case let .dualClass(newClass, _, oldLevel) = ExperienceShare(header: header, classSymbol: symbol),
           let index = parts.firstIndex(of: newClass.uppercased()), levels.indices.contains(index), levels[index] <= oldLevel {
            // The old class stays inactive until the new one passes it.
            classBit = Self.singleClassBits[parts[index]]
            className = newClass
            activeLevels = [levels[index]]
        }
        let kitID = Self.kitID(header.kit)
        var user = ItemUser(
            name: name, classID: Int(header.classID), classBit: classBit, className: className,
            kitID: kitID, kitName: kitName(header.kit), race: Int(header.race), alignment: Int(header.alignment),
            gender: Int(header.gender), general: Int(header.general), specific: Int(header.specific),
            scriptName: header.deathVariable.uppercased(),
            level: activeLevels.isEmpty ? 0 : (activeLevels.reduce(0, +) + activeLevels.count - 1) / activeLevels.count)
        var a = ItemUser.Abilities(
            strength: Int(header.strength), strengthBonus: Int(header.strengthBonus), intelligence: Int(header.intelligence),
            dexterity: Int(header.dexterity), wisdom: Int(header.wisdom), constitution: Int(header.constitution),
            charisma: Int(header.charisma))
        let base = a
        let worn = cre.wornItemEffects(text: self)
        for effect in worn {
            // Parameter 2: 0 adds parameter 1, 1 sets it, 2 sets a percentage of the value.
            func modify(_ value: inout Int) {
                let amount = Int(Int32(bitPattern: effect.parameter1))
                switch effect.parameter2 {
                case 0: value += amount
                case 1: value = amount
                case 2: value = value * amount / 100
                default: break
                }
            }
            switch effect.opcode {
            case 44: modify(&a.strength)
            case 97: modify(&a.strengthBonus)
            case 15: modify(&a.dexterity)
            case 19: modify(&a.intelligence)
            case 49: modify(&a.wisdom)
            case 10: modify(&a.constitution)
            case 6: modify(&a.charisma)
            default: break
            }
        }
        user.abilities = a
        for (key, now, then) in [("Strength", a.strength * 1000 + a.strengthBonus, base.strength * 1000 + base.strengthBonus),
                                 ("Dexterity", a.dexterity, base.dexterity), ("Intelligence", a.intelligence, base.intelligence),
                                 ("Wisdom", a.wisdom, base.wisdom), ("Constitution", a.constitution, base.constitution),
                                 ("Charisma", a.charisma, base.charisma)] where now != then {
            user.raisedByItems.insert(key)
        }
        user.hasUseAnyItem = (cre.effects + worn).contains { $0.opcode == 302 && $0.parameter2 != 0 }
        return user
    }

    /// Whether `user` can use the item. Use Any Item lifts the class, kit, race and alignment
    /// flags and opcode-319 rules (checked in game); not ITEM_USE.2DA owners,
    /// level or ability requirements (IESDP, opcode 302).
    public func usability(of info: ItemInfo, for user: ItemUser) -> ItemUsability {
        let rules = info.use
        var result = ItemUsability()
        var liftable: [String] = []
        if let bit = user.classBit, rules.flags & (1 << bit) != 0 { liftable.append(String(localized: "Class: \(user.className)", bundle: .module)) }
        let kitBits = user.kitID == 0 || user.kitID == 0x4000 ? 0x4000 : kitUnusable[user.kitID] ?? 0
        if kitBits != 0xFFFF_FFFF, rules.kitMask & kitBits != 0 { 
            liftable.append(String(localized: "Kit: \(user.kitName ?? String(localized: "none", bundle: .module))", bundle: .module))
        }
        if let bit = Self.raceBit[user.race], rules.flags & (1 << bit) != 0 {
            liftable.append(String(localized: "Race: \(raceName(user.race) ?? "\(user.race)")", bundle: .module))
        }
        if Self.alignmentExcluded(user.alignment, flags: rules.flags) {
            let alignment = Self.alignmentLabel(user.alignment) ?? alignmentName(user.alignment) ?? "\(user.alignment)"
            liftable.append(String(localized: "Alignment: \(alignment)", bundle: .module))
        }
        for effect in rules.effects {
            guard let matches = matches(effect, user) else { continue }
            let subject = useEffectSubject(effect)
            if effect.isOnly, !matches { liftable.append(String(localized: "Only \(subject)", bundle: .module)) }
            if !effect.isOnly, matches { liftable.append(String(localized: "Not \(subject)", bundle: .module)) }
        }
        var fixed: [String] = []
        if let owner = itemOwners[info.resref], owner.isExclusive, owner.scriptName != user.scriptName {
            let owner = string(owner.name) ?? Self.readable(owner.scriptName)
            fixed.append(String(localized: "Only \(owner)", bundle: .module))
        }
        fixed += unmetRequirements(rules.requirements, user)
        // An opcode-319 rule and an ITEM_USE row often name the same owner: say it once.
        liftable = liftable.reduce(into: []) { if !$0.contains($1), !fixed.contains($1) { $0.append($1) } }
        if user.hasUseAnyItem { result.lifted = liftable } else { result.blockers = liftable }
        result.blockers += fixed
        return result
    }

    private func unmetRequirements(_ needs: ItemRequirements, _ user: ItemUser) -> [String] {
        let a = user.abilities
        var unmet: [String] = []
        // `key` as in `raisedByItems`.
        func line(_ key: String, _ name: String, _ has: String, _ need: String) -> String {
            user.raisedByItems.contains(key) ? String(localized: "\(name) \(has) with items (needs \(need))", bundle: .module)
                : String(localized: "\(name) \(has) (needs \(need))", bundle: .module)
        }
        let bonus = a.strength == 18 ? a.strengthBonus : 0
        if a.strength < needs.strength || (needs.strengthBonus > 0 && (a.strength < 18 || bonus < needs.strengthBonus)) {
            unmet.append(line("Strength", String(localized: "Strength", bundle: .module), ItemRequirements.strength(a.strength, a.strengthBonus),
                              ItemRequirements.strength(needs.strength, needs.strengthBonus)))
        }
        for (key, name, has, need) in [
            ("Dexterity", String(localized: "Dexterity", bundle: .module), a.dexterity, needs.dexterity),
            ("Constitution", String(localized: "Constitution", bundle: .module), a.constitution, needs.constitution),
            ("Intelligence", String(localized: "Intelligence", bundle: .module), a.intelligence, needs.intelligence),
            ("Wisdom", String(localized: "Wisdom", bundle: .module), a.wisdom, needs.wisdom),
            ("Charisma", String(localized: "Charisma", bundle: .module), a.charisma, needs.charisma),
        ] where has < need {
            unmet.append(line(key, name, "\(has)", "\(need)"))
        }
        if user.level < needs.level { unmet.append(String(localized: "Level \(user.level) (needs \(needs.level))", bundle: .module)) }
        return unmet
    }

    /// Whether an opcode-319 rule names this character; nil for kinds EEditor doesn't check.
    private func matches(_ effect: ItemUseEffect, _ user: ItemUser) -> Bool? {
        let value = Int(effect.value)
        switch effect.idsFile {
        case 3: return user.general == value
        case 4: return user.race == value
        case 5:
            if user.classID == value { return true }
            // The *_ALL entries (e.g. DRUID_ALL) cover multiclasses too.
            guard let symbol = symbol("CLASS", value)?.uppercased(), symbol.hasSuffix("_ALL"),
                  let own = self.symbol("CLASS", user.classID)?.uppercased() else { return false }
            return own.split(separator: "_").contains(symbol.dropLast(4))
        case 6: return user.specific == value
        case 7: return user.gender == value
        case 8: return user.alignment == value
        case 10: return effect.value < 0 ? user.isPlayerMade : string(StrRef(value))?.caseInsensitiveCompare(user.name) == .orderedSame
        case 11: return effect.resource.isEmpty ? user.isPlayerMade : effect.resource == user.scriptName
        default: return nil
        }
    }

    /// ALIGNMEN.IDS: law–chaos in the high nibble (1 lawful, 2 neutral, 3 chaotic), good–evil in
    /// the low one (1 good, 2 neutral, 3 evil).
    /// "Lawful Good", … "True Neutral", as the restriction list names them.
    static func alignmentLabel(_ alignment: Int) -> String? {
        switch alignment {
        case 0x11: String(localized: "Lawful Good", bundle: .module)
        case 0x12: String(localized: "Lawful Neutral", bundle: .module)
        case 0x13: String(localized: "Lawful Evil", bundle: .module)
        case 0x21: String(localized: "Neutral Good", bundle: .module)
        case 0x22: String(localized: "True Neutral", bundle: .module)
        case 0x23: String(localized: "Neutral Evil", bundle: .module)
        case 0x31: String(localized: "Chaotic Good", bundle: .module)
        case 0x32: String(localized: "Chaotic Neutral", bundle: .module)
        case 0x33: String(localized: "Chaotic Evil", bundle: .module)
        default: nil
        }
    }

    static func alignmentExcluded(_ alignment: Int, flags: UInt32) -> Bool {
        let order: [Int: UInt32] = [1: 4, 2: 5, 3: 0], moral: [Int: UInt32] = [1: 2, 2: 3, 3: 1]
        let bits = [order[alignment >> 4], moral[alignment & 0xF]].compactMap { $0 }
        return bits.contains { flags & (1 << $0) != 0 }
    }
}
