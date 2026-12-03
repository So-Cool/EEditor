/// Thief skills, lore, resistances and weapon proficiencies.
/// CRE header: https://gibberlings3.github.io/iesdp/file_formats/ie_formats/cre_v1.htm
/// Opcode 233: https://gibberlings3.github.io/iesdp/opcodes/bgee.htm#op233
extension CREHeader {
    /// The header bytes the Skills tab edits (so the Overview can leave them out).
    public static let skillByteRanges: [Range<Int>] = [0x45 ..< 0x46, 0x59 ..< 0x6E, 0x82 ..< 0x84, 0x23F ..< 0x241, 0x242 ..< 0x244]
}

/// What the game adds to a stored thief skill: `SKILLRAC.2DA` by race and `SKILLDEX.2DA` by
/// Dexterity. Saves store the class's own points (Minsc, ranger 6: move silently 47 =
/// `SKILLRNG` level 6), so the record screen shows stored + race + Dexterity.
public struct SkillBonus: Sendable, Equatable {
    public var race = 0
    public var dexterity = 0
    public var total: Int { race + dexterity }

    public init(race: Int = 0, dexterity: Int = 0) {
        self.race = race
        self.dexterity = dexterity
    }
}

/// A weapon proficiency the game lists (`WEAPPROF.2DA` rows with an ID from 89 and a name).
public struct WeaponProficiency: Sendable, Equatable, Identifiable {
    /// STATS.IDS value, opcode 233's parameter 2.
    public let id: Int
    public let name: String
    /// Maximum stars by class or kit column (e.g. FIGHTER 5, KENSAI 5, RANGER 2).
    public let maxima: [String: Int]
}

/// Stars in one proficiency. A dual-class character keeps two 3-bit values in parameter 1: the
/// low bits for the new class, the next bits for the original one (Shadow Keeper: "Hi 3 bits is
/// the 1st class of a dual class character"; EE Keeper reads them the same way). BG:EE Imoen,
/// thief 7 → mage 1: short sword 8 = mage 0, thief 1.
public struct ProficiencyStars: Sendable, Equatable {
    /// Single and multiclass characters' stars; a dual-class character's new class's.
    public var active: Int
    /// A dual-class character's original class's.
    public var original: Int

    public init(active: Int, original: Int = 0) {
        self.active = active
        self.original = original
    }

    init(parameter1: UInt32) {
        active = Int(parameter1 & 0x7)
        original = Int((parameter1 >> 3) & 0x7)
    }

    var parameter1: UInt32 { UInt32(min(max(active, 0), 7)) | UInt32(min(max(original, 0), 7)) << 3 }
    public var isZero: Bool { active == 0 && original == 0 }

    /// The stars in game: the new class's until the original class is regained, then the higher
    /// of the two.
    public func effective(isOriginalActive: Bool) -> Int { isOriginalActive ? max(active, original) : active }
}

extension GameText {
    /// Thief skills this game has, as `SKILLRAC.2DA` columns, with labels and the header field.
    public var thiefSkills: [(column: String, label: String, field: WritableKeyPath<CREHeader, UInt8>)] {
        let all: [(String, String, WritableKeyPath<CREHeader, UInt8>)] = [
            ("OPEN_LOCKS", String(localized: "Open locks", bundle: .module), \.lockpicking), ("FIND_TRAPS", String(localized: "Find traps", bundle: .module), \.findTraps),
            ("PICK_POCKETS", String(localized: "Pick pockets", bundle: .module), \.pickPockets), ("MOVE_SILENTLY", String(localized: "Move silently", bundle: .module), \.moveSilently),
            ("HIDE_IN_SHADOWS", String(localized: "Hide in shadows", bundle: .module), \.hideInShadows), ("STEALTH", String(localized: "Stealth", bundle: .module), \.moveSilently),
            ("DETECT_ILLUSION", String(localized: "Detect illusion", bundle: .module), \.detectIllusion), ("SET_TRAPS", String(localized: "Set traps", bundle: .module), \.setTraps),
        ]
        let columns = Set((try? resources.twoDA("SKILLRAC"))?.columns.map { $0.uppercased() } ?? [])
        return all.filter { columns.contains($0.0) }.map { (column: $0.0, label: $0.1, field: $0.2) }
    }

    /// The race and Dexterity bonuses for one skill column.
    public func skillBonus(_ column: String, race: Int, dexterity: Int) -> SkillBonus {
        var bonus = SkillBonus()
        if let raceSymbol = symbol("RACE", race), let table = try? resources.twoDA("SKILLRAC") {
            bonus.race = table.int(row: raceSymbol, column: column) ?? 0
        }
        if let table = try? resources.twoDA("SKILLDEX") {
            bonus.dexterity = table.int(row: "\(dexterity)", column: column) ?? 0
        }
        return bonus
    }

    /// The proficiencies the game shows, in table order.
    public var weaponProficiencies: [WeaponProficiency] {
        guard let table = try? resources.twoDA("WEAPPROF"), let idColumn = table.columnIndex("ID"),
              let nameColumn = table.columnIndex("NAME_REF") else { return [] }
        let classColumns = table.columns.enumerated().filter { !["ID", "NAME_REF", "DESC_REF"].contains($0.element.uppercased()) }
        return table.rows.indices.compactMap { row in
            guard let id = table.int(rowIndex: row, columnIndex: idColumn), id >= 89,
                  let strref = table.int(rowIndex: row, columnIndex: nameColumn), strref >= 0, strref < 0xFFFF_FFFF,
                  let name = string(StrRef(strref)) else { return nil }
            var maxima: [String: Int] = [:]
            for column in classColumns { maxima[column.element.uppercased()] = table.int(rowIndex: row, columnIndex: column.offset) }
            return WeaponProficiency(id: id, name: name, maxima: maxima)
        }
    }

    /// The `WEAPPROF.2DA` column that limits a character: the kit's (KITLIST row name) if it
    /// has one, else the class symbol.
    public func proficiencyColumn(classID: Int, kit: UInt32) -> String? {
        let kitID = Self.kitID(kit)
        if kitID != 0, kitID != 0x4000, let kitlist = try? resources.twoDA("KITLIST"),
           let idColumn = kitlist.columnIndex("KITIDS"), let nameColumn = kitlist.columnIndex("ROWNAME"),
           let row = kitlist.rows.indices.first(where: { kitlist.int(rowIndex: $0, columnIndex: idColumn).map(UInt32.init(truncatingIfNeeded:)) == kitID }),
           let name = kitlist.value(rowIndex: row, columnIndex: nameColumn) {
            return name.uppercased()
        }
        return symbol("CLASS", classID)?.uppercased()
    }
}

extension CRE {
    /// Stars per proficiency (opcode 233's parameter 2), from the creature's own effects.
    public var proficiencies: [Int: ProficiencyStars] {
        var result: [Int: ProficiencyStars] = [:]
        for effect in effects where effect.opcode == 233 {
            result[Int(effect.parameter2 & 0xFFFF)] = ProficiencyStars(parameter1: effect.parameter1)
        }
        return result
    }

    /// Sets a proficiency: updates its 233 effect, adds one (modelled on another 233 effect of
    /// this creature, or the engine's usual permanent effect), or removes it at zero. Other
    /// effects, and the other bytes of the one changed, are kept.
    public mutating func setProficiency(_ id: Int, _ stars: ProficiencyStars) {
        guard let storedID = UInt32(exactly: id) else { return }
        let matching = effects.indices.filter { effects[$0].opcode == 233 && Int(effects[$0].parameter2 & 0xFFFF) == id }
        if stars.isZero {
            for index in matching.reversed() { effects.remove(at: index) }
            return
        }
        if let index = matching.first {
            effects[index].parameter1 = stars.parameter1
            for extra in matching.dropFirst().reversed() { effects.remove(at: extra) }
            return
        }
        var effect: Effect = effects.first(where: { $0.opcode == 233 }) ?? Self.permanentEffect(version: effectVersion)
        effect.opcode = 233
        effect.parameter2 = storedID
        effect.parameter1 = stars.parameter1
        // Permanent whatever the model was (some 233s are timing 1, lost on death).
        effect.timing = 9
        effect.duration = 0
        if effect.timeApplied != nil { effect.timeApplied = 0 }
        effects.append(effect)
    }

    /// A permanent effect laid out as the engine writes them (seen in every fixture): timing 9,
    /// probability 100, and in V2 the resource and caster fields set to -1.
    static func permanentEffect(version: EffectVersion) -> Effect {
        var effect = Effect(version: version)
        effect.timing = 9
        effect.probability1 = 100
        if version == .v2 {
            var raw = effect.raw
            for i in 0x78 ..< 0x88 { raw[i] = 0xFF }
            for i in 0x9C ..< 0xA0 { raw[i] = 0xFF }
            raw[0xC4] = 1
            effect = (try? Effect(version: .v2, raw: raw)) ?? effect
        }
        return effect
    }
}

/// A stat shown with what effects make of it in game, and the opcodes that change it (parameter
/// 1 the amount, parameter 2 the mode: 0 add, 1 set, 2 percentage; see `mode(of:)`).
/// https://gibberlings3.github.io/iesdp/opcodes/bgee.htm
public enum CharacterStat: String, CaseIterable, Sendable {
    case fire, cold, electricity, acid, magic, magicFire, magicCold, slashing, crushing, piercing, missile
    case openLocks, findTraps, pickPockets, moveSilently, hideInShadows, detectIllusion, setTraps
    case lore, luck
    case strength, strengthBonus, dexterity, constitution, intelligence, wisdom, charisma
    /// Current HP: saved like max HP, without the Constitution bonus.
    case currentHP
    case maxHP, armorClass, thac0
    /// The off-hand weapon's THAC0 when fighting with two (effects as for `thac0`).
    case thac0OffHand
    case saveDeath, saveWands, savePolymorph, saveBreath, saveSpell

    public var opcodes: [UInt32] {
        switch self {
        case .fire: [30]
        case .cold: [28]
        case .electricity: [29]
        case .acid: [27]
        case .magic: [166] // RESISTMAGIC, the CRE's "Resist magic"
        case .magicFire: [84]
        case .magicCold: [85]
        case .slashing: [86]
        case .crushing: [87]
        case .piercing: [88]
        case .missile: [89]
        case .openLocks: [90]
        case .findTraps: [91]
        case .pickPockets: [92]
        case .moveSilently: [59]
        case .hideInShadows: [275]
        case .detectIllusion: [276]
        case .setTraps: [277]
        case .lore: [21]
        case .luck: [22]
        case .strength: [44]
        case .strengthBonus: [97]
        case .dexterity: [15]
        case .constitution: [10]
        case .intelligence: [19]
        case .wisdom: [49]
        case .charisma: [6]
        case .maxHP: [18]
        case .armorClass: [0]
        case .thac0: [54, 278] // THAC0 bonus, to-hit bonus
        case .thac0OffHand, .currentHP: []
        case .saveDeath: [33, 325] // each save, all saves
        case .saveWands: [34, 325]
        case .savePolymorph: [35, 325]
        case .saveBreath: [36, 325]
        case .saveSpell: [37, 325]
        }
    }

    /// Armor class, THAC0 and saving throws: a bonus lowers them.
    public var lowerIsBetter: Bool {
        switch self {
        case .armorClass, .thac0, .thac0OffHand, .saveDeath, .saveWands, .savePolymorph, .saveBreath, .saveSpell: true
        default: false
        }
    }

    /// 0 add, 1 set, 2 percentage; nil if the effect doesn't change the number. Opcode 18 has
    /// "max only" variants 3–5; opcode 0's parameter 2 is the AC type (0 all, 16 set base; the
    /// per-damage-type ones are listed but not counted, see `acQualifier`).
    static func mode(of effect: Effect) -> UInt32? {
        switch effect.opcode {
        case 18: effect.parameter2 <= 5 ? effect.parameter2 % 3 : nil
        case 0: [0: 0, 16: 1][effect.parameter2]
        default: effect.parameter2 <= 2 ? effect.parameter2 : nil
        }
    }

    /// Opcode 0's per-damage-type AC (parameter 2 bits 1, 2, 4, 8).
    static func acQualifier(_ type: UInt32) -> String? {
        let names = [(1, String(localized: "crushing", bundle: .module)), (2, String(localized: "missile", bundle: .module)), (4, String(localized: "piercing", bundle: .module)), (8, String(localized: "slashing", bundle: .module))].filter { type & UInt32($0.0) != 0 }.map(\.1)
        return names.isEmpty || type & 16 != 0 ? nil : names.joined(separator: ", ")
    }

    /// The header field it starts from (one byte; max HP and AC have wider fields, see `saved`).
    public var field: WritableKeyPath<CREHeader, UInt8>? {
        switch self {
        case .fire: \.resistFire
        case .cold: \.resistCold
        case .electricity: \.resistElectricity
        case .acid: \.resistAcid
        case .magic: \.resistMagic
        case .magicFire: \.resistMagicFire
        case .magicCold: \.resistMagicCold
        case .slashing: \.resistSlashing
        case .crushing: \.resistCrushing
        case .piercing: \.resistPiercing
        case .missile: \.resistMissile
        case .openLocks: \.lockpicking
        case .findTraps: \.findTraps
        case .pickPockets: \.pickPockets
        case .moveSilently: \.moveSilently
        case .hideInShadows: \.hideInShadows
        case .detectIllusion: \.detectIllusion
        case .setTraps: \.setTraps
        case .lore: \.lore
        case .luck: \.luck
        case .strength: \.strength
        case .strengthBonus: \.strengthBonus
        case .dexterity: \.dexterity
        case .constitution: \.constitution
        case .intelligence: \.intelligence
        case .wisdom: \.wisdom
        case .charisma: \.charisma
        case .thac0, .thac0OffHand: \.thac0
        case .saveDeath: \.savingThrows[0]
        case .saveWands: \.savingThrows[1]
        case .savePolymorph: \.savingThrows[2]
        case .saveBreath: \.savingThrows[3]
        case .saveSpell: \.savingThrows[4]
        case .maxHP, .currentHP, .armorClass: nil
        }
    }

    /// The saved value.
    public func saved(_ header: CREHeader) -> Int {
        switch self {
        case .maxHP: Int(header.maxHP)
        case .currentHP: Int(header.currentHP)
        case .armorClass: Int(header.naturalAC)
        case .thac0, .thac0OffHand: Int(Int8(bitPattern: header.thac0))
        default: field.map { Int(header[keyPath: $0]) } ?? 0
        }
    }

    static let byOpcode: [UInt32: [CharacterStat]] = Dictionary(grouping: allCases.flatMap { stat in stat.opcodes.map { ($0, stat) } },
                                                                   by: \.0).mapValues { $0.map(\.1) }
}

/// One effect changing a stat: from the creature's own effects (permanent ones such as ToB's
/// innate abilities, or a spell still running) or from what it wears.
public struct StatModifier: Sendable, Equatable {
    /// The item's or spell's name, else its resref.
    public let source: String
    /// In the stat's own terms: a +1 AC, THAC0 or save bonus is −1.
    public let amount: Int
    /// 0 add, 1 set, 2 percentage.
    public let mode: UInt32
    /// EE scales a permanent add to open locks, find traps or pick pockets by THIEFSCL.2DA;
    /// EEditor adds it unscaled.
    public let isApproximate: Bool
    /// Set when it only counts in some cases (AC against one damage type); not counted.
    public let qualifier: String?
    /// The effect's opcode: THAC0's 54 changes the stat, 278 is a to-hit bonus added later.
    public let opcode: UInt32

    public init(source: String, amount: Int, mode: UInt32, isApproximate: Bool = false, qualifier: String? = nil,
                opcode: UInt32 = 0) {
        self.source = source
        self.amount = amount
        self.mode = mode
        self.isApproximate = isApproximate
        self.qualifier = qualifier
        self.opcode = opcode
    }

    /// Sets first (a Holy Symbol of Shar's +1 Strength counts on top of a girdle's 22), the best
    /// one where several do (armour sets the base AC); then adds and percentages in effect order
    /// (Sorian: 206 HP × 110% from a potion, then + 5 from the Helm of Balduran: 231 in game).
    public static func apply(_ modifiers: [StatModifier], to base: Int, lowerIsBetter: Bool = false) -> Int {
        let counted = ordered(modifiers, lowerIsBetter: lowerIsBetter).filter { $0.qualifier == nil }
        return counted.reduce(base) { value, modifier in
            switch modifier.mode {
            case 0: value + modifier.amount
            case 1: modifier.amount
            case 2: value * modifier.amount / 100
            default: value
            }
        }
    }

    /// In the order `apply` counts them, with the sets that don't count left out; qualified ones
    /// (listed, not counted) last.
    public static func ordered(_ modifiers: [StatModifier], lowerIsBetter: Bool = false) -> [StatModifier] {
        let counted = modifiers.filter { $0.qualifier == nil }
        let sets = counted.filter { $0.mode == 1 }
        let set = lowerIsBetter ? sets.min { $0.amount < $1.amount } : sets.last
        return (set.map { [$0] } ?? []) + counted.filter { $0.mode != 1 } + modifiers.filter { $0.qualifier != nil }
    }

    /// "+10 Robe of the Evil Archmagi", "= 50 …", "× 50% …", "− 5 Boots of Avoidance (vs missile)".
    public var description: String {
        let text = switch mode {
        case 1: String(localized: "= \(amount) \(source)", bundle: .module)
        case 2: String(localized: "× \(amount)% \(source)", bundle: .module)
        default: amount < 0 ? String(localized: "− \(-amount) \(source)", bundle: .module)
            : String(localized: "+ \(amount) \(source)", bundle: .module)
        }
        return qualifier.map { String(localized: "\(text) (vs \($0))", bundle: .module) } ?? text
    }
}

extension CRE {
    /// What changes each stat in game, in the order the game applies it: the creature's own
    /// effects (not the ones applied once and gone, timings 1, 4 and 7, nor while-equipped ones,
    /// timing 2, which come from the items), then the equipping effects of what it wears.
    public func statModifiers(text: GameText) -> [CharacterStat: [StatModifier]] {
        var result: [CharacterStat: [StatModifier]] = [:]
        func add(_ effect: Effect, source: String) {
            guard let stats = CharacterStat.byOpcode[effect.opcode] else { return }
            let qualifier = effect.opcode == 0 ? CharacterStat.acQualifier(effect.parameter2) : nil
            guard let mode = CharacterStat.mode(of: effect) ?? (qualifier != nil ? 0 : nil) else { return }
            let isThiefScaled = [90, 91, 92].contains(effect.opcode) && effect.timing == 9 && mode == 0
            for stat in stats {
                let amount = Int(Int32(bitPattern: effect.parameter1))
                result[stat, default: []].append(StatModifier(source: source, amount: stat.lowerIsBetter && mode == 0 ? -amount : amount,
                                                              mode: mode, isApproximate: isThiefScaled, qualifier: qualifier,
                                                              opcode: effect.opcode))
            }
        }
        for effect in effects where ![1, 2, 4, 7].contains(effect.timing) {
            let resref = effect.parentResource?.name ?? ""
            add(effect, source: resref.isEmpty ? String(localized: "effect", bundle: .module) : text.spellInfo(resref)?.name ?? resref)
        }
        var worn = wornSlots(text: text)
        if let weapon = selectedWeaponSlot { worn.append(weapon) }
        if let launcher = launcherSlot(text: text) { worn.append(launcher) }
        for slot in worn {
            guard let item = item(inSlot: slot), let itm = try? text.resources.item(item.resource.name) else { continue }
            let name = text.itemInfo(item.resource.name)?.name ?? item.resource.name
            for effect in itm.equippingEffects { add(effect, source: name) }
        }
        return result
    }
}
